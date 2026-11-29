#!/usr/bin/env zsh

# Exercise library loading without live operations.
emulate -LR zsh
setopt err_exit

scripts=${0:A:h:h}
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/lib-helpers-test.XXXXXXXX")
sandbox=${sandbox:A}
trap 'rm -rf -- "$sandbox"' EXIT
root="$sandbox/home/.config/yadm/scripts"
mkdir -p "$root/lib"
cp "$scripts/lib/"{colors.sh,iterm2.sh,check-helpers.zsh,update-ui.zsh,update-packages.zsh,wait-for.sh} "$root/lib/"

bash -c 'source "$1/lib/wait-for.sh"; declare -F wait_for >/dev/null' _ "$root"
zsh -f -c '
  source "$1/lib/check-helpers.zsh"
  [[ $YADM_SCRIPTS == "$1" && $any_failed == 0 && -n $GREEN ]] || exit 1
' _ "$root"
zsh -f -c '
  YADM_SCRIPTS=$1
  source "$1/lib/update-ui.zsh"
  [[ $YADM_SCRIPTS == "$1" ]] || exit 1
  (( $+functions[_update_init] ))
' _ "$root"
print 'PASS: library dependencies and scripts-root resolution'
