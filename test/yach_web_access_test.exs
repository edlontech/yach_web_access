defmodule YachWebAccessTest do
  use ExUnit.Case, async: true

  test "manifest lists the tools and command" do
    assert YachWebAccess.manifest() == %{
             tools: [
               YachWebAccess.Tools.WebSearch,
               YachWebAccess.Tools.FetchContent,
               YachWebAccess.Tools.GetSearchContent
             ],
             commands: [YachWebAccess.Commands.WebAccess]
           }
  end

  test "tool specs normalize" do
    for tool <- YachWebAccess.manifest().tools do
      assert {:ok, _spec} = Yach.Tool.normalize_spec(tool.spec())
    end
  end

  test "exposes the plugin manifest" do
    assert is_map(YachWebAccess.manifest())
    assert Application.get_env(:yach_web_access, :yach_plugin) == YachWebAccess
  end
end
