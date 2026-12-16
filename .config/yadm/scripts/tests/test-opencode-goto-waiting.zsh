#!/usr/bin/env zsh

# Verify opencode-goto-waiting primary tmux path, OpenCode server fallback,
# TUI socket directory matching, exit-6 reporting, service.json gating, and
# stale @opencode-tui-target-* cleanup.
emulate -LR zsh
setopt err_exit pipefail

scripts=${0:A:h:h}
root=${scripts:h:h:h}
navigator="$root/.local/bin/opencode-goto-waiting"

source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox bash curl jq python3 sleep tmux
zmodload zsh/zpty

typeset -a mock_pids=()
tmux_socket="$TEST_SANDBOX/t.sock"
real_tmux="$TEST_SANDBOX/bin/tmux"

cleanup() {
  local pid
  for pid in "${mock_pids[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  env -u TMUX "$real_tmux" -S "$tmux_socket" kill-server 2>/dev/null || true
  zpty -d 2>/dev/null || true
  test_cleanup
}
trap cleanup EXIT

# Isolate tmux commands from any outer TMUX environment.
cat > "$TEST_SANDBOX/bin/tmux-iso" <<SCRIPT
#!/bin/sh
exec env -u TMUX '$real_tmux' -S '$tmux_socket' "\$@"
SCRIPT
chmod +x "$TEST_SANDBOX/bin/tmux-iso"
tmux_iso="$TEST_SANDBOX/bin/tmux-iso"

# Stub osascript so tests never touch System Events or iTerm2.
test_stub osascript <<'SCRIPT'
#!/bin/sh
exit 0
SCRIPT

# Start a tiny Unix-domain HTTP mock server for opencode-tmux-indicator sockets.
cat > "$TEST_SANDBOX/mock_socket.py" <<'PY'
import http.server
import json
import os
import socketserver
import sys

sock_path, directory, waiting_json, log_path = sys.argv[1:5]
waiting = json.loads(waiting_json)
if os.path.exists(sock_path):
    os.unlink(sock_path)


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def _send(self, status, body):
        payload = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path == "/waiting":
            self._send(200, json.dumps(waiting))
        elif self.path == "/info":
            self._send(200, json.dumps({"directory": directory, "waiting": waiting}))
        else:
            self._send(404, "false")

    def do_POST(self):
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write(f"POST {self.path}\n")
        if self.path.startswith("/select/") or self.path.startswith("/open/"):
            self._send(200, "true")
        else:
            self._send(404, "false")


class UnixHTTPServer(socketserver.UnixStreamServer):
    allow_reuse_address = True


with UnixHTTPServer(sock_path, Handler) as server:
    server.serve_forever()
PY

start_socket() {
  local sock=$1 dir=$2 waiting_json=$3 log_file=$4
  python3 "$TEST_SANDBOX/mock_socket.py" "$sock" "$dir" "$waiting_json" "$log_file" &
  mock_pids+=($!)
  repeat 50; do
    [[ -S $sock ]] && return 0
    sleep 0.05
  done
  test_fail "mock socket did not appear: $sock"
}

# Create isolated tmux server with two sessions and attach one zpty client.
"$tmux_iso" -f /dev/null new-session -d -s alpha 'sleep 120'
"$tmux_iso" new-session -d -s beta 'sleep 120'

# Provide a real TERM so tmux attaches cleanly in headless CI (where TERM is unset or dumb).
zpty client "env -u TMUX TERM=xterm-256color ${(q)tmux_iso} attach-session -t alpha"
client_tty=
repeat 50; do
  client_tty=$("$tmux_iso" list-clients -F '#{client_tty}' 2>/dev/null | head -n 1 || true)
  [[ -n $client_tty ]] && break
  sleep 0.05
done
if [[ -z $client_tty ]]; then
  zpty_out=
  zpty -r -t client zpty_out 2>/dev/null || true
  test_fail "tmux client failed to attach${zpty_out:+: ${zpty_out//$'\r'/}}"
fi

alpha_window=$("$tmux_iso" list-windows -t alpha -F '#{window_id}')
alpha_pane=$("$tmux_iso" list-panes -t alpha:0 -F '#{pane_id}')
beta_window=$("$tmux_iso" list-windows -t beta -F '#{window_id}')
beta_pane=$("$tmux_iso" list-panes -t beta:0 -F '#{pane_id}')

sock_alpha="$TEST_SANDBOX/a.sock"
sock_beta="$TEST_SANDBOX/b.sock"
log_alpha="$TEST_SANDBOX/a.log"
log_beta="$TEST_SANDBOX/b.log"
start_socket "$sock_alpha" "/repo/alpha" '["ses_primary"]' "$log_alpha"
start_socket "$sock_beta" "/repo/beta" '[]' "$log_beta"

# Mock opencode binary driven by scenario environment variable.
opencode_log="$TEST_SANDBOX/opencode.log"
opencode_mock="$TEST_SANDBOX/bin/opencode-mock"
cat > "$opencode_mock" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "$*" >> "$OPENCODE_LOG"
[[ $1 == "api" && $2 == "get" ]] || exit 1
endpoint=$3
case "${OPENCODE_SCENARIO:-}" in
  matched)
    case "$endpoint" in
      /api/session/active)
        printf '{"data":{"ses_form":{"type":"running"},"ses_perm":{"type":"running"},"ses_busy":{"type":"running"},"ses_idle":{"type":"idle"}}}\n'
        ;;
      /api/session/ses_form/form)
        printf '{"data":[{"id":"frm_1"}]}\n'
        ;;
      /api/session/ses_perm/form)
        printf '{"data":[]}\n'
        ;;
      /api/session/ses_perm/permission)
        printf '{"data":[{"id":"per_1"}]}\n'
        ;;
      /api/session/ses_busy/form|/api/session/ses_busy/permission)
        printf '{"data":[]}\n'
        ;;
      /api/session/ses_form)
        printf '{"data":{"title":"Form session","location":{"directory":"/repo/beta"}}}\n'
        ;;
      /api/session/ses_perm)
        printf '{"data":{"title":"Perm session","location":{"directory":"/repo/alpha"}}}\n'
        ;;
      *)
        exit 1
        ;;
    esac
    ;;
  unmatched)
    case "$endpoint" in
      /api/session/active)
        printf '{"data":{"ses_orphan_b":{"type":"running"},"ses_orphan_a":{"type":"running"}}}\n'
        ;;
      /api/session/ses_orphan_b/form)
        printf '{"data":[{"id":"frm_b"}]}\n'
        ;;
      /api/session/ses_orphan_a/form)
        printf '{"data":[]}\n'
        ;;
      /api/session/ses_orphan_a/permission)
        printf '{"data":[{"id":"per_a"}]}\n'
        ;;
      /api/session/ses_orphan_b)
        printf '{"data":{"title":"Zebra task","location":{"directory":"/repo/unmatched"}}}\n'
        ;;
      /api/session/ses_orphan_a)
        printf '{"data":{"title":"Alpha | task","location":{"directory":"/repo/other/"}}}\n'
        ;;
      *)
        exit 1
        ;;
    esac
    ;;
  *)
    exit 1
    ;;
esac
SCRIPT
chmod +x "$opencode_mock"

service_json="$TEST_SANDBOX/service.json"
printf '{"pid":%d}\n' "$$" > "$service_json"

# 1. Primary tmux @opencode-waiting path skips OPENCODE_BIN completely.
"$tmux_iso" set-option -w -t "$alpha_window" @opencode-waiting 1
"$tmux_iso" set-option -p -t "$alpha_pane" @opencode-waiting-target-1 "$sock_alpha"
rm -f "$opencode_log" "$log_alpha"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=matched \
  test_expect_status 'primary tmux waiting path' 0 "$navigator"

output=$(<"$TEST_SANDBOX/output")
test_assert_equal 'primary output' "${client_tty}|alpha:0|${alpha_window}|${alpha_pane}|ses_primary" "$output"
test_assert_equal 'primary socket POST' 'POST /select/ses_primary' "$(<"$log_alpha")"
[[ ! -e $opencode_log ]] || test_fail 'primary path unexpectedly called OPENCODE_BIN'
print 'PASS: primary tmux waiting path skips OpenCode server'

# Clear primary waiting markers before testing fallback scenarios.
"$tmux_iso" set-option -p -u -t "$alpha_pane" @opencode-waiting-target-1
"$tmux_iso" set-option -w -u -t "$alpha_window" @opencode-waiting
"$tmux_iso" set-option -g -u @opencode-goto-cursor 2>/dev/null || true

# 2. Server fallback discovers form & permission waits, matches TUIs, and cycles via POST /open.
"$tmux_iso" set-option -p -t "$alpha_pane" @opencode-tui-target-1 "$sock_alpha"
"$tmux_iso" set-option -p -t "$beta_pane" @opencode-tui-target-1 "$sock_beta"
rm -f "$opencode_log" "$log_alpha" "$log_beta"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=matched \
  test_expect_status 'fallback matches alpha permission session' 0 "$navigator"

output=$(<"$TEST_SANDBOX/output")
test_assert_equal 'fallback alpha output' "${client_tty}|alpha:0|${alpha_window}|${alpha_pane}|ses_perm" "$output"
test_assert_equal 'fallback alpha socket POST' 'POST /open/ses_perm' "$(<"$log_alpha")"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=matched \
  test_expect_status 'fallback cycles to beta form session' 0 "$navigator"

output=$(<"$TEST_SANDBOX/output")
test_assert_equal 'fallback beta output' "${client_tty}|beta:0|${beta_window}|${beta_pane}|ses_form" "$output"
test_assert_equal 'fallback beta socket POST' 'POST /open/ses_form' "$(<"$log_beta")"
current_session=$("$tmux_iso" list-clients -F '#{client_session}' | head -n 1)
test_assert_equal 'client switched to beta' 'beta' "$current_session"
print 'PASS: server fallback matches running TUIs and opens form/permission sessions'

# 3. Server fallback with no matching TUI prints sorted title|directory|session_id and exits 6.
TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'unmatched orphaned sessions exit 6' 6 "$navigator"

output=$(<"$TEST_SANDBOX/output")
expected=$'Alpha / task|/repo/other|ses_orphan_a\nZebra task|/repo/unmatched|ses_orphan_b'
test_assert_equal 'unmatched exit-6 output' "$expected" "$output"
print 'PASS: unmatched server waiting sessions report via exit 6'

# 4. Missing or dead service.json PID skips OPENCODE_BIN and exits 3.
rm -f "$opencode_log"
TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$TEST_SANDBOX/missing.json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'missing service.json exits 3' 3 "$navigator"
[[ ! -e $opencode_log ]] || test_fail 'missing service.json unexpectedly called OPENCODE_BIN'

true &
dead_pid=$!
wait "$dead_pid"
dead_service_json="$TEST_SANDBOX/dead-service.json"
printf '{"pid":%d}\n' "$dead_pid" > "$dead_service_json"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$dead_service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'dead service.json PID exits 3' 3 "$navigator"
[[ ! -e $opencode_log ]] || test_fail 'dead service.json PID unexpectedly called OPENCODE_BIN'
print 'PASS: missing or dead service.json PID skips OpenCode CLI'

# 5. Stale @opencode-tui-target-* preserved on --dry-run and removed on normal run.
"$tmux_iso" set-option -p -t "$alpha_pane" @opencode-tui-target-stale "$TEST_SANDBOX/dead.sock"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'dry-run preserves stale TUI target' 6 "$navigator" --dry-run

stale_after_dry=$("$tmux_iso" show-option -pqv -t "$alpha_pane" @opencode-tui-target-stale)
test_assert_equal 'stale option preserved on dry-run' "$TEST_SANDBOX/dead.sock" "$stale_after_dry"

TMUX_BIN="$tmux_iso" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'normal run cleans stale TUI target' 6 "$navigator"

stale_after_run=$("$tmux_iso" show-option -pqv -t "$alpha_pane" @opencode-tui-target-stale)
test_assert_equal 'stale option removed on normal run' '' "$stale_after_run"
print 'PASS: stale @opencode-tui-target-* cleanup respects --dry-run'

# 6. Without a running tmux server, server fallback still reports waiting sessions via exit 6.
tmux_down="$TEST_SANDBOX/bin/tmux-down"
cat > "$tmux_down" <<'SCRIPT'
#!/bin/sh
exit 1
SCRIPT
chmod +x "$tmux_down"

TMUX_BIN="$tmux_down" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'server fallback works without tmux' 6 "$navigator"

output=$(<"$TEST_SANDBOX/output")
test_assert_equal 'no-tmux exit-6 output' "$expected" "$output"

rm -f "$opencode_log"
TMUX_BIN="$tmux_down" OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$TEST_SANDBOX/missing.json" \
  OPENCODE_LOG="$opencode_log" OPENCODE_SCENARIO=unmatched \
  test_expect_status 'no tmux and no service exits 3' 3 "$navigator"
[[ ! -e $opencode_log ]] || test_fail 'no-tmux missing service.json unexpectedly called OPENCODE_BIN'
print 'PASS: server fallback works when tmux is not running'
