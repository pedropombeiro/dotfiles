#!/usr/bin/env sh

# Read-only yadm repository helpers that call git directly.
#
# In yadm 3.5, `yadm config local.*` reads and git passthrough commands such as
# `yadm ls-files` and `yadm diff` set CHANGES_POSSIBLE=1 and run a full auto-alt
# pass on exit. Query the bare repository directly with git instead.
#
# Upstream tracking:
# - https://github.com/yadm-dev/yadm/pull/535 skips auto-alt on read-only git
#   passthroughs (does not cover `yadm config local.*` reads).
# - https://github.com/yadm-dev/yadm/pull/538 skips recreating unchanged links.
#
# Sourced by sh, bash, and zsh scripts, so this stays POSIX: no `local`, no
# `[[ ]]`.

# shellcheck shell=sh

# Print the yadm bare repository path without triggering auto-alt.
# Reuses YADM_HOOK_REPO when invoked inside a yadm hook, or YADM_REPO_DIR when
# a caller caches the path across repeated queries.
yadm_repo_dir() {
  if [ -n "${YADM_HOOK_REPO:-}" ]; then
    printf '%s\n' "${YADM_HOOK_REPO}"
    return 0
  fi
  if [ -n "${YADM_REPO_DIR:-}" ]; then
    printf '%s\n' "${YADM_REPO_DIR}"
    return 0
  fi
  if command -v yadm >/dev/null 2>&1; then
    yadm introspect repo
  else
    printf '%s\n' "${XDG_DATA_HOME:-${HOME}/.local/share}/yadm/repo.git"
  fi
}

# Read a machine-local key from the yadm repository config (for example
# `local.class`) without triggering yadm's auto-alt pass.
yadm_local_config() {
  _YADM_GIT_REPO=$(yadm_repo_dir) || return 1
  git config --file "${_YADM_GIT_REPO}/config" --get "$1"
}

# Run a read-only git command against the yadm bare repository and work tree.
yadm_git() {
  _YADM_GIT_REPO=$(yadm_repo_dir) || return 1
  _YADM_GIT_WORK="${YADM_HOOK_WORK:-${HOME}}"
  git -C "${_YADM_GIT_WORK}" --git-dir="${_YADM_GIT_REPO}" --work-tree="${_YADM_GIT_WORK}" "$@"
}
