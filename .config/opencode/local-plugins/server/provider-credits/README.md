# provider-credits

A local OpenCode V2 plugin (server, CLI, and Desktop GUI) that polls prepaid
credit balances of web service providers in the background service and shows
them in the CLI sidebar/footer and in the OpenCode Desktop composer pill row.
Providers plug in as small descriptors, so adding one is a module with a key
source, an endpoint, and a parser.

## Architecture

- **`index.ts`** (server): shares one ref-counted poll loop (`src/monitor.ts`)
  across OpenCode server locations and serves snapshots and live `changed`
  events over `ProviderCreditsRpc` (`src/rpc.ts`).
- **`tui.tsx`** (CLI): renders the sidebar balance lines and optional prompt
  footer segment from RPC snapshots and events. Clicking a balance opens the
  provider's billing page in the desktop browser, or shows a toast with the URL
  over SSH.
- **`src/gui.tsx` -> `gui-experimental.cjs`** (Desktop): renders a
  `ComposerPill` above the session composer with warning/danger tones, a click
  menu linking to each provider's billing page plus a **Refresh balances** row,
  and a `/credits` command.

## Providers

| Provider | Key source | Balance endpoint | Click opens |
| --- | --- | --- | --- |
| OpenRouter | `OPENROUTER_API_KEY`, then the server credential store, then the `auth.json` file that older versions wrote | `https://openrouter.ai/api/v1/credits`, then `https://openrouter.ai/api/v1/key` | The [credits page](https://openrouter.ai/credits) |
| Exa | `EXA_SERVICE_KEY` | `https://admin-api.exa.ai/team-management/credits` | The [billing page](https://dashboard.exa.ai/billing) |

The account credits endpoint gives the account-wide prepaid balance. Some
keys may not read it, such as budget keys with a spending limit. Those keys
fall back to `https://openrouter.ai/api/v1/key`. That payload also carries
every budget the key's requests run under, and the effective budget: the cap
that blocks requests first. The shown balance is then the effective budget's
remaining, so it is the amount that can actually be spent. Without budgets
it is the key's own remaining allowance: `limit_remaining`, which respects
the key's reset period, or `limit − usage` when the payload has no
`limit_remaining`. The ceiling shown next to the balance, such as
`$1.05 of $6.00 left`, is that cap's limit. A key without a limit or budget
shows nothing.

The Exa endpoint needs a **service key**, not the search API key that
OpenCode's web search uses. Exa enables the Team Management API per team on
request to [support@exa.ai](mailto:support@exa.ai); the service key is then
created on the Service keys tab of the
[API keys page](https://dashboard.exa.ai/api-keys). Export `EXA_SERVICE_KEY` in
the environment that starts the OpenCode background service.

A provider whose key is missing renders nothing and does no requests, so the
plugin is quiet on machines that do not use that provider.

## Display

### CLI

The sidebar shows one line per provider:

- `OpenRouter $1.05 of $6.00 left` and `Exa $412.37 left`, with the balance
  emphasized. `of $6.00` names the ceiling of the cap the balance counts
  against. The line is amber at or below `warnBelow` dollars and red at zero
  or less.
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

### Desktop

The `ComposerPill` above each session's composer shows the balances that apply
to the routed session. A model-scoped provider, such as OpenRouter, appears
only while the session's model runs on it; a flat-billing provider, such as
Exa, always appears. The pill shows `Exa $412.37 left` on a local model and
`OpenRouter $1.05 · Exa $412.37` on an OpenRouter model,
and stays hidden when no provider applies or has a key. Its icon reflects the
worst balance tone (`warning` at or below `warnBelow`, `danger` at zero or
less). Clicking the pill opens a menu with each shown provider's next budget
reset, how long ago the data was fetched, a near expiry, and the billing link;
the balance itself shows in the pill's label. Each budget the key runs under
gets its own display-only row with remaining and limit. A **Refresh balances**
action sits at the end. Running `/credits` forces a refresh and toasts the
balances of every configured provider with any near expiry.

## Loading and options

`opencode.json##template` loads this directory once so OpenCode loads the
server, CLI, and Desktop GUI parts together:

```jsonc
{
  "package": "./local-plugins/server/provider-credits",
  "options": { "footer": ["openrouter"] }
}
```

OpenCode supplies the runtime dependencies, so the directory needs no
`package.json`.

| Option | Default | Meaning |
| --- | --- | --- |
| `intervalMinutes` | `5` | Poll interval in minutes, with a floor of one minute. Balances can lag usage by up to five minutes. Three missed intervals mark a balance stale. |
| `warnBelow` | `5` | Balance in dollars at or below which a line or pill turns amber. Zero or less is always red. |
| `sidebar` | `["*"]` (every provider) | Provider ids shown in the CLI sidebar and Desktop composer pill, in display order. `*` stands for every provider. `[]` shows none. The Desktop pill further filters them to the balances that apply to the session's model. |
| `footer` | `[]` (none) | Provider ids that may contribute a CLI prompt-footer segment. Only the provider of the session's selected model shows, without a label. `*` stands for every provider; `[]` shows none. |

## Rebuilding the Desktop bundle

When `src/gui.tsx`, `src/credits.ts`, or `src/rpc.ts` changes, rebuild the
tracked `gui-experimental.cjs` bundle using Vite and `@opencode/plugin/gui/vite`
(for example from `~/Developer/github.com/pedropombeiro/opencode-plugins`):

```sh
GUI_ENTRY="$HOME/.config/opencode/local-plugins/server/provider-credits/src/gui.tsx" \
  GUI_OUT="$HOME/.config/opencode/local-plugins/server/provider-credits/gui-experimental.cjs" \
  node node_modules/vite/bin/vite.js build --config .mise/vite.gui.config.mjs
```

## Tests

Unit tests and bundle import checks need only Bun:

```sh
mise exec bun -- bun test src
```

The CLI render test (`tui.test.tsx`) and Desktop fixture test (`gui.test.ts`)
need `@opencode/plugin`, `@opentui/core`, `@opentui/solid`, and `solid-js` in
`node_modules` (for example by copying the plugin into a scratch directory with
a symlink to `~/Developer/github.com/pedropombeiro/opencode-plugins/node_modules`):

```sh
mise exec bun -- bun test --preload @opentui/solid/preload
```
