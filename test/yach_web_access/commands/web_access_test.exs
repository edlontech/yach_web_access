defmodule YachWebAccess.Commands.WebAccessTest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Commands.WebAccess
  alias YachWebAccess.Credentials

  setup :verify_on_exit!

  setup do
    for provider <- Credentials.providers() do
      :persistent_term.erase({Credentials, provider})
      env = Credentials.env_var(provider)
      previous = System.get_env(env)
      System.delete_env(env)

      on_exit(fn ->
        :persistent_term.erase({Credentials, provider})
        if previous, do: System.put_env(env, previous), else: System.delete_env(env)
      end)
    end

    stub(HushOsKeychain, :fetch, fn _ -> {:error, :not_found} end)
    :ok
  end

  test "anything but status returns the usage, which points to /plugins" do
    assert {:error, "usage: /web-access status (API keys are set in /plugins)"} =
             WebAccess.call("key exa", %{})
  end

  test "status shows each provider's source" do
    System.put_env("BRAVE_API_KEY", "env-secret")

    stub(HushOsKeychain, :fetch, fn
      "yach.api_key.perplexity" -> {:ok, "yach-secret"}
      _ -> {:error, :not_found}
    end)

    context = %{settings: %{"openai_api_key" => "setting-secret"}}

    expect(Yach.UI, :notify, fn ^context, text ->
      assert text ==
               "exa: keyless MCP\nopenai: setting (openai_api_key)\nperplexity: yach keychain (yach.api_key.perplexity)\nbrave: env (BRAVE_API_KEY)"

      :ok
    end)

    assert :ok = WebAccess.call(" status ", context)
  end

  test "status shows a ChatGPT plan for openai when there is no key" do
    server = self()
    stub(Yach.SDK.Auth, :credential, fn %{server: ^server}, :chatgpt -> {:ok, "plan-token"} end)

    expect(Yach.UI, :notify, fn _context, text ->
      assert text =~ "openai: ChatGPT plan (/login)"
      :ok
    end)

    assert :ok = WebAccess.call("status", %{server: server})
  end

  test "status works without a server in the context" do
    assert :ok = WebAccess.call("status", %{})
  end
end
