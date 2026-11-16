defmodule YachWebAccess.Credentials do
  @moduledoc """
  Resolves provider API keys.

  A key comes from the plugin's `<provider>_api_key` setting, which the user
  enters in `/plugins`, then from the key Yach itself stores for the provider
  (`yach.api_key.<provider>` in the OS keychain), then from the provider's
  environment variable. The setting is read from the settings map of each
  call, so a change applies at once; the two fallbacks are resolved once per
  node. The plugin never writes to the keychain.
  """

  require Logger

  @type provider :: :exa | :openai | :perplexity | :brave
  @type source :: :setting | :yach | :env | nil

  @doc "Returns providers in automatic selection order."
  @spec providers() :: [provider()]
  def providers, do: [:exa, :openai, :perplexity, :brave]

  @doc "Returns the environment variable for a provider."
  @spec env_var(provider()) :: String.t()
  def env_var(:exa), do: "EXA_API_KEY"
  def env_var(:openai), do: "OPENAI_API_KEY"
  def env_var(:perplexity), do: "PERPLEXITY_API_KEY"
  def env_var(:brave), do: "BRAVE_API_KEY"

  @doc "Returns the name of the setting that holds a provider's key."
  @spec setting(provider()) :: String.t()
  def setting(provider), do: "#{provider}_api_key"

  @doc "Returns the provider key for a call whose context has `settings`."
  @spec fetch(provider(), map() | nil) :: {:ok, String.t()} | :error
  def fetch(provider, settings) do
    case lookup(provider, settings) do
      {nil, nil} -> :error
      {key, _source} -> {:ok, key}
    end
  end

  @doc "Returns where the provider key comes from."
  @spec source(provider(), map() | nil) :: source()
  def source(provider, settings), do: elem(lookup(provider, settings), 1)

  defp lookup(provider, settings) do
    case is_map(settings) && settings[setting(provider)] do
      key when is_binary(key) ->
        if String.trim(key) == "", do: fallback(provider), else: {key, :setting}

      _unset ->
        fallback(provider)
    end
  end

  defp fallback(provider) do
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

  defp resolve(provider), do: keychain("yach.api_key.#{provider}", :yach) || env(provider)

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
