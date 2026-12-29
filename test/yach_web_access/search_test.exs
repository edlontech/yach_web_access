defmodule YachWebAccess.SearchTest do
  use ExUnit.Case, async: true

  import Mimic
  alias YachWebAccess.Search
  alias YachWebAccess.Search.{Brave, Exa, OpenAI, Perplexity}

  setup :verify_on_exit!

  test "auto returns the first useful provider" do
    stub(Exa, :available?, fn _opts -> true end)
    stub(OpenAI, :available?, fn _opts -> false end)
    stub(Perplexity, :available?, fn _opts -> true end)
    stub(Brave, :available?, fn _opts -> true end)
    expect(Exa, :search, fn "query", [] -> {:error, "failed"} end)

    response = %{
      answer: nil,
      results: [%{title: "title", url: "https://example.com", snippet: ""}]
    }

    expect(Perplexity, :search, fn "query", [] -> {:ok, response} end)

    expect(OpenAI, :search, fn "query", [] ->
      YachWebAccess.Search.Provider.missing_key(:openai)
    end)

    reject(Brave, :search, 2)

    assert Search.run("query", "auto", []) == {:ok, %{provider: "perplexity", response: response}}
  end

  test "auto does not check other providers' credentials after a useful Exa result" do
    reject(OpenAI, :available?, 1)
    reject(Perplexity, :available?, 1)
    reject(Brave, :available?, 1)
    reject(OpenAI, :search, 2)
    reject(Perplexity, :search, 2)
    reject(Brave, :search, 2)

    Tesla.Mock.mock(fn env ->
      assert env.url == "https://api.exa.ai/search"

      %Tesla.Env{
        status: 200,
        headers: [{"content-type", "application/json"}],
        body: JSON.encode!(%{"results" => [%{"url" => "https://example.com"}]})
      }
    end)

    assert {:ok, %{provider: "exa"}} =
             Search.run("query", "auto", settings: %{"exa_api_key" => "test-key"})
  end

  test "auto treats empty results as failure and continues" do
    for provider <- [Exa, OpenAI, Perplexity, Brave],
        do: stub(provider, :available?, fn _opts -> true end)

    expect(Exa, :search, fn _, _ -> {:ok, %{answer: "  ", results: []}} end)
    response = %{answer: nil, results: [%{title: "t", url: "https://example.com", snippet: ""}]}
    expect(OpenAI, :search, fn _, _ -> {:ok, response} end)
    assert Search.run("q", " AUTO ", []) == {:ok, %{provider: "openai", response: response}}
  end

  test "auto accepts an answer with no results" do
    for provider <- [Exa, OpenAI, Perplexity, Brave],
        do: stub(provider, :available?, fn _opts -> true end)

    response = %{answer: "answer", results: []}
    expect(Exa, :search, fn _, _ -> {:ok, response} end)
    assert Search.run("q", "auto", []) == {:ok, %{provider: "exa", response: response}}
  end

  test "auto lists every reason when all fail" do
    for provider <- [Exa, OpenAI, Perplexity, Brave],
        do: stub(provider, :available?, fn _opts -> true end)

    expect(Exa, :search, fn _, _ -> {:error, "one"} end)
    expect(OpenAI, :search, fn _, _ -> {:ok, %{answer: nil, results: []}} end)
    expect(Perplexity, :search, fn _, _ -> {:error, "three"} end)
    expect(Brave, :search, fn _, _ -> {:error, "four"} end)

    assert Search.run("q", "auto", []) ==
             {:error,
              "all providers failed: exa: one; openai: no results; perplexity: three; brave: four"}
  end

  test "forced provider does not fall back" do
    stub(Brave, :available?, fn _opts -> true end)
    expect(Brave, :search, fn "q", [num_results: 2] -> {:error, "failure"} end)
    reject(Exa, :search, 2)
    assert Search.run("q", " BrAvE ", num_results: 2) == {:error, "failure"}
  end

  test "forced provider without key returns the missing-key message" do
    expect(Brave, :search, fn "q", [] -> YachWebAccess.Search.Provider.missing_key(:brave) end)

    assert Search.run("q", "brave", []) ==
             {:error, "brave needs an API key: set brave_api_key in /plugins or BRAVE_API_KEY"}
  end

  test "unknown provider lists valid names" do
    assert Search.providers() == ["exa", "openai", "perplexity", "brave"]

    assert Search.run("q", " X ", []) ==
             {:error, "unknown provider \"x\"; use auto, exa, openai, perplexity or brave"}
  end

  test "forced provider returns its response even when empty" do
    stub(Brave, :available?, fn _opts -> true end)
    response = %{answer: nil, results: []}
    expect(Brave, :search, fn _, _ -> {:ok, response} end)
    assert Search.run("q", "brave", []) == {:ok, %{provider: "brave", response: response}}
  end
end
