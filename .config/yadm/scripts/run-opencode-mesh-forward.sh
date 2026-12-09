#!/bin/sh
# Forward the NetBird mesh IP's OpenCode port to the loopback service.
#
# launchd supplies no shell environment, and the NetBird IP only exists while
# the client is connected. The wrapper waits for the IP, starts socat bound
# to it, and watches for changes: netbird can reassign the IP, and a stale
# bind would otherwise leave the phone pointed at a dead address.
#
# The service itself stays on loopback (127.0.0.1), so it starts without
# netbird and nothing beyond the mesh IP is exposed. Runtime messages land
# in $XDG_STATE_HOME/opencode-mesh-forward/forward.log.
#
# Test knobs: MESH_FORWARD_PORT, MESH_FORWARD_NETBIRD, MESH_FORWARD_SOCAT,
# MESH_FORWARD_POLL, MESH_FORWARD_MAX_WAIT, MESH_FORWARD_WATCH,
# MESH_FORWARD_MAX_WATCH (0 = watch forever).
set -eu
umask 077

state_home=${XDG_STATE_HOME:-"$HOME/.local/state"}
port=${MESH_FORWARD_PORT:-49374}
poll=${MESH_FORWARD_POLL:-5}
max_wait=${MESH_FORWARD_MAX_WAIT:-600}
watch=${MESH_FORWARD_WATCH:-60}
max_watch=${MESH_FORWARD_MAX_WATCH:-0}

log_dir="$state_home/opencode-mesh-forward"
mkdir -p "$log_dir"
log="$log_dir/forward.log"
# Cap each launch's log history; launchd restarts the wrapper if it fails.
if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 10485760 ]; then
  mv -f "$log" "$log.previous"
fi
exec >> "$log" 2>&1

netbird_bin=${MESH_FORWARD_NETBIRD:-}
if [ -z "$netbird_bin" ]; then
  netbird_bin=$(command -v netbird 2>/dev/null || true)
fi
if [ -z "$netbird_bin" ]; then
  for candidate in /Applications/NetBird.app/Contents/MacOS/netbird \
                   /usr/local/bin/netbird /opt/homebrew/bin/netbird; do
    if [ -x "$candidate" ]; then netbird_bin=$candidate; break; fi
  done
fi
if [ -z "$netbird_bin" ]; then
  echo 'opencode-mesh-forward: netbird CLI not found'
  exit 1
fi

socat_bin=${MESH_FORWARD_SOCAT:-socat}
command -v "$socat_bin" >/dev/null 2>&1 || {
  echo 'opencode-mesh-forward: socat not found (brew install socat)'
  exit 1
}

mesh_ip() {
  "$netbird_bin" status 2>/dev/null | sed -n 's/.*NetBird IP: \([0-9.]*\).*/\1/p'
}

elapsed=0
ip=
while :; do
  ip=$(mesh_ip)
  [ -n "$ip" ] && break
  [ "$elapsed" -lt "$max_wait" ] || {
    echo "opencode-mesh-forward: no NetBird IP after ${max_wait}s"
    exit 1
  }
  sleep "$poll"
  elapsed=$((elapsed + poll))
done

# A wrapper killed with SIGKILL can leave its socat holding the bind.
pkill -f "TCP-LISTEN:$port,bind=$ip," 2>/dev/null || true

echo "opencode-mesh-forward: forwarding $ip:$port -> 127.0.0.1:$port"
"$socat_bin" "TCP-LISTEN:$port,bind=$ip,fork,reuseaddr" "TCP:127.0.0.1:$port" &
socat_pid=$!
trap 'kill "$socat_pid" 2>/dev/null' EXIT
trap 'exit 1' TERM INT

watched=0
while :; do
  sleep "$watch"
  if ! kill -0 "$socat_pid" 2>/dev/null; then
    echo 'opencode-mesh-forward: socat exited'
    exit 1
  fi
  current=$(mesh_ip)
  if [ "$current" != "$ip" ]; then
    echo "opencode-mesh-forward: NetBird IP changed (${ip:-none} -> ${current:-none}); restarting"
    exit 1
  fi
  if [ "$max_watch" -gt 0 ]; then
    watched=$((watched + 1))
    [ "$watched" -lt "$max_watch" ] || exit 0
  fi
done
