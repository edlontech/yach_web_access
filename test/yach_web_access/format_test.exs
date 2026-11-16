defmodule YachWebAccess.FormatTest do
  use ExUnit.Case, async: true

  alias YachWebAccess.Format

  test "short text unchanged" do
    assert Format.cap("hello", 5, "abc") == "hello"
  end

  test "long text truncated with notice naming total and responseId" do
    assert Format.cap("hello world", 5, "abc") ==
             "hello\n[truncated, 11 chars total; use get_search_content with responseId abc]"
  end

  test "counts characters, not bytes" do
    result = Format.cap("猫猫猫猫猫猫猫猫猫猫", 5, "abc")

    assert result ==
             "猫猫猫猫猫\n[truncated, 10 chars total; use get_search_content with responseId abc]"

    assert String.valid?(result)
  end
end
