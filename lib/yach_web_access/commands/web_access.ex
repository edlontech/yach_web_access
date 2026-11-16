defmodule YachWebAccess.Commands.WebAccess do
  @moduledoc "Reports where each web search API key comes from."
  @behaviour Yach.Command

  alias YachWebAccess.Credentials

  @impl true
  def name, do: "web-access"

  @impl true
  def description, do: "show where each web search API key comes from: status"

  @impl true
  def call(args, context) do
    case String.split(args) do
      ["status"] ->
        settings = Map.get(context, :settings, %{})
        lines = Enum.map_join(Credentials.providers(), "\n", &status(&1, settings))
        Yach.UI.notify(context, lines)
        :ok

      _ ->
        {:error, "usage: /web-access status (API keys are set in /plugins)"}
    end
  end

  defp status(provider, settings) do
    label =
      case Credentials.source(provider, settings) do
        :setting -> "setting (#{Credentials.setting(provider)})"
        :yach -> "yach keychain (yach.api_key.#{provider})"
        :env -> "env (#{Credentials.env_var(provider)})"
        nil when provider == :exa -> "keyless MCP"
        nil -> "not set"
      end

    "#{provider}: #{label}"
  end
end
