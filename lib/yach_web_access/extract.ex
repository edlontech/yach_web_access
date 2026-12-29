defmodule YachWebAccess.Extract do
  @moduledoc "Extracts a document title and main content as Markdown."

  @noise "footer, [role=banner], [role=navigation], " <>
           ".cookie-banner, #cookie-banner, .cookie-consent, #cookie-consent, " <>
           ".newsletter-signup, #newsletter-signup"

  @doc "Converts the preferred content root to Markdown, resolving links against the final URL if supplied."
  @spec to_markdown(String.t(), String.t() | nil) :: %{
          title: String.t() | nil,
          markdown: String.t()
        }
  def to_markdown(html, url \\ nil) do
    case Floki.parse_document(html) do
      {:ok, document} ->
        title = document |> Floki.find("title") |> Enum.take(1) |> Floki.text() |> String.trim()

        root =
          Enum.find_value(["article.markdown-body", "main", "article", "body"], document, fn
            selector ->
              case Floki.find(document, selector) do
                [{_, _, children} | _] -> children
                [] -> nil
              end
          end)

        base = base_url(url)

        markdown =
          root
          |> Floki.filter_out(@noise)
          |> Floki.traverse_and_update(&prepare(&1, base))
          |> Floki.raw_html()
          |> Html2Markdown.convert()
          |> String.trim()

        %{title: if(title == "", do: nil, else: title), markdown: markdown}

      {:error, _reason} ->
        %{title: nil, markdown: ""}
    end
  end

  defp base_url(nil), do: nil

  defp base_url(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} = base when scheme in ["http", "https"] and host != nil ->
        base

      _ ->
        nil
    end
  end

  defp prepare({"pre", _, _} = pre, _base), do: normalize_pre(pre, nil)

  defp prepare({"div", attrs, children}, _base) do
    children =
      case language(attrs) do
        nil -> children
        lang -> Enum.map(children, &normalize_pre(&1, lang))
      end

    {"div", attrs, children}
  end

  defp prepare({tag, attrs, children}, %URI{} = base) when tag in ["a", "img"] do
    key = if tag == "a", do: "href", else: "src"

    attrs =
      Enum.map(attrs, fn
        {^key, value} ->
          case value |> String.trim() |> URI.parse() do
            %URI{scheme: nil} = target -> {key, base |> URI.merge(target) |> URI.to_string()}
            _absolute -> {key, value}
          end

        attr ->
          attr
      end)

    {tag, attrs, children}
  end

  defp prepare(node, _base), do: node

  defp normalize_pre({"pre", attrs, [{"code", code_attrs, children}]} = pre, fallback) do
    case language(code_attrs) || language(attrs) || fallback do
      nil -> pre
      lang -> fenced_code(lang, children)
    end
  end

  defp normalize_pre({"pre", attrs, children} = pre, fallback) do
    case language(attrs) || fallback do
      nil -> pre
      lang -> fenced_code(lang, children)
    end
  end

  defp normalize_pre(node, _fallback), do: node

  # The converter recognizes a pre whose only child is a code element with just a class.
  defp fenced_code(lang, children),
    do: {"pre", [], [{"code", [{"class", "language-#{lang}"}], children}]}

  defp language(attrs) do
    class = List.keyfind(attrs, "class", 0, {"class", ""}) |> elem(1)

    case Regex.run(~r/(?:^|\s)(?:language-|highlight-source-|makeup\s+)(\w+)(?=\s|$)/, class) do
      [_, lang] -> lang
      nil -> nil
    end
  end
end
