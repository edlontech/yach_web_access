defmodule YachWebAccess.ParallelTest do
  use ExUnit.Case, async: true

  test "keeps order and converts timeouts" do
    assert YachWebAccess.Parallel.map(
             [1, 2, 3],
             fn
               2 ->
                 Process.sleep(100)
                 {:ok, 2}

               n ->
                 {:ok, n}
             end,
             timeout: 10
           ) == [{1, {:ok, 1}}, {2, {:error, "timed out"}}, {3, {:ok, 3}}]
  end
end
