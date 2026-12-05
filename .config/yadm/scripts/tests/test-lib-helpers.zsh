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
cp "$scripts/lib/"{colors.sh,iterm2.sh,check-helpers.zsh,update-ui.zsh,update-packages.zsh,wait-for.sh,yadm-git.sh} "$root/lib/"

bash -c 'source "$1/lib/wait-for.sh"; declare -F wait_for >/dev/null' _ "$root"
sh -c '
  set -eu
  YADM_SCRIPTS=$1
  . "$1/lib/yadm-git.sh"
  [ "$YADM_SCRIPTS" = "$1" ]
  HOME="$2/home"
  mkdir -p "$HOME"
  git -C "$HOME" init -q
  git -C "$HOME" config local.class Personal
  printf "hi\n" > "$HOME/tracked.txt"
  git -C "$HOME" add tracked.txt
  YADM_HOOK_REPO="$HOME/.git"
  YADM_HOOK_WORK="$HOME"
  export YADM_HOOK_REPO YADM_HOOK_WORK HOME
  [ "$(yadm_repo_dir)" = "$HOME/.git" ]
  [ "$(yadm_local_config local.class)" = "Personal" ]
  [ "$(yadm_git ls-files)" = "tracked.txt" ]
' _ "$root" "$sandbox"
bash -c '
  set -eu
  YADM_SCRIPTS=$1
  source "$1/lib/yadm-git.sh"
  [[ $YADM_SCRIPTS == "$1" ]]
  YADM_REPO_DIR="$2/home/.git"
  HOME="$2/home"
  [[ $(yadm_local_config local.class) == Personal ]]
' _ "$root" "$sandbox"
zsh -f -c '
  set -eu
  YADM_SCRIPTS=$1
  source "$1/lib/yadm-git.sh"
  [[ $YADM_SCRIPTS == "$1" ]]
  YADM_HOOK_REPO="$2/home/.git"
  HOME="$2/home"
  [[ $(yadm_local_config local.class) == Personal ]]
  [[ $(yadm_git ls-files) == tracked.txt ]]
' _ "$root" "$sandbox"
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
