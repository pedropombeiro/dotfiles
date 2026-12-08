/** @jsxImportSource @opentui/solid */
import { expect, test } from "bun:test"
import { createSignal } from "solid-js"
import { RGBA } from "@opentui/core"
import { testRender } from "@opentui/solid"
import type { Context, SlotClaim } from "@opencode/plugin/tui/context"
import plugin from "./tui"

test("the sidebar lists the balances and a click opens the billing page", async () => {
  const savedOpenRouter = process.env.OPENROUTER_API_KEY
  const savedExa = process.env.EXA_SERVICE_KEY
  const spawn = Bun.spawn
  const original = globalThis.fetch
  const spawns: string[][] = []
  const toasts: { title?: string; message: string }[] = []
  process.env.OPENROUTER_API_KEY = "sk-or-test"
  process.env.EXA_SERVICE_KEY = "svc-test"
  Bun.spawn = ((cmd: string[]) => { spawns.push(cmd.map(String)); return undefined as never }) as typeof Bun.spawn
  globalThis.fetch = (async (input: string | Request) => {
    const url = String(typeof input === "string" ? input : input.url)
    if (url.includes("openrouter.ai")) return new Response(JSON.stringify({ data: { total_credits: 10, total_usage: 2 } }), { status: 200 })
    if (url.includes("admin-api.exa.ai")) return new Response(JSON.stringify({ credits_usd: 4.12 }), { status: 200 })
    return new Response("{}", { status: 404 })
  }) as unknown as typeof fetch
  const claims: SlotClaim[] = []
  const color = RGBA.fromInts(200, 200, 200)
  const context = {
    options: { footer: ["openrouter"] },
    theme: { text: { base: color, muted: color, feedback: { warning: { base: color }, error: { base: color } } } },
    ui: {
      slot: (claim: SlotClaim) => { claims.push(claim); return () => {} },
      toast: { show: (input: { title?: string; message: string }) => toasts.push(input) },
      model: { current: () => ({ providerID: "openrouter", modelID: "z-ai/glm-5.3-flash" }) },
    },
  } as unknown as Context
  const cleanup = plugin.setup(context) as () => void
  const side = claims.find((claim) => claim.append === "sidebar.content")!
  const footer = claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
    <box flexDirection="row" height={1} width={70}>
      {footer.render({} as never)}
    </box>
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(50)
    await app.renderOnce()
    await app.renderOnce()
    const frame = app.captureCharFrame()
    expect(frame).toContain("Exa $4.12 left")
    expect(frame).toContain("OpenRouter $8.00 left")
    // The footer segment carries no provider label: the sidebar line keeps
    // its name, so the full text appears once and the bare balance twice.
    expect(frame.split("OpenRouter $8.00 left").length - 1).toBe(1)
    expect(frame.split("$8.00 left").length - 1).toBe(2)
    // Clicking a balance hands its billing URL to the platform opener.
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
    globalThis.fetch = original
    if (savedOpenRouter === undefined) delete process.env.OPENROUTER_API_KEY
    else process.env.OPENROUTER_API_KEY = savedOpenRouter
    if (savedExa === undefined) delete process.env.EXA_SERVICE_KEY
    else process.env.EXA_SERVICE_KEY = savedExa
  }
})

test("the footer segment follows the model the session spends on", async () => {
  const savedOpenRouter = process.env.OPENROUTER_API_KEY
  process.env.OPENROUTER_API_KEY = "sk-or-test"
  const original = globalThis.fetch
  globalThis.fetch = (async (input: string | Request) => {
    if (String(typeof input === "string" ? input : input.url).includes("openrouter.ai")) {
      return new Response(JSON.stringify({ data: { total_credits: 10, total_usage: 2 } }), { status: 200 })
    }
    return new Response("{}", { status: 404 })
  }) as unknown as typeof fetch
  const claims: SlotClaim[] = []
  const color = RGBA.fromInts(200, 200, 200)
  const [providerID, setProviderID] = createSignal("anthropic")
  const context = {
    options: { footer: ["openrouter"] },
    theme: { text: { base: color, muted: color, feedback: { warning: { base: color }, error: { base: color } } } },
    ui: {
      slot: (claim: SlotClaim) => { claims.push(claim); return () => {} },
      model: { current: () => ({ providerID: providerID(), modelID: "x/y" }) },
    },
  } as unknown as Context
  const cleanup = plugin.setup(context) as () => void
  const footer = claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box flexDirection="row" height={1} width={40}>
    {footer.render({} as never)}
  </box>, { width: 40, height: 3 })
  try {
    await app.renderOnce()
    await Bun.sleep(50)
    await app.renderOnce()
    await app.renderOnce()
    // An Anthropic model spends nothing on OpenRouter, so the segment is out.
    expect(app.captureCharFrame()).not.toContain("$8.00 left")
    setProviderID("openrouter")
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).toContain("$8.00 left")
    expect(app.captureCharFrame()).not.toContain("OpenRouter $8.00 left")
    setProviderID("anthropic")
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).not.toContain("$8.00 left")
  } finally {
    cleanup()
    app.renderer.destroy()
    globalThis.fetch = original
    if (savedOpenRouter === undefined) delete process.env.OPENROUTER_API_KEY
    else process.env.OPENROUTER_API_KEY = savedOpenRouter
  }
})

test("a balance that stops refreshing turns stale", async () => {
  const savedOpenRouter = process.env.OPENROUTER_API_KEY
  const savedExa = process.env.EXA_SERVICE_KEY
  process.env.OPENROUTER_API_KEY = "sk-or-test"
  delete process.env.EXA_SERVICE_KEY
  const original = globalThis.fetch
  const realSetInterval = globalThis.setInterval
  const realDateNow = Date.now
  let openRouterCalls = 0
  let fakeNow = 1_000_000
  let poll: (() => void) | undefined
  globalThis.fetch = (async (input: string | Request) => {
    const url = String(typeof input === "string" ? input : input.url)
    if (url.includes("openrouter.ai")) {
      openRouterCalls += 1
      if (openRouterCalls === 1) return new Response(JSON.stringify({ data: { total_credits: 10, total_usage: 2 } }), { status: 200 })
      return new Response("{}", { status: 403 })
    }
    return new Response("{}", { status: 404 })
  }) as unknown as typeof fetch
  // The plugin polls on its own interval, which no test can wait out, so the
  // test captures the interval callback and fires it by hand.
  globalThis.setInterval = ((fn: () => void) => { poll = fn; return 0 as never }) as unknown as typeof setInterval
  Date.now = () => fakeNow
  const claims: SlotClaim[] = []
  const color = RGBA.fromInts(200, 200, 200)
  const context = {
    options: { footer: ["openrouter"] },
    theme: { text: { base: color, muted: color, feedback: { warning: { base: color }, error: { base: color } } } },
    ui: {
      slot: (claim: SlotClaim) => { claims.push(claim); return () => {} },
      model: { current: () => ({ providerID: "openrouter", modelID: "z-ai/glm-5.3-flash" }) },
    },
  } as unknown as Context
  const cleanup = plugin.setup(context) as () => void
  const side = claims.find((claim) => claim.append === "sidebar.content")!
  const footer = claims.find((claim) => claim.append === "prompt.footer.status")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
    <box flexDirection="row" height={1} width={70}>
      {footer.render({} as never)}
    </box>
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(50)
    await app.renderOnce()
    await app.renderOnce()
    expect(app.captureCharFrame()).toContain("$8.00 left")
    expect(app.captureCharFrame()).not.toContain("stale")
    // Three missed polls later the balance no longer comes from the
    // provider's answer, so the sidebar line and the footer segment mark it.
    // The default interval is five minutes, so the horizon is fifteen.
    fakeNow += 20 * 60_000
    poll!()
    await Bun.sleep(50)
    await app.renderOnce()
    await app.renderOnce()
    const frame = app.captureCharFrame()
    expect(frame).toContain("stale")
    expect(frame).toContain("$8.00 left · stale")
  } finally {
    cleanup()
    app.renderer.destroy()
    globalThis.fetch = original
    globalThis.setInterval = realSetInterval
    Date.now = realDateNow
    if (savedOpenRouter === undefined) delete process.env.OPENROUTER_API_KEY
    else process.env.OPENROUTER_API_KEY = savedOpenRouter
    if (savedExa === undefined) delete process.env.EXA_SERVICE_KEY
    else process.env.EXA_SERVICE_KEY = savedExa
  }
})

test("a provider without a key stays out of the way", async () => {
  const savedExa = process.env.EXA_SERVICE_KEY
  delete process.env.EXA_SERVICE_KEY
  const original = globalThis.fetch
  let exaCalls = 0
  globalThis.fetch = (async (input: string | Request) => {
    if (String(typeof input === "string" ? input : input.url).includes("admin-api.exa.ai")) exaCalls += 1
    return new Response("{}", { status: 404 })
  }) as unknown as typeof fetch
  const claims: SlotClaim[] = []
  const color = RGBA.fromInts(200, 200, 200)
  const context = {
    options: { sidebar: [], footer: [] },
    theme: { text: { base: color, muted: color, feedback: { warning: { base: color }, error: { base: color } } } },
    ui: { slot: (claim: SlotClaim) => { claims.push(claim); return () => {} } },
  } as unknown as Context
  const cleanup = plugin.setup(context) as () => void
  const side = claims.find((claim) => claim.append === "sidebar.content")!
  const app = await testRender(() => <box>
    {side.render({} as never)}
  </box>, { width: 70, height: 15 })
  try {
    await app.renderOnce()
    await Bun.sleep(50)
    await app.renderOnce()
    expect(app.captureCharFrame()).not.toContain("Exa")
    expect(exaCalls).toBe(0)
  } finally {
    cleanup()
    app.renderer.destroy()
    globalThis.fetch = original
    if (savedExa === undefined) delete process.env.EXA_SERVICE_KEY
    else process.env.EXA_SERVICE_KEY = savedExa
  }
})
