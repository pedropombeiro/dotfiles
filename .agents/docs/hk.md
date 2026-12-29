# hk

Git hooks and code quality checks for the yadm dotfiles repo.

## Agent skills

Use the hk release's `hk-configure` and `hk-debug` skills for general setup and
diagnosis. Use the local `hk-yadm` skill alongside them for dotfiles work.
The bundled skills were reviewed at hk v2.1.0 and linked manually through mise.
See [Packslip skills policy](mise.md#completions-and-skills-policy) for updates.

## Configuration

**Main config**: `~/hk.pkl` (requires hk v2.5.0+)

hk is installed globally via `hk install --global`, using Git 2.54+ config-based hooks. It runs as a
silent no-op in repos without an `hk.pkl`.

The "git hooks" step of `mise run dotfiles:update` (`.config/yadm/scripts/updates.d/170-git-hooks.zsh`)
configures the dotfiles hooks in the yadm repository's config (`~/.local/share/yadm/repo.git/config`)
and is safe to rerun:

- When the global hk hooks are absent, as on the NAS (`distro.qts`), it registers the hk
  `pre-commit` and `commit-msg` hooks in the yadm repository's config. The NAS infrastructure
  repository registers its own hk hooks, so global hooks would run hk twice there.
- It registers the `check-push` pre-push hook described below and removes the old `check-all` hook.
- It moves a leftover `pre-commit` framework hook script aside to `pre-commit.pre-commit-framework.bak`.

Use `git config --file` to edit the yadm repository's config by hand. `yadm enter` passes its
arguments through `zsh -c`, which breaks the quoting of hook commands.

### Pre-push check

The `check-push` hook runs `hk run pre-push --from-hook`. hk reads the ref updates from Git's
standard input and selects files changed in the outgoing commits. Unrelated unstaged files do not
block the push. CI still runs `hk check --all` against the committed repository to catch effects
of formatter or linter configuration changes on otherwise unchanged files.

The hook is registered in the yadm repository's config, not globally. Its wrapper forwards Git's
remote arguments and standard input to hk. The function changes to the work tree
before running hk. Git runs `pre-push` in the directory `yadm push` was run from, and hk loads the
nearest `hk.pkl` above that directory. Pushing from another hk repository, such as `/share/Container`,
would otherwise apply that repository's config to `$HOME`. Without the dotfiles excludes and
`HK_STASH_UNTRACKED=false`, hk can scan over a million files. The name avoids the `hk-` prefix that
`hk install` manages. The command adds `standardrb` to `HK_SKIP_STEPS` when it is not installed, as on
the NAS. Checks read the selected files from the working tree, so uncommitted edits to those files
can still affect the result. Bypass it with `HK=0 yadm push`.

Before hk runs, the wrapper passes the same ref lines to `~/.local/bin/git-check-upstream`. The
script fails when a remote branch has commits that the local branch lacks, lists those commits when
they are available locally, and suggests `pull --rebase --autostash`. This rejects the push before
the slower hk checks run. Bypass it with `SKIP_UPSTREAM_CHECK=1` for an intended force push.
`HK=0` doesn't skip it.

After changing a formatter or linter config, such as `.editorconfig`, `.markdownlint.jsonc`, or a
step's options in `hk.pkl`, run `yadm enter hk check --all` before committing. Commit hooks only
check staged files, so they cannot see files that the new config reformats.

### yadm-specific settings

Two settings in `hk.pkl` are needed to make hk work cleanly in the yadm context
(`GIT_WORK_TREE=$HOME`):

- **`env { ["HK_STASH_UNTRACKED"] = "false" }`** - prevents hk from running
  `git status --untracked-files=all` which would scan the entire home directory (~45s).
  See [jdx/hk#860](https://github.com/jdx/hk/discussions/860).
- **`stash = "none"`** on the pre-commit hook avoids a recursive hook invocation.
  `hk install --global` registers a hook on every git operation, so the internal `git stash push`
  hk runs during pre-commit would re-trigger hk and cause an infinite loop. Downside: if you have
  unstaged changes, auto-fixers may modify them alongside staged content.
  Other hooks, including `fix`, default to no stashing in hk v2.

  The pre-commit hook also re-stages the working-tree copy of each staged file,
  so partial staging doesn't survive: `git add -p` hunks or a blob written with
  `update-index --cacheinfo` get replaced by the whole file. To split one file
  across commits, write each intermediate version to the working tree before
  committing it, then restore the final file.

## Running Hooks Manually

In hk v2, `hk fix` and `mise run dotfiles:fix` leave fixes unstaged for review.
Use `yadm enter hk fix --stage` to stage fixes. Only `pre-commit` auto-stages by default.

```bash
# Run all checks (all files). Always from $HOME, see below.
HK_SKIP_STEPS=standardrb yadm enter hk check --all

# Run all fixers (all files)
yadm enter hk fix --all

# Via mise tasks: they run in $HOME from any directory and skip standardrb
# when it is not installed, as on the NAS.
mise run dotfiles:lint
mise run dotfiles:fix

# Dry-run: see what would run and why
yadm enter hk check --plan

# From another directory, pass --cd so hk loads ~/hk.pkl
yadm enter hk --cd "$HOME" check --plan
```

On a machine without `standardrb`, such as the NAS, `hk check --all` fails in that step. Skip it, as
the pre-push wrapper does: `HK_SKIP_STEPS=standardrb yadm enter hk check --all`. That passes on the NAS
(checked 2026-11-29). The run is slow, so start it in the background. The step only matches `*.rb` files, so commit
hooks rarely reach it.

Run it from `$HOME` (the yadm worktree). `mise run dotfiles:lint` and `mise run dotfiles:fix` do
that from any directory: the tasks `cd` to `$HOME` themselves, and mise also runs global tasks
under `~/.config/mise/tasks` in their config root, which is `$HOME`.

`yadm enter` wraps `git` to target the yadm repo, but hk loads the config nearest to the current
directory. Run it from another repository's directory and hk applies that repository's `hk.pkl` to
the yadm file set. The other config lacks `HK_STASH_UNTRACKED=false`, so hk runs
`git status --untracked-files=all` over all of `$HOME`: the run on 2026-12-06 listed 2,521,409
files and took over 30 minutes. It also lacks the dotfiles excludes, so dependency caches such as
`.bun` enter the file set. The other repository's steps then fail on files that no dotfiles change
touches. The same run failed in `ruff format` on `.bun/install/cache/**` and on skill scripts
owned by other work. If a `hk check` run reports steps that the dotfiles config does not define,
such as `ruff`, rerun it from `$HOME` before you debug the failures.

hk selects its config before it changes to `GIT_WORK_TREE`. The process then runs in `$HOME`, but
with the other repository's config, so its working directory does not show the problem. On
2026-12-09, `yadm enter hk check --plan` run from `/share/CACHEDEV1_DATA/Container` grew to 4 GB
RSS over the 3.3M files in `$HOME` on the NAS.

The `~/.config/yadm/hooks/pre_enter` hook stops `yadm enter hk ...` before it starts when hk would
load a config other than the one in `$HOME`, or no config. The hook follows hk's own search order
(`hk.local.pkl`, `.config/hk.local.pkl`, `hk.pkl`, `.config/hk.pkl`, from the current directory
up). It allows the command when `--cd` or `HK_FILE` selects the directory or file explicitly.
Bypass it with `YADM_HK_GUARD=0`. The `check-push` hook and the `dotfiles:lint` and
`dotfiles:fix` tasks change to `$HOME` themselves, so the guard does not affect them.

## Configured Steps

Do not mirror the step list here, because it drifts from `hk.pkl`. List the live plan with
`yadm enter hk check --plan`, which also shows which steps matched files.

`commitlint` is the one step not in that plan: it lives under the `commit-msg` hook, not
`fast_steps`.

## CI Integration

The `hk-check` job in `.github/workflows/ci.yml` runs `hk check --all` via `jdx/mise-action`,
with `MISE_ENV=ci` selecting the CI tool set. Steps skipped in CI through `HK_SKIP_STEPS`:

- `standardrb`: requires Ruby gems not in CI
- `renovate-config-validator`: requires npm:renovate

`no-yadm-alt-symlinks` and `no-duplicated-yadm-alts` are no-ops outside a yadm work tree,
so the `yadm-render` job runs the alternate checks against a real one.

The separate `luacheck` job lints `.config/nvim/**/*.lua` since hk's global exclude
hides `.config/` from scanning.

## Bypassing Hooks

```bash
HK=0 yadm commit -m "wip"              # skip all hk hooks
HK_SKIP_STEPS=typos yadm commit -m ""  # skip a specific step
```

## Debugging

```bash
yadm enter hk check -v              # verbose output
yadm enter hk check --plan         # show what would run
yadm enter hk check --step stylua  # single step
```

## Adding New Steps

Edit `~/hk.pkl`. Add to the `fast_steps` mapping - it is shared across `pre-commit`, `pre-push`, `fix`, and
`check` hooks. Run `yadm enter hk validate` to verify syntax.

Wrap the `check` command of a check-only custom step in `readOnly(...)` when it doesn't write
files. hk then takes read locks for it in fix hooks, so it can run in parallel with other read-only
checks. Confirm with `yadm enter hk fix --all --plan --json`, which reports each step's effect.

## New code ships with linting

New code in a repo ships with the language's linter wired into the repo's
check system, in the same change that adds the code:

- Add a check step for the new files' glob, with `check` and, where the
  tool supports it, `fix`. In repos that use hk, this is an `hk.pkl`
  step. Run the linter at package or project scope when it needs
  whole-package type information.
- Pin the tool and its toolchain, and add it to the CI lint job, so CI
  runs the same step.
- Add a linter config that matches the codebase's existing style, not
  the linter's defaults. Review the first findings: fix them, or
  document the deliberate exclusions.

## Version Management

hk version is pinned in `~/.config/mise/conf.d/global.toml`.
The Pkl schema pin in `~/hk.pkl` (the `amends` and `import` URLs and
`min_hk_version`) is independent of the binary version. Bump it only when the
task requires an upgrade or a newer schema feature. `min_hk_version` is a
floor, so a newer binary evaluates an older schema fine.

`mise install` can reuse an older cached installation for `latest`,
including in CI.

Check current version: `hk --version`

After upgrading, run `yadm enter hk validate`. hk v2 uses its built-in Pkl
evaluator and does not require the standalone `pkl` CLI.

## Caveats

### Memory and time depend on the config that hk loads

With `~/hk.pkl`, `HK_STASH_UNTRACKED=false` makes hk run
`git status --untracked-files=no`. `hk check --plan` then reads only the modified tracked files,
and `hk check --all --plan` reads the 322 tracked files after the excludes. Both finish in
seconds. A config without that setting makes hk list every untracked file in `$HOME`. That
happens when hk loads another repository's `hk.pkl` from the calling directory (see
[Running Hooks Manually](#running-hooks-manually)). The `pre_enter` guard blocks that case.
`hk validate` reports the path of the config it loaded, so check it when a run is slow.

### Steps follow symlinks out of the repo and can write to the target

Several steps walk the **filesystem**, not the git index, so a symlink pointing outside
`$HOME` pulls the target's files into scope. Being untracked is not protection.

For fixer steps this is destructive: they write to a repo you did not intend to touch, and
the edit lands silently because the file is untracked (`yadm status` stays clean).

Mitigation: exclude the symlinked path per step, scoped as narrowly as possible so sibling
files keep coverage.

```pkl
["typos"] = (Builtins.typos) {
    exclude = binary_excludes + List(".agents/skills.work/orbit/*")
}
```

Prefer a path scoped to the symlink itself over a broad glob like
`.agents/skills/*/scripts/*`, which would also silence genuinely local files.

Do not broadly exclude `.agents/skills/*` from steps that operate on files supplied by
hk. Locally maintained skills should receive normal formatting and validation. Most
externally maintained skills are untracked symlinks and are absent from the staged/index
file list, but some imported skills are tracked copies, such as `opencode-refine`; add
narrow path exclusions for those. Tools that independently walk the filesystem still need
narrow exclusions for imported symlinks.

**When adding a symlink to a repo outside `$HOME`**, run `hk check --all`, then check
`git status` _in the target repo_ (not just `yadm status`) to confirm no fixer wrote to it.

### Typos flags French and Swiss proper nouns

typos-cli has no French dictionary, so it flags valid French words and Swiss
place names as misspellings, and inline exclusions do not work in Markdown. The
established fix is `[default.extend-words]` in `~/_typos.toml`, which whitelists
the words for every repository under `$HOME`; the `Bulle` entry follows this
pattern. typos loads config from the cwd and its parent directories, so a
repo-level `typos.toml` works too: the hk typos step runs
`typos --force-exclude`, so config excludes apply to the staged files it
passes ([agent-friction#299](https://github.com/pedropombeiro/agent-friction/issues/299)).

### Global hook PATH issue

`hk install --global` writes hook commands to `~/.gitconfig` that call `hk` by name. Since hk
is managed by mise (not in a system PATH like `/opt/homebrew/bin`), any git invocation from a
subshell that doesn't load mise shims (e.g. Homebrew tap updates, IDE git operations) will fail
with `hk: command not found` and abort the git operation.

To fix this, the hook commands are patched to silently no-op when `hk` is not found:

```bash
# Instead of the default:
test "${HK:-1}" = "0" || hk run <event> --from-hook

# We use:
{ [ "${HK:-1}" = "0" ] || ! command -v hk >/dev/null 2>&1 ; } || hk run <event> --from-hook
```

Keep the commands free of a trailing `"$@"`: git's config-hook runner appends the hook arguments
itself, so a trailing `"$@"` doubles them (hk wrote that form until
[jdx/hk PR #1065](https://github.com/jdx/hk/pull/1065), 2026-07;
[issue #2171](https://github.com/jdx/hk/issues/2171)). On a plain commit hk then reads the commit
message file path as `{{sha}}`, which made the Container repo's amend-guard refuse every commit
(agent-friction #330). Verified 2026-12-29 on git 2.98.0: without the trailing `"$@"` hk receives
each argument once.

**If you ever re-run `hk install --global`**, the unpatched commands (no PATH guard) will be
reinstalled. Re-apply the patch with:

```bash
for event in commit-msg post-checkout post-commit post-merge post-rewrite pre-commit pre-push pre-rebase prepare-commit-msg; do
  git config --global "hook.hk-${event}.command" \
    "{ [ \"\${HK:-1}\" = \"0\" ] || ! command -v hk >/dev/null 2>&1 ; } || hk run ${event} --from-hook"
done
```
