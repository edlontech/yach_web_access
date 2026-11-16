# YachWebAccess

YachWebAccess is a Yach plugin for web search, fetching pages, and retrieving stored search and page content.

## Install

Add the plugin to `~/.yach/plugins.exs`, using the path to this checkout:

```elixir
%{
  plugins: [
    {:yach_web_access, path: "/path/to/yach_web_access"}
  ]
}
```

From a Yach Mix checkout, run `mix yach.plugins install`. Start Yach and use `/plugins` to check its status. The manifest is stored at install time; after changing it, run `mix yach.plugins update yach_web_access`.

## Providers and keys

The `auto` provider tries available providers in order: Exa, OpenAI, Perplexity, then Brave. It falls back when a provider fails or returns no results. Exa also works without a key using its keyless MCP endpoint.

| Provider | Environment variable |
| --- | --- |
| Exa | `EXA_API_KEY` |
| OpenAI | `OPENAI_API_KEY` |
| Perplexity | `PERPLEXITY_API_KEY` |
| Brave | `BRAVE_API_KEY` |

Use `/web-access key <exa|openai|perplexity|brave>` to enter and save a key in the OS keychain. `/web-access status` lists each provider's source, or whether it is not set or uses keyless MCP. For each provider, keys are read first from `yach.web_access.<provider>`, then `yach.api_key.<provider>`, then the corresponding environment variable. Keys are written only to `yach.web_access.<provider>`; the plugin never writes or deletes `yach.api_key.*`.

## Tools

- `web_search`: supply `query` (string), `queries` (array of strings), or both, with at most 10 distinct queries per call. `numResults` defaults to 5 and is clamped to 1-20. `provider` is `auto` (default), `exa`, `openai`, `perplexity`, or `brave`. `recencyFilter` is `day`, `week`, `month`, or `year`; `domainFilter` is an array of domains, with `-` prefix for exclusions. When Perplexity receives both inclusions and exclusions, it uses only the included domains. `includeContent: true` fetches the top 3 pages per query, at most 8 pages total.
- `fetch_content`: supply `url` (string), `urls` (array of strings), or both, with at most 10 distinct URLs per call. `mode` is `readable` (default, Markdown) or `raw` (text).
- `get_search_content`: requires `responseId` from either tool. Select a document with `query`, `queryIndex`, `url`, or `urlIndex`; indices are zero-based. Without a selector, the first document is used. `offset` and `limit` page through characters; `limit` defaults to and is capped at 8,000. `findText` searches for one string or an array of up to 10 strings, each 1-500 characters; `findMode` is `case-insensitive` (default) or `exact`. Only the last 50 results are kept, and they are lost on plugin restart.

## Limitations

- URL safety checks cannot prevent DNS rebinding between validation and connection.
- Responses have no size cap. Responses without a content-type are refused; Windows-1252 and Latin-1 pages are decoded as Windows-1252.
- Key input is visible when entered with `/web-access key`.
- Automatic fallback may use paid providers and incur charges.
- Web content is untrusted and may contain prompt injection.
- Keyless Exa ignores the recency filter.
- PDF extraction is not supported.

## Tests

Run `mix test` for the default suite, which excludes network integration tests. `mix test --only integration` runs integration tests and needs provider keys; these calls may incur charges.
