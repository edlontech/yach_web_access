defmodule YachWebAccess.Search.ProviderTest do
  use ExUnit.Case, async: true

  alias YachWebAccess.Search.Provider

  test "transport error reasons are redacted" do
    assert {:error, message} =
             Provider.http_error("brave", {:error, {:closed, "token secret-key"}}, "secret-key")

    assert message =~ "brave request failed: "
    refute message =~ "secret-key"
  end

  test "error bodies are truncated to 300 valid UTF-8 characters" do
    body = String.duplicate("a", 299) <> "é" <> "tail"

    assert {:error, "brave HTTP 500: " <> rest = message} =
             Provider.http_error("brave", {:ok, %Tesla.Env{status: 500, body: body}}, nil)

    assert rest == String.duplicate("a", 299) <> "é"
    assert JSON.encode!(message)

    assert {:error, "brave HTTP 500: " <> invalid} =
             Provider.http_error(
               "brave",
               {:ok, %Tesla.Env{status: 500, body: <<"x", 0xFF>>}},
               nil
             )

    assert String.valid?(invalid)
  end
end
