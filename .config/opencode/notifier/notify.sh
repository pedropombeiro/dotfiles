#!/bin/bash
# opencode-notifier custom command script
# Called by opencode-notifier when minDuration threshold is met.
# Delegates to Hammerspoon's HTTP server for native macOS notifications
# with click-to-focus support for the originating tmux pane.
#
# Args: --event <event> --message <message> --title <title> --session <session ID>

HAMMERSPOON_PORT=${HAMMERSPOON_PORT:-18990}
GRACE_PERIOD=${GRACE_PERIOD:-2}
TMUX_BIN=${TMUX_BIN:-tmux}

EVENT=""
MESSAGE=""
TITLE_OVERRIDE=""
SESSION_ID=""

while [[ $# -gt 0 ]]; do
  case "$1" in
  --event)
    EVENT="$2"
    shift 2
    ;;
  --message)
    MESSAGE="$2"
    shift 2
    ;;
  --title)
    TITLE_OVERRIDE="$2"
    shift 2
    ;;
  --session)
    SESSION_ID="$2"
    shift 2
    ;;
  *) shift ;;
  esac
done

TITLE="${TITLE_OVERRIDE:-OpenCode}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ICON="$SCRIPT_DIR/icon.png"

# Echoes "PANE SOCKET" for the first pane whose opencode-tmux-indicator socket lists the
# session as waiting. Every TUI in a directory can host the session as a tab, so the
# notification click selects the tab through the socket before focusing the pane.
waiting_pane_for_session() {
  local session_id=$1 pane_id option socket
  while IFS= read -r pane_id; do
    while read -r option _; do
      [[ $option == @opencode-waiting-target-* ]] || continue
      socket=$("$TMUX_BIN" show-option -pqv -t "$pane_id" "$option" 2>/dev/null)
      [[ -S $socket ]] || continue
      if curl --silent --fail --max-time 1 --unix-socket "$socket" http://localhost/waiting 2>/dev/null |
        grep -qF "\"$session_id\""; then
        printf '%s %s\n' "$pane_id" "$socket"
        return 0
      fi
    done < <("$TMUX_BIN" show-options -p -t "$pane_id" 2>/dev/null)
  done < <("$TMUX_BIN" list-panes -a -F '#{pane_id}' 2>/dev/null)
  return 1
}

resolve_opencode_bin() {
  if [[ -n ${OPENCODE_BIN:-} ]]; then
    [[ -x $OPENCODE_BIN ]] && {
      printf '%s\n' "$OPENCODE_BIN"
      return 0
    }
    return 1
  fi

  local candidate
  if candidate=$(command -v opencode 2>/dev/null) && [[ -x $candidate ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi

  for candidate in "$HOME/.local/share/mise/shims/opencode" "/opt/homebrew/bin/opencode"; do
    if [[ -x $candidate ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  return 1
}

session_has_pending_endpoint() {
  local opencode_bin=$1 endpoint=$2 payload
  payload=$("$opencode_bin" api get "$endpoint" 2>/dev/null) || return 1
  jq -e '(.data | type == "array") and (.data | length > 0)' <<<"$payload" >/dev/null 2>&1
}

# Checks whether the running OpenCode server still has a pending permission or form for
# a session not hosted by any tmux TUI (for example, one open in OpenCode Desktop).
server_session_waiting() {
  local session_id=$1 service_json service_pid opencode_bin
  [[ $session_id =~ ^ses[a-zA-Z0-9_-]+$ ]] || return 1

  service_json=${OPENCODE_SERVICE_JSON:-${XDG_STATE_HOME:-$HOME/.local/state}/opencode/service.json}
  service_pid=
  if [[ -r $service_json ]]; then
    service_pid=$(jq -r '.pid // empty' "$service_json" 2>/dev/null || true)
  fi
  [[ $service_pid =~ ^[0-9]+$ ]] && kill -0 "$service_pid" 2>/dev/null || return 1

  opencode_bin=$(resolve_opencode_bin) || return 1

  local first=form second=permission
  if [[ $EVENT == "permission" ]]; then
    first=permission
    second=form
  fi

  session_has_pending_endpoint "$opencode_bin" "/api/session/$session_id/$first" && return 0
  session_has_pending_endpoint "$opencode_bin" "/api/session/$session_id/$second" && return 0
  return 1
}

# Wait briefly — the user may have already returned to the terminal,
# in which case the notification is unnecessary.
sleep "$GRACE_PERIOD"

PANE=""
SOCKET=""
if [[ -n "$SESSION_ID" ]]; then
  if "$TMUX_BIN" list-sessions &>/dev/null && TARGET=$(waiting_pane_for_session "$SESSION_ID"); then
    # The OpenCode 2 server runs this script, so $TMUX_PANE is the pane that started the
    # server, not the pane showing this session. Target the TUI pane hosting it.
    read -r PANE SOCKET <<<"$TARGET"
  elif ! server_session_waiting "$SESSION_ID"; then
    exit 0
  fi
elif [[ -n "${TMUX_PANE:-}" ]]; then
  # No session ID: fall back to the pane-wide flag set by the opencode tmux integration.
  PANE="$TMUX_PANE"
  STILL_WAITING=$("$TMUX_BIN" show-option -wqv -t "$TMUX_PANE" @opencode-waiting 2>/dev/null)
  [[ "$STILL_WAITING" != "1" ]] && exit 0
fi

# curl percent-encodes each value as UTF-8 bytes, so emoji and accents survive.
curl -sfG "http://localhost:${HAMMERSPOON_PORT}/" \
  --data-urlencode "action=notify" \
  --data-urlencode "event=${EVENT}" \
  --data-urlencode "message=${MESSAGE}" \
  --data-urlencode "title=${TITLE}" \
  --data-urlencode "pane=${PANE}" \
  --data-urlencode "socket=${SOCKET}" \
  --data-urlencode "session=${SESSION_ID}" \
  --data-urlencode "icon=${ICON}"
