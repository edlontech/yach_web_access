defmodule YachWebAccess.HTTPTest do
  use ExUnit.Case, async: true

  test "the page transport connects to the selected address with the original Host header" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    server =
      Task.async(fn ->
        {:ok, socket} = :gen_tcp.accept(listener, 3000)
        {:ok, request} = :gen_tcp.recv(socket, 0, 3000)

        :ok =
          :gen_tcp.send(
            socket,
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\n\r\nok"
          )

        request
      end)

    client = Tesla.client([{YachWebAccess.HTTP, pinned: true}], Tesla.Adapter.Mint)

    assert {:ok, %{body: "ok"}} =
             Tesla.get(client, "http://docs.invalid:#{port}/", opts: [address: {127, 0, 0, 1}])

    assert String.downcase(Task.await(server)) =~ "host: docs.invalid:#{port}"
  end

  test "encodes and decodes JSON" do
    Tesla.Mock.mock(fn env ->
      assert env.url == "https://example.com/search"
      assert {"authorization", "token"} in env.headers
      assert JSON.decode!(env.body) == %{"query" => "hello"}

      %Tesla.Env{
        status: 200,
        headers: [{"content-type", "application/json"}],
        body: ~s({"result":"ok"})
      }
    end)

    client = YachWebAccess.HTTP.client("https://example.com", [{"authorization", "token"}], [])
    assert {:ok, %{body: %{"result" => "ok"}}} = Tesla.post(client, "/search", %{query: "hello"})
  end

  test "turns interrupted provider streams into errors for fallback" do
    Tesla.Mock.mock(fn _ ->
      body = Stream.repeatedly(fn -> raise Quiver.Error.StreamError, reason: :closed end)
      %Tesla.Env{status: 200, body: body}
    end)

    client = YachWebAccess.HTTP.client("https://example.com", [], [])
    assert {:error, :stream_failed} = Tesla.get(client, "/search")
  end

  test "limits provider bodies before JSON decoding" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{
        status: 200,
        headers: [{"content-type", "application/json"}],
        body: Stream.map(1..6, fn _ -> :binary.copy("x", 1024 * 1024) end)
      }
    end)

    client = YachWebAccess.HTTP.client("https://example.com", [], [])
    assert {:error, :response_too_large} = Tesla.get(client, "/search")
  end

  test "json: false returns the raw body" do
    Tesla.Mock.mock(fn env ->
      assert env.url == "https://example.com/page"
      assert env.body == "raw"
      refute List.keymember?(env.headers, "content-type", 0)
      %Tesla.Env{status: 200, headers: [{"content-type", "text/html"}], body: "<p>Hello</p>"}
    end)

    client = YachWebAccess.HTTP.client("", [], json: false)
    assert {:ok, %{body: "<p>Hello</p>"}} = Tesla.post(client, "https://example.com/page", "raw")
  end
end
