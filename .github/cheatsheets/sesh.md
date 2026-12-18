# sesh cheat sheet

Configuration: [`~/.config/sesh/`](../../.config/sesh/). The picker bindings live
in [`tmux.conf`](../../.config/tmux/tmux.conf) and
[`695-common-bindings.zsh`](../../.shellrc/zshrc.d/configs/695-common-bindings.zsh).

## Memorize first

1. `Prefix s` opens the session picker in a tmux popup, initially showing only running sessions.
1. ``Prefix ` ``, `fn+Tab`, or `Caps Lock+L` toggles to the terminal client's previous session.
1. `Prefix U` opens the URL picker (`sesh url --preview`) for links in the current pane and its scrollback.
1. `C-x` inside the picker switches to zoxide directories, so any visited
   project becomes a session in one step.
1. An orange `●` marks a session with an OpenCode agent waiting for input.
1. `M-s` opens the picker from a plain shell outside tmux.

`Prefix C-s` opens the native tmux session tree.

## Picker controls

| Goal                                  | Keys                 | Notes                                                 |
| ------------------------------------- | -------------------- | ----------------------------------------------------- |
| Show all sources                      | `C-a`                | Includes `~/Developer` repos and dotfile config rows  |
| Show discovered `~/Developer` repos   | `C-p`                | Includes running tmux sessions for repos              |
| Show only running tmux sessions       | `C-t`                | Default view                                          |
| Show configured sessions              | `C-g`                | tmux config, sesh config, OpenCode config, and others |
| Show zoxide directories               | `C-x`                | Creates a session on connect                          |
| Find directories two levels below `~` | `C-f`                | Uses `fd`, including hidden directories               |
| Kill the highlighted tmux session     | `C-d`                | The list reloads in place                             |
| Move through results                  | `Tab` or `Shift+Tab` |                                                       |

Typing ranks results by match quality. Tmux rows include cached worktree issue or
MR titles and the active window name, and their previews refresh every 500 ms.
Connection targets exclude display labels.

The all-sources and `C-p` views discover Git repositories under `~/Developer/`
across forge hosts and nested GitLab groups, even without zoxide history. Running
projects appear as tmux sessions rather than duplicate directory rows.

## Commands

| Goal                                               | Command                                                |
| -------------------------------------------------- | ------------------------------------------------------ |
| Pick and open URLs from the current pane           | `sesh url --preview` (`Prefix U`)                      |
| Return to the root directory of the session        | `sesh connect --root`                                  |
| Print the root of the current session              | `sesh root`                                            |
| Create a session in the background without moving  | `sesh connect -b TARGET` (also `mkdir -b`, `clone -b`) |
| Clone a repository and open it as a session        | `sesh clone URL`                                       |
| Create a directory and open it as a session        | `sesh mkdir PATH`                                      |
| Select or create a named window                    | `sesh window connect`                                  |
| Connect to a GitHub or GitLab worktree by # or URL | `sesh worktree connect <num\|url>`                     |
| Connect to a worktree from clipboard or active tab | `sesh worktree connect -l` or `-b`                     |
| Run a command in a fresh window of a worktree      | `sesh worktree connect <num\|url> -c 'opencode'`       |
| Pick a configured repo's worktrees interactively   | `sesh worktree picker`                                 |
| Open the current worktree's issue or MR in browser | `sesh worktree browse` (add `--pr` for the PR/MR)      |
| Rename a session from its issue title              | `sesh rename`                                          |
| Inspect raw rows, for scripting                    | `sesh list --json`                                     |

`URL` is a Git remote (for `clone`) or an issue/PR/MR URL (for `worktree connect`),
and `PATH` is the directory to create. Pass a window name to `sesh window connect`
to select or create that window.

## Recipes

**Start work on a project you visited last week.** Press `Prefix s`, then `C-x`,
and type part of the directory name. sesh creates the session and runs the
default startup command, `yazi`.

**Edit a tool configuration without leaving your work.** Press `Prefix s`, then
`C-g`, and pick a configured session such as `tmux config`. Return with
``Prefix ` ``.

**Open a GitLab or GitHub issue in a fresh worktree.** Copy the issue or MR URL
(or leave it in the active Chrome tab on Work) and run `sesh worktree connect -l`
(clipboard) or `sesh worktree connect -b` (browser). Add `-c 'opencode'` to launch
OpenCode in its own window, or `--background` to prepare it without switching away.

**Open a link scrolled off the current pane.** Press `Prefix U` to open
`sesh url --preview` across the pane and 2000 lines of scrollback. Press `Tab`
to mark multiple links and `Enter` to open them.
