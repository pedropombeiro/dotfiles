#!/usr/bin/env zsh

# Isolated updater fixtures: no network calls or changes to installed skills.
set -eu
scripts=${0:A:h:h}
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox jq rsync
trap test_cleanup EXIT
sandbox=$TEST_SANDBOX
fail() { print -ru2 -- "FAIL: $*"; exit 1; }

mkdir -p "$HOME/.agents/skills.work/"{esquery,gdkbox-workflows}
git -C "$HOME" init -q
set_class() {
  export FIXTURE_CLASS=$1
  git -C "$HOME" config local.class "$1"
}
set_class Work
export FIXTURE_MODE=noop
export FIXTURE_TRACE="$sandbox/trace"
lock="$HOME/.agents/.skill-lock.json"
shared="$HOME/.agents/skills/esquery"
work="$HOME/.agents/skills.work/esquery"
print original > "$work/SKILL.md"
print stale > "$work/removed.md"
print authored > "$HOME/.agents/skills.work/gdkbox-workflows/SKILL.md"
print '{"version":3,"skills":{"esquery":{"skillFolderHash":"original"},"grilling":{"skillFolderHash":"personal"}}}' > "$lock"
cp "$lock" "$sandbox/lock-before"

test_stub yadm <<'EOF'
#!/usr/bin/env zsh
# Only repo discovery is allowed; `yadm config local.*` triggers auto-alt.
[[ -z ${FORBID_YADM:-} ]] || exit 98
[[ $1 == introspect && $2 == repo ]] || exit 99
print -r -- "$HOME/.git"
EOF
test_stub npx <<'EOF'
#!/usr/bin/env zsh
set -eu
print -r -- "$*" >> "$FIXTURE_TRACE"
shared="$HOME/.agents/skills/esquery"
local_skill="$HOME/.agents/skills/gdkbox-workflows"
[[ "$*" != *gdkbox-workflows* && ! -e "$local_skill" && ! -L "$local_skill" ]] || exit 93
if [[ "$FIXTURE_CLASS" != Work ]]; then
  [[ "$*" != *esquery* && ! -e "$shared" && ! -L "$shared" ]] || exit 91
  exit 0
fi
[[ -L "$shared" && $(<"$shared/SKILL.md") == original ]] || exit 92
case "$FIXTURE_MODE" in
  noop) ;;
  failure) exit 7 ;;
  update|partial-failure)
    # Match the updater replacing the canonical symlink with a new snapshot.
    command rm -f -- "$shared"
    mkdir "$shared"
    print updated > "$shared/SKILL.md"
    jq '.skills.esquery.skillFolderHash = "updated"' "$HOME/.agents/.skill-lock.json" > "$HOME/new-lock"
    mv "$HOME/new-lock" "$HOME/.agents/.skill-lock.json"
    [[ "$FIXTURE_MODE" != partial-failure ]] || exit 8
    ;;
esac
EOF

mkdir -p "$HOME/.agents/skills/orbit-cli"
print local-cli > "$HOME/.agents/skills/orbit-cli/SKILL.md"
local_shared="$HOME/.agents/skills/gdkbox-workflows"
ln -s "$HOME/.agents/skills.work/gdkbox-workflows" "$local_shared"
test_expect_status 'initial skill relocation' 0 zsh -df "$scripts/sync-work-skills.zsh"
[[ ! -e "$HOME/.agents/skills/orbit-cli" && ! -L "$HOME/.agents/skills/orbit-cli" ]] || fail 'orbit-cli left in shared discovery directory'
[[ $(<"$HOME/.agents/skills.work/orbit-cli/SKILL.md") == local-cli ]] || fail 'orbit-cli snapshot not relocated'
[[ ! -e "$local_shared" && ! -L "$local_shared" ]] || fail 'locally authored skill left in shared discovery directory'

upstream="$HOME/Developer/gitlab.com/gitlab-org/ai/skills/skills"
trial_work=(gitlab-ff-rollout-monitoring)
legacy_guided_target="$HOME/.agents/skills.work/mr-guided-review"
for name in "${trial_work[@]}" mr-guided-review video-transcribe; do
  mkdir -p "$upstream/$name"
  print "$name" > "$upstream/$name/SKILL.md"
done
set_class Personal
ln -s "$HOME/.agents/skills.local/mr-guided-review" "$legacy_guided_target"
test_expect_status 'link shared skill and prune legacy guided review on Personal' 0 zsh -df "$scripts/sync-work-skills.zsh"
[[ -L "$HOME/.agents/skills/video-transcribe" ]] || fail 'shared skill not linked'
[[ ! -e "$legacy_guided_target" && ! -L "$legacy_guided_target" ]] || fail 'legacy guided review link left on Personal'
for name in "${trial_work[@]}"; do
  [[ ! -L "$HOME/.agents/skills.work/$name" ]] || fail "$name linked on Personal"
done
set_class Work
ln -s "$upstream/mr-guided-review" "$legacy_guided_target"
test_expect_status 'link Work skills and prune upstream guided review link' 0 zsh -df "$scripts/sync-work-skills.zsh"
[[ ! -e "$legacy_guided_target" && ! -L "$legacy_guided_target" ]] || fail 'upstream guided review link not pruned on Work'
ln -s "$HOME/.agents/skills.local/mr-guided-review" "$legacy_guided_target"
test_expect_status 'prune dangling local guided review link on Work' 0 zsh -df "$scripts/sync-work-skills.zsh"
[[ ! -e "$legacy_guided_target" && ! -L "$legacy_guided_target" ]] || fail 'dangling local guided review link not pruned on Work'
custom_guided="$sandbox/custom-mr-guided-review"
mkdir -p "$custom_guided"
ln -s "$custom_guided" "$legacy_guided_target"
test_expect_status 'keep unrelated mr-guided-review symlink' 0 zsh -df "$scripts/sync-work-skills.zsh"
[[ -L "$legacy_guided_target" && $(readlink "$legacy_guided_target") == "$custom_guided" ]] || fail 'unrelated mr-guided-review link was removed'
command rm -f -- "$legacy_guided_target"
for name in "${trial_work[@]}"; do
  [[ -L "$HOME/.agents/skills.work/$name" && ! -L "$HOME/.agents/skills/$name" ]] || fail "$name not scoped to Work"
  [[ $(<"$HOME/.agents/skills.work/$name/SKILL.md") == "$name" ]] || fail "wrong target for $name"
done

run_sync() {
  test_expect_status "sync $FIXTURE_CLASS/$FIXTURE_MODE" "$1" zsh -df "$scripts/sync-work-skills.zsh" --update
  [[ ! -e "$shared" && ! -L "$shared" ]] || fail 'work skill left in shared discovery directory'
  [[ $(<"$HOME/.agents/skills.work/gdkbox-workflows/SKILL.md") == authored ]] || fail 'locally authored skill modified'
}

run_sync 0
run_sync 0
cmp -s "$lock" "$sandbox/lock-before" || fail 'unchanged update rewrote lockfile'
[[ $(<"$work/SKILL.md") == original ]] || fail 'unchanged snapshot modified'

export FIXTURE_MODE=failure
run_sync 7
cmp -s "$lock" "$sandbox/lock-before" || fail 'failed update rewrote lockfile'

set_class Personal
run_sync 0
set_class Work

# Inside a yadm hook, YADM_HOOK_REPO avoids invoking yadm altogether.
test_expect_status 'hook mode skips yadm' 0 env FORBID_YADM=1 YADM_HOOK_REPO="$HOME/.git" YADM_HOOK_WORK="$HOME" zsh -df "$scripts/sync-work-skills.zsh"

for mode in update partial-failure; do
  export FIXTURE_MODE=$mode
  print original > "$work/SKILL.md"
  print stale > "$work/removed.md"
  if [[ $mode == update ]]; then
    run_sync 0
  else
    run_sync 8
  fi
  [[ $(<"$work/SKILL.md") == updated && ! -e "$work/removed.md" ]] || fail 'updated snapshot not synced back'
  [[ $(jq -r '.skills.esquery.skillFolderHash' "$lock") == updated ]] || fail 'real lockfile update lost'
done

print 'PASS: no-op updates, work isolation, real updates, and failure cleanup'
