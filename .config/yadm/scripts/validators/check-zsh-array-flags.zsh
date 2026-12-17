#!/usr/bin/env zsh
#
# Reject quoted bare zsh element-flag expansions such as "${arr:#}".
#
# Inside double quotes, ${arr:#} collapses the whole array into one
# space-joined string and exits 0, so the corruption surfaces later as a
# mangled state file. Write "${(@)arr:#}" instead. Recorded in
# https://github.com/pedropombeiro/agent-friction/issues/219.
#
# The check flags a bare expansion right after a double quote. It leaves two
# legal forms alone: unquoted array-assignment filtering such as
# path=(${path:#pattern}), which keeps elements, and scalar prefix removal
# such as ${count:#1}. Scans every tracked zsh file, so it also catches a
# file edited outside the current commit. shellcheck stays excluded for
# *.zsh, so this grep-style check is the enforcement path.

setopt LOCAL_OPTIONS

local rc=0
local f

# ${#arr} (length) starts with # and never matches; expansions with a
# (flags) prefix, such as ${(z)arr:#}, never match either.
while IFS= read -r -d '' f; do
  if grep -nHE '"\$\{[A-Za-z_][A-Za-z0-9_]*:##?[^}]*\}' -- "$f"; then
    rc=1
  fi
done < <(git ls-files -z -- '*.zsh' '*.zsh##*')

if (( rc )); then
  print -u2 'bare ${arr:#} collapses an array into one string; write "${(@)arr:#}"'
fi
exit $rc