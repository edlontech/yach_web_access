defmodule YachWebAccess.Format do
  @moduledoc "Formats short tool outputs."

  @doc "Caps text to a character budget and points to the full result when truncated."
  @spec cap(String.t(), pos_integer(), String.t()) :: String.t()
  def cap(text, budget, response_id) do
    total = String.length(text)

    if total <= budget do
      text
    else
      String.slice(text, 0, budget) <>
        "\n[truncated, #{total} chars total; use get_search_content with responseId #{response_id}]"
    end
  end
end
