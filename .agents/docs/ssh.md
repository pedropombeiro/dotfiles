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

## NAS interactive sessions

Interactive NAS sessions use the `nas` shell function: mosh to the NAS LAN
address (UDP 60000-60002). Away from home the traffic rides the NetBird mesh
through the UDM routing peer; the NAS is no longer a mesh peer itself. Mosh
resumes the session across sleep, IP changes, and short outages, so the
laptop skips the ssh handshake and the 1Password prompt.

The first connect bootstraps through ssh and may prompt 1Password. Resumes are
silent. One-shot commands, file copies, and port forwarding stay on plain ssh;
see the sections below.

The NAS starts or reconnects to tmux through
`~/.shellrc/zshrc.d/configs/tmux.platform.zsh##distro.qts`, so a new session
returns to the existing tmux session.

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

## QNAP ssh resolves default identities from /root/.ssh

The QNAP build of `/usr/bin/ssh` resolves the default identity files from
`/root/.ssh/`, regardless of the invoking user's `HOME` and regardless of the
target host. Standard OpenSSH uses `$HOME/.ssh`. Every admin-context ssh on
the NAS therefore offered `/root/.ssh/id_rsa` (the RSA key `n23k`) as its
first identity, including to github.com, and the user's own `~/.ssh` keys
were not offered unless an explicit `IdentityFile` directive existed. This
broke attribution of auth events to a user or session, and it presented a
quantum-vulnerable RSA key where a modern key was intended. On 2026-12-31
the key was removed from `/root/.ssh`, the UDM `authorized_keys`, and the
GitHub registrations; the NAS GitHub identity is now the explicitly pinned
ECDSA P-384 key. The resolution behavior itself remains.

- When the default identity matters, pin `IdentityFile` explicitly per host in
  `~/.ssh/config`.
- Verify which identities a connection offers before you trust auth logs:
  `ssh -v <host> true | grep 'identity file'`. The 2026-12-31 reproduction:
  `ssh -F /dev/null -v localhost` as admin, with `HOME=/share/homes/admin`,
  offered `/root/.ssh/id_rsa` SHA256:n23k; after the removal the same probe
  reports every default identity as `type -1`.
- Server side: QNAP sshd runs as `admin` and `PermitRootLogin
  prohibit-password` reads `/root/.ssh/authorized_keys`; `/root` and
  `/root/.ssh` are admin-owned by design. See
  [agent-friction#352](https://github.com/pedropombeiro/agent-friction/issues/352)
  and [agent-friction#353](https://github.com/pedropombeiro/agent-friction/issues/353).

## Keepalive settings

The default SSH configuration sends a server-alive request every 15 seconds.
The `nas` host has `ServerAliveCountMax 2`, so OpenSSH treats an unresponsive
connection as failed after about 30 seconds. The global count remains 20 for
other hosts.

macOS sleep can leave an SSH TCP connection half-open. The NAS can receive and
act on keystrokes while replies do not reach the terminal, which looks like a
frozen session. SSH cannot resume such a TCP connection. The keepalive detects
the failed transport and ssh exits. Mosh resumes a session over a new transport,
which is why interactive sessions use `nas`.

## Locked 1Password SSH agent

While 1Password is locked, its SSH agent still lists the keys. `ssh-add -l` and
the key list in `ssh -v` look healthy. Only the signature fails:

- An interactive `ssh` raises a 1Password authorization prompt that cannot
  complete while 1Password is locked. After about two minutes, 1Password logs
  `ssh authorization prompt timed out`.
- A background process gets an immediate refusal.
- `ssh` then reports
  `sign_and_send_pubkey: signing failed ... agent refused operation` or
  `... from agent: communication with agent failed`, and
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

## Post-quantum SSH keys

The full key inventory, registration locations, and deadlines are in
[ssh-keys.md](ssh-keys.md).

GitLab.com supports `ssh-mldsa44-ed25519` hybrid post-quantum user keys
([GitLab 19.7 release post](https://docs.gitlab.com/releases/19/gitlab-19-7-released/#post-quantum-ssh-keys)),
and macOS built-in OpenSSH (`10.6p1`) supports this key type.

On Work Macs, `gitlab.com` and `altssh.gitlab.com` authenticate with a local
`~/.ssh/id_gitlab_mldsa44_ed25519` key (`auth`-only on GitLab.com, expiring
`2027-06-30`). A conditional `Match` block in
`~/.config/dotfiles/gitlab/home/.ssh/config.d/gitlab_config` sets
`IdentityAgent none`, `IdentitiesOnly yes`, and `UseKeychain yes` when that key
file exists. The passphrase lives in the macOS login Keychain, so unattended
agent pushes work without 1Password prompts. Machines without that key file
fall back to the 1Password SSH Agent. Commit signing remains in 1Password.

The 1Password SSH Agent does not support `ssh-mldsa44-ed25519` yet, and
1Password targets Q1 2027 for rollout
([1Password Community reply](https://www.1password.community/developers-69/feature-request-post-quantum-ssh-key-support-ml-dsa-26388?postid=142088#post142088)).
Before `2027-06-30`, either renew the local key for unattended pushes or move
authentication back to 1Password if 1Password supports `ssh-mldsa44-ed25519`
and unattended pushes are no longer needed.
