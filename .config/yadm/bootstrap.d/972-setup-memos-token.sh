#!/usr/bin/env bash

set -euo pipefail

YADM_SCRIPTS=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../scripts" &>/dev/null && pwd)

# shellcheck source=../scripts/lib/colors.sh
source "${YADM_SCRIPTS}/lib/colors.sh"

token_file="${HOME}/.config/opencode/secrets/memos-token"
token_dir="$(dirname "${token_file}")"
op_account_id="FAHP7RACSJGZFL7LH3MCW2TH4M"
op_vault_id="t66tzrlha6547px6nc4nfhpgym" # Private
op_item_title="Memos OpenCode API token"
memos_mcp_url="https://memos.pombei.ro/mcp"

# Best-effort check: ask the Memos MCP endpoint to resolve the token's user.
# A rejected token means the file holds an expired or wrong credential.
# Network failures skip the check without failing the bootstrap.
verify_token() {
  local response
  if ! response=$(curl -sf --max-time 10 -X POST "${memos_mcp_url}" \
    -H "Authorization: Bearer $(<"${token_file}")" \
    -H "Content-Type: application/json" \
    -H "Accept: application/json, text/event-stream" \
    --data '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"auth_get_current_user","arguments":{}}}'); then
    printf "${YELLOW}%s${NC}\n" "Skipping Memos MCP token verification: could not reach ${memos_mcp_url}"
    return 0
  fi
  if [[ "${response}" == *'"isError":true'* ]]; then
    printf "${YELLOW}%s${NC}\n" "Warning: the Memos server rejected the token in ${token_file}. Create a fresh personal access token in the Memos user settings and store it in '${op_item_title}' in 1Password."
  fi
}

if [[ -s "${token_file}" ]]; then
  chmod 600 "${token_file}"
  printf "${GREEN}%s${NC}\n" "Memos MCP token file already exists"
  verify_token
  exit 0
fi

mkdir -p "${token_dir}"
chmod 700 "${token_dir}"
umask 077

tmp_file=$(mktemp "${token_dir}/memos-token.XXXXXX")
trap 'rm -f "${tmp_file}"' EXIT

if command -v op >/dev/null 2>&1; then
  if op read --account "${op_account_id}" \
    "op://${op_vault_id}/${op_item_title}/password" >"${tmp_file}" &&
    [[ -s "${tmp_file}" ]]; then
    mv "${tmp_file}" "${token_file}"
    chmod 600 "${token_file}"
    printf "${GREEN}%s${NC}\n" "Configured Memos MCP token from 1Password"
    verify_token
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
