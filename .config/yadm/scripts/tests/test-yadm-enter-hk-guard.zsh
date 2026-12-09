#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
hook=${scripts:h}/hooks/pre_enter
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT

work=$HOME
other=$TEST_SANDBOX/other
mkdir -p "$other/sub" "$work/sub" "$TEST_SANDBOX/empty"
print '// dotfiles' > "$work/hk.pkl"
print '// other repository' > "$other/hk.pkl"
export YADM_HOOK_WORK=$work

run_hook() {
  local dir=$1
  shift
  (cd "$dir" && YADM_HOOK_FULL_COMMAND="$*" "$hook")
}

test_expect_status 'allows hk from the work tree' 0 run_hook "$work" 'enter hk check --plan'
test_expect_status 'allows hk from a work tree subdirectory' 0 run_hook "$work/sub" 'enter hk validate'
test_expect_status 'blocks hk from another repository' 1 run_hook "$other" 'enter hk check --plan'
grep -q "$other/hk.pkl" "$TEST_SANDBOX/output" || test_fail 'missing foreign config in diagnostic'
grep -q -- '--cd' "$TEST_SANDBOX/output" || test_fail 'missing --cd suggestion'
test_expect_status 'blocks hk from a subdirectory of another repository' 1 run_hook "$other/sub" 'enter hk validate'
test_expect_status 'blocks hk with no config in reach' 1 run_hook "$TEST_SANDBOX/empty" 'enter hk check'
test_expect_status 'blocks hk after env assignments' 1 run_hook "$other" 'enter HK_SKIP_STEPS=standardrb hk check --all'
test_expect_status 'blocks hk by path' 1 run_hook "$other" 'enter /usr/local/bin/hk check'
test_expect_status 'allows hk --cd' 0 run_hook "$other" 'enter hk --cd /x check --plan'
test_expect_status 'allows hk --cd=' 0 run_hook "$other" 'enter hk --cd=/x check'
test_expect_status 'allows other commands' 0 run_hook "$other" 'enter git status'
test_expect_status 'allows an interactive shell' 0 run_hook "$other" 'enter'
test_expect_status 'allows HK_FILE' 0 env HK_FILE="$other/hk.pkl" zsh -c 'cd "$1" && YADM_HOOK_FULL_COMMAND="enter hk check" "$2"' _ "$other" "$hook"
test_expect_status 'allows YADM_HK_GUARD=0' 0 env YADM_HK_GUARD=0 zsh -c 'cd "$1" && YADM_HOOK_FULL_COMMAND="enter hk check" "$2"' _ "$other" "$hook"

# The nearest config wins, so a hk.local.pkl below the work tree is foreign.
print '// local' > "$work/sub/hk.local.pkl"
test_expect_status 'blocks a nearer hk.local.pkl in a subdirectory' 1 run_hook "$work/sub" 'enter hk check'
print '// local' > "$work/hk.local.pkl"
test_expect_status 'allows hk.local.pkl at the work tree root' 0 run_hook "$work" 'enter hk check'

print 'PASS: pre_enter blocks yadm enter hk when hk would load a foreign config'
