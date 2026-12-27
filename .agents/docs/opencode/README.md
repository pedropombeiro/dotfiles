# OpenCode Policies

For everyday controls and common tasks, see the [OpenCode cheat sheet](../../../.github/cheatsheets/opencode.md).
For plugins (including [Plan and prose review](plugins.md#plan-and-prose-review)),
telemetry, and models, see [Plugins](plugins.md),
[Telemetry](telemetry.md), and [Models](models.md). For MCP server
design rules, see [MCP servers](mcp.md).

## Skill loading

Skills live in three scopes:

- **Shared skills (`~/.agents/skills`):** OpenCode's global `skills` directory
  links here, and OpenCode also discovers `~/.claude/skills` automatically.
  This directory holds four sources:
  - Locally maintained skills tracked by YADM, such as `handoff` (platform-neutral;
    do not replace it with a link to the work repository).
  - Untracked symlinks to cloned upstream repositories under `~/Developer`; see
    [Global agent skills](../developer-directory.md#global-agent-skills).
  - Snapshots installed by `npx skills`, tracked by YADM alongside
    `~/.agents/.skill-lock.json` so upstream changes show up in `yadm diff`.
    Always install them with the global flag (`npx skills add <repo> -g`): without
    `-g`, the CLI treats `$HOME` as a project root, writes `~/skills-lock.json`,
    and leaves `~/.agents/.skill-lock.json` untouched while still reporting a
    global install. Check that the new entry (`source`, `commit`, `skillFolderHash`)
    lands in `~/.agents/.skill-lock.json`, which the `skills` update manager reads.
  - Packslip skills bundled with mise tools, synced manually after review via
    `mise skills sync`; see
    [Completions and skills policy](../mise.md#completions-and-skills-policy).
- **Machine-wide Work skills (`~/.agents/skills.work`):** Only the Work branch of
  `opencode.json##template` loads this directory through `skills`. Keep work-only
  skills out of all shared discovery directories.
  - `~/.config/yadm/scripts/lib/work-skills.zsh` is the single list of work-only
    skill names, shared by `sync-work-skills.zsh` and the `run-checks` lock-file
    check.
  - `sync-work-skills.zsh` relocates legacy installations, creates available
    work-repository links on Work machines, and runs from the relink workflow.
  - Use `~/.config/yadm/scripts/sync-work-skills.zsh --update` for upstream skill
    updates. It skips work-only updates on personal machines and relocates
    snapshots recreated by the installer. The ClickHouse snapshot and its lock
    entry remain managed by `npx skills`.
- **GDK worktree skills:** Private GitLab-project skills live in
  `~/.config/dotfiles/gitlab/`, and public ones live in
  `~/Developer/gitlab.com/pedropombeiro/gitlab-agent-skills` (linked by
  `link-gitlab-agent-skills.py`). See
  [Agent instruction scope](../gdk-dotfiles.md#agent-instruction-scope).

`AGENTS.md##template` gates the Work routing summary and pointer to
`~/.agents/docs/work.md` on `yadm.class == "Work"`, and gates Plannotator
instructions on `yadm.os == "Darwin"`. OpenCode 2 accepts the `instructions`
config field but does not load its entries.

The background service reloads config from watched config directories
automatically; run `opencode reload` to force it, and `opencode service restart`
after changing environment variables or unwatched local plugin dependencies.
MCP server changes apply mid-session in both directions: an enabled server
joins the tool catalog, and a disabled one leaves it.
Do not rely on the watcher alone. After re-rendering the config, run
`opencode reload`. Verify with `opencode mcp list` that a disabled server
has left the catalog before trusting it as gone.
`opencode debug config` lists each config source with its normalized content, not
the merged result. Project-local skills remain scoped to their repository.
Permission `allow` entries do not form an allowlist.

### Verify a service restart

`opencode service restart` can silently no-op. It exits 0 and prints the service
URL, but the old daemon keeps running. Observed on the NAS after an OpenCode
2.4.1 to 2.5.1 upgrade
([#206](https://github.com/pedropombeiro/agent-friction/issues/206)). The
registration file `~/.config/opencode/service.json` held only `{hostname, port}`,
with no `pid` and no `url`. The stop step found no pid to signal, and the ensure
step reused the healthy old server. This mechanism is an inference from the
v2.5.1 source, not fully confirmed.

The result: a changed plugin module never takes effect. The config watcher logs
`loading plugin` after each edit, but the running server keeps executing the
previously loaded module. `opencode reload` does not re-import it either.

After every `opencode service restart`, check that the daemon pid and its start
time changed. Find the `serve --service` process with
`pgrep -f 'serve --service'`, then compare `ps -o pid,lstart` before and after
the restart. If the pid did not change, kill the old daemon pid (SIGTERM, then
SIGKILL if needed) and run `opencode service restart` again. A fresh daemon
loads the changed plugin code. This recovery path worked in the 2026-12-16
incident.

Plugin code changes need a real daemon restart. `opencode reload` does not
re-import changed plugin modules.

Env changes also need a real restart. The daemon inherits its `OPENCODE_*`
variables from the shell that started it, and those variables come from
`~/.config/mise/conf.d/opencode.toml`. Config hot-reload updates the config
files, but the daemon keeps the environment it captured at startup. After a
provider rename or a model-value edit, a stale daemon resolves `{env:...}`
models against the old provider. It fails with `Model unavailable: <old name>`.
Read the captured environment with
`tr '\0' '\n' < /proc/<pid>/environ | grep OPENCODE_`.

The macOS desktop server can also start with a minimal PATH
(`/usr/bin:/bin:/usr/sbin:/sbin`). Desktop loads the login shell environment
before it starts the service, and a probe that times out leaves the session
on launchd's minimal PATH
([#62732](https://github.com/anomalyco/opencode/issues/62732), still open;
the nushell skip variant is fixed by
[#71670](https://github.com/anomalyco/opencode/pull/71670)). Server-side
plugins then fail with `command not found` for `gh` and `mise`, while the
shell tool still finds them. Set a configured PATH to fix it: run
`opencode service set env PATH "$PATH"` from a terminal, then
`opencode service restart`. The setting persists because the service outlives
the app. Verify with the `environ` read above: PATH must contain the tool
directories.

## Web search

OpenCode's built-in `websearch` tool uses the provider set by `websearch.provider`.
With `"random"`, selection can pick the hosted search provider in the OpenCode
Console. That backend returns HTTP 402 when the workspace balance is too low or a
spending limit blocks the search. `opencode.json##template` pins
`"provider": "exa"`, which uses the `/connect` Exa credential. When a search
returns HTTP 402, check the Billing page at `console.opencode.ai` before you blame
provider API keys.

On non-Work machines (`Personal` and `NAS`), `opencode.json##template` also
configures Exa's keyless hosted MCP server under the `websearch` namespace (not
`exa`). Run `search({ namespace: "websearch" })` inside `execute` to inspect
`web_search_exa`, `web_fetch_exa`, and `web_search_advanced_exa`. Work machines
omit this MCP server, so use the built-in `websearch` tool there.

## PinchTab browser

PinchTab requires Google Chrome. The NAS has no local browser, so don't offer local
browser automation or an interactive sign-in there. Confirm that a browser is
available in the execution environment before proposing browser-based work. On the
NAS, prefer a supported API or ask the user to complete the UI step on their device.
Installing or configuring a browser requires separate approval. Don't substitute
another browser for Chrome.

## Permission audits

Before recommending a new permission rule from session history, confirm that the
call actually prompted. A tool name without its own rule does not prove a prompt:

- Saved **Allow always** approvals live in the `permission` table of
  `~/.local/share/opencode/opencode.db` and apply on top of the config.
- Session history stores calls in `session_message` (V2) and `part` (legacy). The
  same calls can appear in both, so count from one table.

## Permission rules on symlinked hosts

On the NAS, `/share/homes/admin` is a symlink of `/share/CACHEDEV1_DATA/homes/admin`.
The runtime HOME varies between processes: the shared service ran with
`HOME=/share/homes/admin`, and permission messages named `/home/admin`. OpenCode
canonicalizes an external path before matching. A leading `~`, `~/`, `$HOME`, or
`$HOME/` in a rule expands at load time to the runtime HOME of the server process.
OpenCode matches the expanded pattern literally and never canonicalizes it back. A
home-spelled rule therefore never matches the canonical resource it must guard: the
2026-12-07 digest run read
`/share/CACHEDEV1_DATA/homes/admin/.local/share/yadm/repo.git/config` through a `~/**`
deny ([#114](https://github.com/pedropombeiro/agent-friction/issues/114)).

Write home-tree `read`, `edit`, and `external_directory` rules with canonical absolute
paths, and add every spelling when a rule must hold on every process. The digest agent's
permissions
([release-digest.md](https://github.com/pedropombeiro/nas/blob/master/.opencode/agents/release-digest.md))
set the pattern: the canonical path, its symlink spelling, the HOME spelling that the
messages named, and the `~` form itself. Keep the `~` form, so a future matcher that
canonicalizes patterns still matches. `*` also matches `/`.

`shell` resources stay raw command text, so home rules never match a shell command in
any spelling. The env-protection plugin covers shell commands and canonicalizes its
protected paths (see [Secret Protection](#secret-protection)).

End an unattended agent's rule list with a catch-all deny, so an unmatched action
cannot fall through to the global ask-all default (see
[Unattended agents](#unattended-agents)).

## Protected OpenCode config

`opencode.json##template` denies the `edit` action for `~/.config/opencode/*`, so an
agent can't change its own instructions, permissions, or plugins. The rule applies
in every workspace, including `~`. A multi-file edit that includes one denied path
fails with `permission.rejected` and applies nothing, even when the other paths are
allowed.

When the user approves a change that touches this directory, deliver it as a patch:

1. Create a scratch directory under `${TMPDIR:-/tmp}/opencode/`. Before copying, check each
   target for a yadm-tracked template or alternate. A sibling `##`-suffixed file, or
   `yadm status --short -- <path>`, identifies the tracked source. Patch the tracked source
   file, not a generated plain-named alternate. For example, copy `opencode.json##template`
   when it exists. Copying the generated `opencode.json` instead makes `yadm apply` exit 0
   while the effective config stays unchanged. Copy every file in the change set into both
   `a/` and `b/`, keeping each path relative to `$HOME`, for example
   `a/.config/opencode/AGENTS.md##template`. Include files outside the protected directory
   too, so the user reviews and applies the change set at once.
1. Edit only the copies under `b/`. Create new files only under `b/`.
1. From the scratch directory, run
   `git diff --no-index --no-prefix --no-renames a b > change.patch`.
   Exit status 1 means the trees differ. `--no-renames` avoids `rename from a/...`
   headers that `git apply` rejects when a patch moves files. Don't use plain
   `diff -u`: Plannotator shows a patch without `diff --git` headers as empty,
   and still reports "no changes requested".
1. Run `~/.config/yadm/scripts/validators/check-yadm-patch.sh <path>/change.patch`
   using the patch's absolute path. The helper rejects option flags and checks the
   patch against `$HOME` without applying it (the config denies `yadm apply` for
   agents). It also parses the resulting non-template JSON and JSONC files (such as
   `cli.base.json##*`) in a temporary copy.
1. Review the patch before you give the apply commands:
   - **macOS (`yadm.os == "Darwin"`)**: show the patch with
     `plannotator review --patch-file <path> --title "<summary>"`.
     Run that command in the shell. The harness `plannotator` tool cannot open a
     patch-file review. Its `review` action takes only a repository directory or a PR
     URL. Its `annotate` action rejects `.patch` files. The tool description says to
     prefer the tool over the CLI. This step is the exception to that guidance.
     For annotations, edit `b/`, regenerate the patch, and review it again.
   - **Other platforms (including the NAS)**: Plannotator is available on macOS only,
     because its remote mode listens on every interface without a login. Paste the patch
     (without `index` lines) in chat, ask for approval with the `question` tool, and
     offer to show the full diff. For requested changes, edit `b/`, regenerate the patch,
     and ask again.
1. After approval, name the protected paths and give the user this command:

   ```sh
   cd ~ && \
     yadm apply <path>/change.patch && \
     yadm alt && \
     rm -rf <path>
   ```

   Include `yadm alt` only when the patch changes a `##template` or `##` file.
   Include `--index` in the apply command only when the change set adds or deletes
   `##` files. It stages those files so `yadm alt` sees them right away.
   `git apply --index` requires the index to match the patch preimage, so it
   refuses files that carry unstaged WIP. Drop `--index` for modification-only
   patches. Before giving the command, check the patch targets for WIP with
   `yadm status --short -- <protected paths>`.
   Put `rm -rf <path>` at the end of the `&&` chain, and do not add a cleanup
   instruction for `<path>`. The shell removes `<path>` only when earlier steps
   succeed.

Don't apply the patch yourself, and don't write protected files through shell
commands. The deny rule exists so the user applies these changes.

## Pause a goal for a handoff

Forgekeeper review preparation leaves changes uncommitted. If the next goal step
requires a push, report the worktree, the prepared changes, and the checks that
passed. Ask the user to run `/goal pause` in the original session.

Use a separate write-enabled session for the approved push. Resume the original
goal with `/goal resume` after the MR head shows the pushed commit. Check that
the benchmark pipeline uses that revision before reporting its result.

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
  dot, as in the grep pattern `\.env`, isn't read as a path. The refusal names the dump verb
  and the protected path, so an unattended run can rewrite the command instead of guessing.
- Redacts every protected value from all tool output and from replayed history, whether or
  not the command named the file. It matches each value and its hex, base64, base64url, and
  URL-encoded forms, plus any 12-character run of a high-entropy value or its hex form,
  ignoring whitespace. Values shorter than 8 characters and `*_user` files aren't redacted.
  Composite values such as URIs contribute their secret-looking parts, not host names. The
  index refreshes at most every 10 seconds when protected files change.
- Detects common structured tokens, including 1Password service account tokens (`ops_`).
- Redacts a value that a keyword key names (`token:`, `PASSWORD=`) only when the value is at
  least 8 characters and has a digit or a symbol beyond `-` and `_`. An all-letter value reads
  as prose and stays visible, so `API token: create one` in a README is not
  redacted. Secret-shaped values are still redacted as `[REDACTED:keyword-secret]`.
- Refuses any tool call whose input contains a structured secret or a protected value,
  except `read`, `grep`, and `glob`, which stay local. That covers file writes, MCP calls
  (including from Code Mode), web search and fetch, and subagent prompts. Shell commands are checked
  only when they print or write text (`echo`, `printf`, `tee`, heredocs), because commands
  such as `curl -H` can legitimately pass a token. A value of 4096+ characters made only of
  base64 letters reads as an encoded binary payload, such as a document upload. The pattern
  scan skips it. The secret index still applies.
- Rewrites secret-shaped literals inside a command string before the command runs. A value
  next to a secret-looking key (`password = "..."`, `Passwd=...`) is replaced with
  `[REDACTED:keyword-secret]`, and the marker lands in the target file. The rewrite can be
  silent, so check the file after a write that carries a literal. Safe pattern: put the value
  in a plain variable first (`pw='...'`) and reference `"$pw"`; bare assignments and `%s`-style
  printf arguments pass through unchanged (agent-friction#275).

Passing a secret to a command is supported: `key=$(cat /share/Container/.secrets/name); curl -H
"Authorization: Bearer $key" ...` runs, and redaction covers the value in the tool output. To
keep the value out of the command text entirely, pass the header from a file with
`curl -H @/share/Container/.secrets/name`, or probe from inside a container that mounts the
secret at `/run/secrets` and so bypasses the host-side hook. The behavior is deterministic
across calls. A session that started before a guards change keeps the previously loaded plugin,
so an inconsistency with this section is staleness, not a rule change: restart the session.

These are guardrails against mistakes, not a boundary: an agent running as the same user can
still read a protected file in ways the plugin doesn't recognize.

Home-directory path rules are `permissions` entries with a `read` or `edit` action, for
example `{ "action": "read", "resource": "~/.ssh/*", "effect": "deny" }`. OpenCode expands
a leading `~` for `read`, `edit`, and `external_directory` resources, but not for `shell`,
so these rules do not stop `cat ~/.ssh/...`. On symlinked hosts, a canonical request path
bypasses the expanded rule (see
[Permission rules on symlinked hosts](#permission-rules-on-symlinked-hosts)). A `*` in a
rule also matches nested paths.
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
Running `opencode debug config` inside a scratch directory makes `opencode reload`
fail with `DirectoryNotFoundError` after the directory is deleted. Use
`opencode --standalone debug config` in scratch directories. The `--standalone`
flag runs a private server instead of the background service.
The NAS (`distro.qts`) gets OpenCode 2 from the `opencode-legacy-glibc` build and uses
the non-Work server configuration and `##default` terminal config. Do not add
OpenCode 1 fallbacks (`plugin`, `tui.json`, `server()` plugin entrypoints, `--pure`).

## Terminal config

OpenCode rewrites `~/.config/opencode/cli.json` through a temp file and a rename whenever
a setting changes in the UI, so a yadm alternate symlink there does not survive. The
tracked terminal config (keybinds, scroll, CLI plugins) lives in `cli.base.json##default`
and `cli.base.json##class.Work` instead. `~/.config/yadm/scripts/sync-opencode-cli-config.py`
(called by `relink-dotfiles.zsh` on `yadm alt`, `yadm reset`, and bootstrap) parses
`cli.base.json` as JSONC and merges its keys atomically into `~/.config/opencode/cli.json`.

- `cli.json` is untracked and belongs to OpenCode; it holds UI choices such as theme,
  sidebar, and permission mode alongside the merged base settings. Do not track or symlink it.
- Nested objects in `cli.base.json` merge into `cli.json`, while arrays such as `plugins`
  and scalar values replace the existing value. Put settings in `cli.base.json` only when
  they should be managed across machines.
- After editing `cli.base.json##*`, run `yadm alt` to merge the change into `cli.json`.
  OpenCode watches `cli.json` and reloads valid changes live without restarting or opening
  a new shell.
- The sync helper records the last applied base snapshot in
  `~/.local/state/yadm/opencode-cli-base.json` so keys removed from `cli.base.json` are
  pruned from `cli.json` when their values have not been customized in the UI.
- `cli.base.json` is JSONC: it carries comments, which the sync helper strips before
  writing strict JSON to `cli.json`.

Both `cli.base.json` alternates disable `agent.cycle`, so Shift+Tab is free for the
[`permission-mode`](../../../.config/opencode/local-plugins/tui/permission-mode/README.md)
plugin. Tab still cycles agents in reverse, and the agent picker remains available.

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

## Phone pairing through NetBird

Personal machines in the NetBird mesh can serve sessions to the phone. The
background service listens on loopback only. The phone reaches it at the mesh IP:
NetBird's userspace interface terminates the phone's traffic and connects to
loopback locally. The phone loads the web UI while the socat forwarder log
records no accepted connection. That measurement shows the traffic reaches
loopback without the forwarder. The forwarder (`dev.mise.opencode-mesh-forward`)
is a fallback for NetBird modes that do not proxy to loopback.

Do not test the mesh address from the laptop itself. macOS drops the laptop's own
traffic to its own mesh IP. The request times out although the phone path works.
Test only from the phone.

`opencode pair` prints one-time pairing links and a QR code. It builds the links
from the bind address, so a loopback-only service needs `--url` to advertise the
mesh address:

1. Connect the phone to NetBird. `netbird status` on this machine lists the
   phone peer with `Status: Connected`.
1. Print the QR code for the mesh address:

   ```sh
   mesh_ip=$(netbird status | sed -n 's/.*NetBird IP: \([0-9.]*\).*/\1/p')
   port=$(opencode service status | sed 's|.*:||')
   opencode pair --url "http://${mesh_ip}:${port}"
   ```

1. Scan the QR code with the phone. Each link works one time and expires after
   5 minutes.

`opencode pair --remote` pairs through OpenTunnel and exposes the server to the
internet. This configuration doesn't use it. If the phone cannot load the mesh
address, first make sure the netbird connection is up on each device. Then run
the mesh posture script (`~/.config/yadm/scripts/checks.d/085-opencode-mesh.zsh`).
It covers the forwarder, the loopback bind, and the launchd agent. The forwarder
log is in `~/.local/state/opencode-mesh-forward/forward.log`.

The app base URL must use the raw IP address, not a domain name, while the
service serves plain HTTP. iOS App Transport Security blocks plain HTTP to
domain names with error -1022. A raw IP literal bypasses the domain-based
check. Do not replace the raw IP with an FQDN such as `nas.home.pombei.ro`:
the request fails at the ATS layer while DNS, the mesh path, and the UDM
forwarding all look healthy. This error pattern cost a full diagnosis cycle
before the ATS cause surfaced. The NAS OpenCode service serves plain HTTP on
port 49374 and has no TLS plan, so the phone uses `http://192.168.96.10:49374`.

### Home LAN fallback

When the phone is off the mesh and both devices share the home network,
`dev.mise.opencode-home-forward` relays the Mac's home LAN IP to the same
loopback service. The wrapper binds only while the default-route interface
holds an address with the `192.168.96.` prefix (`HOME_FORWARD_PREFIX`), so
the port never appears on office or travel networks, and access stays
password-gated. The phone must use the main SSID; guest isolation blocks
the bind.

Pair the phone at home:

```sh
lan_ip=$(ipconfig getifaddr "$(route -n get default | sed -n 's/.*interface: \([a-z0-9]*\).*/\1/p')")
port=$(opencode service status | sed 's|.*:||')
opencode pair --url "http://${lan_ip}:${port}"
```

Keep a static lease for the MacBook in the UDM: a DHCP change moves the LAN
IP, the forwarder rebinds, and the phone must re-pair. The posture check is
`~/.config/yadm/scripts/checks.d/092-opencode-home-forward.zsh##os.Darwin,class.Personal`
and the forwarder log is in `~/.local/state/opencode-home-forward/forward.log`.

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
- **Model**: uses `OPENCODE_FAST_MODEL` from mise
  (see [Models](models.md)), with `OPENCODE_DUO_FAST_MODEL` in
  confidential/security repos, branches, or unverified GitLab branch issues, and
  `OPENCODE_OFFLINE_MODEL` when offline on machines that allow it.
  `OPENCODE_COMMIT_MODEL` overrides default and offline selection, and is
  validated to use `gitlab/*` in confidential checkouts.

## Upstream bug reports

Before drafting a bug report or feature request for another project, attribute
the failing tool or component to its provider. Check the plugin and MCP server
entries in `opencode.json`, and the package that exports the tool. Shipping
with OpenCode does not make a tool OpenCode core: a plugin or an MCP server
can provide it. File the report in the repository that owns the code, and cite
the ownership evidence in the report. The `resolve-vent` skill applies the
same check under **Upstream reports**; the `report` skill has no such check,
so apply this rule before publishing through it.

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

## Session archive API

Session archiving takes a top-level boolean. Send `{"archived": true}` as the
`session.update` body. The CLI path is
`opencode api session.update --param sessionID=<id> -d '{"archived":true}'`.

The bundled SDK v2 types disagree. `SessionUpdateData.body` in
`@opencode-ai/sdk` 1.19.6 declares `{ time: { archived?: number } }` and
omits the top-level field. The server ignores that shape: it returns HTTP 200
and leaves `time.archived` unset. Verified 2026-12-20 on OpenCode 2.6.0 with
a scratch session and a `session.get` read-back. OpenCode 2.5.1 showed the
same behavior when the mismatch was first recorded
([#242](https://github.com/pedropombeiro/agent-friction/issues/242)).

Treat bundled SDK types as possibly ahead of the running server. When an
update field does not take effect, read the server's schema. A type-mismatch
error names the expected type. A read-back shows what the server applied.
Report success only from that evidence.

## Session working directory

A session's working directory can be a path outside the repository, such as a temporary
worktree. When an external process deletes that directory, the shell tool refuses every
call. It returns `Working directory does not exist`, even when the call sets a valid
`workdir` parameter. The error does not name a recovery path. A system notice that
`AGENTS.md no longer applies` can be an early sign.

Recover the session with
`tools.opencode.session.move({ directory: "<existing directory>" })` inside `execute`.
Move the session to an existing directory, such as the parent git checkout. Before you
delete a worktree, move sessions that use it back to the checkout.

A registered location directory can go missing when no session uses it, such as an
orphan worktree entry. `opencode reload` then fails entirely with
`ServiceUnavailableError: FileSystem.DirectoryNotFoundError`. The failure happens in
`LocationServiceMap.reload`, which `ServerProcess.start` also reaches, so
`opencode service restart` can fail on the same missing path. Recovery: recreate the
missing directory with `mkdir -p`, or move the owning session with
`tools.opencode.session.move`. An orphan location has no owning session, so recreating
the directory is the only fix. Upstream issue:
<https://github.com/anomalyco/opencode/issues/71476>.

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
