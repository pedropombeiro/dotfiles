#!/usr/bin/env python3
"""Merge tracked OpenCode CLI base settings into the untracked cli.json."""

import copy
import json
import os
import re
import sys
import tempfile
from pathlib import Path

DEFAULT_SCHEMA = "https://opencode.ai/v2/cli.json"

# Each pattern matches a whole JSON string first, so comment markers and
# brackets inside strings, such as the "//" in "$schema", are kept as-is.
STRING = r'"(?:\\.|[^"\\])*"'
COMMENT = re.compile(rf"({STRING})|//[^\n]*|/\*.*?\*/", re.DOTALL)
TRAILING_COMMA = re.compile(rf"({STRING})|,(?=\s*[}}\]])")


def parse_jsonc(text):
    # A comment becomes a space so it never joins the tokens around it.
    text = COMMENT.sub(lambda match: match[1] or " ", text)
    return json.loads(TRAILING_COMMA.sub(lambda match: match[1] or "", text))


def require_object(value, label):
    if not isinstance(value, dict):
        raise TypeError(f"Expected a JSON object in {label}")
    return value


def prune_removed(current, previous, base, protected_keys=frozenset({"$schema"})):
    for key, prev_value in previous.items():
        if key in protected_keys or key not in current:
            continue
        if key not in base:
            if isinstance(prev_value, dict) and isinstance(current[key], dict):
                prune_removed(current[key], prev_value, {}, protected_keys=frozenset())
                if not current[key]:
                    del current[key]
            elif current[key] == prev_value:
                del current[key]
        elif (
            isinstance(prev_value, dict)
            and isinstance(base[key], dict)
            and isinstance(current[key], dict)
        ):
            prune_removed(
                current[key], prev_value, base[key], protected_keys=frozenset()
            )


def deep_merge(target, source):
    for key, value in source.items():
        if isinstance(value, dict) and isinstance(target.get(key), dict):
            deep_merge(target[key], value)
        else:
            target[key] = copy.deepcopy(value)


def atomic_write(path, content, mode=0o644):
    if path.is_symlink():
        raise ValueError(f"Refusing to replace symlink: {path}")
    if path.exists():
        if path.read_text(encoding="utf-8") == content:
            return False
        mode = path.stat().st_mode & 0o777
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", dir=path.parent, delete=False
        ) as output:
            temporary = Path(output.name)
            output.write(content)
        temporary.chmod(mode)
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return True


def sync(base_path, target_path, state_path):
    if base_path.is_symlink() and not base_path.exists():
        raise ValueError(f"Dangling symlink: {base_path}")
    if not base_path.exists():
        return False
    if target_path.is_symlink():
        raise ValueError(f"Refusing to replace symlink: {target_path}")
    if state_path.is_symlink():
        raise ValueError(f"Refusing to replace symlink: {state_path}")

    base = require_object(parse_jsonc(base_path.read_text(encoding="utf-8")), base_path)
    current = (
        require_object(json.loads(target_path.read_text(encoding="utf-8")), target_path)
        if target_path.exists()
        else {}
    )
    previous = (
        require_object(json.loads(state_path.read_text(encoding="utf-8")), state_path)
        if state_path.exists()
        else {}
    )

    merged = copy.deepcopy(current)
    prune_removed(merged, previous, base)
    deep_merge(merged, base)
    if "$schema" not in merged:
        merged = {"$schema": DEFAULT_SCHEMA, **merged}

    changed = atomic_write(
        target_path, json.dumps(merged, indent=2) + "\n", mode=0o644
    )
    atomic_write(state_path, json.dumps(base, indent=2) + "\n", mode=0o600)
    return changed


def main():
    config_root = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    state_root = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    sync(
        config_root / "opencode/cli.base.json",
        config_root / "opencode/cli.json",
        state_root / "yadm/opencode-cli-base.json",
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, TypeError) as error:
        print(f"sync-opencode-cli-config: {error}", file=sys.stderr)
        sys.exit(1)
