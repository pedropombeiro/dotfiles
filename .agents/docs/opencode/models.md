# OpenCode Models

Model selection, availability checks, and model cost accounting. For
core policies, see [OpenCode Policies](README.md).

Model selections are defined once in `~/.config/mise/conf.d/` and referenced by
`opencode.json##template`, `confidential-guard`, and `git-ai-commit-msg`:

- `OPENCODE_PLAN_MODEL`, `OPENCODE_BUILD_MODEL`, and `OPENCODE_FAST_MODEL`
  control the top-level default/Plan, Build, and Explore/commit models
  (`general` inherits the parent session's model). Compaction summaries and
  session titles follow the session model. Shared defaults live in
  `~/.config/mise/conf.d/opencode.toml`; Work overrides them to Vertex Gemini 4
  in `~/.config/mise/conf.d/env.work.toml`.
- `OPENCODE_DUO_PLAN_MODEL`, `OPENCODE_DUO_BUILD_MODEL`, and
  `OPENCODE_DUO_FAST_MODEL` in `~/.config/mise/conf.d/env.work.toml` name the
  canonical GitLab Duo models used when
  [`confidential-guard`](../../../.config/opencode/local-plugins/server/confidential-guard/README.md)
  or `git-ai-commit-msg` switches a confidential/security session to Duo.
- `OPENCODE_OFFLINE_MODEL` in `~/.config/mise/conf.d/opencode.toml` configures
  the offline fallback for `git-ai-commit-msg`. It points at the local Splash
  model through the LUMEN gateway, so the fallback needs the gateway and the
  work MacBook Pro up. `env.work.toml` clears it on Work machines.
- The personal machines run `lumen/local-priority` for the plan, build, and
  fast slots, and `cache-coach`'s `compactionModel` uses the same model.
  Sessions run the local Qwen4 model at no cost while the laptop is up, and
  fall back to `openrouter/z-ai/glm-5.3-flash` when it is not. The flash
  model's output price is close to a tenth of the full model's, which keeps
  the fallback path cheap.

YADM links `~/Developer/gitlab.com/opencode.jsonc` (plus the GDK and Caproni
roots) for formatter overrides without forcing GitLab Duo globally. To select a
model for a single run, use `opencode run --model`; `OPENCODE_COMMIT_MODEL`
overrides `git-ai-commit-msg` (and must use `gitlab/*` in confidential checkouts).

The shared service must start with the mise environment so both variables are set.
After changing model variables, run `mise exec -- opencode service restart` from a
fresh interactive shell to preserve the telemetry environment too. Config reloads
do not refresh the service's environment. Existing sessions can retain their
explicitly selected model.

## OpenRouter pay-as-you-go

The OpenCode Go subscription ended, and the personal machines run
pay-as-you-go through OpenRouter. Retired with the subscription: the
`opencode-go` provider block, the cost proxy with its supervision
(`opencode-go-cost-proxy.mjs`, the launchd agents, the NAS Compose stack, and
the cron check), and the Go entry in cache-coach's `compactionModel`. The
`session-metrics` plugin keeps the Go allowance panel code, which stays dormant
because no session selects an `opencode-go` model. See
[its README](../../../.config/opencode/local-plugins/tui/session-metrics/README.md)
for what it still does.

- The credential comes from the OpenCode account store; connect with `/connect`
  on each machine. No `env` entry or proxy sits in the request path.
- OpenRouter reports the real cost per request, so `usage.cost` and the Grafana
  cost panels work without any rewriting.
- `opencode.json##template` defines the `openrouter` provider in the non-Work
  branch with the OpenRouter equivalents of the paid Go models, each at a
  `limit.input` cap. OpenCode Go served two models OpenRouter does not carry
  (`claude-haiku-5-5` and `longcat-2.5`), and its `qwen3.8-max` maps to the
  dated snapshot `qwen/qwen3.8-max-0902`.
- models.dev supplies the pricing for these models. Catalog pricing can lag an
  OpenRouter repricing, so treat the OpenRouter dashboard as the source of
  truth when a panel number looks off.

### Context budget

The catalog models report up to a 1M context window, so an uncapped session
keeps growing until it is far past the long-context pricing tier, and every
request re-sends the whole conversation. `opencode.json##template` caps the
paid models at 250k input, with `tencent/hy3` at its native 192k input limit.

The compaction ceiling is the model's own window minus the buffer, and the
buffer is a share of that window. A 250k-capped session therefore compacts
around 212.5k tokens, at 15%. The Work class uses a 76% buffer so 1M-context
models compact around 240k-252k tokens, keeping sessions under ~250k for
response quality. The GitLab Duo models keep the catalog limits, so on the NAS
their window is the catalog's, and the same 15% buffer leaves them a much
higher ceiling than the capped models have.

The compaction summary and session titles follow the session's own model, so
local Splash sessions summarize at no cost instead of billing OpenRouter. The
`tool_output` caps keep a single tool result from pushing the conversation
past the ceiling.

## Local Splash

The work MacBook Pro (`gitlab-macbookpro`) runs a local Qwen4 model through
Splash on loopback (`http://127.0.0.1:8000`). The `nginx` reverse proxy on port
`18989` (`~/.config/yadm/config_templates/nginx/servers/localhost.conf`)
forwards `/splash/` to that loopback server so `Personal` and `NAS` OpenCode
instances on the LAN can reach it without opening another firewall port.

The NAS runs LUMEN as the always-on gateway for this model
(`compose/lumen/` in the Container repo). It binds the NAS LAN IP
`192.168.96.10:4000`, and the NetBird policy `home.pombei.ro Access (pedro)`
decides which remote peers connect through the UDM routing peer. The gateway
serves three model IDs:

- `lumen/local-only`: the local model, with no cloud path.
- `lumen/local-priority`: the local model first. It falls back to OpenRouter
  `z-ai/glm-5.3-flash` when the laptop is unreachable.
- `lumen/cloud-fallback`: the internal fallback target. Not a client choice.

`opencode.json##template` configures the direct `splash` provider on `Work` and
the `lumen` gateway provider on `Personal` and `NAS`:

- `Work` defines the `splash` provider (`splash/local-only`) pointing directly
  to `http://127.0.0.1:8000/v1` with the wire model `qwen4-35b-a3b`.
- `Personal` and `NAS` define the `lumen` provider pointing to the gateway at
  `http://192.168.96.10:4000/v1`, exposing `lumen/local-only` (wire model
  `lumen/local-only`) and `lumen/local-priority` (wire model
  `lumen/local-priority`) in the picker.
- The models map key is the selectable ID, and `modelID` sets the wire model.
- The gateway replaces `splash-forward`, an ad hoc socat container on the NAS
  (port 18989).
- Run Splash with an API key and `--served-model-name qwen4-35b-a3b`. That
  alias lets you switch quantizations without editing the gateway config or
  `opencode.json##template`.
- The Work `dotfiles:update` workflow checks Hugging Face once a day for a
  re-upload of the pinned quantization or a new `Qwen4-35B-A3B` or
  `Swift-Qwen4-35B-A3B` quantization on `mlx-community`. Findings appear as
  update warnings with the switch steps. The step never changes the served
  model.
- On `Work`, store the Splash API key with `/connect` (or
  `opencode auth login splash --method key`), or pass `SPLASH_API_KEY` to the
  OpenCode service; that server checks the key. `Personal` and `NAS` need no
  credential: the gateway runs without auth and ignores keys, so the `lumen`
  provider works without a stored one.
- Both `splash/local-only` and `lumen/local-*` cap `limit.context` at `278528`
  and `limit.input` at `240000` tokens. The 15% compaction buffer compacts
  around 204k tokens, which prevents KV cache exhaustion. The LUMEN gateway
  sets `first_token_timeout_ms` to 600000 to cover cold prefills at this
  length.
- On the 64 GiB `Work` MacBook Pro, Splash runs
  `mlx-community/Swift-Qwen4-35B-A3B-oQ4e-mtp` with `--max-memory 29G`,
  `--max-context 278528`, `--kv-format nvfp4`, `--state-format bf16`,
  `--cache-history-spacing 4K`, `--gpu-share 50`, `--idle-release 30m`,
  `--no-webui`, `--persistent-cache`, `--max-cache-disk 96G`,
  `--thinking-token-budget 12288`, `--strict-thinking auto`, and
  `--served-model-name qwen4-35b-a3b`.
  `~/.config/yadm/scripts/defaults.sh##os.Darwin` provisions these defaults
  with a concurrency of 4 requests. `nvfp4` stores Qwen4-35B-A3B's native
  4-bit KV format (~42% less KV memory than `int8`), and `--state-format bf16`
  halves active recurrent-state memory. `--cache-history-spacing 4K` halves
  recurrent-state replay distance after prompt edits, and omitting
  `--reasoning-effort` lets OpenCode select `low`, `high`, or `xhigh` per
  request (matching `Swift-Qwen4`'s `xhigh` training). The 12.2 GiB PLE n-gram
  table streams from SSD. `--thinking-token-budget` closes thinking cleanly
  before OpenCode's 32k output limit if a turn rambles, and
  `--strict-thinking auto` prevents tool-enabled turns from stopping
  mid-thought. Hammerspoon (`sleepwake.lua`) raises `gpu-share` to `100`
  through `POST /v1/gpu-share` when the displays sleep and restores `50` on
  display wake or unlock.
- The `dev.mise.local-inference-awake` user LaunchAgent (declared in
  `~/.config/mise/conf.d/bootstrap.work.toml`, running
  `~/.config/yadm/scripts/run-local-inference-awake.sh`) polls
  `http://127.0.0.1:8000/metrics` on AC power and holds a 5-minute
  `caffeinate -i` (`PreventUserIdleSystemSleep`) assertion after each request so
  follow-up turns reach an awake Mac without preventing idle sleep or manual
  sleep. It logs to `~/.local/state/local-inference-awake/awake.log`, and
  `~/.config/yadm/scripts/checks.d/115-local-inference-awake.zsh##os.Darwin,class.Work`
  checks its launchd state and Keychain API key.
- To tune `--max-memory` for another model or Mac, examine
  `~/Library/Logs/Splash/server.log` after startup. Set the budget high enough
  that the log reports `Routed experts load with their layers` (100% resident
  in RAM, no SSD expert offload) and leaves ~1 GiB for concurrent ~135 MiB
  request state buffers so parallel sessions do not queue on `start claim`
  waits. A `--gpu-share` value below `100` inserts GPU pauses to reduce
  temperature and desktop stutter. That lowers decode speed and does not save
  RAM.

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
discovery path and require separate checks.

When using GitLab Duo models, batch independent checks into one turn. Use parallel
tool calls when possible, and separate checks only when a later check needs an
earlier result.
