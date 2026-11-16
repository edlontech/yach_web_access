defmodule YachWebAccess.HTTPTest do
  use ExUnit.Case, async: true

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
