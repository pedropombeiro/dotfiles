import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"
import * as gui from "@opencode/plugin/gui"
import * as solid from "solid-js"
import type { CreditsSnapshot } from "./src/credits"

function flush() {
  return new Promise((resolve) => setTimeout(resolve, 0))
}

const bundlePath = process.argv[2]
assert.ok(bundlePath, "Expected bundle path as argv[2]")

const openedUrls: string[] = []
const toasts: { title?: string; description?: string; variant?: string }[] = []
const registrations = new Map<unknown, unknown>()
const listeners = new Set<(event: { data: CreditsSnapshot }) => void>()
const intervals = new Set<() => void>()

let currentSnapshot: CreditsSnapshot = { intervalMs: 300_000, providers: {} }
let refreshCalls = 0

const exports: { default?: gui.Plugin.Definition } = {}
const modules: Record<string, unknown> = {
  "@opencode/plugin/gui": gui,
  "solid-js": solid,
}

runInNewContext(readFileSync(bundlePath, "utf8"), {
  exports,
  module: { exports },
  require(id: string) {
    if (id in modules) return modules[id]
    throw new Error(`Unexpected module request: ${id}`)
  },
  setInterval(fn: () => void) {
    intervals.add(fn)
    return fn
  },
  clearInterval(handle: () => void) {
    intervals.delete(handle)
  },
})

let disposeRoot = () => {}
const stop = solid.createRoot((cleanup) => {
  disposeRoot = cleanup
  return exports.default!.setup!({
    id: "pedropombeiro.provider-credits",
    options: { footer: ["openrouter"], warnBelow: 5 },
    add(registry: unknown, item: unknown) {
      registrations.set(registry, item)
    },
    client: {
      rpc: () => ({
        snapshot: async () => currentSnapshot,
        refresh: async () => {
          refreshCalls += 1
          return currentSnapshot
        },
        events: {
          on: (_name: string, fn: (event: { data: CreditsSnapshot }) => void) => {
            listeners.add(fn)
            return () => listeners.delete(fn)
          },
        },
      }),
    },
    system: {
      openExternal: (url: string) => {
        openedUrls.push(url)
      },
    },
    toast: {
      show: (toast: { title?: string; description?: string; variant?: string }) => {
        toasts.push(toast)
      },
    },
  } as unknown as Parameters<NonNullable<gui.Plugin.Definition["setup"]>>[0])
})

const pill = registrations.get(gui.ComposerPill) as gui.ComposerPill
const command = registrations.get(gui.Command) as () => gui.Command

// The pill's model gate reads the routed session's composer, so the fixture
// stubs a screen whose model the test switches.
let composerModel: { providerID: string; modelID: string } | undefined = { providerID: "openrouter", modelID: "z-ai/glm-5.3-flash" }
const screen = { composer: { model: () => composerModel } }
const showPill = () => pill.show({ session: {} as never, screen } as never)

await flush()
assert.equal(showPill(), undefined, "Pill must stay hidden when no provider has a key")

const now = Date.now()
currentSnapshot = {
  intervalMs: 300_000,
  providers: {
    openrouter: {
      credits: {
        balanceUSD: 1.08,
        expiring: [],
        ceilingUSD: 6,
        resetsAt: now + 3 * 60 * 60_000,
        resetInterval: "daily",
        budgets: [
          { scope: "workspace", limitUSD: 6, remainingUSD: 1.08, resetInterval: "daily", resetsAt: now + 3 * 60 * 60_000 },
          { scope: "key_limit", limitUSD: 5, remainingUSD: 4.5, resetInterval: "daily", resetsAt: now + 3 * 60 * 60_000 },
        ],
      },
      failed: false,
      lastGoodAt: now,
    },
  },
}
for (const listener of listeners) listener({ data: currentSnapshot })

const singleView = showPill()
assert.ok(singleView)
assert.equal(singleView.label, "OpenRouter $1.08 of $6.00 left")
assert.equal(singleView.tone, "warning")
assert.equal(singleView.rows?.length, 4)
assert.match(singleView.rows?.[0]?.detail ?? "", /^resets \d{2}:\d{2} · just now$/)
assert.equal(singleView.rows?.[1]?.label, "Daily")
assert.equal(singleView.rows?.[1]?.detail, "$1.08 of $6.00")
assert.equal(singleView.rows?.[1]?.icon, undefined)
assert.equal(singleView.rows?.[1]?.run, undefined)
assert.equal(singleView.rows?.[2]?.label, "Key cap")
assert.equal(singleView.rows?.[2]?.detail, "$4.50 of $5.00")
assert.equal(singleView.rows?.[2]?.run, undefined)

singleView.rows?.[0]?.run?.()
assert.deepEqual(openedUrls, ["https://openrouter.ai/credits"])

// A session on another provider hides the model-scoped balance; the snapshot
// has no Exa data, so the pill hides entirely.
composerModel = { providerID: "splash", modelID: "qwen4-35b-a3b" }
assert.equal(showPill(), undefined, "Pill must hide the model-scoped provider when the session runs on another model")
composerModel = { providerID: "openrouter", modelID: "z-ai/glm-5.3-flash" }

// Push a live update with Exa at $0 (danger) + expiring credit.
currentSnapshot = {
  intervalMs: 300_000,
  providers: {
    openrouter: { credits: { balanceUSD: 12.5, expiring: [] }, failed: false, lastGoodAt: now },
    exa: {
      credits: { balanceUSD: 0, expiring: [{ amountUSD: 20, expiresAt: now + 5 * 86_400_000 }] },
      failed: false,
      lastGoodAt: now,
    },
  },
}
for (const listener of listeners) listener({ data: currentSnapshot })

// On another provider, only flat billing shows: Exa at $0 with its near
// expiry, plus the refresh row.
composerModel = { providerID: "splash", modelID: "qwen4-35b-a3b" }
const localView = showPill()
assert.ok(localView)
assert.equal(localView.label, "Exa $0.00 left")
assert.equal(localView.tone, "danger")
assert.equal(localView.rows?.length, 2)
assert.equal(localView.rows?.[0]?.label, "Exa")
assert.equal(localView.rows?.[0]?.tone, "danger")
assert.match(localView.rows?.[0]?.detail ?? "", /^\$20\.00 expires .* · just now$/)

// An unknown model, while the catalog loads, behaves the same.
composerModel = undefined
assert.equal(showPill()?.label, "Exa $0.00 left")

// Back on OpenRouter, the metered provider shows again.
composerModel = { providerID: "openrouter", modelID: "z-ai/glm-5.3-flash" }
const multiView = showPill()
assert.ok(multiView)
assert.equal(multiView.label, "OpenRouter $12.50 · Exa $0.00")
assert.equal(multiView.tone, "danger")
assert.equal(multiView.rows?.length, 3)
assert.equal(multiView.rows?.[1]?.tone, "danger")
assert.match(multiView.rows?.[1]?.detail ?? "", /^\$20\.00 expires .* · just now$/)

multiView.rows?.[1]?.run?.()
assert.deepEqual(openedUrls, ["https://openrouter.ai/credits", "https://dashboard.exa.ai/billing"])

// Refresh menu row triggers RPC refresh silently.
multiView.rows?.[2]?.run?.()
await flush()
assert.equal(refreshCalls, 1)
assert.equal(toasts.length, 0)

// /credits command refreshes via RPC and shows a summary toast.
assert.equal(command().slash?.name, "credits")
await command().run()
assert.equal(refreshCalls, 2)
assert.equal(toasts.length, 1)
assert.equal(toasts[0]?.title, "Provider credits")
assert.match(toasts[0]?.description ?? "", /OpenRouter \$12\.50 left · Exa \$0\.00 left · \$20\.00 expires /)

if (stop) await stop()
disposeRoot()
assert.equal(listeners.size, 0, "Unloading must remove RPC event listeners")
assert.equal(intervals.size, 0, "Unloading must stop the refresh clock")
