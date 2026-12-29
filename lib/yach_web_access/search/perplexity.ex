defmodule YachWebAccess.Search.Perplexity do
  @moduledoc "Perplexity Sonar provider. Returns a prose answer with sources. Needs an API key."

  @behaviour YachWebAccess.Search.Provider

  alias YachWebAccess.{Credentials, HTTP}
  alias YachWebAccess.Search.Provider

  @impl true
  def name, do: "perplexity"

  @impl true
  def available?(opts), do: match?({:ok, _}, Credentials.fetch(:perplexity, opts[:settings]))

  @impl true
  def search(query, opts) do
    case Credentials.fetch(:perplexity, opts[:settings]) do
      {:ok, key} -> api_search(query, opts, key)
      :error -> Provider.missing_key(:perplexity)
    end
  end

  defp api_search(query, opts, key) do
    client =
      HTTP.client("https://api.perplexity.ai", [{"authorization", "Bearer #{key}"}], [])

    body =
      %{model: "sonar", messages: [%{role: "user", content: query}]}
      |> put_present(:search_recency_filter, Keyword.get(opts, :recency))
      |> put_present(:search_domain_filter, domain_filter(Keyword.get(opts, :domains, [])))

    case Tesla.post(client, "/chat/completions", body) do
      {:ok,
       %{status: 200, body: %{"choices" => [%{"message" => %{"content" => answer}} | _]} = body}} ->
        {:ok,
         %{
           answer: Provider.text(answer, nil),
           results: Enum.take(results(body), Keyword.get(opts, :num_results, 5))
         }}

      other ->
        Provider.http_error(name(), other, key)
    end
  end

  # Perplexity takes an allowlist or a denylist, not both; the allowlist already narrows results.
  defp domain_filter(domains) do
    case Enum.reject(domains, &String.starts_with?(&1, "-")) do
      [] -> domains
      allowed -> allowed
    end
  end

  defp put_present(body, _key, value) when value in [nil, []], do: body
  defp put_present(body, key, value), do: Map.put(body, key, value)

  defp results(%{"search_results" => results}) when is_list(results) do
    for %{"url" => url} = item <- results, is_binary(url) and url != "" do
      %{title: Provider.text(item["title"]), url: url, snippet: Provider.text(item["snippet"])}
    end
  end

  defp results(%{"citations" => urls}) when is_list(urls) do
    for url <- urls, is_binary(url) and url != "", do: %{title: url, url: url, snippet: ""}
  end

  defp results(_), do: []
end
