# provider-credits

A CLI plugin for OpenCode V2 that shows the prepaid credit balances of web
service providers in the sidebar, so every balance is visible in one
place. Providers plug in as small descriptors, so adding one is a module with
a key source, an endpoint, and a parser.

A click on a balance opens the provider's billing or credits page in the
desktop browser; where there is no browser to send it to, such as a TUI over
SSH, a toast names the URL instead.

## Providers

| Provider | Key source | Balance endpoint | Click opens |
| --- | --- | --- | --- |
| OpenRouter | `OPENROUTER_API_KEY`, then the server credential store, then the `auth.json` file that older versions wrote | `https://openrouter.ai/api/v1/credits`, then `https://openrouter.ai/api/v1/key` | The [credits page](https://openrouter.ai/credits) |
| Exa | `EXA_SERVICE_KEY` | `https://admin-api.exa.ai/team-management/credits` | The [billing page](https://dashboard.exa.ai/billing) |

The account credits endpoint gives the account-wide prepaid balance. Some
keys may not read it, such as budget keys with a spending limit. Those keys
fall back to `https://openrouter.ai/api/v1/key`. The shown balance is then
the key's own remaining allowance: `limit_remaining`, which respects the
key's reset period, or `limit − usage` when the payload has no
`limit_remaining`. A key without a limit shows nothing.

The Exa endpoint needs a **service key**, not the search API key that
OpenCode's web search uses. Exa enables the Team Management API per team on
request to [support@exa.ai](mailto:support@exa.ai); the service key is then
created on the Service keys tab of the
[API keys page](https://dashboard.exa.ai/api-keys). Export the key in the
shell that starts OpenCode:

```sh
export EXA_SERVICE_KEY=...
```

A provider whose key is missing renders nothing and does no requests, so the
plugin is quiet on machines that do not use that provider.

## Display

The sidebar shows one line per provider:

- `OpenRouter $1.08 left` and `Exa $412.37 left`, with the balance emphasized.
  The line is amber at or below `warnBelow` dollars and red at zero or less.
- `$20.00 expires 1 Feb` under a balance when the soonest credit expiry is
  within 30 days.
- `· stale` after a balance when no poll has refreshed it for three poll
  intervals. One failed poll keeps the plain balance, because a single
  timeout is normal.
- `<Provider> unavailable` when the first fetch for that provider fails.
  Later failures keep the last good balance, because balances can lag recent
  usage by up to five minutes; three missed intervals mark it stale.

The prompt footer shows one segment, such as `$1.08 left`, for the provider
that the session's selected model runs on. The segment appears only while
that provider is listed in the `footer` option and its balance has loaded,
and it carries no provider label, because at most one provider can match.
The row clips from the right when the footer runs out of space. The sidebar
must be visible for the sidebar lines; a narrow terminal hides them together
with the other sidebar content.

The balances show in every session. The OpenRouter number is the account-wide
prepaid balance when the key may read it, and the key's own allowance
otherwise. This differs from the previous behavior, where the OpenRouter
segment in the footer appeared only in sessions that ran on an OpenRouter
model.

## Loading and options

A missing `sidebar` option means every provider, and a missing `footer` option
means none, so a plugin loaded without options only fills the sidebar. `*`
stands for every provider in both lists.

Both `cli.base.json` alternates load this directory as an object and name the
footer segment; the sidebar needs no option:

```jsonc
{
  "package": "./local-plugins/tui/provider-credits",
  "options": { "footer": ["openrouter"] }
}
```

OpenCode supplies the runtime dependencies, so the directory needs no
`package.json`.

| Option | Default | Meaning |
| --- | --- | --- |
| `intervalMinutes` | `5` | Poll interval in minutes, with a floor of one minute. Balances can lag usage by up to five minutes. Three missed intervals mark a balance stale. |
| `warnBelow` | `5` | Balance in dollars at or below which a line turns amber. Zero or less is always red. |
| `sidebar` | `["*"]` (every provider) | Provider ids whose balances show in the sidebar, in display order. `*` stands for every provider. `[]` shows none. |
| `footer` | `[]` (none) | Provider ids that may contribute a prompt-footer segment. Only the provider of the session's selected model shows, without a label. `*` stands for every provider; `[]` shows none. |

To pass options, load the plugin as an object with a `package` and an
`options` key instead of a plain string.

## Tests

```sh
mise exec bun@1.3.10 -- bun test src
```

The render test additionally needs `@opencode/plugin`, `@opentui/core`,
`@opentui/solid`, and `solid-js` available in a scratch directory. The
runtime pairs with solid-js 1.x; 2.x drops `splitProps`, which the preload
needs:

```sh
mise exec bun@1.3.10 -- bun test --preload @opentui/solid/preload
```
