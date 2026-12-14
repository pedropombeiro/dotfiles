# Work instructions

OpenCode's Work-specific global `AGENTS.md` summarizes Work tool routing and directs the agent to
read this file when using Glean, `esquery`, DevEx ClickHouse, GDK dotfiles, or `gdkbox` on Compute Engine,
or when inspecting CI job traces or artifacts in a Forgekeeper linked session.

- For GitLab documentation, runbooks, handbook content, or company knowledge,
  use Glean first through `tools.glean_default.*` in Code Mode.
  Prefer `chat` for synthesis and `search` for raw results:
  - `chat`: `{ message, _user_goal, context? }`
  - `search`: `{ query, _user_goal, ... }` with optional `app`, `updated`, `after`,
    `before`, `from`, `owner`, `sort_by_recency`, `num_results`, `cursor`
  - `read_document`: `{ urls, _user_goal, query?, page_selections? }`
  - `code_search`: `{ query, _user_goal, extension?, exhaustive? }`
- Forgekeeper linked sessions cannot answer permission prompts. If Glean is
  blocked, use checked-out sources for repository-local questions. For other
  questions, tell the owning session what to look up in Glean.
- For GitLab.com log questions in Kibana, load the `esquery` skill. Use the
  `esquery` MCP server (`tools.esquery.*`) for production (`log.gprd.gitlab.net`)
  and `esquery-staging` (`tools["esquery-staging"].*`) for staging
  (`nonprod-log.gitlab.net`). The skill's `pi` examples map to those Code Mode
  namespaces. Production logs are RED data: summarize results, and don't paste
  raw documents into issues, MRs, or chat.
- For DevEx analytics data (CI pipelines and builds, test results, flaky tests,
  code coverage, and work item metrics), load the `devex-clickhouse` skill and
  query through the `clickhouse` MCP server (`tools.clickhouse.*`). Load
  `clickhouse-best-practices` only to review ClickHouse schemas or queries. The
  skill links to
  `~/Developer/gitlab.com/gitlab-org/quality/analytics/team/.skills/clickhouse`,
  so update it with `git pull` in that clone. The server reads its credentials
  from `~/.config/opencode/secrets/clickhouse-username` and `clickhouse-password`,
  which `bootstrap.d/973-setup-clickhouse-credentials.sh` caches from 1Password.
  The skill's `clickhouse_run_select_query` is the `run_query` command in
  current `mcp-clickhouse` releases.
- For unknown MCP tools, run `search({ namespace })` or `search("<keyword>")`
  inside `execute` as described in `~/.config/opencode/AGENTS.md`.
- Load [GDK dotfiles guidance](gdk-dotfiles.md) when working with personal files
  synced into `$GDK_ROOT/gitlab`.
- For GDK jobs on Compute Engine, load the [Compute Engine runbook](gdkbox-gcp.md)
  before provisioning. Stop on timeout, recover results, then delete resources.

Work-only skills live in `~/.agents/skills.work`, loaded through `skills`
in the Work branch of `opencode.json##template`. Keep their links out of the automatically
discovered shared skill directories. See [skill loading](opencode/README.md#skill-loading).

## Refresh a Grafana Playground preview

After validating a GitLab dashboard change, refresh its existing live Grafana
Playground preview before handing back the change. Reuse the preview UID,
verify the updated dashboard in the Playground folder, and include its link
in the handoff. Do not update the production dashboard.

## Search a full CI job trace

The GitLab job-log tool returns only the tail of long traces. If the tail omits
the evidence you need, stream the full trace from a finished job and filter it
locally. In a Forgekeeper linked session, use one pipeline without a shell
preamble such as `set -o pipefail`, which requires approval.

```sh
glab api --hostname gitlab.com 'projects/PROJECT_ID/jobs/JOB_ID/trace' | rg --color never -in -m 10 -e 'failed|error'
```

Replace `PROJECT_ID` with the numeric ID or URL-encoded project path and `JOB_ID`
with the numeric job ID. Adjust the search pattern to match the evidence you need.
Check for GitLab API errors before treating no matches as a result. If the command
requires approval, give the owning session the job URL and the filter to run.

## Inspect stored dependencies for a historical pipeline

CI Lint evaluates configuration for a ref. It can reject a historical
merged-results SHA or ref, and a new lint result is not a snapshot of the
original pipeline. For explicit dependency edges, query the recorded pipeline
ID with GraphQL. Use the numeric pipeline ID, not its project IID:

```sh
glab api --hostname gitlab.com graphql \
  -f project='GROUP/PROJECT' -f pipeline='gid://gitlab/Ci::Pipeline/PIPELINE_ID' \
  -f query='query($project: ID!, $pipeline: CiPipelineID!, $after: String) {
    project(fullPath: $project) {
      pipeline(id: $pipeline) {
        sha
        jobs(first: 25, after: $after) {
          pageInfo { hasNextPage endCursor }
          nodes {
            name duration stage { name }
            needs(first: 25) { pageInfo { hasNextPage endCursor } nodes { name } }
          }
        }
      }
    }
  }'
```

Pass `-f after=END_CURSOR` for subsequent job pages. If a job has more needs,
page its `needs` connection separately. The result shows stored explicit
`needs` edges, not implicit stage ordering, child pipeline jobs, or merged YAML.

## Inspect a compressed CI job artifact

In a Forgekeeper linked session, fetch a single `.ndjson.gz` artifact with
`glab api` and pass it to `gzip -dc` on standard input. Run the pipeline on one
line without a shell preamble such as `set -o pipefail`, which requires approval.

```sh
glab api --hostname gitlab.com 'projects/PROJECT_ID/jobs/JOB_ID/artifacts/ARTIFACT_PATH' | gzip -dc | jq -ne 'reduce inputs as $record (0; . + 1) | select(. > 0)'
```

Replace `PROJECT_ID` with the numeric ID or URL-encoded project path, `JOB_ID`
with the numeric job ID, and `ARTIFACT_PATH` with the path inside the archive.
This example counts records and fails if the stream is empty. Check the tool
output for download or decompression errors before interpreting the count.
If the command requires approval, give the owning session the job URL, artifact
path, and filter to run.

## Formatter rewrites on edit

OpenCode's edit and write tools run the configured formatter on save. In the GitLab
repository, RuboCop autocorrect rewrites lines that `.rubocop_todo` exempts, so a
one-line factory edit can reformat unrelated code.
`Developer/gitlab.com/opencode.jsonc##class.Work` and
`$GDK_ROOT/gitlab/opencode.jsonc` disable the `rubocop` and `standardrb` formatters
on save. In isolated checkouts without those configs, check `git diff --stat` after
editing Ruby files; if unrelated lines changed, restore the file and apply the edit
from the shell with an exact-match Ruby `sub!` that aborts when nothing matches.

## Context-aware Bundler helper

The autoloaded `be` zsh function (`~/.shellrc/zshrc.d/functions/be`) runs
`bundle exec` in ordinary repositories. In a GitLab checkout nested below a Caproni
environment, it runs `.gitlab/caproni/exec.sh bundle exec` instead so development
commands use the cluster toolbox context through the Caproni execution wrapper.
