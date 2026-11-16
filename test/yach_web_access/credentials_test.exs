defmodule YachWebAccess.CredentialsTest do
  use ExUnit.Case, async: false

  import Mimic
  alias YachWebAccess.Credentials

  setup :verify_on_exit!

  setup do
    for provider <- [:exa, :openai, :perplexity, :brave] do
      :persistent_term.erase({Credentials, provider})
      env = String.upcase("#{provider}_API_KEY")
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

  test "plugin label wins over Yach label and env" do
    System.put_env("EXA_API_KEY", "env")

    stub(HushOsKeychain, :fetch, fn
      "yach.web_access.exa" -> {:ok, "plugin"}
      "yach.api_key.exa" -> {:ok, "yach"}
    end)

    assert Credentials.fetch(:exa) == {:ok, "plugin"}
    assert Credentials.source(:exa) == :web_access
  end

  test "falls back to yach.api_key then env" do
    System.put_env("OPENAI_API_KEY", "env")

    stub(HushOsKeychain, :fetch, fn
      "yach.api_key.openai" -> {:ok, "yach"}
      _ -> {:error, :not_found}
    end)

    assert Credentials.fetch(:openai) == {:ok, "yach"}
    assert Credentials.source(:openai) == :yach

    assert Credentials.fetch(:exa) == :error
    System.put_env("BRAVE_API_KEY", "env")
    assert Credentials.fetch(:brave) == {:ok, "env"}
    assert Credentials.source(:brave) == :env
  end

  test "returns :error when nothing is set, including blank env" do
    System.put_env("EXA_API_KEY", "  ")
    assert Credentials.fetch(:exa) == :error
    assert Credentials.source(:exa) == nil
  end

  test "unavailable keychain falls through to env" do
    System.put_env("EXA_API_KEY", "env")
    stub(HushOsKeychain, :fetch, fn _ -> {:error, {:unavailable, "no keyring"}} end)
    assert Credentials.fetch(:exa) == {:ok, "env"}
    assert Credentials.source(:exa) == :env
  end

  test "caches the first lookup including misses" do
    expect(HushOsKeychain, :fetch, 2, fn service ->
      send(self(), {:fetch, service})
      {:error, :not_found}
    end)

    assert Credentials.fetch(:exa) == :error
    assert Credentials.fetch(:exa) == :error
    assert_received {:fetch, "yach.web_access.exa"}
    assert_received {:fetch, "yach.api_key.exa"}
  end

  test "concurrent first lookups resolve only once" do
    parent = self()

    stub(HushOsKeychain, :fetch, fn "yach.web_access.exa" ->
      send(parent, {:keychain_fetch, self()})
      receive do: (:continue -> {:ok, "old"})
    end)

    first = Task.async(fn -> Credentials.fetch(:exa) end)
    assert_receive {:keychain_fetch, first_pid}
    second = Task.async(fn -> Credentials.fetch(:exa) end)
    refute_receive {:keychain_fetch, _}, 200
    send(first_pid, :continue)
    assert Task.await(first) == {:ok, "old"}
    assert Task.await(second) == {:ok, "old"}
  end

  test "a concurrent put cannot be overwritten by an earlier lookup" do
    parent = self()

    stub(HushOsKeychain, :fetch, fn "yach.web_access.exa" ->
      send(parent, {:keychain_fetch, self()})
      receive do: (:continue -> {:ok, "old"})
    end)

    stub(HushOsKeychain, :put, fn "yach.web_access.exa", "new" ->
      send(parent, :keychain_put)
      :ok
    end)

    lookup = Task.async(fn -> Credentials.fetch(:exa) end)
    assert_receive {:keychain_fetch, lookup_pid}
    put = Task.async(fn -> Credentials.put(:exa, "new") end)
    refute_receive :keychain_put, 200
    send(lookup_pid, :continue)
    assert Task.await(lookup) == {:ok, "old"}
    assert Task.await(put) == :ok
    assert Credentials.fetch(:exa) == {:ok, "new"}
  end

  test "put writes only the plugin label and updates the cache" do
    assert Credentials.fetch(:brave) == :error
    expect(HushOsKeychain, :put, fn "yach.web_access.brave", "secret" -> :ok end)
    assert Credentials.put(:brave, "secret") == :ok
    assert Credentials.source(:brave) == :web_access
    assert Credentials.fetch(:brave) == {:ok, "secret"}
  end

  test "put rejects a blank key" do
    assert {:error, _} = Credentials.put(:brave, "  ")
  end

  test "keychain errors are formatted and fall through, and failed writes preserve the cache" do
    import ExUnit.CaptureLog
    stub(HushOsKeychain, :fetch, fn _ -> {:error, {:access_denied, "denied"}} end)
    stub(HushOsKeychain, :format_error, fn _, service -> "error for #{service}" end)
    System.put_env("EXA_API_KEY", "env")
    log = capture_log(fn -> assert Credentials.fetch(:exa) == {:ok, "env"} end)
    assert log =~ "error for yach.web_access.exa"
    assert log =~ "error for yach.api_key.exa"

    expect(HushOsKeychain, :put, fn "yach.web_access.exa", "secret" ->
      {:error, {:access_denied, "denied"}}
    end)

    assert {:error, "error for yach.web_access.exa"} = Credentials.put(:exa, "secret")
    assert Credentials.fetch(:exa) == {:ok, "env"}
  end
end
