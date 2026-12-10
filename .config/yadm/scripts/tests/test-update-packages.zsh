#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit
source "${0:A:h:h}/lib/update-packages.zsh"
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/update-packages-test.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
fail() { print -ru2 -- "FAIL: $*"; exit 1; }
_ui_snapshot_dir=$sandbox
_ui_managers=(fixture unavailable)
_ui_upgraded=() _ui_installed=() _ui_removed=()
_ui_versions_fixture() { print -r -- "$fixture_versions"; }
_ui_versions_unavailable() { print partial; return 1; }
fixture_versions=$'changed\t1\nremoved\t2\nunchanged\t3'
_ui_snapshot before
fixture_versions=$'changed\t4\ninstalled\t5\nunchanged\t3'
_ui_snapshot after
[[ ! -f "$sandbox/before/unavailable" && ! -f "$sandbox/after/unavailable" ]] || fail 'partial listing retained'
_ui_diff fixture
[[ $_ui_upgraded[1] == $'fixture\tchanged\t1 → 4' ]] || fail 'upgrade comparison'
[[ $_ui_installed[1] == $'fixture\tinstalled\t5' ]] || fail 'install comparison'
[[ $_ui_removed[1] == $'fixture\tremoved\t2' ]] || fail 'removal comparison'
rm "$sandbox/after/fixture"
_ui_diff fixture
[[ ${#_ui_removed} == 1 ]] || fail 'missing listing created false removals'
_ui_skill_lockfile=$sandbox/skill-lock.json
_ui_versions_skills > /dev/null 2>&1 && fail 'missing skill lock file listed'
print -r -- '{"skills":{"beta":{"skillFolderHash":"0123456789abcdef"},"alpha":{"skillFolderHash":"fedcba9876543210"}}}' > "$_ui_skill_lockfile"
[[ $(_ui_versions_skills) == $'beta\t0123456\nalpha\tfedcba9' ]] || fail 'skill lock file listing'
commit() {
  git -C "$1" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m "$2"
  git -C "$1" rev-parse --short=7 HEAD
}
repo() { git init -q "$1" && commit "$1" initial; }
_ui_zinit_dir=$sandbox/zinit
_ui_versions_zinit > /dev/null 2>&1 && fail 'missing zinit directory listed'
zinit_sha=$(repo "$_ui_zinit_dir/zinit.git")
plugin_old=$(repo "$_ui_zinit_dir/plugins/owner---repo")
mkdir -p "$_ui_zinit_dir/plugins/_local---zinit"
[[ $(_ui_versions_zinit) == "zinit"$'\t'"$zinit_sha"$'\n'"owner/repo"$'\t'"$plugin_old" ]] ||
  fail 'zinit checkout listing'
commit "$_ui_zinit_dir/plugins/owner---repo" second > /dev/null
plugin_new=$(commit "$_ui_zinit_dir/plugins/owner---repo" third)
[[ $(_ui_detail_zinit owner/repo "$plugin_old" "$plugin_new") == ' (2 commits)' ]] || fail 'zinit commit count'
[[ $(_ui_detail_zinit owner/repo "$plugin_new" "$plugin_old") == ' (rolled back)' ]] || fail 'zinit rollback'
[[ $(_ui_repo_name "$HOME/Developer/gitlab.com/gitlab-org/ai/skills") == gitlab-org/ai/skills ]] ||
  fail 'forge checkout name'
[[ $(_ui_repo_name "$HOME/.config/dotfiles/gitlab") == '~/.config/dotfiles/gitlab' ]] || fail 'home checkout name'
_update_repos=()
_ui_versions_repos > /dev/null 2>&1 && fail 'empty repository list listed'
repo_old=$(repo "$sandbox/repos/tool")
_update_repos=("$sandbox/repos/tool" "$sandbox/repos/missing")
[[ $(_ui_versions_repos) == "$sandbox/repos/tool"$'\t'"$repo_old" ]] || fail 'repository listing'
repo_new=$(commit "$sandbox/repos/tool" second)
[[ $(_ui_detail_repos "$sandbox/repos/tool" "$repo_old" "$repo_new") == ' (1 commit)' ]] ||
  fail 'repository commit count'
_ui_yazi_packages=$sandbox/package.toml
_ui_versions_yazi > /dev/null 2>&1 && fail 'missing yazi package file listed'
cat > "$_ui_yazi_packages" <<'TOML'
[[plugin.deps]]
use = "yazi-rs/plugins:git"
rev = "1ef5fe0"
hash = "347cc6b190eb0c2fd60513cc7ae37412"

[[flavor.deps]]
use = "bennyyip/gruvbox-dark"
rev = "71b03f6"
TOML
[[ $(_ui_versions_yazi) == $'yazi-rs/plugins:git\t1ef5fe0\nbennyyip/gruvbox-dark\t71b03f6' ]] ||
  fail 'yazi package listing'
mkdir -p "$sandbox/bin"
cat > "$sandbox/bin/mise" <<'SCRIPT'
#!/bin/sh
printf '%s\n' \
  'eza                 https://github.com/mise-plugins/mise-eza.git                    HEAD 636e59a' \
  'gcloud              https://github.com/mise-plugins/mise-gcloud.git                 HEAD 963aaa6'
SCRIPT
chmod +x "$sandbox/bin/mise"
(
  path=("$sandbox/bin" $path)
  [[ $(_ui_versions_mise-plugins) == $'eza\t636e59a\ngcloud\t963aaa6' ]]
) || fail 'mise plugin listing'
_ui_tmux_plugins=$sandbox/tmux-plugins
_ui_versions_tmux > /dev/null 2>&1 && fail 'missing tmux plugin directory listed'
tmux_old=$(repo "$_ui_tmux_plugins/tpm")
mkdir -p "$_ui_tmux_plugins/not-a-checkout"
[[ $(_ui_versions_tmux) == "tpm"$'\t'"$tmux_old" ]] || fail 'tmux plugin listing'
tmux_new=$(commit "$_ui_tmux_plugins/tpm" second)
[[ $(_ui_detail_tmux tpm "$tmux_old" "$tmux_new") == ' (1 commit)' ]] || fail 'tmux plugin commit count'
cat > "$sandbox/bin/opencode" <<'SCRIPT'
#!/bin/sh
case "$*" in
  'service status')
    [ "${FAKE_SERVICE_RUNNING:-yes}" = yes ]
    exit $?
    ;;
  'plugin check'|'plugin check --standalone')
    printf '%s\n' "$*" > "$FAKE_CALL_LOG"
    if [ "${FAKE_CHECK_FAIL:-no}" = yes ]; then
      printf 'Server\n  broken 1.0.0 (current)\n'
      exit 1
    fi
    cat "$FAKE_CHECK_OUTPUT"
    exit 0
    ;;
  *)
    exit 99
    ;;
esac
SCRIPT
chmod +x "$sandbox/bin/opencode"
mkdir -p "$sandbox/empty-bin"
(
  path=("$sandbox/empty-bin")
  _ui_versions_opencode-plugins > /dev/null 2>&1 && exit 1
  exit 0
) || fail 'missing opencode binary listed'
(
  path=("$sandbox/bin" $path)
  export FAKE_CALL_LOG=$sandbox/opencode-call.log
  export FAKE_CHECK_OUTPUT=$sandbox/opencode-check.txt
  cat > "$FAKE_CHECK_OUTPUT" <<'CHECK'
Server
  plannotator 0.29.21 (current)
  opencode-session-finder 1.5.0 (update available)
  opencode-cache-coach 0.9.0 (current)
GUI
  @acme/gui-plugin@latest 2.0.0 (current)
TUI
  opencode-terminal-progress@latest 1.2.0 (update available)
  opencode-cache-coach@latest 0.9.0 (current)
  @acme/bare-scope 3.1.0 (current)
  uninstalled-plugin@latest (check failed)
CHECK
  expected=$'plannotator\t0.29.21\nopencode-session-finder\t1.5.0\nopencode-cache-coach\t0.9.0\n@acme/gui-plugin\t2.0.0\nopencode-terminal-progress\t1.2.0\n@acme/bare-scope\t3.1.0'
  [[ $(_ui_versions_opencode-plugins) == "$expected" ]] || exit 1
  [[ $(<"$FAKE_CALL_LOG") == 'plugin check' ]] || exit 2
  FAKE_SERVICE_RUNNING=no _ui_versions_opencode-plugins > /dev/null || exit 3
  [[ $(<"$FAKE_CALL_LOG") == 'plugin check --standalone' ]] || exit 4
  if FAKE_CHECK_FAIL=yes _ui_versions_opencode-plugins > /dev/null 2>&1; then
    exit 5
  fi
) || fail 'opencode plugin check listing'
print 'PASS: package snapshots, version comparisons, failed listings, skill hashes, git checkouts, yazi packages, mise plugins, tmux plugins, and opencode plugins'
