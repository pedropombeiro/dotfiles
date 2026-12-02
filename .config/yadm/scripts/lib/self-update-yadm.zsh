#!/usr/bin/env zsh

# Keep a git-checkout yadm current with the latest upstream release tag.
# Package-manager installs (brew, apt, opkg) are owned by their update steps;
# hosts without a checkout skip at run time, so registration can be
# unconditional without making fixture selections host-dependent.

step_yadm() {
  local repo="${HOME}/.yadm-project"
  if [[ ! -d "${repo}/.git" ]]; then
    _update_note 'no yadm git checkout; skipping'
    return 0
  fi
  git -C "${repo}" fetch --tags --quiet || return 1
  # Capturing the whole tag list avoids the head -n 1 SIGPIPE race: with
  # pipefail set, git exiting on a broken pipe (141) fails the step silently.
  local latest=${"${(f)$(git -C "${repo}" tag --list --sort=-v:refname)}"[1]}
  if [[ -z "${latest}" ]]; then
    _update_warn 'no yadm release tags found'
    return 1
  fi
  local current
  current=$(git -C "${repo}" describe --tags --exact-match HEAD 2>/dev/null)
  if [[ "${current}" == "${latest}" ]]; then
    _update_note "yadm already at ${latest}"
    return 0
  fi
  git -C "${repo}" checkout --detach --quiet "${latest}" || return 1
  "${repo}/yadm" --version || return 1
  _update_note "yadm upgraded to ${latest}"
}
