import { describe, expect, test } from "bun:test"
import {
  buildPillPresentation,
  creditsText,
  DEFAULT_INTERVAL_MINUTES,
  DEFAULT_WARN_BELOW,
  formatRefreshToast,
  intervalMsFromOptions,
  isStale,
  providerList,
  tone,
  warnBelowFromOptions,
  worstPillTone,
} from "./credits"
import { openURL } from "./open-url"

describe("creditsText", () => {
  test("formats dollars with two decimals and a sign", () => {
    expect(creditsText(412.37)).toBe("$412.37")
    expect(creditsText(0)).toBe("$0.00")
    expect(creditsText(-1.25)).toBe("-$1.25")
  })
})

describe("tone", () => {
  test("marks low balances", () => {
    expect(tone(0, DEFAULT_WARN_BELOW)).toBe("error")
    expect(tone(-2, DEFAULT_WARN_BELOW)).toBe("error")
    expect(tone(3, DEFAULT_WARN_BELOW)).toBe("warn")
    expect(tone(10, DEFAULT_WARN_BELOW)).toBe("normal")
  })
})

describe("options helpers", () => {
  test("parses intervalMinutes with a one-minute floor and warnBelow fallback", () => {
    expect(intervalMsFromOptions(undefined)).toBe(DEFAULT_INTERVAL_MINUTES * 60_000)
    expect(intervalMsFromOptions({ intervalMinutes: 0.2 })).toBe(60_000)
    expect(intervalMsFromOptions({ intervalMinutes: 10 })).toBe(600_000)
    expect(warnBelowFromOptions(undefined)).toBe(DEFAULT_WARN_BELOW)
    expect(warnBelowFromOptions({ warnBelow: 12 })).toBe(12)
  })
})

describe("isStale", () => {
  test("marks values older than three poll intervals", () => {
    const interval = 60_000
    expect(isStale(undefined, 3 * interval + 1, interval)).toBe(false)
    expect(isStale(0, interval, interval)).toBe(false)
    expect(isStale(0, 3 * interval, interval)).toBe(false)
    expect(isStale(0, 3 * interval + 1, interval)).toBe(true)
  })
})

describe("providerList", () => {
  const all = ["openrouter", "exa"]

  test("a missing option takes the caller's fallback", () => {
    expect(providerList(undefined, all)).toEqual([])
    expect(providerList(undefined, all, all)).toEqual(all)
    expect(providerList("exa", all, all)).toEqual(all)
  })

  test("`*` stands for every provider", () => {
    expect(providerList(["*"], all)).toEqual(all)
    expect(providerList(["*", "exa"], all)).toEqual(all)
  })

  test("filters unknown ids, orders canonically, and dedupes", () => {
    expect(providerList(["exa", "exa", "madeup", "openrouter"], all)).toEqual(["openrouter", "exa"])
    expect(providerList([], all)).toEqual([])
  })
})

describe("Desktop pill presentation", () => {
  const intervalMs = 5 * 60_000
  const now = new Date(2026, 0, 20, 12).getTime()

  test("returns undefined when no configured provider has data or a failure", () => {
    expect(buildPillPresentation(undefined, ["openrouter", "exa"], 5, now)).toBeUndefined()
    expect(buildPillPresentation({ intervalMs, providers: {} }, ["openrouter", "exa"], 5, now)).toBeUndefined()
  })

  test("formats a single provider with left suffix, warning tone, and stale marker", () => {
    const pill = buildPillPresentation(
      {
        intervalMs,
        providers: {
          openrouter: {
            credits: { balanceUSD: 1.08, expiring: [] },
            lastGoodAt: now - 20 * 60_000,
          },
        },
      },
      ["openrouter", "exa"],
      5,
      now,
    )
    expect(pill?.label).toBe("OpenRouter $1.08 left · stale")
    expect(pill?.tone).toBe("warning")
    expect(pill?.rows).toEqual([
      {
        id: "openrouter",
        label: "OpenRouter",
        detail: "$1.08 left · stale",
        billingURL: "https://openrouter.ai/credits",
        tone: "warning",
        unavailable: false,
      },
    ])
  })

  test("combines multiple providers, keeps worst tone, and includes near expiry", () => {
    const soon = new Date(2026, 1, 1, 12).getTime()
    const snapshot = {
      intervalMs,
      providers: {
        openrouter: {
          credits: { balanceUSD: 0, expiring: [] },
          lastGoodAt: now,
        },
        exa: {
          credits: { balanceUSD: 412.37, expiring: [{ amountUSD: 20, expiresAt: soon }] },
          lastGoodAt: now,
        },
      },
    }
    const pill = buildPillPresentation(snapshot, ["openrouter", "exa"], 5, now)
    expect(pill?.label).toBe("OpenRouter $0.00 · Exa $412.37")
    expect(pill?.tone).toBe("danger")
    expect(pill?.rows[0]?.tone).toBe("danger")
    expect(pill?.rows[1]?.detail).toBe("$412.37 left · $20.00 expires 1 Feb")
    expect(pill?.rows[1]?.tone).toBeUndefined()
    expect(formatRefreshToast(snapshot, ["openrouter", "exa"], now)).toBe(
      "OpenRouter $0.00 left · Exa $412.37 left · $20.00 expires 1 Feb",
    )
  })

  test("shows unavailable providers and handles empty refresh toast", () => {
    const pill = buildPillPresentation(
      {
        intervalMs,
        providers: { exa: { failed: true } },
      },
      ["openrouter", "exa"],
      5,
      now,
    )
    expect(pill?.label).toBe("Exa unavailable")
    expect(pill?.tone).toBeUndefined()
    expect(pill?.rows[0]?.unavailable).toBe(true)
    expect(formatRefreshToast({ intervalMs, providers: {} }, ["openrouter"], now)).toBe(
      "No provider credit keys configured",
    )
    expect(worstPillTone([undefined, "warning", "danger"])).toBe("danger")
    expect(worstPillTone([undefined, "warning"])).toBe("warning")
    expect(worstPillTone([undefined])).toBeUndefined()
  })
})

describe("openURL", () => {
  test("hands the URL to the platform opener", () => {
    const calls: string[][] = []
    const spawn = Bun.spawn
    Bun.spawn = ((cmd: string[]) => { calls.push(cmd.map(String)); return undefined as never }) as typeof Bun.spawn
    try {
      expect(openURL("https://example.com")).toBe(true)
      expect(openURL("https://example.com", () => { throw new Error("refused") })).toBe(false)
      expect(openURL("")).toBe(false)
    } finally {
      Bun.spawn = spawn
    }
    const opener = process.platform === "darwin" ? "open" : "xdg-open"
    expect(calls).toEqual([[opener, "https://example.com"]])
  })
})
