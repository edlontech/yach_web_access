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

Or let Yach write that entry: `yach plugins add yach_web_access --path /path/to/yach_web_access`. Start Yach and use `/plugins` to check its status. The manifest is stored at install time; after changing it, run `yach plugins update yach_web_access` (`mix yach plugins ...` from a Yach checkout).

## Providers and keys

The `auto` provider tries available providers in order: Exa, OpenAI, Perplexity, then Brave. It falls back when a provider fails or returns no results. Exa also works without a key using its keyless MCP endpoint.

| Provider | Environment variable |
| --- | --- |
| Exa | `EXA_API_KEY` |
| OpenAI | `OPENAI_API_KEY` |
| Perplexity | `PERPLEXITY_API_KEY` |
| Brave | `BRAVE_API_KEY` |

Open `/plugins`, press Enter on `yach_web_access` and set `exa_api_key`, `openai_api_key`, `perplexity_api_key` or `brave_api_key`. Each is typed into a masked dialog and saved to the OS keychain by Yach; Delete removes it. A new key applies to the next search.

For each provider the key is read from that setting first, then from the key Yach itself stores for the provider (`yach.api_key.<provider>`, saved by `/login`), then from the environment variable. The last two are read once per plugin start. The plugin never writes to the keychain. `/web-access status` lists each provider's source, or whether it is not set or uses keyless MCP.

Without an OpenAI key, the OpenAI provider uses your ChatGPT plan when you signed in to it with `/login`. Yach lends the plugin the plan token for each search and refreshes it; searches then count against the plan's usage limits. `/web-access status` shows this as `ChatGPT plan (/login)`.

## Settings

Besides the keys, `/plugins` (or `/settings`, under Plugins) has:

| Setting | Default | What it does |
| --- | --- | --- |
| `provider` | `auto` | provider used when the model names none: `auto`, `exa`, `openai`, `perplexity` or `brave` |
| `num_results` | 5 | results per query when the model asks for no number, at most 20 |

## Tools

- `web_search`: supply `query` (string), `queries` (array of strings), or both, with at most 10 distinct queries per call. `numResults` defaults to the `num_results` setting and is clamped to 1-20. `provider` is `auto`, `exa`, `openai`, `perplexity`, or `brave`, and defaults to the `provider` setting. `recencyFilter` is `day`, `week`, `month`, or `year`; `domainFilter` is an array of domains, with `-` prefix for exclusions. When Perplexity receives both inclusions and exclusions, it uses only the included domains. `includeContent: true` fetches the top 3 pages per query, at most 8 pages total.
- `fetch_content`: supply `url` (string), `urls` (array of strings), or both, with at most 10 distinct URLs per call. `mode` is `readable` (default, Markdown) or `raw` (text).
- `get_search_content`: requires `responseId` from either tool. Select a document with `query`, `queryIndex`, `url`, or `urlIndex`; indices are zero-based. Without a selector, the first document is used. `offset` and `limit` page through characters; `limit` defaults to and is capped at 8,000. `findText` searches for one string or an array of up to 10 strings, each 1-500 characters; `findMode` is `case-insensitive` (default) or `exact`. Only the last 50 results are kept, and they are lost on plugin restart.

## Limitations

- URL safety checks cannot prevent DNS rebinding between validation and connection.
- Responses have no size cap. Responses without a content-type are refused; Windows-1252 and Latin-1 pages are decoded as Windows-1252.
- Automatic fallback may use paid providers and incur charges.
- Web content is untrusted and may contain prompt injection.
- Keyless Exa ignores the recency filter.
- PDF extraction is not supported.

## Tests

Run `mix test` for the default suite, which excludes network integration tests. `mix test --only integration` runs integration tests and needs provider keys; these calls may incur charges.
