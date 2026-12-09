# SSH Configuration

## Remote access needs agreement

An agent must not run commands or copy files on another machine over SSH (`ssh`,
`scp`, `rsync`) without the user's prior agreement. Read-only remote commands
count: reading a file, checking a service status, or pulling a repository on
that host. Ask first, name the host and the commands you intend to run, and wait
for the answer.

This rule applies to remote shell and file-transfer access. Local Git commands
using SSH remotes (`git`/`yadm` `push`, `pull`, `fetch`) are exempt.

Agreement covers the machine and the task it was given for. "Go ahead" on a
local change doesn't cover the remote half of a rollout, and a task that ends
on one machine doesn't extend to the next.

## NAS Session Persistence

`ssh_persist` reconnects an SSH session after a transport failure. The NAS iTerm2
profile runs `zsh -ic 'ssh_persist nas'` so that the function is available in its
new shell.

The function retries only when `ssh` exits with status `255`, which OpenSSH uses
for any client failure. It returns all other statuses so that an explicit
remote logout closes the iTerm2 tab. Reconnection uses an exponential delay from
one second to a maximum of 15 seconds. Interrupt the wrapper with `Ctrl-C` to
stop reconnecting.

Authentication failures also exit with status `255`, so the function retries
them too. It runs `ssh -E` with a temporary log file and shows the log after each
attempt. When the log contains `Permission denied` or a refused agent signature,
the retry message names an authentication failure and the 1Password lock state.
Otherwise, it reports a lost connection. A loop of authentication retries is not
a network hang. Read the replayed `ssh` error before you debug the network.

The NAS starts or reconnects to tmux through
`~/.shellrc/zshrc.d/configs/tmux.platform.zsh##distro.qts`. A successful SSH
reconnection therefore returns to the existing tmux session.

## Remote commands and file copies

A command passed to `ssh nas` runs in a non-login shell, which differs from an
interactive session in three ways:

- `PATH` lacks Entware and mise, so `yadm`, `mise`, and `zsh` aren't found. Add
  Entware to `PATH`, then run the command in a login shell:

  ```sh
  ssh -T nas 'export PATH=/opt/bin:/opt/sbin:$PATH; zsh -lic "mise run geoip:update"'
  ```

- `HOME` is `/root` rather than `/share/homes/admin`. QTS keeps `/root` in memory
  and clears it on reboot, so files written there through `~` or a relative path
  are lost. The login shell started by `zsh -lic` sets the correct `HOME`.
- The NAS has no SFTP subsystem, which recent OpenSSH `scp` uses by default. Pass
  `-O` for the legacy protocol, and give an absolute destination, because `scp`
  resolves relative paths against `/root`:

  ```sh
  scp -O -r ~/.config/geoipupdate nas:/share/homes/admin/.config/
  ```

## Keepalive settings

The default SSH configuration sends a server-alive request every 15 seconds.
The `nas` host has `ServerAliveCountMax 2`, so OpenSSH treats an unresponsive
connection as failed after about 30 seconds. The global count remains 20 for
other hosts.

macOS sleep can leave an SSH TCP connection half-open. The NAS can receive and
act on keystrokes while replies do not reach the terminal, which looks like a
frozen session. SSH cannot resume such a TCP connection. The keepalive detects
the failed transport and `ssh_persist` establishes a new one.

## Locked 1Password SSH agent

While 1Password is locked, its SSH agent still lists the keys. `ssh-add -l` and
the key list in `ssh -v` look healthy. Only the signature fails:

- An interactive `ssh` raises a 1Password authorization prompt that cannot
  complete while 1Password is locked. After about two minutes, 1Password logs
  `ssh authorization prompt timed out`.
- A background process gets an immediate refusal.
- `ssh` then reports
  `sign_and_send_pubkey: signing failed ... agent refused operation` and
  `Permission denied (publickey)`.

A healthy `ssh-add -l` does not prove that the agent can sign. When a signature
fails, check the 1Password lock state before you suspect the network, the host
key, or the remote `authorized_keys`. The 1Password log shows the lock state
(`Lock state changed: Unlocked`) and the prompt timeouts:

```sh
log_file="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/Library/Application Support/1Password/Data/logs/1Password_rCURRENT.log"
grep -E 'Lock state changed|ssh authorization prompt' "$log_file" | tail
```

Ask the user through the `question` tool to unlock 1Password, then retry. Commit
signing has the same cause. See
[1Password SSH commit signing](scm.md#1password-ssh-commit-signing).

## macOS instant connect failure by hostname

On Pedro's Mac, `ssh` can fail instantly by hostname with
`ssh: connect to host <host> port 22: Undefined error: 0` (errno 0). The same
command succeeds with a literal IP or with any nonzero `ConnectTimeout`.
`nc -z <host> 22` and name resolution look healthy, so the failure looks like an
`ssh` config bug. The Proton VPN network extension stays loaded after the user
disconnects the VPN, and it is the prime suspect for this network-stack quirk.

When an `ssh` command fails instantly with `Undefined error: 0` on the Mac, add
`-o ConnectTimeout=5` before suspecting DNS, the `ssh` config, or the remote
host. The `nas-secrets` script does this in its `ssh` calls. Disabling the
Proton VPN network extension may remove the quirk at the source.

## Alternatives

Entware provides `mosh-server` for the NAS. Mosh can resume across network
changes, but it can alter terminal escape-sequence behavior. Keep plain SSH for
the NAS because the tmux setup relies on OSC 52 clipboard, OSC 133 prompt
markers, and iTerm2 sequences.
