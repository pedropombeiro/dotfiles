#!/usr/bin/env zsh

# Isolated tests for the gitlab-dotfiles git status health check.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/checks.d/240-gitlab-dotfiles.zsh##class.Work" "$TEST_SANDBOX/scripts/checks.d/240-gitlab-dotfiles.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/240-gitlab-dotfiles.zsh"

export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"
repo_dir="$HOME/.config/dotfiles/gitlab"
remote_dir="$TEST_SANDBOX/remote.git"

run_check() {
  local label=$1
  : > "$UPDATE_FAILURE_FILE"
  test_expect_status "$label" 0 zsh -df "$check"
  [[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail "$label: warning was recorded as a failure"
}

assert_output() {
  local label=$1 pattern=$2
  grep -Fq -- "$pattern" "$TEST_SANDBOX/output" || {
    cat "$TEST_SANDBOX/output" >&2
    test_fail "$label: missing output '$pattern'"
  }
}

assert_no_output() {
  local label=$1 pattern=$2
  if grep -Fq -- "$pattern" "$TEST_SANDBOX/output"; then
    cat "$TEST_SANDBOX/output" >&2
    test_fail "$label: unexpected output '$pattern'"
  fi
}

# 1. Missing repository skips cleanly.
run_check 'missing repo skips'
assert_output 'missing repo' '(skipped, repo not found)'

# 2. Non-git directory skips cleanly.
mkdir -p "$repo_dir"
run_check 'non-git dir skips'
assert_output 'non-git dir' '(skipped, repo not found)'
rm -rf "$repo_dir"

# 3. Clean repository synced with upstream passes.
git init --bare -q "$remote_dir"
git clone -q "$remote_dir" "$repo_dir" 2>/dev/null
git -C "$repo_dir" config user.name 'Test User'
git -C "$repo_dir" config user.email 'test@example.com'
print -r -- 'initial' > "$repo_dir/README.md"
git -C "$repo_dir" add README.md
git -C "$repo_dir" commit -q -m 'initial commit'
git -C "$repo_dir" push -q -u origin HEAD

run_check 'clean synced repo passes'
assert_output 'clean synced repo' '✅ OK'
assert_no_output 'clean synced repo' 'WARN'

# 4. Single unstaged modification warns with singular noun and file line.
print -r -- 'changed' >> "$repo_dir/README.md"
run_check 'single unstaged change warns'
assert_output 'single unstaged change' 'has 1 uncommitted change:'
assert_output 'single unstaged change file' 'M README.md'
assert_no_output 'single unstaged change' 'unpushed'

# 5. Staged + untracked changes warn with plural noun.
git -C "$repo_dir" add README.md
print -r -- 'new file' > "$repo_dir/untracked.md"
run_check 'multiple uncommitted changes warn'
assert_output 'multiple uncommitted changes' 'has 2 uncommitted changes:'
assert_output 'staged file' 'M  README.md'
assert_output 'untracked file' '?? untracked.md'

# 6. Unpushed commit warns with commit count and upstream name.
rm -f "$repo_dir/untracked.md"
git -C "$repo_dir" commit -q -m 'second commit'
run_check 'single unpushed commit warns'
assert_output 'single unpushed commit' 'has 1 unpushed commit ahead of origin/'
assert_no_output 'single unpushed commit' 'uncommitted'

# 7. Multiple unpushed commits plus uncommitted change warn about both.
print -r -- 'third' >> "$repo_dir/README.md"
git -C "$repo_dir" add README.md
git -C "$repo_dir" commit -q -m 'third commit'
print -r -- 'dirty' > "$repo_dir/wip.md"
run_check 'dirty and unpushed warn about both'
assert_output 'dirty and unpushed: dirty' 'has 1 uncommitted change:'
assert_output 'dirty and unpushed: unpushed' 'has 2 unpushed commits ahead of origin/'
rm -f "$repo_dir/wip.md"

# 8. Truncates dirty file preview after 10 entries.
for i in {1..12}; do
  print -r -- "$i" > "$repo_dir/file-${i}.txt"
done
run_check 'more than 10 dirty files truncates preview'
assert_output 'truncates count' 'has 12 uncommitted changes:'
assert_output 'truncates summary' '... and 2 more'
rm -f "$repo_dir"/file-*.txt

# 9. Branch without upstream tracking branch warns.
git -C "$repo_dir" push -q
git -C "$repo_dir" checkout -q -b local-only
run_check 'branch without upstream warns'
assert_output 'branch without upstream' 'has no upstream tracking branch configured'
assert_no_output 'branch without upstream' 'uncommitted'

print -r -- 'PASS: gitlab-dotfiles git status check'
