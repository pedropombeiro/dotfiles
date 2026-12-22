#!/bin/sh
# Forward the home LAN IP's OpenCode port to the loopback service.
#
# A home-LAN fallback for the NetBird mesh path: when the phone is off the
# mesh and both devices share the home network, the phone reaches the
# loopback-only service through this bind. The bind exists only while the
# default-route interface holds an address with the HOME_FORWARD_PREFIX
# (home by default), so the port never appears on office or travel
# networks. The service itself stays on loopback (127.0.0.1).
#
# launchd supplies no shell environment, and the LAN address moves with
# DHCP. The wrapper waits for a matching address, starts socat bound to it,
# and restarts when the address changes, so a stale bind cannot outlive it.
# Runtime messages land in $XDG_STATE_HOME/opencode-home-forward/forward.log,
# and -d -d makes socat record each accepted connection with the peer
# address there.
#
# route and ipconfig live in /sbin and /usr/sbin, so the launchd PATH for
# this agent must include both directories.
#
# Test knobs: HOME_FORWARD_PORT, HOME_FORWARD_PREFIX, HOME_FORWARD_POLL,
# HOME_FORWARD_MAX_WAIT (0 = wait forever for a matching address),
# HOME_FORWARD_WATCH, HOME_FORWARD_MAX_WATCH (0 = watch forever),
# HOME_FORWARD_MAX_MISS (consecutive polls without an address tolerated
# before a restart, so a transient failure does not drop the bind),
# HOME_FORWARD_SOCAT.
set -eu
umask 077

state_home=${XDG_STATE_HOME:-"$HOME/.local/state"}
port=${HOME_FORWARD_PORT:-49374}
prefix=${HOME_FORWARD_PREFIX:-192.168.96.}
poll=${HOME_FORWARD_POLL:-5}
max_wait=${HOME_FORWARD_MAX_WAIT:-0}
watch=${HOME_FORWARD_WATCH:-60}
max_watch=${HOME_FORWARD_MAX_WATCH:-0}
max_miss=${HOME_FORWARD_MAX_MISS:-5}

log_dir="$state_home/opencode-home-forward"
mkdir -p "$log_dir"
log="$log_dir/forward.log"
# Cap each launch's log history; launchd restarts the wrapper if it fails.
if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 10485760 ]; then
  mv -f "$log" "$log.previous"
fi
exec >> "$log" 2>&1

socat_bin=${HOME_FORWARD_SOCAT:-socat}
command -v "$socat_bin" >/dev/null 2>&1 || {
  echo 'opencode-home-forward: socat not found (brew install socat)'
  exit 1
}

# The default-route interface carries the LAN address the guard matches.
lan_ip() {
  ifc=$(route -n get default 2>/dev/null | sed -n 's/.*interface: \([a-z0-9]*\).*/\1/p')
  [ -n "$ifc" ] || return 1
  ipconfig getifaddr "$ifc" 2>/dev/null
}

# The quoted prefix keeps the guard working under both /bin/sh (launchd)
# and zsh: zsh without GLOB_SUBST treats an unquoted $pattern as a literal
# in case, bash re-globs it.
matches_prefix() {
  case $1 in
    "$prefix"*) return 0 ;;
    *) return 1 ;;
  esac
}

elapsed=0
ip=
while :; do
  candidate=$(lan_ip || true)
  if [ -n "$candidate" ] && matches_prefix "$candidate"; then
    ip=$candidate
    break
  fi
  if [ "$max_wait" -gt 0 ]; then
    elapsed=$((elapsed + poll))
    [ "$elapsed" -lt "$max_wait" ] || {
      echo "opencode-home-forward: no home LAN IP after ${max_wait}s"
      exit 1
    }
  fi
  sleep "$poll"
done

# A wrapper killed with SIGKILL can leave its socat holding the bind.
pkill -f "TCP-LISTEN:$port,bind=$ip," 2>/dev/null || true

echo "opencode-home-forward: forwarding $ip:$port -> 127.0.0.1:$port"
"$socat_bin" -d -d "TCP-LISTEN:$port,bind=$ip,fork,reuseaddr" "TCP:127.0.0.1:$port" &
socat_pid=$!
trap 'kill "$socat_pid" 2>/dev/null' EXIT
trap 'exit 1' TERM INT

watched=0
misses=0
while :; do
  sleep "$watch"
  if ! kill -0 "$socat_pid" 2>/dev/null; then
    echo 'opencode-home-forward: socat exited'
    exit 1
  fi
  current=$(lan_ip || true)
  # Any different address ends this launch, whether the lease moved inside
  # the home subnet or the laptop left home: launchd restarts the wrapper,
  # which polls until the guard matches again.
  if [ -n "$current" ] && [ "$current" != "$ip" ]; then
    echo "opencode-home-forward: LAN IP changed ($ip -> $current); restarting"
    exit 1
  fi
  if [ -n "$current" ]; then
    misses=0
  else
    # A single missing address is often a transient query failure, and the
    # live bind usually still serves the same address.
    misses=$((misses + 1))
    [ "$misses" -lt "$max_miss" ] || {
      echo "opencode-home-forward: no LAN IP for $misses consecutive polls; restarting"
      exit 1
    }
  fi
  if [ "$max_watch" -gt 0 ]; then
    watched=$((watched + 1))
    [ "$watched" -lt "$max_watch" ] || exit 0
  fi
done