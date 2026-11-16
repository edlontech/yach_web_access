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

  test "missing arguments, more than 10 urls, and a bad mode return errors" do
    assert {:error, "url or urls is required"} = FetchContent.call(%{}, %{})
    assert {:error, "url or urls is required"} = FetchContent.call(nil, %{})

    assert {:error, "at most 10 urls per call"} =
             FetchContent.call(%{"urls" => Enum.map(1..11, &"https://example.com/#{&1}")}, %{})

    assert {:error, "mode must be readable or raw"} =
             FetchContent.call(%{"url" => "https://example.com/", "mode" => "other"}, %{})
  end
end
