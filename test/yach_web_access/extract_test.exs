defmodule YachWebAccess.ExtractTest do
  use ExUnit.Case, async: true

  alias YachWebAccess.Extract

  test "prefers main and drops nav, footer and scripts" do
    html = File.read!("test/fixtures/docs_page.html")
    %{markdown: markdown} = Extract.to_markdown(html)

    assert markdown =~ "Main heading"
    assert markdown =~ "hello_code()"
    refute markdown =~ "Navigation link"
    refute markdown =~ "Footer text"
    refute markdown =~ "secret_script_content"
  end

  test "falls back to article" do
    %{markdown: markdown} = Extract.to_markdown(File.read!("test/fixtures/article_page.html"))

    assert markdown =~ "Article heading"
    assert markdown =~ "Article content"
    refute markdown =~ "Outside article"
  end

  test "falls back to body" do
    %{markdown: markdown} = Extract.to_markdown(File.read!("test/fixtures/body_only.html"))

    assert markdown =~ "Body heading"
    assert markdown =~ "Body content"
  end

  test "reads the title" do
    assert Extract.to_markdown(File.read!("test/fixtures/docs_page.html")).title ==
             "Documentation"

    assert Extract.to_markdown("<title>First</title><title>Second</title>").title == "First"
  end

  test "title is nil when missing or blank" do
    assert Extract.to_markdown(File.read!("test/fixtures/body_only.html")).title == nil
    assert Extract.to_markdown("<title>   </title>").title == nil
  end

  test "blank or garbage input does not raise" do
    assert Extract.to_markdown("") == %{title: nil, markdown: ""}
    assert %{title: nil, markdown: markdown} = Extract.to_markdown("<>><")
    assert is_binary(markdown)
  end
end
