defmodule YachWebAccess.MixProject do
  use Mix.Project

  def project do
    [
      app: :yach_web_access,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {YachWebAccess.Application, []},
      env: [yach_plugin: YachWebAccess]
    ]
  end

  defp deps do
    [
      {:yach_sdk, github: "edlontech/yach", tag: "yach-v0.2.0", subdir: "apps/yach_sdk"},
      {:tesla, "~> 1.23"},
      {:quiver, "~> 0.4"},
      {:mint, "~> 1.12"},
      {:floki, "~> 0.38"},
      {:html2markdown, "~> 0.3.2"},
      {:hush_os_keychain, "~> 0.1"},
      {:mimic, "~> 2.0", only: :test}
    ]
  end
end
