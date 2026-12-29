defmodule YachWebAccess.HTTP do
  @moduledoc "Builds HTTP clients and limits responses before decoding them."
  @behaviour Tesla.Middleware

  @max_bytes 5 * 1024 * 1024

  @doc "Builds a Tesla client with the given base URL, headers and options."
  @spec client(String.t(), [{String.t(), String.t()}], keyword()) :: Tesla.Client.t()
  def client(base_url, headers, opts) do
    middleware =
      if(base_url == "", do: [], else: [{Tesla.Middleware.BaseUrl, base_url}]) ++
        [{Tesla.Middleware.Headers, headers}] ++
        if(Keyword.get(opts, :json) == false,
          do: [],
          else: [{Tesla.Middleware.JSON, engine: JSON}]
        )

    adapter = Application.get_env(:yach_web_access, :tesla_adapter) || adapter(opts[:read_body?])
    opts = [pinned: adapter == Tesla.Adapter.Mint] ++ opts
    Tesla.client(middleware ++ [{__MODULE__, opts}], adapter)
  end

  defp adapter(nil) do
    {Tesla.Adapter.Quiver, name: YachWebAccess.Quiver, receive_timeout: 30_000, response: :stream}
  end

  defp adapter(_read_body?), do: Tesla.Adapter.Mint

  @impl true
  def call(env, next, [{:pinned, true} | opts]) do
    uri = URI.parse(env.url)
    scheme = if uri.scheme == "https", do: :https, else: :http
    address = Keyword.fetch!(env.opts, :address)
    connect = [hostname: uri.host, mode: :passive, transport_opts: [timeout: 10_000]]

    with {:ok, conn} <- Mint.HTTP.connect(scheme, address, uri.port, connect) do
      # The original authority keeps Tesla on this socket, with the hostname used for TLS.
      adapter = [
        conn: conn,
        original: "#{uri.host}:#{uri.port}",
        mode: :passive,
        timeout: 30_000,
        body_as: :stream,
        close_conn: false
      ]

      try do
        call(%{env | opts: [adapter: adapter]}, next, opts)
      after
        Mint.HTTP.close(conn)
      end
    end
  end

  def call(env, next, opts) do
    with {:ok, response} <- Tesla.run(env, next) do
      if opts[:read_body?] && !opts[:read_body?].(response) do
        {:ok, %{response | body: nil}}
      else
        read_body(response)
      end
    end
  rescue
    _ in [Tesla.Error, Quiver.Error.StreamError] -> {:error, :stream_failed}
  end

  defp read_body(%{body: nil} = env), do: {:ok, env}

  defp read_body(%{body: body} = env) do
    chunks = if is_binary(body), do: [body], else: body

    Enum.reduce_while(chunks, <<>>, fn chunk, acc ->
      if byte_size(acc) + byte_size(chunk) > @max_bytes,
        do: {:halt, :too_large},
        else: {:cont, <<acc::binary, chunk::binary>>}
    end)
    |> case do
      :too_large -> {:error, :response_too_large}
      data -> {:ok, %{env | body: data}}
    end
  end
end
