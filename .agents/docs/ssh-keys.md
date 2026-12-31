# SSH key inventory

This document records the current SSH key registrations, the key files, and the
deadlines. Check it before you rotate a key or add a new consumer. Last
checked: 2026-12-31.

Related documents: [ssh.md](ssh.md) for SSH configuration behavior, and the
Container repo (`pedropombeiro/nas`): `.agents/docs/secrets-rotation.md` for
the rotation runbook, `.agents/docs/networking.md` for the post-quantum
cryptography posture.

## How the NAS resolves keys

- `/root/.ssh` is a symlink to `/etc/config/ssh`. This directory persists
  across reboots. QTS sshd reads `authorized_keys` from it for the root and
  admin users.
- The QNAP `ssh` binary offers default identities from `/root/.ssh`, whatever
  the invoking user's `HOME` is and whatever the target host is. It offers
  them to `git@github.com` too. See
  [agent-friction#352](https://github.com/pedropombeiro/agent-friction/issues/352).
- An explicit `IdentityFile` pin in `~/.ssh/config` is the only reliable way
  to make a non-default identity authoritative for a host.
- When a config block sets `IdentityFile`, this build drops the built-in
  default identity list. The explicit list becomes the complete list. During a
  key swap, pin both keys until the new one works, verified 2026-12-31.
- `/root` and `/root/.ssh` have looser permissions than the standard expects.
  See [agent-friction#353](https://github.com/pedropombeiro/agent-friction/issues/353).

## GitHub.com

### Personal account (pedropombeiro)

| Key | Type | Registration | Location | Consumer |
| --- | --- | --- | --- | --- |
| Password Manager SSH Key (`SHA256:hOSo3JT0UTXMiR7VyFpXKblL29MUUo5lLKOnJaOBtLE`) | RSA 4096 | auth + signing | 1Password SSH agent on the Mac | Mac git access and commit signing |
| GitHub CLI at work laptop | unknown | auth | work laptop | work-laptop CLI |
| NAS commit signing (`SHA256:qaGqe8r+i+BNqHHBbnet7EXNgBTY5awAZCilSt7VqA0`) | ECDSA P-384 | auth + signing | `/etc/config/ssh/id_ecdsa384_signing` | NAS git over SSH and root-context commit signing |

Notes:

- GitHub keeps signing and auth as separate registries. A key that does both
  jobs needs two entries.
- The RSA n23k key retired on 2026-12-31: qaGq replaced it as the NAS GitHub
  auth key, and the private half left `/etc/config/ssh`. Deleting its leftover
  GitHub registration is pending.

### Renovate bot account (Renovate-Bot-PedroPombeiro)

| Key | Type | Registration | Source | Consumer |
| --- | --- | --- | --- | --- |
| `2C5FA636804CBF47742A98CAC3FFE6FBB0770DCA` | Ed25519 (GPG) | GPG signing | 1Password vault item `renovate`, attachment `git_private_key`, synced to Container `.secrets/renovate_git_private_key` | Renovate container commit signing |

Notes:

- The self-signature expires in November 2027.
- Commits on `master` carry a GitHub web-flow signature. GitHub signs squash
  merges with its own key. A web-flow signature is not proof of the bot's
  signer. The Container runbook `secrets-rotation.md` documents the
  verification trap.

## NAS to UniFi devices

UDM Pro `authorized_keys`, four entries (checked 2026-12-31):

| Key | Type | Key file | Consumer |
| --- | --- | --- | --- |
| `SHA256:hOSo3JT0UTXMiR7VyFpXKblL29MUUo5lLKOnJaOBtLE` (comment: Manager) | RSA 4096 | 1Password SSH agent on the Mac | Mac to UDM |
| `SHA256:5QK9rzP3HnoGW/V+7q9pse0VxDx8xplBfIcnJAY3Gcg` | ECDSA P-384 | `/share/homes/admin/.ssh/id_ecdsa` | admin context and cron jobs. The `IdentityFile` pin covers hosts `unifi` and `gateway` |
| `SHA256:HApVDceKafIsY7SonRliP0FE6RRz9EaNhXsAVuACYxk` | ECDSA P-384 | `/etc/config/ssh/id_ecdsa_splash_wake` | splash-wake container |
| `SHA256:1ExZyfF7evo5WBliX1FAdaNPh/taWoPG1c+FgrZS2Ho` | ECDSA P-384 | `/etc/config/ssh/id_ecdsa_udm` | udm-pro repo tasks. The `-i` pin lives in `.mise/helpers.sh` |

The RSA n23k line left this file on 2026-12-31. Its private half left the NAS
the same day after the GitHub swap to qaGq.

## NAS host keys

`/etc/config/ssh/ssh_host_*` holds the host identity keys: DSA, RSA, ECDSA,
and Ed25519. They identify the NAS server. They do not grant user access. The
Container script `scripts/runlast.d/07-harden-ssh.sh` manages `sshd_config`.

## Work Macs and laptop

- The 1Password SSH agent serves interactive signing and Mac git auth. See
  [ssh.md](ssh.md).
- The GitLab ML-DSA key `~/.ssh/id_gitlab_mldsa44_ed25519` expires
  2027-06-30. See [ssh.md#post-quantum-ssh-keys](ssh.md#post-quantum-ssh-keys).
- The GitHub key "GitHub CLI at work laptop": we do not know its type from the
  NAS. Check it before the admin@nas rotation.

## Deadlines

| Date | Event | Impact |
| --- | --- | --- |
| 2027-06-30 | GitLab ML-DSA key expires | Renew the key, or move auth back to 1Password (ssh.md). |
| November 2027 | Renovate GPG Ed25519 self-signature expires | Rotate the bot signing key, or settle the scope question below first. |
| Before November 2027 | Open decision: deprecation scope | Does the Ed25519 disallowance also cover GPG signing registrations? The answer shapes the bot rotation and the admin@nas replacement. |
| 2027-12-31 | NIST statement of 2026-12-30: Ed25519 and P-256 disallowed after this date | Ed25519 auth and signing registrations need a compliant type before it. |
| 2028-12-31 | RSA and P-384 acceptable only until this date | hOSo (RSA 4096) and all current ECDSA P-384 keys need a post-quantum replacement before it. |
| blocked | PQ auth keys need OpenSSH 10.6 | The NAS runs 10.4p1 and the UDM runs 10.0p2. The Mac runs 10.6p1. GitHub.com supports hybrid PQ key exchange today (`sntrup761x25519-sha512`, `mlkem768x25519-sha256`). GitHub ML-DSA auth has no announced date. |

No compliant long-term SSH auth type exists for GitHub yet. An ECDSA P-384
replacement for admin@nas defers the deadline to 2028-12-31.

## Open rotations

1. Delete the leftover GitHub registration for the retired n23k key.
2. Check the work-laptop key type. It no longer gates a rotation; it informs
   the post-2028 planning.
3. Renovate bot signing: decide after the scope answer.
4. hOSo (RSA 4096): compliant until 2028-12-31. No action now.

Keep this document current: update the tables in the same change that rotates
a key, and update the "Last checked" date after a full check.
