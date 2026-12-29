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

  test "evicts by bytes as well as result count" do
    text = :binary.copy("x", 4 * 1024 * 1024)
    doc = %{kind: :page, label: "page", url: "https://example.com", text: text}
    first = Store.put([doc])
    last = Store.put(List.duplicate(doc, 15))
    assert :error = Store.get(first)
    assert {:ok, _} = Store.get(last)
    assert {:error, _} = Store.put(List.duplicate(doc, 17))
    assert {:ok, _} = Store.get(last)
  end

  test "an expired page is not reused even if its response is retained" do
    page = %{
      url: "https://example.com",
      title: nil,
      text: "old",
      expires_at: System.monotonic_time(:second) - 1
    }

    doc = Store.page_doc(page.url, page, :readable, self())
    id = Store.put([doc])
    assert Store.cached_page(page.url, :readable, self()) == nil
    assert {:ok, [^doc]} = Store.get(id)
  end

  test "unknown id" do
    assert Store.get("nope") == :error
  end
end
