defmodule YachWebAccess.Commands.WebAccess do
  @moduledoc "Reports where each web search API key comes from."
  @behaviour Yach.Command

  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.OpenAI

  @impl true
  def name, do: "web-access"

  @impl true
  def description, do: "show where each web search API key comes from: status"

  @impl true
  def call(args, context) do
    case String.split(args) do
      ["status"] ->
        lines = Enum.map_join(Credentials.providers(), "\n", &status(&1, context))
        Yach.UI.notify(context, lines)
        :ok

      _ ->
        {:error, "usage: /web-access status (API keys are set in /plugins)"}
    end
  end

  defp status(provider, context) do
    label =
      case Credentials.source(provider, Map.get(context, :settings, %{})) do
        :setting -> "setting (#{Credentials.setting(provider)})"
        :yach -> "yach keychain (yach.api_key.#{provider})"
        :env -> "env (#{Credentials.env_var(provider)})"
        nil when provider == :exa -> "keyless MCP"
        nil when provider == :openai -> openai_plan(context)
        nil -> "not set"
      end

    "#{provider}: #{label}"
  end

  defp openai_plan(context),
    do: if(OpenAI.chatgpt?(context[:server]), do: "ChatGPT plan (/login)", else: "not set")
end
