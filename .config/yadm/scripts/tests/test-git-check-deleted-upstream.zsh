#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
repo_root=${scripts:h:h:h}
hook_script="$repo_root/.local/bin/git-check-deleted-upstream"
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox git
trap test_cleanup EXIT

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR ALLOW_DELETED_UPSTREAM_PUSH

remote="$TEST_SANDBOX/remote.git"
work="$TEST_SANDBOX/work"

git init --bare --initial-branch=master --quiet "$remote"
git clone --quiet "$remote" "$work"
git -C "$work" config user.name 'Test User'
git -C "$work" config user.email 'test@example.com'
git -C "$work" config commit.gpgsign false
git -C "$work" config push.default simple
git -C "$work" config push.autoSetupRemote true
hook_event=$(git config --file "$repo_root/.config/git/config" --get hook.check-deleted-upstream.event)
[[ "$hook_event" == "pre-push" ]] || test_fail "expected hook.check-deleted-upstream.event=pre-push, got '$hook_event'"
hook_cmd=$(git config --file "$repo_root/.config/git/config" --get hook.check-deleted-upstream.command)
git -C "$work" config hook.check-deleted-upstream.event "$hook_event"
git -C "$work" config hook.check-deleted-upstream.command "$hook_cmd"
mkdir -p "$TEST_SANDBOX/home/.local/bin"
ln -s "$hook_script" "$TEST_SANDBOX/home/.local/bin/git-check-deleted-upstream"
export HOME="$TEST_SANDBOX/home"

# Git 2.54+ runs config-based hooks natively. On older Git (such as ubuntu-latest
# CI), wire the exact same command into .git/hooks/pre-push so every push scenario
# still exercises the real hook script and configured command string.
if ! git -C "$work" hook list pre-push 2>/dev/null | grep -qx 'check-deleted-upstream'; then
  printf '#!/bin/sh\nexec %s "$@"\n' "$hook_cmd" > "$work/.git/hooks/pre-push"
  chmod +x "$work/.git/hooks/pre-push"
fi

# Seed master on remote.
print -r -- 'initial' > "$work/README.md"
git -C "$work" add README.md
git -C "$work" commit --quiet -m 'chore: initial commit'
test_expect_status 'initial push of master succeeds' 0 git -C "$work" push origin master

# 1. First push of a brand-new branch with push.autoSetupRemote = true succeeds.
git -C "$work" checkout --quiet -b feat/auto-setup
print -r -- 'v1' > "$work/a.txt"
git -C "$work" add a.txt
git -C "$work" commit --quiet -m 'feat: add a'
test_expect_status 'first push with autoSetupRemote succeeds' 0 git -C "$work" push

# 2. First push of a brand-new branch with git push -u succeeds.
git -C "$work" checkout --quiet -b feat/explicit-u master
print -r -- 'v1' > "$work/b.txt"
git -C "$work" add b.txt
git -C "$work" commit --quiet -m 'feat: add b'
test_expect_status 'first push with -u succeeds' 0 git -C "$work" push -u origin feat/explicit-u

# 3. Pushing a new branch created with --track origin/master succeeds (merge ref differs).
git -C "$work" checkout --quiet -b feat/from-master --track origin/master
print -r -- 'v1' > "$work/c.txt"
git -C "$work" add c.txt
git -C "$work" commit --quiet -m 'feat: add c'
test_expect_status 'pushing branch tracking origin/master to new remote name succeeds' 0 \
  git -C "$work" push origin feat/from-master

# 4. Normal follow-up push and --force-with-lease push to an existing remote branch succeed.
git -C "$work" checkout --quiet feat/auto-setup
print -r -- 'v2' > "$work/a.txt"
git -C "$work" add a.txt
git -C "$work" commit --quiet -m 'feat: update a'
test_expect_status 'follow-up push to existing remote branch succeeds' 0 git -C "$work" push

print -r -- 'v2-amended' > "$work/a.txt"
git -C "$work" add a.txt
git -C "$work" commit --quiet --amend -m 'feat: amend a'
test_expect_status 'force-with-lease push to existing remote branch succeeds' 0 \
  git -C "$work" push --force-with-lease

# 5. Pushing a tag succeeds.
git -C "$work" tag v1.0
test_expect_status 'pushing a tag succeeds' 0 git -C "$work" push origin v1.0

# 6. Deleting a remote branch succeeds.
test_expect_status 'deleting a remote branch succeeds' 0 \
  git -C "$work" push origin --delete feat/from-master

# 7. Simulate GitHub auto-deleting the PR head branch on merge (before local prune).
git --git-dir="$remote" branch -D feat/auto-setup >/dev/null
print -r -- 'v3' > "$work/a.txt"
git -C "$work" add a.txt
git -C "$work" commit --quiet -m 'feat: follow-up after merge'
test_expect_status 'push to auto-deleted PR branch fails before prune' 1 git -C "$work" push
grep -q "remote branch 'feat/auto-setup' on 'origin' no longer exists" "$TEST_SANDBOX/output" ||
  test_fail 'missing deleted-upstream diagnostic before prune'
if git --git-dir="$remote" show-ref --verify --quiet refs/heads/feat/auto-setup; then
  test_fail 'remote branch was recreated despite pre-push failure (before prune)'
fi

# 8. After git fetch --prune removes refs/remotes/origin/feat/auto-setup, push still fails.
git -C "$work" fetch --prune --quiet origin
if git -C "$work" show-ref --verify --quiet refs/remotes/origin/feat/auto-setup; then
  test_fail 'expected remote-tracking ref to be pruned'
fi
test_expect_status 'push to auto-deleted PR branch still fails after fetch --prune' 1 git -C "$work" push
grep -q 'ALLOW_DELETED_UPSTREAM_PUSH=1' "$TEST_SANDBOX/output" ||
  test_fail 'missing bypass hint after prune'
if git --git-dir="$remote" show-ref --verify --quiet refs/heads/feat/auto-setup; then
  test_fail 'remote branch was recreated despite pre-push failure (after prune)'
fi

# 9. Explicit bypass recreates the remote branch.
test_expect_status 'ALLOW_DELETED_UPSTREAM_PUSH=1 bypasses the guard' 0 \
  env ALLOW_DELETED_UPSTREAM_PUSH=1 git -C "$work" push
if ! git --git-dir="$remote" show-ref --verify --quiet refs/heads/feat/auto-setup; then
  test_fail 'expected remote branch to exist after bypassed push'
fi

print 'PASS: git-check-deleted-upstream blocks recreating deleted remote PR branches'
