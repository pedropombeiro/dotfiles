# MCP servers

Design rules for MCP servers in the OpenCode config. Each stack records
its server inventory, enablement steps, and checks in its own repo docs.
The NAS records them in `.agents/docs/mcp-servers.md` in the nas repo.

## Design rules

- **No new internet exposure.** MCP endpoints stay on the LAN, the
  NetBird mesh, or an existing protected route. An endpoint that rides
  an existing router also stays behind that router's IP allowlist and
  rate limits.
- **Read-only pilot first.** Start each new server in a read-only
  mode. Run read-only tasks through it. Grant write access only after
  the pilot passes.
- **High-risk servers disabled by default.** A server that can make
  destructive or wide-reaching changes, such as system, file, user, or
  network management, carries `"disabled": true` in the template.
  Enable it deliberately for a task through the UI (`/mcps`): the
  runtime toggle connects the server even while the template entry
  stays disabled. That toggle is the preferred enablement path; no
  config edit and no `yadm alt` step. Runtime toggles do not survive
  `opencode reload`; a reload returns the server to its template
  state. The default keeps risky tools out of every session's catalog
  and limits the blast radius of a mistake.
- **Runtime toggles bind to a directory context.** A runtime toggle
  connects the server in the directory context of the window that made
  it. In a recorded incident a toggle at the real path did not reach a
  session started at the symlink path: the server connected, but the
  session never received the tools
  ([agent-friction#179](https://github.com/pedropombeiro/agent-friction/issues/179)).
  Use the same path spelling for the toggle window and the session.
  `opencode mcp list` shows config state, not runtime toggles.
- **Secrets stay out of repos.** Store keys under
  `~/.config/opencode/secrets/` with mode 600. The config references
  them with `{file:...}` entries. Permission rules and the
  env-protection plugin block agent reads of that directory, and YADM
  does not track it.
- **Google personal-mode Desktop clients are not public clients.** The
  token endpoint rejects the exchange without `client_secret`, although
  RFC 8252 treats Desktop app clients as public clients. Google's setup
  guide does not state this requirement. Keep the secret under
  `~/.config/opencode/secrets/` and reference it with `{file:...}`, as
  the gcal, gdrive, and gsheets entries do
  ([agent-friction#295](https://github.com/pedropombeiro/agent-friction/issues/295)).
- **`connected` does not prove OAuth sign-in.** The status comes from the
  transport handshake. Google MCP servers accept `initialize` without a token,
  so `opencode mcp list` shows "connected" before sign-in and the first tool
  call fails with Unauthorized. Sign in through `/mcps` or `opencode mcp auth`
  when a call returns Unauthorized
  ([agent-friction#294](https://github.com/pedropombeiro/agent-friction/issues/294),
  upstream [anomalyco/opencode#76624](https://github.com/anomalyco/opencode/issues/76624)).

## Why plain files, not a secrets vault

`{file:...}` resolution is OpenCode's native secret mechanism. The
value travels from the file into the MCP request header inside the
OpenCode process. It never enters the config, the repo, chat, or the
agent context. A server that does not read a vault API still ends in
these same mode-600 files at runtime, even when a vault feeds them. A
vault buys rotation, an audit trail, and one source for many
consumers. It does not give a stronger agent-facing posture. If those
needs grow, make the vault the source of truth and sync the files from
it. One limit applies either way: the permission rules stop agent
sessions, not other processes running as the same user.
