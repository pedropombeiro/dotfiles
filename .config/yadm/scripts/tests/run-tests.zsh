#!/usr/bin/env zsh

emulate -LR zsh
setopt null_glob
tests_dir=${0:A:h}
tests=("$tests_dir"/test-*.zsh)
if (( ! ${#tests} )); then
  print -ru2 'No regression suites found'
  exit 1
fi
failed=()
skipped=()
for suite in "${tests[@]}"; do
  print -r -- "RUN: ${suite:t}"
  # Capture so a suite that skips itself can be recognized by its output.
  out=$(zsh -df "$suite" 2>&1)
  rc=$?
  print -r -- "$out"
  if (( rc == 0 )); then
    if [[ $out == SKIP:* || $out == *$'\n'SKIP:* ]]; then
      print -r -- "SKIP: ${suite:t}"
      skipped+=("${suite:t}")
    else
      print -r -- "PASS: ${suite:t}"
    fi
  else
    print -ru2 -- "FAIL: ${suite:t} (exit $rc)"
    failed+=("${suite:t}")
  fi
done
print -r -- "Summary: $(( ${#tests} - ${#failed} - ${#skipped} )) passed, ${#skipped} skipped, ${#failed} failed"
if (( ${#failed} )); then
  printf '  FAIL: %s\n' "${failed[@]}"
  exit 1
fi
