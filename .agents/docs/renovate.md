# Renovate Bot

## Configuration

**Main config**: `~/.renovaterc.json`

**Validate changes**: `yadm enter hk check --step renovate-config-validator`

### Validate with RE2 on QTS

If the `hk` step reports `RE2 not usable, falling back to RegExp`, a passing
result doesn't confirm that Renovate's RE2 engine accepts the patterns. Before
committing regex changes on QTS, run the strict validator in the NAS stack's
pinned Renovate image. From the NAS checkout at `/share/Container`, run:

```sh
image=$(awk '$1 == "image:" && $2 ~ /^renovate\/renovate:.*@sha256:/ { print $2; exit }' \
  compose/renovate/docker-compose.yml)
test -n "$image" && \
  docker run --rm --pull=never --network=none \
    --mount "type=bind,source=$HOME/.renovaterc.json,target=/tmp/dotfiles-renovate.json,readonly" \
    --entrypoint renovate-config-validator "$image" \
    --strict --no-global /tmp/dotfiles-renovate.json
```

The command requires the pinned image to be present locally. It validates the
working copy as repository configuration without starting a bot run or using
the service's credentials. Confirm that validation succeeds without an RE2
fallback warning.

## Managers Configured

| Manager          | Files                                           | Purpose                |
| ---------------- | ----------------------------------------------- | ---------------------- |
| `github-actions` | `.github/workflows/*.yml`                       | Action versions        |
| `mise`           | `.config/mise/config.toml##*`, `conf.d/*.toml*` | Tool versions          |
| `custom.regex`   | mise configs, `opencode.json##*`                | Backend tools, plugins |

## Prefixed Release Tags

Tools pinned to a bare version (`26.5.6`) cannot be compared against v-prefixed
upstream tags without `extractVersionTemplate` on the custom manager:

```json
{
  "extractVersionTemplate": "^v?(?<version>.*)$"
}
```

Tags with a non-`v` prefix need a per-package `extractVersion` rule instead —
see the `ipinfo/cli` (`ipinfo-3.3.2`) and `orf/gping` (`gping-v1.20.4`) rules.
Match the backend generically (`^([a-z]+:)?owner/repo$`) so switching a tool
between `github:` and `aqua:` does not silently break its updates.

## Blocked Branches

Renovate freezes a branch when it contains a commit from an unrecognized author
(`branch.isModified() = true`), and reports it under **PR Edited (Blocked)** on
the Dependency Dashboard. Because these branches are grouped, one wedged branch
stalls every tool in its group.

Ticking the dashboard rebase checkbox only works if the branch still has an
**open PR**. With no open PR, Renovate logs `dependencyDashboardCheck=undefined`
and skips it; delete the remote ref instead and let the next run recreate it:

```bash
gh api -X DELETE repos/<owner>/<repo>/git/refs/heads/renovate/<branch>
```

Check the commit is already on `master` first — the same change is often
re-committed there separately, so tree hashes and patch-ids will differ.

## Adding Package Rules

Rules are evaluated in order; place specific rules after generic ones:

```json
{
  "description": "Clear description of what this rule does",
  "matchManagers": ["manager-name"],
  "matchPackageNames": ["package-name"],
  "matchFileNames": ["file-pattern"],
  "enabled": true,
  "automerge": false,
  "groupName": "group name"
}
```

### Common Matchers

| Matcher             | Example                                        |
| ------------------- | ---------------------------------------------- |
| `matchManagers`     | `["github-actions", "pre-commit", "mise"]`     |
| `matchPackageNames` | `["nodejs", "go"]`                             |
| `matchUpdateTypes`  | `["patch", "minor", "major", "pin", "digest"]` |
| `matchFileNames`    | `[".config/mise/config.toml##distro.qts"]`     |

### Common Actions

| Action              | Purpose                        |
| ------------------- | ------------------------------ |
| `enabled: false`    | Disable updates                |
| `automerge: true`   | Auto-merge when CI passes      |
| `groupName`         | Combine updates into single PR |
| `schedule`          | Limit when PRs are created     |
| `minimumReleaseAge` | Wait before updating           |

## Manual Runs

- `renovate <repo>` (zsh function in `.shellrc/zshrc.d/functions/renovate##class.NAS`)
  runs Renovate inside the container on one repository, `renovate` on all of them,
  while holding the container lock.
- `mise run renovate:run` in the Container checkout runs the same script as cron,
  then pulls and restarts stacks. Add `--ignore-window` to run inside the
  00:00-06:30 maintenance window.

Never run `docker exec ... renovate` without the container lock
(`/tmp/renovate-run.lock`, taken with `flock --nonblock --conflict-exit-code 75`).
Concurrent Renovate processes share `/tmp/renovate/repos/<platform>/<repo>`: the
second run fails git operations with `index.lock ... File exists`, and later with
`spawn git ENOENT` after the first run deletes the shared clone. A run whose log
never appears in `/share/Container/log/renovate/` bypassed `run-renovate.sh` and
its locks.

## Troubleshooting

- **PR not created**: Check for `enabled: false` rules, verify file patterns
- **PR not created, npm dependency**: `config:best-practices` extends
  `security:minimumReleaseAgeNpm`, which delays npm updates for 3 days after
  publication. The Dependency Dashboard lists the version under Detected Dependencies
  with no branch or PR. Confirm its age with
  `curl -s https://registry.npmjs.org/<package> | jq '.time'` before changing config.
- **Wrong version**: Verify regex in custom manager, check datasource
- **Auto-merge not working**: Verify status checks pass, check rule matches update type

## Guidelines

- Order packageRules from generic to specific
- Use clear `description` for each rule
- Test regex patterns before adding custom managers
- Pin security-sensitive dependencies (GitHub Actions)
- Use `minimumReleaseAge` for stability-critical tools
