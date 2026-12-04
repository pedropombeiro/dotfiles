import { describe, expect, test } from "bun:test"
import { mkdtempSync, readFileSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import {
  CACHE_TTL_MS,
  createDuoCreditsStore,
  FALLBACK_RATES,
  formatCredits,
  formatDuoCreditsToast,
  normalizeDuoModelKey,
  parseCustomersDotYaml,
  parseGitLabCreditsMarkdown,
} from "./duo-credits"

const SAMPLE_YAML = `
default: &default
  agent_llm_request:
    base_multiplier: 0.5
    resource_multipliers:
      self-hosted-model:
        - end_date: null
          multiplier: 0.24
      accounts/gitlab/deployments/gulqlbp6:
        - end_date: null
          multiplier: 0.25
      accounts/fireworks/models/kimi-k3p1-pro:
        - end_date: null
          multiplier: 0.7
      claude-opus-5-5: &claude-opus-5-5
        - end_date: null
          multiplier: 1.48
      bedrock/global.anthropic.claude-opus-5-5: *claude-opus-5-5
      claude-haiku-4-5-20251001:
        - end_date: null
          multiplier: 0.3
      gemini-4-argon:
        - end_date: null
          multiplier: 1.5
        - end_date: "2026-11-30"
          multiplier: 0.7
      gemini-3.6-flash:
        - end_date: null
          multiplier: 0.6
        - end_date: "2026-12-31"
          multiplier: 0.3
      gpt-6-luna:
        - end_date: null
          tiers:
            - token_limit: 272_000
              multiplier: 0.25
            - token_limit: null
              multiplier: 0.25
      gpt-6.2-astra: &gpt-6-2-astra
        - end_date: null
          tiers:
            - token_limit: 272_000
              multiplier: 3.0
            - token_limit: null
              multiplier: 5.2
      bedrock_mantle/openai.gpt-6.2-astra: *gpt-6-2-astra
      text-embedding-005:
        - end_date: null
          multiplier: 0
`

const SAMPLE_DOCS = `
## Credit multipliers

### Basic models

| Model | Calls with one credit |
|-------|-----------------------|
| \`codestral-2501\` | 8.0 |
| \`gpt-5-4-nano\` | 8.0 |

### Premium models

| Model | Calls with one credit |
|-------|-----------------------|
| \`claude-4.5-haiku\` | 6.7 |
| \`gemini-3.6-flash\`[^promotional-pricing-through] | 6.7 |
| \`gemini-4-argon\`[^promotional-pricing-argon] | 2.86 |
| \`kimi-k3.1-pro\` | 2.86 |
| \`claude-opus-5.5\` | 1.35 |
| \`gpt-5.6-sol\`[^promotional-pricing-gpt], [^short-context-window] | 1.33 |
| \`gpt-5.6-sol\`[^long-context-window] | 0.76 |
| \`gpt-6.2-astra\`[^short-context-window] | 0.67 |
| \`gpt-6.2-astra\`[^long-context-window] | 0.38 |

[^promotional-pricing-through]: Promotional pricing through December 31, 2026.
    Afterwards, the rate changes to approximately 3.3 calls per credit.
[^promotional-pricing-argon]: Promotional pricing for Gemini 4 Argon through November 30, 2026.
    Afterwards, the rate changes to approximately 1.33 calls per credit.
[^promotional-pricing-gpt]: Promotional pricing for GPT-5.6 Sol through November 21, 2026.
    Afterwards, the rates change to approximately 1.0 calls per credit
    for the short context window and 0.57 for the long context window.
[^short-context-window]: Short context window of up to 272,000 tokens.
[^long-context-window]: Long context window of more than 272,000 tokens.

### Feature-specific

| Feature | Executions with one credit |
|---------|----------------------------|
| \`should-be-ignored\` | 4 |
`

describe("normalizeDuoModelKey", () => {
  test("maps OpenCode, CustomersDot, and GitLab Docs model identifiers to the same key", () => {
    expect(normalizeDuoModelKey("duo-chat-opus-5-5")).toBe("opus-5-5")
    expect(normalizeDuoModelKey("claude-opus-5-5")).toBe("opus-5-5")
    expect(normalizeDuoModelKey("claude-opus-5.5")).toBe("opus-5-5")
    expect(normalizeDuoModelKey("bedrock/global.anthropic.claude-opus-5-5")).toBe("opus-5-5")

    expect(normalizeDuoModelKey("duo-chat-haiku-4-5")).toBe("haiku-4-5")
    expect(normalizeDuoModelKey("claude-haiku-4-5-20251001")).toBe("haiku-4-5")
    expect(normalizeDuoModelKey("claude-4.5-haiku")).toBe("haiku-4-5")

    expect(normalizeDuoModelKey("duo-chat-gpt-6-2-astra")).toBe("gpt-6-2-astra")
    expect(normalizeDuoModelKey("gpt-6.2-astra")).toBe("gpt-6-2-astra")
    expect(normalizeDuoModelKey("bedrock_mantle/openai.gpt-6.2-astra")).toBe("gpt-6-2-astra")

    expect(normalizeDuoModelKey("duo-chat-kimi-k3-1-pro")).toBe("kimi-k3-1-pro")
    expect(normalizeDuoModelKey("accounts/fireworks/models/kimi-k3p1-pro")).toBe("kimi-k3-1-pro")
    expect(normalizeDuoModelKey("kimi-k3.1-pro")).toBe("kimi-k3-1-pro")

    expect(normalizeDuoModelKey("self-hosted-model")).toBeUndefined()
    expect(normalizeDuoModelKey("text-embedding-005")).toBeUndefined()
    expect(normalizeDuoModelKey("accounts/gitlab/deployments/gulqlbp6")).toBeUndefined()
  })

  test("every enabled Duo model exists in FALLBACK_RATES", () => {
    const enabled = [
      "duo-chat-fable-5-2",
      "duo-chat-gemini-4-argon",
      "duo-chat-gemini-4-carbon",
      "duo-chat-gemini-4-hydrogen",
      "duo-chat-gpt-5-4-mini",
      "duo-chat-gpt-6-2-astra",
      "duo-chat-gpt-6-2-sol",
      "duo-chat-gpt-6-luna",
      "duo-chat-haiku-5-5",
      "duo-chat-kimi-k3-1-pro",
      "duo-chat-opus-5-5",
      "duo-chat-sonnet-5-5",
    ]
    for (const modelID of enabled) {
      const key = normalizeDuoModelKey(modelID)
      expect(key).toBeDefined()
      expect(FALLBACK_RATES[key!]).toBeDefined()
    }
  })
})

describe("parseCustomersDotYaml", () => {
  test("parses flat, tiered, equal-tier collapse, and time-based promo cutoffs", () => {
    const dec = parseCustomersDotYaml(SAMPLE_YAML, "2026-12-04")
    expect(dec["opus-5-5"]).toEqual({ type: "flat", credits: 0.74 })
    expect(dec["haiku-4-5"]).toEqual({ type: "flat", credits: 0.15 })
    expect(dec["kimi-k3-1-pro"]).toEqual({ type: "flat", credits: 0.35 })
    expect(dec["gpt-6-luna"]).toEqual({ type: "flat", credits: 0.125 })
    expect(dec["gpt-6-2-astra"]).toEqual({
      type: "tiered",
      tiers: [
        { tokenLimit: 272_000, credits: 1.5 },
        { tokenLimit: null, credits: 2.6 },
      ],
    })
    // Nov 30 promo expired by Dec 4; Dec 31 promo still active on Dec 4.
    expect(dec["gemini-4-argon"]).toEqual({ type: "flat", credits: 0.75 })
    expect(dec["gemini-3-6-flash"]).toEqual({ type: "flat", credits: 0.15 })

    // On Nov 30 itself, promo is still active (inclusive end_date).
    const nov = parseCustomersDotYaml(SAMPLE_YAML, "2026-11-30")
    expect(nov["gemini-4-argon"]).toEqual({ type: "flat", credits: 0.35 })

    // On Jan 1, Dec 31 promo has expired.
    const jan = parseCustomersDotYaml(SAMPLE_YAML, "2027-01-01")
    expect(jan["gemini-3-6-flash"]).toEqual({ type: "flat", credits: 0.3 })
  })
})

describe("parseGitLabCreditsMarkdown", () => {
  test("parses basic/premium tables, tiers, and promo footnotes while ignoring feature-specific rows", () => {
    const rates = parseGitLabCreditsMarkdown(SAMPLE_DOCS, "2026-12-04")
    expect(rates["codestral-2501"]).toEqual({ type: "flat", credits: 0.125 })
    expect(rates["haiku-4-5"]).toEqual({ type: "flat", credits: 0.149 })
    expect(rates["kimi-k3-1-pro"]).toEqual({ type: "flat", credits: 0.35 })
    expect(rates["opus-5-5"]).toEqual({ type: "flat", credits: 0.741 })
    // Dec 31 promo still active; Nov 30 promo expired -> post-promo 1/1.33 = 0.752.
    expect(rates["gemini-3-6-flash"]).toEqual({ type: "flat", credits: 0.149 })
    expect(rates["gemini-4-argon"]).toEqual({ type: "flat", credits: 0.752 })
    expect(rates["gpt-6-2-astra"]).toEqual({
      type: "tiered",
      tiers: [
        { tokenLimit: 272_000, credits: 1.493 },
        { tokenLimit: null, credits: 2.632 },
      ],
    })
    expect(rates["should-be-ignored"]).toBeUndefined()
  })
})

describe("formatDuoCreditsToast", () => {
  test("formats flat, tiered, and missing rates", () => {
    expect(formatCredits(0.125)).toBe("0.125 cr")
    expect(formatCredits(1.5)).toBe("1.5 cr")
    expect(formatCredits(1)).toBe("1 cr")

    expect(formatDuoCreditsToast("Agentic Chat (Claude Opus 5.5)", { type: "flat", credits: 0.74 })).toEqual({
      title: "Agentic Chat (Claude Opus 5.5) · Duo credits/call",
      message: "per call    0.74 cr",
    })

    expect(
      formatDuoCreditsToast("Agentic Chat (GPT-6.2 Astra)", {
        type: "tiered",
        tiers: [
          { tokenLimit: 272_000, credits: 1.5 },
          { tokenLimit: null, credits: 2.6 },
        ],
      }),
    ).toEqual({
      title: "Agentic Chat (GPT-6.2 Astra) · Duo credits/call",
      message: "≤272k       1.5 cr\n>272k       2.6 cr",
    })

    expect(formatDuoCreditsToast("Agentic Chat (Unknown)", undefined)).toEqual({
      title: "Agentic Chat (Unknown)",
      message: "No Duo credit data available",
    })
  })
})

describe("createDuoCreditsStore", () => {
  test("prefers CustomersDot YAML, caches to disk, and invalidates when date changes", async () => {
    const dir = mkdtempSync(join(tmpdir(), "duo-credits-test-"))
    const cachePath = join(dir, "duo-credits.json")
    try {
      let currentNow = Date.parse("2026-12-04T10:00:00Z")
      let docsCalls = 0
      const store = createDuoCreditsStore({
        cachePath,
        now: () => currentNow,
        fetchCustomersDot: async () => SAMPLE_YAML,
        fetchDocs: async () => {
          docsCalls++
          return SAMPLE_DOCS
        },
      })

      expect(store.catalog().source).toBe("fallback")
      expect(store.isFresh()).toBe(false)

      const updated = await store.refresh()
      expect(updated).toBe(true)
      expect(docsCalls).toBe(0)
      expect(store.catalog().source).toBe("customers-dot")
      expect(store.isFresh()).toBe(true)
      expect(store.lookup("duo-chat-opus-5-5")).toEqual({ type: "flat", credits: 0.74 })

      // Reload from disk cache on the same day -> fresh immediately.
      const reloaded = createDuoCreditsStore({
        cachePath,
        now: () => currentNow + 60_000,
        fetchCustomersDot: async () => undefined,
        fetchDocs: async () => undefined,
      })
      expect(reloaded.catalog().source).toBe("customers-dot")
      expect(reloaded.isFresh()).toBe(true)
      expect(JSON.parse(readFileSync(cachePath, "utf8")).resolvedFor).toBe("2026-12-04")

      // Next calendar day (even within 24h) -> stale so promo cutoffs re-evaluate.
      currentNow = Date.parse("2026-12-05T01:00:00Z")
      expect(store.isFresh()).toBe(false)
      expect(CACHE_TTL_MS).toBe(24 * 60 * 60 * 1000)
    } finally {
      rmSync(dir, { recursive: true, force: true })
    }
  })

  test("falls back to public GitLab Docs when CustomersDot is unavailable, and keeps fallback offline", async () => {
    const dir = mkdtempSync(join(tmpdir(), "duo-credits-fallback-"))
    const cachePath = join(dir, "duo-credits.json")
    try {
      const now = () => Date.parse("2026-12-04T10:00:00Z")
      const docsStore = createDuoCreditsStore({
        cachePath,
        now,
        fetchCustomersDot: async () => undefined,
        fetchDocs: async () => SAMPLE_DOCS,
      })
      expect(await docsStore.refresh()).toBe(true)
      expect(docsStore.catalog().source).toBe("gitlab-docs")
      expect(docsStore.lookup("duo-chat-opus-5-5")).toEqual({ type: "flat", credits: 0.741 })

      const offlineStore = createDuoCreditsStore({
        cachePath: join(dir, "missing.json"),
        now,
        fetchCustomersDot: async () => undefined,
        fetchDocs: async () => undefined,
      })
      expect(await offlineStore.refresh()).toBe(false)
      expect(offlineStore.catalog().source).toBe("fallback")
      expect(offlineStore.lookup("duo-chat-opus-5-5")).toEqual({ type: "flat", credits: 0.74 })
    } finally {
      rmSync(dir, { recursive: true, force: true })
    }
  })
})
