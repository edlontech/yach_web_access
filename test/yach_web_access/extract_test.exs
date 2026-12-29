defmodule YachWebAccess.ExtractTest do
  use ExUnit.Case, async: true

  alias YachWebAccess.Extract

  test "prefers main and drops nav, footer and scripts" do
    html = File.read!("test/fixtures/docs_page.html")
    %{markdown: markdown} = Extract.to_markdown(html)

    assert markdown =~ "# Main heading\n\n```elixir\nif ready do\n  hello_code()\nend\n```"
    assert markdown =~ "| Name | Default |"
    assert markdown =~ "| Timeout | 30 seconds |"
    refute markdown =~ "On this page navigation"
    refute markdown =~ "Accept all cookies"
    refute markdown =~ "Subscribe to release announcements"
    refute markdown =~ "Navigation link"
    refute markdown =~ "Footer text"
    refute markdown =~ "secret_script_content"
  end

  test "resolves relative links against the final URL when supplied" do
    html = File.read!("test/fixtures/docs_page.html")
    url = "https://docs.example.com/v2/reference/page.html"
    %{markdown: markdown} = Extract.to_markdown(html, url)

    assert markdown =~ "[Guide](https://docs.example.com/v2/guide.html)"
    assert markdown =~ "[API](https://docs.example.com/api)"
    assert markdown =~ "[Examples](#{url}#examples)"
    assert markdown =~ "[Website](https://example.net/)"
    assert Extract.to_markdown(html).markdown =~ "[Guide](../guide.html)"
  end

  test "prefers the repository README and keeps GitHub syntax highlighting" do
    html = File.read!("test/fixtures/github_page.html")
    url = "https://github.com/octo/sample/"
    assert %{title: "octo/sample", markdown: markdown} = Extract.to_markdown(html, url)

    assert markdown =~ "# Sample toolkit"
    assert markdown =~ "[Setup guide](https://github.com/octo/sample/docs/setup.md)"
    assert markdown =~ "![Diagram](https://cdn.example.com/diagram.svg)"
    assert markdown =~ "\n\n```shell\nmix test\n```"
    assert markdown =~ "| Command | Purpose |\n| --- | --- |\n| mix test | Run the tests |"
    refute markdown =~ "Repository file list"
    refute markdown =~ "GitHub global navigation"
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
