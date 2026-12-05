#!/usr/bin/env zsh

set -o pipefail
setopt EXTENDED_GLOB
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"

# STE enforcement applies through instructions even without the linter, so a
# missing `ste` warns instead of failing. An installed binary must run.
function check_ste_linter() {
  print_op_stay "Checking the STE linter (ste)"

  if ! command -v ste >/dev/null 2>&1; then
    print_warn "ste is not installed; run: mise run dotfiles:ste"
    return
  fi

  if ! ste version >/dev/null 2>&1; then
    print_failure "ste exists but does not run"
    return
  fi

  local version="${STE_LINTER_VERSION:-}"
  if [[ -n "$version" ]] && ! ste version 2>/dev/null | grep -q "${version#v}"; then
    print_warn "ste is not at the pinned version ${version}; run: mise run dotfiles:ste"
    return
  fi

  print_ok
}

check_ste_linter
exit "$any_failed"
