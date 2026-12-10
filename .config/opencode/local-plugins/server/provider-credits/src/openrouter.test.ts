import { Database } from "bun:sqlite"
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { describe, expect, test } from "bun:test"
import { fetchOpenRouterCredit, openRouterKey, parseBudget, parseCredit, parseKey } from "./openrouter"

describe("parseCredit", () => {
  test("the credit is what the prepaid balance has left", () => {
    expect(parseCredit({ data: { total_credits: 10, total_usage: 8.9156 } })?.balanceUSD).toBeCloseTo(1.0844)
    expect(parseCredit({ data: { total_credits: null, total_usage: null } })).toBeUndefined()
    expect(parseCredit({ data: { total_credits: "10" } })).toBeUndefined()
    expect(parseCredit({})).toBeUndefined()
    expect(parseCredit(undefined)).toBeUndefined()
  })
})

describe("parseBudget", () => {
  test("reads scope, limit, remaining, interval, and reset instant", () => {
    expect(parseBudget({
      scope: "workspace",
      budget_id: "b1",
      limit_usd: 6,
      spend_usd: 4.95,
      remaining_usd: 1.05,
      reset_interval: "daily",
      resets_at: "2026-12-11T00:00:00.000Z",
      include_byok: false,
    })).toEqual({
      scope: "workspace",
      limitUSD: 6,
      remainingUSD: 1.05,
      resetInterval: "daily",
      resetsAt: Date.parse("2026-12-11T00:00:00.000Z"),
    })
  })

  test("a null or unreadable reset is null, and unusable entries are dropped", () => {
    expect(parseBudget({ scope: "key_limit", limit_usd: 5, remaining_usd: 4.44, reset_interval: "hourly", resets_at: "not a date" })).toEqual({
      scope: "key_limit",
      limitUSD: 5,
      remainingUSD: 4.44,
      resetInterval: null,
      resetsAt: null,
    })
    expect(parseBudget({ scope: "workspace", limit_usd: "6", remaining_usd: 1 })).toBeUndefined()
    expect(parseBudget({ limit_usd: 6, remaining_usd: 1 })).toBeUndefined()
    expect(parseBudget("nope")).toBeUndefined()
    expect(parseBudget(undefined)).toBeUndefined()
  })
})

describe("parseKey", () => {
  test("the effective budget is the binding constraint and carries ceiling, reset, and budgets", () => {
    // The shape of a live payload: a workspace daily budget that binds, a
    // workspace weekly one, and the key's own limit, each with figures.
    const payload = {
      data: {
        limit: 5,
        limit_remaining: 4.442052752,
        limit_reset: "daily",
        budgets: [
          { scope: "workspace", budget_id: "b1", guardrail_id: null, limit_usd: 6, spend_usd: 4.954235775, remaining_usd: 1.045764225, reset_interval: "daily", resets_at: "2026-12-11T00:00:00.000Z", include_byok: false },
          { scope: "workspace", budget_id: "b2", guardrail_id: null, limit_usd: 20, spend_usd: 18.665451095, remaining_usd: 1.3345489049999983, reset_interval: "weekly", resets_at: "2026-12-14T00:00:00.000Z", include_byok: false },
          { scope: "key_limit", budget_id: null, guardrail_id: null, limit_usd: 5, spend_usd: 0.557947248, remaining_usd: 4.442052752, reset_interval: "daily", resets_at: "2026-12-11T00:00:00.000Z", include_byok: false },
        ],
        effective_budget: { scope: "workspace", guardrail_id: null, budget_id: "b1", limit_usd: 6, spend_usd: 4.954235775, remaining_usd: 1.045764225, reset_interval: "daily", resets_at: "2026-12-11T00:00:00.000Z", include_byok: false },
      },
    }
    const credits = parseKey(payload)
    expect(credits?.balanceUSD).toBeCloseTo(1.045764225)
    expect(credits?.ceilingUSD).toBe(6)
    expect(credits?.resetsAt).toBe(Date.parse("2026-12-11T00:00:00.000Z"))
    expect(credits?.resetInterval).toBe("daily")
    expect(credits?.budgets).toHaveLength(3)
    expect(credits?.budgets?.[0]).toMatchObject({ scope: "workspace", limitUSD: 6, remainingUSD: 1.045764225, resetInterval: "daily" })
    expect(credits?.budgets?.[2]).toMatchObject({ scope: "key_limit", limitUSD: 5, remainingUSD: 4.442052752 })
  })

  test("an effective budget without a reset instant omits the reset fields", () => {
    const credits = parseKey({ data: { effective_budget: { scope: "workspace", limit_usd: 6, remaining_usd: 1.05, reset_interval: null, resets_at: null } } })
    expect(credits?.balanceUSD).toBe(1.05)
    expect(credits?.ceilingUSD).toBe(6)
    expect(credits?.resetsAt).toBeUndefined()
    expect(credits?.resetInterval).toBeUndefined()
  })

  test("without an effective budget the key limit is the ceiling", () => {
    // `usage` is the key's lifetime total, so `limit − usage` goes negative
    // once the lifetime passes a daily limit; `limit_remaining` stays right.
    expect(parseKey({ data: { limit: 5, usage: 6.16, limit_remaining: 3.79 } })).toEqual({
      balanceUSD: 3.79,
      expiring: [],
      ceilingUSD: 5,
    })
  })

  test("a remaining without a limit names no ceiling", () => {
    expect(parseKey({ data: { limit: null, usage: 2.5, limit_remaining: 1.2 } })).toEqual({ balanceUSD: 1.2, expiring: [] })
  })

  test("no limit_remaining falls back to limit minus usage", () => {
    expect(parseKey({ data: { limit: 5, usage: 2.5 } })).toEqual({ balanceUSD: 2.5, expiring: [], ceilingUSD: 5 })
    expect(parseKey({ data: { limit: 5, usage: null } })).toEqual({ balanceUSD: 5, expiring: [], ceilingUSD: 5 })
    expect(parseKey({ data: { limit: null, usage: 2.5 } })).toBeUndefined()
    expect(parseKey({ data: { usage: 2.5 } })).toBeUndefined()
    expect(parseKey({ data: { limit: "5" } })).toBeUndefined()
  })

  test("invalid budget entries are dropped from the fallback balance too", () => {
    const credits = parseKey({
      data: {
        limit_remaining: 2,
        budgets: [
          { scope: "workspace", limit_usd: "6", remaining_usd: 1 },
          { scope: "key_limit", limit_usd: 5, remaining_usd: 4.44 },
          "nope",
        ],
      },
    })
    expect(credits?.balanceUSD).toBe(2)
    expect(credits?.budgets).toEqual([{ scope: "key_limit", limitUSD: 5, remainingUSD: 4.44, resetInterval: null, resetsAt: null }])
  })

  test("an unparseable or missing payload yields nothing", () => {
    expect(parseKey({})).toBeUndefined()
    expect(parseKey(undefined)).toBeUndefined()
    expect(parseKey({ data: null })).toBeUndefined()
  })
})

describe("openRouterKey", () => {
  test("prefers the environment, then the credential store, then the auth file", () => {
    const data = mkdtempSync(join(tmpdir(), "opencode-auth-"))
    mkdirSync(join(data, "opencode"), { recursive: true })
    const db = new Database(join(data, "opencode", "opencode.db"))
    db.run("CREATE TABLE credential (id text PRIMARY KEY, integration_id text, label text, value text, active integer, time_updated integer)")
    db.run(`INSERT INTO credential VALUES ('cred_1', 'anthropic', 'OAuth', '{"type":"oauth"}', 1, 1)`)
    db.run(`INSERT INTO credential VALUES ('cred_2', 'openrouter', 'OpenRouter', '{"type":"api","key":"sk-or-store"}', 1, 2)`)
    db.close()
    writeFileSync(join(data, "opencode", "auth.json"), JSON.stringify({ openrouter: { type: "api", key: "sk-or-file" } }))
    const savedData = process.env.XDG_DATA_HOME
    const savedKey = process.env.OPENROUTER_API_KEY
    process.env.XDG_DATA_HOME = data
    delete process.env.OPENROUTER_API_KEY
    try {
      expect(openRouterKey()).toBe("sk-or-store")
      process.env.OPENROUTER_API_KEY = "sk-or-env"
      expect(openRouterKey()).toBe("sk-or-env")
      delete process.env.OPENROUTER_API_KEY
      expect(openRouterKey()).toBe("sk-or-store")
    } finally {
      if (savedData === undefined) delete process.env.XDG_DATA_HOME
      else process.env.XDG_DATA_HOME = savedData
      if (savedKey === undefined) delete process.env.OPENROUTER_API_KEY
      else process.env.OPENROUTER_API_KEY = savedKey
    }
  })

  test("falls back to the auth file when no store row exists", () => {
    const data = mkdtempSync(join(tmpdir(), "opencode-auth-"))
    mkdirSync(join(data, "opencode"), { recursive: true })
    writeFileSync(join(data, "opencode", "auth.json"), JSON.stringify({ openrouter: { type: "api", key: "sk-or-file" } }))
    const savedData = process.env.XDG_DATA_HOME
    const savedKey = process.env.OPENROUTER_API_KEY
    process.env.XDG_DATA_HOME = data
    delete process.env.OPENROUTER_API_KEY
    try {
      expect(openRouterKey()).toBe("sk-or-file")
      // An inactive row is not a source.
      const db = new Database(join(data, "opencode", "opencode.db"))
      db.run("CREATE TABLE credential (id text PRIMARY KEY, integration_id text, label text, value text, active integer, time_updated integer)")
      db.run(`INSERT INTO credential VALUES ('cred_1', 'openrouter', 'OpenRouter', '{"type":"api","key":"sk-or-store"}', 0, 2)`)
      db.close()
      expect(openRouterKey()).toBe("sk-or-file")
    } finally {
      if (savedData === undefined) delete process.env.XDG_DATA_HOME
      else process.env.XDG_DATA_HOME = savedData
      if (savedKey === undefined) delete process.env.OPENROUTER_API_KEY
      else process.env.OPENROUTER_API_KEY = savedKey
    }
  })
})

describe("fetchOpenRouterCredit", () => {
  test("reads the balance with the key", async () => {
    const original = globalThis.fetch
    const hits: [string, string][] = []
    try {
      globalThis.fetch = ((url: string, init?: { headers?: Record<string, string> }) => {
        hits.push([url, init?.headers?.Authorization ?? ""])
        return Promise.resolve(new Response(JSON.stringify({ data: { total_credits: 10, total_usage: 2 } }), { status: 200 }))
      }) as unknown as typeof fetch
      const value = await fetchOpenRouterCredit("sk-or-env")
      expect(value?.balanceUSD).toBe(8)
      expect(value?.expiring).toEqual([])
      expect(hits).toEqual([["https://openrouter.ai/api/v1/credits", "Bearer sk-or-env"]])
    } finally {
      globalThis.fetch = original
    }
  })

  test("a key that may not read account credits falls back to its own limit", async () => {
    const original = globalThis.fetch
    const hits: string[] = []
    try {
      globalThis.fetch = ((url: string) => {
        hits.push(String(url))
        const body = hits.length === 1 ? "no" : JSON.stringify({ data: { usage: 2.5, limit: 5 } })
        return Promise.resolve(new Response(body, { status: hits.length === 1 ? 403 : 200 }))
      }) as unknown as typeof fetch
      const value = await fetchOpenRouterCredit("sk-or-env")
      expect(value?.balanceUSD).toBeCloseTo(2.5)
      expect(hits).toEqual(["https://openrouter.ai/api/v1/credits", "https://openrouter.ai/api/v1/key"])
    } finally {
      globalThis.fetch = original
    }
  })

  test("a key without a limit leaves no balance", async () => {
    const original = globalThis.fetch
    try {
      globalThis.fetch = ((url: string) => {
        const body = String(url).endsWith("/credits") ? "no" : JSON.stringify({ data: { usage: 2.5, limit: null } })
        return Promise.resolve(new Response(body, { status: String(url).endsWith("/credits") ? 403 : 200 }))
      }) as unknown as typeof fetch
      expect(await fetchOpenRouterCredit("sk-or-env")).toBeUndefined()
    } finally {
      globalThis.fetch = original
    }
  })

  test("both refusals leave no balance", async () => {
    const original = globalThis.fetch
    try {
      globalThis.fetch = (() => Promise.resolve(new Response("no", { status: 403 }))) as unknown as typeof fetch
      expect(await fetchOpenRouterCredit("sk-or-env")).toBeUndefined()
    } finally {
      globalThis.fetch = original
    }
  })
})
