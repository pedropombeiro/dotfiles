#!/usr/bin/env zsh

# Isolated mesh posture checks. No sockets are opened and no real launchd
# state is read.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/checks.d/085-opencode-mesh.zsh##os.Darwin,class.Personal" \
  "$TEST_SANDBOX/scripts/checks.d/085-opencode-mesh.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/085-opencode-mesh.zsh"
export CHECK_TRACE="$TEST_SANDBOX/trace"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"

test_stub netbird <<'SCRIPT'
#!/usr/bin/env zsh
case $NB_STATUS in
  ip) print '  NetBird IP: 100.127.98.188/16' ;;
  *)  print 'Status: NeedsLogin' ;;
esac
exit 0
SCRIPT

test_stub lsof <<'SCRIPT'
#!/usr/bin/env zsh
print "lsof $*" >> "$CHECK_TRACE"
case $LSOF_FIXTURE in
  both)
    print 'opencode  4242 pedro  7u  IPv4 0x1  0t0  TCP 127.0.0.1:49374 (LISTEN)'
    print 'socat     5151 pedro  5u  IPv4 0x2  0t0  TCP 100.127.98.188:49374 (LISTEN)' ;;
  socat-only)
    print 'socat     5151 pedro  5u  IPv4 0x2  0t0  TCP 100.127.98.188:49374 (LISTEN)' ;;
  opencode-only)
    print 'opencode  4242 pedro  7u  IPv4 0x1  0t0  TCP 127.0.0.1:49374 (LISTEN)' ;;
  wildcard)
    print 'opencode  4242 pedro  7u  IPv4 0x1  0t0  TCP *:49374 (LISTEN)' ;;
  loopback6)
    print 'opencode  4242 pedro  7u  IPv6 0x3  0t0  TCP [::1]:49374 (LISTEN)' ;;
esac
SCRIPT

test_stub launchctl <<'SCRIPT'
#!/usr/bin/env zsh
print "launchctl $*" >> "$CHECK_TRACE"
if [[ $AGENT_STATE == running ]]; then
  print 'state = running'
else
  print 'Could not find service "dev.mise.opencode-mesh-forward" in gui domain'
fi
SCRIPT

test_stub opencode <<'SCRIPT'
#!/usr/bin/env zsh
if [[ $1 == service && $2 == status ]]; then
  if [[ $SVC_STATUS == up ]]; then
    print -r -- "${SVC_URL:-http://127.0.0.1:49374}"
    exit 0
  fi
  exit 1
fi
exit 127
SCRIPT

run_case() {
  export NB_STATUS=$1 LSOF_FIXTURE=$2 AGENT_STATE=$3 SVC_STATUS=$4
  local label=$5 expected_rc=$6
  : > "$CHECK_TRACE"
  : > "$UPDATE_FAILURE_FILE" 2>/dev/null || true
  test_expect_status "$label" "$expected_rc" zsh -df "$check"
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

run_case ip both running up 'all good' 0
assert 'all good' '✅ OK.*100.127.98.188'
assert 'all good' 'socat forwarder listens on the mesh IP.*✅ OK'
assert 'all good' 'runs under launchd.*✅ OK'
grep -q 'launchctl print' "$CHECK_TRACE" || test_fail 'all good: launchctl not called'
no_failure_recorded 'all good'

run_case ip socat-only running up 'missing opencode listener' 1
assert 'missing opencode' 'not listening on 127.0.0.1'
failure_recorded 'missing opencode'

run_case ip opencode-only running up 'missing forwarder' 1
assert 'missing forwarder' 'Nothing listens on 100.127.98.188:49374'
assert 'missing forwarder' 'kickstart'
failure_recorded 'missing forwarder'

run_case ip wildcard running up 'wildcard bind' 1
assert 'wildcard' 'wildcard address'
assert 'wildcard' 'opencode service set hostname 127.0.0.1'
failure_recorded 'wildcard'

run_case ip loopback6 running up 'ipv6-only bind' 1
assert 'ipv6-only bind' 'binds only the IPv6 loopback'
assert 'ipv6-only bind' 'opencode service set hostname 127.0.0.1'
if grep -q 'Wi-Fi' "$TEST_SANDBOX/output"; then
  test_fail 'ipv6-only bind: wrongly reports Wi-Fi exposure'
fi
failure_recorded 'ipv6-only bind'

run_case ip both running down 'service down skips' 0
assert 'service down' 'skipped, OpenCode service not running'
no_failure_recorded 'service down'

run_case down both running up 'netbird disconnected skips' 0
assert 'netbird down' 'skipped, netbird not connected'
no_failure_recorded 'netbird down'

mv "$TEST_SANDBOX/bin/netbird" "$TEST_SANDBOX/netbird.hidden"
export MESH_CHECK_CANDIDATES=/nonexistent/netbird
run_case ip both running up 'netbird missing skips' 0
assert 'netbird missing' 'skipped, netbird not installed'
no_failure_recorded 'netbird missing'
unset MESH_CHECK_CANDIDATES
mv "$TEST_SANDBOX/netbird.hidden" "$TEST_SANDBOX/bin/netbird"

run_case ip both down up 'agent stopped' 1
assert 'agent stopped' 'launchd agent dev.mise.opencode-mesh-forward is not running'
assert 'agent stopped' 'macos-launchd-agents'
failure_recorded 'agent stopped'

print -r -- 'PASS: OpenCode mesh posture checks'
