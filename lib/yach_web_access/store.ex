defmodule YachWebAccess.Store do
  @moduledoc "Stores recent full web access results in memory."
  use GenServer

  @type doc :: %{kind: :query | :page, label: String.t(), url: String.t() | nil, text: String.t()}

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Stores documents and returns their response ID."
  @spec put([doc()]) :: String.t()
  def put(docs), do: GenServer.call(__MODULE__, {:put, docs})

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
    {:ok, :queue.new()}
  end

  @impl true
  def handle_call({:put, docs}, _from, queue) do
    id = :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
    true = :ets.insert_new(__MODULE__, {id, docs})
    queue = :queue.in(id, queue)

    queue =
      if :queue.len(queue) > 50 do
        {{:value, oldest}, queue} = :queue.out(queue)
        true = :ets.delete(__MODULE__, oldest)
        queue
      else
        queue
      end

    {:reply, id, queue}
  end
end
