#!/usr/bin/env zsh

set -o pipefail
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"

# OpenCode server process PATH. The vent and forgekeeper plugins shell out
# to gh and mise from the server process itself, not from the shell tool.
# A server started with a minimal PATH (the macOS desktop probe-timeout
# class, anomalyco/opencode#62732) fails those tools with command not
# found. See https://github.com/pedropombeiro/agent-friction/issues/255.
# The NAS cron runs this through 99-dotfiles.sh; the desktop runs it with
# `mise run dotfiles:checkhealth`.

required_tools=(gh mise)
# Test override for the Linux environ reader.
proc_root=${OPENCODE_PROC_ROOT:-/proc}

print_op_stay "Checking the opencode server PATH resolves ${required_tools[1]} and ${required_tools[2]}"

pid=
for candidate in ${(f)"$(pgrep -f 'serve --service|opencode serve|opencode-cli serve' 2>/dev/null)"}; do
  [[ $candidate == "$$" || $candidate == "$PPID" ]] && continue
  pid=$candidate
  break
done

if [[ -z $pid ]]; then
  print_ok "(skipped, no opencode server process)"
  exit 0
fi

if [[ -r $proc_root/$pid/environ ]]; then
  server_path=$({ tr '\0' '\n' < "$proc_root/$pid/environ"; } 2>/dev/null | sed -n 's/^PATH=//p')
else
  # macOS has no /proc; ps eww shows the environment of own processes.
  server_path=$(ps eww -p "$pid" | tr ' ' '\n' | sed -n 's/^PATH=//p' | head -1)
fi

if [[ -z $server_path ]]; then
  print_warn "cannot read the environment of PID $pid; skipping"
  exit 0
fi

missing=()
for tool in $required_tools; do
  found=0
  for dir in "${(@s/:/)server_path}"; do
    [[ -x $dir/$tool ]] && found=1 && break
  done
  (( found )) || missing+=("$tool")
done

if (( ${#missing} )); then
  print_failure "opencode server PID $pid PATH lacks ${(j:, :)missing}; the server-side vent and forgekeeper tools will fail with command not found"
  print_warn 'Fix with: opencode service set env PATH "$PATH" && opencode service restart'
  exit 1
fi

print_ok
exit 0