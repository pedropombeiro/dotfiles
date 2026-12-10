# Bootstrap

YADM bootstrap scripts for automated system setup.

## Structure

```text
~/.config/yadm/
├── bootstrap              # Main entry point
└── bootstrap.d/           # Numbered scripts (run in order, 000-999)
    ├── 000-099            # Early setup (machine class, touchid, launch agents, software install, authentication, zinit, firewall, spotlight, mise, grc-rs rules)
    ├── 100-199            # Configuration (defaults, relink dotfiles)
    ├── 200-499            # (reserved for future use)
    ├── 500-699            # (reserved for future use)
    ├── 700-899            # (reserved for future use)
    └── 900-999            # Late/optional setup (nginx, tmux, apps, gdk, yadm remote)
```

## Alternate File Syntax

Scripts use YADM alternate files for platform targeting. See
[YADM Layout](yadm-layout.md#machine-identity) for the conditions.

## Running Bootstrap

```bash
yadm bootstrap               # Run all bootstrap scripts
mise run dotfiles:bootstrap  # Same, via mise tasks
```

## Script Template

Copy an existing script rather than starting from scratch. They use
`#!/usr/bin/env bash` and source the shared helpers:

```bash
#!/usr/bin/env bash

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"
```

## When bootstrap runs

`yadm bootstrap` provisions a machine. Run it on first install and on demand,
for example after a failure or after adding a script. Updates don't run it:
on macOS, `update.zsh` runs `mise bootstrap` for packages, repositories, and user
LaunchAgents. See [Mise](mise.md#configuration) for its scope.

Put anything that must stay converged on every update in the mise
`[bootstrap.*]` configuration instead of a `bootstrap.d` script. Keep
`bootstrap.d` for imperative first-run steps, and for macOS state that mise
can't declare:

- System LaunchDaemons in `/Library/LaunchDaemons`. mise manages user
  LaunchAgents only.
- Application Firewall rules (`socketfilterfw`). mise's firewall support is
  Linux-only.
- Lines in root-owned files such as `/etc/hosts`. mise's `[dotfiles] line`
  edits don't use sudo.
- System `defaults` domains, `nvram`, `pmset`, `systemsetup`, and `duti`.

## Update script steps

On macOS, the interactive `approve downloads` step follows the Homebrew step.
It checks only casks installed or upgraded in that run, using Homebrew's artifact
targets rather than mise shims. CLI tools run with `--version` and a 120-second
timeout. Apps that need Gatekeeper approval open in the background and quit
gracefully after starting. Apps running before the Homebrew step, or already
running when checked, stay open. An existing app process can defer approval
until its next restart. Failures produce warnings without failing the update.
The mise tools step does not approve casks or remove quarantine attributes.

Bootstrap step `945` uses the same app checks for `/Applications/*.app`,
including unapproved quarantine flags such as `0181` and `0381`. It also leaves
existing apps open and quits only apps launched for approval.

`scripts/update.zsh` loads machine-selected modules from `scripts/updates.d/`.
Modules register ordered steps before the runner starts any work. The runner
uses `scripts/lib/update-ui.zsh` to show one spinner line per step and prints
captured output only when a step fails, and ends with the package versions that
changed. Full output goes to `~/.local/state/dotfiles-update/<timestamp>.log`.

- Put each step in a function and register it with `_step "<label>" <function>`
  at the start of a line. The step total counts those lines, so put conditions
  inside the function, not around the `_step` call.
- Step functions run with `ERR_RETURN` in the main shell: the first failing
  command fails the step. Use `return`, never `exit`, and add `|| true` for
  commands whose non-zero status is expected. Code from other projects that's
  sourced into the shell, such as zinit, breaks under `ERR_RETURN`. Run it with
  `setopt local_options no_err_return` and check its results explicitly.
- `ERR_RETURN` also applies inside glob `e` qualifiers: the first failing test
  ends the step and reports success. Filter in a loop instead, with the test
  in an `||` list. `zselect -t` exits 1 on timeout, so write
  `zselect -t <n> || true` when using it as a sleep.
- Steps have no stdin. Pass non-interactive flags such as `--yes` or `-y`. The
  entry point primes `sudo` before the first step.
- Report details with `_update_warn` (shown under the step and in the final
  summary) or `_update_note` (appended to the step's result line). Plain output
  goes to the log only.
- Add a package manager to the change summary with an `_ui_versions_<name>`
  function that prints `name<TAB>version` lines, then list it in the entry
  point's `_update_track` call. An optional `_ui_detail_<name>` function
  receives the name and the old and new versions, and appends its output to
  that package's row under "Upgraded". The `nvim` source uses it to add the
  number of commits a plugin moved.

User-domain `defaults write` calls fit `[bootstrap.macos.defaults]`, but they
stay in `defaults.sh`. Under mise they would be re-applied on every update and
undo changes made in System Settings.

## Guidelines

- A script that fails a required step must exit non-zero; bootstrap stops at
  the first failing script. The entry point finds scripts with stock macOS
  tools, so don't depend on Homebrew or mise tools before `005` installs them.
- `007-check-authentication.sh` waits for the 1Password SSH agent and CLI, GitLab
  SSH access, and `gh`/`glab` logins before `010` clones private repositories.
- `100-wait-for-synced-data.sh` waits for `~/Sync/pedro` before `110`, `120`,
  `938`, and `942` restore from it. Syncthing isn't allowed on Work machines, so copy
  `~/Sync/pedro/.dotfiles/Home/MBP.Work`,
  `~/Sync/pedro/Briefcase/Backups/MBP.Work`, and
  `~/Sync/pedro/Briefcase/Backups/dash` from the previous Work machine. Copy
  `~/Sync/pedro/Briefcase/Backups/raycast` too if you want to restore Raycast.
  Don't add Syncthing to the Work Brewfile.
- Relinking preserves restored histories. Differing local histories are saved in
  `${XDG_STATE_HOME:-~/.local/state}/yadm/history-backups/restore.*` before linking.
  If a history has no restored copy, relinking copies the local file into the
  restored directory.
- `942` offers to open the most recently modified `.rayconfig` file in
  `~/Sync/pedro/Briefcase/Backups/raycast`. Enter its passphrase and choose the
  import categories in Raycast, then confirm success in the terminal. Only a
  confirmed import records the backup hash, so reruns skip that export without
  overwriting later local changes. Set `RAYCAST_FORCE_IMPORT=1` to offer it again.
  Non-interactive runs skip the import. Keep the export passphrase in 1Password
  and refresh the backup manually or with Raycast Pro's scheduled exports.
- Checkpoints that wait for a manual step use `wait_for` from
  `scripts/lib/wait-for.sh`.
- Scripts must be safe to re-run. Guard one-time steps, such as restoring
  settings or opening apps for the first time, with a check for their result.
- Leave numbering gaps so later scripts can be inserted without renumbering

## QTS packages

Entware (opkg) supplies the CLI packages on this NAS. PATH resolution order:
mise shims, `~/.local/bin`, `/opt/bin` and `/opt/sbin` (Entware), then
`/usr/bin` and `/bin` (QTS). Entware packages shadow the QTS binaries, and mise
shadows both for the tools it manages.

`005-software-install.sh##distro.qts` installs the Entware package set. Some
QTS binaries are old, and mise has no backend for them, so the bootstrap
installs current Entware replacements:

| QTS command | QTS version | Entware package                            |
| ----------- | ----------- | ------------------------------------------ |
| `gpg`       | 1.4.7       | `gnupg2`, `gnupg2-dirmngr`, `gnupg2-utils` |
| `wget`      | 1.20.3      | `wget-ssl`                                 |
| `sed`       | 4.0         | `sed`                                      |

`gnupg2-dirmngr` and `gnupg2-utils` are separate packages, not `gnupg2`
dependencies. dirmngr restores keyserver access. `/bin/bash` 3.2 and
`/bin/tar` 1.22 are old but already shadowed by the Entware `bash` and `tar`.
Do not install opkg `node` or `python3`; mise owns those runtimes (see
[Mise](mise.md#qnapqts-compatibility)).

PATH shadowing covers shells and scripts that run with the user PATH. It does
not cover firmware scripts that call a QTS binary by absolute path. The
`mount` symlink in `005` is the one system-wide shim. Do not symlink core
tools such as `sed` into `/bin`.

`updates.d/010-qts.zsh` runs `opkg update` and `opkg upgrade` on every update,
so installed packages stay current without a bootstrap rerun.

To audit tool versions, run `mise outdated --bump` for mise-managed pins, and
compare `opkg list-installed` with `opkg list` for Entware staleness. Two mise
backends cannot report versions: `aqua:1password/cli` (resolves through
1Password's update API) and `go:github.com/ipinfo/cli/ipinfo` (prefixed tags).

## Manual steps

Bootstrap leaves these to you on purpose. Don't automate or flag them as gaps.
`999-print-manual-steps.sh` lists them when bootstrap finishes.

- **App Store sign-in:** `005` tries to install App Store apps, which fails until
  you sign in. Rerun `mise bootstrap --only packages --yes` afterwards.
- **macOS permissions:** grant Accessibility, Bluetooth, and similar permissions
  when apps ask. Hammerspoon needs Accessibility and Bluetooth.
- **BusylightHTTP (Work):** install it from a local installer file. `940` only
  adds it as a login item.
- **GDK configuration (Work):** `950` installs GDK, and the Work GDK update module
  configures it. A new machine doesn't need GDK right away, so run
  `mise run dotfiles:update` from a new terminal after bootstrap. Shell startup
  exports `GDK_ROOT` when `~/gitlab-development-kit` or `~/gdk` exists, preferring
  `~/gitlab-development-kit` when both exist. If you choose another installation
  directory, set `GDK_ROOT` to that directory before running the update.
- **yadm itself:** bootstrap runs under yadm, so installing yadm cannot be
  automated. Upstream documents Clone as the install method for hosts without a
  yadm package (the OpenWRT-style path, which covers Entware because opkg ships
  no yadm): clone the upstream checkout, put it on the path, and rerun bootstrap:

  ```sh
  git clone https://github.com/yadm-dev/yadm.git ~/.yadm-project
  git -C ~/.yadm-project checkout "$(git -C ~/.yadm-project tag --list --sort=-v:refname | head -n 1)"
  mkdir -p ~/opt/bin && ln -sf ~/.yadm-project/yadm ~/opt/bin/yadm
  ```

  Symlink into a directory on your PATH. Upstream's example uses `~/bin`; this
  NAS uses `~/opt/bin`, following the Entware prefix. The `dotfiles:update` run
  then keeps this checkout at the latest release tag automatically. Hosts that
  install yadm from a package manager (brew, apt) rely on that manager's update
  step instead.

## 1Password Secrets

Use account and vault UUIDs for `op` calls in bootstrap scripts. Vault names such
as `Private` can exist in multiple 1Password accounts on the same machine.
Use the vault UUID in the secret reference and pin the account with `--account`.
Item titles remain readable unless their name is expected to change.

### Machines without 1Password

The NAS has no 1Password app or CLI session, so place its secrets by hand. A
bootstrap script that can't read a secret prints a warning naming the file and
the 1Password item, then skips that step.

| File                                       | Source                                                                        |
| ------------------------------------------ | ----------------------------------------------------------------------------- |
| `~/.config/opencode/secrets/memos-token`   | Password of `Memos OpenCode API token` in `Private`                           |
| atuin login                                | `atuin login -u <username>` with the key from `atuin key` on a synced machine |
