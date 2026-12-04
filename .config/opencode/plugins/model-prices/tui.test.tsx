import { expect, mock, test } from "bun:test"
import { mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { createDuoCreditsStore } from "./src/duo-credits"

let effect: (() => void) | undefined
let disposed = false

mock.module("solid-js", () => ({
  createRoot: (fn: (dispose: () => void) => () => void) =>
    fn(() => {
      disposed = true
    }),
  createEffect: (run: () => void) => {
    effect = run
    run()
  },
}))

mock.module("@opencode/plugin/tui", () => ({
  Plugin: {
    define: <T,>(def: T) => def,
  },
}))

const TEST_YAML = `
default:
  agent_llm_request:
    base_multiplier: 0.5
    resource_multipliers:
      claude-opus-5-5:
        - end_date: null
          multiplier: 1.48
      gpt-6.2-astra:
        - end_date: null
          tiers:
            - token_limit: 272_000
              multiplier: 3.0
            - token_limit: null
              multiplier: 5.2
      brand-new-model:
        - end_date: null
          multiplier: 1.0
`

test("shows only Duo credits for gitlab/* models and USD token prices for non-Duo models", async () => {
  const dir = mkdtempSync(join(tmpdir(), "model-prices-tui-"))
  const cachePath = join(dir, "duo-credits.json")
  try {
    let resolveYaml!: (value: string | undefined) => void
    const yamlPromise = new Promise<string | undefined>((resolve) => {
      resolveYaml = resolve
    })

    const { createModelPricesPlugin } = await import("./tui")
    const plugin = createModelPricesPlugin(({ signal } = {}) =>
      createDuoCreditsStore({
        cachePath,
        signal,
        now: () => Date.parse("2026-12-04T12:00:00Z"),
        fetchCustomersDot: () => yamlPromise,
        fetchDocs: async () => undefined,
      }),
    )

    let current: { providerID: string; modelID: string } = {
      providerID: "google-vertex",
      modelID: "gemini-4-neon",
    }
    const toasts: Array<{ title: string; message: string; variant: string; duration: number }> = []
    const models = [
      {
        providerID: "google-vertex",
        modelID: "gemini-4-neon",
        name: "Gemini 4 Neon",
        cost: [{ input: 2, output: 10, cache: { read: 0.1 } }],
      },
      {
        providerID: "gitlab",
        modelID: "duo-chat-opus-5-5",
        name: "Agentic Chat (Claude Opus 5.5)",
        cost: [{ input: 4, output: 20, cache: { read: 0.2, write: 5 } }],
      },
      {
        providerID: "gitlab",
        modelID: "duo-chat-gpt-6-2-astra",
        name: "Agentic Chat (GPT-6.2 Astra)",
        cost: [{ input: 8, output: 40, cache: { read: 0.4, write: 10 } }],
      },
      {
        providerID: "gitlab",
        modelID: "duo-chat-brand-new-model",
        name: "Agentic Chat (Brand New)",
        cost: [{ input: 1, output: 5 }],
      },
    ]

    const cleanup = plugin.setup({
      location: "default",
      ui: {
        model: { current: () => current },
        toast: { show: (toast: (typeof toasts)[number]) => toasts.push(toast) },
      },
      data: {
        location: {
          default: () => "default",
          model: {
            list: () => models,
            sync: async () => {},
          },
        },
      },
    } as never)

    // Initial non-Duo model shows $/1M tokens.
    expect(toasts.at(-1)).toEqual({
      title: "Gemini 4 Neon · $/1M tokens",
      message: "input       $2\noutput      $10\ncache read  $0.1",
      variant: "info",
      duration: 5000,
    })

    // Flat Duo model shows only Duo credits (never USD prices) immediately from fallback.
    current = { providerID: "gitlab", modelID: "duo-chat-opus-5-5" }
    effect!()
    expect(toasts.at(-1)).toEqual({
      title: "Agentic Chat (Claude Opus 5.5) · Duo credits/call",
      message: "per call    0.74 cr",
      variant: "info",
      duration: 5000,
    })

    // Variant-only change (same providerID/modelID) does not re-toast.
    const countBefore = toasts.length
    effect!()
    expect(toasts.length).toBe(countBefore)

    // Tiered Duo model shows short and long context credit rates.
    current = { providerID: "gitlab", modelID: "duo-chat-gpt-6-2-astra" }
    effect!()
    expect(toasts.at(-1)).toEqual({
      title: "Agentic Chat (GPT-6.2 Astra) · Duo credits/call",
      message: "≤272k       1.5 cr\n>272k       2.6 cr",
      variant: "info",
      duration: 5000,
    })

    // Unknown Duo model toasts missing message immediately, then updates once refresh resolves.
    current = { providerID: "gitlab", modelID: "duo-chat-brand-new-model" }
    effect!()
    expect(toasts.at(-1)).toEqual({
      title: "Agentic Chat (Brand New)",
      message: "No Duo credit data available",
      variant: "info",
      duration: 5000,
    })

    resolveYaml(TEST_YAML)
    await new Promise((resolve) => setTimeout(resolve, 10))
    expect(toasts.at(-1)).toEqual({
      title: "Agentic Chat (Brand New) · Duo credits/call",
      message: "per call    0.5 cr",
      variant: "info",
      duration: 5000,
    })

    cleanup!()
    expect(disposed).toBe(true)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
