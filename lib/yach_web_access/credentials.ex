defmodule YachWebAccess.Credentials do
  @moduledoc "Resolves and stores provider credentials."

  require Logger

  @type provider :: :exa | :openai | :perplexity | :brave
  @type source :: :web_access | :yach | :env | nil

  @doc "Returns providers in automatic selection order."
  @spec providers() :: [provider()]
  def providers, do: [:exa, :openai, :perplexity, :brave]

  @doc "Returns the environment variable for a provider."
  @spec env_var(provider()) :: String.t()
  def env_var(:exa), do: "EXA_API_KEY"
  def env_var(:openai), do: "OPENAI_API_KEY"
  def env_var(:perplexity), do: "PERPLEXITY_API_KEY"
  def env_var(:brave), do: "BRAVE_API_KEY"

  @doc "Returns the cached provider key, resolving it on first access."
  @spec fetch(provider()) :: {:ok, String.t()} | :error
  def fetch(provider) do
    case lookup(provider) do
      {nil, nil} -> :error
      {key, _source} -> {:ok, key}
    end
  end

  @doc "Returns the source of the cached provider key."
  @spec source(provider()) :: source()
  def source(provider), do: elem(lookup(provider), 1)

  @doc "Stores a key under the plugin label and updates the cache."
  @spec put(provider(), String.t()) :: :ok | {:error, String.t()}
  def put(provider, key) do
    if String.trim(key) == "" do
      {:error, "API key cannot be blank"}
    else
      :global.trans(
        {{__MODULE__, provider}, self()},
        fn ->
          service = "yach.web_access.#{provider}"

          case HushOsKeychain.put(service, key) do
            :ok -> :persistent_term.put({__MODULE__, provider}, {key, :web_access})
            {:error, reason} -> {:error, HushOsKeychain.format_error(reason, service)}
          end
        end,
        [node()]
      )
    end
  end

  defp lookup(provider) do
    case :persistent_term.get({__MODULE__, provider}, :missing) do
      :missing ->
        :global.trans(
          {{__MODULE__, provider}, self()},
          fn ->
            case :persistent_term.get({__MODULE__, provider}, :missing) do
              :missing ->
                result = resolve(provider)
                :persistent_term.put({__MODULE__, provider}, result)
                result

              result ->
                result
            end
          end,
          [node()]
        )

      result ->
        result
    end
  end

  defp resolve(provider) do
    keychain("yach.web_access.#{provider}", :web_access) ||
      keychain("yach.api_key.#{provider}", :yach) ||
      env(provider)
  end

  defp keychain(service, source) do
    case HushOsKeychain.fetch(service) do
      {:ok, key} ->
        {key, source}

      {:error, :not_found} ->
        nil

      {:error, {:unavailable, _}} ->
        nil

      {:error, reason} ->
        Logger.warning(HushOsKeychain.format_error(reason, service))
        nil
    end
  end

  defp env(provider) do
    case System.get_env(env_var(provider)) do
      nil -> {nil, nil}
      key -> if String.trim(key) == "", do: {nil, nil}, else: {key, :env}
    end
  end
end
