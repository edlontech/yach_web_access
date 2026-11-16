defmodule YachWebAccessTest do
  use ExUnit.Case, async: true

  test "manifest lists the tools, command and settings, and exports for the host" do
    manifest = YachWebAccess.manifest()

    assert manifest.tools == [
             YachWebAccess.Tools.WebSearch,
             YachWebAccess.Tools.FetchContent,
             YachWebAccess.Tools.GetSearchContent
           ]

    assert manifest.commands == [YachWebAccess.Commands.WebAccess]

    assert {:ok, %{"settings" => settings}, _callbacks} =
             Yach.SDK.Wire.export_manifest(YachWebAccess)

    assert Enum.map(settings, &{&1["key"], &1["type"], &1["default"]}) == [
             {"provider", %{"enum" => ~w(auto exa openai perplexity brave)}, "auto"},
             {"num_results", "pos_integer", 5},
             {"exa_api_key", "secret", nil},
             {"openai_api_key", "secret", nil},
             {"perplexity_api_key", "secret", nil},
             {"brave_api_key", "secret", nil}
           ]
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
