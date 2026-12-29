defmodule YachWebAccess.Search.BraveTest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.Brave

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :brave})
    previous = System.get_env("BRAVE_API_KEY")
    System.put_env("BRAVE_API_KEY", "secret-key")

    on_exit(fn ->
      :persistent_term.erase({Credentials, :brave})

      if previous,
        do: System.put_env("BRAVE_API_KEY", previous),
        else: System.delete_env("BRAVE_API_KEY")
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

  test "builds params with freshness and site terms" do
    Tesla.Mock.mock(fn env ->
      assert env.method == :get
      assert env.url == "https://api.search.brave.com/res/v1/web/search"
      assert {"x-subscription-token", "secret-key"} in env.headers

      assert Enum.sort(env.query) ==
               Enum.sort(
                 q: "elixir site:hexdocs.pm -site:reddit.com",
                 count: 3,
                 freshness: "pw"
               )

      json(200, %{"web" => %{"results" => []}})
    end)

    assert Brave.search("elixir",
             num_results: 3,
             recency: :week,
             domains: ["hexdocs.pm", "-reddit.com"]
           ) == {:ok, %{answer: nil, results: []}}
  end

  test "parses web.results and strips HTML from descriptions" do
    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "web" => %{
          "results" => [
            %{
              "title" => "Elixir",
              "url" => "https://elixir-lang.org",
              "description" => "A <strong>dynamic</strong>, functional language"
            },
            %{"title" => "Bare", "url" => "https://bare.dev"}
          ]
        }
      })
    end)

    assert Brave.search("elixir", []) ==
             {:ok,
              %{
                answer: nil,
                results: [
                  %{
                    title: "Elixir",
                    url: "https://elixir-lang.org",
                    snippet: "A dynamic, functional language"
                  },
                  %{title: "Bare", url: "https://bare.dev", snippet: ""}
                ]
              }}
  end

  test "ignores malformed entries and safely defaults invalid descriptions" do
    Tesla.Mock.mock(fn _ ->
      json(200, %{
        "web" => %{
          "results" => [nil, %{"title" => "A", "url" => "https://a.dev", "description" => 42}]
        }
      })
    end)

    assert {:ok, %{results: [%{title: "A", url: "https://a.dev", snippet: ""}]}} =
             Brave.search("elixir", [])
  end

  test "429 returns an HTTP error without the key" do
    Tesla.Mock.mock(fn _ ->
      %Tesla.Env{status: 429, body: "rate limited for secret-key"}
    end)

    assert {:error, "brave HTTP 429: " <> _ = message} = Brave.search("elixir", [])
    refute message =~ "secret-key"
  end

  test "the key from the plugin's settings wins over the environment" do
    Tesla.Mock.mock(fn env ->
      assert {"x-subscription-token", "from-setting"} in env.headers
      json(200, %{"web" => %{"results" => []}})
    end)

    settings = %{"brave_api_key" => "from-setting"}
    assert {:ok, _} = Brave.search("elixir", settings: settings)

    System.delete_env("BRAVE_API_KEY")
    :persistent_term.erase({Credentials, :brave})
    assert Brave.available?(settings: settings)
  end

  test "unavailable without a key" do
    System.delete_env("BRAVE_API_KEY")

    refute Brave.available?([])

    assert Brave.search("elixir", []) ==
             {:error, "brave needs an API key: set brave_api_key in /plugins or BRAVE_API_KEY"}
  end
end
