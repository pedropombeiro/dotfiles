# Renovate Bot

## Configuration

Each repo carries its own checked-in `.renovaterc.json`:

- `pedropombeiro/dotfiles`: tracked as `~/.renovaterc.json` in the YADM checkout; the master copy for dotfiles mise configs.
- `pedropombeiro/nas`: an independent repo-specific config in the Container
  checkout, with its own docker rules, holds, and managers.

Edit the copy that owns the target files. Shared managers, such as the mise
string-form npm and github/aqua managers, must exist in both.

**Validate changes**: run `yadm enter hk check --step renovate-config-validator`
and `yadm enter hk check --step renovate-package-names` for the dotfiles copy,
and the strict RE2 validator for either file (see
[Validate with RE2 on QTS](#validate-with-re2-on-qts)).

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

Tags with a non-`v` prefix need a per-package `extractVersion` rule instead;
see the `ipinfo/cli` (`ipinfo-3.3.2`) and `orf/gping` (`gping-v1.20.4`) rules.
Match the backend generically (`^([a-z]+:)?owner/repo$`) so switching a tool
between `github:` and `aqua:` does not silently break its updates.

### String-form mise pins and the node policy

Renovate's native mise manager proposes updates only for object-form tool
entries (`"npm:renovate" = { version = ... }`). String-form pins
(`"npm:markdown-link-check" = "3.15.0"`) and `github:`/`aqua:` backend pins in
`mise.toml` get updates only through the custom regex managers. Both repos'
`.renovaterc.json` files define them.

Rules that must cover a dep extracted by either manager set
`matchManagers: ["mise", "custom.regex"]`, like the OpenCode hold and the
1Password CLI datasource override.

### `matchPackageNames` tests the extracted `packageName`

`matchPackageNames` matches a dependency's `packageName`; `matchDepNames`
matches `depName`. The mise manager keeps the backend prefix in `depName`
(`npm:@opencode/cli`, `github:owner/repo`) and strips it from `packageName`
(`@opencode/cli`, `owner/repo`). The custom regex managers capture the name
without the prefix, and `packageName` then equals `depName`. An exact
backend-prefixed name in `matchPackageNames` never matches and fails silently.

To hold, schedule, or group a backend-prefixed mise tool across managers, use
the optional-prefix regex form (`/^([a-z]+:)?owner/repo$/`), as the ipinfo,
gping, plannotator, OpenCode hold, and npm:renovate rules do. An exact name
stays correct only when every manager that extracts the dep produces the same
`packageName`. The `renovate-package-names` hk and CI step rejects mise
backend prefixes in `matchPackageNames` and `excludePackageNames`.

The node rules use the `node` versioning scheme, which treats a major as
stable only once its line reaches LTS: LTS-line updates arrive as age-gated
PRs, and the next LTS raises a review-only major PR. Do not re-add an
`allowedVersions` cap for node; it silences the next LTS line.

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

Check the commit is already on `master` first, because the same change is often
re-committed there separately, so tree hashes and patch-ids will differ.

## Closed PRs Ignore the Update

When a Renovate PR is closed without merging, Renovate posts a **Renovate
Ignore Notification** and skips that exact version until a newer release ships.
The ignore attaches to the closed PR. Removing the hold or `allowedVersions`
rule that produced the PR does not re-propose the version. After lifting such a
hold, check that a new PR appeared instead of assuming the next run proposes it.

To lift a hold encoded as a closed PR, restore the head branch and reopen the
PR. `gh pr reopen` fails with `Could not open the pull request` because the
head branch is gone. Fetch the head commit by SHA, push it back to the branch
name, and reopen from a checkout of the target repo:

```sh
sha=$(gh pr view <pr> --repo <owner>/<repo> --json headRefOid --jq .headRefOid)
branch=$(gh pr view <pr> --repo <owner>/<repo> --json headRefName --jq .headRefName)
git fetch origin "$sha" && \
  git push origin "$sha:refs/heads/$branch" && \
  gh pr reopen <pr> --repo <owner>/<repo>
```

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

- `mise run renovate:run` in the Container checkout runs the same script as cron,
  then pulls and restarts stacks. Add `--ignore-window` to run inside the
  00:00-06:30 maintenance window. Pass a repository (`mise run renovate:run nas`)
  for a targeted single-repo run: it holds the same locks and guards, skips the
  pull, deploy and healthcheck pings, and still logs to
  `/share/Container/log/renovate/`.

Never run `docker exec ... renovate` or the local `renovate` CLI without the
container lock (`/tmp/renovate-run.lock`, taken with
`flock --nonblock --conflict-exit-code 75`). Concurrent Renovate processes share
`/tmp/renovate/repos/<platform>/<repo>`: the second run fails git operations with
`index.lock ... File exists`, and later with `spawn git ENOENT` after the first
run deletes the shared clone. A run whose log never appears in
`/share/Container/log/renovate/` bypassed `run-renovate.sh` and its locks. The
`renovate` command in every shell resolves to a mise-installed local CLI, not
the container: agents and scripts must use `mise run renovate:run` or the
lock-taking `docker exec` directly.

## Troubleshooting

- **PR not created**: Check for `enabled: false` rules, verify file patterns,
  and check the rule matches the extracted `packageName` rather than the mise
  tool key (see [`matchPackageNames` tests the extracted `packageName`](#matchpackagenames-tests-the-extracted-packagename))
- **PR not created, npm dependency**: `config:best-practices` extends
  `security:minimumReleaseAgeNpm`, which delays npm updates for 3 days after
  publication. The Dependency Dashboard lists the version under Detected Dependencies
  with no branch or PR. Confirm its age with
  `curl -s https://registry.npmjs.org/<package> | jq '.time'` before changing config.
- **Wrong version**: Verify regex in custom manager, check datasource
- **Auto-merge not working**: Verify status checks pass, check rule matches update type
- **Update not re-proposed after lifting a hold**: Renovate ignores the version
  of a PR closed without merging until a newer release ships. See
  [Closed PRs Ignore the Update](#closed-prs-ignore-the-update)

## Docker Updates Pending Forever

**Symptom:** Docker Hub version and digest updates (especially the
LinuxServer fleet: `linuxserver/radarr`, `sonarr`, `bazarr`, `tautulli`,
`prowlarr`, `nzbget`) sit under **Pending Status Checks** on the Dependency
Dashboard with no branch or PR, long after the `minimumReleaseAge` window
has passed. Only a few packages keep flowing.

**Cause chain:**

1. The Docker Hub tags API caps anonymous pagination at 10 pages and
   replies `403` past that point:
   `pagination offset too large for anonymous requests; sign in to page further`.
2. Renovate pages images with thousands of tags (`ordering=last_updated`)
   and aborts the whole listing on the 403. It falls back to the registry
   tag list, which carries no `tag_last_pushed` timestamps.
3. Since Renovate 41.150.0, `minimumReleaseAgeBehaviour` defaults to
   `timestamp-required`, so a release without a timestamp never passes the
   age check (<https://github.com/renovatebot/renovate/issues/45236>).
4. With `internalChecksFilter: strict`, Renovate logs
   `Branch ... creation is disabled because internalChecksFilter was not
   met` and no branch or PR is ever created.

**Diagnose** with a read-only debug dry-run in the renovate container
(no PRs are created):

```sh
docker exec -e LOG_LEVEL=debug -e RENOVATE_AUTODISCOVER=false renovate \
  flock --nonblock /tmp/renovate-debug.lock renovate \
  --dry-run=full <owner>/<repo>
```

The dry-run shares the clone with active runs, so `/tmp/renovate-debug.lock` does
not protect it: overlap with a real run corrupts both (see
[Manual Runs](#manual-runs)). While a scheduled run is in flight, take
`/tmp/renovate-run.lock` instead, or wait for it to finish.

Grep the output for `Marking .* release(s) as pending` (lists the depName
and versions missing timestamps), `internalChecksFilter was not met`, and
`pagination offset too large`.

**Fix options:**

- Set `minimumReleaseAgeBehaviour: "timestamp-optional"` on the
  `minimumReleaseAge` docker rules: updates without timestamps proceed,
  while timestamps that do exist still honor the age gate.
- Set `dockerMaxPages: 10` in the global config
  (`compose/renovate/config.js`): pagination stops exactly before the
  anonymous offset cap, so the newest 1000 tags keep their
  `tag_last_pushed` timestamps and only the stale tail is dropped. Do not
  rely on `hostRules` for this: Renovate sends Basic auth, which the Hub
  API ignores for pagination, and the docker datasource has no JWT
  exchange (`/v2/users/login`) at all (see
  <https://github.com/renovatebot/renovate/discussions/45374> and
  <https://github.com/renovatebot/renovate/discussions/46554>).
- The GHCR/Quay rule already dodges the same problem by setting
  `minimumReleaseAge: "0 hours"` for those registries, which lack
  release timestamps by design.
- To unblock a specific update immediately, tick its checkbox on the
  Dependency Dashboard: unpend bypasses the internal checks.

**Renovate-side defects to watch for** (fix upstream and this whole
section shrinks): the 403 should surface at INFO level instead of debug,
`_getDockerHubTags` should keep the pages it already fetched instead of
returning `null` before `cache.save()`, and a JWT exchange for
`hub.docker.com` hostRules would restore full pagination.

## Guidelines

- Order packageRules from generic to specific
- Use clear `description` for each rule
- Test regex patterns before adding custom managers
- Pin security-sensitive dependencies (GitHub Actions)
- Use `minimumReleaseAge` for stability-critical tools
