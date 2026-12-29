defmodule YachWebAccess.Search.Exa do
  @moduledoc """
  Exa search provider.

  With an Exa key it calls the search API. Without one it calls Exa's public MCP endpoint,
  which needs no key but is rate limited and ignores recency.
  """

  @behaviour YachWebAccess.Search.Provider

  alias YachWebAccess.{Credentials, HTTP}
  alias YachWebAccess.Search.Provider

  @recency_days %{day: 1, week: 7, month: 30, year: 365}
  @rate_limited "exa free search is rate limited; set exa_api_key in /plugins or EXA_API_KEY"

  @impl true
  def name, do: "exa"

  @impl true
  def available?(_opts), do: true

  @impl true
  def search(query, opts), do: search(query, opts, credential(opts))

  @doc false
  def credential(opts), do: Credentials.fetch(:exa, opts[:settings])

  @doc false
  def search(query, opts, {:ok, key}), do: api_search(query, opts, key)

  def search(query, opts, :error) do
    with {:ok, response} <- mcp_search(query, opts) do
      response =
        if opts[:recency],
          do: Map.put(response, :warning, "Keyless Exa ignored the requested recency filter."),
          else: response

      {:ok, response}
    end
  end

  defp api_search(query, opts, key) do
    client = HTTP.client("https://api.exa.ai", [{"x-api-key", key}], [])

    body =
      %{
        query: query,
        type: "auto",
        numResults: Keyword.get(opts, :num_results, 5),
        contents: %{highlights: true}
      }
      |> Map.merge(domain_filters(Keyword.get(opts, :domains, [])))
      |> Map.merge(start_date(Keyword.get(opts, :recency)))

    case Tesla.post(client, "/search", body) do
      {:ok, %{status: 200, body: %{"results" => results}}} ->
        results =
          for %{"url" => url} = item <- Provider.list(results), is_binary(url) and url != "" do
            api_result(item, url)
          end

        {:ok, %{answer: nil, results: results}}

      other ->
        Provider.http_error(name(), other, key)
    end
  end

  defp domain_filters(domains) do
    {exclude, include} = Enum.split_with(domains, &String.starts_with?(&1, "-"))
    exclude = Enum.map(exclude, &String.trim_leading(&1, "-"))

    %{includeDomains: include, excludeDomains: exclude}
    |> Map.reject(fn {_, list} -> list == [] end)
  end

  defp start_date(nil), do: %{}

  defp start_date(recency),
    do: %{
      startPublishedDate:
        Date.utc_today() |> Date.add(-Map.fetch!(@recency_days, recency)) |> Date.to_iso8601()
    }

  defp api_result(result, url) do
    snippet =
      case result do
        %{"highlights" => [first | _]} when is_binary(first) -> first
        %{"text" => text} when is_binary(text) -> String.slice(text, 0, 300)
        _ -> ""
      end

    %{title: Provider.text(result["title"]), url: url, snippet: snippet}
  end

  defp mcp_search(query, opts) do
    client =
      HTTP.client("https://mcp.exa.ai", [{"accept", "application/json, text/event-stream"}], [])

    site_terms =
      Enum.map(Keyword.get(opts, :domains, []), fn
        "-" <> domain -> "-site:#{domain}"
        domain -> "site:#{domain}"
      end)

    body = %{
      jsonrpc: "2.0",
      id: 1,
      method: "tools/call",
      params: %{
        name: "web_search_exa",
        arguments: %{
          query: Enum.join([query | site_terms], " "),
          numResults: Keyword.get(opts, :num_results, 5)
        }
      }
    }

    case Tesla.post(client, "/mcp?tools=web_search_exa", body) do
      {:ok, %{status: 200, body: body}} -> body |> rpc_response() |> mcp_result()
      {:ok, %{status: 429}} -> {:error, @rate_limited}
      other -> Provider.http_error(name(), other, nil)
    end
  end

  defp rpc_response(body) when is_map(body), do: body

  defp rpc_response(body) when is_binary(body) do
    body
    |> String.split("\n")
    |> Enum.find_value(fn
      "data:" <> payload ->
        case JSON.decode(String.trim(payload)) do
          {:ok, %{"result" => _} = rpc} -> rpc
          {:ok, %{"error" => _} = rpc} -> rpc
          _ -> nil
        end

      _ ->
        nil
    end)
  end

  defp rpc_response(_body), do: nil

  defp mcp_result(%{"error" => %{"message" => message}}) when is_binary(message),
    do: {:error, "exa mcp error: #{message}"}

  defp mcp_result(%{"error" => error}), do: {:error, "exa mcp error: #{inspect(error)}"}

  defp mcp_result(%{"result" => %{"_meta" => %{"ai.exa/rateLimited" => true}}}),
    do: {:error, @rate_limited}

  defp mcp_result(%{"result" => %{"isError" => true} = result}),
    do: {:error, "exa mcp error: #{content_text(result) || "unknown error"}"}

  defp mcp_result(%{"result" => result}) when is_map(result) do
    case content_text(result) do
      nil -> {:error, "exa mcp returned empty content"}
      text -> {:ok, %{answer: nil, results: parse_mcp_text(text)}}
    end
  end

  defp mcp_result(_), do: {:error, "exa mcp returned an empty response"}

  defp content_text(result) do
    Enum.find_value(Provider.list(result["content"]), fn
      %{"type" => "text", "text" => text} when is_binary(text) ->
        if String.trim(text) == "", do: nil, else: String.trim(text)

      _ ->
        nil
    end)
  end

  defp parse_mcp_text(text) do
    ~r/(?=^Title: )/m
    |> Regex.split(text)
    |> Enum.flat_map(fn block ->
      case Regex.run(~r/^URL: (.+)/m, block) do
        [_, url] ->
          title = with [_, t] <- Regex.run(~r/^Title: (.+)/m, block), do: String.trim(t)
          [%{title: title || "", url: String.trim(url), snippet: block_content(block)}]

        nil ->
          []
      end
    end)
  end

  defp block_content(block) do
    content =
      case String.split(block, "\nText: ", parts: 2) do
        [_, text] -> text
        [_] -> block |> String.split(~r/\nHighlights:\s*\n/, parts: 2) |> Enum.at(1, "")
      end

    content
    |> String.replace(~r/\n---\s*$/, "")
    |> String.trim()
    |> String.slice(0, 300)
  end
end
