import { describe, expect, test } from "bun:test"
import { creditsText, DEFAULT_WARN_BELOW, isStale, openURL, providerList, tone } from "./credits"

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
