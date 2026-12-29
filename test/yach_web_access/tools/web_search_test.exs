defmodule YachWebAccess.Tools.WebSearchTest do
  use ExUnit.Case, async: true
  import Mimic
  alias YachWebAccess.{Search, Store, Tools.WebSearch}

  setup :verify_on_exit!

  test "single query renders provider, answer and numbered results and stores a query doc" do
    stub(Search, :run, fn "elixir", "auto", _ ->
      {:ok,
       %{
         provider: "exa",
         response: %{
           answer: "Answer",
           results: [%{title: "Title", url: "https://example.com", snippet: "Snippet"}]
         }
       }}
    end)

    assert {:ok, output} = WebSearch.call(%{"query" => "elixir"}, %{})

    assert output =~
             "Query: elixir (provider: exa)\nAnswer\n\n1. Title\n   https://example.com\n   Snippet"

    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, [%{kind: :query, label: "elixir", url: nil, text: text}]} = Store.get(id)
    assert output =~ text
  end

  test "lists a shared source once, links matching query indices, and keeps both full docs" do
    stub(Search, :run, fn query, _, _ ->
      entries =
        for path <- ["shared", query] do
          %{title: "Title for #{query}/#{path}", url: "https://example.com/#{path}", snippet: ""}
        end

      {:ok, %{provider: "exa", response: %{answer: "Answer for #{query}", results: entries}}}
    end)

    assert {:ok, output} = WebSearch.call(%{"queries" => ["one", "two"]}, %{})
    assert output =~ "[query:0] Query: one"
    assert output =~ "[query:1] Query: two"
    assert output =~ "also matched [query:1]"
    assert length(:binary.matches(output, "https://example.com/shared")) == 1
    assert output =~ "Title for one/shared"
    refute output =~ "Title for two/shared"
    assert output =~ "2. Title for two/two"
    assert output =~ "Answer for two"

    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, [%{label: "one", text: first}, %{label: "two", text: second}]} = Store.get(id)
    assert first =~ "1. Title for one/shared"
    assert second =~ "1. Title for two/shared"
    assert second =~ "https://example.com/shared"
    refute first =~ "also matched"
  end

  test "keeps a recency warning in the preview and stored query text" do
    warning = "Keyless Exa ignored the recency filter."
    answer = String.duplicate("a", 9000)

    stub(Search, :run, fn _, _, _ ->
      {:ok, %{provider: "exa", response: %{answer: answer, results: [], warning: warning}}}
    end)

    assert {:ok, output} = WebSearch.call(%{"query" => "news", "recencyFilter" => "day"}, %{})
    assert output =~ "Warning: #{warning}"
    assert output =~ "[truncated,"

    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, [%{text: text}]} = Store.get(id)
    assert text =~ "Warning: #{warning}"
    assert text =~ answer
  end

  test "merges and deduplicates queries and passes options" do
    parent = self()

    stub(Search, :run, fn query, provider, opts ->
      send(parent, {query, provider, opts})
      {:ok, %{provider: "brave", response: %{answer: nil, results: []}}}
    end)

    assert {:ok, _} =
             WebSearch.call(
               %{
                 "query" => " elixir ",
                 "queries" => ["", "elixir", "  ", "otp"],
                 "numResults" => 9,
                 "recencyFilter" => "week",
                 "domainFilter" => ["example.com", "-bad.com"],
                 "provider" => "brave"
               },
               %{}
             )

    assert_received {"elixir", "brave",
                     [
                       num_results: 9,
                       recency: :week,
                       domains: ["example.com", "-bad.com"],
                       settings: %{}
                     ]}

    assert_received {"otp", "brave", _}
    refute_received {_, _, _}

    assert {:error, "query or queries is required"} =
             WebSearch.call(%{"queries" => ["", "  "]}, %{})

    assert {:error, "query or queries is required"} = WebSearch.call(nil, %{})

    assert {:error, "at most 10 queries per call"} =
             WebSearch.call(%{"queries" => Enum.map(1..11, &to_string/1)}, %{})
  end

  test "the provider and result count default to the user's settings" do
    parent = self()

    stub(Search, :run, fn query, provider, opts ->
      send(parent, {query, provider, opts[:num_results], opts[:settings]})
      {:ok, %{provider: provider, response: %{answer: nil, results: []}}}
    end)

    settings = %{"provider" => "brave", "num_results" => 50, "brave_api_key" => "k"}
    assert {:ok, _} = WebSearch.call(%{"query" => "a"}, %{settings: settings})
    assert_received {"a", "brave", 20, ^settings}

    args = %{"query" => "b", "provider" => "exa", "numResults" => 2}
    assert {:ok, _} = WebSearch.call(args, %{settings: settings})
    assert_received {"b", "exa", 2, ^settings}
  end

  test "partial failure lists the failed query and all failures return an error" do
    stub(Search, :run, fn
      "bad", _, _ -> {:error, "unavailable"}
      "good", _, _ -> {:ok, %{provider: "exa", response: %{answer: nil, results: []}}}
    end)

    assert {:ok, output} = WebSearch.call(%{"queries" => ["bad", "good"]}, %{})
    assert output =~ "Query: bad failed: unavailable"
    assert output =~ "[query:0] Query: good"
    refute output =~ "[query:1]"
    assert {:error, "bad: unavailable"} = WebSearch.call(%{"query" => "bad"}, %{})
  end

  test "includeContent fetches the top 3 URLs once each and lists them" do
    parent = self()

    entries =
      for n <- 1..4, do: %{title: "title", url: "https://example.com/#{n}", snippet: "snippet"}

    stub(Search, :run, fn _, _, _ ->
      {:ok, %{provider: "exa", response: %{answer: nil, results: entries}}}
    end)

    stub(YachWebAccess.Fetch, :get, fn url, :readable ->
      send(parent, {:fetch, url})

      if String.ends_with?(url, "/2"),
        do: {:error, "failed"},
        else: {:ok, %{url: url, title: nil, text: "page"}}
    end)

    assert {:ok, output} =
             WebSearch.call(%{"queries" => ["one", "two"], "includeContent" => true}, %{})

    assert output =~ "- [url:0] https://example.com/1 (4 chars)"
    assert output =~ "- https://example.com/2 failed: failed"
    assert output =~ "- [url:1] https://example.com/3 (4 chars)"
    refute output =~ "[url:2]"
    assert_received {:fetch, "https://example.com/1"}
    assert_received {:fetch, "https://example.com/2"}
    assert_received {:fetch, "https://example.com/3"}
    refute_received {:fetch, _}
    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, docs} = Store.get(id)

    assert for(doc <- docs, doc.kind == :page, do: doc.url) == [
             "https://example.com/1",
             "https://example.com/3"
           ]
  end

  test "includeContent preserves search results when a page has an empty body" do
    stub(YachWebAccess.SSRF, :resolve, fn _ -> {:ok, [{93, 184, 216, 34}]} end)

    stub(Search, :run, fn _, _, _ ->
      {:ok,
       %{
         provider: "exa",
         response: %{
           answer: nil,
           results: [
             %{title: "Title", url: "https://example.com/empty", snippet: "Snippet"}
           ]
         }
       }}
    end)

    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 204, body: nil, headers: [{"content-type", "text/html"}]}
    end)

    assert {:ok, output} = WebSearch.call(%{"query" => "elixir", "includeContent" => true}, %{})
    assert output =~ "1. Title"
    assert output =~ "no readable content at https://example.com/empty"
    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, [%{kind: :query, label: "elixir", text: text}]} = Store.get(id)
    assert text =~ "1. Title"
  end

  test "fetches up to eight URLs round-robin with a 30 second timeout" do
    parent = self()

    stub(Search, :run, fn query, _, _ ->
      results =
        for n <- 1..3,
            do: %{title: "title", url: "https://example.com/#{query}/#{n}", snippet: "snippet"}

      {:ok, %{provider: "exa", response: %{answer: nil, results: results}}}
    end)

    stub(YachWebAccess.Fetch, :get, fn url, :readable ->
      send(parent, {:fetch, url})
      {:ok, %{url: url, title: nil, text: "page"}}
    end)

    stub(YachWebAccess.Parallel, :map, fn items, fun, opts ->
      send(parent, {:page_options, opts})
      Mimic.call_original(YachWebAccess.Parallel, :map, [items, fun, opts])
    end)

    queries = Enum.map(1..4, &to_string/1)
    assert {:ok, output} = WebSearch.call(%{"queries" => queries, "includeContent" => true}, %{})
    assert_received {:page_options, [timeout: 30_000]}

    expected = for n <- 1..2, q <- 1..4, do: "https://example.com/#{q}/#{n}"

    assert Regex.scan(~r/https:\/\/example\.com\/\d\/\d(?= \(4 chars\))/, output)
           |> List.flatten() ==
             expected

    for url <- expected, do: assert_received({:fetch, ^url})

    refute_received {:fetch, _}
  end

  test "bad recency is rejected and numResults is clamped or defaulted" do
    parent = self()

    stub(Search, :run, fn _, _, opts ->
      send(parent, opts[:num_results])
      {:ok, %{provider: "exa", response: %{answer: nil, results: []}}}
    end)

    assert {:error, "recencyFilter must be day, week, month or year"} =
             WebSearch.call(%{"query" => "x", "recencyFilter" => "bad"}, %{})

    for n <- [-2, 30, "bad"] do
      assert {:ok, _} = WebSearch.call(%{"query" => "x", "numResults" => n}, %{})
    end

    assert_received 1
    assert_received 20
    assert_received 5
  end
end
