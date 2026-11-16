defmodule YachWebAccess.Commands.WebAccess do
  @moduledoc "Stores web search keys and reports their sources."
  @behaviour Yach.Command

  alias YachWebAccess.Credentials

  @impl true
  def name, do: "web-access"

  @impl true
  def description, do: "store web search API keys or show their status: key <provider> | status"

  @impl true
  def call(args, context) do
    case String.split(args) do
      ["key", provider] ->
        provider = String.downcase(provider)

        case Enum.find(Credentials.providers(), &(Atom.to_string(&1) == provider)) do
          nil -> usage()
          provider -> save(provider, context)
        end

      ["status"] ->
        lines = Enum.map_join(Credentials.providers(), "\n", &status/1)
        Yach.UI.notify(context, lines)
        :ok

      _ ->
        usage()
    end
  end

  defp save(provider, context) do
    prompt = "API key for #{provider} (stored in the OS keychain as yach.web_access.#{provider})"

    with {:ok, key} <- Yach.UI.input(context, prompt, []),
         :ok <- Credentials.put(provider, key) do
      Yach.UI.notify(context, "Saved the #{provider} key to the keychain.")
      :ok
    else
      {:error, reason} -> {:error, "no key saved: #{reason}"}
    end
  end

  defp status(provider) do
    label =
      case Credentials.source(provider) do
        :web_access -> "keychain (yach.web_access.#{provider})"
        :yach -> "yach keychain (yach.api_key.#{provider})"
        :env -> "env (#{Credentials.env_var(provider)})"
        nil when provider == :exa -> "keyless MCP"
        nil -> "not set"
      end

    "#{provider}: #{label}"
  end

  defp usage, do: {:error, "usage: /web-access key <exa|openai|perplexity|brave> | status"}
end
