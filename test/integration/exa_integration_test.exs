defmodule YachWebAccess.Integration.ExaIntegrationTest do
  use ExUnit.Case, async: false

  @moduletag :integration

  import Mimic
  alias YachWebAccess.Credentials
  alias YachWebAccess.Search.Exa

  setup :verify_on_exit!

  setup do
    :persistent_term.erase({Credentials, :exa})
    previous = System.get_env("EXA_API_KEY")
    System.delete_env("EXA_API_KEY")
    previous_adapter = Application.get_env(:yach_web_access, :tesla_adapter)
    Application.delete_env(:yach_web_access, :tesla_adapter)

    on_exit(fn ->
      :persistent_term.erase({Credentials, :exa})
      Application.put_env(:yach_web_access, :tesla_adapter, previous_adapter)

      if previous,
        do: System.put_env("EXA_API_KEY", previous),
        else: System.delete_env("EXA_API_KEY")
    end)

    stub(HushOsKeychain, :fetch, fn _ -> {:error, :not_found} end)
    :ok
  end

  test "keyless search returns at least one result with a URL" do
    assert {:ok, %{results: [%{url: "http" <> _} | _]}} =
             Exa.search("elixir programming language", num_results: 3)
  end
end
