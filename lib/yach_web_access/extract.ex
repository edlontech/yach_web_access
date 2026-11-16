defmodule YachWebAccess.Extract do
  @moduledoc "Extracts a document title and main content as Markdown."

  @doc "Converts the preferred content root of an HTML document to Markdown."
  @spec to_markdown(String.t()) :: %{title: String.t() | nil, markdown: String.t()}
  def to_markdown(html) do
    case Floki.parse_document(html) do
      {:ok, document} ->
        title = document |> Floki.find("title") |> Enum.take(1) |> Floki.text() |> String.trim()

        root =
          Enum.find_value(["main", "article", "body"], document, fn selector ->
            case Floki.find(document, selector) do
              [node | _] -> [node]
              [] -> nil
            end
          end)

        markdown =
          root
          |> Floki.raw_html()
          |> Html2Markdown.convert(%{normalize_whitespace: true})
          |> String.trim()

        %{title: if(title == "", do: nil, else: title), markdown: markdown}

      {:error, _reason} ->
        %{title: nil, markdown: ""}
    end
  end
end
