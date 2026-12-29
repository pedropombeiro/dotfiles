#!/usr/bin/env zsh

set -o pipefail
source "${${(%):-%x}:A:h:h}/lib/check-helpers.zsh"

# Drift of the agent skills mise bundles. The mise policy keeps
# skills.auto_sync off, so a tool upgrade cannot activate new skill content
# without review; activation stays manual: review with `mise skills ls`, then
# link with `mise skills sync --dir "$HOME/.agents/skills"`. This check
# catches drift away from that state: listed skills with no link (never
# synced, or a link removed), links whose target was deleted (a broken link),
# and links that still point at an older tool version (mise keeps the previous
# version installed, so a link keeps working and silently ages). The desktop
# runs this through `mise run dotfiles:checkhealth`; the NAS cron runs it
# through 99-dotfiles.sh.

if (( ! $+commands[mise] || ! $+commands[jq] )); then
  print_op_stay "Checking mise skill links are current"
  print_ok "(skipped, needs mise and jq)"
  exit 0
fi

skills_dir="$HOME/.agents/skills"
ledger="$skills_dir/.mise-skills.json"

print_op_stay "Checking mise skill links are current"

listed=$(mise skills ls -J --cd "$HOME" 2>/dev/null) || {
  echo
  print_warn "cannot list skills with mise; skipping"
  exit 0
}
count=$(jq -r 'length' <<<"$listed" 2>/dev/null) || {
  echo
  print_warn "mise skills ls returned unparseable output; skipping"
  exit 0
}
(( count )) || {
  echo
  print_ok "(skipped, no skills listed)"
  exit 0
}

missing=()
stale=()
broken=()
# Do not name the loop variable `path`: zsh ties it to PATH.
while IFS=$'\t' read -r name skillpath; do
  link="$skills_dir/$name"
  target=$(jq -r --arg n "$name" '.links[$n] // empty' "$ledger" 2>/dev/null)
  if [[ -z "$target" ]]; then
    missing+=("$name")
  elif [[ ! -e "$target" ]]; then
    broken+=("$name")
  elif [[ ! -e "$link" ]]; then
    missing+=("$name")
  elif [[ "$target" != "$skillpath" ]]; then
    stale+=("$name: $target is no longer $skillpath")
  fi
done < <(jq -r '.[] | [.name, .path] | @tsv' <<<"$listed")

if (( ${#missing} || ${#stale} || ${#broken} )); then
  echo
  (( ${#missing} )) && print_failure "Skills not linked: ${(j:, :)missing}"
  (( ${#broken} )) && print_failure "Skill links broken, target gone: ${(j:, :)broken}"
  (( ${#stale} )) && print_failure "Skill links stale: ${(j:, :)stale}"
  print_warn 'Fix with: review `mise skills ls`, then run: mise skills sync --dir "$HOME/.agents/skills"'
  exit 1
fi

echo
print_ok "$count skills linked and current"
exit 0