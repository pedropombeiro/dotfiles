# Agent Instructions

This file contains core instructions applicable to most tasks. For specialized topics, see the linked documents below.

## Specialized Topics

- [Shell](~/.agents/docs/shell.md) - Zsh configuration, zinit plugins, functions
- [SSH](~/.agents/docs/ssh.md) - Remote access needs the user's agreement; persistent NAS sessions after macOS sleep
- [Bootstrap](~/.agents/docs/bootstrap.md) - YADM bootstrap scripts for system setup
- [Health checks](~/.agents/docs/yadm-layout.md#add-a-health-check) - Check ownership, modules, machine selection, and tests
- [Tmux](~/.agents/docs/tmux.md) - Configuration structure, plugins, and shell integration
- [Yazi](~/.agents/docs/yazi.md) - Package URL resolution (`ya pkg`), source audits, and update checks
- [OpenCode](~/.agents/docs/opencode/README.md) - Policy overrides and runtime behaviors
- [Paperless-ngx](~/.agents/docs/paperless-ngx.md) - Archive holds official PDFs only; no screenshots
- [Architecture Decisions](~/.agents/docs/adr/) - ADRs for key tool choices

## Remote Machines

Never run commands or copy files on another machine over SSH (`ssh`, `scp`,
`rsync`) without the user's prior agreement. Read-only remote commands count as
well: reading a file, checking a service status, or pulling a repository on that
host. Ask first, name the host and the commands, and wait for the answer.
Agreement covers the machine and the task it was given for. Local Git commands
using SSH remotes (`git`/`yadm` `push`, `pull`, `fetch`) are exempt. See
[SSH](~/.agents/docs/ssh.md).

## Dotfiles (YADM)

**Always use `yadm` instead of `git`** when working with files in:

- `~/.config/`
- `~/.shellrc/`
- `~/.agents/docs/`
- `~/.claude/`
- Any dotfiles in `~` (the home directory is not a git repo)

Search tracked dotfiles with `yadm ls-files` and `yadm grep` to avoid traversing
unrelated home-directory files. Use filesystem searches when untracked or ignored
files matter.

Before adding, moving, or adding per-machine variants of tracked files, read
[YADM Layout](~/.agents/docs/yadm-layout.md) for the class, distro, and
alternate-file rules.

## Externally installed skills

Treat skills installed by `npx skills` as vendored upstream snapshots. Track the
skill directories and `.agents/.skill-lock.json` with YADM so updates appear in
`yadm diff`, but keep `npx skills` as the update mechanism. Never reformat or
hand-edit these files, and confirm ownership before treating an untracked skill
as locally authored.

## Path Resolution Edge Case

Resolve symlinks before comparing repository paths (for example, with `readlink -f`)
so a different spelling of `$HOME` is still recognized as the YADM work tree.
