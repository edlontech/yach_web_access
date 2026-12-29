defmodule YachWebAccess.Search.OpenAITest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.OpenAI

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :openai})
    previous = System.get_env("OPENAI_API_KEY")
    System.put_env("OPENAI_API_KEY", "secret-key")

    on_exit(fn ->
      :persistent_term.erase({Credentials, :openai})

      if previous,
        do: System.put_env("OPENAI_API_KEY", previous),
        else: System.delete_env("OPENAI_API_KEY")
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

  @search_call %{"type" => "web_search_call", "status" => "completed"}

  defp message(parts), do: %{"type" => "message", "role" => "assistant", "content" => parts}

  test "sends the web_search tool with domain filters" do
    Tesla.Mock.mock(fn env ->
      assert env.method == :post
      assert env.url == "https://api.openai.com/v1/responses"
      assert {"authorization", "Bearer secret-key"} in env.headers

      body = JSON.decode!(env.body)
      assert body["model"] == "gpt-6-luna"
      assert body["input"] == "elixir"

      assert body["tools"] == [
               %{
                 "type" => "web_search",
                 "filters" => %{
                   "allowed_domains" => ["hexdocs.pm"],
                   "blocked_domains" => ["reddit.com"]
                 }
               }
             ]

      assert body["instructions"] ==
               "Search the web and return a concise answer grounded only in the web results. " <>
                 "Include clickable source citations in the response text when possible. " <>
                 "Prefer sources from the past week. " <>
                 "Prefer around 3 distinct sources. " <>
                 "Only use sources from: hexdocs.pm. " <>
                 "Do not use sources from: reddit.com."

      json(200, %{"output" => [@search_call]})
    end)

    assert {:ok, %{results: []}} =
             OpenAI.search("elixir",
               num_results: 3,
               recency: :week,
               domains: ["hexdocs.pm", "-reddit.com"]
             )

    Tesla.Mock.mock(fn env ->
      assert JSON.decode!(env.body)["tools"] == [%{"type" => "web_search"}]
      json(200, %{"output" => [@search_call]})
    end)

    assert {:ok, _} = OpenAI.search("elixir", [])
  end

  test "parses answer and url_citation results, deduped" do
    first = "Elixir runs on the BEAM [docs](https://hexdocs.pm/elixir)."
    second = "It was created by Jose Valim."

    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "output" => [
          @search_call,
          message([
            %{
              "type" => "output_text",
              "text" => first,
              "annotations" => [
                %{
                  "type" => "url_citation",
                  "url" => "https://hexdocs.pm/elixir",
                  "title" => "Elixir docs",
                  "start_index" => 24,
                  "end_index" => 57
                }
              ]
            },
            %{
              "type" => "output_text",
              "text" => second,
              "annotations" => [
                %{
                  "type" => "url_citation",
                  "url" => "https://hexdocs.pm/elixir",
                  "title" => "Duplicate",
                  "start_index" => 0,
                  "end_index" => 5
                },
                %{"type" => "url_citation", "url" => "https://elixir-lang.org"}
              ]
            }
          ])
        ]
      })
    end)

    assert OpenAI.search("elixir", []) ==
             {:ok,
              %{
                answer: first <> "\n" <> second,
                results: [
                  %{
                    title: "Elixir docs",
                    url: "https://hexdocs.pm/elixir",
                    snippet: "Elixir runs on the BEAM docs."
                  },
                  %{title: "https://elixir-lang.org", url: "https://elixir-lang.org", snippet: ""}
                ]
              }}
  end

  test "ignores malformed output parts without discarding useful text" do
    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "output" => [
          @search_call,
          message(nil),
          message([
            %{"type" => "output_text", "text" => 42},
            %{"type" => "output_text", "text" => "Elixir.", "annotations" => "invalid"}
          ])
        ]
      })
    end)

    assert OpenAI.search("elixir", []) == {:ok, %{answer: "Elixir.", results: []}}
  end

  test "errors when no web_search_call is present" do
    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "output" => [message([%{"type" => "output_text", "text" => "From memory."}])]
      })
    end)

    assert OpenAI.search("elixir", []) ==
             {:error, "openai answered without running web search"}
  end

  test "HTTP error message excludes the key" do
    Tesla.Mock.mock(fn _ -> json(401, %{"error" => %{"message" => "bad key secret-key"}}) end)

    assert {:error, "openai HTTP 401: " <> _ = message} = OpenAI.search("elixir", [])
    refute message =~ "secret-key"
  end

  test "unavailable without a key" do
    System.delete_env("OPENAI_API_KEY")

    refute OpenAI.available?([])

    assert OpenAI.search("elixir", []) ==
             {:error, "openai needs an API key: set openai_api_key in /plugins or OPENAI_API_KEY"}
  end

  defp sse(events),
    do: %Tesla.Env{
      status: 200,
      headers: [{"content-type", "text/event-stream"}],
      body: Enum.map_join(events, "", &"event: #{&1["type"]}\ndata: #{JSON.encode!(&1)}\n\n")
    }

  defp plan(result) do
    server = self()
    stub(Yach.SDK.Auth, :credential, fn %{server: ^server}, :chatgpt -> result end)
    server
  end

  test "without a key, streams with the ChatGPT plan token from the host" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn env ->
      assert {"authorization", "Bearer plan-token"} in env.headers
      body = JSON.decode!(env.body)
      assert body["stream"] == true
      assert body["store"] == false

      text = %{"type" => "output_text", "text" => "Elixir.", "annotations" => []}

      sse([
        %{"type" => "response.created"},
        %{"type" => "response.output_item.done", "item" => @search_call},
        %{"type" => "response.output_item.done", "item" => message([text])},
        %{"type" => "response.completed"}
      ])
    end)

    assert OpenAI.available?(server: server)
    assert OpenAI.search("elixir", server: server) == {:ok, %{answer: "Elixir.", results: []}}
  end

  test "automatic routing asks the host for a plan token only once" do
    System.delete_env("OPENAI_API_KEY")
    server = self()
    expect(Yach.SDK.Auth, :credential, fn %{server: ^server}, :chatgpt -> {:ok, "plan-token"} end)

    expect(YachWebAccess.Search.Exa, :search, fn _, _ -> {:error, "no results"} end)

    Tesla.Mock.mock(fn env ->
      assert {"authorization", "Bearer plan-token"} in env.headers

      sse([
        %{"type" => "response.output_item.done", "item" => @search_call},
        %{
          "type" => "response.output_item.done",
          "item" => message([%{"type" => "output_text", "text" => "Elixir."}])
        },
        %{"type" => "response.completed"}
      ])
    end)

    assert {:ok, %{provider: "openai", response: %{answer: "Elixir."}}} =
             YachWebAccess.Search.run("elixir", "auto", server: server)
  end

  test "an API key wins over the plan token" do
    plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn env ->
      assert {"authorization", "Bearer secret-key"} in env.headers
      refute Map.has_key?(JSON.decode!(env.body), "stream")
      json(200, %{"output" => [@search_call]})
    end)

    assert {:ok, _} = OpenAI.search("elixir", server: self())
  end

  test "a failed plan stream returns its error message" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn _ ->
      sse([%{"type" => "response.failed", "response" => %{"error" => %{"message" => "no"}}}])
    end)

    assert OpenAI.search("elixir", server: server) == {:error, "openai request failed: no"}
  end

  test "rejects a truncated plan stream even when it contains useful output" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn _ ->
      sse([%{"type" => "response.output_item.done", "item" => @search_call}])
    end)

    assert {:error, message} = OpenAI.search("elixir", server: server)
    assert message =~ "response.completed"
  end

  test "rejects an incomplete plan response" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn _ ->
      sse([
        %{"type" => "response.output_item.done", "item" => @search_call},
        %{"type" => "response.incomplete"}
      ])
    end)

    assert {:error, message} = OpenAI.search("elixir", server: server)
    assert message =~ "incomplete"
  end

  test "redacts the plan token echoed in a streamed failure" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:ok, "plan-token"})

    Tesla.Mock.mock(fn _ -> sse([%{"type" => "error", "message" => "bad token plan-token"}]) end)

    assert {:error, "openai request failed: " <> message} =
             OpenAI.search("elixir", server: server)

    assert message =~ "bad token"
    refute message =~ "plan-token"
  end

  test "unavailable when signed out of ChatGPT and without a key" do
    System.delete_env("OPENAI_API_KEY")
    server = plan({:error, %Yach.Error.Provider.ChatGPT{reason: :signed_out}})

    refute OpenAI.available?(server: server)
  end
end
