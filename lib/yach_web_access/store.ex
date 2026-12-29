defmodule YachWebAccess.Store do
  @moduledoc "Stores up to 50 recent results with a 64 MiB payload budget."
  use GenServer

  @max_bytes 64 * 1024 * 1024
  @type doc :: %{kind: :query | :page, label: String.t(), url: String.t() | nil, text: String.t()}

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Builds a page document with reuse metadata for eligible responses."
  def page_doc(url, page, mode, owner) do
    doc = %{kind: :page, label: url, url: page.url, text: page.text}

    case page do
      %{expires_at: deadline} ->
        Map.merge(doc, %{cache: {owner, mode, url}, expires_at: deadline, title: page.title})

      _ ->
        doc
    end
  end

  @doc "Reuses only the original session's unexpired page, without extending its lifetime."
  def cached_page(url, mode, owner) do
    key = {owner, mode, url}
    now = System.monotonic_time(:second)

    with [{^key, id, deadline}] when deadline > now <- :ets.lookup(__MODULE__, key),
         {:ok, docs} <- get(id),
         doc when not is_nil(doc) <- Enum.find(docs, &(&1[:cache] == key)) do
      {:ok, Map.take(doc, [:url, :title, :text, :expires_at])}
    else
      _ -> nil
    end
  end

  @doc "Stores documents and returns their response ID."
  @spec put([doc()]) :: String.t() | {:error, String.t()}
  def put(docs) do
    size = :erlang.external_size(docs)

    if size > @max_bytes,
      do: {:error, "result exceeds 64 MiB; request fewer pages"},
      else: GenServer.call(__MODULE__, {:put, docs, size})
  end

  @doc "Retrieves documents by response ID."
  @spec get(String.t()) :: {:ok, [doc()]} | :error
  def get(id) do
    case :ets.lookup(__MODULE__, id) do
      [{^id, docs}] -> {:ok, docs}
      [] -> :error
    end
  end

  @impl true
  def init(:ok) do
    :ets.new(__MODULE__, [:named_table, :protected, :set])
    {:ok, {:queue.new(), 0}}
  end

  @impl true
  def handle_call({:put, docs, size}, _from, {queue, bytes}) do
    id = :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
    {queue, bytes} = evict(queue, bytes + size)
    true = :ets.insert_new(__MODULE__, {id, docs})

    for %{cache: key, expires_at: deadline} <- docs do
      :ets.insert(__MODULE__, {key, id, deadline})
    end

    {:reply, id, {:queue.in({id, size}, queue), bytes}}
  end

  defp evict(queue, bytes) do
    if :queue.len(queue) >= 50 or bytes > @max_bytes do
      {{:value, {oldest, size}}, queue} = :queue.out(queue)
      :ets.delete(__MODULE__, oldest)
      :ets.match_delete(__MODULE__, {:_, oldest, :_})
      evict(queue, bytes - size)
    else
      {queue, bytes}
    end
  end
end
