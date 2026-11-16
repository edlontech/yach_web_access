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
      commands: [YachWebAccess.Commands.WebAccess]
    }
  end
end
