defmodule YachWebAccess.Tools.WebSearch do
  @moduledoc "Searches the web and stores full results for later retrieval."
  @behaviour Yach.Tool

  alias YachWebAccess.{Fetch, Format, Parallel, Search, Store}

  @impl true
  def spec do
    %{
      name: "web_search",
      description:
        "Search the web for sources or answers. Full results are stored for get_search_content by responseId. Prefer 2-4 varied queries.",
      parameters: %{
        "type" => "object",
        "properties" => %{
          "query" => %{"type" => "string"},
          "queries" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "Run concurrently; vary the angle"
          },
          "numResults" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => 20,
            "description" => "Defaults to the user's num_results setting, 5 unless changed"
          },
          "includeContent" => %{
            "type" => "boolean",
            "description" => "Also fetch up to 3 pages per query, at most 8 pages total"
          },
          "recencyFilter" => %{"type" => "string", "enum" => ["day", "week", "month", "year"]},
          "domainFilter" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "Prefix - to exclude"
          },
          "provider" => %{
            "type" => "string",
            "description" =>
              "auto, exa, openai, perplexity or brave; defaults to the user's provider setting, auto unless changed"
          }
        }
      }
    }
  end

  @impl true
  def call(args, context) when is_map(args) do
    single = if is_binary(args["query"]), do: [args["query"]], else: []
    multiple = if is_list(args["queries"]), do: args["queries"], else: []

    queries =
      (single ++ multiple)
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    recency = args["recencyFilter"]

    cond do
      queries == [] ->
        {:error, "query or queries is required"}

      length(queries) > 10 ->
        {:error, "at most 10 queries per call"}

      recency not in [nil, "day", "week", "month", "year"] ->
        {:error, "recencyFilter must be day, week, month or year"}

      true ->
        search(queries, args, recency, context)
    end
  end

  def call(_, _), do: {:error, "query or queries is required"}

  defp search(queries, args, recency, context) do
    settings = Map.get(context, :settings, %{})
    n = if is_integer(args["numResults"]), do: args["numResults"], else: settings["num_results"]
    n = (n || 5) |> max(1) |> min(20)

    domains =
      if is_list(args["domainFilter"]),
        do: Enum.filter(args["domainFilter"], &is_binary/1),
        else: []

    provider =
      if is_binary(args["provider"]), do: args["provider"], else: settings["provider"] || "auto"

    opts = [
      num_results: n,
      recency:
        %{nil => nil, "day" => :day, "week" => :week, "month" => :month, "year" => :year}[recency],
      domains: domains,
      settings: settings
    ]

    opts = if server = context[:server], do: opts ++ [server: server], else: opts

    results = Parallel.map(queries, &Search.run(&1, provider, opts))
    docs = for {q, {:ok, result}} <- results, do: query_doc(q, result)

    if docs == [] do
      {:error, Enum.map_join(results, "\n", fn {q, {:error, reason}} -> "#{q}: #{reason}" end)}
    else
      pages = if args["includeContent"] == true, do: fetch_pages(results), else: []

      page_docs =
        for {url, {:ok, page}} <- pages,
            do: %{kind: :page, label: url, url: page.url, text: page.text}

      id = Store.put(docs ++ page_docs)
      budget = div(8000, length(docs))

      output =
        Enum.map_join(results, fn
          {q, {:ok, result}} -> "\n" <> Format.cap(query_doc(q, result).text, budget, id) <> "\n"
          {q, {:error, reason}} -> "\nQuery: #{q} failed: #{reason}\n"
        end)

      page_output =
        if pages == [],
          do: "",
          else:
            "\nFetched pages (read with get_search_content url/urlIndex):\n" <>
              Enum.map_join(pages, "\n", fn
                {url, {:ok, page}} -> "- #{url} (#{String.length(page.text)} chars)"
                {url, {:error, reason}} -> "- #{url} failed: #{reason}"
              end)

      {:ok, "responseId: #{id}\n" <> output <> page_output}
    end
  end

  defp query_doc(q, %{provider: provider, response: %{answer: answer, results: results}}) do
    answer = if is_binary(answer) and answer != "", do: answer <> "\n\n", else: ""

    entries =
      results
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {result, i} ->
        "#{i}. #{result.title}\n   #{result.url}\n   #{result.snippet}"
      end)

    %{
      kind: :query,
      label: q,
      url: nil,
      text: "Query: #{q} (provider: #{provider})\n" <> answer <> entries
    }
  end

  defp fetch_pages(results) do
    urls =
      for {_, {:ok, %{response: %{results: entries}}}} <- results,
          entry <- Enum.take(entries, 3),
          do: entry.url

    urls
    |> Enum.uniq()
    |> Enum.take(8)
    |> Parallel.map(&Fetch.get(&1, :readable), timeout: 30_000)
  end
end
