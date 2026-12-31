# Source Control Management

## YADM (Dotfiles)

Git commands on the `~` directory are managed through `yadm` instead of `git`.

- Use `yadm` commands instead of `git` for version control in the home directory
- For commands needing git context (e.g., `hk check`), prefix with `yadm enter`

### Key Commands

| Command                     | Purpose                                 |
| --------------------------- | --------------------------------------- |
| `yadm ls-files`             | List all tracked dotfiles (fast search) |
| `yadm grep <pattern>`       | Search content within tracked dotfiles  |
| `yadm status` / `yadm diff` | Check changes                           |
| `yadm enter <cmd>`          | Run commands needing git context        |

Branch and checkout operations need `yadm enter git`. `yadm checkout -b` and
`yadm branch` exit 0 but create no branch and do not move HEAD, so the next
`yadm commit` lands on the current branch. Create and switch with
`yadm enter git checkout -b <name>`, or create without switching with
`yadm enter git branch <name>`.

Do NOT use `--no-pager` with `git` or `yadm`. The pager does not activate in
non-interactive shells, so the flag is unnecessary and breaks yadm commands.

When running `git rebase --continue` or any git/yadm command that opens an
editor, prefix with `GIT_EDITOR=true` to prevent the editor from blocking
(the non-interactive shell will SIGTERM nvim, causing a timeout).

### Path and history queries

yadm sets `GIT_DIR` but not the working directory, so Git resolves relative pathspecs
and `ls-files`/`ls-tree` against the current directory prefix. From a subdirectory of
`~`, `yadm ls-files`, `yadm ls-tree`, and `git log -- <path>` return empty or partial
results with exit code 0. Empty output there means prefix filtering, not "no history".

Run path and history queries from `~`, or prefix paths with `:/` to match from the
repository root from any directory:

```sh
cd ~ && yadm ls-files
git log --oneline -- :/.agents/docs/ssh.md
```

`yadm enter` does not fix this: it exports `GIT_WORK_TREE`, but pathspecs still resolve
relative to the current directory.

### Alternate files

See [YADM Layout](yadm-layout.md#varying-a-file-between-machines) for alternate
conditions (`##class.*`, `##os.*`, `##distro.qts`, `##template`) and the rules
for editing, staging, and pruning `##` source files without committing generated
symlinks.

### Check and stage new files by path

`status.showUntrackedFiles=no` can hide new files from `yadm status`. On the NAS,
don't override it with a home-wide `yadm status --untracked-files=all` scan. The
scan can stall on caches and dependency trees and block `yadm add` by holding the
index lock.

From `~`, set `file_path` to the new file's exact home-relative path, including the
`##` suffix if it's an alternate. Check whether Git tracks or ignores it:

```sh
yadm ls-files --error-unmatch -- "$file_path"
yadm check-ignore -v -- "$file_path"
```

If the first command lists the path, it's already tracked. For an untracked path,
the second command shows the matching ignore rule if there is one. If the file
exists and neither check finds a match, stage it explicitly and review the staged
diff for that path:

```sh
yadm add -- "$file_path"
yadm diff --cached -- "$file_path"
```

If a scan is already running, wait for it to exit before retrying. Don't remove
the index lock while the scan still owns it.

### Commit identity

`~/.config/git/config` sets the default committer email `noreply@pedro.pombei.ro`, which is
verified on the GitHub account. Work-class machines override it to `ppombeiro@gitlab.com`
through `config-specific##class.Work,extension..gitconfig`, so commits made there (including
dotfiles commits pushed to GitHub) carry the GitLab identity. GitHub reports such commits as
`no_user` and a verified-signatures branch rule flags them, because that email is not linked
to the GitHub account. This split is deliberate: work commits keep the GitLab identity. When
a GitHub repo's branch rule requires verified commits, commit from a machine where the
personal identity applies, or verify `ppombeiro@gitlab.com` on GitHub first.

### Workflow

1. Use `yadm ls-files` to find relevant files quickly
2. Use `yadm grep` to search content instead of grep/ripgrep
3. Edit files preserving alternate file naming conventions
4. Check and stage new files by path using the procedure above
5. Validate with `mise run dotfiles:lint` (or `yadm enter hk check --all` from `$HOME`) before
   committing (hooks also run automatically via hk on `yadm commit`). See [hk](hk.md).
6. Commit with clear, descriptive messages. First verify the current branch with
   `yadm enter git branch --show-current`: the ~ checkout persists across sessions, and
   a leftover feature branch would silently receive the commit (agent-friction#287).
   If it is unrelated, cut the intended branch from master first.
7. Open the PR with `gh pr create --repo <owner>/<repo> --head <branch> --base <base>`.
   `gh` cannot auto-detect the branch in the yadm worktree at `~`, so pass both flags
   explicitly (agent-friction#278).

## Worktree output

- Pipe worktree creation output through `tail` (`git worktree add … 2>&1 | tail`) to keep checkout progress out of the
  conversation. Enable `pipefail` so a failed checkout is not hidden by the pipe.

## Trust mise configs in fresh worktrees

A fresh worktree starts with untrusted mise configs. Any hk step that calls mise then
fails with "Config files ... are not trusted". Dotfiles commit stages call mise, so the
first commit fails before any step output. Run `mise exec -- true` once inside the
worktree. Per `mise trust --help`, mise commands that run project code trust the active
config automatically when they cannot prompt.

## Detached rebases

`~/.config/git/config` sets `rebase.updateRefs = true` for stacked branches. Git
applies that setting to detached-`HEAD` rebases as well, and linked worktrees share
`refs/heads/*` with the main checkout.

When you replay commits on a detached `HEAD` without modifying existing local
branches, pass `--no-update-refs` to `git rebase`. That flag stays active across
`git rebase --continue`. If other worktrees depend on local branch tips, compare
`git for-each-ref --format='%(refname) %(objectname)' refs/heads/` before and after
the replay.

## Amending commits

- Amend an unreviewed local commit when needed to correct its contents or commit message.
- When a follow-up change corrects or completes an unpushed commit from the current task, amend it into that commit
  instead of adding a new one. If the commit isn't `HEAD`, use `git commit --fixup=<sha>`, then
  `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash <sha>~1`. Commit unrelated changes separately.
- Do not amend a commit after its merge request has undergone review; create a follow-up commit instead.

## Conventional Commits

Use **scoped conventional commits** to organize changes logically.
This improves clarity and makes history easier to navigate.

### Format

```text
<type>(<scope>): <subject>

<body>
```

### Rules

- **Type**: One of `feat`, `fix`, `docs`, `chore`, `refactor`, `test`, `style`, `perf`
- **Scope**: The area affected (e.g., `llm`, `mise`, `nvim`, `shell`, `hk`)
- **Subject**: Concise description of the change
- **Grouped commits**: Separate logical changes into distinct commits rather than combining unrelated changes
- **Body prose**: Follow `~/.agents/docs/writing-style.md`, especially the AI writing patterns to avoid

### Choosing a type and scope

If you are unsure which commit type to use, choose the most mechanical match:

- `docs` for docs, skills, prompts, agent instructions, and reference files
- `fix` for bug fixes or wrong behavior
- `feat` for net-new user-facing behavior or new automation/capability
- `refactor` for structural changes that do not change behavior
- `chore` for maintenance, renames, tooling, housekeeping, or config-only cleanup

Choose the narrowest stable repository or domain scope from the changed files.
Use `agents` for changes entirely about agent docs, skills, or instructions.

### Enforcement

Commit messages are validated by **commitlint** via the hk `commit-msg` hook
(see `.commitlintrc.json` for the allowed types and scopes, and `hk.pkl` for the
step). The hook runs automatically on `yadm commit`; to bypass in rare cases use
`--no-verify`.

### Examples

- `docs(claude): add path resolution edge case documentation`
- `chore(mise): add API key and token redactions`
- `feat(shell): add new zinit plugin configuration`
- `fix(nvim): resolve treesitter syntax highlighting issue`

### Grouping Strategy

When making multiple changes:

1. Group related files by scope and type
2. Create separate commits for different concerns (docs vs config vs features)
3. Use descriptive bodies for complex changes
4. Keep each commit focused and reviewable

## Submit Markdown through a forge CLI

Write the approved body to a temporary Markdown file with your editor or a file
tool. Pass the file to the CLI instead of embedding the body in a shell command.
Inline backticks can trigger shell command substitution, even inside a
double-quoted body if the shell tool drops the backslash escapes. This can erase
the text of a Markdown link while the CLI still reports success.

Set `body_file` to the file's path and `issue_url` to the full issue URL. For a
GitHub issue comment, use:

```sh
gh issue comment "$issue_url" --body-file "$body_file"
```

`gh issue close` doesn't support `--body-file`. To leave a closing comment, run
the command above first, then run `gh issue close "$issue_url"` only after the
comment succeeds. For GitHub API commands that accept a `body` field, use
`-F "body=@$body_file"` to read it from disk.

For a GitLab issue note, set `issue_iid` to the issue number and `repo_url` to the
full project URL. Redirect the file to standard input without `--message`.
`glab` can trim trailing whitespace from standard input:

```sh
glab issue note "$issue_iid" --repo "$repo_url" < "$body_file"
```

Use a separate shell call for each `glab` command that targets a different
project. When several commands share one shell call, the confidentiality guard
can associate an issue number with the wrong project. Keep the guard enabled
and pass the intended project explicitly in each call.

See [drafting and posting rules](writing-style.md#drafting-vs-posting) before
submitting. To test file handling, capture the CLI request on a local test server
and check its decoded body for the original backticks and link text. Don't post a
test comment.

## Creating Merge Requests (GitLab.com remotes)

When the remote points to `gitlab.com`, **always use `gpsup`** to push the branch and
create the MR. It automatically applies the current milestone, issue labels, and team
labels via GitLab push options; do not use `glab mr create` or manual push options.

For a branch named after an issue in another project, run
`zsh -ic 'GPSUP_SKIP_ISSUE_LABELS=1 gpsup'`. This skips the lookup of issue labels
in the push project and keeps the milestone and team defaults.

For a temporary remote branch used only by server-side tests, where no MR should be
created yet, use a direct `git push --set-upstream origin <branch>` instead of `gpsup`.

The `require-gpsup` OpenCode plugin blocks `git push -u`/`--set-upstream` only when the
target remote resolves to `gitlab.com`, or when the remote can't be resolved. Pushes to
other forges, such as GitHub, use a plain `git push --set-upstream origin <branch>`.

Run `gpsup` inline from the shell tool for both single pushes and batches. Set the
tool's working directory to the branch checkout and run:

```sh
zsh -ic 'gpsup'
```

Do not open a tmux pane for `gpsup`. The first inline call may prompt for Touch ID,
and later calls may reuse that approval. Approval reuse was verified with a
read-only GitLab lookup, not a full publish. Keep commit signing and push hooks enabled.

`gpsup` verifies the open MR in the target project and prints its URL. If the
push is already up to date and no matching MR exists, `gpsup` creates it through
the authenticated GitLab API without changing the branch. It uses GitLab's
default MR target for the source project unless you pass
`-o merge_request.target_project=GROUP/PROJECT`. Confirm the source and target
before approval, including when the branch was already pushed to a fork.

When using `glab mr create` outside this `gpsup` workflow, a push to the fork does not
mean the MR targets the fork. To open an MR within the fork, set both `--repo`
(target) and `--head` (source) to the fork's project path. Check both projects
before submission.

If GitLab prints an MR URL during the push, `gpsup` verifies that MR directly.
It makes at most two read-only attempts and never retries the push. If both
attempts fail, open the reported URL before pushing again. `gpsup` also warns
if it couldn't load the active milestone or issue labels, or if it verifies
that GitLab didn't apply requested metadata. Check the MR and add any missing
metadata there.

The API fallback preserves the title, description, draft status, labels,
milestone, assignees, squash, and source-branch removal options. If you don't
pass a title, it uses the tip commit's subject. The API fallback doesn't load
the project's MR description template. If verification fails or the
fallback can't preserve your options, `gpsup` exits nonzero. Check the target
project before retrying. Don't rewrite the branch to trigger MR creation.

After `gpsup` creates the MR, open it and **fill in the MR description** using the
project's default template (`.gitlab/merge_request_templates/`).

`gpsup -o ci.skip` skips branch pipelines, not merge request pipelines. To skip
the initial MR pipeline, create a draft and include `[skip ci]` in its title
before the first push. For example:

```sh
zsh -ic 'gpsup -o merge_request.draft -o merge_request.title="[skip ci] Add the change"'
```

Remove the marker when ready, then start a pipeline. Editing the title alone
does not start one. See [GitLab pipeline skip options](https://docs.gitlab.com/ci/pipelines/#for-merge-requests).

### Merge request type labels

Use `type::maintenance` for internal tooling changes, including fixes to that
tooling. Reserve `type::bug` for customer-visible product defects. A change that
corrects internal tooling behavior does not qualify as a product bug merely
because it fixes an error.

## Push Shortcuts

| Command | Equivalent                                | When to use                          |
| ------- | ----------------------------------------- | ------------------------------------ |
| `gpsup` | `git push --set-upstream origin <branch>` | First push / creating MR (see above) |
| `gpf`   | `git push --force-with-lease`             | Subsequent pushes to existing branch |

Both `gpsup` and `gpf` are **autoloaded zsh functions** (in
`~/.shellrc/zshrc.d/functions/`), loaded synchronously at shell init, so they are
reliably available under `run-in-tmux-pane`'s `zsh -ilc` invocation. Run them via
`run-in-tmux-pane`:

```bash
run-in-tmux-pane "cd <repo> && gpf"
```

Use `gpf` (not `gpsup`) when the branch already tracks a remote and you just need to
update it.

## Commit/Push Behavior

When committing/pushing code, first attempt without output (e.g., `git push > /dev/null 2>&1`) to minimize token usage.
Only display output if the operation fails and diagnostics are needed.

Redirect stdin from `/dev/null` when running `commit`, `push`, or `pull` with `git` or `yadm`,
for example `yadm commit -m "..." </dev/null`. Hooks and signing tools run inside these
commands, and the shell tool leaves stdin open. Without the redirect, a step that waits for
input hangs until the shell times out instead of failing.

### Shared trunks

Renovate and other machines push to the YADM `master` branch and to the `main` branch of plugin
repositories often, so the remote is frequently ahead.

1. Before committing on a shared trunk, run `pull --rebase --autostash`. Rebasing before the
   commit exists avoids re-signing it, which would prompt 1Password again.
1. Autostash does not restore the index: added files stay staged, but modifications to
   existing files come back unstaged. Re-check `yadm diff --cached --stat` and re-stage the
   missing files before you commit.
1. Review the incoming commits, then commit and push.
1. If the push is still rejected with `fetch first`, run `pull --rebase --autostash` once, review
   the incoming commits, and push again.

In the YADM repository, the `check-push` pre-push hook runs `~/.local/bin/git-check-upstream`
first. The hook fails fast and lists the incoming commits when the remote branch is ahead. See
[Pre-push check](hk.md#pre-push-check).

### Deleted remote PR/MR branches

When GitHub or GitLab auto-deletes a head branch after a merge, a plain `git push` on the old
local branch does not fail. Git sees a missing remote ref and silently creates a new remote
branch, stranding follow-up commits outside the merged PR or MR.

1. Before pushing a follow-up commit to a PR or MR branch after a wait or interruption, check
   the PR/MR state (`gh pr view --json state,mergedAt,url` or `glab mr view`) and confirm the
   remote branch still exists (`git ls-remote --heads origin <branch>`).
1. If the PR or MR merged (for example by squash merge), land the follow-up by cherry-picking
   onto the updated base branch or opening a new PR or MR instead of pushing to the old branch
   name.

`~/.config/git/config` registers `~/.local/bin/git-check-deleted-upstream` as a global
`pre-push` hook (`hook.check-deleted-upstream`, Git 2.54+). The hook rejects any push to a
missing remote branch when the local branch already tracks that remote ref (even after
`git fetch --prune`) or when a local `refs/remotes/<remote>/<branch>` ref exists. Bypass it
with `ALLOW_DELETED_UPSTREAM_PUSH=1` to recreate a deleted remote branch on purpose.

### 1Password SSH commit signing

`gpg.ssh.program` points to `~/.local/bin/op-ssh-sign-wrapper`, which wraps 1Password's `op-ssh-sign` to fail fast when
the macOS screen is locked or the agent is unavailable, and classifies signing failures from 1Password's log.

When commit signing fails:

1. Read the wrapper's diagnostic line to identify whether the Mac screen is locked, 1Password is locked, the Touch ID
   prompt timed out or was denied, or automated unlock is rate-limited for 15 seconds.
2. Skip retrying in `run-in-tmux-pane`. Both shells use the same 1Password SSH agent socket, so retrying immediately
   hits the same failure and can trigger 1Password's 15-second rate limit.
3. Keep commit signing enabled. Never pass `--no-gpg-sign` or `-c commit.gpgsign=false`.
4. Ask the user via the `question` tool to complete the specific unlock or approval step so Home Assistant sends a
   notification.
5. After the user confirms, retry `git commit`. Pass `--no-verify` if pre-commit hooks already succeeded on the exact
   staged tree.

### NAS commit signing

The NAS signs commits with the key file `~/.ssh/id_ecdsa384_signing`. The
`config-specific##class.NAS,extension..gitconfig` fragment sets `commit.gpgsign`,
`gpg.format = ssh`, the signing key, and the allowed-signers file.

The NAS fragment does not include the default fragment, and it sets no `gpg.ssh.program`. The
default fragment points the program at the macOS 1Password wrapper, which does not exist on the
NAS. Git calls the program even when `user.signingkey` names a key file, so every commit would
fail. With no program set, git signs the key file directly.

Keep the public key in two places: registered on GitHub as a signing key for the
`noreply@pedro.pombei.ro` identity, and listed in `~/.config/git/allowed-signers` for local
verification.

Public GitHub repos can require signed commits on a branch. dotfiles master does. An unsigned PR
commit then blocks `gh pr merge` with "the base branch policy prohibits the merge", even when CI
passes and the branch is up to date. The rule sits in the `required_signatures` field of
`gh api repos/<owner>/<repo>/branches/<branch>/protection`. The fields agents usually check
return null. Ask the user to merge, or use `--admin` only with the user's approval.

## Verifying git config values

`git config --get` and `git config --list` skip the values in `include.*` files when you scope
the command to one file: `--global`, `--system`, `--local`, or `--file`. The git-config man page
documents this default. An unscoped `git config --list` searches all config files and shows the
included values.

A failing `--get` does not prove a broken include chain. The global config on the NAS includes
`~/.config/git/config-specific`, and signed commits work while
`git config --global --get commit.gpgsign` exits 1.

Verify a scoped value in one of these ways:

1. Add `--includes` to the command: `git config --global --list --includes`, or
   `git config --global --get --includes commit.gpgsign`.
1. Run a ground-truth test: make a test commit and read `git log --format=%G?`, or run the
   command that consumes the value.
