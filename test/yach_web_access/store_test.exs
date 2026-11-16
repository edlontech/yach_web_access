defmodule YachWebAccess.StoreTest do
  use ExUnit.Case, async: false

  alias YachWebAccess.Store

  test "round-trips docs" do
    docs = [
      %{kind: :query, label: "query", url: nil, text: "results"},
      %{kind: :page, label: "page", url: "https://example.com", text: "content"}
    ]

    assert {:ok, ^docs} = docs |> Store.put() |> Store.get()
  end

  test "evicts the oldest past 50" do
    ids =
      for n <- 1..51,
          do: Store.put([%{kind: :query, label: "query", url: nil, text: Integer.to_string(n)}])

    assert :error = Store.get(hd(ids))
    assert {:ok, [%{text: "51"}]} = Store.get(List.last(ids))
  end

  test "unknown id" do
    assert Store.get("nope") == :error
  end
end
