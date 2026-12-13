# permission-autoaccept

A server plugin that mirrors the TUI permission preference into the background
service. While `session.permissions` in `~/.config/opencode/cli.json` is
`autoaccept`, the plugin auto-accepts every permission request that reaches
`ask`, so sessions without a TUI client progress like TUI sessions in
autoaccept mode.

## Usage

No configuration. `opencode.json` loads the plugin through a path entry. It
follows the same preference the [`permission-mode`](../../tui/permission-mode/README.md)
plugin toggles with Shift+Tab, so one global switch covers the TUI and
background sessions.

## Behavior

- The [permission evaluate hook](https://opencode.ai/docs/build/plugins/server/#permissions)
  runs after configured rules and before a prompt is published. The plugin
  flips `ask` to `allow` while `cli.json` says `autoaccept`, and logs the
  session, action, and resources to the server log.
- It reads `cli.json` on every ask, honoring `XDG_CONFIG_HOME`, so a toggle in
  any TUI applies to the next request with no reload.
- A missing file, a parse error, or any value other than `autoaccept` leaves
  requests as `ask`.
- Configured `deny` rules and org policies stay enforced: the hook never runs
  for a configured deny, and policies apply after the rules.
- Limits: `--auto` and `OPENCODE_CLI_CONFIG_CONTENT` override the preference
  inside the TUI process only. The service cannot see them, so `cli.json`
  stays the source of truth.

## Tests

Run the tests from this directory:

```sh
mise exec bun -- bun test
```

For how local plugins load and the rules for editing them, see
[Explicitly loaded plugin directories](../../../../../.agents/docs/opencode/plugins.md#explicitly-loaded-plugin-directories).
