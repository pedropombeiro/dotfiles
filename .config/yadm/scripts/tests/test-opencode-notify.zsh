#!/usr/bin/env zsh

# Verify notify.sh routes TUI sessions with pane+socket, falls back to the
# OpenCode server for OpenCode Desktop sessions (with or without tmux), clears
# any inherited TMUX_PANE on Desktop fallback, and skips answered sessions.
emulate -LR zsh
setopt err_exit pipefail

scripts=${0:A:h:h}
root=${scripts:h:h:h}
notifier="$root/.config/opencode/notifier/notify.sh"

source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox bash curl jq python3 sleep tmux

typeset -a mock_pids=()
tmux_socket="$TEST_SANDBOX/t.sock"
real_tmux="$TEST_SANDBOX/bin/tmux"

cleanup() {
  local pid
  for pid in "${mock_pids[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  env -u TMUX "$real_tmux" -S "$tmux_socket" kill-server 2>/dev/null || true
  test_cleanup
}
trap cleanup EXIT

cat > "$TEST_SANDBOX/bin/tmux-iso" <<SCRIPT
#!/bin/sh
exec env -u TMUX '$real_tmux' -S '$tmux_socket' "\$@"
SCRIPT
chmod +x "$TEST_SANDBOX/bin/tmux-iso"
tmux_iso="$TEST_SANDBOX/bin/tmux-iso"

tmux_down="$TEST_SANDBOX/bin/tmux-down"
cat > "$tmux_down" <<'SCRIPT'
#!/bin/sh
exit 1
SCRIPT
chmod +x "$tmux_down"

# Stub Hammerspoon HTTP server on an ephemeral localhost port.
hs_port_file="$TEST_SANDBOX/hs.port"
hs_log="$TEST_SANDBOX/hs.log"
cat > "$TEST_SANDBOX/mock_hs.py" <<'PY'
import http.server
import json
import socketserver
import sys
import urllib.parse

port_file, log_path = sys.argv[1:3]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        params = {k: v[0] for k, v in urllib.parse.parse_qs(parsed.query, keep_blank_values=True).items()}
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(params, sort_keys=True) + "\n")
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"ok")


class FastTCPServer(socketserver.TCPServer):
    allow_reuse_address = True


with FastTCPServer(("127.0.0.1", 0), Handler) as server:
    with open(port_file, "w", encoding="utf-8") as fh:
        fh.write(str(server.server_address[1]))
    server.serve_forever()
PY

python3 "$TEST_SANDBOX/mock_hs.py" "$hs_port_file" "$hs_log" &
mock_pids+=($!)
repeat 50; do
  [[ -s $hs_port_file ]] && break
  sleep 0.05
done
[[ -s $hs_port_file ]] || test_fail 'mock Hammerspoon server did not start'
hs_port=$(<"$hs_port_file")

# Start a Unix-domain HTTP mock server for opencode-tmux-indicator.
cat > "$TEST_SANDBOX/mock_socket.py" <<'PY'
import http.server
import json
import os
import socketserver
import sys

sock_path, waiting_json = sys.argv[1:3]
waiting = json.loads(waiting_json)
if os.path.exists(sock_path):
    os.unlink(sock_path)


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        payload = json.dumps(waiting).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


class UnixHTTPServer(socketserver.UnixStreamServer):
    allow_reuse_address = True


with UnixHTTPServer(sock_path, Handler) as server:
    server.serve_forever()
PY

"$tmux_iso" -f /dev/null new-session -d -s alpha 'sleep 120'
alpha_pane=$("$tmux_iso" list-panes -t alpha:0 -F '#{pane_id}')

sock_alpha="$TEST_SANDBOX/a.sock"
python3 "$TEST_SANDBOX/mock_socket.py" "$sock_alpha" '["ses_tui"]' &
mock_pids+=($!)
repeat 50; do
  [[ -S $sock_alpha ]] && break
  sleep 0.05
done
[[ -S $sock_alpha ]] || test_fail 'mock indicator socket did not appear'
"$tmux_iso" set-option -p -t "$alpha_pane" @opencode-waiting-target-1 "$sock_alpha"

# Mock opencode binary for server-side waiting checks.
opencode_log="$TEST_SANDBOX/opencode.log"
opencode_mock="$TEST_SANDBOX/bin/opencode-mock"
cat > "$opencode_mock" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "$*" >> "$OPENCODE_LOG"
[[ $1 == "api" && $2 == "get" ]] || exit 1
case "$3" in
  /api/session/ses_desktop_perm/permission)
    printf '{"data":[{"id":"per_1"}]}\n'
    ;;
  /api/session/ses_desktop_form/form)
    printf '{"data":[{"id":"frm_1"}]}\n'
    ;;
  /api/session/*/form|/api/session/*/permission)
    printf '{"data":[]}\n'
    ;;
  *)
    exit 1
    ;;
esac
SCRIPT
chmod +x "$opencode_mock"

service_json="$TEST_SANDBOX/service.json"
printf '{"pid":%d}\n' "$$" > "$service_json"

# 1. TUI waiting session passes pane and socket and skips OPENCODE_BIN.
rm -f "$hs_log" "$opencode_log"
HAMMERSPOON_PORT="$hs_port" GRACE_PERIOD=0 TMUX_BIN="$tmux_iso" TMUX_PANE="%99" \
  OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" OPENCODE_LOG="$opencode_log" \
  test_expect_status 'TUI waiting session notifies' 0 \
  "$notifier" --event permission --message 'Needs approval' --title 'OpenCode' --session ses_tui

test_assert_equal 'TUI notification pane' "$alpha_pane" "$(jq -r '.pane' "$hs_log")"
test_assert_equal 'TUI notification socket' "$sock_alpha" "$(jq -r '.socket' "$hs_log")"
test_assert_equal 'TUI notification session' 'ses_tui' "$(jq -r '.session' "$hs_log")"
[[ ! -e $opencode_log ]] || test_fail 'TUI path unexpectedly called OPENCODE_BIN'
print 'PASS: TUI waiting session routes pane and socket without calling opencode CLI'

# 2. Desktop waiting session while tmux is running clears inherited TMUX_PANE.
rm -f "$hs_log" "$opencode_log"
HAMMERSPOON_PORT="$hs_port" GRACE_PERIOD=0 TMUX_BIN="$tmux_iso" TMUX_PANE="%99" \
  OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" OPENCODE_LOG="$opencode_log" \
  test_expect_status 'Desktop permission session notifies with tmux running' 0 \
  "$notifier" --event permission --message 'Needs approval' --title 'OpenCode' --session ses_desktop_perm

test_assert_equal 'Desktop notification clears pane' '' "$(jq -r '.pane' "$hs_log")"
test_assert_equal 'Desktop notification clears socket' '' "$(jq -r '.socket' "$hs_log")"
test_assert_equal 'Desktop notification session' 'ses_desktop_perm' "$(jq -r '.session' "$hs_log")"
test_assert_equal 'permission event checks permission endpoint first' 'api get /api/session/ses_desktop_perm/permission' "$(<"$opencode_log")"
print 'PASS: Desktop waiting session notifies with empty pane/socket while tmux is running'

# 3. Desktop waiting session when tmux is not running still notifies.
rm -f "$hs_log" "$opencode_log"
HAMMERSPOON_PORT="$hs_port" GRACE_PERIOD=0 TMUX_BIN="$tmux_down" TMUX_PANE="" \
  OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" OPENCODE_LOG="$opencode_log" \
  test_expect_status 'Desktop question session notifies without tmux' 0 \
  "$notifier" --event question --message 'Question' --title 'OpenCode' --session ses_desktop_form

test_assert_equal 'no-tmux notification pane' '' "$(jq -r '.pane' "$hs_log")"
test_assert_equal 'no-tmux notification session' 'ses_desktop_form' "$(jq -r '.session' "$hs_log")"
test_assert_equal 'question event checks form endpoint first' 'api get /api/session/ses_desktop_form/form' "$(<"$opencode_log")"
print 'PASS: Desktop waiting session notifies when tmux is not running'

# 4. Session answered during grace period skips notification.
rm -f "$hs_log" "$opencode_log"
HAMMERSPOON_PORT="$hs_port" GRACE_PERIOD=0 TMUX_BIN="$tmux_iso" TMUX_PANE="%99" \
  OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$service_json" OPENCODE_LOG="$opencode_log" \
  test_expect_status 'answered session exits 0 silently' 0 \
  "$notifier" --event permission --message 'Already answered' --title 'OpenCode' --session ses_answered

[[ ! -e $hs_log ]] || test_fail 'answered session unexpectedly sent a notification'
print 'PASS: answered session skips notification'

# 5. Missing service.json skips OPENCODE_BIN and exits 0 silently.
rm -f "$hs_log" "$opencode_log"
HAMMERSPOON_PORT="$hs_port" GRACE_PERIOD=0 TMUX_BIN="$tmux_down" \
  OPENCODE_BIN="$opencode_mock" OPENCODE_SERVICE_JSON="$TEST_SANDBOX/missing.json" OPENCODE_LOG="$opencode_log" \
  test_expect_status 'missing service.json exits 0 silently' 0 \
  "$notifier" --event permission --message 'No service' --title 'OpenCode' --session ses_desktop_perm

[[ ! -e $hs_log ]] || test_fail 'missing service.json unexpectedly sent a notification'
[[ ! -e $opencode_log ]] || test_fail 'missing service.json unexpectedly called OPENCODE_BIN'
print 'PASS: missing service.json skips opencode CLI and notification'
