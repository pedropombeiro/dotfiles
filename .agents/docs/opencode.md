# OpenCode Policies

For everyday controls and common tasks, see the [OpenCode cheat sheet](../../.github/cheatsheets/opencode.md).

## Skill loading

- Shared skills live in `~/.agents/skills`. OpenCode's global `skills` directory
  links there. OpenCode also discovers `~/.claude/skills` automatically.
- Work-only skills live in `~/.agents/skills.work`. Only the Work branch of
  `opencode.json##template` adds that directory through `skills`.
- `AGENTS.md##template` adds the Work routing summary and pointer to `~/.agents/docs/work.md`
  only on Work machines, through a `{% if yadm.class == "Work" %}` block. OpenCode 2
  accepts the `instructions` config field but does not load its entries.
- Keep work-only skills out of all shared discovery directories. The
  `sync-work-skills.zsh` helper relocates legacy installations, creates available
  work-repository links on Work machines, and runs from the relink workflow.
- `~/.config/yadm/scripts/lib/work-skills.zsh` is the single list of work-only skill
  names, shared by `sync-work-skills.zsh` and the `run-checks` lock-file check.
- Use `~/.config/yadm/scripts/sync-work-skills.zsh --update` for upstream skill
  updates. It skips work-only updates on personal machines and relocates snapshots
  recreated by the installer. The ClickHouse snapshot and its lock entry remain
  managed by `npx skills`.
- `handoff` is a locally maintained, platform-neutral skill tracked by YADM.
  Do not replace it with a link to the work repository.

The background service reloads config from watched config directories
automatically; run `opencode reload` to force it, and `opencode service restart`
after changing environment variables or unwatched local plugin dependencies.
`opencode debug config` lists each config source with its normalized content, not
the merged result. Project-local skills remain scoped to their repository.
Permission `allow` entries do not form an allowlist.

## Permission audits

Before recommending a new permission rule from session history, confirm that the
call actually prompted. A tool name without its own rule does not prove a prompt:

- Wrapper tools check their own action. Every `lazy-mcp` downstream call checks
  `lazy-mcp_invoke_command` with resource `*`, so a rule such as
  `gitlab_get_merge_request` has no effect on a call routed through `lazy-mcp`.
- `~/.config/opencode/plugins/lazy-mcp-permissions.js` adds per-command checks for
  `lazy-mcp` calls. It re-evaluates the agent's `lazy-mcp_invoke_command` rules
  against the resource `server/command`, so allow a read-only command in
  `opencode.json` with a rule such as `"resource": "gitlab/get_*"`, placed in
  the shared grants section or in the Work block for Work-only commands.
  **Allow always** saves an approval for the whole wrapper. The plugin ignores
  that approval, so per-command approvals belong in `opencode.json`.
- Saved **Allow always** approvals live in the `permission` table of
  `~/.local/share/opencode/opencode.db` and apply on top of the config.
- Session history stores calls in `session_message` (V2) and `part` (legacy). The
  same calls can appear in both, so count from one table.

## Protected OpenCode config

`opencode.json##template` denies the `edit` action for `~/.config/opencode/*`, so an
agent can't change its own instructions, permissions, or plugins. The rule applies
in every workspace, including `~`. A multi-file edit that includes one denied path
fails with `permission.rejected` and applies nothing, even when the other paths are
allowed.

When the user approves a change that touches this directory, deliver it as a patch:

1. Create a scratch directory under `${TMPDIR:-/tmp}/opencode/`. Copy every file in
   the change set into both `a/` and `b/`, keeping each path relative to `$HOME`,
   for example `a/.config/opencode/AGENTS.md##template`. Include files outside the
   protected directory too, so the user reviews and applies the change set at once.
1. Edit only the copies under `b/`. Create new files only under `b/`.
1. From the scratch directory, run `git diff --no-index --no-prefix a b > change.patch`.
   Exit status 1 means the trees differ. Don't use plain `diff -u`: Plannotator shows a
   patch without `diff --git` headers as empty, and still reports "no changes requested".
1. Run `~/.config/yadm/scripts/validators/check-yadm-patch.sh <path>/change.patch`
   using the patch's absolute path. The helper rejects option flags and checks the
   patch against `$HOME` without applying it (`yadm apply` is denied for agents).
1. Show the patch with `plannotator review --patch-file <path> --title "<summary>"`.
   For annotations, edit `b/`, regenerate the patch, and review it again. On a machine
   without `plannotator`, such as the NAS, run `command -v plannotator` first. If it's
   missing, paste the patch (without the `index` lines) in chat, then ask for approval
   with the `question` tool and offer to show the full diff. Request changes the same way:
   edit `b/`, regenerate the patch, and ask again. The NAS has no Plannotator because its
   remote mode listens on every interface without a login.
1. After approval, give the user these commands, and name the protected paths:

   ```sh
   cd ~ && yadm apply <path>/change.patch
   yadm alt  # only when the patch changes a ##template file
   ```

Don't apply the patch yourself, and don't write protected files through shell
commands. The deny rule exists so the user applies these changes.

## Unattended agents

An agent that runs without anybody at the keyboard needs its own permissions, because the global ones ask before a shell
command and allow every question. Rules combine in order: lower-priority configuration first, global rules next, agent
rules last, and the last match wins. A rule in an agent therefore overrides a global rule of the same action.

- A request that no rule matches resolves to `ask`. A non-interactive run (`opencode run`) rejects such a request instead
  of prompting, and the model continues without the tool.
- `external_directory` is checked before `read` and `edit`, so the global ask covers every path outside the project
  directory. A file the run needs outside the project needs an `external_directory` allow and a `read` allow for the same
  path, and a deny for the same path wins over both.
- `{env:VAR}` in a config file resolves in the OpenCode service process, not in the client that started the run, and the
  service doesn't carry the client's environment. A model reference that uses one resolves to nothing, so the run has to
  name the model on the command line, or the caller has to write the resolved value into the config it deploys.
- An agent can set `hidden: true`, which keeps it out of the agent picker and the subagent catalog while
  `opencode run --agent <id>` still selects it.
- A project config can define agents, and one in the session's own directory is the narrowest place for an agent that
  only that session needs. The Readeck video takeaways pipeline on the NAS works that way: the NAS repository holds
  `compose/readeck/video-takeaways-agent.jsonc`, and the daemon copies it into the pipeline's work directory at startup.

## Secret Protection

`~/.config/opencode/plugins/env-protection.js` is a plain tracked file, so it is active on
every machine. It's a thin entry point: the logic lives in
`~/.config/opencode/lib/env-protection/guards.mjs`, outside the plugin discovery path, with
tests in `guards.test.mjs`. Run them with `node --test` from that directory. Bun doesn't run
on the NAS.

`env-protection.json` lists the protected paths per machine. `secretDirs` holds directories
whose every file is one secret. `secretFiles` holds individual files, parsed by format:
`.pgpass` (password field), `.env` (keys that look secret, not `*_HEADER`), YAML (every key
except `*user`), JSON (string values under keys that look secret, such as `token` and
`jwt_key`, so entity IDs and timestamps in Home Assistant's `.storage/auth` aren't redacted),
and anything else as one value. Both lists accept `~/` and `*` path segments. When a
directory is renamed, such as `secrets/` to `.secrets/`, update the paths here, because a path
that no longer exists is silently ignored. The plugin:

- Blocks file tools on protected paths and `.env` files. `.env.example`, `.sample`,
  `.template`, and `.tpl` stay readable and editable, both here and in the permission rules,
  because they hold placeholders and `op://` references, not values.
- Refuses shell commands that dump or encode a protected path, such as `xxd`, `od`,
  `strings`, `base64`, `head -c`, `tail -c`, `dd`, and `cut -c`. Relative paths resolve
  against the shell tool's `workdir`. Metadata commands such as `ls -l`, `stat`, and
  `test -r` still work. The check covers the whole command, so a dump tool anywhere in it
  blocks a protected path anywhere else in it. Run the two in separate commands. An escaped
  dot, as in the grep pattern `\.env`, isn't read as a path.
- Redacts every protected value from all tool output and from replayed history, whether or
  not the command named the file. It matches each value and its hex, base64, base64url, and
  URL-encoded forms, plus any 12-character run of a high-entropy value or its hex form,
  ignoring whitespace. Values shorter than 8 characters and `*_user` files aren't redacted.
  Composite values such as URIs contribute their secret-looking parts, not host names. The
  index refreshes at most every 10 seconds when protected files change.
- Detects common structured tokens, including 1Password service account tokens (`ops_`).
- Refuses any tool call whose input contains a structured secret or a protected value,
  except `read`, `grep`, and `glob`, which stay local. That covers file writes, MCP calls
  through `lazy-mcp`, web search and fetch, and subagent prompts. Shell commands are checked
  only when they print or write text (`echo`, `printf`, `tee`, heredocs), because commands
  such as `curl -H` can legitimately pass a token.

These are guardrails against mistakes, not a boundary: an agent running as the same user can
still read a protected file in ways the plugin doesn't recognize.

Home-directory path rules are `permissions` entries with a `read` or `edit` action, for
example `{ "action": "read", "resource": "~/.ssh/*", "effect": "deny" }`. OpenCode expands
a leading `~` for `read`, `edit`, and `external_directory` resources, but not for `shell`,
so these rules do not stop `cat ~/.ssh/...`. A `*` in a rule also matches nested paths.
Reads under `~/.config/opencode/` ask instead of being denied, so an agent can inspect
config or skills with approval. `opencode run` rejects
such reads automatically.

Redaction markers are transit-only. The plugin blocks rather than rewrites file-write content
that contains a structured secret, so it cannot persist a marker over the original value.

## OpenCode versions

Every machine runs OpenCode 2. `opencode.json##template` uses the native V2 format:
an ordered `permissions` array (last match wins), `providers`, `mcp.servers`, and
`agents.title.model`. The Work provider allowlist uses top-level `policies` with a
`provider.use` deny rule followed by explicit allows. When migrating another config,
compare `opencode debug config` output for the old and new files, loaded as project
configs from scratch directories.
The NAS (`distro.qts`) gets OpenCode 2 from the `opencode-legacy-glibc` build and uses
the non-Work server configuration and `##default` terminal config. Do not add
OpenCode 1 fallbacks (`plugin`, `tui.json`, `server()` plugin entrypoints, `--pure`).

## Plugins

### Plan and prose review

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
so no installer-managed command files or hooks are needed. Use code review
manually when requested, rather than adding another automatic approval step.
The standalone CLI is mise-managed from GitHub releases.

Use `plannotator annotate` (or `/plannotator-annotate`) for substantial prose
drafts requiring approval, including MR descriptions, proposals, documentation,
and proposed agent instructions. Keep short approvals and informational answers
in chat. Plan approval permits the agreed implementation, and neither plan nor
draft approval authorizes commits, pushes, or external posting. Closing a review
without approval does not authorize implementation.

OpenCode 2 splits plugins by where they run:

- Server plugins go in `plugins` in `opencode.json`. They run in the background service,
  which may not share the terminal's environment.
- Terminal (CLI) plugins go in `plugins` in `cli.base.json` (see
  [Terminal config](#terminal-config)). Anything that talks to the terminal or tmux
  (`opencode-terminal-progress`, `opencode-tmux-indicator`) belongs here.
- Local plugins are files in `~/.config/opencode/plugins/` that default-export
  `{ id, setup(ctx) }`. The shell tool is named `shell`, and file tools take `path`.
  Tool hooks also fire for tools called through Code Mode (`execute`), with the inner
  tool's name.

### Explicitly loaded plugin directories

OpenCode discovers every plugin under `~/.config/opencode/plugins/` and can't pass it
options. A plugin directory that needs options, or that a config alternate should load
only on some machines, lives in `~/.config/opencode/local-plugins/` instead. That folder
is outside the discovery paths, so a plugin there loads only through a path entry:

- `local-plugins/server/<name>/`: listed in `plugins` in `opencode.json` as
  `./local-plugins/server/<name>`. Its `index.ts` runs in the background service, and an
  optional `tui.tsx` loads in the CLI automatically.
- `local-plugins/tui/<name>/`: listed in `plugins` in `cli.base.json` as
  `./local-plugins/tui/<name>`. It has only `tui.tsx`, which runs in the CLI.

OpenCode resolves these relative paths against `~/.config/opencode/`. Local `.tsx`
plugins can import `solid-js`, `@opentui/solid`, and `@opencode/plugin/tui` without a
`package.json`; OpenCode provides them at runtime. Run a local plugin's tests with
`mise exec bun -- bun test` from its directory.

Each local plugin documents its behavior, options, and tests in its own README:

- [`session-metrics`](../../.config/opencode/local-plugins/tui/session-metrics/README.md):
  shows compactions, reported cache reuse, and recorded session/descendant timing in
  the sidebar, with a timing-only footer fallback and a details panel.
- [`permission-mode`](../../.config/opencode/local-plugins/tui/permission-mode/README.md):
  toggles the global permission preference with Shift+Tab.
- [`last-session-tab`](../../.config/opencode/local-plugins/tui/last-session-tab/README.md):
  switches to the previously active session tab with `` <leader>` `` (configurable via
  `options.bind`).
- [`queue-command`](../../.config/opencode/local-plugins/tui/queue-command/README.md):
  adds `/queue <message>`, which queues a message for the current session instead of
  sending it right away.
- [`temp-file-tail`](../../.config/opencode/local-plugins/tui/temp-file-tail/README.md):
  toggles a bottom tmux pane with `<leader>o` while keeping focus in OpenCode.
  It prefers files under `$TMPDIR` written by the active session or its
  descendants, with a global fallback restricted to `$TMPDIR/opencode`.
- [`otel-status`](../../.config/opencode/local-plugins/server/otel-status/README.md):
  shows in the CLI footer whether the collector accepts OTLP requests.
- [`forge-session-title`](../../.config/opencode/local-plugins/server/forge-session-title/README.md):
  names sessions after the GitHub PR or GitLab MR (`@<author> - Review <topic>`)
  or issue, work item, or epic they work on, supporting full URLs and shorthand
  references (`!123`, `#123`).
- [`confidential-guard`](../../.config/opencode/local-plugins/server/confidential-guard/README.md):
  loaded on Work machines to detect confidential GitLab items, security repos,
  and RED production tools, withholding confidential output from upstream models
  and automatically switching and locking the session (and its subagents and
  Forgekeeper linked sessions) to GitLab Duo.

### Vent routing

[`opencode-vent`](https://github.com/pedropombeiro/opencode-plugins/tree/main/packages/vent)
provides the `vent` tool and the `resolve-vent` skill. For GDK or GitLab
monorepo friction, omit `destination`. The Work config enforces
the confidential GitLab route by checkout path or fetch remote. Get explicit
user approval before creating or updating a GitLab issue.

For personal or dotfiles friction, use the private GitHub repository
[`pedropombeiro/agent-friction`](https://github.com/pedropombeiro/agent-friction).
It's the default destination on personal machines. On Work machines, set
`destination` to `github`. In a GitLab or GDK checkout, also set
`unrelatedReason` to explain why the friction is unrelated to the checkout.
Get explicit user approval before creating or updating an issue there.

Never switch destinations when GitLab or GitHub filing fails.

When a vent matches only a closed issue, `vent` writes nothing and returns the issue with its
labels. Ask the user, then call `vent` again with `onClosedMatch`: `reopen` for an issue closed
as `resolution::cannot-reproduce` or `resolution::mitigated`, which reopens it, removes its
resolution label, and adds the new occurrence. Use `create` for a `resolution::fixed` or
`resolution::intended` one, which files a new issue that links the closed one. The destinations
in `opencode.json##template` set `reopenLabels` and `resolutionLabelPrefix` to drive that advice.

### Plugins meant for publishing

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

### Editing local plugins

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

### Testing with an isolated server

To test a plugin or bundle against a throwaway `opencode serve`, point the XDG variables at a
temporary directory. OpenCode has no documented variable that moves only its own config and data.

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

## Terminal config

OpenCode rewrites `~/.config/opencode/cli.json` through a temp file and a rename whenever
a setting changes in the UI, so a yadm alternate symlink there does not survive. The
tracked terminal config (keybinds, scroll, CLI plugins) lives in `cli.base.json##default`
and `cli.base.json##class.Work` instead. `~/.shellrc/rc.d/opencode.sh` exports it as
`OPENCODE_CLI_CONFIG_CONTENT`, which overrides `cli.json` and is never written back.

- `cli.json` is untracked and belongs to OpenCode; it holds UI choices such as theme and
  sidebar. Do not track it or link it.
- Keys set in `cli.base.json` win over the UI, and arrays such as `plugins` replace the
  `cli.json` value instead of merging. Put settings there only when they must be the same
  on every machine.
- Open a new shell after editing `cli.base.json` so the environment variable picks it up.
- `cli.base.json` is JSONC: it carries comments, and OpenCode parses the variable with a
  JSONC parser. Anything else that reads `OPENCODE_CLI_CONFIG_CONTENT` must parse JSONC
  too, as `permission-mode` does. Plain `JSON.parse` fails on the first comment.

Both `cli.base.json` alternates disable `agent.cycle`, so Shift+Tab is free for the
[`permission-mode`](../../.config/opencode/local-plugins/tui/permission-mode/README.md)
plugin. Tab still cycles agents in reverse, and the agent picker remains available.

## Models

Model selections are defined once in `~/.config/mise/conf.d/` and referenced by
`opencode.json##template`, `confidential-guard`, and `git-ai-commit-msg`:

- `OPENCODE_PLAN_MODEL`, `OPENCODE_BUILD_MODEL`, and `OPENCODE_FAST_MODEL`
  control the top-level default/Plan, Build, and Explore/Title/commit models
  (`general` inherits the parent session's model). Shared defaults live in
  `~/.config/mise/conf.d/opencode.toml`; Work overrides them to Vertex Gemini 4
  in `~/.config/mise/conf.d/env.work.toml`.
- `OPENCODE_DUO_PLAN_MODEL`, `OPENCODE_DUO_BUILD_MODEL`, and
  `OPENCODE_DUO_FAST_MODEL` in `~/.config/mise/conf.d/opencode.toml` name the
  canonical GitLab Duo models used when
  [`confidential-guard`](../../.config/opencode/local-plugins/server/confidential-guard/README.md)
  or `git-ai-commit-msg` switches a confidential/security session to Duo.
- `OPENCODE_OFFLINE_MODEL` in `~/.config/mise/conf.d/opencode.toml` configures
  the offline fallback for `git-ai-commit-msg` on personal machines;
  `~/.config/mise/conf.d/env.work.toml` clears it on Work machines where
  `provider.use` policy denies `ollama`.
- The Go models share one monthly allowance pool, but each model has its own
  limit, so a model with a small limit burns the allowance faster. The fast
  slots use `opencode-go/mimo-v2.6-flash`: it speaks the OpenAI-compatible API
  that the proxy forwards, and its $60 monthly limit against Claude Haiku's $15
  makes it cheaper per token of the same request.

YADM links `~/Developer/gitlab.com/opencode.jsonc` (plus the GDK and Caproni
roots) for formatter overrides without forcing GitLab Duo globally. To select a
model for a single run, use `opencode run --model`; `OPENCODE_COMMIT_MODEL`
overrides `git-ai-commit-msg` (and must use `gitlab/*` in confidential checkouts).

The shared service must start with the mise environment so both variables are set.
After changing model variables, run `mise exec -- opencode service restart` from a
fresh interactive shell to preserve the telemetry environment too. Config reloads
do not refresh the service's environment. Existing sessions can retain their
explicitly selected model.

## Go subscription cost

OpenCode Go reports `usage.cost = 0` for requests that the Go subscription covers.
OpenCode prefers the provider-reported cost over its own catalog estimate, and a
reported zero is authoritative, so every Go session records a cost of zero and the
Grafana cost panels stay empty for Go models. The same payload carries the list
price in `usage.opencode.list_cost`.

A local proxy closes the gap:

- `~/.config/yadm/scripts/opencode-go-cost-proxy.mjs` is a dependency-free Node
  script that listens on `127.0.0.1:47990` and forwards to
  `https://opencode.ai/inference/go`. It sets `usage.cost` to the reported list
  price, but only when the response reports zero. A real charge, which happens
  when Go's Extra Usage falls back to Console credits, is left untouched, and a
  response without a list price drops the zero so OpenCode falls back to the
  catalog price. It rewrites JSON bodies and streamed frames, passes errors and
  non-JSON bodies through, answers `GET /healthz` with `{"status":"ok"}`, and
  returns 502 when the upstream is unreachable. It logs no headers, tokens, or
  prompt content.
  - A client that goes away cancels the upstream request, so a stopped request
    doesn't keep generating and burning allowance.
  - A failure that arrives after the response started drops the connection
    instead of ending it, so OpenCode sees an error rather than a truncated
    success.
  - A request body over the limit gets a 413 instead of a reset.
  - A stream frame is rewritten whatever its line terminator is, and a frame
    that carries several data lines is joined before it is parsed.
  - The Anthropic models, such as Claude Haiku, speak the Messages API, which
    Go serves under `/anthropic/v1/messages`. The `baseURL` covers the
    OpenAI-compatible path, so the proxy maps a Messages request to the
    Anthropic path. Without the mapping, every Anthropic model answers 404.
  - The Google models speak the Gemini API, whose generate calls end in
    `:generateContent` or `:streamGenerateContent` after `/models/<model>:`.
    The proxy re-roots those requests under `/google/v1beta`. Without the
    mapping, every Gemini model answers 404.
  - Go's Anthropic endpoint rejects `thinking.adaptive.block_binding`, which
    the AI SDK sends so a cached prefix survives a mismatch. The proxy drops
    the field, which keeps the request usable.
- `opencode.json##template` points the `opencode-go` provider at
  `http://127.0.0.1:47990/openai/v1` in the non-Work branch, so the Mac and the
  NAS use it. Only the `baseURL` changes; the credentials and the
  `x-opencode-org-id` header still come from the `opencode` integration.
- On macOS, `~/.config/yadm/scripts/run-opencode-go-cost-proxy.sh` starts the
  proxy through the `bootstrap.macos.launchd.agents.opencode-go-cost-proxy`
  LaunchAgent. The log is in `$XDG_STATE_HOME/opencode-go-cost-proxy/proxy.log`.
  The agent runs after a script change needs a manual restart, because apply
  reloads the plist without restarting a running agent:
  `launchctl kickstart -k gui/$(id -u)/dev.mise.opencode-go-cost-proxy`. mise
  names the label `dev.mise.<agent>`, not the bare agent name.
- On the NAS, the `opencode-go-cost-proxy` Compose stack runs the same script
  from the NAS's YADM checkout and publishes it on the NAS loopback, where the
  host OpenCode service reaches it. A `yadm pull` on the NAS updates the
  script, but the running container keeps the old one until
  `mise run compose:recreate -- opencode-go-cost-proxy` runs from
  `/share/Container/compose/opencode-go-cost-proxy/`.

Removing the `baseURL` override restores direct access to OpenCode Go. The
override puts the proxy on the path to the provider, so OpenCode has no other
way to reach it while the proxy is down. The proxy and its supervision are
built for that:

- The upstream request is retried when the network is briefly gone, which is
  what happens right after a wake-up, and when the upstream answers with a
  temporary error. The retries stop as soon as the client goes away.
- The process survives an unhandled error and a busy port. An error is logged
  and the proxy keeps serving, because a restart takes every request in
  between with it.
- launchd restarts the proxy within five seconds of a crash, through
  `bootstrap.macos.launchd.agents.opencode-go-cost-proxy`.
- The `bootstrap.macos.launchd.agents.opencode-go-cost-proxy-watchdog`
  LaunchAgent probes `GET /healthz` every 30 seconds and restarts the proxy
  after two failed probes, which catches a process that runs but no longer
  serves. Its log is in `$XDG_STATE_HOME/opencode-go-cost-proxy/watchdog.log`.
- On the NAS, Docker restarts the container after a crash, and
  `scripts/cron.d/check-opencode-go-cost-proxy.sh` restarts a container that
  Docker reports as unhealthy.

The proxy has its own tests:

```sh
mise exec -- node --test ~/.config/yadm/scripts/opencode-go-cost-proxy.test.mjs
```

The `session-metrics` plugin shows the Go allowance for Go sessions, warns when
the proxy doesn't answer, and links to the Console page that shows the credit
balance. See
[its README](../../.config/opencode/local-plugins/tui/session-metrics/README.md).

### Context budget

The Go models report a 1M context window, so a session keeps growing until it
is far past the long-context pricing tier, and every request re-sends the
whole conversation. `opencode.json##template` caps the Go models at 150k
input.

The compaction ceiling is the model's own window minus the buffer, and the
buffer is a share of that window. A Go session therefore compacts around 127k
tokens, at 15%. The Work class keeps its 83% buffer, because its models are
not capped and the buffer is what keeps them below the 200k tier. The GitLab
Duo models keep the catalog limits, so on the NAS their window is the
catalog's, and the same 15% buffer leaves them a much higher ceiling than the
Go models have.

The compaction summary re-sends the whole context, so it runs on the fast
model, which is the cheapest model on the meter. The `tool_output` caps keep a
single tool result from pushing the conversation past the ceiling.

## Managed server configuration

Edit `~/.config/opencode/opencode.json##template`, then run `yadm alt` to render
`opencode.json`. Keep shared settings outside the class conditionals.

Within `permissions`, the last matching rule wins. Put defaults first, then
shared grants and the NAS and Work blocks. Keep prompt overrides after the
grants they qualify, and keep each explicit GET exception after its API prompt
rules. Shared protected-path and command denies come last. NAS secret-path
denies follow the `.env` sample-file exceptions so those exceptions cannot
allow reads under NAS secret directories.
The rendered file is untracked and must not be staged.

OpenCode 2.3.0 writes server config when `opencode mcp add --global` adds a server
or `config.update` changes the shell. If you use either action, copy the resulting
change into the template before running `yadm alt`, which overwrites the rendered
file. Terminal preferences remain in the separately managed `cli.json`.

## Commit message generator

`~/.local/bin/git-ai-commit-msg` backs Lazygit's `Ctrl+G` command. It calls
`opencode api post /api/experimental/generate/text` through the shared service.
Stateless generation uses the server's base provider configuration without creating
a session or running an agent. The request contains only the commit-writing prompt,
diff, staged name/status metadata, and selected model. Session tools and instructions
are not part of the request. No archiving or session deletion is needed.

- **API**: the endpoint is experimental. The script validates `.data.text` and
  reports API errors, including the response body, which carries the error tag
  that the status line alone does not. It retries a request that fails with
  `ModelNotFoundError` or an HTTP 503, which a booting server or a provider
  catalog reload answers, within the same 90-second deadline. A deterministic
  provider error behind a 502 is not retried. It stops waiting after 90
  seconds, but the server request may continue after the client exits.
- **Diff budget**: minified bundles and source maps contribute only their
  diff headers and structural metadata, such as additions, deletions, and renames.
  Other files, including lockfiles and build configuration, retain up to 4 KB
  per file and 12 KB overall. Headers and structural metadata share a separate
  4 KB budget; staged statuses have another 4 KB budget. If a file header cannot
  fit, its content is omitted too. Omission markers identify trimmed content.
  The same filtering applies to stdin diffs.
- **Request transport**: `opencode api --data` accepts inline JSON, not stdin or
  `@file` syntax. Diff budgets keep the request below the argument-size limit.
- **Credentials**: the shared service owns provider credentials and token reuse.
  The script no longer derives a private config or uses `opencode-commit` data.
- **Tests**: run `node --test ~/.config/yadm/tests/git-ai-commit-msg.test.mjs`
  for mocked API, diff-budget, model-selection, and error-handling checks.
- **yadm**: the `yadm` wrapper takes about 0.7 s per call, while `git` against
  `~/.local/share/yadm/repo.git` takes about 35 ms. Read-only commands in the script use `git
  --git-dir ... --work-tree "$HOME"`. Only the commit itself calls `yadm`. Avoid `yadm` in any
  interactive hot path.
- **Model**: uses `OPENCODE_FAST_MODEL` from mise (`OPENCODE_DUO_FAST_MODEL` in
  confidential/security repos, branches, or unverified GitLab branch issues, and
  `OPENCODE_OFFLINE_MODEL` when offline on machines that allow it).
  `OPENCODE_COMMIT_MODEL` overrides default and offline selection, and is
  validated to use `gitlab/*` in confidential checkouts.

## Plugin Version Pinning

npm plugins in `opencode.json` and `cli.base.json` are pinned to exact versions, not `@latest`.

OpenCode installs each entry into `~/.cache/opencode/npm/` and keeps exact versions
pinned. Unpinned entries are only checked for updates; the installed copy does not change
until you run `opencode plugin update`. Pinning makes upgrades explicit and reviewable.

Renovate keeps the pins current via the `opencode npm plugins pinned in opencode.json
(server) and cli.base.json (terminal)` custom manager in `~/.renovaterc.json` (grouped as
`opencode plugins`).

Update shared server plugin pins once in `opencode.json##template`. Preserve any
intentional Work-specific pins. The `cli.base.json##default` and
`cli.base.json##class.Work` alternates remain self-contained and are not additive.

To update an unpinned entry, run `opencode plugin update <package>`.

## Telemetry

On macOS, `@devtheops/opencode-plugin-otel` exports OTLP/HTTP to a local Collector at
`http://127.0.0.1:4318`. The Collector persists requests before acknowledging them,
then forwards them to `https://otel.pombei.ro`. OpenCode on the NAS exports directly
to that remote endpoint. Alloy on the NAS routes data to Prometheus, Loki, and Tempo. View the data in the **OpenCode**
dashboard on `grafana.pombei.ro`. LAN access uses an IP allowlist. External access
requires per-machine Basic Auth credentials, validated by Traefik before it forwards
OTLP requests to Alloy.

- The non-Work template branch (Personal and NAS) exports metrics, events, and traces. Traces
  include prompts, model output, tool arguments, and tool output. Tool output reaches the
  exporter through `session.tool.success`, after `env-protection` has redacted it, so traces
  hold the redacted text. The plugin doesn't redact prompts or model output. Tempo keeps
  traces for 7 days (`block_retention` in the NAS repo's `compose/grafana/tempo/tempo.yaml`).
- The Work template branch exports metrics only. Traces carry content, and events carry
  commands, paths, and error text, so keep Work content off personal infrastructure.
- `~/.shellrc/rc.d/opencode.sh` sets `OPENCODE_RESOURCE_ATTRIBUTES` to the short host name.
  The background service inherits it from the client that starts the service, so run
  `opencode service restart` from a new shell after changing it. Commands that tmux runs
  directly use a non-interactive shell without it. A service started that way exports
  telemetry with no host, which hides it from host-filtered dashboard panels.
- Alloy drops `session.id` from metrics to keep Prometheus series bounded. Filter by
  session in the dashboard's log and trace panels.
- The macOS Collector runs independently under launchd, so OpenCode needs only
  loopback access. For direct LAN access from tmux, see
  [Local network access on macOS](tmux.md#local-network-access-on-macos).
- The [`otel-status`](../../.config/opencode/local-plugins/server/otel-status/README.md)
  plugin shows in the CLI footer whether the collector accepts OTLP requests. Its
  `endpoint` and `protocol` options must match the exporter's in both `opencode.json`
  template branches. On macOS, green means the local relay accepts requests, not
  that the NAS has received them.
- `~/.config/yadm/scripts/checks.d/020-opencode-telemetry.zsh` runs that plugin's probe in the
  service and, when it fails, sends the same request from the shell. Success from the
  shell means only the service's launch context fails. `mise run dotfiles:checkhealth`
  reports it. `dotfiles:update` passes `--fix`, which restarts the service once and
  checks again, unless a session is running. Tests that stub `opencode` or `mise` must
  run them with `zsh -f`; otherwise `.zshenv` restores the real binaries on `PATH`.

### Local persistent relay on macOS

The OTel plugin keeps process-wide provider state. Changing its endpoint can leave
it failed with `OpenCode OTel plugin instances must use identical telemetry
configuration within one process`, even when the separate status probe succeeds.
Check `opencode api get /api/plugin` for the `devtheops.otel` state. If it reports
this error, restart the shared service once after active sessions finish.

Mise installs `otelcol-contrib` and declares the `dev.mise.otelcol` LaunchAgent in
`~/.config/mise/conf.d/bootstrap.macos.toml`. The agent starts at login and restarts
after exit. Apply it with `mise bootstrap macos launchd-agents apply --yes` after
installing the tool with `mise install github:open-telemetry/opentelemetry-collector-releases`.

`~/.config/yadm/scripts/run-otelcol.sh` reads this machine's credential from
`~/.config/opencode/otel-headers` without placing it in arguments or the plist.
It runs `~/.config/otelcol/config.yaml` with owner-only state under
`${XDG_STATE_HOME:-~/.local/state}/otelcol/`. Queues can contain trace content on
Personal machines, so treat this directory as sensitive. The Work exporter remains
metrics-only.

- Each signal has a disk-backed queue capped at 256 MiB of serialized payload and
  a 256 MiB database-file limit. Database overhead can exhaust storage before the
  payload limit. Startup compaction can temporarily require extra disk space.
- Requests are fsynced to disk. There is no in-memory batch processor before the
  queue. One consumer per signal preserves batch order while draining the backlog.
- Temporary failures retry with backoff indefinitely. Permanent rejections,
  including HTTP 401 and 403, are dropped. Full queues, disk errors, and a stopped
  local Collector can still cause loss. Delivery is at least once, not exactly once.
- Queues survive Collector crashes and restarts. Restarting OpenCode is not required
  to drain them. This does not recover telemetry lost before the local receiver
  acknowledged it, and remote retention or timestamp limits still apply.
- Health is at `http://127.0.0.1:13133`. Internal metrics are at
  `http://127.0.0.1:8888/metrics`. The telemetry health check reports queued bytes;
  an empty queue alone does not prove delivery because permanent failures also drain it.
- Collector logs are in `~/.local/state/otelcol/collector.log`, or the corresponding
  XDG state directory. The launcher rotates files larger than 10 MiB at startup;
  it does not rotate a continuously running process's log.

After changing the Collector config or rotating its credential, restart only the relay:

```sh
launchctl kickstart -k gui/$(id -u)/dev.mise.otelcol
```

Run launcher fixture tests with
`zsh -df ~/.config/yadm/scripts/tests/test-otelcol.zsh`. Run the real-binary crash
and recovery test with
`mise exec -- python3 ~/.config/yadm/tests/otelcol-persistence.py`.
The latter sends synthetic metrics, logs, and traces only to isolated localhost
listeners, kills the Collector abruptly, and verifies forwarding after recovery.

### Configure telemetry authentication

For direct NAS exports, `~/.config/mise/conf.d/opencode.toml` reads `OPENCODE_OTLP_HEADERS` from
`~/.config/opencode/otel-headers`, respecting `XDG_CONFIG_HOME`. The credential
file contains one `Authorization=Basic ...` line. Mise marks the variable with
`redact = true` to mask it in captured task output. Treat it as a password because
Base64 encoding does not encrypt credentials. Keep the file outside version control.
If it is missing, mise sets the variable to an empty string and LAN exports still work.

1. Transfer only this machine's `.headers` file over SSH or another secure channel
   from `/share/Container/secrets/otel-clients/` on the NAS. Use `nas.headers` for
   the NAS, `pedros-macbookair.headers` for the personal MacBook Air, or
   `gitlab-macbookpro.headers` for the work MacBook Pro. Save it as
   `~/.config/opencode/otel-headers`. The `.password` file is not needed on the client.
2. Restrict access to the credential:

   ```sh
   chmod 600 ~/.config/opencode/otel-headers
   ```

3. On macOS, restart the relay to load the credential:

   ```sh
   launchctl kickstart -k gui/$(id -u)/dev.mise.otelcol
   ```

   For direct NAS exports, verify that mise provides the variable without displaying its value:

   ```sh
   mise exec -- sh -c 'test -n "$OPENCODE_OTLP_HEADERS" && echo "OTLP authentication is set"'
   ```

4. For direct NAS exports, restart the background service from a fresh interactive shell to retain
   `OPENCODE_RESOURCE_ATTRIBUTES` and load the credential:

   ```sh
   mise exec -- opencode service restart
   ```

Repeat the restart after credential rotation. Do not share unfiltered `mise env`
output or dump the service environment because it can expose the credential.
Redaction does not mask `mise env`, `mise exec`, or tasks with `raw = true`.
The work configuration must remain metrics-only.

For direct exports, the `otel-status` probe sends the same headers, so an external `401` from `/otel`
means the service has no credential or a rejected one. Restart the service as
shown above to load a new credential. With the local relay, inspect Collector logs
for remote authentication failures instead.

## Model availability

`opencode models` includes config-defined entries, including models added only
to override pricing. A listing alone does not confirm backend availability.
Check the provider catalog separately and verify that the replacement works
before changing defaults or retiring an existing model.

For GitLab `duo-chat-*` models, also check `MODEL_MAPPINGS` in the
`gitlab-ai-provider` version selected by the model's npm override, or the
bundled version when no override applies.
Catalog entries and pricing overrides do not register SDK mappings. Missing
mappings cause `Unknown model ID` errors. Workflow models use a separate
discovery path and require separate verification.

## Storage Layout

When inspecting prior OpenCode sessions or tool results, verify the local storage
layout before assuming project-scoped paths from documentation.

- OpenCode data lives under `~/.local/share/opencode/`
- OpenCode docs may describe project-scoped storage under
  `~/.local/share/opencode/project/<project-slug>/storage/`
- Session diffs are stored in `~/.local/share/opencode/storage/session_diff/`
- Tool output is stored in `~/.local/share/opencode/tool-output/`
- Prefer targeted inspection of these known paths over broad recursive searches
  in large directory trees

## Command Chaining Approval

When a chained command is submitted using `&&`, `;`, `||`, or `|`:

- If all subcommands are explicitly allowed, run the chain as-is.
- If any subcommand is unknown or disallowed:
  - Split the chain into individual subcommands.
  - Ask the user to approve each subcommand before execution.
  - Execute only approved subcommands in original order.
  - Stop on first denial unless the user explicitly asks to continue.

### Approval Prompt

Your command contains multiple subcommands. I can run them one by one and ask
you to approve each. Proceed with:

1. `<cmd1>`
2. `<cmd2>`
3. `<cmd3>`
