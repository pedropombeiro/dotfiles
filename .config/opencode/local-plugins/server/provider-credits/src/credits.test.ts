import { describe, expect, test } from "bun:test"
import {
  buildPillPresentation,
  creditsText,
  creditsWithCeilingText,
  DEFAULT_INTERVAL_MINUTES,
  DEFAULT_WARN_BELOW,
  fetchedAgoText,
  formatRefreshToast,
  intervalMsFromOptions,
  isStale,
  providerList,
  resetText,
  tone,
  visibleForSession,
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

describe("creditsWithCeilingText", () => {
  test("joins the balance with its ceiling and omits a missing one", () => {
    expect(creditsWithCeilingText(1.045764225, 6)).toBe("$1.05 of $6.00")
    expect(creditsWithCeilingText(-0.5, 6)).toBe("-$0.50 of $6.00")
    expect(creditsWithCeilingText(1.08)).toBe("$1.08")
    expect(creditsWithCeilingText(1.08, undefined)).toBe("$1.08")
    expect(creditsWithCeilingText(5, 0)).toBe("$5.00")
    expect(creditsWithCeilingText(5, Number.NaN)).toBe("$5.00")
  })
})

describe("resetText", () => {
  const now = new Date(2026, 0, 20, 12).getTime()

  test("names the time inside a day and the date beyond it", () => {
    expect(resetText(new Date(2026, 0, 21, 1).getTime(), now)).toBe("resets 01:00")
    expect(resetText(new Date(2026, 0, 20, 13, 5).getTime(), now)).toBe("resets 13:05")
    expect(resetText(new Date(2026, 0, 22, 1).getTime(), now)).toBe("resets 22 Jan 01:00")
  })
})

describe("fetchedAgoText", () => {
  const now = 1_000_000

  test("grows from just now through minutes, hours, and days", () => {
    expect(fetchedAgoText(undefined, now)).toBeUndefined()
    expect(fetchedAgoText(now, now)).toBe("just now")
    expect(fetchedAgoText(now - 59_000, now)).toBe("just now")
    expect(fetchedAgoText(now - 60_000, now)).toBe("1m ago")
    expect(fetchedAgoText(now - 90 * 60_000, now)).toBe("1h ago")
    expect(fetchedAgoText(now - 23 * 60 * 60_000, now)).toBe("23h ago")
    expect(fetchedAgoText(now - 24 * 60 * 60_000, now)).toBe("1d ago")
    expect(fetchedAgoText(now + 30_000, now)).toBe("just now")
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

describe("visibleForSession", () => {
  const all = ["openrouter", "exa"]

  test("keeps flat billing regardless of the session's model", () => {
    expect(visibleForSession(all, "openrouter")).toEqual(["openrouter", "exa"])
    expect(visibleForSession(all, "splash")).toEqual(["exa"])
    expect(visibleForSession(all, undefined)).toEqual(["exa"])
  })

  test("keeps a model-scoped provider only while the session's model runs on it", () => {
    expect(visibleForSession(["openrouter"], "openrouter")).toEqual(["openrouter"])
    expect(visibleForSession(["openrouter"], "anthropic")).toEqual([])
    expect(visibleForSession(["openrouter"], undefined)).toEqual([])
  })

  test("passes unknown ids through for the caller's own validation", () => {
    expect(visibleForSession(["madeup"], "openrouter")).toEqual(["madeup"])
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
    const snapshot = {
      intervalMs,
      providers: {
        openrouter: {
          credits: { balanceUSD: 1.08, expiring: [] },
          lastGoodAt: now - 20 * 60_000,
        },
      },
    }
    const pill = buildPillPresentation(snapshot, ["openrouter", "exa"], 5, now)
    expect(pill?.label).toBe("OpenRouter $1.08 left · stale")
    expect(pill?.tone).toBe("warning")
    expect(pill?.rows).toEqual([
      {
        id: "openrouter",
        label: "OpenRouter",
        detail: "20m ago",
        billingURL: "https://openrouter.ai/credits",
        tone: "warning",
        unavailable: false,
      },
    ])
    expect(formatRefreshToast(snapshot, ["openrouter", "exa"], now)).toBe("OpenRouter $1.08 left · stale")
  })

  test("the row carries the reset and the data's age, and each budget gets its own row", () => {
    const resetsAt = new Date(2026, 0, 21, 1).getTime()
    const pill = buildPillPresentation(
      {
        intervalMs,
        providers: {
          openrouter: {
            credits: {
              balanceUSD: 1.045764225,
              expiring: [],
              ceilingUSD: 6,
              resetsAt,
              resetInterval: "daily",
              budgets: [
                { scope: "workspace", limitUSD: 6, remainingUSD: 1.045764225, resetInterval: "daily", resetsAt },
                { scope: "workspace", limitUSD: 20, remainingUSD: 1.334548905, resetInterval: "weekly", resetsAt: new Date(2026, 0, 26).getTime() },
                { scope: "key_limit", limitUSD: 5, remainingUSD: 4.442052752, resetInterval: "daily", resetsAt },
              ],
            },
            lastGoodAt: now,
          },
        },
      },
      ["openrouter", "exa"],
      5,
      now,
    )
    expect(pill?.label).toBe("OpenRouter $1.05 of $6.00 left")
    expect(pill?.tone).toBe("warning")
    expect(pill?.rows[0]?.detail).toBe("resets 01:00 · just now")
    expect(pill?.rows[1]).toEqual({
      id: "openrouter-budget-0",
      label: "Daily",
      detail: "$1.05 of $6.00",
      billingURL: "https://openrouter.ai/credits",
      unavailable: false,
      opensBilling: false,
    })
    expect(pill?.rows[2]?.label).toBe("Weekly")
    expect(pill?.rows[2]?.detail).toBe("$1.33 of $20.00")
    expect(pill?.rows[3]?.label).toBe("Key cap")
    expect(pill?.rows[3]?.detail).toBe("$4.44 of $5.00")
  })

  test("a reset beyond a day carries its date", () => {
    const pill = buildPillPresentation(
      {
        intervalMs,
        providers: {
          openrouter: {
            credits: { balanceUSD: 4, expiring: [], ceilingUSD: 6, resetsAt: new Date(2026, 0, 22, 1).getTime(), resetInterval: "daily" },
            lastGoodAt: now,
          },
        },
      },
      ["openrouter"],
      5,
      now,
    )
    expect(pill?.rows[0]?.detail).toBe("resets 22 Jan 01:00 · just now")
  })

  test("a single key-limit budget needs no budgets row", () => {
    const pill = buildPillPresentation(
      {
        intervalMs,
        providers: {
          openrouter: {
            credits: {
              balanceUSD: 4.44,
              expiring: [],
              ceilingUSD: 5,
              budgets: [{ scope: "key_limit", limitUSD: 5, remainingUSD: 4.44, resetInterval: "daily", resetsAt: null }],
            },
            lastGoodAt: now,
          },
        },
      },
      ["openrouter"],
      5,
      now,
    )
    expect(pill?.label).toBe("OpenRouter $4.44 of $5.00 left")
    expect(pill?.rows).toHaveLength(1)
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
    expect(pill?.rows[1]?.detail).toBe("$20.00 expires 1 Feb · just now")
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
