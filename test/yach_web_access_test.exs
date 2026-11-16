defmodule YachWebAccessTest do
  use ExUnit.Case, async: true

  test "exposes the plugin manifest" do
    assert is_map(YachWebAccess.manifest())
    assert Application.get_env(:yach_web_access, :yach_plugin) == YachWebAccess
  end
end
