defmodule YachWebAccess.HTTP do
  @moduledoc "Builds HTTP clients for web access requests."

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

    adapter =
      Application.get_env(:yach_web_access, :tesla_adapter, {
        Tesla.Adapter.Quiver,
        name: YachWebAccess.Quiver, receive_timeout: 30_000
      })

    Tesla.client(middleware, adapter)
  end
end
