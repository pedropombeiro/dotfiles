#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
repo=${scripts:h:h:h}
sync_script=$scripts/sync-opencode-cli-config.py
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox python3 cp mkdir cmp ln
trap test_cleanup EXIT

opencode_dir="$XDG_CONFIG_HOME/opencode"
base_file="$opencode_dir/cli.base.json"
cli_file="$opencode_dir/cli.json"
state_file="$XDG_STATE_HOME/yadm/opencode-cli-base.json"

# 1. Missing cli.base.json is a clean no-op.
test_expect_status 'missing cli.base.json is a no-op' 0 python3 "$sync_script"
[[ ! -e $cli_file ]] || test_fail 'unexpectedly created cli.json without cli.base.json'
[[ ! -e $state_file ]] || test_fail 'unexpectedly created state without cli.base.json'

# 2. Creates cli.json from JSONC base when cli.json is missing.
mkdir -p "$opencode_dir"
cat > "$base_file" <<'JSONC'
// Tracked OpenCode CLI settings
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "keybinds": {
    "agent.cycle": "none", // free Shift+Tab
    "session.first": "ctrl+g",
  },
  "scroll": {
    "speed": 3,
    "acceleration": true /* block comment */,
  },
  "plugins": [
    "./local-plugins/tui/permission-mode",
    "opencode-tmux-indicator@1.1.0",
  ],
}
JSONC

test_expect_status 'initial sync creates cli.json' 0 python3 "$sync_script"
python3 - "$cli_file" "$state_file" <<'PY'
import json, sys
from pathlib import Path
cli = json.loads(Path(sys.argv[1]).read_text())
state = json.loads(Path(sys.argv[2]).read_text())
assert cli == {
    "$schema": "https://opencode.ai/v2/cli.json",
    "keybinds": {"agent.cycle": "none", "session.first": "ctrl+g"},
    "scroll": {"speed": 3, "acceleration": True},
    "plugins": ["./local-plugins/tui/permission-mode", "opencode-tmux-indicator@1.1.0"],
}
assert state == cli
PY

# 3. Idempotent sync does not rewrite cli.json when unchanged.
before_mtime=$(python3 -c 'import os, sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$cli_file")
test_expect_status 'idempotent sync' 0 python3 "$sync_script"
after_mtime=$(python3 -c 'import os, sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$cli_file")
test_assert_equal 'idempotent sync preserves mtime' "$before_mtime" "$after_mtime"

# 4. Preserves UI-owned settings in cli.json while merging managed updates.
python3 - "$cli_file" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
data = json.loads(path.read_text())
data["theme"] = {"name": "gruvbox", "mode": "dark"}
data["session"] = {"sidebar": "hide", "permissions": "autoaccept"}
data["diffs"] = {"wrap": "word"}
data["scroll"]["speed"] = 5  # Simulate an interactive UI change.
path.write_text(json.dumps(data, indent=2) + "\n")
PY

cat > "$base_file" <<'JSONC'
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "keybinds": {
    "agent.cycle": "none",
    "session.last": "ctrl+alt+g"
  },
  "scroll": {
    "acceleration": true
  },
  "plugins": [
    "./local-plugins/tui/permission-mode"
  ]
}
JSONC

test_expect_status 'sync merges updates and prunes removed managed keys' 0 python3 "$sync_script"
python3 - "$cli_file" <<'PY'
import json, sys
from pathlib import Path
cli = json.loads(Path(sys.argv[1]).read_text())
assert cli["theme"] == {"name": "gruvbox", "mode": "dark"}
assert cli["session"] == {"sidebar": "hide", "permissions": "autoaccept"}
assert cli["diffs"] == {"wrap": "word"}
# session.first was removed from base and untouched in cli.json -> pruned.
assert cli["keybinds"] == {"agent.cycle": "none", "session.last": "ctrl+alt+g"}
# scroll.speed was removed from base after user changed it in UI -> user edit preserved.
assert cli["scroll"] == {"speed": 5, "acceleration": True}
# plugins array is replaced rather than concatenated.
assert cli["plugins"] == ["./local-plugins/tui/permission-mode"]
PY

# 5. Removing an entire managed section prunes untouched keys and empty dicts, never $schema.
cat > "$base_file" <<'JSONC'
{
  "plugins": [
    "./local-plugins/tui/permission-mode"
  ]
}
JSONC

test_expect_status 'sync prunes removed section and preserves schema' 0 python3 "$sync_script"
python3 - "$cli_file" <<'PY'
import json, sys
from pathlib import Path
cli = json.loads(Path(sys.argv[1]).read_text())
assert cli["$schema"] == "https://opencode.ai/v2/cli.json"
assert "keybinds" not in cli
assert cli["scroll"] == {"speed": 5}
assert cli["plugins"] == ["./local-plugins/tui/permission-mode"]
PY

# 6. Both real tracked cli.base.json alternates parse and merge cleanly.
for alt in "$repo/.config/opencode/cli.base.json##default" "$repo/.config/opencode/cli.base.json##class.Work"; do
  [[ -f $alt ]] || continue
  cp "$alt" "$base_file"
  test_expect_status "sync real alternate ${alt:t}" 0 python3 "$sync_script"
  python3 - "$cli_file" <<'PY'
import json, sys
from pathlib import Path
cli = json.loads(Path(sys.argv[1]).read_text())
assert cli["keybinds"]["agent.cycle"] == "none"
assert isinstance(cli["plugins"], list) and cli["plugins"]
assert cli["theme"] == {"name": "gruvbox", "mode": "dark"}
assert cli["session"] == {"sidebar": "hide", "permissions": "autoaccept"}
PY
done

# 7. Refuses to replace a symlink cli.json.
cp "$cli_file" "$TEST_SANDBOX/real-cli.json"
rm "$cli_file"
ln -s "$TEST_SANDBOX/real-cli.json" "$cli_file"
test_expect_status 'rejects symlink cli.json' 1 python3 "$sync_script"
[[ -L $cli_file ]] || test_fail 'symlink cli.json was modified'
rm "$cli_file"
cp "$TEST_SANDBOX/real-cli.json" "$cli_file"

# 8. Rejects malformed cli.base.json and malformed cli.json without corrupting files.
cp "$cli_file" "$TEST_SANDBOX/before-cli.json"
cp "$state_file" "$TEST_SANDBOX/before-state.json"
for bad in '{' '{"a": 1 /* unclosed' '["not", "an", "object"]' '{"comma": [1,,2]}'; do
  print -r -- "$bad" > "$base_file"
  test_expect_status "rejects invalid base: $bad" 1 python3 "$sync_script"
  cmp "$cli_file" "$TEST_SANDBOX/before-cli.json"
  cmp "$state_file" "$TEST_SANDBOX/before-state.json"
done

print '{}' > "$base_file"
print '{invalid' > "$cli_file"
test_expect_status 'rejects invalid cli.json' 1 python3 "$sync_script"
test_assert_equal 'invalid cli.json untouched' '{invalid' "$(cat "$cli_file")"
cmp "$state_file" "$TEST_SANDBOX/before-state.json"

print 'PASS: OpenCode CLI config sync, JSONC parsing, pruning, and failure safety'
