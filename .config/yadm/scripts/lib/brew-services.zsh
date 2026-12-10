#!/usr/bin/env zsh
# Restart started Homebrew services whose formulae were upgraded or whose
# running processes still execute a stale Cellar binary, and refresh macOS
# Application Firewall rules when editable.

typeset -g _brew_services_fw='/usr/libexec/ApplicationFirewall/socketfilterfw'

brew_services_warn() {
  if (( $+functions[_update_warn] )); then
    _update_warn "$*"
  else
    print -ru2 -- "warning: $*"
  fi
}

brew_services_note() {
  if (( $+functions[_update_note] )); then
    _update_note "$*"
  else
    print -r -- "note: $*"
  fi
}

# Returns 0 when pid has an executable mapping under formula_cellar that is not
# inside current_cellar (for example, an older Cellar version removed by cleanup).
brew_service_has_stale_exec() {
  local pid=$1 formula_cellar=$2 current_cellar=$3
  local output line exec_path

  [[ $pid == <-> ]] || return 1
  output=$(lsof -Fn -a -d txt -p "$pid" 2>/dev/null) || return 1
  for line in "${(@f)output}"; do
    [[ $line == n/* ]] || continue
    exec_path=${line#n}
    if [[ $exec_path == "${formula_cellar}"/* && $exec_path != "${current_cellar}"/* ]]; then
      return 0
    fi
  done
  return 1
}

# Updates versioned Cellar rules in macOS Application Firewall when an older
# version of the formula was explicitly allowed and the firewall is editable.
# Managed Macs reject socketfilterfw edits and auto-allow restarted signed apps.
brew_service_refresh_firewall() {
  setopt local_options extended_glob
  local formula_cellar=$1 current_cellar=$2
  local state apps line current_path='' old_path rel new_path fw_out
  local -a stale_allowed=()
  local -A current_allowed=()
  local -i fw_rc

  [[ -x $_brew_services_fw ]] || return 0
  state=$("$_brew_services_fw" --getglobalstate 2>/dev/null) || return 0
  [[ $state == *enabled* ]] || return 0
  apps=$("$_brew_services_fw" --listapps 2>/dev/null) || return 0

  for line in "${(@f)apps}"; do
    if [[ $line == [0-9]##' : '/* ]]; then
      current_path=${line#* : }
      current_path=${current_path%%[[:space:]]##}
    elif [[ -n $current_path ]]; then
      if [[ $line == *'(Allow incoming connections)'* ]]; then
        if [[ $current_path == "${current_cellar}"/* ]]; then
          current_allowed[$current_path]=1
        elif [[ $current_path == "${formula_cellar}"/* ]]; then
          stale_allowed+=("$current_path")
        fi
      fi
      current_path=''
    fi
  done

  (( ${#stale_allowed} )) || return 0

  for old_path in "${stale_allowed[@]}"; do
    rel=${old_path#${formula_cellar}/}
    [[ $rel == */* ]] || continue
    rel=${rel#*/}
    new_path="${current_cellar}/${rel}"

    if [[ -x $new_path ]] && (( ! ${+current_allowed[$new_path]} )); then
      fw_rc=0
      fw_out=$(sudo "$_brew_services_fw" --add "$new_path" 2>&1) || fw_rc=$?
      if [[ $fw_out == *'cannot be modified from command line on managed Mac computers'* ]]; then
        return 0
      fi
      if (( fw_rc )); then
        brew_services_warn "Could not add ${new_path} to macOS Application Firewall."
        return 0
      fi
      if ! sudo "$_brew_services_fw" --unblockapp "$new_path" >/dev/null 2>&1; then
        brew_services_warn "Could not unblock ${new_path} in macOS Application Firewall."
      fi
      current_allowed[$new_path]=1
    fi

    fw_rc=0
    fw_out=$(sudo "$_brew_services_fw" --remove "$old_path" 2>&1) || fw_rc=$?
    if [[ $fw_out == *'cannot be modified from command line on managed Mac computers'* ]]; then
      return 0
    fi
    if (( fw_rc )); then
      brew_services_warn "Could not remove stale firewall rule for ${old_path}."
    fi
  done

  return 0
}

restart_upgraded_brew_services() {
  local before=$1
  local brew_prefix brew_cellar services_json started_rows info_json changed_names
  local name pid opt_dir current_cellar formula_cellar
  local -a started_names=() restarted=()
  local -A started_pids=() upgraded=()
  local -i rc=0 needs_restart

  (( $+commands[brew] || $+functions[brew] )) || return 0

  brew_prefix=$(brew --prefix) || {
    brew_services_warn 'Cannot determine Homebrew prefix.'
    return 0
  }
  brew_cellar=$(brew --cellar) || {
    brew_services_warn 'Cannot determine Homebrew Cellar.'
    return 0
  }
  brew_cellar=${brew_cellar:A}

  services_json=$(brew services info --all --json 2>/dev/null) || {
    brew_services_warn 'Cannot inspect Homebrew services.'
    return 0
  }
  started_rows=$(jq -r '.[] | select(.status == "started") | "\(.name)\t\(.pid // "")"' <<< "$services_json" 2>/dev/null) || {
    brew_services_warn 'Cannot parse Homebrew services list.'
    return 0
  }
  [[ -n $started_rows ]] || return 0

  while IFS=$'\t' read -r name pid; do
    [[ -n $name ]] || continue
    started_names+=("$name")
    started_pids[$name]=$pid
  done <<< "$started_rows"
  (( ${#started_names} )) || return 0

  if [[ -s $before ]]; then
    if info_json=$(brew info --json=v2 --formula "${started_names[@]}" 2>/dev/null) &&
       changed_names=$(jq -r --slurpfile before "$before" '
         ($before[0].formulae // [] | map({key: .name, value: (.installed[-1].version // null)}) | from_entries) as $old |
         .formulae[] |
         (.installed[-1].version // null) as $new |
         select($new != null and $new != $old[.name]) |
         .name
       ' <<< "$info_json" 2>/dev/null); then
      for name in "${(@f)changed_names}"; do
        [[ -n $name ]] || continue
        upgraded[$name]=1
      done
    else
      brew_services_warn 'Cannot compare Homebrew formula snapshots; checking running binaries only.'
    fi
  fi

  for name in "${started_names[@]}"; do
    opt_dir="${brew_prefix}/opt/${name}"
    current_cellar=${opt_dir:A}
    formula_cellar="${brew_cellar}/${name}"
    needs_restart=0
    if (( ${+upgraded[$name]} )); then
      needs_restart=1
    elif brew_service_has_stale_exec "${started_pids[$name]}" "$formula_cellar" "$current_cellar"; then
      needs_restart=1
    fi
    (( needs_restart )) || continue

    brew_service_refresh_firewall "$formula_cellar" "$current_cellar"
    if brew services restart "$name"; then
      restarted+=("$name")
    else
      brew_services_warn "Could not restart Homebrew service: ${name}"
      rc=1
    fi
  done

  if (( ${#restarted} )); then
    brew_services_note "restarted ${(j:, :)restarted}"
  fi
  return $rc
}
