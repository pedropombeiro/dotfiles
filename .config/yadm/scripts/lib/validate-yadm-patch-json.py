#!/usr/bin/env python3
"""Validate JSON and JSONC files produced by applying a YADM patch."""

import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

TEMPLATE_CONDITION = re.compile(r"(?:^|,)(?:t|template|yadm)(?:\.[^,]*)?(?:,|$)")
HUNK_HEADER = re.compile(rb"^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@")
C_ESCAPES = {
    b"a": b"\a",
    b"b": b"\b",
    b"t": b"\t",
    b"n": b"\n",
    b"v": b"\v",
    b"f": b"\f",
    b"r": b"\r",
    b"\\": b"\\",
    b'"': b'"',
}


def load_sync_module():
    scripts_dir = Path(__file__).resolve().parent.parent
    sync_path = scripts_dir / "sync-opencode-cli-config.py"
    spec = importlib.util.spec_from_file_location("sync_opencode_cli_config", sync_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Could not load {sync_path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def unquote_git_path(raw):
    if len(raw) >= 2 and raw[0:1] == b'"' and raw[-1:] == b'"':
        out = bytearray()
        i = 1
        end = len(raw) - 1
        while i < end:
            ch = raw[i : i + 1]
            if ch != b"\\" or i + 1 >= end:
                out.extend(ch)
                i += 1
                continue
            nxt = raw[i + 1 : i + 2]
            if nxt in C_ESCAPES:
                out.extend(C_ESCAPES[nxt])
                i += 2
            elif b"0" <= nxt <= b"7":
                octal = raw[i + 1 : min(i + 4, end)]
                digits = bytearray()
                for byte in octal:
                    if ord("0") <= byte <= ord("7"):
                        digits.append(byte)
                    else:
                        break
                out.append(int(digits.decode("ascii"), 8) & 0xFF)
                i += 1 + len(digits)
            else:
                out.extend(nxt)
                i += 2
        return out.decode("utf-8", errors="surrogateescape")
    return raw.decode("utf-8", errors="surrogateescape")


def clean_git_env():
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env["GIT_CONFIG_NOSYSTEM"] = "1"
    env["GIT_CONFIG_GLOBAL"] = "/dev/null"
    return env


def collect_paths(patch_file, git_env):
    target_paths = set()
    source_paths = set()

    # git apply --numstat -z outputs unquoted target paths (and old/new pairs
    # when a rename uses the empty-path form).
    result = subprocess.run(
        ["git", "apply", "--numstat", "-z", "--", str(patch_file)],
        env=git_env,
        capture_output=True,
        check=True,
    )
    entries = result.stdout.split(b"\0")
    idx = 0
    while idx < len(entries):
        entry = entries[idx]
        idx += 1
        if not entry:
            continue
        parts = entry.split(b"\t", 2)
        if len(parts) < 3:
            continue
        path_bytes = parts[2]
        if path_bytes == b"":
            if idx + 1 < len(entries):
                old_path = entries[idx].decode("utf-8", errors="surrogateescape")
                new_path = entries[idx + 1].decode("utf-8", errors="surrogateescape")
                source_paths.add(old_path)
                source_paths.add(new_path)
                target_paths.add(new_path)
                idx += 2
        else:
            path_str = path_bytes.decode("utf-8", errors="surrogateescape")
            source_paths.add(path_str)
            target_paths.add(path_str)

    # git apply --numstat -z reports only the destination on renames/copies;
    # scan diff headers (outside hunk bodies) for pre-image paths.
    old_rem = 0
    new_rem = 0
    for line in patch_file.read_bytes().splitlines():
        if old_rem > 0 or new_rem > 0:
            if line.startswith(b"\\"):
                continue
            if line.startswith(b"-"):
                old_rem -= 1
            elif line.startswith(b"+"):
                new_rem -= 1
            else:
                old_rem -= 1
                new_rem -= 1
            continue

        match = HUNK_HEADER.match(line)
        if match:
            old_rem = int(match.group(1)) if match.group(1) is not None else 1
            new_rem = int(match.group(2)) if match.group(2) is not None else 1
            continue

        if line.startswith((b"rename from ", b"copy from ")):
            raw = line.split(b" ", 2)[2]
            source_paths.add(unquote_git_path(raw))
        elif line.startswith(b"--- "):
            raw = line[4:]
            if raw == b"/dev/null":
                continue
            if not raw.startswith(b'"') and b"\t" in raw:
                raw = raw.split(b"\t", 1)[0]
            decoded = unquote_git_path(raw)
            if decoded.startswith("a/"):
                decoded = decoded[2:]
            source_paths.add(decoded)

    return source_paths, target_paths


def is_safe_relative(rel):
    if not rel:
        return False
    p = Path(rel)
    if p.is_absolute():
        return False
    parts = p.parts
    if not parts or parts[0] == ".git" or ".." in parts:
        return False
    return True


def seed_scratch(home_dir, scratch_dir, source_paths):
    for rel in sorted(source_paths):
        if not is_safe_relative(rel):
            continue
        src = home_dir / rel
        dst = scratch_dir / rel
        if src.is_symlink():
            dst.parent.mkdir(parents=True, exist_ok=True)
            os.symlink(os.readlink(src), dst)
        elif src.is_file():
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)


def classify_file(rel_path):
    """Return 'cli_base_jsonc', 'jsonc', 'json', or None when not checked."""
    name = rel_path.name
    if "##" in name:
        base_name, conditions = name.split("##", 1)
        if TEMPLATE_CONDITION.search(conditions):
            return None
    else:
        base_name = name

    if base_name == "cli.base.json":
        return "cli_base_jsonc"
    if base_name == "opencode.json" or base_name.endswith(".jsonc"):
        return "jsonc"
    if base_name.endswith(".json"):
        return "json"
    return None


def validate_patch(home_dir, patch_file):
    git_env = clean_git_env()
    source_paths, target_paths = collect_paths(patch_file, git_env)

    checked_targets = sorted(
        rel
        for rel in target_paths
        if is_safe_relative(rel) and classify_file(Path(rel)) is not None
    )
    if not checked_targets:
        return []

    sync_module = load_sync_module()

    with tempfile.TemporaryDirectory(prefix="yadm-patch-check.") as tmp:
        scratch = Path(tmp)
        seed_scratch(home_dir, scratch, source_paths)
        subprocess.run(
            ["git", "init", "-q"],
            cwd=scratch,
            env=git_env,
            check=True,
        )
        subprocess.run(
            ["git", "apply", "--", str(patch_file)],
            cwd=scratch,
            env=git_env,
            check=True,
        )

        errors = []
        for rel in checked_targets:
            path = scratch / rel
            if path.is_symlink() or not path.is_file():
                continue

            kind = classify_file(Path(rel))
            label = "JSON" if kind == "json" else "JSONC"
            try:
                text = path.read_text(encoding="utf-8")
                if kind == "cli_base_jsonc":
                    sync_module.require_object(sync_module.parse_jsonc(text), rel)
                elif kind == "jsonc":
                    sync_module.parse_jsonc(text)
                else:
                    json.loads(text)
            except (UnicodeDecodeError, ValueError, TypeError) as exc:
                errors.append(f"error: invalid {label} in {rel}: {exc}")

        return errors


def main():
    if len(sys.argv) != 3:
        print(
            "usage: validate-yadm-patch-json.py <home-dir> <patch-file>",
            file=sys.stderr,
        )
        sys.exit(2)

    home_dir = Path(sys.argv[1]).resolve()
    patch_file = Path(sys.argv[2]).resolve()
    errors = validate_patch(home_dir, patch_file)
    if errors:
        for line in errors:
            print(line, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"validate-yadm-patch-json: {error}", file=sys.stderr)
        sys.exit(1)
