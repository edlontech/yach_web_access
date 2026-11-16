defmodule YachWebAccessTest do
  use ExUnit.Case
  doctest YachWebAccess

  test "greets the world" do
    assert YachWebAccess.hello() == :world
  end
end
