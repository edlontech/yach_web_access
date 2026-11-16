defmodule YachWebAccess.Parallel do
  @moduledoc "Runs independent operations concurrently while preserving input order."

  @doc "Maps items concurrently, returning a timeout error for tasks that take too long."
  @spec map([term()], (term() -> {:ok, term()} | {:error, String.t()}), keyword()) ::
          [{term(), {:ok, term()} | {:error, String.t()}}]
  def map(items, fun, opts \\ []) do
    results =
      Task.async_stream(items, fun,
        max_concurrency: 4,
        timeout: Keyword.get(opts, :timeout, 60_000),
        on_timeout: :kill_task,
        ordered: true
      )

    Enum.zip_with(items, results, fn
      item, {:ok, result} -> {item, result}
      item, {:exit, :timeout} -> {item, {:error, "timed out"}}
    end)
  end
end
