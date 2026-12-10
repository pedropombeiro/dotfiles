/** @jsxImportSource @opentui/solid */
import { expect, test } from "bun:test"
import { createSignal } from "solid-js"
import { RGBA } from "@opentui/core"
import { testRender } from "@opentui/solid"
import type { Context, SlotClaim } from "@opencode/plugin/tui/context"
import type { CreditsSnapshot } from "./src/credits"
import plugin from "./tui"

function createRpcContext(options: {
  pluginOptions?: Record<string, unknown>
  initialSnapshot: CreditsSnapshot
  modelProviderID?: () => string
}) {
  const claims: SlotClaim[] = []
  const toasts: { title?: string; message: string }[] = []
  const listeners = new Set<(event: { data: CreditsSnapshot }) => void>()
  let currentSnapshot = options.initialSnapshot
  const color = RGBA.fromInts(200, 200, 200)

  const context = {
    location: "/test",
    options: options.pluginOptions,
    theme: { text: { base: color, muted: color, feedback: { warning: { base: color }, error: { base: color } } } },
    data: {
      location: { default: () => "/test" },
      on: () => () => {},
    },
    client: {
      rpc: () => ({
        snapshot: async () => currentSnapshot,
        refresh: async () => currentSnapshot,
        events: {
          on: (_name: string, fn: (event: { data: CreditsSnapshot }) => void) => {
            listeners.add(fn)
            return () => listeners.delete(fn)
          },
        },
      }),
    },
    ui: {
      slot: (claim: SlotClaim) => { claims.push(claim); return () => {} },
      toast: { show: (input: { title?: string; message: string }) => toasts.push(input) },
      model: {
        current: () => ({
          providerID: options.modelProviderID ? options.modelProviderID() : "openrouter",
          modelID: "z-ai/glm-5.3-flash",
        }),
      },
    },
  } as unknown as Context

  return {
    context,
    claims,
    toasts,
    push(next: CreditsSnapshot) {
      currentSnapshot = next
      for (const listener of listeners) listener({ data: next })
    },
  }
}

test("the sidebar lists the balances and a click opens the billing page", async () => {
  const spawn = Bun.spawn
  const spawns: string[][] = []
  Bun.spawn = ((cmd: string[]) => { spawns.push(cmd.map(String)); return undefined as never }) as typeof Bun.spawn
  const now = Date.now()
  const harness = createRpcContext({
    pluginOptions: { footer: ["openrouter"] },
    initialSnapshot: {
      intervalMs: 300_000,
      providers: {
        openrouter: { credits: { balanceUSD: 8, expiring: [], ceilingUSD: 10 }, failed: false, lastGoodAt: now },
        exa: { credits: { balanceUSD: 4.12, expiring: [] }, failed: false, lastGoodAt: now },
      },
    },
  })
  const cleanup = plugin.setup(harness.context) as () => void
  const side = harness.claims.find((claim) => claim.append === "sidebar.content")!
  const footer = harness.claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
    <box flexDirection="row" height={1} width={70}>
      {footer.render({} as never)}
    </box>
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(20)
    await app.renderOnce()
    await app.renderOnce()
    const frame = app.captureCharFrame()
    expect(frame).toContain("Exa $4.12 left")
    expect(frame).toContain("OpenRouter $8.00 of $10.00 left")
    expect(frame.split("OpenRouter $8.00 of $10.00 left").length - 1).toBe(1)
    expect(frame.split("$8.00 of $10.00 left").length - 1).toBe(2)
    const line = frame.split("\n").findIndex((item) => item.includes("Exa $4.12"))
    const column = frame.split("\n")[line]!.indexOf("Exa")
    await app.mockMouse.click(column + 1, line)
    await Bun.sleep(10)
    const opener = process.platform === "darwin" ? "open" : "xdg-open"
    expect(spawns).toEqual([[opener, "https://dashboard.exa.ai/billing"]])
  } finally {
    cleanup()
    app.renderer.destroy()
    Bun.spawn = spawn
  }
})

test("the footer segment follows the model the session spends on", async () => {
  const now = Date.now()
  const [providerID, setProviderID] = createSignal("anthropic")
  const harness = createRpcContext({
    pluginOptions: { footer: ["openrouter"] },
    modelProviderID: providerID,
    initialSnapshot: {
      intervalMs: 300_000,
      providers: {
        openrouter: { credits: { balanceUSD: 8, expiring: [], ceilingUSD: 10 }, failed: false, lastGoodAt: now },
      },
    },
  })
  const cleanup = plugin.setup(harness.context) as () => void
  const footer = harness.claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box flexDirection="row" height={1} width={40}>
    {footer.render({} as never)}
  </box>, { width: 40, height: 3 })
  try {
    await app.renderOnce()
    await Bun.sleep(20)
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).not.toContain("$8.00 of $10.00 left")
    setProviderID("openrouter")
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).toContain("$8.00 of $10.00 left")
    expect(app.captureCharFrame()).not.toContain("OpenRouter $8.00 of $10.00 left")
    setProviderID("anthropic")
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).not.toContain("$8.00 of $10.00 left")
  } finally {
    cleanup()
    app.renderer.destroy()
  }
})

test("a balance that stops refreshing turns stale", async () => {
  const realSetInterval = globalThis.setInterval
  const realDateNow = Date.now
  let fakeNow = 1_000_000
  let tick: (() => void) | undefined
  globalThis.setInterval = ((fn: () => void) => { tick = fn; return 0 as never }) as unknown as typeof setInterval
  Date.now = () => fakeNow
  const harness = createRpcContext({
    pluginOptions: { footer: ["openrouter"] },
    initialSnapshot: {
      intervalMs: 300_000,
      providers: {
        openrouter: { credits: { balanceUSD: 8, expiring: [] }, failed: false, lastGoodAt: fakeNow },
      },
    },
  })
  const cleanup = plugin.setup(harness.context) as () => void
  const side = harness.claims.find((claim) => claim.append === "sidebar.content")!
  const footer = harness.claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
    <box flexDirection="row" height={1} width={70}>
      {footer.render({} as never)}
    </box>
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(20)
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).toContain("$8.00 left")
    expect(app.captureCharFrame()).not.toContain("stale")
    fakeNow += 20 * 60_000
    tick!()
    await Bun.sleep(20)
    await app.renderOnce()
    await app.renderOnce()
    const frame = app.captureCharFrame()
    expect(frame).toContain("stale")
    expect(frame).toContain("$8.00 left · stale")
  } finally {
    cleanup()
    app.renderer.destroy()
    globalThis.setInterval = realSetInterval
    Date.now = realDateNow
  }
})

test("a provider without a key stays out of the way", async () => {
  const harness = createRpcContext({
    pluginOptions: { sidebar: ["*"], footer: [] },
    initialSnapshot: { intervalMs: 300_000, providers: {} },
  })
  const cleanup = plugin.setup(harness.context) as () => void
  const side = harness.claims.find((claim) => claim.append === "sidebar.content")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(20)
    await app.renderOnce()
    expect(app.captureCharFrame()).not.toContain("Exa")
    expect(app.captureCharFrame()).not.toContain("OpenRouter")
  } finally {
    cleanup()
    app.renderer.destroy()
  }
})
