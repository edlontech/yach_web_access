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
            "description" =>
              "Fetch by rank across queries, up to 3 pages per query and 8 unique pages total"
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
      owner = context[:server] || self()
      pages = if args["includeContent"] == true, do: fetch_pages(results, owner), else: []

      page_docs =
        for {url, {:ok, page}} <- pages,
            do: Store.page_doc(url, page, :readable, owner)

      with id when is_binary(id) <- Store.put(docs ++ page_docs) do
        preview(id, docs, results, page_docs, pages)
      end
    end
  end

  defp preview(id, docs, results, page_docs, pages) do
    budget = div(8000, length(docs))
    query_indices = indices(docs)
    matches = source_matches(results, query_indices)

    output =
      Enum.map_join(results, fn
        {q, {:ok, result}} ->
          index = query_indices[q]
          text = query_text(q, result, index, matches)
          "\n[query:#{index}] " <> Format.cap(text, budget, id) <> "\n"

        {q, {:error, reason}} ->
          "\nQuery: #{q} failed: #{reason}\n"
      end)

    page_output =
      if pages == [] do
        ""
      else
        url_indices = indices(page_docs)

        "\nFetched pages (read with get_search_content url/urlIndex):\n" <>
          Enum.map_join(pages, "\n", fn
            {url, {:ok, page}} ->
              "- [url:#{url_indices[url]}] #{url} (#{String.length(page.text)} chars)"

            {url, {:error, reason}} ->
              "- #{url} failed: #{reason}"
          end)
      end

    {:ok, "responseId: #{id}\n" <> output <> page_output}
  end

  defp indices(docs), do: docs |> Enum.map(& &1.label) |> Enum.with_index() |> Map.new()

  defp query_doc(q, result), do: %{kind: :query, label: q, url: nil, text: query_text(q, result)}

  defp source_matches(results, query_indices) do
    occurrences =
      for {q, {:ok, %{response: %{results: entries}}}} <- results,
          {%{url: url}, rank} <- Enum.with_index(entries, 1),
          is_binary(url) and url != "",
          do: {url, {query_indices[q], rank}}

    Enum.group_by(occurrences, &elem(&1, 0), &elem(&1, 1))
  end

  defp query_text(q, %{provider: provider, response: response}, index \\ nil, matches \\ %{}) do
    %{answer: answer, results: results} = response
    answer = if is_binary(answer) and answer != "", do: answer <> "\n\n", else: ""

    warning =
      case response[:warning] do
        text when is_binary(text) and text != "" -> "Warning: #{text}\n"
        _ -> ""
      end

    entries =
      results
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {result, rank} ->
        case matches[result.url] do
          nil ->
            [entry_text(result, rank, "")]

          [{^index, ^rank} | others] ->
            refs =
              for {i, _} <- Enum.uniq_by(others, &elem(&1, 0)), i != index, do: "[query:#{i}]"

            suffix = if refs == [], do: "", else: " (also matched #{Enum.join(refs, ", ")})"
            [entry_text(result, rank, suffix)]

          _ ->
            []
        end
      end)

    "Query: #{q} (provider: #{provider})\n" <> warning <> answer <> Enum.join(entries, "\n")
  end

  defp entry_text(entry, rank, suffix) do
    "#{rank}. #{entry.title}#{suffix}\n   #{entry.url}\n   #{entry.snippet}"
  end

  defp fetch_pages(results, owner) do
    urls =
      for rank <- 0..2,
          {_, {:ok, %{response: %{results: entries}}}} <- results,
          entry = Enum.at(entries, rank),
          entry != nil,
          do: entry.url

    urls
    |> Enum.uniq()
    |> Enum.take(8)
    |> Parallel.map(&Fetch.cached_get(&1, :readable, owner), timeout: 30_000)
  end
end
