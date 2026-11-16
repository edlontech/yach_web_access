import Config

if config_env() == :test, do: config(:yach_web_access, :tesla_adapter, Tesla.Mock)
