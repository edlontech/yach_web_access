defmodule YachWebAccess.Tools.GetSearchContent do
  @moduledoc "Pages through or searches stored web content."
  @behaviour Yach.Tool

  alias YachWebAccess.Store

  @impl true
  def spec do
    term = %{"type" => "string", "minLength" => 1, "maxLength" => 500}

    %{
      name: "get_search_content",
      description:
        "Page through or search stored content from web_search or fetch_content by responseId.",
      parameters: %{
        "type" => "object",
        "required" => ["responseId"],
        "properties" => %{
          "responseId" => %{"type" => "string"},
          "query" => %{"type" => "string"},
          "queryIndex" => %{"type" => "integer", "minimum" => 0},
          "url" => %{"type" => "string"},
          "urlIndex" => %{"type" => "integer", "minimum" => 0},
          "offset" => %{"type" => "integer", "minimum" => 0},
          "limit" => %{
            "type" => "integer",
            "minimum" => 1,
            "description" => "characters, default and max 8000"
          },
          "findText" => %{
            "anyOf" => [
              term,
              %{"type" => "array", "items" => term, "minItems" => 1, "maxItems" => 10}
            ]
          },
          "findMode" => %{"type" => "string", "enum" => ["exact", "case-insensitive"]}
        }
      }
    }
  end

  @impl true
  def call(%{"responseId" => id} = args, _) when is_binary(id) and id != "" do
    with :ok <- validate(args),
         {:ok, docs} <- lookup(id),
         {:ok, doc} <- select(docs, args) do
      render(doc, args)
    end
  end

  def call(_, _), do: {:error, "responseId is required"}

  defp lookup(id) do
    case Store.get(id) do
      {:ok, docs} ->
        {:ok, docs}

      :error ->
        {:error,
         "unknown responseId (only the last 50 results are kept, and they are lost on plugin restart)"}
    end
  end

  defp validate(args) do
    cond do
      Enum.any?(["query", "url"], fn key ->
        Map.has_key?(args, key) and not is_binary(args[key])
      end) ->
        {:error, "query and url must be strings"}

      Enum.any?(["queryIndex", "urlIndex", "offset"], fn key ->
        Map.has_key?(args, key) and (not is_integer(args[key]) or args[key] < 0)
      end) ->
        {:error, "indices and offset must be non-negative integers"}

      Map.has_key?(args, "limit") and (not is_integer(args["limit"]) or args["limit"] < 1) ->
        {:error, "limit must be a positive integer"}

      Map.get(args, "findMode", "case-insensitive") not in ["exact", "case-insensitive"] ->
        {:error, "findMode must be exact or case-insensitive"}

      Map.has_key?(args, "findText") and not valid_terms?(args["findText"]) ->
        {:error, "findText must contain 1 to 10 strings of 1 to 500 characters"}

      true ->
        :ok
    end
  end

  defp valid_terms?(term) when is_binary(term), do: String.length(term) in 1..500

  defp valid_terms?(terms) when is_list(terms),
    do: length(terms) in 1..10 and Enum.all?(terms, &valid_term?/1)

  defp valid_terms?(_), do: false
  defp valid_term?(term), do: is_binary(term) and String.length(term) in 1..500

  defp select(docs, args) do
    queries = Enum.filter(docs, &(&1.kind == :query))
    pages = Enum.filter(docs, &(&1.kind == :page))

    doc =
      cond do
        Map.has_key?(args, "query") ->
          Enum.find(queries, &(String.downcase(&1.label) == String.downcase(args["query"])))

        Map.has_key?(args, "queryIndex") ->
          Enum.at(queries, args["queryIndex"])

        Map.has_key?(args, "url") ->
          Enum.find(pages, &(&1.label == args["url"] or &1.url == args["url"]))

        Map.has_key?(args, "urlIndex") ->
          Enum.at(pages, args["urlIndex"])

        true ->
          List.first(docs)
      end

    if doc do
      {:ok, doc}
    else
      available =
        Enum.map_join(Enum.with_index(queries), "\n", fn {d, i} -> "query #{i}: #{d.label}" end)

      urls = Enum.map_join(Enum.with_index(pages), "\n", fn {d, i} -> "url #{i}: #{d.label}" end)

      {:error,
       "no matching document\n" <> Enum.join(Enum.reject([available, urls], &(&1 == "")), "\n")}
    end
  end

  defp render(doc, %{"findText" => terms} = args) do
    terms = if is_list(terms), do: terms, else: [terms]
    length = String.length(doc.text)
    flags = if Map.get(args, "findMode", "case-insensitive") == "exact", do: "u", else: "ui"

    output =
      Enum.map_join(terms, "\n...\n", fn term ->
        regex = Regex.compile!(Regex.escape(term), flags)
        matches = Regex.scan(regex, doc.text, return: :index) |> Enum.take(5)

        if matches == [] do
          "no match for \"#{term}\" (length #{length})"
        else
          Enum.map_join(matches, "\n...\n", fn [{byte_offset, byte_length}] ->
            prefix = binary_part(doc.text, 0, byte_offset)
            match = binary_part(doc.text, byte_offset, byte_length)
            start = max(String.length(prefix) - 300, 0)

            String.slice(
              doc.text,
              start,
              String.length(prefix) - start + String.length(match) + 300
            )
          end)
        end
      end)

    {:ok, doc.label <> "\n\n" <> output}
  end

  defp render(doc, args) do
    offset = Map.get(args, "offset", 0)
    limit = min(Map.get(args, "limit", 8000), 8000)
    length = String.length(doc.text)

    if offset >= length do
      {:error, "offset #{offset} is past the end (length #{length})"}
    else
      stop = min(offset + limit, length)
      more = if stop < length, do: "\n[more: call again with offset #{stop}]", else: ""

      {:ok,
       "#{doc.label}\nchars #{offset}-#{stop} of #{length}\n\n#{String.slice(doc.text, offset, limit)}#{more}"}
    end
  end
end
