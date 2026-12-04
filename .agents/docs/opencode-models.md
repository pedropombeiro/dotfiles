# OpenCode Models

Model selection, availability checks, and Go subscription cost accounting. For
core policies, see [Provider use policy](opencode.md#provider-use-policy).

Model selections are defined once in `~/.config/mise/conf.d/` and referenced by
`opencode.json##template`, `confidential-guard`, and `git-ai-commit-msg`:

- `OPENCODE_PLAN_MODEL`, `OPENCODE_BUILD_MODEL`, and `OPENCODE_FAST_MODEL`
  control the top-level default/Plan, Build, and Explore/Title/commit models
  (`general` inherits the parent session's model). Shared defaults live in
  `~/.config/mise/conf.d/opencode.toml`; Work overrides them to Vertex Gemini 4
  in `~/.config/mise/conf.d/env.work.toml`.
- `OPENCODE_DUO_PLAN_MODEL`, `OPENCODE_DUO_BUILD_MODEL`, and
  `OPENCODE_DUO_FAST_MODEL` in `~/.config/mise/conf.d/env.work.toml` name the
  canonical GitLab Duo models used when
  [`confidential-guard`](../../.config/opencode/local-plugins/server/confidential-guard/README.md)
  or `git-ai-commit-msg` switches a confidential/security session to Duo.
- `OPENCODE_OFFLINE_MODEL` in `~/.config/mise/conf.d/opencode.toml` configures
  the offline fallback for `git-ai-commit-msg` on personal machines;
  `~/.config/mise/conf.d/env.work.toml` clears it on Work machines where
  `provider.use` policy denies `ollama`.
- The Go models share one monthly allowance pool, but each model has its own
  limit, so a model with a small limit burns the allowance faster. The build
  and fast slots use `opencode-go/glm-5.3-flash`: it speaks the
  OpenAI-compatible API that the proxy forwards and avoids Claude Haiku's $15
  monthly limit.

YADM links `~/Developer/gitlab.com/opencode.jsonc` (plus the GDK and Caproni
roots) for formatter overrides without forcing GitLab Duo globally. To select a
model for a single run, use `opencode run --model`; `OPENCODE_COMMIT_MODEL`
overrides `git-ai-commit-msg` (and must use `gitlab/*` in confidential checkouts).

The shared service must start with the mise environment so both variables are set.
After changing model variables, run `mise exec -- opencode service restart` from a
fresh interactive shell to preserve the telemetry environment too. Config reloads
do not refresh the service's environment. Existing sessions can retain their
explicitly selected model.

## Go subscription cost

OpenCode Go reports `usage.cost = 0` for requests that the Go subscription covers.
OpenCode prefers the provider-reported cost over its own catalog estimate, and a
reported zero is authoritative, so every Go session records a cost of zero and the
Grafana cost panels stay empty for Go models. The same payload carries the list
price in `usage.opencode.list_cost`.

A local proxy closes the gap:

- `~/.config/yadm/scripts/opencode-go-cost-proxy.mjs` is a dependency-free Node
  script that listens on `127.0.0.1:47990` and forwards to
  `https://opencode.ai/inference/go`. It sets `usage.cost` to the reported list
  price, but only when the response reports zero. A real charge, which happens
  when Go's Extra Usage falls back to Console credits, is left untouched, and a
  response without a list price drops the zero so OpenCode falls back to the
  catalog price. It rewrites JSON bodies and streamed frames, passes errors and
  non-JSON bodies through, answers `GET /healthz` with `{"status":"ok"}`, and
  returns 502 when the upstream is unreachable. It logs no headers, tokens, or
  prompt content.
  - A client that goes away cancels the upstream request, so a stopped request
    doesn't keep generating and burning allowance.
  - A failure that arrives after the response started drops the connection
    instead of ending it, so OpenCode sees an error rather than a truncated
    success.
  - A request body over the limit gets a 413 instead of a reset.
  - A stream frame is rewritten whatever its line terminator is, and a frame
    that carries several data lines is joined before it is parsed.
  - The Anthropic models, such as Claude Haiku, speak the Messages API, which
    Go serves under `/anthropic/v1/messages`. The `baseURL` covers the
    OpenAI-compatible path, so the proxy maps a Messages request to the
    Anthropic path. Without the mapping, every Anthropic model answers 404.
  - The Google models speak the Gemini API, whose generate calls end in
    `:generateContent` or `:streamGenerateContent` after `/models/<model>:`.
    The proxy re-roots those requests under `/google/v1beta`. Without the
    mapping, every Gemini model answers 404.
  - Go's Anthropic endpoint rejects `thinking.adaptive.block_binding`, which
    the AI SDK sends so a cached prefix survives a mismatch. The proxy drops
    the field, which keeps the request usable.
- `opencode.json##template` points the `opencode-go` provider at
  `http://127.0.0.1:47990/openai/v1` in the non-Work branch, so the Mac and the
  NAS use it. Only the `baseURL` changes; the credentials and the
  `x-opencode-org-id` header still come from the `opencode` integration.
- On macOS, `~/.config/yadm/scripts/run-opencode-go-cost-proxy.sh` starts the
  proxy through the `bootstrap.macos.launchd.agents.opencode-go-cost-proxy`
  LaunchAgent. The log is in `$XDG_STATE_HOME/opencode-go-cost-proxy/proxy.log`.
  The agent runs after a script change needs a manual restart, because apply
  reloads the plist without restarting a running agent:
  `launchctl kickstart -k gui/$(id -u)/dev.mise.opencode-go-cost-proxy`. mise
  names the label `dev.mise.<agent>`, not the bare agent name.
- On the NAS, the `opencode-go-cost-proxy` Compose stack runs the same script
  from the NAS's YADM checkout and publishes it on the NAS loopback, where the
  host OpenCode service reaches it. A `yadm pull` on the NAS updates the
  script, but the running container keeps the old one until
  `mise run compose:recreate -- opencode-go-cost-proxy` runs from
  `/share/Container/compose/opencode-go-cost-proxy/`.

Removing the `baseURL` override restores direct access to OpenCode Go. The
override puts the proxy on the path to the provider, so OpenCode has no other
way to reach it while the proxy is down. The proxy and its supervision are
built for that:

- The upstream request is retried when the network is briefly gone, which is
  what happens right after a wake-up, and when the upstream answers with a
  temporary error. The retries stop as soon as the client goes away.
- The process survives an unhandled error and a busy port. An error is logged
  and the proxy keeps serving, because a restart takes every request in
  between with it.
- launchd restarts the proxy within five seconds of a crash, through
  `bootstrap.macos.launchd.agents.opencode-go-cost-proxy`.
- The `bootstrap.macos.launchd.agents.opencode-go-cost-proxy-watchdog`
  LaunchAgent probes `GET /healthz` every 30 seconds and restarts the proxy
  after two failed probes, which catches a process that runs but no longer
  serves. Its log is in `$XDG_STATE_HOME/opencode-go-cost-proxy/watchdog.log`.
- On the NAS, Docker restarts the container after a crash, and
  `scripts/cron.d/check-opencode-go-cost-proxy.sh` restarts a container that
  Docker reports as unhealthy.

The proxy has its own tests:

```sh
mise exec -- node --test ~/.config/yadm/scripts/opencode-go-cost-proxy.test.mjs
```

The `session-metrics` plugin shows the Go allowance for Go sessions, warns when
the proxy doesn't answer, and links to the Console page that shows the credit
balance. See
[its README](../../.config/opencode/local-plugins/tui/session-metrics/README.md).

### Context budget

The Go models report up to a 1M context window, so an uncapped session keeps
growing until it is far past the long-context pricing tier, and every request
re-sends the whole conversation. `opencode.json##template` caps most paid Go
models at 250k input (with lower caps for `claude-haiku-5-5` at 115k for its
100k pricing tier, `hy3` at its native 192k input limit, and `grok-4.7` at 235k
for its 200k pricing tier).

The compaction ceiling is the model's own window minus the buffer, and the
buffer is a share of that window. A 250k-capped Go session therefore compacts
around 212.5k tokens, at 15%. The Work class uses a 76% buffer so 1M-context
models compact around 240k-252k tokens, keeping sessions under ~250k for
response quality. The GitLab Duo models keep the catalog limits, so on the NAS
their window is the catalog's, and the same 15% buffer leaves them a much higher
ceiling than the Go models have.

The compaction summary re-sends the whole context, so it runs on the fast
model, which is the cheapest model on the meter. The `tool_output` caps keep a
single tool result from pushing the conversation past the ceiling.

## Model availability

`opencode models` includes config-defined entries, including models added only
to override pricing. A listing alone does not confirm backend availability.
Check the provider catalog separately and verify that the replacement works
before changing defaults or retiring an existing model.

For GitLab `duo-chat-*` models, also check `MODEL_MAPPINGS` in the
`gitlab-ai-provider` version selected by the model's npm override, or the
bundled version when no override applies.
Catalog entries and pricing overrides do not register SDK mappings. Missing
mappings cause `Unknown model ID` errors. Workflow models use a separate
discovery path and require separate verification.

## Pinned model fallback

`opencode run --model <provider>/<model>` does not fail when the pinned model
is unavailable. The run silently completes on the default provider/model
instead, with a different API key and billing, and the only signal is the
small `> <agent> · <model>` header line showing the substituted model. For
cron and automation gates this means a misconfigured provider bills the wrong
subscription with no failure signal.

Before trusting a one-shot run, smoke-test the pin with a deliberately
invalid provider key: a run that still succeeds proves the pin didn't resolve
and the fallback handled it. To see the real provider error, rerun with an
isolated `OPENCODE_CONFIG_DIR` whose global config doesn't define the fallback
provider; without a fallback, the pin fails loudly with the upstream error.

OpenRouter's 401 wording is inverted: a present-but-invalid key reports
`Missing Authentication header`, while a missing key reports
`No cookie auth credentials found`.
