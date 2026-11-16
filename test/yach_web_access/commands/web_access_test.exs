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
    stub(HushOsKeychain, :put, fn _, _ -> raise "unexpected keychain write" end)
    :ok
  end

  test "key stores the input under the plugin label and notifies without the key" do
    expect(Yach.UI, :input, fn %{},
                               "API key for exa (stored in the OS keychain as yach.web_access.exa)",
                               [] ->
      {:ok, "secret"}
    end)

    expect(HushOsKeychain, :put, fn "yach.web_access.exa", "secret" -> :ok end)
    expect(Yach.UI, :notify, fn %{}, "Saved the exa key to the keychain." -> :ok end)
    assert :ok = WebAccess.call("  key ExA  ", %{})
  end

  test "key with cancelled input returns an error and stores nothing" do
    expect(Yach.UI, :input, fn _, _, _ -> {:error, :cancelled} end)
    assert {:error, "no key saved: cancelled"} = WebAccess.call("key brave", %{})
  end

  test "key with blank input returns an error and stores nothing" do
    expect(Yach.UI, :input, fn _, _, _ -> {:ok, "  "} end)
    assert {:error, "no key saved: API key cannot be blank"} = WebAccess.call("key brave", %{})
  end

  test "key with unknown provider returns usage" do
    assert {:error, "usage: /web-access key <exa|openai|perplexity|brave> | status"} =
             WebAccess.call("key unknown", %{})
  end

  test "status shows each provider's source" do
    System.put_env("BRAVE_API_KEY", "env-secret")

    stub(HushOsKeychain, :fetch, fn
      "yach.web_access.openai" -> {:ok, "plugin-secret"}
      "yach.api_key.perplexity" -> {:ok, "yach-secret"}
      _ -> {:error, :not_found}
    end)

    expect(Yach.UI, :notify, fn %{}, text ->
      assert text ==
               "exa: keyless MCP\nopenai: keychain (yach.web_access.openai)\nperplexity: yach keychain (yach.api_key.perplexity)\nbrave: env (BRAVE_API_KEY)"

      :ok
    end)

    assert :ok = WebAccess.call(" status ", %{})
  end

  test "status works without a server in the context" do
    assert :ok = WebAccess.call("status", %{})
  end
end
