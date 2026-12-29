defmodule YachWebAccess.Fetch do
  @moduledoc """
  Fetches one URL behind the SSRF guard and returns readable Markdown or the raw text body.

  Redirects are followed by hand so every hop is checked by `YachWebAccess.SSRF.destination/1`
  before it is requested.

  Bodies labelled `iso-8859-1`, `latin1` or `windows-1252` are decoded as windows-1252, as the
  WHATWG Encoding standard specifies. All bodies are then repaired to valid UTF-8.
  """

  alias YachWebAccess.{Extract, HTTP, SSRF, Store}

  @headers [
    {"user-agent", "yach_web_access/0.1"},
    {"accept", "text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.5"}
  ]

  @max_redirects 5

  @cp1252 %{
    0x80 => 0x20AC,
    0x82 => 0x201A,
    0x83 => 0x0192,
    0x84 => 0x201E,
    0x85 => 0x2026,
    0x86 => 0x2020,
    0x87 => 0x2021,
    0x88 => 0x02C6,
    0x89 => 0x2030,
    0x8A => 0x0160,
    0x8B => 0x2039,
    0x8C => 0x0152,
    0x8E => 0x017D,
    0x91 => 0x2018,
    0x92 => 0x2019,
    0x93 => 0x201C,
    0x94 => 0x201D,
    0x95 => 0x2022,
    0x96 => 0x2013,
    0x97 => 0x2014,
    0x98 => 0x02DC,
    0x99 => 0x2122,
    0x9A => 0x0161,
    0x9B => 0x203A,
    0x9C => 0x0153,
    0x9E => 0x017E,
    0x9F => 0x0178
  }

  @type page :: %{
          optional(:expires_at) => integer(),
          url: String.t(),
          title: String.t() | nil,
          text: String.t()
        }

  @doc "Reuses an unexpired page in the caller's store before fetching it."
  @spec cached_get(String.t(), :readable | :raw, pid()) :: {:ok, page()} | {:error, String.t()}
  def cached_get(url, mode, owner) do
    Store.cached_page(url, mode, owner) || __MODULE__.get(url, mode)
  end

  @doc "Fetches `url` and returns its final URL, title and text in `:readable` or `:raw` mode."
  @spec get(String.t(), :readable | :raw) :: {:ok, page()} | {:error, String.t()}
  def get(url, mode) do
    client = HTTP.client("", @headers, json: false, read_body?: &read_body?/1)

    with {:ok, final_url, env} <- follow(client, url, @max_redirects) do
      [type | params] = content_type(env)

      with {:ok, page} <- render(mode, kind(type), type, final_url, decode(env.body, params)) do
        if final_url == url and env.status == 200 and cacheable?(env) do
          {:ok, Map.put(page, :expires_at, System.monotonic_time(:second) + 60)}
        else
          {:ok, page}
        end
      end
    end
  end

  defp cacheable?(env) do
    Enum.all?(["cache-control", "set-cookie", "expires"], &is_nil(Tesla.get_header(env, &1)))
  end

  defp read_body?(env), do: env.status in 200..299 and kind(hd(content_type(env))) != :unsupported

  defp content_type(env) do
    (Tesla.get_header(env, "content-type") || "")
    |> String.downcase()
    |> String.split(";")
    |> Enum.map(&String.trim/1)
  end

  defp decode(nil, params), do: decode("", params)

  defp decode(body, params) do
    charset =
      Enum.find_value(params, fn
        "charset=" <> value -> String.trim(value, "\"")
        _ -> nil
      end)

    body =
      if charset in ["iso-8859-1", "latin1", "windows-1252"],
        do: for(<<byte <- body>>, into: "", do: <<Map.get(@cp1252, byte, byte)::utf8>>),
        else: body

    String.replace_invalid(body)
  end

  defp follow(_client, _url, redirects) when redirects < 0, do: {:error, "too many redirects"}

  defp follow(client, url, redirects) do
    uri = URI.parse(url)

    with {:ok, address} <- SSRF.destination(uri) do
      case Tesla.get(client, url, opts: [address: address]) do
        {:ok, %{status: status} = env} when status in [301, 302, 303, 307, 308] ->
          case Tesla.get_header(env, "location") do
            nil ->
              {:error, "redirect without location from #{url}"}

            location ->
              follow(client, uri |> URI.merge(location) |> URI.to_string(), redirects - 1)
          end

        {:ok, %{status: status} = env} when status in 200..299 ->
          {:ok, url, env}

        {:ok, %{status: status}} ->
          {:error, "HTTP #{status} from #{url}"}

        {:error, :response_too_large} ->
          {:error, "response exceeds 5 MiB at #{url}"}

        {:error, reason} ->
          {:error, "fetch failed for #{url}: #{inspect(reason)}"}
      end
    end
  end

  defp render(:readable, :html, _type, url, body) do
    case Extract.to_markdown(body, url) do
      %{markdown: ""} -> {:error, "no readable content at #{url}; try mode \"raw\""}
      %{title: title, markdown: markdown} -> {:ok, %{url: url, title: title, text: markdown}}
    end
  end

  defp render(_mode, kind, _type, url, body) when kind in [:html, :text],
    do: {:ok, %{url: url, title: nil, text: body}}

  defp render(_mode, :unsupported, type, url, _body),
    do: {:error, "unsupported content type #{type} at #{url}"}

  defp kind(type) when type in ["text/html", "application/xhtml+xml"], do: :html
  defp kind("text/" <> _), do: :text
  defp kind(type) when type in ["application/json", "application/javascript"], do: :text

  defp kind(type) do
    if String.ends_with?(type, ["+json", "xml"]), do: :text, else: :unsupported
  end
end
