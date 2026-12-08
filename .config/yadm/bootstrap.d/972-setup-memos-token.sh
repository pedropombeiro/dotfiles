#!/usr/bin/env bash

set -euo pipefail

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"

token_file="${HOME}/.config/opencode/secrets/memos-token"
legacy_token_file="${HOME}/.config/lazy-mcp/memos-token"
token_dir="$(dirname "${token_file}")"
op_account_id="FAHP7RACSJGZFL7LH3MCW2TH4M"
op_vault_id="t66tzrlha6547px6nc4nfhpgym" # Private
op_item_title="Memos OpenCode API token"

if [[ -s "${token_file}" ]]; then
  chmod 600 "${token_file}"
  printf "${GREEN}%s${NC}\n" "Memos MCP token file already exists"
  exit 0
fi

mkdir -p "${token_dir}"
chmod 700 "${token_dir}"
umask 077

if [[ -s "${legacy_token_file}" ]]; then
  mv "${legacy_token_file}" "${token_file}"
  chmod 600 "${token_file}"
  printf "${GREEN}%s${NC}\n" "Migrated Memos MCP token from ${legacy_token_file}"
  exit 0
fi

tmp_file=$(mktemp "${token_dir}/memos-token.XXXXXX")
trap 'rm -f "${tmp_file}"' EXIT

if command -v op >/dev/null 2>&1; then
  if op read --account "${op_account_id}" \
    "op://${op_vault_id}/${op_item_title}/password" >"${tmp_file}" &&
    [[ -s "${tmp_file}" ]]; then
    mv "${tmp_file}" "${token_file}"
    chmod 600 "${token_file}"
    printf "${GREEN}%s${NC}\n" "Configured Memos MCP token from 1Password"
    exit 0
  fi

  printf "${YELLOW}%s${NC}\n" "Could not read the Memos MCP token from the configured 1Password account and vault"
else
  printf "${YELLOW}%s${NC}\n" "1Password CLI is unavailable; cannot configure the Memos MCP token"
fi

# A placeholder avoids missing-file errors when 1Password is unavailable. Memos
# will return 401 until this file contains a personal access token.
: >"${token_file}"
chmod 600 "${token_file}"
printf "${YELLOW}%s${NC}\n" "Created an empty Memos MCP token file. Copy the password of the '${op_item_title}' item in the Private 1Password vault into ${token_file}"
