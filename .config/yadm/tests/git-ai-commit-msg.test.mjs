import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";

const repoRoot = path.resolve(import.meta.dirname, "../../..");
const scriptPath = path.join(repoRoot, ".local/bin/git-ai-commit-msg");

function setupTestEnv(t, opts = {}) {
  const dir = mkdtempSync(path.join(tmpdir(), "git-ai-commit-msg-test-"));
  t.after(() => {
    rmSync(dir, { recursive: true, force: true });
  });

  const binDir = path.join(dir, "bin");
  const repoDir = path.join(dir, opts.repoSubdir ?? "repo");
  const captureFile = path.join(dir, "captured-request.json");
  const attemptsFile = path.join(dir, "attempts.jsonl");
  const curlLog = path.join(dir, "curl.log");
  execFileSync("mkdir", ["-p", binDir, repoDir]);

  // Stub opencode CLI to record the JSON payload passed to `--data`.
  const opencodeStub = path.join(binDir, "opencode");
  writeFileSync(
    opencodeStub,
    `#!/usr/bin/env sh
while [ $# -gt 0 ]; do
  if [ "$1" = "--data" ]; then
    printf '%s' "$2" > "${captureFile}"
    printf '%s\\n' "$2" >> "${attemptsFile}"
    break
  fi
  shift
done
attempt=$(wc -l < "${attemptsFile}" | tr -d ' ')
if [ "$attempt" -le ${opts.modelNotFoundAttempts ?? 0} ]; then
  # The real opencode api writes the error body to stdout and only the
  # status line to stderr.
  printf '%s\\n' '{"_tag":"ModelNotFoundError","providerID":"gitlab","modelID":"duo-chat-gpt-6-luna","message":"Model not found: gitlab/duo-chat-gpt-6-luna"}'
  printf '%s\\n' 'HTTP 404 Not Found' >&2
  exit 1
fi
if [ "${opts.routeNotFound ? 1 : 0}" -eq 1 ]; then
  printf '%s\\n' 'HTTP 404 Not Found' >&2
  exit 1
fi
if [ "$attempt" -le ${opts.serverNotReadyAttempts ?? 0} ]; then
  printf '%s\\n' 'HTTP 503 Service Unavailable' >&2
  exit 1
fi
if [ "${opts.providerError ? 1 : 0}" -eq 1 ]; then
  printf '%s\\n' '{"_tag":"ProviderRequestError","providerID":"opencode-go","reason":"invalid_request","message":"Provider request failed with HTTP 404","status":404}'
  printf '%s\\n' 'HTTP 502 Bad Gateway' >&2
  exit 1
fi

printf '%s\\n' '{"data":{"text":"feat(scope): test commit message"}}'
`,
  );
  chmodSync(opencodeStub, 0o755);

  // Stub curl to record direct-path requests and emulate gateway replies.
  const curlStub = path.join(binDir, "curl");
  writeFileSync(
    curlStub,
    `#!/usr/bin/env sh
url=""
out=""
data_file=""
auth=""
while [ $# -gt 0 ]; do
  case "$1" in
  -o) out="$2"; shift 2 ;;
  -w) shift 2 ;;
  -m) shift 2 ;;
  -sS) shift ;;
  -H) case "$2" in Authorization:*) auth=set ;; esac; shift 2 ;;
  -d) data_file="\${2#@}"; shift 2 ;;
  *) url="$1"; shift ;;
  esac
done
printf 'url=%s\\nauth=%s\\ndata=%s\\n' "$url" "$auth" "$(cat "$data_file" 2>/dev/null | tr -d '\\n')" >> "${curlLog}"
attempt=$(grep -c '^url=' "${curlLog}" | tr -d ' ')
if [ "$attempt" -le ${opts.gatewayFailAttempts ?? 0} ]; then
  printf '%s\\n' '{"error":{"message":"upstream unavailable"}}' > "$out"
  printf '503'
  exit 0
fi
printf '%s\\n' '{"choices":[{"message":{"content":"feat(scope): test commit message"}}]}' > "$out"
printf '200'
`,
  );
  chmodSync(curlStub, 0o755);

  // Stub ping for deterministic online/offline simulation.
  const pingStub = path.join(binDir, "ping");
  writeFileSync(
    pingStub,
    `#!/usr/bin/env sh
exit ${opts.offline ? 1 : 0}
`,
  );
  chmodSync(pingStub, 0o755);

  // Stub glab for deterministic issue lookups.
  const glabStub = path.join(binDir, "glab");
  writeFileSync(
    glabStub,
    `#!/usr/bin/env sh
if [ "${opts.glabMode ?? "public"}" = "fail" ]; then
  exit 1
fi
if [ "${opts.glabMode ?? "public"}" = "confidential" ]; then
  printf '%s\\n' '{"iid":555,"confidential":true,"labels":[]}'
  exit 0
fi
if [ "${opts.glabMode ?? "public"}" = "partial" ]; then
  printf '%s\\n' '{"iid":111}'
  exit 0
fi
printf '%s\\n' '{"iid":111,"confidential":false,"labels":[]}'
`,
  );
  chmodSync(glabStub, 0o755);

  execFileSync("git", ["init", "-q"], { cwd: repoDir });
  execFileSync(
    "git",
    [
      "remote",
      "add",
      "origin",
      opts.originUrl ?? "git@gitlab.com:gitlab-org/gitlab.git",
    ],
    { cwd: repoDir },
  );
  if (opts.branch) {
    execFileSync("git", ["checkout", "-q", "-b", opts.branch], {
      cwd: repoDir,
    });
  }

  return { dir, binDir, repoDir, captureFile, attemptsFile, curlLog };
}

function runCommitMsg({ binDir, repoDir }, diffText, extraEnv = {}, extraArgs = []) {
  const env = {
    ...process.env,
    PATH: `${binDir}:${process.env.PATH}`,
    OPENCODE_FAST_MODEL: "google-vertex/gemini-4-hydrogen",
    OPENCODE_DUO_FAST_MODEL: "gitlab/duo-chat-gpt-6-luna",
    OPENCODE_OFFLINE_MODEL: "",
    ...extraEnv,
  };
  if (!("OPENCODE_COMMIT_MODEL" in extraEnv)) {
    delete env.OPENCODE_COMMIT_MODEL;
  }
  return spawnSync("sh", [scriptPath, "--no-commit", ...extraArgs], {
    cwd: repoDir,
    input: diffText,
    env,
    encoding: "utf8",
  });
}

const SAMPLE_DIFF = `diff --git a/app/models/user.rb b/app/models/user.rb
index 1111111..2222222 100644
--- a/app/models/user.rb
+++ b/app/models/user.rb
@@ -1,2 +1,3 @@
 class User
+  # change
 end
`;

test("retries ModelNotFoundError with the same confidential request", (t) => {
  const ctx = setupTestEnv(t, {
    branch: "security-fix",
    modelNotFoundAttempts: 1,
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 0, res.stderr);
  assert.match(res.stdout, /^feat\(scope\): test commit message\n$/);
  assert.doesNotMatch(res.stderr, /ModelNotFoundError/);

  const attempts = readFileSync(ctx.attemptsFile, "utf8").trimEnd().split("\n");
  assert.equal(attempts.length, 2);
  assert.equal(attempts[0], attempts[1]);
  assert.deepEqual(JSON.parse(attempts[0]).model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });
});

test("reports ModelNotFoundError after exhausting retries", (t) => {
  const ctx = setupTestEnv(t, {
    branch: "security-fix",
    modelNotFoundAttempts: 10,
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 1);
  assert.equal(res.stdout, "");
  assert.match(res.stderr, /ModelNotFoundError/);
  assert.equal(
    readFileSync(ctx.attemptsFile, "utf8").trimEnd().split("\n").length,
    4,
  );
});

test("does not retry a 404 without ModelNotFoundError", (t) => {
  const ctx = setupTestEnv(t, { routeNotFound: true });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 1);
  assert.match(res.stderr, /HTTP 404 Not Found/);
  assert.equal(
    readFileSync(ctx.attemptsFile, "utf8").trimEnd().split("\n").length,
    1,
  );
});

test("retries a booting server that answers 503", (t) => {
  const ctx = setupTestEnv(t, { serverNotReadyAttempts: 1 });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 0, res.stderr);
  assert.match(res.stdout, /^feat\(scope\): test commit message\n$/);
  assert.equal(
    readFileSync(ctx.attemptsFile, "utf8").trimEnd().split("\n").length,
    2,
  );
});

test("does not retry a deterministic provider error behind 502", (t) => {
  const ctx = setupTestEnv(t, { providerError: true });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 1);
  assert.match(res.stderr, /ProviderRequestError/);
  assert.match(res.stderr, /Provider request failed with HTTP 404/);
  assert.equal(
    readFileSync(ctx.attemptsFile, "utf8").trimEnd().split("\n").length,
    1,
  );
});

test("routes public branch with verified public issue to OPENCODE_FAST_MODEL", async (t) => {
  const ctx = setupTestEnv(t, {
    branch: "pedropombeiro/111/public-cleanup",
    glabMode: "public",
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 0, res.stderr);
  assert.match(res.stderr, /backend: opencode \(google-vertex\/gemini-4-hydrogen\)/);
  const captured = JSON.parse(
    execFileSync("cat", [ctx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(captured.model, {
    providerID: "google-vertex",
    id: "gemini-4-hydrogen",
  });
});

test("routes confidential issue branch and failed glab lookups to OPENCODE_DUO_FAST_MODEL", async (t) => {
  const confCtx = setupTestEnv(t, {
    branch: "pedropombeiro/555/secret-fix",
    glabMode: "confidential",
  });
  const confRes = runCommitMsg(confCtx, SAMPLE_DIFF);
  assert.equal(confRes.status, 0, confRes.stderr);
  const confCaptured = JSON.parse(
    execFileSync("cat", [confCtx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(confCaptured.model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });

  // Failed glab lookup on <user>/<iid>/... branch must fail closed to Duo.
  const failCtx = setupTestEnv(t, {
    branch: "pedropombeiro/888/unknown-issue",
    glabMode: "fail",
  });
  const failRes = runCommitMsg(failCtx, SAMPLE_DIFF);
  assert.equal(failRes.status, 0, failRes.stderr);
  const failCaptured = JSON.parse(
    execFileSync("cat", [failCtx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(failCaptured.model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });

  // Incomplete issue payload (missing boolean confidential / array labels) must fail closed to Duo.
  const partialCtx = setupTestEnv(t, {
    branch: "pedropombeiro/111/partial-issue",
    glabMode: "partial",
  });
  const partialRes = runCommitMsg(partialCtx, SAMPLE_DIFF);
  assert.equal(partialRes.status, 0, partialRes.stderr);
  const partialCaptured = JSON.parse(
    execFileSync("cat", [partialCtx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(partialCaptured.model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });
});

test("rejects non-gitlab OPENCODE_COMMIT_MODEL in confidential checkouts and allows gitlab/* override", async (t) => {
  const ctx = setupTestEnv(t, {
    originUrl: "git@gitlab.com:gitlab-org/security/gitlab.git",
    branch: "master",
  });

  const rejected = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_COMMIT_MODEL: "google-vertex/gemini-4-hydrogen",
  });
  assert.notEqual(rejected.status, 0);
  assert.match(rejected.stderr, /must use the gitlab\/ provider/);

  const allowed = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_COMMIT_MODEL: "gitlab/duo-chat-sonnet-5-5",
  });
  assert.equal(allowed.status, 0, allowed.stderr);
  const captured = JSON.parse(
    execFileSync("cat", [ctx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(captured.model, {
    providerID: "gitlab",
    id: "duo-chat-sonnet-5-5",
  });
});

test("handles offline mode across public, Work (disabled offline provider), confidential, and explicit override", async (t) => {
  // 1. Personal/non-Work with OPENCODE_OFFLINE_MODEL configured falls back to ollama.
  const personalCtx = setupTestEnv(t, {
    branch: "main",
    offline: true,
  });
  const personalRes = runCommitMsg(personalCtx, SAMPLE_DIFF, {
    OPENCODE_OFFLINE_MODEL: "ollama/gemma4:e2b",
  });
  assert.equal(personalRes.status, 0, personalRes.stderr);
  const personalCaptured = JSON.parse(
    execFileSync("cat", [personalCtx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(personalCaptured.model, {
    providerID: "ollama",
    id: "gemma4:e2b",
  });

  // 2. Work machine (OPENCODE_OFFLINE_MODEL="") returns explicit offline error.
  const workRes = runCommitMsg(personalCtx, SAMPLE_DIFF, {
    OPENCODE_OFFLINE_MODEL: "",
  });
  assert.notEqual(workRes.status, 0);
  assert.match(workRes.stderr, /offline commit generation is unavailable/);

  // 3. Explicit OPENCODE_COMMIT_MODEL on public checkout is not replaced by offline fallback.
  const overrideRes = runCommitMsg(personalCtx, SAMPLE_DIFF, {
    OPENCODE_COMMIT_MODEL: "gitlab/duo-chat-gpt-6-luna",
    OPENCODE_OFFLINE_MODEL: "ollama/gemma4:e2b",
  });
  assert.equal(overrideRes.status, 0, overrideRes.stderr);
  const overrideCaptured = JSON.parse(
    execFileSync("cat", [personalCtx.captureFile], { encoding: "utf8" }),
  );
  assert.deepEqual(overrideCaptured.model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });

  // 4. Confidential checkout refuses offline fallback.
  const confOfflineCtx = setupTestEnv(t, {
    originUrl: "git@gitlab.com:gitlab-org/security/gitlab.git",
    branch: "master",
    offline: true,
  });
  const confOfflineRes = runCommitMsg(confOfflineCtx, SAMPLE_DIFF, {
    OPENCODE_OFFLINE_MODEL: "ollama/gemma4:e2b",
  });
  assert.notEqual(confOfflineRes.status, 0);
  assert.match(
    confOfflineRes.stderr,
    /offline commit generation is unavailable for confidential checkouts/,
  );
});

test("omits minified bundle bodies while keeping headers", async (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  const minDiff = `diff --git a/dist/app.min.js b/dist/app.min.js
index 1111111..2222222 100644
--- a/dist/app.min.js
+++ b/dist/app.min.js
@@ -1 +1 @@
-console.log("old minified payload");
+console.log("new minified payload");
`;
  const res = runCommitMsg(ctx, minDiff);
  assert.equal(res.status, 0, res.stderr);
  const captured = JSON.parse(
    execFileSync("cat", [ctx.captureFile], { encoding: "utf8" }),
  );
  assert.match(captured.prompt, /\[generated file: diff content omitted\]/);
  assert.doesNotMatch(captured.prompt, /new minified payload/);
});

test("treats pedropombeiro/work-friction as public by default while preserving per-item and security-project checks", async (t) => {
  // 1. work-friction checkout (directory, origin, and diff) on a non-confidential branch routes to OPENCODE_FAST_MODEL.
  const wfCtx = setupTestEnv(t, {
    repoSubdir: "gitlab.com/pedropombeiro/work-friction",
    originUrl: "git@gitlab.com:pedropombeiro/work-friction.git",
    branch: "main",
  });
  const wfDiff = `diff --git a/README.md b/README.md
index 1111111..2222222 100644
--- a/README.md
+++ b/README.md
@@ -1 +1,2 @@
 # Notes
+See https://gitlab.com/pedropombeiro/work-friction/-/issues/30
`;
  const wfRes = runCommitMsg(wfCtx, wfDiff);
  assert.equal(wfRes.status, 0, wfRes.stderr);
  assert.deepEqual(JSON.parse(readFileSync(wfCtx.captureFile, "utf8")).model, {
    providerID: "google-vertex",
    id: "gemini-4-hydrogen",
  });

  // 2. work-friction branch tied to a confidential issue still routes to Duo via per-item lookup.
  const wfConfCtx = setupTestEnv(t, {
    originUrl: "git@gitlab.com:pedropombeiro/work-friction.git",
    branch: "pedropombeiro/555/confidential-vent",
    glabMode: "confidential",
  });
  const wfConfRes = runCommitMsg(wfConfCtx, SAMPLE_DIFF);
  assert.equal(wfConfRes.status, 0, wfConfRes.stderr);
  assert.deepEqual(
    JSON.parse(readFileSync(wfConfCtx.captureFile, "utf8")).model,
    {
      providerID: "gitlab",
      id: "duo-chat-gpt-6-luna",
    },
  );

  // 3. Diff referencing a security project still routes to Duo.
  const pubCtx = setupTestEnv(t, { branch: "main" });
  const secDiff = `diff --git a/notes.md b/notes.md
index 1111111..2222222 100644
--- a/notes.md
+++ b/notes.md
@@ -1 +1,2 @@
 # Notes
+See https://gitlab.com/gitlab-org/security/gitlab/-/merge_requests/1
`;
  const secRes = runCommitMsg(pubCtx, secDiff);
  assert.equal(secRes.status, 0, secRes.stderr);
  assert.deepEqual(JSON.parse(readFileSync(pubCtx.captureFile, "utf8")).model, {
    providerID: "gitlab",
    id: "duo-chat-gpt-6-luna",
  });
});

test("lumen models use the direct gateway path without opencode", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  const res = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_FAST_MODEL: "lumen/local-priority",
  });
  assert.equal(res.status, 0, res.stderr);
  assert.match(res.stderr, /backend: direct \(lumen\/local-priority\)/);
  assert.match(res.stdout, /^feat\(scope\): test commit message\n$/);
  assert.ok(!existsSync(ctx.attemptsFile));
  const log = readFileSync(ctx.curlLog, "utf8");
  assert.match(
    log,
    /^url=http:\/\/192\.168\.96\.10:4000\/v1\/chat\/completions$/m,
  );
  const data = JSON.parse(log.match(/^data=(.*)$/m)[1]);
  assert.equal(data.model, "lumen/local-priority");
  assert.deepEqual(data.chat_template_kwargs, { enable_thinking: false });
  assert.match(data.messages[0].content, /Staged name\/status metadata/);
});

test("splash models map to the loopback wire model and send the API key", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  const res = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_FAST_MODEL: "splash/local-only",
    SPLASH_API_KEY: "test-key",
  });
  assert.equal(res.status, 0, res.stderr);
  assert.ok(!existsSync(ctx.attemptsFile));
  const log = readFileSync(ctx.curlLog, "utf8");
  assert.match(log, /^url=http:\/\/127\.0\.0\.1:8000\/v1\/chat\/completions$/m);
  assert.match(log, /^auth=set$/m);
  assert.equal(JSON.parse(log.match(/^data=(.*)$/m)[1]).model, "qwen4-35b-a3b");
});

test("retries one gateway 5xx reply then succeeds", (t) => {
  const ctx = setupTestEnv(t, {
    branch: "main",
    gatewayFailAttempts: 1,
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_FAST_MODEL: "lumen/local-only",
  });
  assert.equal(res.status, 0, res.stderr);
  assert.match(res.stdout, /^feat\(scope\): test commit message\n$/);
  assert.equal(readFileSync(ctx.curlLog, "utf8").match(/^url=/gm).length, 2);
});

test("honors base URL overrides and strips model variants on the direct path", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  const res = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_FAST_MODEL: "lumen/local-priority#low",
    LUMEN_BASE_URL: "http://127.0.0.1:9999/v1",
  });
  assert.equal(res.status, 0, res.stderr);
  const log = readFileSync(ctx.curlLog, "utf8");
  assert.match(log, /^url=http:\/\/127\.0\.0\.1:9999\/v1\/chat\/completions$/m);
  assert.equal(JSON.parse(log.match(/^data=(.*)$/m)[1]).model, "lumen/local-priority");

  const splashRes = runCommitMsg(ctx, SAMPLE_DIFF, {
    OPENCODE_FAST_MODEL: "splash/local-only",
    SPLASH_BASE_URL: "http://127.0.0.1:8899/v1",
  });
  assert.equal(splashRes.status, 0, splashRes.stderr);
  assert.match(
    readFileSync(ctx.curlLog, "utf8"),
    /^url=http:\/\/127\.0\.0\.1:8899\/v1\/chat\/completions$/m,
  );
});

function writeCommitlintConfig(repoDir, rules) {
  writeFileSync(
    path.join(repoDir, ".commitlintrc.json"),
    `${JSON.stringify({ rules }, null, 2)}\n`,
  );
}

test("offers the commitlint scope-enum in the prompt when the repo defines one", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  writeCommitlintConfig(ctx.repoDir, {
    "type-enum": [2, "always", ["feat", "fix", "docs"]],
    "scope-enum": [1, "always", ["git", "docs", "tool-usage"]],
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 0, res.stderr);
  const captured = JSON.parse(readFileSync(ctx.captureFile, "utf8"));
  assert.match(
    captured.prompt,
    /Choose the most appropriate type \(feat, fix, docs\)/,
  );
  assert.match(
    captured.prompt,
    /The scope must be one of: git, docs, tool-usage/,
  );
});

test("applies the scope-enum rule to --type messages too", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  writeCommitlintConfig(ctx.repoDir, {
    "scope-enum": [1, "always", ["git", "docs"]],
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF, {}, ["--type", "fix"]);
  assert.equal(res.status, 0, res.stderr);
  const captured = JSON.parse(readFileSync(ctx.captureFile, "utf8"));
  assert.match(
    captured.prompt,
    /The subject line must be 'fix\(<scope>\): <subject>'/,
  );
  assert.match(captured.prompt, /The scope must be one of: git, docs/);
});

test("leaves the scope free-form when the repo defines no scope-enum", (t) => {
  const ctx = setupTestEnv(t, { branch: "main" });
  writeCommitlintConfig(ctx.repoDir, {
    "type-enum": [2, "always", ["feat", "fix"]],
  });
  const res = runCommitMsg(ctx, SAMPLE_DIFF);
  assert.equal(res.status, 0, res.stderr);
  const captured = JSON.parse(readFileSync(ctx.captureFile, "utf8"));
  assert.match(
    captured.prompt,
    /Choose the most appropriate type \(feat, fix\)/,
  );
  assert.doesNotMatch(captured.prompt, /The scope must be one of/);
});
