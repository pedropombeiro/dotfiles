#!/usr/bin/env zsh

# Isolated home-LAN forwarder wrapper checks. The stubs never open sockets.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts"
cp "$scripts/run-opencode-home-forward.sh" "$TEST_SANDBOX/scripts/"
wrapper="$TEST_SANDBOX/scripts/run-opencode-home-forward.sh"
log_dir="$TEST_SANDBOX/state/opencode-home-forward"
log="$log_dir/forward.log"
mkdir -p "$log_dir"
export CHECK_TRACE="$TEST_SANDBOX/trace"
export HOME_FORWARD_PORT=49374
export HOME_FORWARD_PREFIX='192.168.96.'
export HOME_FORWARD_POLL=1 HOME_FORWARD_MAX_WAIT=2
export HOME_FORWARD_WATCH=1 HOME_FORWARD_MAX_WATCH=1

test_stub sleep <<'SCRIPT'
#!/usr/bin/env zsh
print sleep >> "$CHECK_TRACE"
# Real delay: the socat stub needs a moment to start and write its trace
# line before the wrapper's watch loop can exit and kill it.
/bin/sleep 0.2
SCRIPT

test_stub pkill <<'SCRIPT'
#!/usr/bin/env zsh
print "pkill $*" >> "$CHECK_TRACE"
SCRIPT

test_stub socat <<'SCRIPT'
#!/usr/bin/env zsh
print "socat $*" >> "$CHECK_TRACE"
while :; do :; done
SCRIPT

test_stub route <<'SCRIPT'
#!/usr/bin/env zsh
print route >> "$CHECK_TRACE"
print '   route to: default'
print 'destination: default'
print '       mask: default'
print '    gateway: 192.168.96.1'
print '  interface: en0'
SCRIPT

test_stub ipconfig <<'SCRIPT'
#!/usr/bin/env zsh
print ipconfig >> "$CHECK_TRACE"
count_file=$TEST_SANDBOX/lancount
count=$(cat "$count_file" 2>/dev/null) || count=0
count=$((count + 1))
print $count > "$count_file"
case $LAN_IP_MODE in
  flip)
    if (( count > 1 )); then
      print '192.168.96.55'
    else
      print '192.168.96.27'
    fi ;;
  silent)
    (( count > 1 )) || print '192.168.96.27' ;;
  *) print "${LAN_IP:-192.168.96.27}" ;;
esac
SCRIPT

log_contains() {
  grep -q "$2" "$log" || test_fail "$1: missing log line '$2'"
}

run_case() {
  local label=$1 expected_rc=$2
  : > "$CHECK_TRACE"
  : > "$log"
  rm -f "$TEST_SANDBOX/lancount"
  test_expect_status "$label" "$expected_rc" zsh -df "$wrapper"
}

# At home the wrapper binds the home address and records connections.
run_case success 0
grep -q 'socat -d -d TCP-LISTEN:49374,bind=192.168.96.27,fork,reuseaddr TCP:127.0.0.1:49374' \
  "$CHECK_TRACE" || test_fail 'success: socat not started with the home bind and connection logging'
grep -q 'pkill -f TCP-LISTEN:49374,bind=192.168.96.27,' "$CHECK_TRACE" \
  || test_fail 'success: stale-instance guard not called'
log_contains success 'forwarding 192.168.96.27:49374 -> 127.0.0.1:49374'

# Off the home subnet the wrapper never binds and reports the wait timeout.
export LAN_IP=10.0.0.5
run_case off-subnet 1
log_contains off-subnet 'no home LAN IP after 2s'
unset LAN_IP

# A moved lease must not survive as a dead bind: the wrapper exits, and
# launchd's keep-alive restarts it against the new address.
export LAN_IP_MODE=flip HOME_FORWARD_MAX_WATCH=0
run_case 'IP change restarts' 1
log_contains 'IP change' 'LAN IP changed (192.168.96.27 -> 192.168.96.55); restarting'
unset LAN_IP_MODE HOME_FORWARD_MAX_WATCH

# Sustained silence must still restart, so a lost interface is recovered.
export LAN_IP_MODE=silent HOME_FORWARD_MAX_WATCH=0 HOME_FORWARD_MAX_MISS=3
run_case 'sustained miss restarts' 1
log_contains 'sustained miss' 'no LAN IP for 3 consecutive polls; restarting'
unset LAN_IP_MODE HOME_FORWARD_MAX_WATCH HOME_FORWARD_MAX_MISS

export HOME_FORWARD_SOCAT=/nonexistent/socat
run_case missing-socat 1
log_contains missing-socat 'socat not found'
unset HOME_FORWARD_SOCAT

print -r -- 'PASS: OpenCode home-LAN forwarder wrapper'