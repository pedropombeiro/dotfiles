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

## Save a native Workplan

When asked to put an existing plan in a work item's **Workplan**, save it to the
**Implementation** widget. Do not append it to the work item description.

1. Resolve the work item's global ID and read `features.agentPlan`.
   Check for existing content before replacing it.
2. Send `workItemUpdate` to `/api/graphql` with the global ID in `input.id`
   and the Markdown in `input.agentPlanWidget.content`.
3. Check both the top-level `errors` and `workItemUpdate.errors`. Read back
   `workItem(id: $id) { features { agentPlan { content } } }` and compare it
   with the submitted Markdown.

Saving a Workplan does not start a Duo flow.

## Start native Duo Workplan generation

For native **Generate Workplan**, use the `workItemGenerateWorkplan` GraphQL
mutation with the work item's global ID. If you use `start_duo_session` for a flow,
pass the exact `ai_catalog_item_consumer_id` from `list_duo_agents_and_flows`.

Get authorization before starting the workflow. Check the response for top-level
GraphQL errors and mutation errors. Report the workflow ID returned by a
successful request.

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

## Find the job that produced a test report

If the full pipeline test report fails or is too large, use the
[test report summary](https://docs.gitlab.com/api/pipelines/#retrieve-a-test-report-summary-for-a-pipeline).
Read `build_ids` for the relevant suite. Then search those job traces for the
test name or file path rather than fetching the full pipeline report.

```sh
glab api --hostname gitlab.com 'projects/PROJECT_ID/pipelines/PIPELINE_ID/test_report_summary' | jq '.test_suites[] | {name, build_ids}'
```

Replace `PROJECT_ID` with the numeric ID or URL-encoded project path. Replace
`PIPELINE_ID` with the numeric pipeline ID. If the trace does not show the test,
check the job's JUnit report when available. An absent match in the trace does
not prove that the test did not run.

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

## gws CLI setup (new machine)

`mise` installs `gws` (`github:googleworkspace/cli`) from
`~/.config/mise/conf.d/tools.work.toml`, and OpenCode loads the `gws` skill from
`~/.agents/skills.work/gws/SKILL.md` with read-only Gmail shell permissions.
OAuth credentials stay local to each machine and are not tracked by YADM.

### Prerequisites

- Authenticate `gcloud` as `ppombeiro@gitlab.com` (`gcloud auth login`).
- Have access to your GitLab Sandbox GCP project (`ppombeiro-4799e830`).

### 1. Place the Desktop OAuth client file

If the Sandbox project already has the Desktop app OAuth client configured:

1. Open `https://console.cloud.google.com/apis/credentials?project=ppombeiro-4799e830`.
2. Download the Desktop app OAuth client JSON file.
3. Save it with owner-only permissions:

```sh
mkdir -p ~/.config/gws && \
  chmod 700 ~/.config/gws && \
  mv ~/Downloads/client_secret_*.json ~/.config/gws/client_secret.json && \
  chmod 600 ~/.config/gws/client_secret.json
```

If you are setting up a new Sandbox GCP project from scratch, run the guided setup:

```sh
gws auth setup --project <SANDBOX_PROJECT_ID>
```

If an org policy blocks automated OAuth client creation, do these three steps in Google Cloud Console:

1. Enable the Gmail API:
   `https://console.cloud.google.com/apis/library/gmail.googleapis.com?project=<SANDBOX_PROJECT_ID>`.
2. Configure an **Internal** OAuth consent screen with `ppombeiro@gitlab.com`:
   `https://console.cloud.google.com/apis/credentials/consent?project=<SANDBOX_PROJECT_ID>`.
3. Create a **Desktop app** OAuth client and save its JSON to `~/.config/gws/client_secret.json` (`chmod 600`).

GitLab CorpSec blocks external OAuth apps without prior approval. Keep the consent screen set to **Internal** inside
your Sandbox GCP project.

### 2. Sign in via browser OAuth

```sh
gws auth login --readonly
```

- Use `gws auth login --readonly -s gmail` to limit the OAuth token to Gmail read access only.
- Omit `--readonly` if you also need calendar or Gmail write scopes on the command line (OpenCode shell permissions
  remain read-only for Gmail).
- `gws` encrypts the token in `~/.config/gws/credentials.enc` using the macOS Keychain (`keyring` backend).

### 3. Check Gmail read access

```sh
gws auth status && \
  gws gmail +triage --max 5
```

Read one message by ID to check body decoding:

```sh
gws gmail +read --id <MESSAGE_ID> --headers
```
