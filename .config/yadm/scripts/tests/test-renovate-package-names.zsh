#!/usr/bin/env zsh

emulate -LR zsh
setopt err_exit pipe_fail

scripts=${0:A:h:h}
repo_root=${scripts:h:h:h}
validator="$scripts/validators/check-renovate-package-names.py"
source "$scripts/tests/lib/test-helpers.zsh"
test_sandbox python3
trap test_cleanup EXIT

write_config() {
  local name=$1
  local target="$TEST_SANDBOX/$name.json"
  cat > "$target"
  print -r -- "$target"
}

# 1. Argument validation rejects missing args and flags.
test_expect_status 'rejects missing arguments' 2 python3 "$validator"
test_expect_status 'rejects option flag' 2 python3 "$validator" --strict

# 2. The repository's own .renovaterc.json passes cleanly.
test_expect_status 'repo .renovaterc.json passes' 0 python3 "$validator" "$repo_root/.renovaterc.json"

# 3. Valid rules pass: optional-prefix regexes, bare packageNames, matchDepNames, and non-mise managers.
cfg=$(write_config valid-rules <<'JSON'
{
  "packageRules": [
    {
      "description": "Optional-prefix regexes across mise and custom.regex",
      "matchManagers": ["mise", "custom.regex"],
      "matchPackageNames": [
        "/^([a-z]+:)?@opencode/cli$/",
        "/^(npm:)?renovate$/",
        "/^(?:github:|aqua:)?ipinfo/cli$/",
        "pedropombeiro/opencode-legacy-glibc",
        "/opencode/"
      ],
      "enabled": false
    },
    {
      "description": "Backend prefix is valid in matchDepNames",
      "matchManagers": ["mise"],
      "matchDepNames": ["aqua:carapace-sh/carapace-bin", "npm:@opencode/cli"],
      "enabled": false
    },
    {
      "description": "Non-mise managers are ignored",
      "matchManagers": ["github-actions"],
      "matchPackageNames": ["github:actions/checkout"]
    },
    {
      "description": "Rules explicitly excluding mise and custom.regex are ignored",
      "excludeManagers": ["mise", "custom.regex"],
      "matchPackageNames": ["npm:something"]
    },
    {
      "description": "HTTPS git-refs URLs are not mise backend prefixes",
      "matchPackageNames": ["https://github.com/catppuccin/bat.git"]
    }
  ]
}
JSON
)
test_expect_status 'valid rules pass' 0 python3 "$validator" "$cfg"

# 4. Exact backend-prefixed matchPackageNames fails for mise rules.
cfg=$(write_config exact-npm-prefix <<'JSON'
{
  "packageRules": [
    {
      "description": "Broken OpenCode hold",
      "matchManagers": ["mise", "custom.regex"],
      "matchPackageNames": ["npm:@opencode/cli"],
      "enabled": false
    }
  ]
}
JSON
)
test_expect_status 'exact npm: prefix fails' 1 python3 "$validator" "$cfg"
grep -q 'requires mise backend prefix "npm:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing npm: diagnostic'
grep -q '/\^(\[a-z\]+:)?@opencode/cli\$/' "$TEST_SANDBOX/output" ||
  test_fail 'missing optional-prefix regex suggestion'

# 5. Unscoped rules (no matchManagers) also apply to mise and fail on backend prefixes.
cfg=$(write_config unscoped-github-prefix <<'JSON'
{
  "packageRules": [
    {
      "description": "Unscoped rule with github prefix",
      "matchPackageNames": ["github:owner/repo"]
    }
  ]
}
JSON
)
test_expect_status 'unscoped github: prefix fails' 1 python3 "$validator" "$cfg"
grep -q 'requires mise backend prefix "github:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing unscoped github: diagnostic'

# 6. Negated literal and excludePackageNames entries fail on backend prefixes.
cfg=$(write_config negated-and-exclude <<'JSON'
{
  "packageRules": [
    {
      "matchManagers": ["mise"],
      "matchPackageNames": ["!aqua:jdx/mise"],
      "excludePackageNames": ["gem:neovim"]
    }
  ]
}
JSON
)
test_expect_status 'negated and excludePackageNames fail' 1 python3 "$validator" "$cfg"
grep -q 'requires mise backend prefix "aqua:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing negated aqua: diagnostic'
grep -q 'requires mise backend prefix "gem:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing excludePackageNames gem: diagnostic'

# 7. Regex requiring a backend prefix (un-optionalized) fails.
cfg=$(write_config required-regex-prefix <<'JSON'
{
  "packageRules": [
    {
      "matchManagers": ["mise"],
      "matchPackageNames": [
        "/^npm:@opencode/cli$/",
        "/^(npm:)renovate$/",
        "/^(?:github|aqua):owner/repo$/"
      ]
    }
  ]
}
JSON
)
test_expect_status 'required regex prefixes fail' 1 python3 "$validator" "$cfg"
grep -q 'entry "/\^npm:@opencode/cli\$/"' "$TEST_SANDBOX/output" ||
  test_fail 'missing direct regex prefix diagnostic'
grep -q 'entry "/\^(npm:)renovate\$/"' "$TEST_SANDBOX/output" ||
  test_fail 'missing grouped colon-inside regex diagnostic'
grep -q 'entry "/\^(?:github|aqua):owner/repo\$/"' "$TEST_SANDBOX/output" ||
  test_fail 'missing grouped colon-outside regex diagnostic'

# 8. Manager-scoped mise.packageRules and legacy matchPackagePatterns are checked too.
cfg=$(write_config nested-mise-and-patterns <<'JSON'
{
  "mise": {
    "packageRules": [
      {
        "matchPackageNames": ["pipx:neovim-remote"],
        "matchPackagePatterns": ["^cargo:ripgrep$"]
      }
    ]
  }
}
JSON
)
test_expect_status 'nested mise.packageRules and matchPackagePatterns fail' 1 python3 "$validator" "$cfg"
grep -q 'mise.packageRules\[0\].*requires mise backend prefix "pipx:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing nested mise.packageRules diagnostic'
grep -q 'matchPackagePatterns.*requires mise backend prefix "cargo:"' "$TEST_SANDBOX/output" ||
  test_fail 'missing matchPackagePatterns diagnostic'

# 9. Invalid JSON fails cleanly.
cfg=$(write_config invalid-json <<'JSON'
{ "packageRules": [ }
JSON
)
test_expect_status 'invalid JSON fails' 1 python3 "$validator" "$cfg"
grep -q 'failed to parse JSON' "$TEST_SANDBOX/output" ||
  test_fail 'missing invalid JSON diagnostic'

print 'PASS: check-renovate-package-names rejects mise backend prefixes in matchPackageNames'
