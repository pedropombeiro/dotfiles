---
name: hammerspoon
description: "Hammerspoon macOS automation. Config in ~/.hammerspoon/. Modules: init.lua, spaces, sleepwake, urlrouter, httpserver, meetings, webcam, busylight. Keywords: hammerspoon, hs, lua, audiodevice, hotkey, caffeinate, httpserver, Stream Deck, Rectangle Pro, blueutil, AirPods, URL routing, webcam, uhubctl, Busylight. Use when: editing ~/.hammerspoon/ files, debugging Hammerspoon modules, adding Hammerspoon features, checking Hammerspoon logs."
---

# Hammerspoon

macOS automation tool. Installed on **all Darwin machines** via Brewfile cask. Config lives in `~/.hammerspoon/`.

## Architecture

- `init.lua` - Module loader. Loads `hs.ipc` (enables the `hs` CLI to talk to the running instance), then conditionally
  loads modules that exist on disk (yadm alternates ensure class-gated modules are only present on matching machines).
- `constants.lua` - Shared hardware and tool path constants used across modules (uhubctl, blueutil, USB hub/port
  assignments, AirPods address, BusylightHTTP URL).
- `spaces.lua##class.Work` - Applies the Rectangle Pro `External display` layout on every Space switch, unless an app in
  `layoutBlockingApps` is running.
- `sleepwake.lua##class.Work` - Caffeinate watcher for sleep/wake/unlock events. Manages Stream Deck USB power,
  BusylightHTTP, nginx, Elgato Control Center, and Splash GPU share (`POST /v1/gpu-share`: `100%` when displays sleep,
  `75%` when displays wake or unlock). On unlock, focuses the visible iTerm2 window on the current Space
  after the Rectangle Pro layout settles. Exports `displaysleep()` for use by other modules.
- `urlrouter.lua##class.Work` - URL-based browser router (replaces Choosy). Hammerspoon is registered as the default
  HTTP/HTTPS handler via `duti`. Routes `zoom.us/j/` and `zoom.us/my/` links to Zoom.app, `*.slack.com` links to
  Slack.app, everything else to Chrome. Slack archive URLs are converted to `slack://channel` deep links (see Slack deep
  linking below) so the desktop app navigates to the message/thread instead of just focusing. Route matching runs on a
  lowercased copy of the URL: `hs.urlevent` guarantees lowercase scheme/host since 1.1.0, but `fullURL` keeps its
  original case and some senders uppercase the host. Since 1.1.0, Handoff URLs handed off from iPhone/iPad also arrive
  here and get the same routing. Routes name apps by
  **bundle ID** (Zoom is `us.zoom.xos`); a wrong ID makes `openURLWithBundle` return `false` and the click does nothing.
  On load it notifies about any routed app or Space browser that isn't installed, and when opening a URL fails it
  notifies and falls back to the browser for the current Space. `hs.application.pathForBundleID` returns `""`, not
  `nil`, for a missing app. Verify an ID with `mdfind "kMDItemCFBundleIdentifier == '<id>'"`.
- `meetings.lua##class.Work` - Auto-switches audio to AirPods when Zoom launches (connects via `blueutil` if needed),
  pauses Spotify, quits eqMac, powers on webcam USB. On Zoom exit: restores previous audio device, resumes Spotify,
  relaunches eqMac hidden, quits Camo Studio, blanks the Busylight via its HTTP API, powers off webcam USB port. Uses a
  single `hs.application.watcher` (stored in `M._watcher` and `return M` so it isn't GC'd) keyed on `webcam.apps`; seeds
  `activeMeetings` from running apps on load so a reload mid-meeting doesn't fire a spurious start.
- `busylight.lua##class.Work` - Wraps the BusylightHTTP API (`constants.busylightUrl`). Exports `busylight.off()`.
  Treats `404 NO_DEVICE` as informational when the device is absent. Sends one off request when the last watched meeting
  application closes; other presence controllers can subsequently change the light. Also runs a health monitor: every
  60s, 45s after unlock, and on Busylight USB add/remove events, it classifies the chain as `ok`, `undocked`, `no_usb`
  (light missing from the USB bus), `no_device` (on USB, but BusylightHTTP lost it), or `http_down`. After two
  consecutive bad checks while unlocked, it shows a persistent notification with a **Fix** button (a click on the body
  also runs the fix). `no_usb` cycles `sharedPeripheralPort` and then restarts BusylightHTTP; the other states only
  restart BusylightHTTP. A hub reset waits while the Wave mic (`constants.waveMicPattern`) reports
  `hs.audiodevice:inUse()`, rechecking every 15s; this is reliable only because Wave Link is not installed to hold the
  device open. When a check finds BusylightHTTP reachable but reporting a null `runningcommand` (its state after
  starting, before any command), it sends one off request so Home Assistant's presence sensor does not go unavailable.
  Exports `check()` and `fix(reason)`.
- `webcam.lua##class.Work` - Powers the YoloCam S3 USB port on/off via uhubctl. Exports `webcam.on()` and
  `webcam.off()`. Powers off on Hammerspoon load (unless Zoom is running). Called by `meetings.lua` and `sleepwake.lua`.
- `httpserver/` - Modular HTTP server on `localhost:18990`. Sub-modules each return a table of
  `{ actionName = handlerFn }` that get merged into a single dispatch table.
  - `httpserver/init.lua` - Server skeleton. Parses query params via `hs.http.urlParts`, loads sub-modules, dispatches
    on `?action=`.
  - `httpserver/triggers.lua##class.Work` - `lock` and `sleep` actions for Home Assistant (Work only, depends on
    `sleepwake`).
  - `httpserver/notify.lua` - `notify` action for native macOS notifications via `hs.notify`. Maps event types to
    sounds/subtitles. Click callback focuses iTerm2 and selects the originating tmux pane.
  - `httpserver/opencode.lua` - `opencode-goto` action for selecting the next OpenCode window waiting for input.
- `opencode.lua` - Shared OpenCode navigation and iTerm2 tab-focus helper for the hotkey, HTTP action, and notification
  callback.
- `hotkeys/sesh.lua` - `fn+Tab` and `Caps Lock+L` (also `Hyper+L`) in iTerm2 switch the frontmost tab's tmux client to
  its last session, mirroring `prefix + L`. See "fn as a modifier" and "Do not synthesize keystrokes from a hotkey"
  below.

## Key behaviours

| Event                              | Actions                                                                                                                                                                                                                                                                                                                            |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Space switch                       | Apply Rectangle Pro layout, unless an app in `layoutBlockingApps` is running                                                                                                                                                                                                                                                       |
| `systemWillSleep`                  | Kill BusylightHTTP, power off Stream Deck USB                                                                                                                                                                                                                                                                                      |
| `screensDidSleep`                  | Stop BusylightHTTP, power off Stream Deck USB, set Splash GPU share to `100%`                                                                                                                                                                                                                                                      |
| `screensDidWake`                   | Restore Splash GPU share to `75%`; start BusylightHTTP if docked and unlocked                                                                                                                                                                                                                                                      |
| `screensDidUnlock`                 | Restore Splash GPU share to `75%`, cycle Stream Deck (async), power **on** the shared Wave/Busylight port, restart nginx, start BusylightHTTP if docked, restart Elgato Control Center, apply Rectangle Pro layout (2s delay), focus a visible iTerm2 window on the current Space (3s delay); power off webcam if Zoom not running |
| `hammerspoon://displaysleep` URL   | Power off Stream Deck, set Splash GPU share to `100%`, lock screen, sleep display after 2s                                                                                                                                                                                                                                         |
| HTTP `?action=lock`                | Lock screen (Work only)                                                                                                                                                                                                                                                                                                            |
| HTTP `?action=sleep`               | Same as `displaysleep` URL handler (Work only)                                                                                                                                                                                                                                                                                     |
| HTTP `?action=notify`              | Send native macOS notification with click-to-focus (all machines)                                                                                                                                                                                                                                                                  |
| HTTP `?action=opencode-goto`       | Cycle to the next tmux OpenCode window waiting for input and activate its iTerm2 tab                                                                                                                                                                                                                                               |
| `fn+Tab` / `Caps Lock+L` in iTerm2 | Switch the frontmost tab's tmux client to its last session, mirroring `prefix + L` (all machines)                                                                                                                                                                                                                                  |
| Any `http`/`https` URL opened      | Route to Zoom.app (meeting links), Slack.app (`*.slack.com`), or Chrome (everything else) (Work only)                                                                                                                                                                                                                              |
| Zoom launched                      | Power on webcam USB, connect AirPods via blueutil, switch audio output, pause Spotify, quit eqMac (Work only)                                                                                                                                                                                                                      |
| Zoom terminated                    | Power off webcam USB, restore audio, resume Spotify, relaunch eqMac hidden, quit Camo Studio, send a Busylight off request (Work only)                                                                                                                                                                                             |

## Notify action

Used by `~/.config/opencode/notifier/notify.sh` to deliver OpenCode notifications. The shell script handles the grace
period, resolves a waiting tmux TUI pane through `@opencode-waiting-target-*` sockets (or falls back to checking pending
forms and permissions on the OpenCode server for OpenCode Desktop sessions), and delegates to Hammerspoon via `curl`.

Query params: `event`, `message`, `title`, `pane` (tmux pane ID), `socket` (indicator Unix socket), `session` (OpenCode
session ID). When `pane` and `socket` are absent, clicking the notification opens `opencode://session/<session>` in
OpenCode Desktop (`ai.opencode.desktop`).

Event-to-sound mapping (in `httpserver/notify.lua`):

| Event               | Sound | Subtitle            |
| ------------------- | ----- | ------------------- |
| `complete`          | Glass | Session Complete    |
| `subagent_complete` | Pop   | Subagent Complete   |
| `error`             | Basso | Error               |
| `permission`        | Ping  | Permission Required |
| `question`          | Purr  | Question            |

## OpenCode waiting-session navigation

`Hyper+A` and `Caps Lock+A` call `~/.local/bin/opencode-goto-waiting` through the shared
`opencode.lua` module. The script owns conversation discovery, cycling, and tmux client
selection; see the OpenCode Tmux Tab Indicator section in `~/.agents/docs/tmux.md`.
Hammerspoon then activates iTerm2 and selects the resolved tab. When no running TUI matches a
waiting session on the OpenCode server (exit `6`, including when tmux is not running), Hammerspoon
cycles through the reported sessions and opens `opencode://session/<session_id>` in OpenCode
Desktop (`ai.opencode.desktop`), falling back to an alert only when the app is not installed.

The HTTP equivalent is `http://localhost:18990/?action=opencode-goto`. A missing waiting session
shows a brief Hammerspoon alert and plays `Tink`. The navigator task is stored in
`opencode._tasks`; active `hs.task` objects must be retained to avoid garbage collection.

**iTerm2 AppleScript:** never get a tab's `index`; iTerm2 raises an AppleScript `-1700` error for
that coercion. Iterate session objects by `tty`, then `select w`, `select t`, and `select s` on
the object references. The notification click handler uses the same helper.

**tmux `pane_tty` is not a terminal tab.** It is the pane's own pty (e.g. `/dev/ttys008`), which
never matches an iTerm2 session `tty`. To focus the tab showing a pane, resolve `#{client_tty}`
from the client attached to that pane's session.

**Not Hyper+O:** Shottr's OCR capture owns `Ctrl+Opt+Cmd+O` (`cc.ffitch.shottr`,
`KeyboardShortcuts_ocr` = `carbonModifiers:6400, carbonKeyCode:31`). Because `hyperBind` also
registers a bare-key eventtap while Caps Lock/F18 is held, Shottr wins that keypress. Before
claiming a hyper key, check `defaults read cc.ffitch.shottr` and
`defaults read com.knollsoft.Hookshot` for the Carbon/CG keycode. Carbon modifiers: `cmd=256`,
`shift=512`, `option=2048`, `control=4096`.

## fn as a modifier

Terminals cannot see `fn`/Globe: macOS consumes it, so it never arrives as an escape sequence.
A terminal-app keybinding (`tmux.conf`, iTerm2 keymap) therefore cannot use it; the shortcut has
to be synthesized from Hammerspoon.

`hs.hotkey.bind` does not accept `"fn"` in its modifier table. Use `hs.eventtap.new` on
`keyDown` and test `event:getFlags()`, the same pattern `hotkeys/hyperkey.lua` uses for its
bare-key bindings. `hs.eventtap.event:getFlags()` **does** report `fn`, alongside
`cmd`/`alt`/`shift`/`ctrl`, and exposes `contain(mods)` / `containExactly(mods)` helpers.

Rules of thumb for such taps:

- Prefer `containExactly({ "fn" })` over `contain` so richer combos pass through unclaimed.
- Return `false` for non-matching events so the key behaves normally; return `true` only to
  swallow the event you handled.
- Gate on `hs.application.frontmostApplication():bundleID()` to keep the override app-scoped.
- Retain the tap on a module table and `return M` (see the GC gotcha below), otherwise it is
  collected and silently stops firing.
- Verify the flags empirically before building on them, e.g. a throwaway
  `hs -c` tap that logs `getFlags()` for the target keycode. Keys in the hardware `fn` set
  (`fn+F1`, `fn+Delete`, arrows) are remapped by macOS and may not surface as the base key at
  all; `Tab` does surface, as plain Tab with the `fn` flag set.

## Call the target directly instead of synthesizing keystrokes

A hotkey action that posts keystrokes has its own output caught by the tap that triggered it,
because the physical modifier (F18/Caps Lock, or `fn`) is **still held** when the synthetic events
are delivered. The result is a runaway loop. A boolean re-entrancy guard **cannot** fix this:
`hs.eventtap.keyStroke` and `event:post()` are asynchronous, so the flag is already clear when the
tap sees the synthetic events.

**Prefer driving the underlying tool directly.** `sesh.lua` runs
`tmux switch-client -c <tty> -l` via `hs.task`, which removes the recursion at its source and
needs no marker, no guard, and no changes to the shared `hyperBind` helper.

Resolve the frontmost iTerm2 tab's tty with:

```applescript
tell application "iTerm2" to return tty of current session of current tab of current window
```

`-c <tty>` matters: each tmux client tracks its own `client_last_session`, so without it tmux
targets the most recently active client rather than the tab in front of you.

If you ever do need synthesis, note that `hs.eventtap.keyStroke` with a modifier table
force-releases held modifiers (verified: a synthesized `ctrl+b` under a held hyper arrives as
`flags=[ctrl]`, not `[ctrl,alt,cmd,shift]`).

## Network topology (Home Assistant → laptop)

```text
Home Assistant
  → http://gitlab-macbookpro:18989/trigger?action=lock   → nginx → Hammerspoon :18990
  → http://gitlab-macbookpro:18989/trigger?action=sleep   → nginx → Hammerspoon :18990
  → http://gitlab-macbookpro:18989?action=currentpresence → nginx → BusylightHTTP :8989
```

`hs.httpserver` only accepts localhost connections, so nginx is required as a reverse proxy for external access.

## Stream Deck integration

The Stream Deck "lock" button should open the URL `hammerspoon://displaysleep` (configured to open with Hammerspoon).
Don't replace it with `Ctrl+Cmd+Q` and `pmset displaysleepnow`, which race with USB wake events.

## USB hub locations

### CalDigit TS4 USB2 hub (`M.usbHub = "2-1.1.2"`)

Verify with: `uhubctl --location 2-1.1.2`

| Port | Constant               | Device                          |
| ---- | ---------------------- | ------------------------------- |
| 1    | `sharedPeripheralPort` | USB 2.0 Hub, ganged (1a40:0101) |
| 2    | `streamDeckPort`       | Elgato Stream Deck XL           |

Port `1` is a generic 4-port sub-hub carrying **both the Elgato Wave microphone
and the Busylight**. That sub-hub is _ganged_: it has no per-port power
switching, so power is all-or-nothing for everything behind it. Treat
`sharedPeripheralPort` as always-on and only ever power it **on**.

Confirm what is actually enumerated with:

```sh
ioreg -p IOUSB -w0 -l | grep -o '"USB Product Name" = "[^"]*"' | sort -u
```

If `system_profiler SPUSBDataType` returns empty output, try `ioreg`.

### CalDigit TS4 USB3 hub (`M.usbHub3 = "2-2.4.1"`)

Verify with: `uhubctl --location 2-2.4.1`

| Port | Constant     | Device                 |
| ---- | ------------ | ---------------------- |
| 2    | `webcamPort` | YoloCam S3 (46f8:0855) |

If the hub layout changes, update `constants.lua`.

## Rectangle Pro

URL scheme is `rectangle-pro://` (not `rectanglepro://`). Layout is triggered via:

```bash
open -g "rectangle-pro://execute-layout?name=External%20display"
```

`spaces.lua##class.Work` checks `layoutBlockingApps` before triggering Rectangle Pro. It contains Cap
(`so.cap.desktop`): keeping Cap open suppresses layouts because rearranging windows is disruptive during screen
recording. This guard also covers the unlock-triggered layout in `sleepwake.lua`, because it calls
`spaces.applyRectangleLayout()`.

## Slack deep linking (urlrouter)

Opening a Slack web archive URL (`https://<ws>.slack.com/archives/<CHANNEL>/p<TS>`) in the Slack desktop app via
`openURLWithBundle` only **focuses** the app; it does not navigate to the message. Chrome works because Slack's web
redirect page builds a proper `slack://` deep link server-side (it knows the team ID). `urlrouter.lua##slackDeepLink`
reproduces this:

- Takes the workspace subdomain from the lowercase urlevent `host` (guaranteed lowercase since Hammerspoon 1.1.0);
  reads the channel ID and packed timestamp from the original URL because channel IDs are case-sensitive.
- Converts the packed `p<TS>` to a message ts by inserting a `.` before the last 6 digits (`p1773236141113359` →
  `1773236141.113359`).
- Maps the workspace subdomain to a team ID via the `slackTeams` table and appends `&team=<TEAM_ID>` (**required**;
  without `team`, Slack only focuses and does not navigate, verified). GitLab workspace (`gitlab`) team ID is
  `E03N1RJJX7C` (Enterprise Grid).
- Preserves `thread_ts` from the query string for threaded replies.
- Produces `slack://channel?id=<CHANNEL>&message=<TS>&team=<TEAM>[&thread_ts=<TS>]`.

Find a workspace's team ID in `~/Library/Application Support/Slack/storage/root-state.json` (`workspaces[*].team_id` →
`domain`). Add new workspaces to the `slackTeams` map. Non-archive Slack URLs (sign-in, SSO; see `exclude`) fall
through to the raw URL.

## Related files

- `~/.config/yadm/bootstrap.d/901-configure-hammerspoon-firewall.sh##os.Darwin,class.Work` - Adds Hammerspoon to macOS
  firewall allowlist (Work only; Personal machines only use localhost)
- `~/.config/yadm/bootstrap.d/941-open-hammerspoon-at-login.sh##os.Darwin` - Launches Hammerspoon at login (all Darwin
  machines)
- `~/.config/yadm/bootstrap.d/940-open-apps-at-login.sh##os.Darwin,class.Work` - Other Work-only login items
- `~/.config/opencode/notifier/notify.sh` - OpenCode notifier script that calls Hammerspoon's notify endpoint
- `~/.config/yadm/config_templates/nginx/servers/localhost.conf` - nginx reverse proxy config
- `~/.config/yadm/scripts/defaults.sh##os.Darwin` - Registers Hammerspoon as default HTTP/HTTPS handler via `duti` (for
  `urlrouter`)
- `~/.config/mise/conf.d/tools.work.toml` - `system:fix` task (manual fallback with sudo powers)
- `~/.config/yadm/scripts/run-checks.zsh##class.Work` - Health checks for Hammerspoon, nginx, Busylight, Stream Deck

## Debugging / Logs

Hammerspoon logs to an in-memory console. Read it from the CLI with:

```bash
hs -c "hs.console.getConsole()"
```

This requires `hs.ipc` (loaded in `init.lua`). The output includes all `hs.logger` messages and extension load traces.
There are no on-disk log files by default.

## API documentation

Use Context7 (`/hammerspoon/hammerspoon.github.io`) for Hammerspoon API reference and guides; do not guess API
signatures. It maps to the Hammerspoon docs site and has broader coverage than the repo entry. Fallback:
<https://www.hammerspoon.org/docs/>

## Development workflow

1. Edit Lua files in `~/.hammerspoon/`
2. Run `stylua` to format (enforced by the hk pre-commit hook)
3. Reload config: `hs -c "hs.reload()"` (or use run-in-tmux-pane if `hs` needs shell environment)
4. Check logs: `hs -c "hs.console.getConsole()"`
5. `hs.task` objects **must** be stored in module-level variables to prevent garbage collection

## Gotchas

- yadm reruns `alt` after most git commands (even `yadm ls-files`), and `alt` deletes each alternate symlink before
  recreating it. `init.lua` therefore debounces its config-directory watcher (2s) so a reload never runs while a
  module's symlink is missing, and loads each module with `pcall` so a failure disables only that module and its
  dependents, with one notification. Scripts that only read the repo should call
  `git --git-dir="$XDG_DATA_HOME/yadm/repo.git" --work-tree="$HOME"` instead of `yadm`.

- `hs.task`, `hs.timer`, and `hs.*.watcher` objects are garbage-collected if **nothing reachable references them**, so
  the underlying process/timer/watcher is killed/disabled. In a side-effect-only module (no `return`), a top-level
  `local watcher = hs.application.watcher.new(...)` referenced by nothing is collected once the chunk finishes. Store
  such objects in a returned module table (e.g. `M._watcher`) and `return M`, mirroring `webcam.lua`.
  - Nuance (verified): a **running** `hs.timer` whose own callback closes over the timer variable (e.g. to call
    `timer:stop()`) **survives** GC even when assigned only to a function-local that has gone out of scope, because
    Hammerspoon's C side strongly references active timers, and the self-referential closure keeps the Lua object alive.
    So `audio.lua`'s `setDockedAudioOutput` local-timer pattern is fine and does not need module-level retention.
  - Debugging note: timer/watcher callbacks created ad-hoc via `hs -c` must log with `hs.logger`/`log.i` to appear in
    `hs.console.getConsole()`; bare `print()` from such callbacks is not reliably captured, which can falsely look like
    the timer was GC'd.
- `webcam.apps` keys must be the app's **current localized name** as reported by
  `hs.application.watcher`/`hs.application.get`/`hs.application.runningApplications` (`a:name()`), not a bundle ID or an
  old name. A key that doesn't match makes the `meetings.lua` watcher silently drop the app's events. The Zoom meeting
  app reports `Zoom` (bundle ID `us.zoom.xos`). Match on the exact name `Zoom`, not a substring: `ESDZoom` (Stream
  Deck plugin, `com.elgato.zoom.sdPlugin`) and `Zoom Workspace Aomhost` (`us.zoom.aomhost`) also contain "zoom" and
  would cause false triggers. `hs.application.get(name)` matches partial names, so it returns `ESDZoom` for `Zoom`;
  use `webcam.runningApps()`, which compares `runningApplications()` names exactly. Verify a key with:
  ```sh
  hs -c "for _,a in ipairs(hs.application.runningApplications()) do local n=a:name() if n:lower():find('zoom') then print(n, a:bundleID()) end end"
  ```
- `meetings.lua` must derive meeting active-state **from the `launched`/`terminated` event itself**
  (`activeMeetings[name] = true` on launch, `= nil` on terminate), **not** by recomputing via
  `hs.application.get(appName)` on each event. `hs.application.get` races against process reaping: at the `terminated`
  event the dying app is often still enumerable, so a recompute keeps the state "active" and the start and end handlers
  stop firing. Keep seeding `activeMeetings` from running apps **only** on module load (so
  a reload mid-meeting doesn't fire a spurious start). Verify by tailing `hs.console.getConsole()` for
  `meetings: Paused Spotify` after a full Zoom quit + relaunch.
- `hs.timer.doUntil` checks the predicate **before** running the action; if the predicate is true immediately, the
  action never fires. Prefer `hs.timer.doEvery` with manual stop.
- Hammerspoon needs explicit Bluetooth permission in System Settings > Privacy & Security > Bluetooth to use `blueutil`
  via `hs.task`.
- Lua files are formatted by the hk `stylua` step, which runs the mise-managed `stylua`.
- Call `busylight.off()` to blank the light. Keep the shared port powered as described in [USB hub
  locations](#usb-hub-locations); `sleepwake.restoreServices()` restores its power on unlock or `system:fix`.
- Zsh reserves `status` as a read-only parameter for `$?`. Use names such as `port_status` or `http_status` for local
  variables. This error requires a runtime check; `zsh -n` does not catch it.
