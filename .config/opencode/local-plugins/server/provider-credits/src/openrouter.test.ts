import { Database } from "bun:sqlite"
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { describe, expect, test } from "bun:test"
import { fetchOpenRouterCredit, openRouterKey, parseCredit, parseKeyAllowance } from "./openrouter"

describe("parseCredit", () => {
  test("the credit is what the prepaid balance has left", () => {
    expect(parseCredit({ data: { total_credits: 10, total_usage: 8.9156 } })?.balanceUSD).toBeCloseTo(1.0844)
    expect(parseCredit({ data: { total_credits: null, total_usage: null } })).toBeUndefined()
    expect(parseCredit({ data: { total_credits: "10" } })).toBeUndefined()
    expect(parseCredit({})).toBeUndefined()
    expect(parseCredit(undefined)).toBeUndefined()
  })
})

describe("parseKeyAllowance", () => {
  test("the allowance is the API's period-aware remaining", () => {
    // `usage` is the key's lifetime total, so `limit − usage` goes negative
    // once the lifetime passes a daily limit; `limit_remaining` stays right.
    expect(parseKeyAllowance({ data: { limit: 5, usage: 6.16, limit_remaining: 3.79 } })?.balanceUSD).toBeCloseTo(3.79)
  })

  test("the allowance is what the key limit has left", () => {
    expect(parseKeyAllowance({ data: { limit: 5, usage: 2.5 } })?.balanceUSD).toBeCloseTo(2.5)
    expect(parseKeyAllowance({ data: { limit: 5, usage: null } })?.balanceUSD).toBe(5)
    expect(parseKeyAllowance({ data: { limit: null, usage: 2.5 } })).toBeUndefined()
    expect(parseKeyAllowance({ data: { usage: 2.5 } })).toBeUndefined()
    expect(parseKeyAllowance({ data: { limit: "5" } })).toBeUndefined()
    expect(parseKeyAllowance({})).toBeUndefined()
    expect(parseKeyAllowance(undefined)).toBeUndefined()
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
