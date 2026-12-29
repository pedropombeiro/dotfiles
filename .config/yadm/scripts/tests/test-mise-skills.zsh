#!/usr/bin/env zsh

# Isolated checks for 195-mise-skills.zsh. The mise CLI is stubbed to emit
# fixture skill listings; the links and the .mise-skills.json ledger are
# fixture files under the sandbox HOME.
set -e
scripts=${${(%):-%x}:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox jq
trap test_cleanup EXIT
export TEST_SANDBOX

mkdir -p "$TEST_SANDBOX/scripts/"{checks.d,lib}
cp "$scripts/checks.d/195-mise-skills.zsh" \
  "$TEST_SANDBOX/scripts/checks.d/195-mise-skills.zsh"
cp "$scripts/lib/"{check-helpers.zsh,colors.sh} "$TEST_SANDBOX/scripts/lib/"
check="$TEST_SANDBOX/scripts/checks.d/195-mise-skills.zsh"
export UPDATE_FAILURE_FILE="$TEST_SANDBOX/failures"

test_stub mise <<'SCRIPT'
#!/usr/bin/env zsh
[[ -n ${MISE_LS_FAIL:-} ]] && exit 1
print -r -- "$MISE_LS_FIXTURE"
SCRIPT

skills_dir="$HOME/.agents/skills"
ledger="$skills_dir/.mise-skills.json"
mkdir -p "$skills_dir" "$TEST_SANDBOX/src/"{hk-2.18.0,hk-2.19.0,mise}
hk218="$TEST_SANDBOX/src/hk-2.18.0"
hk219="$TEST_SANDBOX/src/hk-2.19.0"
misesrc="$TEST_SANDBOX/src/mise"

list_skills() {
  export MISE_LS_FIXTURE=$(printf '[{"name":"hk-configure","tool":"hk","version":"%s","path":"%s"},{"name":"mise","tool":"mise","version":"2026.12.19","path":"%s"}]' "$1" "$2" "$3")
}

write_ledger() {
  printf '{"links":{"hk-configure":"%s","mise":"%s"},"wanted":{}}' \
    "$1" "$2" > "$ledger"
}

run_case() {
  local label=$1 expected=$2
  : > "$UPDATE_FAILURE_FILE" 2>/dev/null || true
  test_expect_status "$label" "$expected" zsh -df "$check"
}

assert() {
  grep -q "$2" "$TEST_SANDBOX/output" || test_fail "$1: missing output '$2'"
}

no_failure_recorded() {
  [[ ! -s $UPDATE_FAILURE_FILE ]] || test_fail "$1: recorded a failure"
}

failure_recorded() {
  [[ -s $UPDATE_FAILURE_FILE ]] || test_fail "$1: missing failure record"
}

# Healthy: the ledger matches the listing and both links resolve.
list_skills 2.19.0 "$hk219" "$misesrc"
write_ledger "$hk219" "$misesrc"
ln -sf -- "$hk219" "$skills_dir/hk-configure"
ln -sf -- "$misesrc" "$skills_dir/mise"
run_case 'healthy' 0
assert 'healthy' '✅ OK'
no_failure_recorded 'healthy'

# Stale: the tool moved to 2.19.0, the ledger still records 2.18.0.
list_skills 2.19.0 "$hk219" "$misesrc"
write_ledger "$hk218" "$misesrc"
run_case 'stale' 1
assert 'stale' 'stale'
failure_recorded 'stale'

# Broken: the recorded target was deleted; the link is a dead symlink.
list_skills 2.19.0 "$hk219" "$misesrc"
write_ledger "$TEST_SANDBOX/src/hk-gone" "$misesrc"
ln -sf -- "$TEST_SANDBOX/src/hk-gone" "$skills_dir/hk-configure"
ln -sf -- "$misesrc" "$skills_dir/mise"
run_case 'broken' 1
assert 'broken' 'broken'
failure_recorded 'broken'

# Missing from the ledger: hk-configure is listed but never recorded.
list_skills 2.19.0 "$hk219" "$misesrc"
printf '{"links":{"mise":"%s"},"wanted":{}}' "$misesrc" > "$ledger"
rm -f "$skills_dir/hk-configure"
ln -sf -- "$misesrc" "$skills_dir/mise"
run_case 'missing from ledger' 1
assert 'missing from ledger' 'not linked'
failure_recorded 'missing from ledger'

# Missing link file: recorded and target present, but the link is gone.
list_skills 2.19.0 "$hk219" "$misesrc"
write_ledger "$hk219" "$misesrc"
rm -f "$skills_dir/hk-configure"
ln -sf -- "$misesrc" "$skills_dir/mise"
run_case 'link file gone' 1
assert 'link file gone' 'not linked'
failure_recorded 'link file gone'

# No skills listed: nothing to check.
export MISE_LS_FIXTURE='[]'
run_case 'empty listing' 0
assert 'empty listing' 'no skills listed'
no_failure_recorded 'empty listing'

# mise fails: skip with a warning.
export MISE_LS_FAIL=1
run_case 'mise failure' 0
assert 'mise failure' 'cannot list skills'
no_failure_recorded 'mise failure'

# Unparseable listing: skip with a warning.
unset MISE_LS_FAIL
export MISE_LS_FIXTURE='not json'
run_case 'unparseable' 0
assert 'unparseable' 'unparseable'
no_failure_recorded 'unparseable'

print -r -- 'PASS: mise skill link checks'