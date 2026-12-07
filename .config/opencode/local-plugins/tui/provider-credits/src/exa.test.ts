import { describe, expect, test } from "bun:test"
import { creditsText, expiringSoon, expiryText } from "./credits"
import { fetchCredits, parseCredits } from "./exa"

describe("parseCredits", () => {
  test("reads the balance and sorts the expiring credits", () => {
    const value = parseCredits({
      credits_usd: 412.37,
      expiring_credits: [
        { amount_usd: 20, expires_at: "2026-12-01T00:00:00Z" },
        { amount_usd: 5, expires_at: "2026-11-01T00:00:00Z" },
        { amount_usd: "3", expires_at: "2026-10-01T00:00:00Z" },
        { amount_usd: 3, expires_at: "not a date" },
      ],
    })
    expect(value?.balanceUSD).toBe(412.37)
    expect(value?.expiring.map((item) => item.amountUSD)).toEqual([5, 20])
  })

  test("keeps a payload without expiring credits", () => {
    expect(parseCredits({ credits_usd: 4.12 })?.expiring).toEqual([])
  })

  test("rejects payloads without a finite balance", () => {
    expect(parseCredits(undefined)).toBeUndefined()
    expect(parseCredits("credits")).toBeUndefined()
    expect(parseCredits({})).toBeUndefined()
    expect(parseCredits({ credits_usd: "412.37" })).toBeUndefined()
    expect(parseCredits({ credits_usd: Number.NaN })).toBeUndefined()
  })
})

describe("expiringSoon", () => {
  const now = Date.UTC(2026, 11, 7, 12)
  const day = 86_400_000

  test("returns the soonest entry inside the horizon", () => {
    const credits = {
      balanceUSD: 10,
      expiring: [
        { amountUSD: 20, expiresAt: now + 10 * day },
        { amountUSD: 40, expiresAt: now + 90 * day },
      ],
    }
    expect(expiringSoon(credits, now)?.amountUSD).toBe(20)
  })

  test("ignores past and distant expiries", () => {
    const credits = {
      balanceUSD: 10,
      expiring: [
        { amountUSD: 20, expiresAt: now - 1 },
        { amountUSD: 40, expiresAt: now + 90 * day },
      ],
    }
    expect(expiringSoon(credits, now)).toBeUndefined()
  })
})

describe("expiryText", () => {
  test("formats the local date", () => {
    const item = { amountUSD: 20, expiresAt: new Date(2026, 1, 1, 12).getTime() }
    expect(expiryText(item)).toBe("$20.00 expires 1 Feb")
  })
})

describe("fetchCredits", () => {
  test("sends the service key and parses the answer", async () => {
    const headers: (Record<string, string> | undefined)[] = []
    const original = globalThis.fetch
    globalThis.fetch = (async (_input, init) => {
      headers.push(init?.headers as Record<string, string> | undefined)
      return new Response(JSON.stringify({ credits_usd: 4.12 }), { status: 200 })
    }) as typeof fetch
    try {
      const value = await fetchCredits("svc_key")
      expect(value?.balanceUSD).toBe(4.12)
      expect(headers[0]?.["x-api-key"]).toBe("svc_key")
    } finally {
      globalThis.fetch = original
    }
  })

  test("returns undefined on a refusal", async () => {
    const original = globalThis.fetch
    globalThis.fetch = (async () => new Response("Unauthorized", { status: 401 })) as typeof fetch
    try {
      expect(await fetchCredits("bad")).toBeUndefined()
    } finally {
      globalThis.fetch = original
    }
  })
})

describe("creditsText re-export", () => {
  test("stays the shared formatter", () => {
    expect(creditsText(2.5)).toBe("$2.50")
  })
})
