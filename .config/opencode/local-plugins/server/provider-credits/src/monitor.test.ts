import { describe, expect, test } from "bun:test"
import type { Credits, CreditsSnapshot, Provider } from "./credits"
import { acquireMonitor, createMonitor } from "./monitor"

function makeProvider(
  id: string,
  options: {
    key?: () => string | undefined
    fetch?: (key: string, signal?: AbortSignal) => Promise<Credits | undefined>
  } = {},
): Provider {
  return {
    id,
    label: id,
    billingURL: `https://${id}.example/billing`,
    getKey: options.key ?? (() => "test-key"),
    fetch: options.fetch ?? (async () => ({ balanceUSD: 10, expiring: [] })),
  }
}

describe("createMonitor", () => {
  test("polls configured providers, ignores keyless ones, and notifies subscribers", async () => {
    let clock = 1_000
    let keylessFetches = 0
    const seen: CreditsSnapshot[] = []
    const monitor = createMonitor({
      intervalMs: 60_000,
      now: () => clock,
      providers: [
        makeProvider("openrouter", {
          fetch: async () => ({ balanceUSD: 8.5, expiring: [] }),
        }),
        makeProvider("exa", {
          key: () => undefined,
          fetch: async () => {
            keylessFetches += 1
            return { balanceUSD: 4, expiring: [] }
          },
        }),
      ],
    })
    const unsubscribe = monitor.subscribe((snapshot) => seen.push(snapshot))
    try {
      const snap = await monitor.refresh()
      expect(keylessFetches).toBe(0)
      expect(snap.intervalMs).toBe(60_000)
      expect(snap.providers.openrouter).toEqual({
        credits: { balanceUSD: 8.5, expiring: [] },
        failed: false,
        lastGoodAt: 1_000,
      })
      expect(snap.providers.exa).toBeUndefined()
      expect(seen.length).toBeGreaterThanOrEqual(1)
    } finally {
      unsubscribe()
      monitor.dispose()
    }
  })

  test("marks first failure unavailable, then preserves last good balance on later failures", async () => {
    let clock = 1_000
    let calls = 0
    const monitor = createMonitor({
      intervalMs: 60_000,
      now: () => clock,
      providers: [
        makeProvider("openrouter", {
          fetch: async () => {
            calls += 1
            if (calls === 1) return undefined
            if (calls === 2) return { balanceUSD: 7, expiring: [] }
            return undefined
          },
        }),
      ],
    })
    try {
      const first = await monitor.refresh()
      expect(first.providers.openrouter).toEqual({ failed: true })

      clock = 2_000
      const second = await monitor.refresh()
      expect(second.providers.openrouter).toEqual({
        credits: { balanceUSD: 7, expiring: [] },
        failed: false,
        lastGoodAt: 2_000,
      })

      clock = 3_000
      const third = await monitor.refresh()
      expect(third.providers.openrouter).toEqual({
        credits: { balanceUSD: 7, expiring: [] },
        failed: false,
        lastGoodAt: 2_000,
      })
    } finally {
      monitor.dispose()
    }
  })

  test("acquireMonitor shares one instance per interval and disposes on last release", () => {
    const first = acquireMonitor({ intervalMs: 123_456, providers: [] })
    const second = acquireMonitor({ intervalMs: 123_456, providers: [] })
    try {
      expect(first.monitor).toBe(second.monitor)
    } finally {
      first.release()
      first.release()
      second.release()
    }
    const third = acquireMonitor({ intervalMs: 123_456, providers: [] })
    try {
      expect(third.monitor).not.toBe(first.monitor)
    } finally {
      third.release()
    }
  })
})
