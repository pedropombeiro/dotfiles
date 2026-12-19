# YADM Repository Layout

Rules for where files go in the dotfiles repository and how they vary between
machines. For yadm commands and commit conventions, see [SCM](scm.md).

## Scope

The repository holds configuration for tools used on more than one machine, and
the scripts that install and maintain it. Keep projects in their own
repositories and link their entry points from
`~/.config/yadm/scripts/relink-dotfiles.zsh`. For example, that script links the
`pedropombeiro/gopro-graphics` scripts into `~/.local/bin` when the repository
exists under `~/Developer`.

Every file at the repository root lands in `$HOME`. Keep only files that tools
require at the root, such as `LICENSE`, `hk.pkl`, and linter configs. Put
repository documentation in `.github/`.

## Machine identity

Every machine sets exactly one class with `yadm config local.class CLASS`.
`000-ensure-machine-class.sh` aborts bootstrap unless the class is `Personal`,
`Work`, or `NAS`.

| Condition      | Use for                                                       |
| -------------- | ------------------------------------------------------------- |
| `class.<NAME>` | What the machine is for: services, hosts, identities, aliases |
| `os.<NAME>`    | Differences between macOS and Linux                           |
| `distro.qts`   | QTS platform limits: old glibc, Entware paths, QNAP tools     |

Don't use `distro.qts` as a stand-in for the NAS role. If a file would still apply after the
NAS role moved to another operating system, match it on `class.NAS`.

Don't give a machine more than one class. When several alternates match, yadm
prefers the one with more conditions, then the higher-weighted condition, and
`class` outweighs `distro` and `os`. An extra class makes that choice hard to
predict. For example, `class.Personal` would beat `distro.qts` on the NAS.

## Varying a file between machines

Choose the first approach that fits:

1. **Base file with an include.** Keep shared content in one tracked file and
   include a small per-machine alternate. Use this approach when the tool
   supports includes, for example `~/.config/git/config` including
   `config-specific`, which yadm links to the matching
   `config-specific##class.*` alternate, or a script that sources
   `scripts/lib/check-helpers.zsh`.
1. **Conditions inside a single file.** When the file is code, branch at
   runtime. For example, `mason-tool-installer.lua` checks `vim.g.distro` and
   `vim.g.yadm_class`.
1. **Template.** Use `##template` to insert a value, such as
   `core/class.lua##template`, or to add conditional sections when the tool
   has no include feature, such as `opencode/opencode.json##template`.
1. **Full-copy alternates.** Use separate alternates for small files, and for
   files that the owning tool writes to.
1. **Separate directories per machine.** Use them only for content that a script
   syncs from elsewhere, such as `~/.agents/skills.work/`.

Don't template a file that its tool writes to. A full-copy alternate is a
symlink, so writes through the link land in the tracked file and appear in
`yadm diff`. A template renders a plain file, so the tool's writes stay
untracked and yadm overwrites them on the next `yadm alt`.

The default template processor is a small awk program, not a full template
engine. It supports only these constructs:

- Whole-line condition blocks: `{% if yadm.class == "NAS" %}`, `{% else %}`,
  and `{% endif %}`. Each block keyword must be alone on its line. The
  condition compares one `env.*` or `yadm.*` variable with a quoted string,
  using `==` or `!=`. A `yadm.class` condition matches when the machine's
  class list contains the quoted string.
- Variable substitution: `{{ env.NAME }}` and `{{ yadm.VAR }}`, where `VAR`
  is `class`, `classes`, `os`, `hostname`, `user`, `distro`, `distro_family`,
  `arch`, `source`, or `filename`.
- File inclusion: `{% include "partials/base.json" %}`. The path is relative
  to the template's directory.

There is no `{% set %}`, no expressions, and no `{%- -%}` whitespace control.
The processor does not fail on unsupported syntax; it copies the raw markers
into the rendered file, so the output usually fails to parse. The CI `yadm
alt` checks report this as "leftover template markers". For full Jinja2,
install j2cli and name the file `##template.j2cli`.

OpenCode's server config is an explicit managed-file exception: edit
`opencode.json##template` and render it with `yadm alt`. Its config-writing actions
are not the source of truth. Copy any shell-setting or `mcp add --global` changes
into the template before rendering again. See
[Managed server configuration](opencode/README.md#managed-server-configuration).

Some tools save by writing a temporary file and renaming it over the original,
which replaces the symlink instead of writing through it. Neither approach
works for those files. Keep the tool's file untracked and put the tracked
settings in a file that the tool reads in addition, as
[OpenCode's terminal config](opencode/README.md#terminal-config) does with
`cli.base.json`.

### Editing and staging alternate files

Alternates are not additive: yadm links only the best match, so each variant
must be self-contained. Ordinary tracked files without alternates need no suffix.

YADM creates a symlink for each alternate (for example, `foo.sh` ->
`foo.sh##os.Darwin`). **Never commit these symlinks**; commit only the files
with `##` suffixes. `yadm alt` only processes tracked files, so after creating
an alternate, run `yadm add <file>` and then `yadm alt` to activate its symlink.

1. Use `yadm mv` or `yadm add` on the `##`-suffixed source files, not on the
   links or rendered files that yadm generates from them.
1. Check with `yadm status` that no generated link or rendered file is staged.
1. If one is staged, unstage it with `yadm reset HEAD <path>`.

yadm doesn't remove a link after the last alternate for that name is renamed or
deleted. The `post_alt` hook runs `prune-dangling-alt-links.zsh`, which deletes
broken symlinks whose target name contains `##`, only in directories that hold
tracked files. Run it with `--dry-run` to preview.

## Script libraries

Put reusable sourced helpers in `~/.config/yadm/scripts/lib/`, including output
helpers, update UI functions, approval functions, and shared data lists. Keep
workflow entry points and standalone maintenance commands at the top level.
Libraries must preserve the caller's `YADM_SCRIPTS` as the scripts root, not the
`lib/` directory. Resolve sibling helpers relative to the library file when
possible, and preserve each library's shell compatibility.

Don't run `yadm config local.*` or read-only `yadm` Git passthrough commands
(for example, `yadm ls-files`, `yadm diff`, or `yadm fetch`) from hooks,
bootstrap scripts, update steps, or loops. In yadm 3.5, those commands set
`CHANGES_POSSIBLE=1` and run a full `auto_alt` pass on exit, which adds seconds
to each command. Source `~/.config/yadm/scripts/lib/yadm-git.sh` and use
`yadm_local_config` or `yadm_git`. In yadm hooks, those helpers use
`YADM_HOOK_REPO` and don't run `yadm` again. In other scripts, cache the repo
path one time with `YADM_REPO_DIR=$(yadm_repo_dir)`. Upstream
[yadm-dev/yadm#535](https://github.com/yadm-dev/yadm/pull/535) addresses
read-only Git passthroughs (not `yadm config local.*` reads), and
[yadm-dev/yadm#538](https://github.com/yadm-dev/yadm/pull/538) skips unchanged
symlinks in `alt()`. Keep the helper until a released yadm fixes both paths.

## Update workflows

`mise run dotfiles:update` calls the ordinary executable `scripts/update.zsh`.
The entry point loads direct `updates.d/*.zsh` entries in filename order and
ignores `##` source files. YADM selects platform and role alternates. Work
modules require both `os.Darwin` and `class.Work`, preserving the previous
macOS-only workflow. QTS package updates use `os.Linux,distro.qts` because they
depend on Entware and QNAP paths.

`005-yadm.zsh` upgrades a git-checkout yadm (see
[Manual steps](bootstrap.md#manual-steps)) to the latest upstream release tag.
It is unconditional because the condition that matters is the install
mechanism, which yadm alternate conditions cannot express: the helper's
run-time guard skips hosts whose yadm is package-managed, and the fixture
expectations stay host-independent. The `yadm` step runs before every `010-*`
module so `relink-dotfiles.zsh` relinks alternates under the upgraded yadm.

Modules define functions and register steps with
`_update_register [--interactive] "label" function_name`. They must not run
updates at source time. Functions must exist before registration, and each
registered function must have a unique name across the selected modules.
Use `_update_use_sudo` to request credentials before execution and
`_update_watch manager...` to declare package snapshots. Manager declarations
are deduplicated in registration order. The `skills` manager compares
`skillFolderHash` values in `~/.agents/.skill-lock.json`, so the summary lists
skills that `npx skills update` changed. Use `_update_watch_repos dir...` for
git checkouts that a step pulls, such as repositories that provide linked
skills and the yadm checkout in `~/.yadm-project`.

The runner validates every selected module before loading it, then calculates
the progress total from registered steps. Empty discovery, invalid entries,
syntax errors, and registration failures abort before live steps start. An
individually missing module or alternate link is not detected while others
remain. Registration-only fixture tests cover the expected machine selections.

Step functions run in the main shell with `ERR_RETURN` and no stdin. The runner
uses `scripts/lib/update-ui.zsh` to show one spinner line per step, prints
captured output only when a step fails, ends with the package versions that
changed, and writes full output to
`~/.local/state/dotfiles-update/<timestamp>.log`.

- Use `return`, never `exit`, keep shell-option changes local, and add `|| true`
  for commands whose non-zero status is expected.
- Code from other projects sourced into the shell, such as zinit, breaks under
  `ERR_RETURN`. Run it with `setopt local_options no_err_return` and check its
  results explicitly.
- `ERR_RETURN` also applies inside glob `e` qualifiers: the first failing test
  ends the step and reports success. Filter in a loop instead, with the test in
  an `||` list. `zselect -t` exits 1 on timeout, so write
  `zselect -t <n> || true` when using it as a sleep.
- Pass non-interactive flags such as `--yes` or `-y`; steps have no stdin.
- Shared state persists between steps, including Homebrew's running-app snapshot
  for download approval. Failures stop the affected step, not the workflow.
  `_update_warn` (shown under the step and in the final summary) and
  `_update_note` (appended to the step's result line) surface details; plain
  output goes to the log only. `UPDATE_FAILURE_FILE` carries explicit
  diagnostics from child scripts. The final status is nonzero if any step fails.
- To add a package manager to the change summary, define an
  `_ui_versions_<name>` function that prints `name<TAB>version` lines and
  declare it with `_update_watch`. An optional `_ui_detail_<name>` function
  receives the name and the old and new versions, and appends its output to that
  package's row under "Upgraded" (the `nvim` source uses it to add the number of
  commits a plugin moved).

On macOS, the interactive `approve downloads` step follows the Homebrew step.
It checks only casks installed or upgraded in that run, using Homebrew's artifact
targets rather than mise shims. CLI tools run with `--version` and a 120-second
timeout. Apps that need Gatekeeper approval open in the background and quit
gracefully after starting. Apps running before the Homebrew step, or already
running when checked, stay open; an existing app process can defer approval
until its next restart. Failures produce warnings without failing the update.
The mise tools step does not approve casks or remove quarantine attributes.

Preserve ordering when adding modules. The yadm checkout upgrade (005) runs
first so dependent maintenance relinks under the upgraded yadm. Package updates
precede dependent maintenance, Zinit precedes bytecode compilation, Work
repositories precede GDK configuration, and Brew dump runs last. Keep related
private helpers with their owning module. Shared helpers belong in `lib/`:
`update-runner.zsh` handles registration and orchestration, `update-ui.zsh`
handles step output and lifecycle, `update-packages.zsh` handles version
comparisons, `self-update-yadm.zsh` defines the shared yadm checkout upgrade
step, and `startup-benchmark.zsh` handles benchmark history and reporting.

Make new modules executable, stage alternate sources with `yadm add`, and run
`yadm alt` to activate selected links. Never stage generated links. Run
`zsh -df ~/.config/yadm/scripts/tests/test-update-runner.zsh`.
The fixture tests cover order, shared state, interactive
steps, failures, cleanup, and NAS `PROGRESS_OFFSET` and `PROGRESS_RANGE` support.
CI runs all `scripts/tests/test-*.zsh` suites without executing live updates.

### Run regression tests

Run the same suite runner locally and in CI:

```sh
zsh -df ~/.config/yadm/scripts/tests/run-tests.zsh
```

Suites require Zsh, YADM, Git, jq, rsync, and Python 3 for the existing benchmark
tests. The runner itself uses only Zsh. It executes `test-*.zsh`
files in filename order, continues after failures, and exits nonzero if any suite
fails or no suites are found. CI has a 10-minute job timeout. Run an individual
suite directly with `zsh -df path/to/test-name.zsh`.

A suite that lacks a platform dependency skips itself: it prints lines starting
with `SKIP:`, exits 0, and the runner counts it as skipped while still failing
on real failures. The NAS does not run ruby, so `test-git-helpers` skips there,
and `test-raycast-import` skips because `shasum` is unavailable. The runner
captures each suite's output and prints it when the suite exits.

Keep shell-semantic tests in Zsh. For isolated command fixtures, source
`scripts/tests/lib/test-helpers.zsh`, resolve production paths, then call
`test_sandbox dependency...` and install `trap test_cleanup EXIT` at suite scope.
The helper creates a temporary home, working directory, XDG directories, and tool
path. It clears inherited Git and mise overrides and resolves dependencies
without mise shims, which otherwise consult host configuration after `HOME`
changes. `test_require_non_shim` skips the suite when a dependency is
unavailable off the shim path. `test_stub` installs executable fixture
commands. `test_expect_status`
captures command output and reports status mismatches, and `test_assert_equal`
shows unified diffs. Machine-selection tests mirror production filenames and
assert properties, so adding a module needs no fixture update. Change their
`require` and `forbid` lines when you rename a module they name.

## Health checks

`mise run dotfiles:checkhealth` calls `~/.config/yadm/scripts/run-checks.zsh`.
The runner executes direct `*.zsh` children of `scripts/checks.d/` in filename
order, each in its own process. It continues after failures and exits nonzero
if any check fails. An empty discovery result, broken links, and non-executable
entries are errors. An individually absent module or selected alternate link
isn't detected when other checks exist.

Add shared checks as ordinary executable files. For platform or role checks,
use YADM alternates such as `010-tmux-local-network.zsh##os.Darwin` or
`100-desktop.zsh##os.Darwin,class.Work`. The runner discovers the selected
symlinks and ignores `##` source files. Give independent checks distinct
basenames because YADM selects only one alternate per basename. Stage new
alternates and run `yadm alt` to activate them.

Checks can source `scripts/lib/check-helpers.zsh` for output helpers and the
`any_failed` accumulator. Exit with that status after running all checks in
the module. Warnings alone don't set it. `print_failure` preserves
`UPDATE_FAILURE_FILE` reporting without marking repaired issues as failures.
Runtime guards still handle optional tools, running services, and repository
availability. Keep related checks together when they share state or ordering.

Detect a daemonized process with `ps -axo pid=,ppid=,comm=` filtering. Do not
use pgrep for it. macOS pgrep can omit daemonized processes that reparented
to launchd from its process list.

The full pgrep list, `pgrep -l .`, omits the Bun-compiled OpenCode service,
although `ps` reports it with ppid 1. See the orphan detection in
`checks.d/030-wakatime.zsh`. When a pgrep-based check matches nothing, check
with `ps -axo pid=,ppid=,comm= | grep <name>` before you decide that the
process is not running.

Run `zsh ~/.config/yadm/scripts/tests/test-run-checks.zsh` to test discovery and
failure handling with isolated fixtures, without running live health checks.

The agent doc link check in `checks.d/040-agent-doc-links.zsh` accepts YADM
alternates as link targets. An alternate renders the file it names on the
machines its condition applies to, so a doc that links to
`notes.md##class.Work` stays valid on machines where that alternate isn't
rendered. A link with no matching file or alternate is still reported.

`scripts/tests/` holds regression tests with fixtures and mocks. They don't run
as part of health checks. `scripts/validators/` holds CI and hook validators.
Health checks can call a validator when the same validation is useful at runtime,
as `checks.d/060-alt-duplication.zsh` does. Update workflows can call individual
health checks directly, including the telemetry check's `--fix` mode.

### Add a health check

1. Choose the owner and directory. Put shared machine and tool checks in the
   dotfiles repository's `scripts/checks.d/`. Put NAS infrastructure and service
   checks in the [NAS repository](https://github.com/pedropombeiro/nas), following
   its local agent instructions. Put fixture and mock tests in `scripts/tests/`
   and CI or hook validators in `scripts/validators/`.
1. Choose a numbered, descriptive basename in the existing filename order.
   Use an ordinary `.zsh` file for shared checks or a YADM alternate for machine
   restrictions. Follow the [machine identity rules](#machine-identity): use
   `os` for platform differences, `class` for roles, and `distro.qts` for QTS
   limitations. Checks that must both run need distinct basenames.
1. Follow the module contract. A typical Zsh module starts with:

   ```zsh
   #!/usr/bin/env zsh

   set -o pipefail
   source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"
   ```

   Keep related checks and required state in the same module. Shell variables,
   functions, options, and directory changes don't carry over between modules.
   Guard optional dependencies and make any repair actions explicit. Use
   `print_warn` for nonfatal warnings. For a failure, call `print_failure` and
   set `any_failed=1`. The helper records diagnostics in `UPDATE_FAILURE_FILE`
   when supplied, but doesn't set the failure status. Finish the module with
   `exit "$any_failed"` so later successes don't hide earlier failures.
1. Make the source file executable with `chmod +x`. Stage new alternate sources
   with `yadm add`, then run `yadm alt` to activate the applicable links and
   regenerate their ignore entries. Never stage generated alternate links.
1. The machine-selection tests in `scripts/tests/test-run-checks.zsh` copy
   production filenames and fail when a module never runs on a tested
   identity, so a new module needs no selection-list update. Change their
   `require` and `forbid` lines when you rename a module they name. Add
   focused fixtures for the module's behavior, including failures, optional
   dependencies, and repairs where applicable. Keep tests isolated from live
   services and hardware.
1. Run `zsh -n` on the source file. Execute
   `zsh ~/.config/yadm/scripts/tests/test-run-checks.zsh` and the affected
   regression tests. Run `HK_SKIP_STEPS=standardrb yadm enter hk check --all` from `$HOME` before
committing, but don't
   rely on it alone: hk's global `.config` exclusion omits these
   scripts. Don't run live checks that launch applications, restart services,
   or change hardware state without explicit approval.

### NAS integration

The NAS health-check runner calls
`~/.config/yadm/scripts/run-checks.zsh` once and includes its exit status in the
overall result. Keep this public entry point stable. NAS callers shouldn't
depend on individual dotfiles module filenames, and the dotfiles runner
mustn't invoke the NAS runner. This one-way dependency prevents duplicate
checks and recursive execution. Follow the NAS repository's own guide for its
Bash module contract.

## Duplication check

`~/.config/yadm/scripts/validators/check-alt-duplication.zsh` fails when two non-template
alternates of the same file share more than 50 non-blank lines. It runs from
the hk `pre-commit` hook and from `checks.d/060-alt-duplication.zsh`.

The script lists files that keep full copies because their tools write to
them:

- `.Brewfile`, written by `mise run brew:dump`
- The iTerm2 preferences `.plist`
- `.config/pgcli/config`, where pgcli saves `\ns` named queries

Add a file to that list only for the same reason. OpenCode's
`OPENCODE_CONFIG*` variables reach only `--standalone` sessions, so they can't
layer the global config.

## Third-party content

Prefer an application's built-in theme when it provides the requested color
scheme. Map the shared theme identifier to the native theme name instead of
copying or generating a palette. Download an upstream theme or maintain a local
adapter only when built-in support is missing. Check the installed version's
support before choosing an integration.

Fetch upstream files instead of tracking copies, and pin the version so
Renovate proposes updates. For example, the QTS `grc-rs:sync` mise task
downloads a pinned grc release, and Renovate reads the pin from its
`# renovate: datasource=... depName=...` comment.

Skills installed by `npx skills` are the exception: they stay tracked alongside
`~/.agents/.skill-lock.json` so upstream changes show up in `yadm diff`. Always
install them with `-g`; see [skill loading](opencode/README.md#skill-loading).

## Public repository

The repository is public on GitHub. Track a Work file only if its content would
be acceptable in GitLab's public handbook. gitleaks catches credentials, but it
doesn't catch internal host names, Teleport or bastion hosts, staging and
production database names, internal-only projects, or private document links.
Review Work-class changes for these by hand before committing.

Put internal Work files under `home/` in the private `gitlab-dotfiles`
checkout. See [GDK dotfiles sync](gdk-dotfiles.md#private-files-for-home).

## Secrets

Never commit secrets, encrypted or not. Store them in 1Password and read them at
runtime or during bootstrap. gitleaks runs in the hk hooks and CI.
