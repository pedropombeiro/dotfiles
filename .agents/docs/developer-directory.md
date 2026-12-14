# Developer Directory

All cloned repositories live in the local clone root with a **go-style** path
layout:

```text
<clone-root>/<forge-host>/<owner>/<repo>
```

- macOS: `<clone-root>` is `~/Developer`.
- QTS NAS: `<clone-root>` is `~/opt` (see "QTS NAS" below).
- `<forge-host>` is the full remote host name (for example, `github.com` or
  `gitlab.com`), not a short name like `github`.

Use SSH URLs for clones and Git remotes (`origin` and `upstream`, for example
`git@github.com:pedropombeiro/models.dev.git`). SSH uses the machine's
configured keys and prevents interactive HTTPS credential prompts.

Clone repositories with `ghq get <ssh-url>` (installed with Homebrew on macOS
and with mise on the QTS NAS). `ghq` derives `<clone-root>/<forge-host>/<owner>/<repo>`
from the remote URL automatically:

```bash
ghq get git@github.com:pedropombeiro/models.dev.git
```

Git config sets `ghq.root` for each machine. The shared `~/.config/git/config`
sets `~/Developer` before its includes, and the NAS `config-specific` alternate
overrides it with `~/opt`. Read `ghq.root` with unscoped `git config --get`:
scoped reads like `--global` do not resolve includes and return the shared
`~/Developer` default.

## Examples

- `~/Developer/github.com/pedropombeiro/opencode-plugins` (macOS)
- `~/opt/github.com/pedropombeiro/king_smith` (QTS NAS)

## Forge conventions

- **github.com** - Personal and open-source projects.
- **gitlab.com** - Mix of personal projects and GitLab work repositories (work repos use org-level owners, not `pedropombeiro`).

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

Some untracked skill symlinks point into clones under `~/Developer`, so pulling
the clone updates those skills:

- `gitlab.com/gitlab-org/ai/skills`: shared `write-large-file`, plus work-only
  `glab-glql`, `gitlab-babysit-mr`, and `gitlab-pipeline-watch`.
- `gitlab.com/gitlab-org/orbit/knowledge-graph`: work-only `orbit`.
- `github.com/pinchtab/pinchtab`: shared `pinchtab`.

See [skill loading](opencode/README.md#skill-loading) for skill directory scopes,
tracked snapshots, and update commands.
