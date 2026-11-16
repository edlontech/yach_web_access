defmodule YachWebAccess.Search.OpenAI do
  @moduledoc """
  OpenAI provider. Runs the Responses API with the `web_search` tool and returns the
  grounded answer with its cited sources. Needs an API key.
  """

  @behaviour YachWebAccess.Search.Provider

  alias YachWebAccess.{Credentials, HTTP}
  alias YachWebAccess.Search.Provider

  @model "gpt-6-luna"
  @recency_labels %{
    day: "past 24 hours",
    week: "past week",
    month: "past month",
    year: "past year"
  }

  @impl true
  def name, do: "openai"

  @impl true
  def available?(opts), do: match?({:ok, _}, Credentials.fetch(:openai, opts[:settings]))

  @impl true
  def search(query, opts) do
    case Credentials.fetch(:openai, opts[:settings]) do
      {:ok, key} -> api_search(query, opts, key)
      :error -> Provider.missing_key(:openai)
    end
  end

  defp api_search(query, opts, key) do
    client = HTTP.client("https://api.openai.com", [{"authorization", "Bearer #{key}"}], [])
    num_results = Keyword.get(opts, :num_results, 5)

    {blocked, allowed} =
      Enum.split_with(Keyword.get(opts, :domains, []), &String.starts_with?(&1, "-"))

    blocked = Enum.map(blocked, &String.trim_leading(&1, "-"))

    body = %{
      model: @model,
      input: query,
      instructions: instructions(Keyword.get(opts, :recency), num_results, allowed, blocked),
      tools: [web_search_tool(allowed, blocked)]
    }

    case Tesla.post(client, "/v1/responses", body) do
      {:ok, %{status: 200, body: %{"output" => output}}} when is_list(output) ->
        parse(output, num_results)

      other ->
        Provider.http_error(name(), other, key)
    end
  end

  defp instructions(recency, num_results, allowed, blocked) do
    [
      "Search the web and return a concise answer grounded only in the web results.",
      "Include clickable source citations in the response text when possible.",
      recency && "Prefer sources from the #{Map.fetch!(@recency_labels, recency)}.",
      "Prefer around #{num_results} distinct sources.",
      allowed != [] && "Only use sources from: #{Enum.join(allowed, ", ")}.",
      blocked != [] && "Do not use sources from: #{Enum.join(blocked, ", ")}."
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp web_search_tool([], []), do: %{type: "web_search"}

  defp web_search_tool(allowed, blocked) do
    filters =
      %{allowed_domains: allowed, blocked_domains: blocked}
      |> Map.reject(fn {_, list} -> list == [] end)

    %{type: "web_search", filters: filters}
  end

  defp parse(output, num_results) do
    if Enum.any?(output, &match?(%{"type" => "web_search_call"}, &1)) do
      parts =
        for %{"type" => "message", "content" => content} <- output,
            %{"type" => "output_text", "text" => _} = part <- content,
            do: part

      answer = parts |> Enum.map_join("\n", & &1["text"]) |> String.trim()

      results =
        for part <- parts,
            %{"type" => "url_citation", "url" => url} = citation <- part["annotations"] || [] do
          {url, citation, part["text"]}
        end
        |> Enum.uniq_by(&elem(&1, 0))
        |> Enum.take(num_results)
        |> Enum.map(fn {url, citation, text} ->
          %{title: citation["title"] || url, url: url, snippet: snippet(text, citation)}
        end)

      {:ok, %{answer: answer, results: results}}
    else
      {:error, "openai answered without running web search"}
    end
  end

  defp snippet(text, %{"start_index" => first, "end_index" => last})
       when is_integer(first) and is_integer(last) do
    from = max(first - 100, 0)

    text
    |> String.slice(from, last + 100 - from)
    |> String.replace(~r/\[([^\]]*)\]\([^)]*\)/, "\\1")
    |> String.trim()
    |> String.slice(0, 200)
  end

  defp snippet(_text, _citation), do: ""
end
