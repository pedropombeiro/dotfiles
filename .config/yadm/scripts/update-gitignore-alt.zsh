#!/usr/bin/env zsh

YADM_SCRIPTS=$( cd -- "$( dirname -- ${(%):-%x} )" &>/dev/null && pwd )

source "${YADM_SCRIPTS}/lib/colors.sh"
source "${YADM_SCRIPTS}/lib/yadm-git.sh"

GITIGNORE="${HOME}/.gitignore"
BEGIN_MARKER="# BEGIN yadm-alt (auto-generated, do not edit)"
END_MARKER="# END yadm-alt"

# (f) splits on newlines, (M) keeps only matching elements, (u) deduplicates, (o) sorts
local -a alt_lines=( "${(@f)$(yadm_git ls-files)}" )
alt_lines=( ${(M)alt_lines:#*\#\#*} )
# Strip ##... suffix, deduplicate, and sort under the C locale so macOS and Linux
# produce identical byte-order output regardless of LC_COLLATE.
local -a alt_basenames
() {
  local LC_ALL=C
  alt_basenames=( "${(@ou)alt_lines/\#\#*/}" )
}

if (( ${#alt_basenames} == 0 )); then
  return 0 2>/dev/null || exit 0
fi

alt_section="${BEGIN_MARKER}"
for name in "${alt_basenames[@]}"; do
  alt_section+=$'\n'"${name}"
done
alt_section+=$'\n'"${END_MARKER}"

if [[ -f "${GITIGNORE}" ]]; then
  local content=$(<"${GITIGNORE}")
  if [[ "${content}" == *"${BEGIN_MARKER}"* ]]; then
    local before=${content%%${BEGIN_MARKER}*}
    local after=${content#*${END_MARKER}}
    # Strip all trailing/leading newlines at the seam so repeated runs are idempotent
    while [[ "${before}" == *$'\n' ]]; do before=${before%$'\n'}; done
    while [[ "${after}" == $'\n'* ]]; do after=${after#$'\n'}; done
    if [[ -n "${after}" ]]; then
      local new_content="$(printf '%s\n\n%s\n\n%s\n' "${before}" "${alt_section}" "${after}")"
    else
      local new_content="$(printf '%s\n\n%s\n' "${before}" "${alt_section}")"
    fi
    # Command substitution strips the trailing newline, as $(<file) does for the
    # read-back content, so the comparison is balanced. Skip the rewrite when
    # the generated section already matches; repeated runs would only churn
    # the file mtime.
    if [[ "${new_content}" == "${content}" ]]; then
      return 0 2>/dev/null || exit 0
    fi
    printf '%s\n' "${new_content}" >"${GITIGNORE}"
  else
    printf '\n%s\n' "${alt_section}" >>"${GITIGNORE}"
  fi
else
  printf '%s\n' "${alt_section}" >"${GITIGNORE}"
fi

printf "${GREEN}%s${NC}\n" "Updated ${GITIGNORE} with ${#alt_basenames} yadm alt entries."
