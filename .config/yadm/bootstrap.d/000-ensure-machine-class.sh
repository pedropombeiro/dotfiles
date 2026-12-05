#!/usr/bin/env bash

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"
# shellcheck source=../scripts/lib/yadm-git.sh
source "${YADM_SCRIPTS}/lib/yadm-git.sh"

VALID_CLASSES="Personal Work NAS"

class="$(yadm_local_config local.class || true)"
if [[ " ${VALID_CLASSES} " != *" ${class} "* ]] || [[ -z "${class}" ]]; then
  printf "${RED}%s${NC}\n" "Configure machine class using 'yadm config local.class CLASS' (where CLASS is one of: ${VALID_CLASSES}) and run 'yadm bootstrap' again. Aborting!"
  exit 1
fi
