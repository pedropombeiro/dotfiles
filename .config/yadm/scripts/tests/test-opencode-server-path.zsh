#!/usr/bin/env zsh

# Isolated checks for 095-opencode-server-path.zsh. No real server process
# is inspected: pgrep and ps are stubbed, and the environ reader points at
# a fixture tree through OPENCODE_PROC_ROOT.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/checks.d/095-opencode-server-path.zsh" \
  "$TEST_SANDBOX/scripts/checks.d/095-opencode-server-path.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/095-opencode-server-path.zsh"
export CHECK_TRACE="$TEST_SANDBOX/trace"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"

test_stub pgrep <<'SCRIPT'
#!/usr/bin/env zsh
print "pgrep $*" >> "$CHECK_TRACE"
print -r -- "$PGREP_FIXTURE"
SCRIPT

test_stub ps <<'SCRIPT'
#!/usr/bin/env zsh
print "ps $*" >> "$CHECK_TRACE"
print -r -- "$PS_FIXTURE"
SCRIPT

# A PATH that resolves both required tools, with real executable files.
tools_dir="$TEST_SANDBOX/opencode-tools/bin"
mkdir -p "$tools_dir"
for tool in gh mise; do
  print -r -- '#!/bin/sh' > "$tools_dir/$tool"
  chmod +x "$tools_dir/$tool"
done

fixture_proc() {
  mkdir -p "$TEST_SANDBOX/proc/$1"
  printf 'PATH=%s\0HOME=/home/x\0' "$2" > "$TEST_SANDBOX/proc/$1/environ"
}

run_case() {
  export PGREP_FIXTURE=$1
  : > "$CHECK_TRACE"
  : > "$UPDATE_FAILURE_FILE" 2>/dev/null || true
  test_expect_status "$2" "$3" zsh -df "$check"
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

# Linux environ branch, healthy server.
export OPENCODE_PROC_ROOT="$TEST_SANDBOX/proc"
# PIDs far beyond the host pid_max, so a real /proc entry can never collide.
fixture_proc 999900001 "$tools_dir:/usr/bin:/bin"
run_case 999900001 'proc healthy' 0
assert 'proc healthy' '✅ OK'
grep -q 'serve --service' "$CHECK_TRACE" || test_fail 'proc healthy: pgrep pattern not used'
no_failure_recorded 'proc healthy'

# Linux environ branch, minimal PATH: the #255 failure shape.
fixture_proc 999900002 /nonexistent-dir
run_case 999900002 'proc minimal' 1
assert 'proc minimal' 'PATH lacks gh, mise'
assert 'proc minimal' 'opencode service set env PATH'
failure_recorded 'proc minimal'

# No server process visible.
run_case '' 'no server' 0
assert 'no server' 'skipped, no opencode server process'
no_failure_recorded 'no server'

# PID visible but the environment unreadable on both readers.
unset OPENCODE_PROC_ROOT
export PS_FIXTURE=''
run_case 999900003 'unreadable' 0
assert 'unreadable' 'cannot read the environment of PID 999900003'
no_failure_recorded 'unreadable'

# macOS branch (no /proc): ps eww carries the environment.
export PS_FIXTURE="opencode  999900004 pedro  7u  STREAM 0t0 PATH=$tools_dir:/usr/bin"
run_case 999900004 'ps healthy' 0
assert 'ps healthy' '✅ OK'
no_failure_recorded 'ps healthy'

export PS_FIXTURE='opencode  999900004 pedro  7u  STREAM 0t0 PATH=/nonexistent-dir'
run_case 999900004 'ps minimal' 1
assert 'ps minimal' 'PATH lacks gh'
failure_recorded 'ps minimal'

print -r -- 'PASS: OpenCode server PATH checks'