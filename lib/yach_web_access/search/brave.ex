defmodule YachWebAccess.Search.Brave do
  @moduledoc "Brave Search provider. Needs a Brave Search API key."

  @behaviour YachWebAccess.Search.Provider

  alias YachWebAccess.{Credentials, HTTP}
  alias YachWebAccess.Search.Provider

  @freshness %{day: "pd", week: "pw", month: "pm", year: "py"}

  @impl true
  def name, do: "brave"

  @impl true
  def available?(opts), do: match?({:ok, _}, Credentials.fetch(:brave, opts[:settings]))

  @impl true
  def search(query, opts) do
    case Credentials.fetch(:brave, opts[:settings]) do
      {:ok, key} -> api_search(query, opts, key)
      :error -> Provider.missing_key(:brave)
    end
  end

  defp api_search(query, opts, key) do
    client = HTTP.client("https://api.search.brave.com", [{"x-subscription-token", key}], [])

    site_terms =
      Enum.map(Keyword.get(opts, :domains, []), fn
        "-" <> domain -> "-site:#{domain}"
        domain -> "site:#{domain}"
      end)

    params =
      [q: Enum.join([query | site_terms], " "), count: Keyword.get(opts, :num_results, 5)] ++
        case Keyword.get(opts, :recency) do
          nil -> []
          recency -> [freshness: Map.fetch!(@freshness, recency)]
        end

    case Tesla.get(client, "/res/v1/web/search", query: params) do
      {:ok, %{status: 200, body: body}} when is_map(body) ->
        results = get_in(body, ["web", "results"]) || []
        {:ok, %{answer: nil, results: Enum.map(results, &result/1)}}

      other ->
        Provider.http_error(name(), other, key)
    end
  end

  defp result(item) do
    %{
      title: item["title"] || "",
      url: item["url"],
      snippet: strip_html(item["description"] || "")
    }
  end

  defp strip_html(html), do: html |> Floki.parse_fragment!() |> Floki.text() |> String.trim()
end
