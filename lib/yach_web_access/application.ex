defmodule YachWebAccess.Application do
  @moduledoc "Starts the web access supervision tree."
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Quiver.Supervisor,
       name: YachWebAccess.Quiver, pools: %{default: [size: 10, connect_timeout: 10_000]}},
      {Task.Supervisor, name: YachWebAccess.Tasks},
      YachWebAccess.Store
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: YachWebAccess.Supervisor)
  end
end
