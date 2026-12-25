#!/bin/sh
# Keep the work Mac awake briefly after local inference activity on AC power.
#
# Polls the local Splash inference server's Prometheus /metrics endpoint on
# loopback and holds a single `caffeinate -i -w $$ -t <linger>`
# (PreventUserIdleSystemSleep) assertion while requests are in flight and for
# ~5 minutes after the last request completes. On battery power, any active assertion
# is released immediately.
#
# Runtime messages land in $XDG_STATE_HOME/local-inference-awake/awake.log.
#
# Test knobs: LOCAL_INFERENCE_AWAKE_METRICS_URL, LOCAL_INFERENCE_AWAKE_IDLE_POLL,
# LOCAL_INFERENCE_AWAKE_ACTIVE_POLL, LOCAL_INFERENCE_AWAKE_LINGER,
# LOCAL_INFERENCE_AWAKE_CURL_TIMEOUT, LOCAL_INFERENCE_AWAKE_KEYCHAIN_SERVICE,
# LOCAL_INFERENCE_AWAKE_KEYCHAIN_ACCOUNT, LOCAL_INFERENCE_AWAKE_MAX_ITERATIONS,
# LOCAL_INFERENCE_AWAKE_PMSET, LOCAL_INFERENCE_AWAKE_SECURITY,
# LOCAL_INFERENCE_AWAKE_CURL, LOCAL_INFERENCE_AWAKE_CAFFEINATE.
set -eu
umask 077

state_home=${XDG_STATE_HOME:-"$HOME/.local/state"}
metrics_url=${LOCAL_INFERENCE_AWAKE_METRICS_URL:-http://127.0.0.1:8000/metrics}
idle_poll=${LOCAL_INFERENCE_AWAKE_IDLE_POLL:-5}
active_poll=${LOCAL_INFERENCE_AWAKE_ACTIVE_POLL:-2}
linger=${LOCAL_INFERENCE_AWAKE_LINGER:-300}
curl_timeout=${LOCAL_INFERENCE_AWAKE_CURL_TIMEOUT:-2}
keychain_service=${LOCAL_INFERENCE_AWAKE_KEYCHAIN_SERVICE:-Splash}
keychain_account=${LOCAL_INFERENCE_AWAKE_KEYCHAIN_ACCOUNT:-API key}
max_iterations=${LOCAL_INFERENCE_AWAKE_MAX_ITERATIONS:-0}

pmset_bin=${LOCAL_INFERENCE_AWAKE_PMSET:-pmset}
security_bin=${LOCAL_INFERENCE_AWAKE_SECURITY:-security}
curl_bin=${LOCAL_INFERENCE_AWAKE_CURL:-curl}
caffeinate_bin=${LOCAL_INFERENCE_AWAKE_CAFFEINATE:-caffeinate}

half_linger=$((linger / 2))
[ "$half_linger" -ge 1 ] || half_linger=1

log_dir="$state_home/local-inference-awake"
mkdir -p "$log_dir"
log="$log_dir/awake.log"
# Cap each launch's log history; launchd restarts the wrapper if it fails.
if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 10485760 ]; then
  mv -f "$log" "$log.previous"
fi
exec >> "$log" 2>&1

for bin in "$pmset_bin" "$curl_bin" "$caffeinate_bin"; do
  command -v "$bin" >/dev/null 2>&1 || {
    echo "local-inference-awake: required command not found: $bin"
    exit 1
  }
done

caffeinate_pid=
assertion_expires=0
api_key=
auth_warned=0
prev_done=
was_in_flight=0
power_state=

stop_caffeinate() {
  reason=${1:-}
  if [ -n "$caffeinate_pid" ]; then
    kill "$caffeinate_pid" 2>/dev/null || true
    wait "$caffeinate_pid" 2>/dev/null || true
    caffeinate_pid=
    assertion_expires=0
    if [ -n "$reason" ]; then
      echo "local-inference-awake: released PreventUserIdleSystemSleep ($reason)"
    fi
  fi
}

refresh_caffeinate() {
  now=$1
  old_pid=$caffeinate_pid
  # Start the replacement before stopping the previous child so there is no
  # gap between assertions. -t guarantees kernel-side release if this loop stalls.
  "$caffeinate_bin" -i -w "$$" -t "$linger" &
  caffeinate_pid=$!
  assertion_expires=$((now + linger))
  if [ -n "$old_pid" ]; then
    kill "$old_pid" 2>/dev/null || true
    wait "$old_pid" 2>/dev/null || true
  else
    echo "local-inference-awake: acquired PreventUserIdleSystemSleep for ${linger}s"
  fi
}

trap 'stop_caffeinate "exit"' EXIT
trap 'exit 0' TERM INT

on_ac_power() {
  batt=$("$pmset_bin" -g batt 2>/dev/null) || return 1
  case $batt in
    *"'AC Power'"*) return 0 ;;
    *) return 1 ;;
  esac
}

load_api_key() {
  if [ -n "$api_key" ]; then
    return 0
  fi
  if ! command -v "$security_bin" >/dev/null 2>&1; then
    return 1
  fi
  key=$("$security_bin" find-generic-password -s "$keychain_service" -a "$keychain_account" -w 2>/dev/null) || return 1
  key=$(printf '%s' "$key" | tr -d '\r\n')
  [ -n "$key" ] || return 1
  api_key=$key
  return 0
}

fetch_metrics() {
  if [ -n "$api_key" ]; then
    # Pass the Bearer header on stdin (-H @-) so the token never appears in ps
    # and does not undergo curl config-file quoting.
    printf 'Authorization: Bearer %s\n' "$api_key" \
      | "$curl_bin" -sS --max-time "$curl_timeout" -H @- -w '\n%{http_code}' "$metrics_url" 2>/dev/null
  else
    "$curl_bin" -sS --max-time "$curl_timeout" -w '\n%{http_code}' "$metrics_url" 2>/dev/null
  fi
}

parse_metrics() {
  awk '
    /^splash_transport_pending / { in_flight += int($2) }
    /^splash_frontend_active / { in_flight += int($2) }
    /^splash_frontend_waiting / { in_flight += int($2) }
    /^splash_requests_(completed|cancelled|timed_out|failed)_total / {
      done += int($2)
      has_done = 1
    }
    END { printf "%d %d %d\n", in_flight + 0, done + 0, has_done + 0 }
  '
}

iterations=0
while :; do
  # Reap an assertion whose kernel -t timeout elapsed naturally.
  if [ -n "$caffeinate_pid" ] && ! kill -0 "$caffeinate_pid" 2>/dev/null; then
    wait "$caffeinate_pid" 2>/dev/null || true
    caffeinate_pid=
    assertion_expires=0
    echo "local-inference-awake: PreventUserIdleSystemSleep expired"
  fi

  if ! on_ac_power; then
    if [ "$power_state" != "battery" ]; then
      power_state=battery
      echo "local-inference-awake: on battery power; sleep linger paused"
    fi
    stop_caffeinate "battery power"
    prev_done=
    was_in_flight=0
    sleep_for=$idle_poll
  else
    if [ "$power_state" != "ac" ]; then
      power_state=ac
      echo "local-inference-awake: on AC power; watching $metrics_url"
    fi

    load_api_key || true
    response=$(fetch_metrics || true)
    http_code=$(printf '%s\n' "$response" | tail -n 1)

    # On 401, clear the cached token, re-read Keychain once, and retry.
    if [ "$http_code" = "401" ]; then
      api_key=
      if load_api_key; then
        response=$(fetch_metrics || true)
        http_code=$(printf '%s\n' "$response" | tail -n 1)
      fi
      if [ "$http_code" = "401" ] && [ "$auth_warned" -eq 0 ]; then
        auth_warned=1
        echo "local-inference-awake: /metrics returned 401; check Keychain item '$keychain_service' ($keychain_account)"
      fi
    fi

    now=
    if [ "$http_code" = "200" ]; then
      auth_warned=0
      metrics_body=$(printf '%s\n' "$response" | sed '$d')
      parsed=$(printf '%s\n' "$metrics_body" | parse_metrics)
      IFS=' ' read -r in_flight done_count has_done <<EOF
$parsed
EOF
      in_flight=${in_flight:-0}
      done_count=${done_count:-0}
      has_done=${has_done:-0}

      need_refresh=0

      # Only update prev_done when the native engine returned counter lines
      # (a >50ms prefill probe can temporarily omit them).
      if [ "$has_done" -eq 1 ]; then
        if [ -z "$prev_done" ]; then
          prev_done=$done_count
        elif [ "$done_count" -gt "$prev_done" ]; then
          need_refresh=1
          prev_done=$done_count
        elif [ "$done_count" -lt "$prev_done" ]; then
          prev_done=$done_count
          if [ "$done_count" -gt 0 ]; then
            need_refresh=1
          fi
        fi
      fi

      if [ "$in_flight" -gt 0 ]; then
        was_in_flight=1
        if [ -z "$caffeinate_pid" ]; then
          need_refresh=1
        else
          now=$(date +%s)
          remaining=$((assertion_expires - now))
          if [ "$remaining" -le "$half_linger" ]; then
            need_refresh=1
          fi
        fi
      elif [ "$was_in_flight" -eq 1 ]; then
        # Request(s) just finished: start a full linger window from completion.
        need_refresh=1
        was_in_flight=0
      fi

      if [ "$need_refresh" -eq 1 ]; then
        [ -n "$now" ] || now=$(date +%s)
        refresh_caffeinate "$now"
      fi
    fi

    # Release explicitly once our tracked deadline has passed (covers test stubs
    # and ensures timely cleanup alongside caffeinate's own -t timeout).
    if [ -n "$caffeinate_pid" ]; then
      [ -n "$now" ] || now=$(date +%s)
      if [ "$now" -ge "$assertion_expires" ]; then
        stop_caffeinate "linger expired"
      fi
    fi

    if [ "$was_in_flight" -gt 0 ] || [ -n "$caffeinate_pid" ]; then
      sleep_for=$active_poll
    else
      sleep_for=$idle_poll
    fi
  fi

  if [ "$max_iterations" -gt 0 ]; then
    iterations=$((iterations + 1))
    [ "$iterations" -lt "$max_iterations" ] || exit 0
  fi

  sleep "$sleep_for"
done
