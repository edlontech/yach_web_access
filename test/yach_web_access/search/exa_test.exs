defmodule YachWebAccess.Search.ExaTest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.Exa

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :exa})
    previous = System.get_env("EXA_API_KEY")
    System.delete_env("EXA_API_KEY")

    on_exit(fn ->
      :persistent_term.erase({Credentials, :exa})

      if previous,
        do: System.put_env("EXA_API_KEY", previous),
        else: System.delete_env("EXA_API_KEY")
    end)

    stub(HushOsKeychain, :fetch, fn _ -> {:error, :not_found} end)
    :ok
  end

  defp json(status, body),
    do: %Tesla.Env{
      status: status,
      headers: [{"content-type", "application/json"}],
      body: JSON.encode!(body)
    }

  @mcp_text """
  Title: First Result
  URL: https://first.dev/page
  Published: 2026-01-01
  Author: Someone
  Text: First body text.
  More first text.

  Title: Second Result
  URL: https://second.dev
  Highlights:
  Second highlight
  ---

  Title: No Url Block
  Text: dropped
  """

  defp mcp_result(text),
    do: %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "result" => %{"content" => [%{"type" => "text", "text" => text}]}
    }

  defp sse(status, payload),
    do: %Tesla.Env{
      status: status,
      headers: [{"content-type", "text/event-stream"}],
      body: "event: message\ndata: #{JSON.encode!(payload)}\n\n"
    }

  @mcp_expected [
    %{
      title: "First Result",
      url: "https://first.dev/page",
      snippet: "First body text.\nMore first text."
    },
    %{title: "Second Result", url: "https://second.dev", snippet: "Second highlight"}
  ]

  test "auto prefers recency support over keyless Exa" do
    Tesla.Mock.mock(fn env ->
      assert env.url == "https://api.openai.com/v1/responses"
      assert JSON.decode!(env.body)["instructions"] =~ "Prefer sources from the past week."

      json(200, %{
        "output" => [
          %{"type" => "web_search_call"},
          %{"type" => "message", "content" => [%{"type" => "output_text", "text" => "Recent."}]}
        ]
      })
    end)

    assert {:ok, %{provider: "openai", response: %{answer: "Recent."} = response}} =
             YachWebAccess.Search.run("elixir", "auto",
               recency: :week,
               settings: %{"openai_api_key" => "test-key"}
             )

    refute Map.has_key?(response, :warning)
  end

  test "keyless search parses an SSE MCP response" do
    Tesla.Mock.mock(fn env ->
      assert env.method == :post
      assert env.url == "https://mcp.exa.ai/mcp?tools=web_search_exa"
      assert {"accept", "application/json, text/event-stream"} in env.headers
      refute List.keymember?(env.headers, "x-api-key", 0)

      assert JSON.decode!(env.body) == %{
               "jsonrpc" => "2.0",
               "id" => 1,
               "method" => "tools/call",
               "params" => %{
                 "name" => "web_search_exa",
                 "arguments" => %{"query" => "elixir", "numResults" => 2}
               }
             }

      sse(200, mcp_result(@mcp_text))
    end)

    assert {:ok, %{provider: "exa", response: response}} =
             YachWebAccess.Search.run("elixir", "exa", num_results: 2, recency: :week)

    assert %{answer: nil, results: @mcp_expected, warning: warning} = response
    assert warning =~ "recency filter"
  end

  test "auto warns when recency-aware searches fail and keyless Exa is used" do
    Tesla.Mock.mock(fn
      %{url: "https://mcp.exa.ai/mcp?tools=web_search_exa"} -> json(200, mcp_result(@mcp_text))
      _ -> %Tesla.Env{status: 503, body: "unavailable"}
    end)

    settings = %{
      "openai_api_key" => "test-key",
      "perplexity_api_key" => "test-key",
      "brave_api_key" => "test-key"
    }

    assert {:ok, %{provider: "exa", response: %{results: @mcp_expected, warning: warning}}} =
             YachWebAccess.Search.run("elixir", "auto", recency: :week, settings: settings)

    assert warning =~ "recency filter"
  end

  test "keyless search parses a plain JSON MCP response" do
    Tesla.Mock.mock(fn _ -> json(200, mcp_result(@mcp_text)) end)

    assert Exa.search("elixir", []) == {:ok, %{answer: nil, results: @mcp_expected}}
  end

  test "keyless domains become site terms" do
    Tesla.Mock.mock(fn env ->
      assert %{"params" => %{"arguments" => %{"query" => query}}} = JSON.decode!(env.body)
      assert query == "elixir site:hexdocs.pm -site:reddit.com"
      json(200, mcp_result(@mcp_text))
    end)

    assert {:ok, _} = Exa.search("elixir", domains: ["hexdocs.pm", "-reddit.com"])
  end

  test "rate-limited MCP returns the hint error" do
    hint = "exa free search is rate limited; set exa_api_key in /plugins or EXA_API_KEY"

    Tesla.Mock.mock(fn _ ->
      sse(200, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "result" => %{"_meta" => %{"ai.exa/rateLimited" => true}, "content" => []}
      })
    end)

    assert Exa.search("elixir", []) == {:error, hint}

    Tesla.Mock.mock(fn _ -> %Tesla.Env{status: 429, body: "slow down"} end)
    assert Exa.search("elixir", []) == {:error, hint}
  end

  test "MCP JSON-RPC and tool errors are returned" do
    Tesla.Mock.mock(fn _ ->
      sse(200, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "error" => %{"code" => -32_600, "message" => "bad"}
      })
    end)

    assert Exa.search("elixir", []) == {:error, "exa mcp error: bad"}

    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "result" => %{"isError" => true, "content" => [%{"type" => "text", "text" => "boom"}]}
      })
    end)

    assert Exa.search("elixir", []) == {:error, "exa mcp error: boom"}
  end

  test "keyed search treats null results as empty" do
    System.put_env("EXA_API_KEY", "secret-key")
    Tesla.Mock.mock(fn _ -> json(200, %{"results" => nil}) end)

    assert Exa.search("elixir", []) == {:ok, %{answer: nil, results: []}}
  end

  test "keyless search rejects non-list MCP content" do
    Tesla.Mock.mock(fn _ -> json(200, %{"result" => %{"content" => "invalid"}}) end)

    assert Exa.search("elixir", []) == {:error, "exa mcp returned empty content"}
  end

  test "HTTP error message excludes the key" do
    System.put_env("EXA_API_KEY", "secret-key")

    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 401, body: "invalid key secret-key" <> String.duplicate("y", 400)}
    end)

    assert {:error, "exa HTTP 401: " <> rest = message} = Exa.search("elixir", [])
    refute message =~ "secret-key"
    assert byte_size(rest) == 300
  end

  test "keyed search builds the API request" do
    System.put_env("EXA_API_KEY", "secret-key")

    Tesla.Mock.mock(fn env ->
      assert env.method == :post
      assert env.url == "https://api.exa.ai/search"
      assert {"x-api-key", "secret-key"} in env.headers
      body = JSON.decode!(env.body)
      assert body["query"] == "elixir"
      assert body["type"] == "auto"
      assert body["numResults"] == 3
      assert body["includeDomains"] == ["hexdocs.pm"]
      assert body["excludeDomains"] == ["reddit.com"]
      assert body["contents"] == %{"highlights" => true}

      assert body["startPublishedDate"] ==
               Date.utc_today() |> Date.add(-7) |> Date.to_iso8601()

      json(200, %{
        "results" => [
          %{"title" => "A", "url" => "https://a.dev", "highlights" => ["first", "second"]},
          %{"title" => "B", "url" => "https://b.dev", "text" => String.duplicate("x", 400)},
          %{"title" => "C", "url" => "https://c.dev"}
        ]
      })
    end)

    assert {:ok, %{answer: nil, results: results}} =
             Exa.search("elixir",
               num_results: 3,
               recency: :week,
               domains: ["hexdocs.pm", "-reddit.com"]
             )

    assert results == [
             %{title: "A", url: "https://a.dev", snippet: "first"},
             %{title: "B", url: "https://b.dev", snippet: String.duplicate("x", 300)},
             %{title: "C", url: "https://c.dev", snippet: ""}
           ]
  end
end
