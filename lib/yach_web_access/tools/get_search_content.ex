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
        "Page through or search stored content by responseId. Use [query:N] or [url:N] as the zero-based queryIndex or urlIndex. findText merges nearby matches within limit.",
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
         "unknown responseId (up to 50 results or 64 MiB retained, lost on plugin restart)"}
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
          query = args["query"]
          folded = String.downcase(query)

          Enum.find(queries, &(&1.label == query)) ||
            Enum.find(queries, &(String.downcase(&1.label) == folded))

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

    {ranges, missing} =
      terms
      |> Enum.flat_map(fn term ->
        regex = Regex.compile!(Regex.escape(term), flags)

        case find_matches(regex, doc.text) do
          [] -> ["no match for \"#{term}\" (length #{length})"]
          matches -> Enum.map(matches, &passage_range(doc.text, length, &1))
        end
      end)
      |> Enum.split_with(&is_tuple/1)

    limit = min(Map.get(args, "limit", 8000), 8000)
    label = String.slice(doc.label, 0, limit)
    remaining = limit - String.length(label)
    sections = merge_ranges(ranges) ++ missing

    {parts, _, _} =
      Enum.reduce_while(sections, {[label], "\n\n", remaining}, fn section, {parts, sep, left} ->
        budget = left - byte_size(sep)

        case render_section(section, doc.text, length, budget) do
          "" -> {:halt, {parts, sep, left}}
          body -> {:cont, {[body, sep | parts], "\n...\n", budget - String.length(body)}}
        end
      end)

    {:ok, IO.iodata_to_binary(Enum.reverse(parts))}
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

  defp find_matches(regex, text) do
    Stream.unfold(0, fn offset ->
      case Regex.run(regex, text, return: :index, offset: offset) do
        [{start, size}] -> {{start, start + size}, start + size}
        nil -> nil
      end
    end)
    |> Enum.take(5)
  end

  defp passage_range(text, length, {byte_start, byte_stop}) do
    start = String.length(binary_part(text, 0, byte_start))
    stop = String.length(binary_part(text, 0, byte_stop))

    # A literal can start inside a grapheme, such as a combining accent.
    {prefix, _} = String.split_at(text, start)
    start = if byte_size(prefix) > byte_start, do: start - 1, else: start

    {max(start - 300, 0), min(stop + 300, length), start}
  end

  defp merge_ranges(ranges) do
    ranges
    |> Enum.sort()
    |> Enum.reduce([], fn
      {start, stop, hit}, [{prev_start, prev_stop, prev_hit} | rest] when start <= prev_stop ->
        [{prev_start, max(stop, prev_stop), min(hit, prev_hit)} | rest]

      range, acc ->
        [range | acc]
    end)
    |> Enum.reverse()
  end

  defp render_section(_, _, _, budget) when budget <= 0, do: ""

  defp render_section({start, stop, hit}, text, length, budget) do
    available = budget - byte_size("chars #{stop}-#{stop} of #{length}\n\n")

    if available > 0 do
      start = max(start, hit - div(available, 2)) |> min(max(start, stop - available))
      stop = min(stop, start + available)
      "chars #{start}-#{stop} of #{length}\n\n" <> String.slice(text, start, stop - start)
    else
      ""
    end
  end

  defp render_section(message, _, _, budget), do: String.slice(message, 0, budget)
end
