#!/usr/bin/env zsh

# Isolated project-detection and service send-state checks. No requests reach WakaTime or Wakapi.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox jq
zmodload zsh/datetime
trap test_cleanup EXIT

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib} "$HOME/.wakatime"
cp "$scripts/checks.d/030-wakatime.zsh" "$TEST_SANDBOX/scripts/checks.d/"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/030-wakatime.zsh"
print -r -- 'import_cfg = ~/.wakatime.base.cfg' > "$HOME/.wakatime.cfg"
export GDK_ROOT="$TEST_SANDBOX/gdk"
mkdir -p "$GDK_ROOT/gitlab/.ai"
print -r -- '# Probe' > "$GDK_ROOT/gitlab/.ai/README.md"
git init -q "$GDK_ROOT/gitlab"
(
  cd "$GDK_ROOT/gitlab"
  git add .ai/README.md
)
export CHECK_TRACE="$TEST_SANDBOX/trace"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"

test_stub sleep <<'SCRIPT'
#!/usr/bin/env zsh
print sleep >> "$CHECK_TRACE"
SCRIPT

test_stub wakatime-cli <<'SCRIPT'
#!/usr/bin/env zsh
if [[ $1 == --offline-count ]]; then
  print -r -- "${OFFLINE_COUNT:-0}"
  exit 0
fi
while (( $# )); do
  if [[ $1 == --entity ]]; then
    entity=$2
    shift
  fi
  shift
done
if [[ $entity == "$HOME/.zshrc" ]]; then
  kind=dotfiles
  project=dotfiles
else
  kind=repo
  project=gitlab
fi
print -r -- "$kind" >> "$CHECK_TRACE"
if [[ $PROBE_MODE == backoff || $PROBE_MODE == "backoff-$kind" ]]; then
  print -r -- 'debug log that should not be dumped'
  exit 112
fi
if [[ $PROBE_MODE == error ]]; then
  print -r -- 'API request failed'
  exit 102
fi
[[ $PROBE_MODE == wrong-project ]] && project=incorrect
[[ $PROBE_MODE == repo-is-dotfiles && $kind == repo ]] && project=dotfiles
[[ $PROBE_MODE == missing-heartbeat ]] && exit 0
jq -cn --arg entity "$entity" --arg project "$project" \
  '{message: ("heartbeats: " + ([{entity: $entity, project: $project}] | tojson))}'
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

test_stub ps <<'SCRIPT'
#!/usr/bin/env zsh
if [[ $1 == -axo ]]; then
  [[ $SVC_STALE == yes ]] && print '   4242        1 /opt/homebrew/bin/opencode.exe'
  exit 0
fi
if [[ $SVC_STALE == yes && $1 == -o && $2 == etime= ]]; then
  print '   00:05'
  exit 0
fi
exec /bin/ps "$@"
SCRIPT

ln -s "$TEST_SANDBOX/bin/wakatime-cli" "$HOME/.wakatime/wakatime-cli"

run_case() {
  export PROBE_MODE=$1
  local expected_rc=$2 expected_trace=$3 expected_skips=$4
  : > "$CHECK_TRACE"
  : > "$UPDATE_FAILURE_FILE"
  test_expect_status "$PROBE_MODE" "$expected_rc" zsh -df "$check"
  test_assert_equal "$PROBE_MODE: calls" "$expected_trace" "$(<"$CHECK_TRACE")"
  local skips=$(grep -c 'skipped: API backoff' "$TEST_SANDBOX/output" || true)
  test_assert_equal "$PROBE_MODE: skips" "$expected_skips" "$skips"
  if (( expected_rc == 0 )); then
    [[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail "$PROBE_MODE: recorded a failure"
    if grep -q 'debug log\|Expected ' "$TEST_SANDBOX/output"; then
      test_fail "$PROBE_MODE: unexpected failure diagnostic"
    fi
  else
    [[ -s $UPDATE_FAILURE_FILE ]] || test_fail "$PROBE_MODE: missing failure record"
  fi
}

run_case success 0 $'dotfiles\nrepo' 0
run_case backoff 0 $'dotfiles\nrepo' 2
run_case backoff-dotfiles 0 $'dotfiles\nrepo' 1
run_case backoff-repo 0 $'dotfiles\nrepo' 1
run_case error 1 $'dotfiles\nsleep\ndotfiles\nsleep\ndotfiles\nrepo\nsleep\nrepo\nsleep\nrepo' 0
grep -q 'WakaTime CLI failed (exit 102)' "$TEST_SANDBOX/output" || test_fail 'missing CLI error diagnostic'
run_case wrong-project 1 $'dotfiles\nrepo' 0
run_case repo-is-dotfiles 1 $'dotfiles\nrepo' 0
run_case missing-heartbeat 1 $'dotfiles\nsleep\ndotfiles\nsleep\ndotfiles\nrepo\nsleep\nrepo\nsleep\nrepo' 0

# OpenCode service send-state scenarios (030's final operation).
svc_run() {
  local label=$1 expected_rc=$2
  export PROBE_MODE=success SVC_STATUS=$3
  : > "$CHECK_TRACE"
  : > "$UPDATE_FAILURE_FILE"
  test_expect_status "$label" "$expected_rc" zsh -df "$check"
}

svc_assert() {
  grep -q "$2" "$TEST_SANDBOX/output" || test_fail "$1: missing output '$2'"
}

write_internal_cfg() {
  print -r -- '[internal]' > "$HOME/.wakatime/wakatime-internal.cfg"
  print -r -- "heartbeats_last_sent_at = $1" >> "$HOME/.wakatime/wakatime-internal.cfg"
}

write_error_log() {
  print -r -- "{\"level\":\"error\",\"now\":\"$1\",\"message\":\"failed making request to \\\"https://wakapi.pombei.ro/api/users/current/heartbeats.bulk\\\": dial tcp 192.168.96.10:443: connect: no route to host\",\"time\":$2,\"plugin\":\"opencode-cli/2.4.1 opencode-wakatime/1.4.0\"}" > "$HOME/.wakatime/wakatime.log"
}

now_epoch=$(strftime '%s')

export OFFLINE_COUNT=0
rm -f "$HOME/.wakatime/wakatime.log"
svc_run 'service down skips' 0 down
svc_assert 'service down' 'skipped, OpenCode service not running'

svc_run 'no state skips' 0 up
svc_assert 'no state' 'skipped, no failed sends recorded'

# The NAS service binds its wt0 mesh address, not localhost; the URL host
# must not decide whether the service is running.
export SVC_URL='http://100.127.156.174:49374'
svc_run 'mesh-bound url runs' 0 up
svc_assert 'mesh-bound url' 'skipped, no failed sends recorded'
unset SVC_URL

write_internal_cfg '2099-01-01T00:00:00+00:00'
write_error_log '2026-01-01T00:00:00+01:00' '1767222000.0'
svc_run 'old failure passes' 0 up
svc_assert 'old failure' 'wakatime API sends.*✅ OK'

write_internal_cfg '2026-01-01T00:00:00+01:00'
write_error_log '2026-12-06T21:38:51+01:00' "$(( now_epoch - 60 )).5"
svc_run 'newest failure fails (F1)' 1 up
svc_assert 'F1' 'sends fail (connect: no route to host'
svc_assert 'F1 guidance' 'opencode service restart'
grep -q 'Local Network blocks the service context' "$TEST_SANDBOX/output" || test_fail 'F1: missing LAN guidance'
[[ -s $UPDATE_FAILURE_FILE ]] || test_fail 'F1: missing failure record'

write_internal_cfg '2099-01-01T00:00:00+00:00'
write_error_log '2020-01-01T00:00:00+01:00' "$(( now_epoch - 60 )).5"
export OFFLINE_COUNT=200
svc_run 'growing queue with fresh error fails (F2)' 1 up
svc_assert 'F2' 'OpenCode service wakatime sends fail'
[[ -s $UPDATE_FAILURE_FILE ]] || test_fail 'F2: missing failure record'

write_error_log '2020-01-01T00:00:00+01:00' "$(( now_epoch - 7200 )).0"
svc_run 'stale backlog warns only' 0 up
svc_assert 'stale backlog' 'drains on the next activity burst'
[[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail 'stale backlog recorded a failure'

# A failure recorded before the current service process started describes a
# dead launch context and must not fail the check.
export SVC_STALE=yes
write_internal_cfg '2099-01-01T00:00:00+00:00'
write_error_log '2020-01-01T00:00:00+01:00' "$(( now_epoch - 7200 )).0"
export OFFLINE_COUNT=200
svc_run 'pre-restart failure with backlog warns' 0 up
svc_assert 'pre-restart backlog' 'drains on the next activity burst'
[[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail 'pre-restart failure recorded a failure'

export OFFLINE_COUNT=0
svc_run 'pre-restart failure without backlog skips' 0 up
svc_assert 'pre-restart skip' 'no failure recorded since the service started'
export SVC_STALE=no

print -r -- 'PASS: WakaTime project-detection and service send-state checks'
