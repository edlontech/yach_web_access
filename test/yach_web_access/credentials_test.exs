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
    :ok
  end

  test "the setting wins over Yach's key and env, and a changed one applies at once" do
    System.put_env("EXA_API_KEY", "env")
    stub(HushOsKeychain, :fetch, fn "yach.api_key.exa" -> {:ok, "yach"} end)

    assert Credentials.fetch(:exa, %{"exa_api_key" => "first"}) == {:ok, "first"}
    assert Credentials.source(:exa, %{"exa_api_key" => "first"}) == :setting
    assert Credentials.fetch(:exa, %{"exa_api_key" => "second"}) == {:ok, "second"}

    assert Credentials.fetch(:exa, %{"exa_api_key" => "  "}) == {:ok, "yach"}
    assert Credentials.source(:exa, %{"exa_api_key" => nil}) == :yach
    assert Credentials.fetch(:exa, nil) == {:ok, "yach"}
  end

  test "falls back to yach.api_key then env" do
    System.put_env("OPENAI_API_KEY", "env")

    stub(HushOsKeychain, :fetch, fn
      "yach.api_key.openai" -> {:ok, "yach"}
      _ -> {:error, :not_found}
    end)

    assert Credentials.fetch(:openai, %{}) == {:ok, "yach"}
    assert Credentials.source(:openai, %{}) == :yach

    assert Credentials.fetch(:exa, %{}) == :error
    System.put_env("BRAVE_API_KEY", "env")
    assert Credentials.fetch(:brave, %{}) == {:ok, "env"}
    assert Credentials.source(:brave, %{}) == :env
  end

  test "returns :error when nothing is set, including blank env" do
    System.put_env("EXA_API_KEY", "  ")
    assert Credentials.fetch(:exa, %{}) == :error
    assert Credentials.source(:exa, %{}) == nil
  end

  test "unavailable keychain falls through to env" do
    System.put_env("EXA_API_KEY", "env")
    stub(HushOsKeychain, :fetch, fn _ -> {:error, {:unavailable, "no keyring"}} end)
    assert Credentials.fetch(:exa, %{}) == {:ok, "env"}
    assert Credentials.source(:exa, %{}) == :env
  end

  test "caches the first lookup including misses" do
    expect(HushOsKeychain, :fetch, 1, fn "yach.api_key.exa" -> {:error, :not_found} end)

    assert Credentials.fetch(:exa, %{}) == :error
    assert Credentials.fetch(:exa, %{}) == :error
  end

  test "concurrent first lookups resolve only once" do
    parent = self()

    stub(HushOsKeychain, :fetch, fn "yach.api_key.exa" ->
      send(parent, {:keychain_fetch, self()})
      receive do: (:continue -> {:ok, "old"})
    end)

    first = Task.async(fn -> Credentials.fetch(:exa, %{}) end)
    assert_receive {:keychain_fetch, first_pid}
    second = Task.async(fn -> Credentials.fetch(:exa, %{}) end)
    refute_receive {:keychain_fetch, _}, 200
    send(first_pid, :continue)
    assert Task.await(first) == {:ok, "old"}
    assert Task.await(second) == {:ok, "old"}
  end

  test "keychain errors are formatted and fall through" do
    import ExUnit.CaptureLog
    stub(HushOsKeychain, :fetch, fn _ -> {:error, {:access_denied, "denied"}} end)
    stub(HushOsKeychain, :format_error, fn _, service -> "error for #{service}" end)
    System.put_env("EXA_API_KEY", "env")
    log = capture_log(fn -> assert Credentials.fetch(:exa, %{}) == {:ok, "env"} end)
    assert log =~ "error for yach.api_key.exa"
  end
end
