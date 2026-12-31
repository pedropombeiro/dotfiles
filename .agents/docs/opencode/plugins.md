# OpenCode Plugins

Authoring, loading, and version-pinning OpenCode plugins. For core policies,
see [OpenCode Policies](README.md).

## Plan and prose review

Plannotator (the `@plannotator/opencode` plugin and the mise-managed CLI) runs on macOS
only (`yadm.os == "Darwin"`), because its remote mode listens on all interfaces without a
login. On Linux hosts such as the NAS, show plans, long prose drafts, and diffs in chat
and ask for approval with the `question` tool.

On macOS, the Plannotator plugin uses `user-managed` mode to retain `submit_plan`
without injecting its planning prompts or changing agent permissions. From the
built-in `plan` agent, submit completed implementation plans with `submit_plan`.
Always ask clarifications, preferences, and choices through the native `question`
tool first, preserving Home Assistant notifications. Do not substitute Plannotator
question blocks, Inbox questions, or review gates for native questions. The
upstream planning prompt includes question-block guidance, so keep prompt
injection disabled even though it also mentions the native question tool.
The plugin registers
`/plannotator-review`, `/plannotator-annotate`, and `/plannotator-last` natively,
so no installer-managed command files or hooks are needed. Use Plannotator for
code review only when the user wants to review changes the agent made (such as
on request or for protected-config patches), rather than adding an automatic
approval step or opening it when asked to review something.
The standalone CLI is mise-managed from GitHub releases.

Use `plannotator annotate` (or `/plannotator-annotate`) for substantial prose
drafts requiring approval, including MR descriptions, proposals, documentation,
and proposed agent instructions. Keep short approvals and informational answers
in chat. Send every produced implementation plan through Plannotator, including
reference plans gated on a future release: classify a plan by when it applies,
never by whether it needs review. Open a non-plan-agent plan with the
`plannotator` tool (`annotate` action, `gate: true`), or submit it with
`submit_plan` from the `plan` agent. Directly approved work needs no gate, but
a follow-up plan for remaining work does. Plan approval permits the agreed
implementation and creating new commits. Neither plan nor draft approval
authorizes amending, fixing up, or squashing commits, pushes, or external
posting. Closing a review without approval does not authorize implementation.

OpenCode 2 splits plugins by where they run:

- Server plugins go in `plugins` in `opencode.json`. They run in the background service,
  which may not share the terminal's environment.
- Terminal (CLI) plugins go in `plugins` in `cli.base.json` (see
  [Terminal config](README.md#terminal-config)). Anything that talks to the terminal or tmux
  (`opencode-terminal-progress`, `opencode-tmux-indicator`) belongs here.
- Local plugins are files in `~/.config/opencode/plugins/` that default-export
  `{ id, setup(ctx) }`. The shell tool is named `shell`, and file tools take `path`.
  Tool hooks also fire for tools called through Code Mode (`execute`), with the inner
  tool's name.

## Explicitly loaded plugin directories

OpenCode discovers every plugin under `~/.config/opencode/plugins/` and can't pass it
options. A plugin directory that needs options, or that a config alternate should load
only on some machines, lives in `~/.config/opencode/local-plugins/` instead. That folder
is outside the discovery paths, so a plugin there loads only through a path entry:

- `local-plugins/server/<name>/`: listed in `plugins` in `opencode.json` as
  `./local-plugins/server/<name>`. Its `index.ts` runs in the background service, an
  optional `tui.tsx` loads in the CLI automatically, and an optional prebuilt
  `gui-experimental.cjs` loads in OpenCode Desktop.
- `local-plugins/tui/<name>/`: listed in `plugins` in `cli.base.json` as
  `./local-plugins/tui/<name>`. It has only `tui.tsx`, which runs in the CLI.

GUI parts load in the OpenCode Desktop (Electron) app only. The server-served
web UI does not load `gui-experimental.cjs` parts: the served SPA bundle
contains no GUI plugin loader. A plugin with a GUI part degrades to data-only
in the web UI, while its server part still runs
([#137](https://github.com/pedropombeiro/agent-friction/issues/137)).
Upstream feature request: [anomalyco/opencode#60976](https://github.com/anomalyco/opencode/issues/60976).

OpenCode resolves these relative paths against `~/.config/opencode/`. Local `.tsx`
plugins can import `solid-js`, `@opentui/solid`, and `@opencode/plugin/tui` without a
`package.json`; OpenCode provides them at runtime. Run a local plugin's tests with
`mise exec bun -- bun test` from its directory.

Each local plugin documents its behavior, options, and tests in its own README:

- [`session-metrics`](../../../.config/opencode/local-plugins/tui/session-metrics/README.md):
  shows compactions, reported cache reuse, and recorded session/descendant timing in
  the sidebar, with a timing-only footer fallback and a details panel.
- [`provider-credits`](../../../.config/opencode/local-plugins/server/provider-credits/README.md):
  polls OpenRouter and Exa prepaid balances in the background service and shows
  them in the CLI sidebar, optional prompt footer, and OpenCode Desktop composer
  pill. Clicking a balance opens the provider's billing page.
- [`permission-mode`](../../../.config/opencode/local-plugins/tui/permission-mode/README.md):
  toggles the global permission preference with Shift+Tab.
- [`last-session-tab`](../../../.config/opencode/local-plugins/tui/last-session-tab/README.md):
  switches to the previously active session tab with `` <leader>` `` (configurable via
  `options.bind`).
- [`queue-command`](../../../.config/opencode/local-plugins/tui/queue-command/README.md):
  adds `/queue <message>`, which queues a message for the current session instead of
  sending it right away.
- [`temp-file-tail`](../../../.config/opencode/local-plugins/tui/temp-file-tail/README.md):
  toggles a bottom tmux pane with `<leader>o` while keeping focus in OpenCode.
  It prefers files under `$TMPDIR` written by the active session or its
  descendants, with a global fallback restricted to `$TMPDIR/opencode`.
- [`otel-status`](../../../.config/opencode/local-plugins/server/otel-status/README.md):
  shows in the CLI footer whether the collector accepts OTLP requests.
- [`forge-session-title`](../../../.config/opencode/local-plugins/server/forge-session-title/README.md):
  names sessions after the GitHub PR or GitLab MR (`@<author> - Review <topic>`)
  or issue, work item, or epic they work on, supporting full URLs and shorthand
  references (`!123`, `#123`).
- [`confidential-guard`](../../../.config/opencode/local-plugins/server/confidential-guard/README.md):
  loaded on Work machines to detect confidential GitLab items, security repos,
  and RED production tools, withholding confidential output from upstream models
  and automatically switching and locking the session (and its subagents and
  Forgekeeper linked sessions) to GitLab Duo.
- [`permission-autoaccept`](../../../.config/opencode/local-plugins/server/permission-autoaccept/README.md):
  mirrors the TUI permission preference into the background service, auto-accepting
  permission requests that reach `ask` while `cli.json` sets `session.permissions`
  to `autoaccept`, so sessions without a TUI client progress like TUI sessions in
  autoaccept mode.

## Vent routing

[`opencode-vent`](https://github.com/pedropombeiro/opencode-plugins/tree/main/packages/vent)
provides the `vent` tool and the `resolve-vent` skill. For GDK or GitLab
monorepo friction, omit `destination`. The Work config enforces
the GitLab route by checkout path or fetch remote. Get explicit
user approval before creating or updating a GitLab issue.

For personal or dotfiles friction, use the private GitHub repository
[`pedropombeiro/agent-friction`](https://github.com/pedropombeiro/agent-friction).
It's the default destination on personal machines. On Work machines, set
`destination` to `github`. In a GitLab or GDK checkout, also set
`unrelatedReason` to explain why the friction is unrelated to the checkout.
Get explicit user approval before creating or updating an issue there.

Never switch destinations when GitLab or GitHub filing fails.

Pass a source-repo label through the vent tool's `labels` parameter so
automations can group friction by origin: `repo::nas` for friction found in
[`pedropombeiro/nas`](https://github.com/pedropombeiro/nas), and
`repo::dotfiles` for friction found in the dotfiles checkout. The
destination's label scheme only accepts `type::`, `repo::`, and `area::`
prefixed labels; the tool config already adds the generic `agent-friction`
label, so add the source-repo one on top.

When a vent matches only a closed issue, `vent` writes nothing and returns the issue with its
labels. Ask the user, then call `vent` again with `onClosedMatch`: `reopen` for an issue closed
as `resolution::cannot-reproduce` or `resolution::mitigated`, which reopens it, removes its
resolution label, and adds the new occurrence. Use `create` for a `resolution::fixed` or
`resolution::intended` one, which files a new issue that links the closed one. The destinations
in `opencode.json##template` set `reopenLabels` and `resolutionLabelPrefix` to drive that advice.

## Plugins meant for publishing

Some local plugins are trials of plugins that will be published from
[`opencode-plugins`](https://github.com/pedropombeiro/opencode-plugins). Keep their agent
guidance, tool descriptions, defaults, and READMEs generic, so they make sense to users
outside GitLab and outside Pedro's workflows. Describe behavior that any workflow fits,
such as "set every PR/MR the user asks to work on", and leave the workflow-specific part to
the user's request or a skill. For example, the user asks to review the MRs that a recurring
job created, and the agent finds them, then sets them as targets. Never name a
company-specific workflow, project, or schedule in the plugin.

The same applies to plugins published from there. For example,
[`opencode-forgekeeper`](https://github.com/pedropombeiro/opencode-plugins/tree/main/packages/forgekeeper)
started as a local trial. It adds `set_session_target`, prefixes session titles with their
issues and PRs/MRs, shows the PR/MR status in the CLI footer, and notifies the agent about
review feedback. Its plugin and RPC ID is `opencode-forgekeeper` from 2.0.0 on. It replaces
the deprecated `opencode-forge-session-title`, whose stored targets don't carry over.

Forgekeeper's automation rules can run in a Git worktree when the owning checkout sits on
another branch (`"execution": "environment"`). Forgekeeper must be enabled in both
checkouts. A worktree made with a raw `git worktree add` may lack the plugin context:
the linked session's turn is then refused before its first model request, and the attempt
record says "Forgekeeper isn't enabled in `<worktree>`"
([#354](https://github.com/pedropombeiro/agent-friction/issues/354)). Create PR worktrees
through OpenCode's worktree API (`tools.opencode.worktree_create`), so OpenCode registers
them with the project. Forgekeeper removes only the worktrees it created; remove hand-made
ones yourself after the PR/MR merges.

## Editing local plugins

The background service reloads a local plugin as soon as its file changes, so every
intermediate state of a multi-step edit goes live. A tool hook that throws blocks
every tool call, including the edits that would fix it.

- Change a local plugin in one complete write, never as a series of edits.
- Test the new version before writing it: load a copy with `node`, appending
  `export { check }` (or the relevant function) to the source, and run it against
  test cases. Build test inputs such as fake tokens or `rm -rf` at runtime, so that
  the live plugins don't block the test command itself.
- If an agent is locked out, fix or revert the file from a terminal, for example
  with `yadm checkout -- ~/.config/opencode/plugins/<plugin>.js`.

## Testing with an isolated server

To test a plugin or bundle against a throwaway `opencode serve`, point the XDG variables at a
temporary directory. OpenCode has no documented variable that moves only its own config and data.

The isolated server does not load plugins. On OpenCode 2.5.1, a plugin in the isolated plugins
directory never loads. Verified on 2026-12-16 with a bare serve and the managed service flow.
Both discovered and declared plugin entries were tested. An authenticated session did not change
the result. The isolated instance appears to start in a discovery-free mode. Upstream calls this
a vanilla instance, and it skips plugin-directory loading. The switch that selects the mode is
not identified. Do not use the isolated server to verify plugin loading. Use the methods in the
Plugin console output section below.

`opencode` and the tools that plugins spawn resolve through mise shims, and mise derives its own
directories from the same XDG variables. Pin mise to its real directories, or it finds no config,
fails to resolve tools, and can start installing them:

```sh
root="$TMPDIR/opencode/<test>"
XDG_CONFIG_HOME="$root/config" XDG_DATA_HOME="$root/data" \
  XDG_CACHE_HOME="$root/cache" XDG_STATE_HOME="$root/state" \
  MISE_CONFIG_DIR="$HOME/.config/mise" MISE_DATA_DIR="$HOME/.local/share/mise" \
  MISE_CACHE_DIR="$HOME/Library/Caches/mise" MISE_STATE_DIR="$HOME/.local/state/mise" \
  opencode serve --hostname 127.0.0.1 --port <port> </dev/null
```

On Linux, `MISE_CACHE_DIR` is `$HOME/.cache/mise`. Run `mise cache path` to confirm it. Pass
the same variables in the `env` of a spawned process, such as `Bun.spawn`.

Commands that use the managed service, such as `opencode api` and `opencode reload`, start an
isolated service under these variables. It defaults to the shared service's port and fails to
start. With the variables exported, run `opencode service set port <port>` with a free port first.
The setting is stored in the isolated config. Run `opencode service stop` when done. Never run
`opencode reload` without the isolated variables during a test, because it reloads the shared
service that other sessions use.

The isolated API requires authentication. Requests to `/api/` return 401 until you set a
password. Run `opencode service set password <password>` with the variables exported. Then send
HTTP Basic auth with the username `opencode` and that password. The password is stored in the
isolated service config, next to the port setting.

## Plugin console output

Plugin `console.log` and `console.error` output does not reach
`~/.local/share/opencode/log/opencode.log`. Observed on OpenCode 2.4.1 on the
NAS: the log carried the plugin's `loading plugin id=...` line, but the
plugin's own `console.log` message never appeared
([#205](https://github.com/pedropombeiro/agent-friction/issues/205)).
Upstream docs issue: [anomalyco/opencode#71708](https://github.com/anomalyco/opencode/issues/71708).

To confirm a plugin loaded, grep the log for the `loading plugin` line. That
line reaches the log, and it also appears on 2.5.1. To check load-time
behavior, use a throwaway debug plugin that writes what you need to a file
via `node:fs`. The 2.4.1 check of `ctx.app.version` used this method. Do not
rely on console output in the log to confirm a load.

## Plugin Version Pinning

- Third-party npm plugins in `opencode.json` and `cli.base.json` stay pinned to exact versions.
  Renovate keeps those pins current through the `opencode npm plugins pinned in opencode.json
  (server) and cli.base.json (terminal)` custom manager in `~/.renovaterc.json` (grouped as
  `opencode plugins`), preserving the 3-day `security:minimumReleaseAgeNpm` delay and keeping
  `@plannotator/opencode` in lockstep with the Plannotator CLI.
- Packages published from [`pedropombeiro/opencode-plugins`](https://github.com/pedropombeiro/opencode-plugins)
  use `@latest`. OpenCode checks `name@latest` entries on startup and every 24 hours, installs
  newer versions, reloads them automatically, and keeps the previous version running if a new
  version fails to load. Use `@latest`, not a bare package name: a bare name stays on its
  installed version until you run `opencode plugin update`.

Update shared server plugin entries once in `opencode.json##template`. Preserve any
intentional Work-specific entries. The `cli.base.json##default` and
`cli.base.json##class.Work` alternates remain self-contained and are not additive.

To pull a new `@latest` release immediately without waiting for the 24-hour check, run
`opencode plugin update` (or `opencode plugin update <package>`). `mise run dotfiles:update`
also runs `opencode plugin update` and reports upgraded plugins in its change summary.
