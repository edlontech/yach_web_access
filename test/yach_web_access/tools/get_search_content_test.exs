defmodule YachWebAccess.Tools.GetSearchContentTest do
  use ExUnit.Case, async: true
  alias YachWebAccess.{Store, Tools.GetSearchContent}

  test "slices by offset and limit with a more marker" do
    id = Store.put([%{kind: :query, label: "query", url: nil, text: "abcdef"}])

    assert {:ok, "query\nchars 1-4 of 6\n\nbcd\n[more: call again with offset 4]"} =
             GetSearchContent.call(%{"responseId" => id, "offset" => 1, "limit" => 3}, %{})
  end

  test "offset past the end is an error naming the length" do
    id = Store.put([%{kind: :query, label: "q", url: nil, text: "abc"}])

    assert {:error, "offset 3 is past the end (length 3)"} =
             GetSearchContent.call(%{"responseId" => id, "offset" => 3}, %{})
  end

  test "selects by query, queryIndex, url and urlIndex" do
    id =
      Store.put([
        %{kind: :query, label: "First", url: nil, text: "one"},
        %{kind: :query, label: "Second", url: nil, text: "two"},
        %{kind: :page, label: "page", url: "final", text: "three"},
        %{kind: :page, label: "other", url: "other-url", text: "four"}
      ])

    for {selector, expected} <- [
          {%{"query" => "fIRST"}, "one"},
          {%{"queryIndex" => 1}, "two"},
          {%{"url" => "final"}, "three"},
          {%{"url" => "page"}, "three"},
          {%{"urlIndex" => 1}, "four"}
        ] do
      assert {:ok, output} = GetSearchContent.call(Map.put(selector, "responseId", id), %{})
      assert output =~ expected
    end
  end

  test "prefers an exact query label before a case-insensitive match" do
    id =
      Store.put([
        %{kind: :query, label: "US", url: nil, text: "country"},
        %{kind: :query, label: "us", url: nil, text: "pronoun"}
      ])

    for {query, expected} <- [{"US", "country"}, {"us", "pronoun"}, {"Us", "country"}] do
      assert {:ok, output} = GetSearchContent.call(%{"responseId" => id, "query" => query}, %{})
      assert output =~ expected
    end
  end

  test "bad selector lists available docs" do
    id =
      Store.put([
        %{kind: :query, label: "q", url: nil, text: "x"},
        %{kind: :page, label: "p", url: "p", text: "x"}
      ])

    assert {:error, message} = GetSearchContent.call(%{"responseId" => id, "urlIndex" => 9}, %{})
    assert message =~ "query 0: q"
    assert message =~ "url 0: p"
  end

  test "unknown responseId explains retention and missing IDs fail" do
    assert {:error,
            "unknown responseId (up to 50 results or 64 MiB retained, lost on plugin restart)"} =
             GetSearchContent.call(%{"responseId" => "unknown"}, %{})

    assert {:error, "responseId is required"} = GetSearchContent.call(%{}, %{})
    assert {:error, "responseId is required"} = GetSearchContent.call(nil, %{})
  end

  test "findText matches literally" do
    id = Store.put([%{kind: :query, label: "q", url: nil, text: "a(b)*c?"}])

    assert {:ok, found} =
             GetSearchContent.call(%{"responseId" => id, "findText" => "a(b)*c?"}, %{})

    assert found =~ "a(b)*c?"
    assert {:ok, missing} = GetSearchContent.call(%{"responseId" => id, "findText" => ".*"}, %{})
    assert missing =~ "no match for \".*\""
  end

  test "findText is case-insensitive by default and exact on request" do
    id = Store.put([%{kind: :query, label: "q", url: nil, text: "Hello"}])
    assert {:ok, found} = GetSearchContent.call(%{"responseId" => id, "findText" => "hello"}, %{})
    assert found =~ "Hello"

    assert {:ok, missing} =
             GetSearchContent.call(
               %{"responseId" => id, "findText" => "hello", "findMode" => "exact"},
               %{}
             )

    assert missing =~ "no match"
  end

  test "slices and passages count characters" do
    id = Store.put([%{kind: :query, label: "q", url: nil, text: "é中😀abc"}])

    assert {:ok, output} =
             GetSearchContent.call(%{"responseId" => id, "offset" => 1, "limit" => 3}, %{})

    assert output =~ "\n\n中😀a\n"
    assert {:ok, passage} = GetSearchContent.call(%{"responseId" => id, "findText" => "😀"}, %{})
    assert String.valid?(passage)
    assert passage =~ "é中😀abc"
  end

  test "findText applies one character budget to the whole response" do
    terms = Enum.map(1..10, &"[term#{&1}]")
    text = Enum.join(terms ++ terms, String.duplicate("é", 601))
    id = Store.put([%{kind: :query, label: "界", url: nil, text: text}])
    args = %{"responseId" => id, "findText" => terms}

    assert {:ok, short} = GetSearchContent.call(Map.put(args, "limit", 100), %{})
    assert short =~ "[term1]"
    assert String.length(short) <= 100

    assert {:ok, tiny} = GetSearchContent.call(Map.put(args, "limit", 1), %{})
    assert tiny == "界"

    assert {:ok, default} = GetSearchContent.call(args, %{})
    assert {:ok, capped} = GetSearchContent.call(Map.put(args, "limit", 9000), %{})
    assert capped == default
    assert String.length(capped) <= 8000

    missing_args = Map.merge(args, %{"findText" => ["absent", "missing"], "limit" => 50})
    assert {:ok, missing} = GetSearchContent.call(missing_args, %{})
    assert missing =~ "no match for \"absent\""
    assert String.length(missing) <= 50
  end

  test "findText merges overlapping passages at grapheme offsets" do
    prefix = String.duplicate("é", 302)
    tail = "e\u0301α" <> String.duplicate("中", 299) <> "!"
    id = Store.put([%{kind: :query, label: "q", url: nil, text: prefix <> tail}])

    assert {:ok, output} =
             GetSearchContent.call(%{"responseId" => id, "findText" => ["α", "\u0301"]}, %{})

    assert output == "q\n\nchars 2-604 of 604\n\n" <> String.duplicate("é", 300) <> tail
  end

  test "findText shows only the first five matches per term" do
    gap = String.duplicate(".", 601)
    text = Enum.map_join(1..6, gap, &"hit#{&1}") <> gap <> "other term"
    id = Store.put([%{kind: :query, label: "q", url: nil, text: text}])

    assert {:ok, output} =
             GetSearchContent.call(
               %{"responseId" => id, "findText" => ["hit", "other term"]},
               %{}
             )

    assert output =~ "hit5"
    refute output =~ "hit6"
    assert output =~ "other term"
  end

  test "findText reports the shown range when context is clipped" do
    text = String.duplicate("é", 601) <> "hit" <> String.duplicate("é", 400)
    id = Store.put([%{kind: :query, label: "q", url: nil, text: text}])

    assert {:ok, output} =
             GetSearchContent.call(%{"responseId" => id, "findText" => "hit", "limit" => 50}, %{})

    assert [_, start, stop, passage] = Regex.run(~r/chars (\d+)-(\d+) of 1004\n\n(.*)/u, output)
    assert passage =~ "hit"
    start = String.to_integer(start)
    stop = String.to_integer(stop)
    assert passage == String.slice(text, start, stop - start)
  end

  test "validates arguments and caps the limit" do
    id = Store.put([%{kind: :query, label: "q", url: nil, text: String.duplicate("x", 8001)}])
    assert {:ok, result} = GetSearchContent.call(%{"responseId" => id, "limit" => 9000}, %{})
    assert result =~ "chars 0-8000 of 8001"

    for args <- [
          %{"offset" => -1},
          %{"limit" => 0},
          %{"findText" => []},
          %{"findText" => [1]},
          %{"findMode" => "fuzzy"},
          %{"queryIndex" => "0"}
        ] do
      assert {:error, _} = GetSearchContent.call(Map.put(args, "responseId", id), %{})
    end
  end
end
