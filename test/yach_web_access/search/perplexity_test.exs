defmodule YachWebAccess.Search.PerplexityTest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.Perplexity

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :perplexity})
    previous = System.get_env("PERPLEXITY_API_KEY")
    System.put_env("PERPLEXITY_API_KEY", "secret-key")

    on_exit(fn ->
      :persistent_term.erase({Credentials, :perplexity})

      if previous,
        do: System.put_env("PERPLEXITY_API_KEY", previous),
        else: System.delete_env("PERPLEXITY_API_KEY")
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

  defp completion(extra),
    do: Map.merge(%{"choices" => [%{"message" => %{"content" => "The answer."}}]}, extra)

  test "sends sonar with recency and domain filters" do
    Tesla.Mock.mock(fn env ->
      assert env.method == :post
      assert env.url == "https://api.perplexity.ai/chat/completions"
      assert {"authorization", "Bearer secret-key"} in env.headers

      assert JSON.decode!(env.body) == %{
               "model" => "sonar",
               "messages" => [%{"role" => "user", "content" => "elixir"}],
               "search_recency_filter" => "month",
               "search_domain_filter" => ["-reddit.com", "-pinterest.com"]
             }

      json(200, completion(%{"search_results" => []}))
    end)

    assert Perplexity.search("elixir",
             recency: :month,
             domains: ["-reddit.com", "-pinterest.com"]
           ) ==
             {:ok, %{answer: "The answer.", results: []}}

    Tesla.Mock.mock(fn env ->
      assert JSON.decode!(env.body)["search_domain_filter"] == ["hexdocs.pm"]
      json(200, completion(%{"search_results" => []}))
    end)

    assert {:ok, _} = Perplexity.search("elixir", domains: ["hexdocs.pm", "-reddit.com"])

    Tesla.Mock.mock(fn env ->
      body = JSON.decode!(env.body)
      refute Map.has_key?(body, "search_recency_filter")
      refute Map.has_key?(body, "search_domain_filter")
      json(200, completion(%{"search_results" => []}))
    end)

    assert {:ok, _} = Perplexity.search("elixir", [])
  end

  test "returns answer and search_results" do
    Tesla.Mock.mock(fn _ ->
      json(
        200,
        completion(%{
          "search_results" => [
            %{"title" => "A", "url" => "https://a.dev", "snippet" => "about a"},
            %{"title" => "B", "url" => "https://b.dev"},
            %{"title" => "C", "url" => "https://c.dev", "snippet" => "dropped"}
          ],
          "citations" => ["https://ignored.dev"]
        })
      )
    end)

    assert Perplexity.search("elixir", num_results: 2) ==
             {:ok,
              %{
                answer: "The answer.",
                results: [
                  %{title: "A", url: "https://a.dev", snippet: "about a"},
                  %{title: "B", url: "https://b.dev", snippet: ""}
                ]
              }}
  end

  test "falls back to citations when search_results is missing" do
    Tesla.Mock.mock(fn _ ->
      json(200, completion(%{"citations" => ["https://a.dev", "https://b.dev"]}))
    end)

    assert Perplexity.search("elixir", []) ==
             {:ok,
              %{
                answer: "The answer.",
                results: [
                  %{title: "https://a.dev", url: "https://a.dev", snippet: ""},
                  %{title: "https://b.dev", url: "https://b.dev", snippet: ""}
                ]
              }}
  end

  test "ignores malformed citations when search_results is null" do
    Tesla.Mock.mock(fn _ ->
      json(200, completion(%{"search_results" => nil, "citations" => [42, "https://a.dev"]}))
    end)

    assert {:ok, %{answer: "The answer.", results: [%{url: "https://a.dev"}]}} =
             Perplexity.search("elixir", [])
  end

  test "HTTP error message excludes the key" do
    Tesla.Mock.mock(fn _ -> %Tesla.Env{status: 401, body: "bad key secret-key"} end)

    assert {:error, "perplexity HTTP 401: " <> _ = message} = Perplexity.search("elixir", [])
    refute message =~ "secret-key"
  end

  test "unavailable without a key" do
    System.delete_env("PERPLEXITY_API_KEY")

    refute Perplexity.available?([])

    assert Perplexity.search("elixir", []) ==
             {:error,
              "perplexity needs an API key: set perplexity_api_key in /plugins or PERPLEXITY_API_KEY"}
  end
end
