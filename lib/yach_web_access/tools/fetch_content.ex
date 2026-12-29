defmodule YachWebAccess.Tools.FetchContent do
  @moduledoc "Fetches and stores web pages for later retrieval."
  @behaviour Yach.Tool

  alias YachWebAccess.{Fetch, Format, Parallel, Store}

  @impl true
  def spec do
    %{
      name: "fetch_content",
      description:
        "Fetch web pages as readable markdown (default) or raw text. Full content is stored for get_search_content by responseId.",
      parameters: %{
        "type" => "object",
        "properties" => %{
          "url" => %{"type" => "string"},
          "urls" => %{"type" => "array", "items" => %{"type" => "string"}},
          "mode" => %{"type" => "string", "enum" => ["readable", "raw"]}
        }
      }
    }
  end

  @impl true
  def call(args, context) when is_map(args) do
    urls = urls(args)
    mode = Map.get(args, "mode", "readable")

    cond do
      urls == [] ->
        {:error, "url or urls is required"}

      length(urls) > 10 ->
        {:error, "at most 10 urls per call"}

      mode not in ["readable", "raw"] ->
        {:error, "mode must be readable or raw"}

      true ->
        fetch(urls, if(mode == "raw", do: :raw, else: :readable), context[:server] || self())
    end
  end

  def call(_, _), do: {:error, "url or urls is required"}

  defp urls(args) do
    single = if is_binary(args["url"]), do: [args["url"]], else: []
    multiple = if is_list(args["urls"]), do: args["urls"], else: []

    (single ++ multiple)
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp fetch(urls, mode, owner) do
    results = Parallel.map(urls, &Fetch.cached_get(&1, mode, owner))

    docs =
      for {url, {:ok, page}} <- results do
        Store.page_doc(url, page, mode, owner)
      end

    if docs == [] do
      {:error,
       Enum.map_join(results, "\n", fn {url, {:error, reason}} -> "#{url}: #{reason}" end)}
    else
      with id when is_binary(id) <- Store.put(docs) do
        indices = docs |> Enum.map(& &1.label) |> Enum.with_index() |> Map.new()
        budget = div(8000, length(docs))

        output =
          Enum.map_join(results, fn
            {url, {:ok, page}} ->
              "\n[url:#{indices[url]}]\n## #{page.title || url}\n#{page.url}\n#{Format.cap(page.text, budget, id)}\n"

            {url, {:error, reason}} ->
              "\n## #{url}\nfailed: #{reason}\n"
          end)

        {:ok, "responseId: #{id}\n" <> output}
      end
    end
  end
end
