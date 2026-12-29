defmodule YachWebAccess.Search.Provider do
  @moduledoc "Contract every web search provider implements."

  @type result :: %{title: String.t(), url: String.t(), snippet: String.t()}
  @typedoc "A search response, with an optional warning when a requested filter was ignored."
  @type response :: %{
          required(:answer) => String.t() | nil,
          required(:results) => [result()],
          optional(:warning) => String.t()
        }
  @type opts :: [
          num_results: pos_integer(),
          recency: :day | :week | :month | :year | nil,
          domains: [String.t()],
          settings: map(),
          server: pid()
        ]

  @doc "Returns the provider id used in tool arguments and config."
  @callback name() :: String.t()

  @doc "Returns whether the provider can serve a search with the keys reachable from `opts`."
  @callback available?(opts()) :: boolean()

  @doc "Searches the web for `query`."
  @callback search(String.t(), opts()) :: {:ok, response()} | {:error, String.t()}

  @doc false
  def list(value) when is_list(value), do: value
  def list(_value), do: []

  @doc false
  def text(value, default \\ "")
  def text(value, _default) when is_binary(value), do: value
  def text(_value, default), do: default

  @doc "Returns the error for a keyed provider without a credential."
  @spec missing_key(YachWebAccess.Credentials.provider()) :: {:error, String.t()}
  def missing_key(provider),
    do:
      {:error,
       "#{provider} needs an API key: set #{YachWebAccess.Credentials.setting(provider)} in /plugins or #{YachWebAccess.Credentials.env_var(provider)}"}

  @doc """
  Formats a failed Tesla result as an error, redacting `key` and capping the body at
  300 valid UTF-8 characters.
  """
  @spec http_error(String.t(), Tesla.Env.result(), String.t() | nil) :: {:error, String.t()}
  def http_error(name, {:ok, %{status: status, body: body}}, key) do
    body = if is_binary(body), do: String.replace_invalid(body), else: JSON.encode!(body)
    {:error, "#{name} HTTP #{status}: #{body |> redact(key) |> String.slice(0, 300)}"}
  end

  def http_error(name, {:error, reason}, key), do: request_error(name, inspect(reason), key)

  @doc false
  def request_error(name, message, key),
    do: {:error, "#{name} request failed: #{message |> redact(key) |> String.slice(0, 300)}"}

  defp redact(text, nil), do: text
  defp redact(text, key), do: String.replace(text, key, "[redacted]")
end
