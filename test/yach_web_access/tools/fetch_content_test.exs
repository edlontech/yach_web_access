defmodule YachWebAccess.Tools.FetchContentTest do
  use ExUnit.Case, async: true
  import Mimic
  alias YachWebAccess.{Store, Tools.FetchContent}

  setup :verify_on_exit!

  setup do
    stub(YachWebAccess.SSRF, :resolve, fn _ -> {:ok, [{93, 184, 216, 34}]} end)
    :ok
  end

  test "fetches one URL, stores it, and returns a responseId whose doc has the full text" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: "full page"}
    end)

    assert {:ok, output} = FetchContent.call(%{"url" => "https://example.com/"}, %{})
    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert output =~ "full page"

    assert {:ok,
            [
              %{
                kind: :page,
                label: "https://example.com/",
                url: "https://example.com/",
                text: "full page"
              }
            ]} = Store.get(id)
  end

  test "long pages are capped with the truncation notice" do
    text = String.duplicate("x", 9000)

    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: text}
    end)

    assert {:ok, output} = FetchContent.call(%{"url" => "https://example.com/"}, %{})
    assert output =~ "[truncated, 9000 chars total; use get_search_content with responseId "
    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, [%{text: ^text}]} = Store.get(id)
  end

  test "partial failure returns successes and lists failures" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: "good"}
    end)

    assert {:ok, output} =
             FetchContent.call(%{"urls" => ["http://127.0.0.1/", "https://example.com/"]}, %{})

    assert output =~ "## http://127.0.0.1/\nfailed: blocked address"
    assert output =~ "## https://example.com/\nhttps://example.com/\ngood"
  end

  test "an empty response does not terminate a mixed fetch" do
    Tesla.Mock.mock(fn
      %{url: "https://example.com/empty"} ->
        %Tesla.Env{status: 204, body: nil, headers: [{"content-type", "text/plain"}]}

      %{url: "https://example.com/good"} ->
        %Tesla.Env{status: 200, body: "good page", headers: [{"content-type", "text/plain"}]}
    end)

    assert {:ok, output} =
             FetchContent.call(
               %{"urls" => ["https://example.com/empty", "https://example.com/good"]},
               %{}
             )

    assert output =~ "good page"
    [_, id] = Regex.run(~r/responseId: ([^\n]+)/, output)
    assert {:ok, docs} = Store.get(id)
    assert Enum.any?(docs, &(&1.url == "https://example.com/good" and &1.text == "good page"))
  end

  test "all failures return an error" do
    assert {:error, error} =
             FetchContent.call(%{"urls" => ["http://127.0.0.1/", "http://10.0.0.1/"]}, %{})

    assert error =~ "http://127.0.0.1/: blocked address"
    assert error =~ "http://10.0.0.1/: blocked address"
  end

  test "duplicate URLs are fetched once" do
    parent = self()

    Tesla.Mock.mock(fn _ ->
      send(parent, :fetched)
      %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: "page"}
    end)

    assert {:ok, _} =
             FetchContent.call(
               %{"url" => " https://example.com/ ", "urls" => ["", "https://example.com/"]},
               %{}
             )

    assert_received :fetched
    refute_received :fetched
  end

  test "reuses readable pages from search but not for raw mode or another session" do
    url = "https://example.com/cached"
    parent = self()

    stub(YachWebAccess.Search, :run, fn _, _, _ ->
      entry = %{url: url, title: "example", snippet: ""}
      {:ok, %{provider: "exa", response: %{answer: nil, results: [entry]}}}
    end)

    Tesla.Mock.mock(fn _ ->
      send(parent, :download)
      %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: "page"}
    end)

    context = %{server: self()}

    assert {:ok, _} =
             YachWebAccess.Tools.WebSearch.call(
               %{"query" => "cached", "includeContent" => true},
               context
             )

    assert_received :download
    assert {:ok, output} = FetchContent.call(%{"url" => url}, context)
    assert output =~ "[url:0]"
    assert output =~ "page"
    refute_received :download
    assert {:ok, _} = FetchContent.call(%{"url" => url, "mode" => "raw"}, context)
    assert_received :download

    assert {:ok, _} =
             FetchContent.call(%{"url" => url}, %{server: Process.whereis(YachWebAccess.Store)})

    assert_received :download
  end

  test "does not reuse responses marked no-store" do
    parent = self()

    Tesla.Mock.mock(fn _ ->
      send(parent, :download)

      %Tesla.Env{
        status: 200,
        headers: [{"content-type", "text/plain"}, {"cache-control", "no-store"}],
        body: "private"
      }
    end)

    for _ <- 1..2 do
      assert {:ok, _} = FetchContent.call(%{"url" => "https://example.com/private"}, %{})
      assert_received :download
    end
  end

  test "missing arguments, more than 10 urls, and a bad mode return errors" do
    assert {:error, "url or urls is required"} = FetchContent.call(%{}, %{})
    assert {:error, "url or urls is required"} = FetchContent.call(nil, %{})

    assert {:error, "at most 10 urls per call"} =
             FetchContent.call(%{"urls" => Enum.map(1..11, &"https://example.com/#{&1}")}, %{})

    assert {:error, "mode must be readable or raw"} =
             FetchContent.call(%{"url" => "https://example.com/", "mode" => "other"}, %{})
  end
end
