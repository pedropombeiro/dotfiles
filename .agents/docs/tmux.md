# Tmux Configuration

## Overview

The tmux configuration is managed through yadm. The main config is universal (works on all machines), with QNAP-specific
terminal fixes in a local override file.

## Configuration Structure

### Main Configuration Files

Tmux automatically loads configuration from the XDG location `~/.config/tmux/tmux.conf`.

1. **`~/.config/tmux/tmux.conf`** (Universal config)
   - Shared across all machines
   - Features:
     - Mouse support enabled
     - Clipboard integration via OSC 52
     - Focus events and passthrough enabled
     - VI mode keys
     - Custom keybindings (mouse drag for window reordering, pane_current_path)
     - Plugin management via TPM (Tmux Plugin Manager)
   - Sources `~/.config/tmux/tmux.platform.conf` if it exists (for platform-specific overrides)

2. **`~/.config/tmux/tmux.platform.conf##distro.qts`** (QNAP overrides)
   - QNAP-specific terminal fixes, sourced by the main config
   - Features:
     - `xterm-keys on` for Ctrl-arrow compatibility
     - Home/End key fixes
     - `default-terminal "tmux-256color"` with italics and RGB overrides

3. **`~/.shellrc/zshrc.d/configs/560-tmux.zsh`** (Shared shell integration)
   - Configures the oh-my-zsh tmux plugin, config path, and hostname-based session name
   - `tmux.platform.zsh##distro.qts` enables automatic connection and startup on QNAP

### Plugins Configured

The configuration uses TPM (Tmux Plugin Manager) with these plugins:

- `tmux-plugins/tpm` - Plugin manager itself
- `tmux-plugins/tmux-sensible` - Sensible defaults
- `tmux-plugins/tmux-pain-control` - Better pane control. `Prefix H/J/K/L` resize
  left, down, up, and right by five cells. The bindings are repeatable.
- `alexwforsythe/tmux-which-key` - Keybinding helper
- `christoomey/vim-tmux-navigator` - Seamless vim/tmux navigation with custom mappings:
  - Left: `M-h`
  - Right: `M-l`
  - Up: `M-k`
  - Down: `M-j`
  - Previous: `M-^`. Don't bind `M-\` in the root table: its `ESC \` bytes terminate
    terminal responses, and intercepting them breaks Yazi's terminal probe.
- `MunifTanjim/tmux-mode-indicator` - Shows WAIT/COPY/SYNC/TMUX mode in status bar
- `Morantron/tmux-fingers` - Hint-based copy on `prefix + v`. mise installs the binary
  (`global.toml`), so `@fingers-skip-wizard` disables the plugin's interactive
  installer. `@fingers-enable-bindings 0` keeps `Prefix J` for tmux-pain-control.
  Copies use `load-buffer -w`, which reaches the local clipboard over SSH through OSC 52.

### Related Files

- Theme colors use native generated includes, not a TPM theme plugin.
  `dotfiles-theme` renders `theme.conf` and `theme-status.conf`. Gruvbox retains
  its original 256-color layout, while Tokyo Night and Mocha share templates with
  separate palettes. `mise theme:set <theme>` reloads the running server.

- `opencode.nvim` selects its tmux provider when `$TMUX` is set.

- **`~/.config/nvim/lua/plugins/vim-tmux-navigator.lua`**
  - Neovim integration for tmux navigation (universal, works on all machines)

- **`~/.config/yadm/bootstrap.d/910-install-tmux-plugin-manager.sh`**
  - Bootstrap script to install TPM and plugins (universal)

- **`~/.config/yadm/bootstrap.d/915-install-tmux-terminfo.sh##os.Linux,distro.qts`**
  - Bootstrap script to install tmux terminfo (QNAP/Linux only)

## Plugin Installation

TPM installs plugins in `~/.local/share/tmux/plugins/`, which `tmux.conf` and
`.shellrc/rc.d/tmux.sh` both set as `TMUX_PLUGIN_MANAGER_PATH`.
Installation command (within tmux): `prefix + I` (capital i)

## Passthrough and iTerm2 OSC Sequences

The config uses `allow-passthrough all` (not just `on`) so that iTerm2 proprietary escape sequences
(badge, progress bar, notifications) are forwarded from **all** panes, not just the active one.
This is required for scripts like `mise run dotfiles:update` to show progress when running in a
background pane. The `on` setting only forwards passthrough from the currently focused pane.

`opencode-terminal-progress` wraps OSC 7501 status reports and OSC 9;4 progress in DCS
passthrough from every OpenCode TUI. With `all`, tmux forwards the wrapped reports to every
client of the session: one agent updates every tab, and the last report wins. With `on`, only
clients that view the pane's window receive them. tmux 3.9 forwards the active pane's OSC 7501
status natively, which removes the stale status on window switches.

Nested tmux breaks the bridge. A tmux session can run inside another tmux pane, such as
`ssh nas` from a local pane. The inner tmux forwards the unwrapped OSC 7501 payload to the
outer tmux pane. The outer tmux (3.8a) drops the raw OSC 7501. The status never reaches the terminal,
regardless of the ssh or mosh transport. tmux 3.9 tracks OSC 7501 in pane output and
fixes the nested case. Until then, use a direct connection to view the status.

mosh is a second wall. The NAS profile runs `zsh -ic 'nas'` and reaches the NAS tmux through
mosh, with no local tmux layer. mosh relays a screen model, not a raw byte stream. It drops
the unwrapped OSC 7501 that tmux forwards; verified 2026-12-14. Tab status cannot cross mosh.
Over mosh, use the tmux-indicator status bar text, which is screen content. A direct ssh tab
carries the status but loses mosh's sleep and IP resilience.

### Testing escape sequences

The `Default` and `Default · base` iTerm2 profiles run `/opt/homebrew/bin/tmux new -A -s default`
as a custom command, so every window with them attaches to tmux session `default`. Bare-shell
tests of escape sequences need the `Bare` profile, which has no custom command. tmux 3.8a drops
raw OSC 7501; only DCS-passthrough-wrapped reports reach the outer terminal, and the wrapped
inner OSC must end with BEL.

## iTerm2 tab subtitles

On macOS and the NAS, `~/.config/tmux/iterm2-subtitle` copies each attached iTerm2 client's
active `pane_title` into its tab subtitle using OSC 21337. The main title stays
`session - command`. This uses ordinary tmux, with `ZSH_TMUX_ITERM2=false`.

The local OpenCode TUI plugin `full-pane-title` publishes the displayed session's
full title as the pane option `@opencode-full-title`. The bridge prefers this
option over `pane_title`, bypassing OpenCode's terminal-title truncation. The
plugin refreshes subtitles after writes and removes the override on the home
screen or plugin cleanup. iTerm2 can still shorten text to fit the tab width.

The shared tmux config registers hooks for pane title changes, pane and
window selection, client attachment, and session switches. Each update queries
the clients' current panes, so background panes don't replace the displayed
description. Empty pane titles clear the subtitle, and detaching clears it too.
The hooks use index `21337` so reloads don't duplicate them or replace other hooks.

The helper supports macOS `/dev/tty*` and Linux `/dev/pts/*` client terminals,
including NAS clients connected over SSH. It skips non-iTerm2 and control-mode
clients. It changes only the status text, leaving dot and text colors alone.
The helper skips a client whose active pane has the `@opencode-tui-target-*`
option, which `opencode-tmux-indicator` sets while an OpenCode TUI runs there.
The agent's OSC 7501 reports own the Session Status text in those panes. Shell
panes keep the pane-title mirror. Without `opencode-tmux-indicator`, the helper
mirrors titles in every pane. Semicolons become
commas, and ASCII control characters are
removed before titles are sent to the terminal. The helper uses `tr -d '[:cntrl:]'`
because BusyBox `tr` on the NAS ignores most of an octal range and lets `ESC` through.

A client whose terminal stops reading output fills its tty buffer, and a plain
write to it then blocks forever. This happens when an SSH session outlives its
closed iTerm2 tab. To keep such a client from hanging tmux, the hooks and the
config-load call use `run-shell -b`, and each write gives up after one second
(`ITERM2_SUBTITLE_WRITE_TIMEOUT`). The timeout uses only bash 3.2 features,
because `/bin/bash` is 3.2 on macOS and QTS: no `wait -n` and no `timeout(1)`.
`~/.config/yadm/scripts/tests/test-iterm2-subtitle.zsh` reproduces an unread
terminal with `zsh/zpty`.

Reload with `tmux source-file ~/.config/tmux/tmux.conf`. No shell or
tmux server restart is needed. Native `tmux -CC` integration stays disabled.

## Yank Last Command Output (`prefix + y`)

Uses OSC 133 semantic prompt markers to select the output of the previous command and copy it
to the tmux buffer and system clipboard through OSC 52. Requires iTerm2 shell integration to be active inside tmux.
The binding pipes the selection to `tmux load-buffer -w -t CLIENT -`, targeting the client
that pressed the key. This bypasses copy-mode's pane redraw path for clipboard writes and works
on macOS and QNAP without an external clipboard utility. The copy-mode action uses `-C -P`
to leave both the clipboard write and buffer creation to `load-buffer`.

**Dependencies:**

- `ITERM_ENABLE_SHELL_INTEGRATION_WITH_TMUX=YES` - set in `~/.shellrc/zshrc.d/configs/640-iterm2.zsh`
  so the iTerm2 shell integration script emits OSC 133 markers (`A`=prompt start, `B`=prompt end,
  `C`=command output start, `D`=command end) even under tmux
- `~/.iterm2_shell_integration.zsh` - sourced explicitly from the same file (iTerm2 only
  auto-injects it outside tmux)
- The binding uses `previous-prompt -o` / `next-prompt` copy-mode commands (tmux 3.4+)

**Note:** Only works in panes opened _after_ the shell integration is sourced. Pre-existing panes
won't have OSC 133 markers in their scrollback.

## Yank Current Command Text (`prefix + u`)

Copies the text currently being typed on the zsh command line (`$BUFFER`) to the system clipboard.
Unlike `prefix + y` (which uses tmux copy-mode and OSC 133 markers), this operates at the shell
level via a zle widget and works regardless of scrollback state.

**How it works:**

1. `prefix + u` in tmux sends the custom escape sequence `\e[Y` to the pane
2. zsh has a `yank-buffer-to-clipboard` zle widget bound to `\e[Y` in both `viins` and `vicmd` keymaps
3. The widget pipes `$BUFFER` to `clipcopy` and displays a confirmation message

**Files:**

- `~/.config/tmux/tmux.conf` - the `prefix + u` binding (`send-keys Escape '[Y'`)
- `~/.shellrc/zshrc.d/configs/695-common-bindings.zsh` - the zle widget and keybinding

**Notes:**

- Shows "Nothing to copy" if the command line is empty
- Uses `clipcopy` (OMZ clipboard lib) for cross-platform support (`pbcopy` on macOS, OSC 52 on QNAP)

## OpenCode Tmux Tab Indicator

The opencode plugin `opencode-tmux-indicator` sets a per-window user option
`@opencode-waiting` when an opencode instance is waiting for user input (permission or question).
The generated `theme-status.conf` uses `#{?@opencode-waiting,...}` conditionals in
`window-status-format` to apply the selected palette's waiting color and prefix
waiting window names with `●`.

The plugin also writes a BEL to the pane TTY so tmux sets `window_bell_flag`, enabling
`Prefix + M-n` (`next-window -a`) to jump to windows waiting for input. To prevent the bell
from forwarding to iTerm2 or overriding tab styling, `tmux.conf` sets `bell-action none` and
`window-status-bell-style default`.

`Hyper+A` (or `Caps Lock+A`) invokes `~/.local/bin/opencode-goto-waiting` through Hammerspoon.
It cycles through waiting OpenCode conversations in a stable tmux session/window/pane order,
including multiple conversations in one instance and tmux sessions that are
detached from every tmux client. Client selection prefers, in order: a client **already displaying
the target session**; the tab that **last displayed** it (its home tab, remembered in the
per-session `@opencode-home-tty` option); the frontmost tab; the most recently active client. This
keeps a session in the tab where it usually lives instead of dragging it into the frontmost tab,
including when the session is detached. Hammerspoon then activates iTerm2 and selects that tab.
The plugin publishes per-pane `@opencode-waiting-target-*` options while waiting and an
always-on `@opencode-tui-target-*` option for each running TUI, both containing the same
private Unix socket path. It syncs existing pending permissions and forms for visible
session families at startup and whenever tabs or routes change. The navigator queries
`/waiting` and posts to `/select/SESSION_ID` to bring waiting conversations to the front.
The window indicator stays set while any registered plugin instance in that window is waiting.

When no tmux window is flagged with `@opencode-waiting` (or tmux is not running),
`~/.local/bin/opencode-goto-waiting` falls back to the OpenCode server if the managed service PID
in `service.json` is alive. It queries running sessions for pending forms or permissions. When tmux
is running, it scans `@opencode-tui-target-*` sockets via `GET /info` to match a running TUI by
directory and opens the session with `POST /open/SESSION_ID`. If no running TUI matches (or tmux is
not running), the navigator prints `<title>|<directory>|<session_id>` lines and exits `6`.
Hammerspoon (`~/.hammerspoon/opencode.lua`) cycles through those sessions and opens each one in
OpenCode Desktop (`ai.opencode.desktop`) via its `opencode://session/<session_id>` deep link,
launching the app if it is installed. If OpenCode Desktop is not installed, Hammerspoon falls back
to showing an alert. Regression coverage lives in
`~/.config/yadm/scripts/tests/test-opencode-goto-waiting.zsh` and
`~/.config/yadm/scripts/tests/test-opencode-notify.zsh`.

It stores its cycle cursor in tmux's global `@opencode-goto-cursor` option and removes stale
socket registrations (`@opencode-waiting-target-*` and `@opencode-tui-target-*`). The same
action is available at Hammerspoon's `?action=opencode-goto` endpoint.

Both `cli.base.json` alternates configure `opencode-tmux-indicator`. Follow the
[plugin pinning policy](opencode/plugins.md#plugin-version-pinning) when updating it. Its source is in
`~/Developer/github.com/pedropombeiro/opencode-plugins/packages/tmux-indicator/`.

## Alt+Number Window Switching

`Alt+1` through `Alt+9` are bound in the root key table (`bind-key -n`) to jump directly to
windows `:1` to `:9` without the prefix key, and `Alt+0` jumps to the last window. These
bindings are placed **after** the TPM `run` line to prevent plugins from overwriting them.

**iTerm2 caveat:** By default, iTerm2 maps `Alt+number` to its own split-pane navigation
(Settings → Keys → Navigation Shortcuts → "Shortcut to choose a split pane"). This intercepts
the keys before tmux sees them. Set that option to **"No Shortcut"** so the Alt+number keys
pass through to tmux.

## Local network access on macOS

macOS Local Network Privacy blocks LAN connections from non-Apple programs
running inside Homebrew's tmux, for example `node` or the OpenCode service
exporting telemetry to the NAS. macOS can't attribute a process under the tmux
server to a trusted app, because the server outlives its terminal and Homebrew's
linker signature gives tmux no usable identity. The connection can fail with
`EHOSTUNREACH` ("No route to host") or `ECONNREFUSED`, while Apple's `curl` and
`ssh` still work. Compare the same Bun or Node connection test inside tmux and
in a terminal window outside tmux. A failure only inside tmux identifies a
launch-context restriction; a successful Apple `curl` test alone doesn't rule
it out.

`~/.config/yadm/scripts/sign-tmux.zsh##os.Darwin` replaces the signature with a
fresh ad-hoc one. `updates.d/010-macos.zsh##os.Darwin` runs it after Homebrew upgrades, and
bootstrap step `005` runs it after the first install. It records the signed
binary's CDHash in `~/.local/state/yadm/tmux-codesign.cdhash` and skips binaries
it already signed. Pass `--force` to re-sign even when the CDHash matches.

`mise run dotfiles:checkhealth` checks the signature against this record on
macOS and compares the server's start time with the record's modification time.
It reports a binary that needs re-signing or a server started before signing.
Inside tmux, it checks the current socket; outside tmux, it checks the default
socket. It doesn't re-sign binaries or terminate sessions.

After those checks pass, checkhealth probes two LAN endpoints through
`tmux run-shell` with an absolute Node runtime path from `mise which node`:

- The telemetry collector `otel.pombei.ro:443`.
- The WakaTime API endpoint from `api_url` in `~/.wakatime.cfg`. When that file
  has no `api_url`, the check reads the file named by `import_cfg`. Port 443
  applies for https, 80 for http, and an explicit port wins.

Each probe skips when its host has no private IPv4 address or when Apple's `nc`
cannot reach it. If `nc` connects but Node reports `EHOSTUNREACH` or
`ECONNREFUSED`, the check fails for that endpoint and points to
**System Settings > Privacy & Security > Local Network**. Missing Node,
timeouts, and other probe errors produce warnings. The wakatime probe catches
heartbeat blocks that would otherwise only show up as a growing offline queue
in `~/.wakatime/offline_heartbeats.bdb`. A matching signature and a newer
server alone don't confirm that macOS permits LAN access. Recheck the
permission after macOS updates if connections stop working.

The wakatime check also watches the OpenCode service itself. The service sends
heartbeats from its own launch context, which can lack Local Network access
while the tmux probes pass. The check fails when the newest failed send is
newer than the last successful send, or when the offline queue grows with
fresh errors. Its guidance points at `mise exec -- opencode service restart`
from a granted context. That restart stops active agent sessions. Failures
recorded before the running service process started count as stale evidence:
a restarted service inherits a fresh launch context, and only failures from
the running process fail the check.

The new signature applies only to a new tmux server. After the script re-signs
tmux, run `tmux kill-server`, which ends every session, then restart the
OpenCode service from inside the new server.

### Reachability probes on macOS

`nc -z` is not a reliable reachability signal on macOS. On 2026-12-15,
`nc -z -G 2 192.168.96.10 4000` reported success on 7 consecutive runs, while
`curl` and a raw `connect()` on the same host and port failed instantly with
`EHOSTUNREACH` (errno 65) and `arp -n` showed no entry. A control probe to an
invalid LAN IP failed correctly, which made the `nc` success look credible.
Confirm reachability with a `curl` exit code or a raw `socket.connect` in
python3, or pair `nc -z` with `arp -n` confirmation. The `dotfiles:checkhealth`
probes use Apple's `nc` only as a skip pre-check: the probe result decides, so
a false `nc` success runs the probe and does not change the verdict.

## Running Commands in a Temporary Tmux Pane

Use the [`run-in-tmux-pane` skill](../skills/run-in-tmux-pane/SKILL.md) for
commands that need a TTY, zsh functions, or login-shell state. It owns the
execution decision rules, timeout settings, and usage reference.

## Editing Configuration

To modify tmux settings:

1. Edit `~/.config/tmux/tmux.conf` for universal settings
2. Edit `~/.config/tmux/tmux.platform.conf##distro.qts` for QNAP-specific overrides
3. Reload tmux: `tmux source-file ~/.config/tmux/tmux.conf` or `prefix + r` (if configured)
4. Commit changes with `yadm` (not `git`)

## Frequent Action Keybindings

### App cheat sheets

`Prefix h` calls `~/.local/bin/cheat --tmux --for-command` with tmux's
`pane_current_command`. Recognized programs open their sheet directly. Shells
and unrecognized programs open the picker.

- Put new sheets in `~/.github/cheatsheets/NAME.md` and add them to that
  directory's `README.md`. Files under `~/.agents/docs/` don't appear in the picker.
- Add app-specific lookup to `normalize` and `sheet_for_command` in
  `~/.local/bin/cheat`. Check the actual process name with
  `tmux display-message -p '#{pane_current_command}'` in the target pane.
  OpenCode can report `opencode.exe` on macOS, so both spellings map to `opencode`.
- Add lookup fixtures to `~/.config/yadm/scripts/tests/test-cheat.zsh` and run
  them with `zsh -df`. Script and sheet edits need no tmux reload.
- The browser opens the pushed GitHub version. Use `cheat --local NAME` to read
  unpublished edits.

### Frequent shortcuts

Frequent actions use Shift-free prefix keys. The retired launcher keys
`F`, `Y`, `l`, `T`, and `S` are unbound, including after a config reload.
Menu actions dispatch with `send-keys -K C-b KEY` because `send-keys -K`
doesn't expand `#{prefix}`. Update them if the prefix changes.

- `prefix + g` opens Lazygit. Native tmux
  move mode uses `prefix + G` instead of `prefix + g`.
- `prefix + v` starts visual hint copying.
- `prefix + u` copies the unfinished command line.
- `prefix + Space` lists Sesh, the previous session, Lazygit, files, copying,
  pane URLs, and app help directly in the which-key root menu. Menu letters match the
  prefix shortcuts. The config replaces `@wk_menu_root`, then refreshes
  `command-alias[201]` because the plugin snapshots the menu into that alias at
  load time. Both depend on tmux-which-key internals.

tmux-fingers joins custom patterns before built-ins in one alternation, so a
custom pattern wins when both match at the same position. `@fingers-pattern-2`
uses this to replace the built-in `path` pattern, which includes a
sentence-ending dot.

## Sesh Session Manager

Tmux integrates with `sesh` for session discovery and switching.

### Keybindings

- `prefix + s` opens the sesh picker in a tmux popup (fzf-tmux), initially showing
  only tmux sessions. `Ctrl+A` shows all sources, and `Ctrl+T` returns to tmux only.
  `Ctrl+P` shows only discovered `~/Developer` repositories and their running tmux
  sessions, retaining waiting indicators.
  Search results sort by match quality. The preview uses `sesh preview --watch`
  to refresh active tmux sessions every 500 ms.
- `prefix + U` opens `sesh url --preview` in a tmux popup to pick links from the
  current pane and its scrollback (`[url] history = 2000` in `sesh.toml`), with a
  side-by-side markdown preview. Uses uppercase `U` because `prefix + u` copies
  the unfinished command line.
- ``prefix + ` `` switches to the client's previous session using `switch-client -l`.
- `prefix + L` resizes the pane to the right.
- `prefix + C-s` opens the native tmux session tree.
- `fn + Tab` and `Caps Lock + L` (iTerm2 only) are alternatives to ``prefix + ` ``, implemented in
  Hammerspoon. `Hyper + L` works too, via the same `hyperBind` registration.

### Configuration and 2.35+ features

- **Cache**: All `sesh.toml` alternates set `cache = true`. Starting in sesh 2.35.0,
  tmux sessions are always listed live and only slow sources (`zoxide`, `tmuxinator`)
  use the 5-second stale-while-revalidate cache.
- **Reusable panes**: `~/.config/sesh/dotfiles.toml` defines reusable `[[pane]]`
  blocks (`shell`, `lazygit`, `opencode`). Work `opencode` sessions (`Weekly log`,
  `FFP Report` in `~/.config/sesh/work.toml`) open with a companion `shell` pane
  in `main-vertical` layout and `zoom = true` on `opencode` (`Prefix z` reveals the
  shell pane).
- **Worktrees**: `[[worktree]]` blocks in `darwin.toml` (`pedropombeiro/opencode-plugins`)
  and `work.toml` (`gitlab-org/gitlab`, `gitlab-com/runbooks`,
  `gitlab-com/content-sites/handbook`) enable `sesh worktree connect` with GitHub and
  GitLab (`forge = "gitlab"`), URL or `--clipboard` targets, `-c '<cmd>'`, and
  `--background`. For `gitlab-org/gitlab`, `worktree_dir = "~/gitlab-development-kit"`
  keeps `Rails.root.parent == $GDK_ROOT` (required by Rails Gitaly cache checks and
  GDK dotfiles sync) and `create_command` runs `gitlab-worktree-setup`. Global Git
  ignore excludes `.wk/` for repos using the default `worktree_dir`. macOS configs set
  `terminal = "iTerm2"`, and Work sets `[browser] application = "Google Chrome"` for
  `sesh worktree connect --browser` and `sesh worktree browse`. `[tui] show_worktree_titles = true`
  enables cached issue/MR titles in sesh's built-in picker, and `sesh-list-waiting`
  surfaces them in the fzf pickers as well.

### OpenCode waiting indicator

Both pickers (`prefix + s` and `Alt + s`) list sessions through `~/.local/bin/sesh-list-waiting`,
which reads `sesh list --json` and adds an orange `●` before any session with a window where
`@opencode-waiting` is set (see [OpenCode Tmux Tab Indicator](#opencode-tmux-tab-indicator)).
The wrapper emits `<connection target>\t<session name>\t<display row>`, so fzf runs with
`--delimiter '\t' --with-nth -1 --accept-nth 1`. `sesh connect` and `sesh preview` get
field 1, and `tmux kill-session` gets field 2. The `ctrl-f` reload returns plain `fd` rows,
which have a single field, so `-1` and `1` both resolve to the directory.

The display row includes any cached `Worktree.Title` (so fzf filters match issue and
MR titles) and the active tmux window name. Icons, waiting markers, worktree titles,
and window labels stay out of connection targets. The all-sources view also discovers
Git repositories throughout `~/Developer/`, including all forge hosts and nested
GitLab groups, without relying on zoxide. Discovery recognizes `.git` directories
and files, stops at repository roots, and skips directory symlinks. Source-specific
filters do not add these repositories. The helper deduplicates paths against
running tmux sessions while retaining separate tmux sessions that share a path.
It requires `jq`.

### fn+Tab and Caps Lock+L last-session shortcuts

Both live in `~/.hammerspoon/hotkeys/sesh.lua`. They run
`tmux switch-client -c <frontmost iTerm2 tty> -l`, which is what ``prefix + ` `` ends up doing.

All three shortcuts use per-client history. Avoid `sesh last` here: it selects
from server-wide session recency, so activity in another terminal can change the
destination. If the client's previous session was deleted, `switch-client -l`
has no fallback.

macOS consumes the `fn`/Globe modifier, so it **cannot** be bound in `tmux.conf`. Both
shortcuts are scoped to iTerm2. `-c <tty>` is required because each tmux client tracks its own
`client_last_session`. `fn` exists only on Apple keyboards; on other keyboards use
`Caps Lock + L` or ``prefix + ` ``. The Hammerspoon skill covers the event tap and why the
shortcuts don't synthesize tmux prefix keystrokes.

### Shell Integration

- `Alt + s` opens the sesh picker from the shell when not in tmux.
  `Ctrl+P` shows projects only, and `Ctrl+A` returns to all sources.
- Completion is generated via `sesh completion zsh` into `~/.config/zsh/site-functions/`.
