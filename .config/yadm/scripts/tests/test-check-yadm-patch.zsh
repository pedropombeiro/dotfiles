#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
validator="$scripts/validators/check-yadm-patch.sh"
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox python3 cp mkdir rm
trap test_cleanup EXIT

yadm_repo="$XDG_DATA_HOME/yadm/repo.git"
mkdir -p "$yadm_repo"
git init --bare -q "$yadm_repo"

mkdir -p \
  "$HOME/.config/opencode" \
  "$HOME/Developer/gitlab.com"

cat > "$HOME/.config/opencode/cli.base.json##default" <<'JSONC'
// Default CLI config
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "plugins": [
    "./local-plugins/tui/permission-mode",
    "opencode-tmux-indicator@1.1.0",
  ],
}
JSONC

cat > "$HOME/.config/opencode/cli.base.json##class.Work" <<'JSONC'
// Work CLI config
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "plugins": [
    "./local-plugins/tui/permission-mode",
    "opencode-tmux-indicator@1.1.0",
  ],
}
JSONC

cat > "$HOME/.config/opencode/env-protection.json##class.NAS" <<'JSON'
{
  "secretDirs": [],
  "secretFiles": []
}
JSON

cat > "$HOME/.config/opencode/opencode.json##template" <<'TMPL'
{
  // Rendered by yadm alt
  {% if yadm.class == "Work" %}
  "work": true,
  {% endif %}
  "shared": true
}
TMPL

cat > "$HOME/Developer/gitlab.com/opencode.jsonc##class.Work" <<'JSONC'
// Work project defaults
{
  "autoupdate": false,
}
JSONC

cat > "$HOME/notes.md" <<'MD'
# Notes

-- keep this separator
MD

git --git-dir="$yadm_repo" --work-tree="$HOME" add \
  .config/opencode/cli.base.json##default \
  .config/opencode/cli.base.json##class.Work \
  .config/opencode/env-protection.json##class.NAS \
  .config/opencode/opencode.json##template \
  Developer/gitlab.com/opencode.jsonc##class.Work \
  notes.md
git --git-dir="$yadm_repo" --work-tree="$HOME" \
  -c user.name=Test -c user.email=test@example.org \
  commit -qm 'Initial fixtures'

make_patch() {
  local name=$1
  local dir="$TEST_SANDBOX/patch-$name"
  rm -rf "$dir"
  mkdir -p "$dir/a" "$dir/b"
  print -r -- "$dir"
}

generate_patch() {
  local dir=$1
  local rc=0
  (cd "$dir" && git diff --no-index --no-prefix a b > "$dir/change.patch") || rc=$?
  (( rc == 1 )) || test_fail "expected diff exit status 1 in $dir, got $rc"
}

seed_pair() {
  local dir=$1 rel=$2
  mkdir -p "$dir/a/${rel:h}" "$dir/b/${rel:h}"
  cp "$HOME/$rel" "$dir/a/$rel"
  cp "$HOME/$rel" "$dir/b/$rel"
}

# 1. Argument validation still rejects options and missing files.
test_expect_status 'rejects option flag' 2 "$validator" --check
test_expect_status 'rejects missing arguments' 2 "$validator"
test_expect_status 'rejects missing file' 2 "$validator" "$TEST_SANDBOX/does-not-exist.patch"

# 2. Valid JSONC edit to both cli.base.json alternates passes and leaves HOME untouched.
before_default=$(cat "$HOME/.config/opencode/cli.base.json##default")
dir=$(make_patch valid-cli-base)
seed_pair "$dir" ".config/opencode/cli.base.json##default"
seed_pair "$dir" ".config/opencode/cli.base.json##class.Work"
for alt in default class.Work; do
  cat > "$dir/b/.config/opencode/cli.base.json##$alt" <<'JSONC'
// Updated CLI config
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "plugins": [
    {
      "name": "./local-plugins/tui/provider-credits",
    },
    "./local-plugins/tui/permission-mode",
    "opencode-tmux-indicator@1.1.0",
  ],
}
JSONC
done
generate_patch "$dir"
test_expect_status 'valid cli.base.json alternates pass' 0 "$validator" "$dir/change.patch"
test_assert_equal 'HOME unchanged after validation' "$before_default" "$(cat "$HOME/.config/opencode/cli.base.json##default")"

# 3. Missing comma in both cli.base.json alternates fails and reports both files.
dir=$(make_patch broken-cli-base)
seed_pair "$dir" ".config/opencode/cli.base.json##default"
seed_pair "$dir" ".config/opencode/cli.base.json##class.Work"
for alt in default class.Work; do
  cat > "$dir/b/.config/opencode/cli.base.json##$alt" <<'JSONC'
// Broken CLI config
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "plugins": [
    {
      "name": "./local-plugins/tui/provider-credits"
    }
    "./local-plugins/tui/permission-mode",
  ],
}
JSONC
done
generate_patch "$dir"
test_expect_status 'missing comma in cli.base.json alternates fails' 1 "$validator" "$dir/change.patch"
grep -q 'invalid JSONC in .config/opencode/cli.base.json##default' "$TEST_SANDBOX/output" ||
  test_fail 'missing diagnostic for cli.base.json##default'
grep -q 'invalid JSONC in .config/opencode/cli.base.json##class.Work' "$TEST_SANDBOX/output" ||
  test_fail 'missing diagnostic for cli.base.json##class.Work'

# 4. Non-object top-level JSON in cli.base.json alternate fails.
dir=$(make_patch non-object-cli-base)
seed_pair "$dir" ".config/opencode/cli.base.json##default"
print '["not", "an", "object"]' > "$dir/b/.config/opencode/cli.base.json##default"
generate_patch "$dir"
test_expect_status 'non-object cli.base.json alternate fails' 1 "$validator" "$dir/change.patch"
grep -q 'Expected a JSON object' "$TEST_SANDBOX/output" ||
  test_fail 'missing non-object diagnostic'

# 5. Template alternates containing Jinja markers are skipped from raw JSON parsing.
dir=$(make_patch template-alt)
seed_pair "$dir" ".config/opencode/opencode.json##template"
cat > "$dir/b/.config/opencode/opencode.json##template" <<'TMPL'
{
  // Rendered by yadm alt
  {% if yadm.class == "Work" %}
  "work": true,
  "extra": true,
  {% endif %}
  "shared": true
}
TMPL
generate_patch "$dir"
test_expect_status 'template alternates skip raw JSON parsing' 0 "$validator" "$dir/change.patch"

# 6. Non-template strict JSON alternates reject comments and syntax errors.
dir=$(make_patch strict-json-alt)
seed_pair "$dir" ".config/opencode/env-protection.json##class.NAS"
cat > "$dir/b/.config/opencode/env-protection.json##class.NAS" <<'JSONC'
{
  // comments are not valid in strict JSON
  "secretDirs": [],
  "secretFiles": []
}
JSONC
generate_patch "$dir"
test_expect_status 'strict JSON alternate rejects JSONC comment' 1 "$validator" "$dir/change.patch"
grep -q 'invalid JSON in .config/opencode/env-protection.json##class.NAS' "$TEST_SANDBOX/output" ||
  test_fail 'missing strict JSON diagnostic'

# 7. .jsonc alternates accept comments/trailing commas and reject broken JSONC.
dir=$(make_patch valid-jsonc-alt)
seed_pair "$dir" "Developer/gitlab.com/opencode.jsonc##class.Work"
cat > "$dir/b/Developer/gitlab.com/opencode.jsonc##class.Work" <<'JSONC'
// Work project defaults
{
  "autoupdate": false,
  "share": "disabled",
}
JSONC
generate_patch "$dir"
test_expect_status 'valid jsonc alternate passes' 0 "$validator" "$dir/change.patch"

dir=$(make_patch broken-jsonc-alt)
seed_pair "$dir" "Developer/gitlab.com/opencode.jsonc##class.Work"
cat > "$dir/b/Developer/gitlab.com/opencode.jsonc##class.Work" <<'JSONC'
{
  "autoupdate": false
  "share": "disabled"
}
JSONC
generate_patch "$dir"
test_expect_status 'broken jsonc alternate fails' 1 "$validator" "$dir/change.patch"
grep -q 'invalid JSONC in Developer/gitlab.com/opencode.jsonc##class.Work' "$TEST_SANDBOX/output" ||
  test_fail 'missing jsonc diagnostic'

# 8. Brand-new JSONC alternate is validated too.
dir=$(make_patch new-broken-alt)
mkdir -p "$dir/b/.config/opencode"
print '{"plugins": [{"name": "a"} "b"]}' > "$dir/b/.config/opencode/cli.base.json##class.NAS"
generate_patch "$dir"
test_expect_status 'new broken cli.base.json alternate fails' 1 "$validator" "$dir/change.patch"
grep -q 'invalid JSONC in .config/opencode/cli.base.json##class.NAS' "$TEST_SANDBOX/output" ||
  test_fail 'missing new-file JSONC diagnostic'

# 9. Deleting a JSON file passes cleanly.
dir=$(make_patch delete-json)
mkdir -p "$dir/a/.config/opencode"
cp "$HOME/.config/opencode/env-protection.json##class.NAS" "$dir/a/.config/opencode/env-protection.json##class.NAS"
generate_patch "$dir"
test_expect_status 'deleting a JSON file passes' 0 "$validator" "$dir/change.patch"

# 10. Renaming a JSON file validates the post-rename content.
rename_repo="$TEST_SANDBOX/rename-repo"
mkdir -p "$rename_repo/.config/opencode"
cp "$HOME/.config/opencode/env-protection.json##class.NAS" "$rename_repo/.config/opencode/"
git -C "$rename_repo" init -q
git -C "$rename_repo" add .
git -C "$rename_repo" -c user.name=Test -c user.email=test@example.org commit -qm 'init'
git -C "$rename_repo" mv \
  .config/opencode/env-protection.json##class.NAS \
  .config/opencode/env-protection.json##class.Backup
print '{"broken": ' > "$rename_repo/.config/opencode/env-protection.json##class.Backup"
git -C "$rename_repo" add .
git -C "$rename_repo" diff --cached -M > "$TEST_SANDBOX/rename-broken.patch"
test_expect_status 'broken renamed JSON file fails' 1 "$validator" "$TEST_SANDBOX/rename-broken.patch"
grep -q 'invalid JSON in .config/opencode/env-protection.json##class.Backup' "$TEST_SANDBOX/output" ||
  test_fail 'missing renamed-file JSON diagnostic'

# 11. Non-JSON patch with a deleted `-- ...` line does not confuse header parsing.
dir=$(make_patch non-json-dashes)
seed_pair "$dir" "notes.md"
cat > "$dir/b/notes.md" <<'MD'
# Notes

Updated line
MD
generate_patch "$dir"
test_expect_status 'non-JSON patch with deleted dashes passes' 0 "$validator" "$dir/change.patch"

print 'PASS: check-yadm-patch validates JSON and JSONC patches without mutating HOME'
