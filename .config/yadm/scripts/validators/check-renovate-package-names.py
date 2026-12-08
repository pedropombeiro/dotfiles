#!/usr/bin/env python3
"""Reject mise backend prefixes in Renovate matchPackageNames rules.

Renovate's matchPackageNames and excludePackageNames matchers test packageName,
not depName. The mise manager strips the backend prefix (such as npm: or
github:) from packageName, and custom regex managers capture the bare package
name. A rule that requires a backend prefix in matchPackageNames therefore
matches no dependency and fails silently.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from typing import Any

MISE_MANAGERS = frozenset({"mise", "custom.regex", "regex"})

MISE_BACKENDS = frozenset(
    {
        "aqua",
        "asdf",
        "cargo",
        "conda",
        "core",
        "dotnet",
        "forgejo",
        "gem",
        "github",
        "gitlab",
        "go",
        "npm",
        "packslip",
        "pipx",
        "pypi",
        "spinel",
        "spm",
        "ubi",
        "uv",
        "vfox",
    }
)

PACKAGE_NAME_FIELDS = ("matchPackageNames", "excludePackageNames")
PACKAGE_PATTERN_FIELDS = ("matchPackagePatterns", "excludePackagePatterns")

REGEX_LITERAL_RE = re.compile(r"^/(.+)/([a-zA-Z]*)$")
LITERAL_PREFIX_RE = re.compile(r"^([a-z][a-z0-9-]*):(.*)$")
GROUP_COLON_INSIDE_RE = re.compile(
    r"^\((?:\?:)?([a-z][a-z0-9-]*:(?:\|[a-z][a-z0-9-]*:)*)\)(?![?*]|\{0\b)(.*)$"
)
GROUP_COLON_OUTSIDE_RE = re.compile(
    r"^\((?:\?:)?([a-z][a-z0-9-]*(?:\|[a-z][a-z0-9-]*)*)\)\??:(?![?*]|\{0\b)(.*)$"
)


def rule_applies_to_mise(rule: dict[str, Any], implicit_manager: str | None = None) -> bool:
    """Return True when a packageRule can match mise or custom.regex dependencies."""
    if implicit_manager is not None:
        return implicit_manager in MISE_MANAGERS

    match_managers = rule.get("matchManagers")
    if isinstance(match_managers, list) and match_managers:
        for manager in match_managers:
            if not isinstance(manager, str):
                continue
            if manager in MISE_MANAGERS or manager.startswith("/"):
                return True
        return False

    exclude_managers = rule.get("excludeManagers")
    if isinstance(exclude_managers, list) and {"mise", "custom.regex"}.issubset(set(exclude_managers)):
        return False

    return True


def find_backend_prefix_in_literal(entry: str) -> tuple[str, str] | None:
    """Return (backend, rest) if an exact or glob packageName starts with a mise backend."""
    match = LITERAL_PREFIX_RE.match(entry)
    if not match:
        return None
    backend, rest = match.group(1), match.group(2)
    if backend in MISE_BACKENDS and not rest.startswith("//"):
        return backend, rest
    return None


def find_backend_prefix_in_regex(pattern: str) -> tuple[str, str] | None:
    """Return (backend, rest) if a regex requires a mise backend prefix."""
    body = pattern[1:] if pattern.startswith("^") else pattern

    direct = find_backend_prefix_in_literal(body)
    if direct is not None:
        return direct

    inside = GROUP_COLON_INSIDE_RE.match(body)
    if inside:
        alternatives = [alt[:-1] for alt in inside.group(1).split("|")]
        if alternatives and all(alt in MISE_BACKENDS for alt in alternatives):
            return "|".join(alternatives), inside.group(2)

    outside = GROUP_COLON_OUTSIDE_RE.match(body)
    if outside:
        alternatives = outside.group(1).split("|")
        if alternatives and all(alt in MISE_BACKENDS for alt in alternatives):
            return "|".join(alternatives), outside.group(2)

    return None


def check_entry(entry: str, *, regex_only: bool) -> tuple[str, str, bool] | None:
    """Inspect a matcher entry and return (backend, rest, is_regex) on violation."""
    candidate = entry[1:] if (not regex_only and entry.startswith("!")) else entry

    if regex_only:
        found = find_backend_prefix_in_regex(candidate)
        return (found[0], found[1], True) if found else None

    regex_match = REGEX_LITERAL_RE.match(candidate)
    if regex_match:
        found = find_backend_prefix_in_regex(regex_match.group(1))
        return (found[0], found[1], True) if found else None

    found = find_backend_prefix_in_literal(candidate)
    return (found[0], found[1], False) if found else None


def suggest_optional_regex(rest: str) -> str:
    """Build an optional-prefix regex suggestion for a literal package name."""
    escaped = re.sub(r"([.^$+?{}\[\]\\|()])", r"\\\1", rest)
    return f"/^([a-z]+:)?{escaped}$/"


def iter_rule_lists(data: dict[str, Any]) -> list[tuple[str, list[Any], str | None]]:
    """Collect top-level and manager-scoped packageRules lists."""
    lists: list[tuple[str, list[Any], str | None]] = []
    top_rules = data.get("packageRules")
    if isinstance(top_rules, list):
        lists.append(("packageRules", top_rules, None))

    for key, value in data.items():
        if key == "packageRules" or not isinstance(value, dict):
            continue
        nested_rules = value.get("packageRules")
        if isinstance(nested_rules, list):
            lists.append((f"{key}.packageRules", nested_rules, key))

    return lists


def validate_file(path: Path) -> list[str]:
    """Validate one Renovate JSON config file and return error messages."""
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        return [f"{path}: failed to parse JSON: {exc}"]

    if not isinstance(data, dict):
        return [f"{path}: expected a JSON object at top level"]

    errors: list[str] = []
    for section, rules, implicit_manager in iter_rule_lists(data):
        for idx, rule in enumerate(rules):
            if not isinstance(rule, dict) or not rule_applies_to_mise(rule, implicit_manager):
                continue

            desc = rule.get("description")
            label = f"{section}[{idx}]"
            if isinstance(desc, str) and desc:
                short_desc = desc if len(desc) <= 60 else f"{desc[:57]}..."
                label = f'{label} ("{short_desc}")'

            fields: list[tuple[str, bool]] = [
                *((field, False) for field in PACKAGE_NAME_FIELDS),
                *((field, True) for field in PACKAGE_PATTERN_FIELDS),
            ]
            for field, regex_only in fields:
                values = rule.get(field)
                if not isinstance(values, list):
                    continue
                for entry in values:
                    if not isinstance(entry, str):
                        continue
                    violation = check_entry(entry, regex_only=regex_only)
                    if violation is None:
                        continue
                    backend, rest, is_regex = violation
                    if is_regex or "*" in rest:
                        fix_hint = (
                            f"Make the backend prefix optional with ([a-z]+:)? in {field}, "
                            "or move the prefixed mise tool key to matchDepNames."
                        )
                    else:
                        suggestion = suggest_optional_regex(rest)
                        fix_hint = (
                            f'Use "{suggestion}" in {field}, '
                            "or move the prefixed mise tool key to matchDepNames."
                        )
                    errors.append(
                        f'{path}: {label}: {field} entry "{entry}" requires mise backend prefix "{backend}:".\n'
                        "  Renovate strips the backend prefix from packageName for mise and custom.regex "
                        "dependencies, so this rule fails silently.\n"
                        f"  {fix_hint}"
                    )

    return errors


def main(argv: list[str]) -> int:
    if not argv or any(arg == "" or arg.startswith("-") for arg in argv):
        print(
            "usage: check-renovate-package-names.py <renovate-config> [<renovate-config> ...]",
            file=sys.stderr,
        )
        return 2

    all_errors: list[str] = []
    for raw_path in argv:
        all_errors.extend(validate_file(Path(raw_path)))

    if all_errors:
        for err in all_errors:
            print(err, file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
