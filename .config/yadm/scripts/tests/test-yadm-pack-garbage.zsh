#!/usr/bin/env zsh

# Isolated checks for 065-yadm-pack-garbage.zsh using a fixture yadm repo dir.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/checks.d/065-yadm-pack-garbage.zsh" \
  "$TEST_SANDBOX/scripts/checks.d/065-yadm-pack-garbage.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh,yadm-git.sh} \
  "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/065-yadm-pack-garbage.zsh"

export YADM_REPO_DIR="$TEST_SANDBOX/repo.git"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"

run_case() {
  : > "$UPDATE_FAILURE_FILE" 2>/dev/null || true
  test_expect_status "$2" "$1" zsh -df "$check"
}

assert() {
  grep -q "$2" "$TEST_SANDBOX/output" || test_fail "$1: missing output '$2'"
}

no_failure_recorded() {
  [[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail "$1: recorded a failure"
}

failure_recorded() {
  [[ -s $UPDATE_FAILURE_FILE ]] || test_fail "$1: missing failure record"
}

# Missing pack directory skips cleanly.
run_case 0 'missing pack dir'
assert 'missing pack dir' 'skipped, no pack directory'
no_failure_recorded 'missing pack dir'

# Clean pack directory with only normal pack files passes.
pack_dir="$YADM_REPO_DIR/objects/pack"
mkdir -p "$pack_dir"
printf 'packdata' > "$pack_dir/pack-abc123.pack"
printf 'idxdata' > "$pack_dir/pack-abc123.idx"
run_case 0 'clean pack dir'
assert 'clean pack dir' '✅ OK'
no_failure_recorded 'clean pack dir'

# Fresh tmp_pack_* file (< 24h old) is ignored to avoid false positives during active repacks.
printf 'active-repack' > "$pack_dir/tmp_pack_fresh1"
run_case 0 'fresh tmp_pack ignored'
assert 'fresh tmp_pack ignored' '✅ OK'
no_failure_recorded 'fresh tmp_pack ignored'

# Stale tmp_pack_* file (>= 24h old) fails with filename, size, and fix hint.
printf '%1024s' '' > "$pack_dir/tmp_pack_stale1"
touch -t 202001010000 "$pack_dir/tmp_pack_stale1"
run_case 1 'single stale tmp_pack'
assert 'single stale tmp_pack' 'Found 1 stale temporary pack file (1.0 KiB)'
assert 'single stale tmp_pack' 'tmp_pack_stale1'
assert 'single stale tmp_pack' 'yadm gc --prune=now'
failure_recorded 'single stale tmp_pack'

# Multiple stale tmp_* files are aggregated and fresh ones are still excluded.
printf '%2048s' '' > "$pack_dir/tmp_idx_stale2"
touch -t 202001010000 "$pack_dir/tmp_idx_stale2"
run_case 1 'multiple stale tmp files'
assert 'multiple stale tmp files' 'Found 2 stale temporary pack files (3.0 KiB)'
assert 'multiple stale tmp files' 'tmp_pack_stale1'
assert 'multiple stale tmp files' 'tmp_idx_stale2'
if grep -q 'tmp_pack_fresh1' "$TEST_SANDBOX/output"; then
  test_fail 'multiple stale tmp files: fresh file should not be reported'
fi
failure_recorded 'multiple stale tmp files'

print -r -- 'PASS: yadm pack garbage checks'
