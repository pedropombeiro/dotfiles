#!/usr/bin/env zsh

# Verify that ssh_persist retries exit 255, shows the ssh client errors, and
# names an authentication failure separately from a transport failure.
emulate -LR zsh
setopt err_exit
scripts=${0:A:h:h}
home_root=${scripts:h:h:h}
function_file="$home_root/.shellrc/zshrc.d/functions/ssh_persist"
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox grep cat mktemp rm
trap test_cleanup EXIT
export TEST_SANDBOX

functions[ssh_persist]=$(<"$function_file")

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  [[ $haystack == *"$needle"* ]] && return 0
  print -ru2 -- "FAIL: $label: expected output to contain: $needle"
  print -ru2 -- "Actual output:"
  print -ru2 -- "$haystack"
  exit 1
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  [[ $haystack != *"$needle"* ]] && return 0
  print -ru2 -- "FAIL: $label: expected output not to contain: $needle"
  print -ru2 -- "$haystack"
  exit 1
}

# The stub writes TEST_SSH_LOG_<n> to the -E file and exits TEST_SSH_STATUS_<n>
# on attempt n. env keeps the shebang working where /bin/zsh is absent; a
# failed exec returns 255 there, which ssh_persist would retry forever.
test_stub ssh <<'SCRIPT'
#!/usr/bin/env zsh
[[ $1 == -E ]] || { print -u2 "missing -E"; exit 99; }
log=$2
count_file="$TEST_SANDBOX/ssh-count"
count=$(( $(cat "$count_file" 2>/dev/null || print 0) + 1 ))
print $count > "$count_file"
message_var="TEST_SSH_LOG_$count"
status_var="TEST_SSH_STATUS_$count"
[[ -n ${(P)message_var} ]] && print -r -- "${(P)message_var}" >> "$log"
exit ${(P)status_var:-0}
SCRIPT

test_stub sleep <<'SCRIPT'
#!/bin/sh
exit 0
SCRIPT

# Never reach a real host: stop if the stub does not shadow the real ssh.
rehash
[[ ${commands[ssh]} == "$TEST_SANDBOX/bin/ssh" ]] || test_fail "ssh resolves to ${commands[ssh]}"

run_case() {
  rm -f "$TEST_SANDBOX/ssh-count"
  test_expect_status "$1" "$2" ssh_persist nas
}

# Case 1: An authentication failure retries with the 1Password hint and shows
# the ssh client error.
TEST_SSH_LOG_1='sign_and_send_pubkey: signing failed for RSA "Password Manager SSH Key" from agent: agent refused operation
admin@nas: Permission denied (publickey).' \
  TEST_SSH_STATUS_1=255 TEST_SSH_STATUS_2=0 \
  run_case 'auth failure retries' 0
output=$(<"$TEST_SANDBOX/output")
assert_contains 'auth error replayed' 'Permission denied (publickey).' "$output"
assert_contains 'auth hint' 'SSH authentication failed. If 1Password is locked' "$output"
assert_not_contains 'auth not transport' 'SSH connection lost' "$output"
test_assert_equal 'auth attempts' 2 "$(<"$TEST_SANDBOX/ssh-count")"
print 'PASS: names authentication failures and keeps retrying'

# Case 2: A transport failure keeps the reconnect message and returns the exit
# status of the remote command.
TEST_SSH_LOG_1='Timeout, server nas not responding.' \
  TEST_SSH_STATUS_1=255 TEST_SSH_STATUS_2=3 \
  run_case 'transport failure retries' 3
output=$(<"$TEST_SANDBOX/output")
assert_contains 'transport error replayed' 'Timeout, server nas not responding.' "$output"
assert_contains 'transport message' 'SSH connection lost; reconnecting in 1s (attempt 1).' "$output"
assert_not_contains 'transport not auth' 'SSH authentication failed' "$output"
print 'PASS: reconnects after transport failures'

# Case 3: The function removes its ssh log file.
leftover=("$TMPDIR"/ssh_persist.*(N))
(( ${#leftover} == 0 )) || test_fail "ssh log not removed: ${leftover[*]}"
print 'PASS: removes the ssh log file'
