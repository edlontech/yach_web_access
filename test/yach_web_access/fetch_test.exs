defmodule YachWebAccess.FetchTest do
  use ExUnit.Case, async: true

  import Mimic
  alias YachWebAccess.Fetch

  setup :verify_on_exit!

  setup do
    stub(YachWebAccess.SSRF, :resolve, fn _host -> {:ok, [{93, 184, 216, 34}]} end)
    :ok
  end

  defp html(body),
    do: %Tesla.Env{status: 200, headers: [{"content-type", "text/html"}], body: body}

  test "readable mode returns markdown and title" do
    Tesla.Mock.mock(fn %{url: "https://example.com/page"} ->
      html("<html><head><title>Hello</title></head><body><main><p>World</p></main></body></html>")
    end)

    assert {:ok, %{url: "https://example.com/page", title: "Hello", text: text}} =
             Fetch.get("https://example.com/page", :readable)

    assert text =~ "World"
    refute text =~ "<p>"
  end

  test "halts streamed downloads at 5 MiB and skips unsupported bodies" do
    chunk = :binary.copy("x", 1024 * 1024)

    Tesla.Mock.mock(fn
      %{url: "https://example.com/large"} ->
        data =
          Stream.map(1..7, fn n ->
            assert n <= 6
            chunk
          end)

        %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: data}

      _ ->
        data = Stream.repeatedly(fn -> flunk("should not read binary body") end)
        %Tesla.Env{status: 200, headers: [{"content-type", "application/pdf"}], body: data}
    end)

    assert {:error, reason} = Fetch.get("https://example.com/large", :raw)
    assert reason =~ "5 MiB"
    assert {:error, "unsupported content type" <> _} = Fetch.get("https://example.com/book", :raw)
  end

  test "raw mode returns the body unchanged" do
    page = "<html><head><title>Hello</title></head><body><p>World</p></body></html>"
    json = ~s({"a":1})

    Tesla.Mock.mock(fn
      %{url: "https://example.com/page"} ->
        html(page)

      %{url: "https://example.com/data"} ->
        %Tesla.Env{status: 200, headers: [{"content-type", "application/json"}], body: json}
    end)

    assert {:ok, %{text: ^page}} = Fetch.get("https://example.com/page", :raw)
    assert {:ok, %{text: ^json, title: nil}} = Fetch.get("https://example.com/data", :raw)
  end

  test "empty response bodies are decoded as empty text" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 204, body: nil, headers: [{"content-type", "text/plain"}]}
    end)

    assert {:ok, %{text: ""}} = Fetch.get("https://example.com/empty", :raw)
  end

  test "empty readable HTML suggests raw mode" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 204, body: nil, headers: [{"content-type", "text/html"}]}
    end)

    assert {:error, "no readable content at https://example.com/empty; try mode \"raw\""} =
             Fetch.get("https://example.com/empty", :readable)
  end

  test "blocks a redirect to a private address" do
    parent = self()

    Tesla.Mock.mock(fn %{url: url} ->
      send(parent, {:requested, url})
      %Tesla.Env{status: 302, headers: [{"location", "http://10.0.0.5/"}], body: ""}
    end)

    assert {:error, "blocked address" <> _} = Fetch.get("https://example.com/", :readable)
    assert_received {:requested, "https://example.com/"}
    refute_received {:requested, _}
  end

  test "each redirect uses its checked IP and original hostname" do
    expect(YachWebAccess.SSRF, :resolve, fn "example.com" -> {:ok, [{93, 184, 216, 34}]} end)
    expect(YachWebAccess.SSRF, :resolve, fn "docs.example.com" -> {:ok, [{93, 184, 216, 35}]} end)

    Tesla.Mock.mock(fn
      %{url: "https://example.com/start", opts: opts} ->
        assert opts[:address] == {93, 184, 216, 34}
        %Tesla.Env{status: 302, headers: [{"location", "https://docs.example.com/"}]}

      %{url: "https://docs.example.com/", opts: opts} ->
        assert opts[:address] == {93, 184, 216, 35}
        html("<p>docs</p>")
    end)

    assert {:ok, _} = Fetch.get("https://example.com/start", :raw)
  end

  test "follows a relative redirect" do
    Tesla.Mock.mock(fn
      %{url: "https://example.com/start"} ->
        %Tesla.Env{status: 301, headers: [{"location", "/docs"}], body: ""}

      %{url: "https://example.com/docs"} ->
        %Tesla.Env{status: 200, headers: [{"content-type", "text/plain"}], body: "docs"}
    end)

    assert {:ok, %{url: "https://example.com/docs", text: "docs"}} =
             Fetch.get("https://example.com/start", :readable)
  end

  test "stops after 5 redirects" do
    parent = self()

    Tesla.Mock.mock(fn %{url: url} ->
      send(parent, :requested)
      %Tesla.Env{status: 302, headers: [{"location", url <> "x"}], body: ""}
    end)

    assert Fetch.get("https://example.com/", :readable) == {:error, "too many redirects"}
    for _ <- 1..6, do: assert_received(:requested)
    refute_received :requested
  end

  test "HTTP 404 is an error naming the status" do
    Tesla.Mock.mock(fn _ -> %Tesla.Env{status: 404, headers: [], body: "missing"} end)

    assert Fetch.get("https://example.com/gone", :raw) ==
             {:error, "HTTP 404 from https://example.com/gone"}
  end

  test "rejects application/pdf with an unsupported content type error" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 200, headers: [{"content-type", "application/pdf"}], body: "%PDF"}
    end)

    assert Fetch.get("https://example.com/a.pdf", :raw) ==
             {:error, "unsupported content type application/pdf at https://example.com/a.pdf"}
  end

  test "blank extraction suggests raw mode" do
    Tesla.Mock.mock(fn _ ->
      html(~s|<html><body><div id="app"></div><script>render()</script></body></html>|)
    end)

    assert {:error, "no readable content at https://example.com/app" <> _} =
             Fetch.get("https://example.com/app", :readable)
  end

  test "decodes latin1 and repairs invalid UTF-8" do
    Tesla.Mock.mock(fn
      %{url: "https://example.com/latin1"} ->
        %Tesla.Env{
          status: 200,
          headers: [{"content-type", "text/plain; charset=ISO-8859-1"}],
          body: <<"caf", 0xE9>>
        }

      %{url: "https://example.com/cp1252"} ->
        %Tesla.Env{
          status: 200,
          headers: [{"content-type", "text/plain; charset=windows-1252"}],
          body: <<0x93, "hi", 0x94, 0x80, 0x81>>
        }

      %{url: "https://example.com/broken"} ->
        %Tesla.Env{
          status: 200,
          headers: [{"content-type", "text/plain; charset=utf-8"}],
          body: <<"ok", 0xFF>>
        }
    end)

    assert {:ok, %{text: "café"}} = Fetch.get("https://example.com/latin1", :raw)

    assert {:ok, %{text: "\u201Chi\u201D\u20AC\u0081"}} =
             Fetch.get("https://example.com/cp1252", :raw)

    assert {:ok, %{text: text}} = Fetch.get("https://example.com/broken", :raw)
    assert String.valid?(text)
    assert text == "ok\uFFFD"
  end
end
