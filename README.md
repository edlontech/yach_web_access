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

The `auto` provider tries available providers in order: Exa, OpenAI, Perplexity, then Brave. It falls back when a provider fails or returns no results. Exa also works without a key using its keyless MCP endpoint. When `recencyFilter` is set, `auto` tries keyless Exa last because it cannot apply the filter. If used, keyless Exa reports the ignored filter in the result. A keyed Exa search still runs first.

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

- `web_search`: supply `query` (string), `queries` (array of strings), or both, with at most 10 distinct queries per call. `numResults` defaults to the `num_results` setting and is clamped to 1-20. `provider` is `auto`, `exa`, `openai`, `perplexity`, or `brave`, and defaults to the `provider` setting. `recencyFilter` is `day`, `week`, `month`, or `year`; `domainFilter` is an array of domains, with `-` prefix for exclusions. When Perplexity receives both inclusions and exclusions, it uses only the included domains. `includeContent: true` takes the first result from each query before moving to the second and third, up to 8 distinct URLs total. Previews list shared sources once with references to the matching queries. Stored results keep each query's full list.
- `fetch_content`: supply `url` (string), `urls` (array of strings), or both, with at most 10 distinct URLs per call. `mode` is `readable` (default, Markdown) or `raw` (text). Readable mode resolves relative links against the final page URL and preserves common documentation tables and language-tagged code blocks.
- `get_search_content`: requires `responseId` from either tool. Select a document with `query`, `queryIndex`, `url`, or `urlIndex`; indices are zero-based. Use the `[query:N]` and `[url:N]` labels from the preview; failed items have no index. Exact query labels take priority over case-insensitive matches. Without a selector, the first document is used. `offset` and `limit` page through characters; `limit` defaults to and is capped at 8,000. `findText` searches for one string or an array of up to 10 strings, each 1-500 characters; `findMode` is `case-insensitive` (default) or `exact`. Search returns passages from the first five matches per term, merges overlapping passages, and reports character offsets. The entire `findText` response, including labels, fits within `limit`.

## Resource limits and reuse

- Page and provider responses are limited to 5 MiB each before text or JSON decoding. The plugin checks each page and redirect destination and connects to a validated IP using the original hostname for TLS verification.
- The in-memory store retains up to 50 responses and 64 MiB of serialized documents. The oldest responses are evicted first. A single result over the budget is refused. Restarting the plugin clears the store.
- `web_search` and `fetch_content` can reuse a stored page for up to 60 seconds for the same URL, mode and Yach server process. Reuse does not extend its lifetime. Only direct HTTP 200 responses without `Cache-Control`, `Expires` or `Set-Cookie` headers are eligible.

## Limitations

- Pages without a content-type are refused; Windows-1252 and Latin-1 pages are decoded as Windows-1252.
- Automatic fallback may use paid providers and incur charges.
- Web content is untrusted and may contain prompt injection.
- PDF extraction is not supported.

## Tests

Run `mix test` for the default suite, which excludes network integration tests. `mix test --only integration` runs integration tests and needs provider keys; these calls may incur charges.
