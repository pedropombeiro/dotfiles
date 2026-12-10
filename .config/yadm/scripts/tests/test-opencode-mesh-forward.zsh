#!/usr/bin/env zsh

# Isolated forwarder wrapper checks. The stubs never open sockets.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts"
cp "$scripts/run-opencode-mesh-forward.sh" "$TEST_SANDBOX/scripts/"
wrapper="$TEST_SANDBOX/scripts/run-opencode-mesh-forward.sh"
log_dir="$TEST_SANDBOX/state/opencode-mesh-forward"
log="$log_dir/forward.log"
mkdir -p "$log_dir"
export CHECK_TRACE="$TEST_SANDBOX/trace"
export MESH_FORWARD_PORT=49374
export MESH_FORWARD_POLL=1 MESH_FORWARD_MAX_WAIT=2
export MESH_FORWARD_WATCH=1 MESH_FORWARD_MAX_WATCH=1

test_stub sleep <<'SCRIPT'
#!/usr/bin/env zsh
print sleep >> "$CHECK_TRACE"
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

test_stub netbird <<'SCRIPT'
#!/usr/bin/env zsh
print netbird >> "$CHECK_TRACE"
count_file=$TEST_SANDBOX/nbcount
count=$(cat "$count_file" 2>/dev/null) || count=0
count=$((count + 1))
print $count > "$count_file"
case $NB_STATUS in
  flip)
    if (( count > 1 )); then
      print '  NetBird IP: 100.127.112.239/16'
    else
      print '  NetBird IP: 100.127.98.188/16'
    fi ;;
  flaky)
    if (( count == 1 || count > 4 )); then
      print '  NetBird IP: 100.127.98.188/16'
    else
      print 'Status: NeedsLogin'
    fi ;;
  ip) print "  NetBird IP: ${NB_IP:-100.127.98.188}/16" ;;
  *) print 'Status: NeedsLogin' ;;
esac
SCRIPT

log_contains() {
  grep -q "$2" "$log" || test_fail "$1: missing log line '$2'"
}

run_case() {
  export NB_STATUS=$1
  local label=$2 expected_rc=$3
  : > "$CHECK_TRACE"
  : > "$log"
  test_expect_status "$label" "$expected_rc" zsh -df "$wrapper"
}

run_case ip success 0
grep -q 'socat -d -d TCP-LISTEN:49374,bind=100.127.98.188,fork,reuseaddr TCP:127.0.0.1:49374' \
  "$CHECK_TRACE" || test_fail 'success: socat not started with the mesh bind and connection logging'
grep -q 'pkill -f TCP-LISTEN:49374,bind=100.127.98.188,' "$CHECK_TRACE" \
  || test_fail 'success: stale-instance guard not called'
log_contains success 'forwarding 100.127.98.188:49374 -> 127.0.0.1:49374'

run_case none down 1
log_contains down 'no NetBird IP after 2s'

# A reassigned IP must not survive as a dead bind: the wrapper exits, and
# launchd's keep-alive restarts it against the new address.
: > "$CHECK_TRACE"
: > "$log"
rm -f "$TEST_SANDBOX/nbcount"
export NB_STATUS=flip MESH_FORWARD_MAX_WATCH=0
test_expect_status 'IP change restarts' 1 zsh -df "$wrapper"
log_contains 'IP change' 'NetBird IP changed (100.127.98.188 -> 100.127.112.239); restarting'
unset MESH_FORWARD_MAX_WATCH

# A transient status failure with no IP must not restart the forwarder:
# netbird usually reconnects with the same IP the live bind already serves.
: > "$CHECK_TRACE"
: > "$log"
rm -f "$TEST_SANDBOX/nbcount"
export NB_STATUS=flaky MESH_FORWARD_MAX_WATCH=2
test_expect_status 'transient miss tolerated' 0 zsh -df "$wrapper"
grep -q 'restarting' "$log" && test_fail 'tolerated: restarted on a transient miss'
unset MESH_FORWARD_MAX_WATCH

# Sustained silence must still restart, so a reassigned IP is picked up.
: > "$CHECK_TRACE"
: > "$log"
rm -f "$TEST_SANDBOX/nbcount"
export NB_STATUS=flaky MESH_FORWARD_MAX_MISS=3
test_expect_status 'sustained miss restarts' 1 zsh -df "$wrapper"
log_contains 'sustained miss' 'no NetBird IP for 3 consecutive polls; restarting'
unset MESH_FORWARD_MAX_MISS

export NB_STATUS=ip
export MESH_FORWARD_SOCAT=/nonexistent/socat
run_case ip missing-socat 1
log_contains missing-socat 'socat not found'
unset MESH_FORWARD_SOCAT

mv "$TEST_SANDBOX/bin/netbird" "$TEST_SANDBOX/netbird.hidden"
export MESH_FORWARD_CANDIDATES=/nonexistent/netbird
run_case ip missing-netbird 1
log_contains missing-netbird 'netbird CLI not found'
unset MESH_FORWARD_CANDIDATES
mv "$TEST_SANDBOX/netbird.hidden" "$TEST_SANDBOX/bin/netbird"

print -r -- 'PASS: OpenCode mesh forwarder wrapper'
