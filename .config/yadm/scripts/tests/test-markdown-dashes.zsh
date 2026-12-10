#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
repo_root=${scripts:h:h:h}
validator="$scripts/validators/check-markdown-dashes.py"
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox python3
trap test_cleanup EXIT

write_md() {
  local name=$1
  local target="$TEST_SANDBOX/$name.md"
  cat > "$target"
  print -r -- "$target"
}

# 1. Argument validation rejects missing args and flags.
test_expect_status 'rejects missing arguments' 2 python3 "$validator"
test_expect_status 'rejects option flag' 2 python3 "$validator" --strict

# 2. writing-style.md passes even though it cites literal em-dash and -- inside code spans.
test_expect_status 'repo writing-style.md passes' 0 python3 "$validator" "$repo_root/.agents/docs/writing-style.md"

# 3. Compliant Markdown with code spans, fences, comments, frontmatter, tables, flags, and en-dashes passes.
md=$(write_md valid-markdown <<'MD'
---
title: Frontmatter — allowed -- ignored
---

# Heading

Use a single hyphen - or commas, or parentheses. Ranges use en-dashes (1–2 sentences, 000–099).
CLI flags like --all and --no-verify pass outside code spans too.
Literal examples in inline code spans: `—`, `--`, `` `—` -- `x` ``.
Links with dashes pass: [example](https://example.com/a--b) and <https://example.com/x--y>.

<!-- HTML comment with — and -- stays ignored -->

<!--
Multi-line HTML comment
with — and -- stays ignored
-->

| Col A | Col B |
| ----- | :---: |
| `a — b` | value |

---

```markdown
Fenced backtick block with — and -- stays ignored.
```

~~~text
Fenced tilde block with — and -- stays ignored.
~~~

> ```sh
> echo "quoted fence — --"
> ```
MD
)
test_expect_status 'valid markdown passes' 0 python3 "$validator" "$md"

# 4. Em-dash in prose fails with file and line number.
md=$(write_md prose-em-dash <<'MD'
# Title

Connect to the client address — one layer less to fail.
MD
)
test_expect_status 'prose em-dash fails' 1 python3 "$validator" "$md"
grep -q ':3: em-dash (U+2014) in Markdown prose:' "$TEST_SANDBOX/output" ||
  test_fail 'missing em-dash diagnostic'

# 5. Spaced double-hyphen in prose fails, including between code spans.
md=$(write_md prose-double-hyphen <<'MD'
# Title

First clause -- second clause.
`foo` -- `bar`
MD
)
test_expect_status 'prose double-hyphen fails' 1 python3 "$validator" "$md"
grep -q ':3: double-hyphen (--) in Markdown prose:' "$TEST_SANDBOX/output" ||
  test_fail 'missing double-hyphen line 3 diagnostic'
grep -q ':4: double-hyphen (--) in Markdown prose:' "$TEST_SANDBOX/output" ||
  test_fail 'missing double-hyphen line 4 diagnostic'

# 6. Inline backtick-quoted HTML comment does not mask following prose em-dash.
md=$(write_md inline-code-comment-marker <<'MD'
The marker `<!--` starts a comment — not here.
MD
)
test_expect_status 'code-quoted comment marker does not mask em-dash' 1 python3 "$validator" "$md"
grep -q ':1: em-dash (U+2014) in Markdown prose:' "$TEST_SANDBOX/output" ||
  test_fail 'missing em-dash after code-quoted comment marker'

# 7. Inline triple-backtick code span at line start is not mistaken for a fenced block.
md=$(write_md inline-triple-backtick <<'MD'
```code``` followed by — fails.
MD
)
test_expect_status 'inline triple-backtick span does not open fence' 1 python3 "$validator" "$md"
grep -q ':1: em-dash (U+2014) in Markdown prose:' "$TEST_SANDBOX/output" ||
  test_fail 'missing em-dash after inline triple-backtick span'

print 'PASS: check-markdown-dashes rejects em-dashes and prose double-hyphens in Markdown'
