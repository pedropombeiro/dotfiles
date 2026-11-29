#!/usr/bin/env bash

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"

# validate-jsonc.cjs (used by validators/check-rendered-alts.zsh and the
# regression tests) requires jsonc-parser. CI installs it with npm ci
# (ci.yml); this step covers local machines.
if [[ ! -d "${YADM_SCRIPTS}/node_modules" ]]; then
  if ! command -v npm >/dev/null 2>&1; then
    printf "${YELLOW}%s${NC}\n" "Skipping yadm scripts dependencies: npm not found"
    exit 0
  fi
  printf "${YELLOW}%s${NC}\n" "Installing yadm scripts dependencies..."
  npm ci --ignore-scripts --prefix "${YADM_SCRIPTS}" || exit 1
fi
