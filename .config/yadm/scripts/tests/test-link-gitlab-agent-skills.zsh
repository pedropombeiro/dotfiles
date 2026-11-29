#!/usr/bin/env zsh

# Isolated fixture for link-gitlab-agent-skills.py: verifies inherited GIT_DIR
# (as exported by yadm hooks) and prunable/missing worktrees do not break linking.
set -eu
scripts=${0:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox python3
trap test_cleanup EXIT
sandbox=$TEST_SANDBOX

source_repo="$HOME/Developer/gitlab.com/pedropombeiro/gitlab-agent-skills"
for skill in issue-state mr-pipeline second-brain-context; do
  mkdir -p "$source_repo/skills/$skill"
  print -r -- "# $skill" > "$source_repo/skills/$skill/SKILL.md"
done
mkdir -p "$source_repo/skills/mr-pipeline/scripts"
for cmd in wait_for_mr_merge run_mr_pipeline; do
  print -r -- '#!/usr/bin/env sh' > "$source_repo/skills/mr-pipeline/scripts/$cmd"
  chmod +x "$source_repo/skills/mr-pipeline/scripts/$cmd"
done

export GDK_ROOT="$sandbox/gdk"
main_checkout="$GDK_ROOT/gitlab"
live_worktree="$GDK_ROOT/gitlab-live"
stale_worktree="$sandbox/stale-gitlab-wt"
mkdir -p "$main_checkout"
git -C "$main_checkout" init -q -b master
git -C "$main_checkout" config user.email test@example.com
git -C "$main_checkout" config user.name Test
print -r -- 'hello' > "$main_checkout/README.md"
git -C "$main_checkout" add README.md
git -C "$main_checkout" commit -q -m 'init'
git -C "$main_checkout" worktree add -q --detach "$live_worktree"
git -C "$main_checkout" worktree add -q --detach "$stale_worktree"
rm -rf -- "$stale_worktree"

# Simulate an outer yadm repository with its own stale worktree exported via GIT_DIR.
outer_repo="$sandbox/outer-yadm.git"
outer_stale="$sandbox/outer-stale-wt"
git init -q --bare "$outer_repo"
outer_seed="$sandbox/outer-seed"
mkdir -p "$outer_seed"
git -C "$outer_seed" init -q -b master
git -C "$outer_seed" config user.email test@example.com
git -C "$outer_seed" config user.name Test
print -r -- 'dotfile' > "$outer_seed/file"
git -C "$outer_seed" add file
git -C "$outer_seed" commit -q -m 'init'
git -C "$outer_seed" push -q "$outer_repo" master
git --git-dir="$outer_repo" worktree add -q --detach "$outer_stale" master
rm -rf -- "$outer_stale"

test_expect_status 'links GDK worktrees despite inherited GIT_DIR and prunable worktrees' 0 \
  env GIT_DIR="$outer_repo" GIT_WORK_TREE="$HOME" \
  python3 "$scripts/link-gitlab-agent-skills.py"

for wt in "$main_checkout" "$live_worktree"; do
  for skill in issue-state mr-pipeline second-brain-context; do
    target="$wt/.opencode/skills/$skill"
    [[ -L $target ]] || test_fail "missing skill symlink: $target"
    [[ ${target:A} == "${source_repo}/skills/${skill}" ]] || test_fail "wrong skill symlink target: $target -> ${target:A}"
  done
  exclude=$(git -C "$wt" rev-parse --path-format=absolute --git-path info/exclude)
  grep -qFx '/.opencode/skills/issue-state' "$exclude" || test_fail "missing exclude entry in $exclude"
done

[[ ! -e "$outer_repo/.opencode" ]] || test_fail 'outer GIT_DIR repository was polluted with .opencode'
if [[ -f "$outer_repo/info/exclude" ]] && grep -q 'issue-state' "$outer_repo/info/exclude"; then
  test_fail 'outer GIT_DIR info/exclude was polluted'
fi

for cmd in wait_for_mr_merge run_mr_pipeline; do
  target="$HOME/.local/bin/$cmd"
  [[ -L $target ]] || test_fail "missing command symlink: $target"
done

# Also verify explicit --worktree ignores inherited GIT_DIR.
explicit_wt="$GDK_ROOT/gitlab-explicit"
git -C "$main_checkout" worktree add -q --detach "$explicit_wt"
test_expect_status 'links explicit --worktree despite inherited GIT_DIR' 0 \
  env GIT_DIR="$outer_repo" GIT_WORK_TREE="$HOME" \
  python3 "$scripts/link-gitlab-agent-skills.py" --worktree "$explicit_wt"
[[ -L "$explicit_wt/.opencode/skills/mr-pipeline" ]] || test_fail 'explicit --worktree not linked'
[[ ! -e "$outer_repo/.opencode" ]] || test_fail 'outer GIT_DIR polluted by --worktree'

print 'PASS: link-gitlab-agent-skills ignores inherited GIT_DIR and prunable worktrees'
