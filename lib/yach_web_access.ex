defmodule YachWebAccess do
  @moduledoc "Yach plugin for web search, page fetching, and stored content retrieval."
  @behaviour Yach.Plugin

  @impl true
  def manifest do
    %{
      tools: [
        YachWebAccess.Tools.WebSearch,
        YachWebAccess.Tools.FetchContent,
        YachWebAccess.Tools.GetSearchContent
      ],
      commands: [YachWebAccess.Commands.WebAccess],
      settings: [
        %{
          key: "provider",
          type: {:enum, ["auto" | YachWebAccess.Search.providers()]},
          default: "auto",
          doc:
            "search provider when the model names none; auto tries available providers, including keyless Exa"
        },
        %{
          key: "num_results",
          type: :pos_integer,
          default: 5,
          doc: "results per query when the model asks for no number, at most 20"
        }
        | for provider <- YachWebAccess.Credentials.providers() do
            %{
              key: YachWebAccess.Credentials.setting(provider),
              type: :secret,
              doc: "#{provider} API key"
            }
          end
      ]
    }
  end
end
