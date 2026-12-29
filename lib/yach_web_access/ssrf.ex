defmodule YachWebAccess.SSRF do
  @moduledoc "Classifies addresses and checks URLs for unsafe destinations."

  @doc "Returns whether an IP address is blocked."
  @spec blocked?(:inet.ip_address()) :: boolean()
  def blocked?({127, _, _, _}), do: true
  def blocked?({10, _, _, _}), do: true
  def blocked?({172, b, _, _}) when b in 16..31, do: true
  def blocked?({192, 168, _, _}), do: true
  def blocked?({169, 254, _, _}), do: true
  def blocked?({100, b, _, _}) when b in 64..127, do: true
  def blocked?({0, _, _, _}), do: true
  def blocked?({0, 0, 0, 0, 0, 0, hi, lo}), do: blocked?(ipv4(hi, lo))
  def blocked?({0, 0, 0, 0, 0, 0xFFFF, hi, lo}), do: blocked?(ipv4(hi, lo))
  def blocked?({0, 0, 0, 0, 0xFFFF, 0, hi, lo}), do: blocked?(ipv4(hi, lo))
  def blocked?({0x64, 0xFF9B, 0, 0, 0, 0, hi, lo}), do: blocked?(ipv4(hi, lo))
  def blocked?({a, _, _, _, _, _, _, _}) when a in 0xFC00..0xFDFF, do: true
  def blocked?({a, _, _, _, _, _, _, _}) when a in 0xFE80..0xFEBF, do: true
  def blocked?(_), do: false

  @doc "Resolves both IPv4 and IPv6 addresses for a host."
  @spec resolve(String.t()) :: {:ok, [:inet.ip_address()]} | {:error, term()}
  def resolve(host) do
    host = String.to_charlist(host)

    case {:inet.getaddrs(host, :inet), :inet.getaddrs(host, :inet6)} do
      {{:ok, v4}, {:ok, v6}} -> {:ok, v4 ++ v6}
      {{:ok, addresses}, {:error, _}} -> {:ok, addresses}
      {{:error, _}, {:ok, addresses}} -> {:ok, addresses}
      {{:error, reason}, {:error, _}} -> {:error, reason}
    end
  end

  @doc "Checks a URL's scheme and destination addresses."
  @spec check(URI.t()) :: :ok | {:error, String.t()}
  def check(uri) do
    with {:ok, _address} <- destination(uri), do: :ok
  end

  @doc "Returns a checked IP to use for this connection without resolving the host again."
  @spec destination(URI.t()) :: {:ok, :inet.ip_address()} | {:error, String.t()}
  def destination(%URI{scheme: scheme}) when scheme not in ["http", "https"],
    do: {:error, "unsupported scheme: #{scheme}"}

  def destination(%URI{host: host}) when host in [nil, ""], do: {:error, "missing host"}

  def destination(%URI{host: host}) do
    name = String.downcase(host)

    if name == "localhost" or String.ends_with?(name, ".localhost") do
      {:error, "blocked address #{host} for #{host}"}
    else
      address =
        host |> String.trim_leading("[") |> String.trim_trailing("]") |> String.to_charlist()

      result =
        case :inet.parse_address(address) do
          {:ok, ip} -> {:ok, [ip]}
          {:error, _} -> __MODULE__.resolve(host)
        end

      case result do
        {:error, _} ->
          {:error, "cannot resolve #{host}"}

        {:ok, []} ->
          {:error, "cannot resolve #{host}"}

        {:ok, [first | _] = addresses} ->
          case Enum.find(addresses, &blocked?/1) do
            nil -> {:ok, first}
            ip -> {:error, "blocked address #{:inet.ntoa(ip)} for #{host}"}
          end
      end
    end
  end

  defp ipv4(hi, lo), do: {div(hi, 256), rem(hi, 256), div(lo, 256), rem(lo, 256)}
end
