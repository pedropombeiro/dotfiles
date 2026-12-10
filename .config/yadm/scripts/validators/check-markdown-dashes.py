#!/usr/bin/env python3
"""Reject em-dashes (U+2014) and spaced prose double-hyphens (--) in Markdown.

Enforces the dash rule in ~/.agents/docs/writing-style.md on Markdown prose
while ignoring YAML frontmatter, fenced code blocks, inline code spans, HTML
comments, table delimiter rows, thematic breaks, and link targets.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

EM_DASH = "\u2014"
PROSE_DOUBLE_HYPHEN_RE = re.compile(r"(?:^|\s)--(?:\s|$)")
BLOCKQUOTE_PREFIX_RE = re.compile(r"^(?:[ \t]*>[ \t]?)*")
FENCE_OPEN_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")
THEMATIC_BREAK_RE = re.compile(r"^[ \t]*-{3,}[ \t]*$")
TABLE_DELIM_RE = re.compile(
    r"^[ \t]*\|?[ \t]*:?-{2,}:?[ \t]*(?:\|[ \t]*:?-{2,}:?[ \t]*)+\|?[ \t]*$"
)
SINGLE_COL_TABLE_DELIM_RE = re.compile(r"^[ \t]*\|[ \t]*:?-{2,}:?[ \t]*\|[ \t]*$")
AUTOLINK_RE = re.compile(r"<https?://[^>]+>")
LINK_TARGET_RE = re.compile(r"\]\([^)\s]+(?:\s+\"[^\"]*\")?\)")


def strip_prose_line(line: str, in_comment: bool) -> tuple[str, bool]:
    """Strip inline code spans and HTML comments from one Markdown line."""
    out: list[str] = []
    i = 0
    n = len(line)

    while i < n:
        if in_comment:
            end = line.find("-->", i)
            if end == -1:
                return "".join(out), True
            out.append(" ")
            i = end + 3
            in_comment = False
            continue

        if line.startswith("<!--", i):
            in_comment = True
            i += 4
            continue

        if line[i] == "`":
            j = i
            while j < n and line[j] == "`":
                j += 1
            ticks = j - i
            closing = line.find("`" * ticks, j)
            while closing != -1:
                # CommonMark requires the closing run to have the exact same length.
                before_ok = closing == j or line[closing - 1] != "`"
                after_idx = closing + ticks
                after_ok = after_idx == n or line[after_idx] != "`"
                if before_ok and after_ok:
                    break
                closing = line.find("`" * ticks, closing + 1)
            if closing != -1:
                out.append("X")
                i = closing + ticks
                continue
            out.append(line[i:j])
            i = j
            continue

        out.append(line[i])
        i += 1

    prose = "".join(out)
    prose = AUTOLINK_RE.sub("X", prose)
    prose = LINK_TARGET_RE.sub("](X)", prose)
    return prose, in_comment


def validate_file(path: Path) -> list[str]:
    """Validate one Markdown file and return violation messages."""
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        return [f"{path}: failed to read UTF-8 text: {exc}"]

    lines = text.splitlines()
    errors: list[str] = []
    in_frontmatter = False
    fence_char: str | None = None
    fence_len = 0
    in_comment = False

    for line_no, raw_line in enumerate(lines, start=1):
        stripped_all = raw_line.strip()

        if line_no == 1 and stripped_all == "---":
            in_frontmatter = True
            continue
        if in_frontmatter:
            if stripped_all in ("---", "..."):
                in_frontmatter = False
            continue

        unquoted = BLOCKQUOTE_PREFIX_RE.sub("", raw_line)

        if fence_char is not None:
            close_re = re.compile(
                rf"^[ \t]*{re.escape(fence_char)}{{{fence_len},}}[ \t]*$"
            )
            if close_re.match(unquoted):
                fence_char = None
                fence_len = 0
            continue

        fence_match = FENCE_OPEN_RE.match(unquoted)
        if fence_match:
            marker, info = fence_match.group(1), fence_match.group(2)
            # Backtick info strings cannot contain backticks in CommonMark;
            # otherwise the line starts with an inline code span, not a fence.
            if not (marker[0] == "`" and "`" in info):
                fence_char = marker[0]
                fence_len = len(marker)
                continue

        if not in_comment and (
            THEMATIC_BREAK_RE.match(unquoted)
            or TABLE_DELIM_RE.match(unquoted)
            or SINGLE_COL_TABLE_DELIM_RE.match(unquoted)
        ):
            continue

        prose, in_comment = strip_prose_line(unquoted, in_comment)

        if EM_DASH in prose:
            errors.append(
                f"{path}:{line_no}: em-dash (U+2014) in Markdown prose: {raw_line.strip()}\n"
                "  Use a single hyphen (-), comma, or parentheses instead "
                "(see ~/.agents/docs/writing-style.md)."
            )

        if PROSE_DOUBLE_HYPHEN_RE.search(prose):
            errors.append(
                f"{path}:{line_no}: double-hyphen (--) in Markdown prose: {raw_line.strip()}\n"
                "  Use a single hyphen (-), comma, or parentheses instead "
                "(see ~/.agents/docs/writing-style.md)."
            )

    return errors


def main(argv: list[str]) -> int:
    if not argv or any(arg == "" or arg.startswith("-") for arg in argv):
        print(
            "usage: check-markdown-dashes.py <markdown-file> [<markdown-file> ...]",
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
