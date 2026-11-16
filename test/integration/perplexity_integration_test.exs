defmodule YachWebAccess.Integration.PerplexityIntegrationTest do
  use ExUnit.Case, async: false

  @moduletag :integration
  if System.get_env("PERPLEXITY_API_KEY") in [nil, ""],
    do: @moduletag(skip: "PERPLEXITY_API_KEY is not set")

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.Perplexity

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :perplexity})
    previous_adapter = Application.get_env(:yach_web_access, :tesla_adapter)
    Application.delete_env(:yach_web_access, :tesla_adapter)

    on_exit(fn ->
      :persistent_term.erase({Credentials, :perplexity})
      Application.put_env(:yach_web_access, :tesla_adapter, previous_adapter)
    end)

    stub(HushOsKeychain, :fetch, fn _ -> {:error, :not_found} end)
    :ok
  end

  test "search returns at least one result with a URL" do
    assert {:ok, %{results: [%{url: "http" <> _} | _]}} =
             Perplexity.search("elixir programming language", num_results: 3)
  end
end
