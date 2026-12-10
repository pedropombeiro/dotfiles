import type { CreditsSnapshot, Provider, ProviderState } from "./credits"
import { exa } from "./exa"
import { openrouter } from "./openrouter"

export const PROVIDERS: readonly Provider[] = [openrouter, exa]

export interface MonitorOptions {
  intervalMs: number
  providers?: readonly Provider[]
  now?: () => number
}

export interface Monitor {
  snapshot(): CreditsSnapshot
  refresh(): Promise<CreditsSnapshot>
  subscribe(listener: (snapshot: CreditsSnapshot) => void): () => void
  dispose(): void
}

export function createMonitor(options: MonitorOptions): Monitor {
  const providers = options.providers ?? PROVIDERS
  const now = options.now ?? Date.now
  const listeners = new Set<(snapshot: CreditsSnapshot) => void>()
  const state: Record<string, ProviderState> = {}
  const inFlight = new Map<string, Promise<void>>()
  const controller = new AbortController()
  let disposed = false

  function currentSnapshot(): CreditsSnapshot {
    const copy: Record<string, ProviderState> = {}
    for (const [id, item] of Object.entries(state)) {
      copy[id] = {
        ...(item.credits
          ? {
              credits: {
                balanceUSD: item.credits.balanceUSD,
                expiring: [...item.credits.expiring],
                ...(item.credits.ceilingUSD !== undefined ? { ceilingUSD: item.credits.ceilingUSD } : {}),
                ...(item.credits.resetsAt !== undefined ? { resetsAt: item.credits.resetsAt } : {}),
                ...(item.credits.resetInterval !== undefined ? { resetInterval: item.credits.resetInterval } : {}),
                ...(item.credits.budgets ? { budgets: item.credits.budgets.map((budget) => ({ ...budget })) } : {}),
              },
            }
          : {}),
        ...(item.failed !== undefined ? { failed: item.failed } : {}),
        ...(item.lastGoodAt !== undefined ? { lastGoodAt: item.lastGoodAt } : {}),
      }
    }
    return { intervalMs: options.intervalMs, providers: copy }
  }

  function publish(): CreditsSnapshot {
    const next = currentSnapshot()
    for (const listener of listeners) {
      try {
        listener(next)
      } catch {
        continue
      }
    }
    return next
  }

  // A provider without a key stays quiet: it renders nothing and does no
  // requests. A failed fetch keeps the last good value, because balances
  // lag recent usage anyway, and marks it stale once no poll has refreshed
  // it for three intervals. Only a first load that fails shows a placeholder.
  function pollOne(target: Provider): Promise<void> {
    if (disposed) return Promise.resolve()
    const existing = inFlight.get(target.id)
    if (existing) return existing

    const key = target.getKey()
    if (!key) return Promise.resolve()

    const run = (async () => {
      try {
        const value = await target.fetch(key, controller.signal)
        if (disposed) return
        if (value) {
          state[target.id] = { credits: value, failed: false, lastGoodAt: now() }
          publish()
        } else if (!state[target.id]?.credits) {
          state[target.id] = { failed: true }
          publish()
        }
      } finally {
        inFlight.delete(target.id)
      }
    })()

    inFlight.set(target.id, run)
    return run
  }

  async function refresh(): Promise<CreditsSnapshot> {
    if (disposed) return currentSnapshot()
    await Promise.all(providers.map((target) => pollOne(target)))
    return currentSnapshot()
  }

  void refresh()
  const timer = setInterval(() => void refresh(), options.intervalMs)
  timer.unref?.()

  return {
    snapshot: currentSnapshot,
    refresh,
    subscribe(listener) {
      listeners.add(listener)
      return () => listeners.delete(listener)
    },
    dispose() {
      disposed = true
      controller.abort()
      clearInterval(timer)
      listeners.clear()
    },
  }
}

interface SharedEntry {
  monitor: Monitor
  refs: number
}

const SHARED_KEY = Symbol.for("pedropombeiro.provider-credits.monitors")

function registry(): Map<string, SharedEntry> {
  const store = globalThis as unknown as Record<symbol, Map<string, SharedEntry> | undefined>
  return (store[SHARED_KEY] ??= new Map())
}

export function acquireMonitor(options: MonitorOptions): {
  monitor: Monitor
  release: () => void
} {
  const key = String(options.intervalMs)
  const monitors = registry()
  let entry = monitors.get(key)
  if (!entry) {
    entry = { monitor: createMonitor(options), refs: 0 }
    monitors.set(key, entry)
  }
  entry.refs += 1
  const acquired = entry
  let released = false
  return {
    monitor: acquired.monitor,
    release() {
      if (released) return
      released = true
      acquired.refs -= 1
      if (acquired.refs > 0) return
      acquired.monitor.dispose()
      if (monitors.get(key) === acquired) monitors.delete(key)
    },
  }
}
