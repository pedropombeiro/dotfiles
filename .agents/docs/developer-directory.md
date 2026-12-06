# Developer Directory

All cloned repositories live under the local clone root following a **go-style** path
convention:

Use SSH URLs for clones and Git remotes, including both `origin` and `upstream`
(for example, `git@github.com:pedropombeiro/models.dev.git`). SSH uses the
machine's configured keys and avoids interactive HTTPS credential prompts.

```text
<clone-root>/<forge-host>/<owner>/<repo>
```

- macOS: `<clone-root>` is `~/Developer`.
- QTS NAS: `<clone-root>` is `~/opt`; see "QTS NAS" below.

The path is derived identically from the remote URL on both platforms — check this
document before cloning anywhere.

On the QTS NAS, the mise-managed `ghq` tool derives this layout from the remote
URL. `ghq.root` is set per machine in git config: the shared
`~/.config/git/config` declares the `~/Developer` default before its includes,
and the NAS `config-specific` alternate overrides it with `~/opt`. Read
`ghq.root` with unscoped `git config --get`: scoped reads such as `--global`
do not resolve includes and return the shared `~/Developer` default.

## Examples

- `~/Developer/github.com/pedropombeiro/opencode-plugins` (macOS)
- `~/opt/github.com/pedropombeiro/king_smith` (QTS NAS)

## Forge conventions

- **github.com** — Personal and open-source projects.
- **gitlab.com** — Mix of personal projects and GitLab work repositories (work repos use org-level owners, not `pedropombeiro`).

## Finding a repo

To locate a cloned project, construct the path from the remote URL:

```text
https://github.com/pedropombeiro/opencode-plugins
→ ~/Developer/github.com/pedropombeiro/opencode-plugins (macOS)
```

If the exact owner is unknown, list candidates:

```bash
ls ~/Developer/github.com/  # macOS
ls ~/opt/github.com/        # QTS NAS
```

## QTS NAS

The NAS clone root is `~/opt` (the machine's home opt directory, **not** `/opt`,
which is the Entware package root). Clones use the same go-style nesting as macOS:

```text
~/opt/<forge-host>/<owner>/<repo>
```

Examples: `~/opt/github.com/pedropombeiro/qnapexporter`.

Loose entries at the `~/opt` root (e.g. `bin`, `virtualenvs`) are local software,
not clones: nested paths are repo clones, flat paths are not. The skill symlinks
described below are a macOS arrangement and are not present there.

## Global agent skills

Some skills link into clones here. Updating the clone updates those skills.
Shared skills live in `~/.agents/skills`; work-only skills live in
`~/.agents/skills.work` and load only through the Work configuration.

- `gitlab.com/gitlab-org/ai/skills`: shared `write-large-file`, plus work-only
  `glab-glql`, `gitlab-babysit-mr`, and `gitlab-pipeline-watch`.
- `gitlab.com/gitlab-org/orbit/knowledge-graph`: work-only `orbit`.
- `github.com/pinchtab/pinchtab`: shared `pinchtab`.

Upstream repository links are generally untracked. Locally maintained skills,
including the generic `handoff`, and installer-managed snapshots are tracked by
YADM. See [skill loading](opencode.md#skill-loading) for setup and updates.
