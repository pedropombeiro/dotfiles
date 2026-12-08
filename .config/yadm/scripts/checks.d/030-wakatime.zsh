#!/usr/bin/env zsh

set -o pipefail
setopt EXTENDED_GLOB
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"

WAKATIME_CLI="$HOME/.wakatime/wakatime-cli"
if [[ -x "$WAKATIME_CLI" ]]; then
  print_op_stay "Checking wakatime-cli import_cfg points to base cfg"
  # (f) splits on newlines, (M) keeps only matching elements, ## strips leading pattern
  import_cfg=${(M)${(f)"$(<$HOME/.wakatime.cfg)"}:#import_cfg*}
  import_cfg=${import_cfg##import_cfg[[:space:]]#=[[:space:]]#}
  import_cfg="${import_cfg/#\~/$HOME}"
  if [[ "$import_cfg" == "$HOME/.wakatime.base.cfg" ]]; then
    print_ok
  elif [[ -z "$import_cfg" ]]; then
    print_failure "import_cfg not found in ~/.wakatime.cfg"
    any_failed=1
  else
    print_failure "import_cfg points to '$import_cfg', expected ~/.wakatime.base.cfg"
    any_failed=1
  fi

  print_op_stay "Checking ~/.wakatime-project does not exist"
  if [[ ! -f "$HOME/.wakatime-project" ]]; then
    print_ok
  else
    print_failure "~/.wakatime-project exists and will override project detection for all subdirectories"
    any_failed=1
  fi

wakatime_project_from_heartbeat() {
  local entity="$1"
  # Escape regex metacharacters (e.g. '.') so the entity path is matched
  # literally. Slashes are not special in grep BRE, so they are left as-is
  # to avoid GNU grep's "stray \ before /" warnings.
  local entity_re
  entity_re=$(printf '%s' "$entity" | sed 's/[][\\.^$*+?(){}|]/\\&/g')
  local output project rc
  output=$(cd "$HOME" && "$WAKATIME_CLI" --entity "$entity" --project-folder "$2" \
    --heartbeat-rate-limit-seconds 0 --disable-offline \
    --timeout 5 --sync-ai-disabled --verbose --log-to-stdout 2>&1)
  rc=$?
  # API backoff is unrelated to local project detection.
  if (( rc == 112 )); then
    return 112
  fi
  if (( rc != 0 )); then
    print -ru2 -- "WakaTime CLI failed (exit ${rc}) for ${entity}: ${output}"
    return 1
  fi
  # Match only this entity, excluding unrelated queued heartbeats.
  project=$(print -r -- "$output" \
      | grep -o 'heartbeats: \[.*\]' \
      | grep -o "{[^{}]*\\\\\"entity\\\\\":\\\\\"${entity_re}\\\\\"[^{}]*}" \
      | grep -o 'project\\":\\"[^\\]*\\"' \
      | sed -n '1{s/project\\":\\"//;s/\\"//;p;}')
  if [[ -z "$project" ]]; then
    if [[ "$output" == *'heartbeats: ['* ]]; then
      print -ru2 -- "WakaTime emitted heartbeats, but no project could be parsed for ${entity}"
    else
      print -ru2 -- "WakaTime emitted no heartbeat log for ${entity}"
    fi
    return 1
  fi
  print -r -- "$project"
}

# Use a tracked file whose resolved path stays inside the repository.
# The GDK README is a symlink into dotfiles and is unsuitable for this probe.
wakatime_probe_file() {
  local repo=${1:A} rel candidate files
  if ! files=$(cd "$repo" && git ls-files -z); then
    print -ru2 -- "Cannot list tracked files in ${repo}"
    return 2
  fi
  for rel in "${(@0)files}"; do
    candidate="$repo/$rel"
    if [[ -f "$candidate" && "${candidate:A}" == "$repo/"* ]]; then
      printf '%s\n' "${candidate:A}"
      return 0
    fi
  done
  return 1
}

# Retry failed probes, but let callers skip API backoff without retrying.
wakatime_project_from_heartbeat_retry() {
  local entity=$1 folder=$2 result i rc
  for i in 1 2 3; do
    if result=$(wakatime_project_from_heartbeat "$entity" "$folder" 2>&1); then
      printf '%s\n' "$result"
      return 0
    else
      rc=$?
      (( rc == 112 )) && return 112
    fi
    (( i < 3 )) && sleep 1
  done
  print -ru2 -- "$result"
  return 1
}

  print_op_stay "Checking wakatime project detection for dotfiles"
  probe_rc=0
  wakatime_project=$(wakatime_project_from_heartbeat_retry "$HOME/.zshrc" "$HOME") || probe_rc=$?
  if (( probe_rc == 112 )); then
    print_warn "(skipped: API backoff)"
  elif [[ "$wakatime_project" == "dotfiles" ]]; then
    print_ok "$wakatime_project"
  else
    print_failure "Expected 'dotfiles', got '${wakatime_project:-<empty>}'"
    any_failed=1
  fi

  print_op_stay "Checking wakatime project detection for non-dotfile repos"
  test_repo=""
  if [[ -n "$GDK_ROOT" && -d "$GDK_ROOT/gitlab/.git" ]]; then
    test_repo="$GDK_ROOT/gitlab"
  elif [[ -z "$test_repo" ]]; then
    test_repo=${$(fd -td --hidden --no-ignore --max-depth 5 '^\.git$' "$HOME/Developer" -1 2>/dev/null)%/.git/}
  fi
  if [[ -n "$test_repo" ]]; then
    if test_entity=$(wakatime_probe_file "$test_repo"); then
      probe_rc=0
      wakatime_project=$(wakatime_project_from_heartbeat_retry "$test_entity" "$test_repo") || probe_rc=$?
      if (( probe_rc == 112 )); then
        print_warn "(skipped: API backoff)"
      elif [[ -n "$wakatime_project" && "$wakatime_project" != "dotfiles" ]]; then
        print_ok "$wakatime_project"
      else
        print_failure "Expected a non-dotfiles project name for ${test_entity}, got '${wakatime_project:-<empty>}'"
        any_failed=1
      fi
    else
      probe_rc=$?
      if (( probe_rc == 1 )); then
        print_ok "(skipped, no tracked regular file resolves inside $test_repo)"
      else
        print_failure "Could not select a WakaTime probe in ${test_repo}"
        any_failed=1
      fi
    fi
  else
    print_ok "(skipped, no test repo found)"
  fi

  # The OpenCode service sends heartbeats from its own launch context, which
  # macOS can block for Local Network access even when this shell's context
  # has it. Its recorded send state shows whether sends still fail.
  # Timestamps compare lexicographically: wakatime-cli writes both on this
  # host, so the UTC offset matches except within the DST transition hour.
  wakatime_service_send_state() {
    local internal_cfg="$HOME/.wakatime/wakatime-internal.cfg" log="$HOME/.wakatime/wakatime.log"
    local -a matches=()
    local last_sent="" err_line="" err_now="" err_epoch="" err_type=""
    local status_line="" offline="" now_epoch=0 blocked=0 stale=0
    local svc_pid="" svc_start_epoch="" etime="" days=0 hh=0 mm=0 ss=0 rest=""
    if [[ -r "$internal_cfg" ]]; then
      matches=("${(@M)${(f)"$(<$internal_cfg)"}:#heartbeats_last_sent_at*}")
      last_sent=${matches[1]}
      last_sent=${last_sent##heartbeats_last_sent_at[[:space:]]#=[[:space:]]#}
    fi
    if [[ -r "$log" ]]; then
      err_line=$(tail -n 500 "$log" 2>/dev/null \
        | grep -F '"level":"error"' | grep -F 'opencode-wakatime' | grep -F 'heartbeats.bulk' | tail -n 1)
    fi
    if [[ -n "$err_line" ]]; then
      err_now=$(grep -o '"now":"[^"]*"' <<<"$err_line" | head -n 1)
      err_now=${err_now#*\"now\":\"}
      err_now=${err_now%\"}
      err_epoch=$(grep -o '"time":[0-9.]*' <<<"$err_line" | head -n 1)
      err_epoch=${err_epoch#\"time\":}
      err_epoch=${err_epoch%%.*}
      err_type=$(grep -o 'connect: [^"]*' <<<"$err_line" | head -n 1)
    fi
    offline=$("$WAKATIME_CLI" --offline-count 2>/dev/null | tail -n 1)
    [[ "$offline" == <-> ]] || offline=""
    zmodload zsh/datetime 2>/dev/null && now_epoch=$(strftime '%s')

    # Any http URL means the service answered and is running. The host varies
    # per machine: localhost on the laptop, the wt0 mesh address on the NAS.
    if ! status_line=$(opencode service status 2>/dev/null) || [[ "$status_line" != http://* ]]; then
      print_ok "(skipped, OpenCode service not running)"
      return 0
    fi
    if [[ -z "$err_line" ]]; then
      print_ok "(skipped, no failed sends recorded)"
      return 0
    fi

    # Evidence from a previous service process cannot condemn the current
    # one: a restarted service inherits a fresh launch context. The orphan
    # service is the only opencode process parented by launchd.
    # pgrep cannot see the service process (ps reports it with ppid 1, pgrep
    # does not list it at all), so orphan detection parses ps output.
    svc_pid=$(ps -axo pid=,ppid=,comm= 2>/dev/null | awk '$2 == 1 && index($0, "opencode.exe") { print $1; exit }')
    if [[ -n "$svc_pid" && "$now_epoch" -gt 0 ]]; then
      etime=$(ps -o etime= -p "$svc_pid" 2>/dev/null) || etime=""
      etime=${etime//[[:space:]]/}
      if [[ "$etime" == *-* ]]; then
        days=${etime%%-*}
        etime=${etime#*-}
      fi
      case "$etime" in
        *:*:*)
          hh=${etime%%:*}
          rest=${etime#*:}
          mm=${rest%%:*}
          ss=${rest##*:}
          ;;
        *:*)
          mm=${etime%%:*}
          ss=${etime##*:}
          ;;
        *) ss=$etime ;;
      esac
      if [[ "$ss" == <-> ]]; then
        [[ "$days" == <-> ]] || days=0
        [[ "$hh" == <-> ]] || hh=0
        [[ "$mm" == <-> ]] || mm=0
        svc_start_epoch=$(( now_epoch - days * 86400 - hh * 3600 - mm * 60 - ss ))
      fi
    fi

    if [[ -n "$svc_start_epoch" && "$err_epoch" == <-> && "$err_epoch" -lt "$svc_start_epoch" ]]; then
      stale=1
    fi
    if (( stale )); then
      if (( ${#offline} && offline >= 100 )); then
        echo
        print_warn "Offline queue holds ${offline} unsent heartbeats; it drains on the next activity burst"
      else
        print_ok "(skipped, no failure recorded since the service started)"
      fi
      return 0
    fi

    # The last send attempt failed and nothing succeeded since.
    if [[ -z "$last_sent" || "$err_now" > "$last_sent" ]]; then
      blocked=1
    # A growing offline queue with a fresh error shows an active block even
    # when another sender (e.g. neovim) keeps the last-success record fresh.
    elif (( ${#offline} && offline >= 100 )); then
      if (( now_epoch > 0 && err_epoch >= now_epoch - 1800 )); then
        blocked=1
      else
        echo
        print_warn "Offline queue holds ${offline} unsent heartbeats; it drains on the next activity burst"
        return 0
      fi
    fi

    if (( ! blocked )); then
      print_ok
      return 0
    fi
    echo
    print_failure "OpenCode service wakatime sends fail (${err_type:-unknown network error}; offline queue ${offline:-unknown}; last success ${last_sent:-never}, newest failure ${err_now})"
    if [[ "$err_type" == *'no route to host'* || "$err_type" == *'operation not permitted'* ]]; then
      print_warn "Local Network blocks the service context; run mise exec -- opencode service restart from a tmux pane"
      print_warn "Active agent sessions stop with the service; run it when no work is in flight"
    else
      print_warn "Inspect ~/.wakatime/wakatime.log for the failing request"
    fi
    any_failed=1
  }

  print_op_stay "Checking OpenCode service wakatime API sends"
  wakatime_service_send_state
fi

exit "$any_failed"
