#!/usr/bin/env zsh

emulate -LR zsh
setopt errexit pipefail
scripts=${0:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
runner=$scripts/run-otelcol.sh
check=$scripts/checks.d/020-opencode-telemetry.zsh
config=$scripts/../../otelcol/config.yaml
test_sandbox sh chmod mkdir wc mv python3 jq awk grep
trap test_cleanup EXIT

mkdir -p "$XDG_CONFIG_HOME/opencode" "$XDG_CONFIG_HOME/otelcol"
cp "$config" "$XDG_CONFIG_HOME/otelcol/config.yaml"
test_stub mise <<'SH'
#!/bin/sh
printf '%s\n' "$OTELCOL_AUTHORIZATION" > "$XDG_STATE_HOME/auth"
printf '%s\n' "$OTELCOL_STORAGE_DIR" > "$XDG_STATE_HOME/storage"
printf '%s\n' "$@" > "$XDG_STATE_HOME/args"
SH

test_expect_status 'LAN credential optional' 0 sh "$runner"
test_assert_equal 'empty LAN auth' '' "$(cat "$XDG_STATE_HOME/auth")"
test_assert_equal 'private state location' "$XDG_STATE_HOME/otelcol/queue" "$(cat "$XDG_STATE_HOME/storage")"
test_assert_equal 'collector arguments' "$(printf '%s\n' exec -- otelcol-contrib --config "$XDG_CONFIG_HOME/otelcol/config.yaml")" "$(cat "$XDG_STATE_HOME/args")"
print -rn -- 'Authorization=Basic dGVzdDpwYXNz==' > "$XDG_CONFIG_HOME/opencode/otel-headers"
test_expect_status 'credential without final newline' 0 sh "$runner"
test_assert_equal 'Basic value preserved' 'Basic dGVzdDpwYXNz==' "$(cat "$XDG_STATE_HOME/auth")"
print -r -- 'invalid-header' > "$XDG_CONFIG_HOME/opencode/otel-headers"
test_expect_status 'reject malformed credential' 1 sh "$runner"

python3 - "$XDG_STATE_HOME/otelcol" <<'PY'
import os
import stat
import sys
from pathlib import Path

state = Path(sys.argv[1])
for path in (state, state / 'queue', state / 'collector.log'):
    assert stat.S_IMODE(path.stat().st_mode) & 0o077 == 0, path
PY

# Health check stale-counter suggestion and --fix auto-reset.
test_stub uname <<'SH'
#!/bin/sh
echo Darwin
SH
test_stub opencode <<'SH'
#!/bin/sh
case "$*" in
  'service status') exit 0 ;;
  'api post /api/rpc/otel-status/check'*)
    echo '{"output":{"state":"reachable","endpoint":"http://127.0.0.1:4318","protocol":"http/protobuf","hostName":"test-host"}}'
    ;;
  *) exit 1 ;;
esac
SH
test_stub curl <<'SH'
#!/bin/sh
case "$*" in
  *127.0.0.1:8888/metrics*)
    cat "$XDG_STATE_HOME/metrics"
    ;;
  *127.0.0.1:13133*)
    echo '{"status":"Server available"}'
    ;;
  *) exit 1 ;;
esac
SH
test_stub launchctl <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$XDG_STATE_HOME/launchctl.log"
SH

cat > "$XDG_STATE_HOME/metrics" <<'EOF'
otelcol_exporter_queue_size{data_type="metrics"} 0
otelcol_exporter_sent_metric_points{exporter="otlp_http/remote"} 1000
otelcol_exporter_send_failed_metric_points{exporter="otlp_http/remote"} 42
EOF
print -r -- 'old error' > "$XDG_STATE_HOME/otelcol/collector.log"
python3 - "$XDG_STATE_HOME/otelcol/collector.log" <<'PY'
import os, sys, time
old = time.time() - 7200
os.utime(sys.argv[1], (old, old))
PY

test_expect_status 'stale counter warns and suggests restart' 0 zsh -df "$check"
grep -q 'launchctl kickstart -k gui/' "$TEST_SANDBOX/output" || test_fail 'missing restart suggestion for stale counter'
[[ ! -e "$XDG_STATE_HOME/launchctl.log" ]] || test_fail 'non-fix run should not restart relay'

test_expect_status 'stale counter --fix restarts relay' 0 zsh -df "$check" --fix
grep -q 'reset stale local relay error counter of 42' "$TEST_SANDBOX/output" || test_fail 'missing reset confirmation'
grep -q "^kickstart -k gui/$(id -u)/dev.mise.otelcol$" "$XDG_STATE_HOME/launchctl.log" || test_fail 'missing launchctl kickstart call'

rm -f "$XDG_STATE_HOME/launchctl.log"
print -r -- 'recent error' > "$XDG_STATE_HOME/otelcol/collector.log"
test_expect_status 'recent error --fix does not reset counter' 0 zsh -df "$check" --fix
grep -q 'inspect .*collector.log' "$TEST_SANDBOX/output" || test_fail 'missing log inspection warning for recent error'
[[ ! -e "$XDG_STATE_HOME/launchctl.log" ]] || test_fail 'recent error should not auto-restart relay'

print 'PASS: relay launcher, credentials, paths, permissions, and stale-counter checks'
