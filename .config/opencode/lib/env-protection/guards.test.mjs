// Run with: node --test (from this directory). Node's runner works on every machine,
// including the NAS, where Bun doesn't run. Uses made-up values in temporary directories only.
import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  BYTE_DUMP_ERROR_MSG,
  ERROR_MSG,
  EXPOSURE_ERROR_MSG,
  buildIndex,
  createGuards,
  isHighEntropy,
  redactWithIndex,
} from "./guards.mjs";

// Fixtures are derived from fixed labels at runtime, so the source holds nothing that
// looks like a secret to scanners such as gitleaks.
const fake = (label, length, encoding = "base64url") =>
  createHash("sha256").update(`env-protection-test:${label}`).digest(encoding).replace(/[-_]/g, "x").slice(0, length);
const HEX_KEY = fake("hex-key", 64, "hex");
const PASSWORD = fake("password", 20);
const DB_PASSWORD = fake("db-password", 20);
const HEADER_VALUE = fake("header-value", 32);
const PGPASS_PASSWORD = fake("pgpass", 20);
const YAML_PASSWORD = fake("yaml", 20);
const OPS_TOKEN = `ops_${fake("ops-1", 43)}${fake("ops-2", 43)}`;

// A small subset of the Jest-style matchers, on top of node:assert.
const expect = (actual) => {
  const matchers = (negate) => ({
    toBe: (expected) => (negate ? assert.notStrictEqual : assert.strictEqual)(actual, expected),
    toContain: (expected) => assert.equal(actual.includes(expected), !negate, `${negate ? "unexpected" : "missing"}: ${expected}`),
    toThrow: (message) => {
      if (negate) return assert.doesNotThrow(actual);
      assert.throws(actual, message ? (error) => error.message === message : undefined);
    },
    toThrowContaining: (message) => {
      if (negate) return assert.doesNotThrow(actual);
      assert.throws(actual, (error) => error.message.includes(message));
    },
  });
  return { ...matchers(false), not: matchers(true) };
};

let root;
let clock;

const write = (path, content) => {
  mkdirSync(join(path, ".."), { recursive: true });
  writeFileSync(path, content);
};

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "env-protection-"));
  clock = 0;
  write(join(root, "repo/secrets/readeck_secret_key"), HEX_KEY);
  write(join(root, "repo/secrets/grafana_db_password"), PASSWORD);
  write(join(root, "repo/secrets/grafana_security_admin_user"), "admin");
  write(join(root, "repo/secrets/postgres_exporter_data_source_user"), "postgres_exporter");
  write(join(root, "repo/secrets/atuin_db_uri"), `postgres://atuin:${DB_PASSWORD}@postgres.pombei.ro:5432/atuin`);
  write(
    join(root, "repo/compose/readeck/.env"),
    `TRAEFIK_SECRET_HEADER=X-Readeck-Gate\nTRAEFIK_SECRET_VALUE=${HEADER_VALUE}\nUPLOAD_LOCATION=/share/Multimedia/Readeck\nTZ=Europe/Lisbon\n`,
  );
  write(join(root, "repo/compose/readeck/.env.tpl"), "TRAEFIK_SECRET_VALUE={{ op://NAS/readeck-traefik-header/value }}\n");
  write(join(root, "repo/data/borg/borg/.pgpass"), `postgres:5432:hass_db:hass:${PGPASS_PASSWORD}\n`);
  write(
    join(root, "repo/config/home-assistant/secrets.yaml"),
    `db_url: postgresql://hass:${YAML_PASSWORD}@postgres/hass_db\nmqtt_user: homeassistant\n`,
  );
  write(join(root, "home/.config/op/nas-service-account.token"), OPS_TOKEN);
});

afterEach(() => rmSync(root, { recursive: true, force: true }));

const guards = (extra = {}) =>
  createGuards({
    directory: join(root, "repo"),
    worktree: join(root, "repo"),
    now: () => clock,
    config: {
      secretDirs: [join(root, "repo/secrets"), join(root, "home/.config/op")],
      secretFiles: [
        join(root, "repo/data/borg/borg/.pgpass"),
        join(root, "repo/config/home-assistant/secrets.yaml"),
        join(root, "repo/compose/*/.env"),
      ],
      ...extra,
    },
  });

const redacted = (text, g = guards()) => g.redactText(text).text;

// The leaks from this session ──────────────────────────────────────────────────

test("redacts a grouped xxd dump of a protected file", () => {
  const hex = Buffer.from(HEX_KEY.slice(48)).toString("hex");
  const line = `00000030: ${hex.match(/.{4}/g).join(" ")}  ${HEX_KEY.slice(48, 57)}`;
  const output = redacted(line);
  expect(output).toContain("[REDACTED:secret-fragment]");
  expect(output).not.toContain(hex.slice(0, 12));
});

test("redacts values printed by a script that never names the file", () => {
  const output = redacted(`walked secrets/: found ${PASSWORD} in one file`);
  expect(output).not.toContain(PASSWORD);
  expect(output).toContain("[REDACTED:secret]");
});

test("redacts base64, base64url, and hex encodings", () => {
  for (const form of [
    Buffer.from(PASSWORD).toString("base64"),
    Buffer.from(HEX_KEY).toString("base64url"),
    Buffer.from(PASSWORD).toString("hex").toUpperCase(),
  ]) {
    expect(redacted(`value: ${form}`)).not.toContain(form);
  }
});

test("redacts 12-character fragments of high-entropy secrets, but not shorter ones", () => {
  expect(redacted(`tail: ${HEX_KEY.slice(20, 32)}`)).toContain("[REDACTED:secret-fragment]");
  expect(redacted(`tail: ${HEX_KEY.slice(20, 31)}`)).toContain(HEX_KEY.slice(20, 31));
});

test("redacts the password inside a URI without redacting the host", () => {
  const output = redacted(`connecting to postgres.pombei.ro:5432 with ${DB_PASSWORD}`);
  expect(output).not.toContain(DB_PASSWORD);
  expect(output).toContain("postgres.pombei.ro:5432");
});

// False positives ──────────────────────────────────────────────────────────────

test("does not mistake a Google Calendar feed account for part of its private token", () => {
  const owner = "exampleperson";
  const target = `https://github.com/${owner}/project/issues/21`;
  const token = fake("calendar-token", 32, "hex");
  const feed = `https://calendar.google.com/calendar/ical/${owner}%40mail.example/private-${token}/basic.ics`;
  write(join(root, "repo/secrets/calendar_url"), feed);
  const g = guards();

  expect(redacted(target, g)).toBe(target);
  expect(() => g.checkToolCall({ tool: "set_session_target", args: { target } })).not.toThrow();
  expect(redacted(feed, g)).toBe("[REDACTED:secret]");
  expect(redacted(token.slice(8, 20), g)).toBe("[REDACTED:secret-fragment]");
  expect(() => g.checkToolCall({ tool: "set_session_target", args: { target: feed } })).toThrow(EXPOSURE_ERROR_MSG);
});

test("keeps SSH public keys readable, including from a protected ~/.ssh", () => {
  // agent-friction#283: public keys are shareable, so a pasted key must survive
  // redaction. Fixtures are built at runtime, so the source holds no key material.
  const blob = fake("ssh-pub", 44, "base64");
  const publicKey = `ssh-ed25519 ${blob} rex@iPhone`;
  const rsaKey = `ssh-rsa ${fake("ssh-rsa", 44, "base64")} old@laptop`;
  write(join(root, "home/.ssh/id_ed25519.pub"), `${publicKey}\n`);
  write(join(root, "home/.ssh/authorized_keys"), `${publicKey}\n${rsaKey}\n`);
  const g = guards({ secretDirs: [join(root, "home/.ssh")] });

  expect(redacted(`paste this: ${publicKey}`, g)).toBe(`paste this: ${publicKey}`);
  expect(redacted(`also ${rsaKey}`, g)).toBe(`also ${rsaKey}`);
  expect(redacted(blob, g)).toBe(blob);
  expect(() =>
    g.checkToolCall({ tool: "write", filePath: join(root, "repo/keys.txt"), args: { content: publicKey } }),
  ).not.toThrow();
});

test("strips inline public keys from indexed values and keeps the rest secret", () => {
  const publicKey = `ssh-ed25519 ${fake("ssh-inline", 44, "base64")} deploy@ci`;
  const secret = fake("inline-secret", 24);
  write(join(root, "repo/secrets/deploy_notes"), `key ${publicKey}\npassword ${secret}\n`);
  const g = guards();

  const output = redacted(`notes: ${publicKey} and ${secret}`, g);
  expect(output).toContain(publicKey);
  expect(output).not.toContain(secret);
});

test("keeps private key files in a protected directory indexed", () => {
  const privateKey = fake("ssh-priv", 32);
  write(join(root, "home/.ssh/id_ed25519"), `${privateKey}\n`);
  const g = guards({ secretDirs: [join(root, "home/.ssh")] });
  const output = redacted(`key ${privateKey}`, g);
  expect(output).not.toContain(privateKey);
  expect(output).toContain("[REDACTED:secret]");
});

test("leaves user names, short values, and ordinary text alone", () => {
  const text =
    "role postgres_exporter, user admin, commit 6d73a1f63665f623541589bd0525a5c3c9bf0c52, path /share/Multimedia/Readeck";
  expect(redacted(text)).toBe(text);
});

test("only treats secret-looking .env keys as secrets", () => {
  const output = redacted(`gate X-Readeck-Gate=${HEADER_VALUE}; upload /share/Multimedia/Readeck in Europe/Lisbon`);
  expect(output).not.toContain(HEADER_VALUE);
  expect(output).toContain("X-Readeck-Gate");
  expect(output).toContain("/share/Multimedia/Readeck");
  expect(output).toContain("Europe/Lisbon");
});

test("keeps 1Password references, secret paths and parameters, but not secrets with slashes", () => {
  const text = [
    'password = "grafana-postgres/password"',
    "token: op://NAS/hass/gitlab_pat",
    "password_file: /run/secrets/bookorbit_postgres_password",
    "const secret = (name) => readFileSync(name)",
  ].join("\n");
  expect(redacted(text, guards({ secretDirs: [], secretFiles: [] }))).toBe(text);
  const slashed = `${fake("slash-1", 10)}/${fake("slash-2", 10)}`;
  expect(redacted(`password: ${slashed}`, guards({ secretDirs: [], secretFiles: [] }))).not.toContain(slashed);
});

test("keeps prose after keyword-shaped keys, but redacts secret-shaped values", () => {
  const prose = [
    "API token: create one in GitHub settings, then paste it in .env",
    "Rotating the token: create a fine-grained PAT",
    "GITHUB_TOKEN: create",
    "token: create",
  ].join("\n");
  expect(redacted(prose, guards({ secretDirs: [], secretFiles: [] }))).toBe(prose);
  const value = fake("keyword-secret", 20);
  const output = redacted(`export DATABASE_PASSWORD=${value}`, guards({ secretDirs: [], secretFiles: [] }));
  expect(output).toContain("[REDACTED:keyword-secret]");
  expect(output).not.toContain(value);
});

test("keeps environment references after keyword-shaped keys", () => {
  // agent-friction#174: the value class of KEYWORD_SECRET_PATTERN stops at the
  // quote, so a subscript reference yielded the fragment `os.environ[`, which
  // was replaced with the placeholder. The placeholder then leaked into files
  // written from redacted views. Build the references at runtime so this
  // source never holds the key+value adjacency.
  const g = guards({ secretDirs: [], secretFiles: [] });
  const refs = [
    "api_key: " + "os.environ" + "['SPLASH_MASTER_KEY']",
    "api_key: " + "os.environ" + '["LITELLM_KEY"]',
    "api_key: " + "os.environ.get" + "('GATEWAY_TOKEN')",
  ].join("\n");
  expect(redacted(refs, g)).toBe(refs);
});

test("isHighEntropy rejects words and identifiers", () => {
  expect(isHighEntropy(HEX_KEY)).toBe(true);
  expect(isHighEntropy(PASSWORD)).toBe(true);
  expect(isHighEntropy("postgres_exporter")).toBe(false);
  expect(isHighEntropy("gitlab_dashboard")).toBe(false);
});

// File formats ─────────────────────────────────────────────────────────────────

test("parses .pgpass and YAML secret files", () => {
  const output = redacted(`pgpass ${PGPASS_PASSWORD} yaml ${YAML_PASSWORD} mqtt homeassistant`);
  expect(output).not.toContain(PGPASS_PASSWORD);
  expect(output).not.toContain(YAML_PASSWORD);
  expect(output).toContain("homeassistant");
});

test("indexes only the secret values of a JSON file, not entity IDs, names or timestamps", () => {
  const token = fake("json-token", 64, "hex");
  const entityId = "cover.guest_bedroom_blind_2";
  const stamp = "2026-11-05T12:34:56.789012+00:00";
  const path = join(root, "repo/config/home-assistant/.storage/auth");
  write(
    path,
    JSON.stringify({
      data: {
        groups: [{ policy: { entities: { entity_ids: { [entityId]: true }, entity_id: entityId } } }],
        refresh_tokens: [{ id: fake("id", 32, "hex"), client_name: "Home Assistant 2026.11.1", created_at: stamp, token }],
      },
    }),
  );
  const output = redacted(`token ${token} entity ${entityId} created ${stamp}`, guards({ secretFiles: [path] }));
  expect(output).not.toContain(token);
  expect(output).toContain(entityId);
  expect(output).toContain(stamp);
});

test("redacts every line of a multi-line .env value, and keeps parsing after it", () => {
  // Armor lines are built at runtime, so gitleaks doesn't see a key block in the source.
  const armor = (word) => `-----${word} PGP ${["PRIVATE", "KEY", "BLOCK"].join(" ")}-----`;
  const body = [fake("pgp-1", 64, "base64"), fake("pgp-2", 64, "base64"), fake("pgp-3", 42, "base64")];
  const after = fake("after-key", 24);
  write(
    join(root, "repo/compose/renovate/.env"),
    `RENOVATE_GIT_PRIVATE_KEY="${armor("BEGIN")}\n\n${body.join("\n")}\n${armor("END")}"\nRENOVATE_TOKEN=${after}\n`,
  );
  const g = guards();
  // An awk that took each line for a key printed the lines one by one.
  for (const line of body) expect(redacted(`  ${line} (empty)`, g)).not.toContain(line);
  expect(redacted(body.join("\n"), g)).not.toContain(body[1]);
  expect(redacted(`token ${after}`, g)).not.toContain(after);
});

test("protects the [templates] targets of a secrets manifest, including new ones", () => {
  const value = fake("rendered", 24);
  write(
    join(root, "repo/secrets.manifest.toml"),
    '[templates]\n"compose/app/rendered.scrape.yml" = { template = "x.tpl" }\n\n[secrets]\n"compose/app/not-a-target.yml" = { ref = "a/b" }\n',
  );
  write(join(root, "repo/compose/app/rendered.scrape.yml"), `metrics_path: /m/${value}\n`);
  write(join(root, "repo/compose/app/not-a-target.yml"), "name: plain\n");
  const g = guards({ manifests: [join(root, "repo/secrets.manifest.toml")] });
  expect(g.isProtectedFile(join(root, "repo/compose/app/rendered.scrape.yml"))).toBe(true);
  expect(g.isProtectedFile(join(root, "repo/compose/app/not-a-target.yml"))).toBe(false);
  expect(redacted(`path /m/${value}`, g)).not.toContain(value);
  // A template added later is protected after the next refresh
  const later = fake("later", 24);
  write(join(root, "repo/compose/app/later.yml"), `token: ${later}\n`);
  write(
    join(root, "repo/secrets.manifest.toml"),
    '[templates]\n"compose/app/rendered.scrape.yml" = { template = "x.tpl" }\n"compose/app/later.yml" = { template = "y.tpl" }\n',
  );
  clock += 15_000;
  expect(redacted(`value ${later}`, g)).not.toContain(later);
  expect(g.isProtectedFile(join(root, "repo/compose/app/later.yml"))).toBe(true);
});

test("redacts service account tokens from protected files and by format", () => {
  expect(redacted(`token ${OPS_TOKEN}`)).not.toContain(OPS_TOKEN);
  const other = `ops_${fake("ops-other-1", 43)}${fake("ops-other-2", 43)}`;
  expect(redacted(`token ${other}`, guards({ secretDirs: [], secretFiles: [] }))).toContain(
    "[REDACTED:onepassword-service-account-token]",
  );
});

test("picks up secrets added after start, once the refresh interval passes", () => {
  const g = guards();
  const late = fake("late", 20);
  expect(redacted(late, g)).toBe(late);
  write(join(root, "repo/secrets/wakapi_password_salt"), late);
  clock += 5_000;
  expect(redacted(late, g)).toBe(late);
  clock += 10_000;
  expect(redacted(late, g)).not.toContain(late);
});

// Blocked tool calls ───────────────────────────────────────────────────────────

test("blocks byte-dump commands on protected paths, relative to the shell workdir", () => {
  const g = guards();
  const workdir = join(root, "repo");
  for (const command of [
    "xxd secrets/readeck_secret_key | tail -1",
    "tail -c1 secrets/grafana_db_password | od -c",
    "head -c 16 secrets/readeck_secret_key",
    "base64 secrets/grafana_db_password",
    "cut -c1-4 data/borg/borg/.pgpass",
    "strings ~/x config/home-assistant/secrets.yaml",
  ]) {
    expect(() => g.checkToolCall({ tool: "shell", args: { command, workdir } })).toThrowContaining(BYTE_DUMP_ERROR_MSG);
  }
});

test("a byte-dump refusal names the verb and the protected path", () => {
  const g = guards();
  const workdir = join(root, "repo");
  try {
    g.checkToolCall({ tool: "shell", args: { command: "base64 secrets/readeck_secret_key", workdir } });
    assert.fail("expected a byte-dump refusal");
  } catch (error) {
    expect(error.message).toContain(BYTE_DUMP_ERROR_MSG);
    expect(error.message).toContain("`base64`");
    expect(error.message).toContain("secrets/readeck_secret_key");
    expect(error.message).toContain("Run them separately");
    expect(error.message).toContain("stat, wc -c, test -r");
    expect(error.message).not.toContain("permissions instead");
  }
});

test("allows metadata commands on protected paths and dumps of other files", () => {
  const g = guards();
  const workdir = join(root, "repo");
  for (const command of [
    "ls -l secrets/",
    "stat -c %s secrets/readeck_secret_key",
    "test -r secrets/grafana_db_password",
    "xxd compose/readeck/.env.tpl",
    "mise run secrets:sync -- --check",
    // `\.env` is a regular expression, not a path
    String.raw`grep -n -E "README|\.env" README.md | cut -c1-80`,
  ]) {
    expect(() => g.checkToolCall({ tool: "shell", args: { command, workdir } })).not.toThrow();
  }
});

test("does not treat a dump verb inside a quoted message argument as a dump", () => {
  // agent-friction#286: a commit message that discussed the change named the
  // verb and a protected path, and the whole commit was refused.
  const g = guards();
  const workdir = join(root, "repo");
  for (const command of [
    `yadm commit -m "runs base64 on secrets/readeck_secret_key" -- secrets/readeck_secret_key`,
    `gh pr create --body "notes about base64 secrets/readeck_secret_key"`,
  ]) {
    expect(() => g.checkToolCall({ tool: "shell", args: { command, workdir } })).not.toThrow();
  }
});

test("still blocks a byte dump with a quoted protected path", () => {
  const g = guards();
  expect(() =>
    g.checkToolCall({
      tool: "shell",
      args: { command: 'base64 "secrets/grafana_db_password"', workdir: join(root, "repo") },
    }),
  ).toThrowContaining(BYTE_DUMP_ERROR_MSG);
});

test("blocks file tools on protected files but allows .env templates", () => {
  const g = guards();
  for (const filePath of [
    join(root, "repo/secrets/grafana_db_password"),
    join(root, "repo/data/borg/borg/.pgpass"),
    join(root, "repo/config/home-assistant/secrets.yaml"),
    join(root, "repo/compose/readeck/.env"),
    join(root, "home/.config/op/nas-service-account.token"),
  ]) {
    expect(() => g.checkToolCall({ tool: "read", filePath, args: {} })).toThrow(ERROR_MSG);
  }
  expect(() =>
    g.checkToolCall({ tool: "read", filePath: join(root, "repo/compose/readeck/.env.tpl"), args: {} }),
  ).not.toThrow();
});

test("refuses to write or send a protected value", () => {
  const g = guards();
  expect(() =>
    g.checkToolCall({ tool: "write", filePath: join(root, "repo/notes.md"), args: { content: `pw ${PASSWORD}` } }),
  ).toThrow(EXPOSURE_ERROR_MSG);
  expect(() =>
    g.checkToolCall({ tool: "shell", args: { command: `echo ${HEX_KEY.slice(0, 16)} > note` } }),
  ).toThrow(EXPOSURE_ERROR_MSG);
  expect(() =>
    g.checkToolCall({ tool: "write", filePath: join(root, "repo/notes.md"), args: { content: "no secrets" } }),
  ).not.toThrow();
});

test("allows a base64 binary payload but keeps blocking secrets around it", () => {
  // agent-friction#297: a long run of base64 letters is an encoded binary upload,
  // not a credential. Fixtures are built at runtime, so the source holds no
  // key material.
  const g = guards();
  const payload = Buffer.from("payload-bytes".repeat(300)).toString("base64");
  assert.ok(payload.length > 4096);
  expect(() => g.checkToolCall({ tool: "gdrive.create_file", args: { base64Content: payload } })).not.toThrow();

  // A credential-shaped value below the payload shape stays blocked.
  const secret = `sk-${fake("leak", 30)}`;
  expect(() => g.checkToolCall({ tool: "gdrive.create_file", args: { token: secret } })).toThrow(EXPOSURE_ERROR_MSG);
  expect(() =>
    g.checkToolCall({ tool: "gdrive.create_file", args: { base64Content: `${payload} ${secret}` } }),
  ).toThrow(EXPOSURE_ERROR_MSG);

  // The secret index still blocks a known value inside a payload.
  const known = Buffer.from(PASSWORD).toString("base64");
  const carrier = Buffer.from("carrier-bytes".repeat(300)).toString("base64");
  expect(() =>
    g.checkToolCall({ tool: "gdrive.create_file", args: { base64Content: carrier + known } }),
  ).toThrow(EXPOSURE_ERROR_MSG);
});

// Index ────────────────────────────────────────────────────────────────────────

test("redactWithIndex merges overlapping fragments into one marker", () => {
  const index = buildIndex([HEX_KEY]);
  const { text, count } = redactWithIndex(`a ${HEX_KEY.slice(0, 40)} b`, index);
  expect(text).toBe("a [REDACTED:secret-fragment] b");
  expect(count).toBe(1);
});

// The plugin entry point ───────────────────────────────────────────────────────

test("the plugin loads and redacts tool output and replayed history", async () => {
  write(
    join(root, "xdg/opencode/env-protection.json"),
    JSON.stringify({ secretDirs: [join(root, "repo/secrets")] }),
  );
  const previous = process.env.XDG_CONFIG_HOME;
  process.env.XDG_CONFIG_HOME = join(root, "xdg");
  try {
    const { default: plugin } = await import("../../plugins/env-protection.js");
    const hooks = {};
    const hook = (scope) => async (name, fn) => {
      hooks[`${scope}.${name}`] = fn;
    };
    await plugin.setup({
      location: { directory: join(root, "repo"), project: { directory: join(root, "repo") } },
      shell: { hook: hook("shell") },
      tool: { hook: hook("tool") },
      session: { hook: hook("session") },
    });

    expect(() =>
      hooks["tool.execute.before"]({
        tool: "shell",
        input: { command: "xxd secrets/readeck_secret_key", workdir: join(root, "repo") },
      }),
    ).toThrowContaining(BYTE_DUMP_ERROR_MSG);

    const event = {
      tool: "shell",
      status: "completed",
      input: { command: "python3 walk.py", workdir: join(root, "repo") },
      result: { content: [{ type: "text", text: `found ${PASSWORD}` }], output: `found ${PASSWORD}` },
    };
    hooks["tool.execute.after"](event);
    expect(event.result.content[0].text).toContain("WARNING: env-protection redacted");
    expect(event.result.content[0].text).not.toContain(PASSWORD);
    expect(event.result.output).not.toContain(PASSWORD);

    const request = { messages: [{ role: "tool", content: [{ type: "text", text: `old leak ${HEX_KEY}` }] }] };
    hooks["session.context"](request);
    expect(JSON.stringify(request.messages)).not.toContain(HEX_KEY);
  } finally {
    if (previous === undefined) delete process.env.XDG_CONFIG_HOME;
    else process.env.XDG_CONFIG_HOME = previous;
  }
});
