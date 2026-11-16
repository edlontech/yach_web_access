defmodule YachWebAccess.SSRFTest do
  use ExUnit.Case, async: true

  import Mimic
  alias YachWebAccess.SSRF

  setup :verify_on_exit!

  test "classifies blocked and public addresses" do
    blocked =
      ~w(127.0.0.1 10.1.2.3 172.16.0.1 192.168.1.1 169.254.169.254 100.64.0.1 0.1.2.3 :: ::1 ::ffff:10.0.0.1 ::ffff:0:192.168.1.1 64:ff9b::7f00:1 fd00::1 fe80::1)

    public = ~w(93.184.216.34 2606:4700::1111 172.32.0.1 100.128.0.1)

    for ip <- blocked do
      assert SSRF.blocked?(parse_ip(ip)), ip
    end

    for ip <- public do
      refute SSRF.blocked?(parse_ip(ip)), ip
    end
  end

  test "check blocks a host that resolves to mixed public and private addresses" do
    stub(SSRF, :resolve, fn "example.com" -> {:ok, [{93, 184, 216, 34}, {10, 0, 0, 1}]} end)

    assert SSRF.check(URI.parse("https://example.com")) ==
             {:error, "blocked address 10.0.0.1 for example.com"}
  end

  test "check blocks localhost without resolving" do
    reject(&SSRF.resolve/1)

    for host <- ["localhost", "LOCALHOST", "test.LocalHost"] do
      assert {:error, _} = SSRF.check(URI.parse("http://#{host}"))
    end
  end

  test "check rejects unsupported schemes and missing host" do
    assert SSRF.check(URI.parse("ftp://example.com")) == {:error, "unsupported scheme: ftp"}
    assert SSRF.check(URI.parse("file:///tmp/file")) == {:error, "unsupported scheme: file"}
    assert SSRF.check(URI.parse("http:///path")) == {:error, "missing host"}
  end

  test "check handles literal addresses without resolving" do
    reject(&SSRF.resolve/1)
    assert SSRF.check(URI.parse("http://93.184.216.34/")) == :ok
    assert {:error, _} = SSRF.check(URI.parse("http://[::1]/"))
  end

  test "check reports failed DNS and accepts a public hostname" do
    stub(SSRF, :resolve, fn
      "missing.example" -> {:error, :nxdomain}
      "public.example" -> {:ok, [{93, 184, 216, 34}]}
    end)

    assert SSRF.check(URI.parse("http://missing.example")) ==
             {:error, "cannot resolve missing.example"}

    assert SSRF.check(URI.parse("http://public.example")) == :ok
  end

  defp parse_ip(ip) do
    {:ok, address} = :inet.parse_address(String.to_charlist(ip))
    address
  end
end
