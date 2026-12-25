#!/usr/bin/env zsh

# Isolated tests for run-local-inference-awake.sh and its health check.
# No real power assertions, network calls, Keychain reads, or launchd calls occur.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/run-local-inference-awake.sh" "$TEST_SANDBOX/scripts/"
cp "$scripts/checks.d/115-local-inference-awake.zsh##os.Darwin,class.Work" \
  "$TEST_SANDBOX/scripts/checks.d/115-local-inference-awake.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"

wrapper="$TEST_SANDBOX/scripts/run-local-inference-awake.sh"
check="$TEST_SANDBOX/scripts/checks.d/115-local-inference-awake.zsh"
log_dir="$TEST_SANDBOX/state/local-inference-awake"
log="$log_dir/awake.log"
mkdir -p "$log_dir"

export CHECK_TRACE="$TEST_SANDBOX/trace"
export STEP_FILE="$TEST_SANDBOX/step"
export TIME_FILE="$TEST_SANDBOX/now"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"
export LOCAL_INFERENCE_AWAKE_IDLE_POLL=5
export LOCAL_INFERENCE_AWAKE_ACTIVE_POLL=2
export LOCAL_INFERENCE_AWAKE_LINGER=60
export LOCAL_INFERENCE_AWAKE_METRICS_URL='http://127.0.0.1:8000/metrics'

test_stub date <<'SCRIPT'
#!/usr/bin/env zsh
cat "$TIME_FILE"
SCRIPT

test_stub sleep <<'SCRIPT'
#!/usr/bin/env zsh
print "sleep $1" >> "$CHECK_TRACE"
now=$(cat "$TIME_FILE")
step=$(cat "$STEP_FILE")
advance=${SLEEP_ADVANCE:-$1}
print $((now + advance)) > "$TIME_FILE"
print $((step + 1)) > "$STEP_FILE"
# Wait until the trace is stable for 0.3s, so a background caffeinate stub has
# finished starting and writing its trace line before the next step kills the
# old stub. A fixed 0.05s nap loses the line when the stub's interpreter start
# runs long under load (observed: >0.15s for zsh on a busy NAS).
size=-1
stable=0
while (( stable < 6 )); do
  current=$(wc -c < "$CHECK_TRACE" 2>/dev/null) || current=-1
  if [[ $current == $size ]]; then
    stable=$((stable + 1))
  else
    stable=0
    size=$current
  fi
  /bin/sleep 0.05
done
SCRIPT

test_stub pmset <<'SCRIPT'
#!/usr/bin/env zsh
step=$(cat "$STEP_FILE")
case $PMSET_SCENARIO in
  battery)
    print "Now drawing from 'Battery Power'" ;;
  ac-then-battery)
    if (( step >= 3 )); then
      print "Now drawing from 'Battery Power'"
    else
      print "Now drawing from 'AC Power'"
    fi ;;
  *)
    print "Now drawing from 'AC Power'" ;;
esac
SCRIPT

test_stub security <<'SCRIPT'
#!/usr/bin/env zsh
print "security $*" >> "$CHECK_TRACE"
if [[ $SECURITY_MODE == missing ]]; then
  exit 44
fi
if [[ $SECURITY_MODE == rotate ]]; then
  count_file="$TEST_SANDBOX/sec-count"
  count=$(cat "$count_file" 2>/dev/null) || count=0
  count=$((count + 1))
  print $count > "$count_file"
  if (( count == 1 )); then
    print 'old-key'
  else
    print 'new-key'
  fi
  exit 0
fi
print 'test-api-key'
SCRIPT

test_stub caffeinate <<'SCRIPT'
#!/bin/sh
# Record the start under the stop trap. A TERM that lands before the direct
# print still writes the trace line from the handler, and the handler always
# exits, so the wrapper's wait never hangs on an ignored signal. A TERM before
# the trap installs still kills the stub under the default disposition, so the
# stub uses /bin/sh (interpreter start is several times faster than zsh) and
# the sleep stub waits for trace stability before returning.
started=0
trap 'if [ "$started" = 0 ]; then printf "caffeinate %s\n" "$*" >> "$CHECK_TRACE"; fi
printf "caffeinate-stopped\n" >> "$CHECK_TRACE"
exit 0' TERM INT
printf "caffeinate %s\n" "$*" >> "$CHECK_TRACE"
started=1
while :; do /bin/sleep 0.05; done
SCRIPT

test_stub curl <<'SCRIPT'
#!/usr/bin/env zsh
step=$(cat "$STEP_FILE")
header=
for arg in "$@"; do
  if [[ $arg == @- ]]; then
    IFS= read -r header || true
  fi
done
print "curl step=$step header=$header" >> "$CHECK_TRACE"

case $CURL_SCENARIO in
  idle)
    cat <<'EOF'
splash_transport_pending 0
splash_frontend_active 0
splash_frontend_waiting 0
splash_requests_completed_total 10
splash_requests_cancelled_total 0
splash_requests_timed_out_total 0
splash_requests_failed_total 0
200
EOF
    ;;
  burst-then-expire)
    # step 1: baseline (done=10)
    # step 2: completed request (done=11) -> acquire 60s linger
    # step 3: another completed request (done=12) -> refresh once
    # step 4+: idle until deadline passes
    if (( step == 1 )); then
      done=10
    elif (( step == 2 )); then
      done=11
    else
      done=12
    fi
    cat <<EOF
splash_transport_pending 0
splash_frontend_active 0
splash_frontend_waiting 0
splash_requests_completed_total $done
splash_requests_cancelled_total 0
splash_requests_timed_out_total 0
splash_requests_failed_total 0
200
EOF
    ;;
  long-inflight)
    # step 1: baseline idle
    # step 2: in_flight=1 (t=1005) -> acquire (expires 1065)
    # step 3: in_flight=1 (t=1025, remaining=40 > 30) -> no respawn
    # step 4: in_flight=1 (t=1045, remaining=20 <= 30) -> respawn (expires 1105)
    # step 5: in_flight=0, done=11 (t=1065) -> respawn full linger from completion
    if (( step == 1 )); then
      pending=0; done=10
    elif (( step <= 4 )); then
      pending=1; done=10
    else
      pending=0; done=11
    fi
    cat <<EOF
splash_transport_pending $pending
splash_frontend_active 0
splash_frontend_waiting 0
splash_requests_completed_total $done
splash_requests_cancelled_total 0
splash_requests_timed_out_total 0
splash_requests_failed_total 0
200
EOF
    ;;
  missing-counters-inflight)
    # step 1: baseline (done=10)
    # step 2: busy >50ms prefill omits request counters, transport_pending=1
    # step 3: request still running, counters return (done=10) -> must NOT treat step 2 as reset
    if (( step == 1 )); then
      cat <<'EOF'
splash_transport_pending 0
splash_requests_completed_total 10
200
EOF
    elif (( step == 2 )); then
      cat <<'EOF'
splash_transport_pending 1
200
EOF
    else
      cat <<'EOF'
splash_transport_pending 0
splash_requests_completed_total 10
200
EOF
    fi
    ;;
  rotate-401)
    if [[ $header == 'Authorization: Bearer old-key' ]]; then
      printf '\n401\n'
    else
      cat <<'EOF'
splash_transport_pending 0
splash_requests_completed_total 10
200
EOF
    fi
    ;;
  restart)
    # step 1: baseline done=20
    # step 2: server restarted, done=0 -> clean re-baseline, no caffeinate
    if (( step == 1 )); then
      done=20
    else
      done=0
    fi
    cat <<EOF
splash_transport_pending 0
splash_requests_completed_total $done
200
EOF
    ;;
  down)
    exit 7
    ;;
esac
SCRIPT

test_stub launchctl <<'SCRIPT'
#!/usr/bin/env zsh
if [[ $AGENT_STATE == running ]]; then
  print 'state = running'
else
  print 'Could not find service "dev.mise.local-inference-awake" in gui domain'
fi
SCRIPT

run_wrapper() {
  local label=$1 iterations=$2
  : > "$CHECK_TRACE"
  : > "$log"
  rm -f "$TEST_SANDBOX/sec-count"
  print 1 > "$STEP_FILE"
  print 1000 > "$TIME_FILE"
  LOCAL_INFERENCE_AWAKE_MAX_ITERATIONS=$iterations \
    test_expect_status "$label" 0 /bin/sh "$wrapper"
}

count_pattern() {
  local n
  n=$(grep -c -- "$1" "$CHECK_TRACE" 2>/dev/null || true)
  print "${n:-0}"
}

# 1. Idle startup on AC records baseline without acquiring caffeinate, polls every 5s.
PMSET_SCENARIO=ac CURL_SCENARIO=idle SECURITY_MODE=ok SLEEP_ADVANCE= \
  run_wrapper idle 2
[[ $(count_pattern '^caffeinate ') -eq 0 ]] || test_fail 'idle: unexpected caffeinate launch'
grep -q '^sleep 5$' "$CHECK_TRACE" || test_fail 'idle: expected 5s idle poll'
grep -q 'header=Authorization: Bearer test-api-key' "$CHECK_TRACE" \
  || test_fail 'idle: Bearer header was not passed on stdin'

# 2. Request burst acquires caffeinate, refreshes without stacking, and releases after linger expires.
PMSET_SCENARIO=ac CURL_SCENARIO=burst-then-expire SECURITY_MODE=ok SLEEP_ADVANCE=35 \
  run_wrapper burst-then-expire 5
[[ $(count_pattern '^caffeinate -i -w ') -eq 2 ]] \
  || test_fail "burst-then-expire: expected 2 caffeinate starts (acquire + refresh), got $(count_pattern '^caffeinate -i -w ')"
grep -q 'caffeinate -i -w [0-9][0-9]* -t 60' "$CHECK_TRACE" \
  || test_fail 'burst-then-expire: missing -i -w <pid> -t 60 flags'
grep -q 'released PreventUserIdleSystemSleep (linger expired)' "$log" \
  || test_fail 'burst-then-expire: missing linger expired log'

# 3. Long in-flight request holds assertion, only refreshes once <= half_linger remains,
# and starts a fresh linger on completion.
# The extra iteration after completion lets the sleep stub's trace-stability wait
# cover the completion stub: the max-iterations check exits before the sleep, and
# the EXIT trap would kill the stub milliseconds after spawn, before it writes
# its trace line. The idle repeat also proves no spurious refresh on idle polls.
PMSET_SCENARIO=ac CURL_SCENARIO=long-inflight SECURITY_MODE=ok SLEEP_ADVANCE=20 \
  run_wrapper long-inflight 6
[[ $(count_pattern '^caffeinate -i -w ') -eq 3 ]] \
  || test_fail "long-inflight: expected 3 caffeinate starts (start, mid-flight refresh, completion), got $(count_pattern '^caffeinate -i -w ')"

# 4. Missing counter lines during >50ms prefill do not overwrite prev_done.
# The extra iteration after completion covers the completion stub the same way
# as in scenario 3.
PMSET_SCENARIO=ac CURL_SCENARIO=missing-counters-inflight SECURITY_MODE=ok SLEEP_ADVANCE=2 \
  run_wrapper missing-counters 4
[[ $(count_pattern '^caffeinate -i -w ') -eq 2 ]] \
  || test_fail "missing-counters: expected 2 caffeinate starts (in-flight + completion), got $(count_pattern '^caffeinate -i -w ')"

# 5. Switching to battery releases active assertion immediately and skips polling.
PMSET_SCENARIO=ac-then-battery CURL_SCENARIO=burst-then-expire SECURITY_MODE=ok SLEEP_ADVANCE=2 \
  run_wrapper battery-release 4
grep -q 'released PreventUserIdleSystemSleep (battery power)' "$log" \
  || test_fail 'battery-release: assertion was not released on battery'
grep -q '^curl step=2 ' "$CHECK_TRACE" || test_fail 'battery-release: expected poll on AC step 2'
! grep -q '^curl step=3 ' "$CHECK_TRACE" || test_fail 'battery-release: should not poll on battery'

# 6. HTTP 401 clears cached token, re-reads Keychain, and succeeds on retry.
PMSET_SCENARIO=ac CURL_SCENARIO=rotate-401 SECURITY_MODE=rotate SLEEP_ADVANCE= \
  run_wrapper rotate-401 1
[[ $(count_pattern '^security ') -eq 2 ]] \
  || test_fail "rotate-401: expected 2 Keychain reads, got $(count_pattern '^security ')"
grep -q 'header=Authorization: Bearer new-key' "$CHECK_TRACE" \
  || test_fail 'rotate-401: retry did not use rotated key'

# 7. Server restart (counter drops to 0) re-baselines without spurious assertion.
PMSET_SCENARIO=ac CURL_SCENARIO=restart SECURITY_MODE=ok SLEEP_ADVANCE= \
  run_wrapper restart 2
[[ $(count_pattern '^caffeinate ') -eq 0 ]] || test_fail 'restart: unexpected caffeinate on zero counter reset'

# 8. Unreachable server is tolerated without exiting.
PMSET_SCENARIO=ac CURL_SCENARIO=down SECURITY_MODE=ok SLEEP_ADVANCE= \
  run_wrapper server-down 2
[[ $(count_pattern '^caffeinate ') -eq 0 ]] || test_fail 'server-down: unexpected caffeinate'

# 9. Health check passes when agent is running and Splash Keychain key is readable.
fake_splash="$TEST_SANDBOX/Splash.app"
mkdir -p "$fake_splash"
AGENT_STATE=running SECURITY_MODE=ok LOCAL_INFERENCE_AWAKE_SPLASH_APP="$fake_splash" \
  test_expect_status check-pass 0 zsh -df "$check"

# 10. Health check fails when agent is not running.
AGENT_STATE=stopped SECURITY_MODE=ok LOCAL_INFERENCE_AWAKE_SPLASH_APP="$fake_splash" \
  test_expect_status check-stopped 1 zsh -df "$check"
grep -q 'dev.mise.local-inference-awake is not running' "$TEST_SANDBOX/output" \
  || test_fail 'check-stopped: missing failure message'

# 11. Health check fails when Splash is installed but Keychain key is missing.
AGENT_STATE=running SECURITY_MODE=missing LOCAL_INFERENCE_AWAKE_SPLASH_APP="$fake_splash" \
  test_expect_status check-missing-key 1 zsh -df "$check"
grep -q 'not readable' "$TEST_SANDBOX/output" \
  || test_fail 'check-missing-key: missing Keychain failure message'

print 'PASS: test-local-inference-awake'
