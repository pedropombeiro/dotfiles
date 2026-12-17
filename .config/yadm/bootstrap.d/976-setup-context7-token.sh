#!/usr/bin/env bash

set -euo pipefail

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"

token_file="${HOME}/.config/opencode/secrets/context7-api-key"
token_dir="$(dirname "${token_file}")"
op_account_id="FAHP7RACSJGZFL7LH3MCW2TH4M"
op_vault_id="t66tzrlha6547px6nc4nfhpgym" # Private
op_item_title="Context7 API key token"
op_field="token"

if [[ -s "${token_file}" ]]; then
  chmod 600 "${token_file}"
  printf "${GREEN}%s${NC}\n" "Context7 API key file already exists"
  exit 0
fi

mkdir -p "${token_dir}"
chmod 700 "${token_dir}"
umask 077

tmp_file=$(mktemp "${token_dir}/context7-api-key.XXXXXX")
trap 'rm -f "${tmp_file}"' EXIT

if command -v op >/dev/null 2>&1; then
  if op read --no-newline --account "${op_account_id}" \
    "op://${op_vault_id}/${op_item_title}/${op_field}" >"${tmp_file}" &&
    [[ -s "${tmp_file}" ]]; then
    mv "${tmp_file}" "${token_file}"
    chmod 600 "${token_file}"
    printf "${GREEN}%s${NC}\n" "Configured Context7 API key from 1Password"
    exit 0
  fi

  printf "${YELLOW}%s${NC}\n" "Could not read the Context7 API key from the configured 1Password account and vault"
else
  printf "${YELLOW}%s${NC}\n" "1Password CLI is unavailable; cannot configure the Context7 API key"
fi

# A placeholder avoids missing-file errors when 1Password is unavailable.
# Context7 falls back to unauthenticated requests until this file holds a key.
: >"${token_file}"
chmod 600 "${token_file}"
printf "${YELLOW}%s${NC}\n" "Created an empty Context7 API key file. Copy the '${op_field}' field of '${op_item_title}' in the Private 1Password vault into ${token_file}"
