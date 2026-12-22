#!/usr/bin/env zsh

set -o pipefail
zmodload zsh/stat zsh/datetime
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"
source "${YADM_SCRIPTS}/lib/yadm-git.sh"

# Format a byte count into a human-readable IEC size string.
function _format_bytes() {
  local bytes=$1
  if (( bytes >= 1073741824 )); then
    printf '%.2f GiB' $(( bytes / 1073741824.0 ))
  elif (( bytes >= 1048576 )); then
    printf '%.2f MiB' $(( bytes / 1048576.0 ))
  elif (( bytes >= 1024 )); then
    printf '%.1f KiB' $(( bytes / 1024.0 ))
  else
    printf '%d B' "$bytes"
  fi
}

# An interrupted repack, gc, or fetch can leave behind multi-gigabyte tmp_*
# files in objects/pack. Ignore files newer than 24h so an active operation
# does not trigger a false positive.
function check_yadm_pack_garbage() {
  print_op_stay "Checking yadm pack directory for stale temporary files"

  local repo_dir
  repo_dir=$(yadm_repo_dir 2>/dev/null) || {
    print_ok "(skipped, cannot resolve yadm repo)"
    return
  }

  local pack_dir="${repo_dir}/objects/pack"
  if [[ ! -d "$pack_dir" ]]; then
    print_ok "(skipped, no pack directory)"
    return
  fi

  local max_age_secs=${YADM_PACK_GARBAGE_MAX_AGE_SECS:-86400}
  local -a stale_names
  local -A st
  local f age total_bytes=0

  for f in "${pack_dir}"/tmp_*(N.); do
    zstat -H st -- "$f" 2>/dev/null || continue
    age=$(( EPOCHSECONDS - st[mtime] ))
    if (( age >= max_age_secs )); then
      stale_names+=("${f:t}")
      (( total_bytes += st[size] ))
    fi
  done

  if (( ${#stale_names} == 0 )); then
    print_ok
    return
  fi

  local count=${#stale_names}
  local noun="file"
  (( count > 1 )) && noun="files"
  local human_size
  human_size=$(_format_bytes "$total_bytes")

  echo
  print_failure "Found ${count} stale temporary pack ${noun} (${human_size}) in ${pack_dir}: ${(j:, :)stale_names}. Run 'yadm gc --prune=now' to clean up."
  any_failed=1
}

check_yadm_pack_garbage
exit "$any_failed"
