#!/usr/bin/env zsh

set -o pipefail
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"

# init.lua requires pack-managed plugins at startup, and yazi aborts with a Lua
# error when package.toml declares a package that is not deployed under
# plugins/ or flavors/. updates.d/160-yazi.zsh repairs them with `ya pkg upgrade`.

function check_yazi_packages() {
  local toml="$HOME/.config/yazi/package.toml"
  print_op_stay "Checking declared yazi packages are deployed"

  if [[ ! -f "$toml" ]]; then
    print_ok "no package.toml; skipping"
    return
  fi

  local line kind name dir
  local -a declared=() missing=()
  while IFS= read -r line; do
    case "$line" in
      '[[plugin.deps]]'*) kind="plugins" ;;
      '[[flavor.deps]]'*) kind="flavors" ;;
      use\ =\ \"*)
        name="${line#*\"}"
        name="${name%%\"*}"
        name="${name##*:}"
        name="${name##*/}"
        declared+=("$kind/$name.yazi")
        dir="$HOME/.config/yazi/$kind/$name.yazi"
        if [[ ! -d "$dir" ]]; then
          missing+=("$kind/$name.yazi")
        fi
        ;;
    esac
  done < "$toml"

  if (( ${#declared[@]} == 0 )); then
    echo
    print_warn "No 'use =' packages found in $toml; check the parsing"
    return
  fi

  if (( ${#missing[@]} )); then
    echo
    print_failure "Missing yazi packages: ${missing[*]}. Run: ya pkg install"
    any_failed=1
  else
    print_ok "${#declared[@]} packages present"
  fi
}

check_yazi_packages
exit "$any_failed"
