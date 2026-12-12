/** @jsxImportSource solid-js */
// Desktop GUI part: renders a ComposerPill with prepaid provider credit
// balances, warning/danger tones, a click menu linking to billing pages, and
// a /credits slash command to refresh balances on demand.
import {
  Command,
  ComposerPill,
  Plugin,
  type ComposerPillRow,
  type ComposerPillView,
} from "@opencode/plugin/gui"
import { createSignal } from "solid-js"
import {
  buildPillPresentation,
  formatRefreshToast,
  PROVIDER_IDS,
  providerList,
  visibleForSession,
  warnBelowFromOptions,
  type CreditsSnapshot,
} from "./credits"
import { ProviderCreditsRpc } from "./rpc"

const CLOCK_MS = 60_000
const TOAST_DURATION_MS = 5_000

export default Plugin.define({
  setup(ctx) {
    const options = ctx.options as Record<string, unknown> | undefined
    const warnBelow = warnBelowFromOptions(options)
    const visibleIds = () => providerList(options?.sidebar, PROVIDER_IDS, PROVIDER_IDS)
    const rpc = ctx.client.rpc(ProviderCreditsRpc)

    const [snapshot, setSnapshot] = createSignal<CreditsSnapshot | undefined>(undefined)
    const [now, setNow] = createSignal<number>(Date.now())
    let disposed = false

    function apply(next: CreditsSnapshot | undefined) {
      if (!next || disposed) return
      setSnapshot(next)
      setNow(Date.now())
    }

    async function loadSnapshot() {
      try {
        const next = (await rpc.snapshot({})) as CreditsSnapshot
        apply(next)
      } catch {
        // Keep the last good snapshot if the builtin server is restarting; the
        // local clock marks it stale once three poll intervals pass.
        if (!disposed) setNow(Date.now())
      }
    }

    async function refreshNow(showToast: boolean) {
      try {
        const next = (await rpc.refresh({})) as CreditsSnapshot
        apply(next)
        if (showToast) {
          ctx.toast.show({
            title: "Provider credits",
            description: formatRefreshToast(next, visibleIds(), now()),
            variant: "default",
            duration: TOAST_DURATION_MS,
          })
        }
      } catch {
        if (showToast) {
          ctx.toast.show({
            title: "Provider credits",
            description: "Could not refresh provider balances",
            variant: "error",
            duration: TOAST_DURATION_MS,
          })
        }
      }
    }

    const stopEvents = rpc.events.on("changed", (event) => {
      apply(event.data as unknown as CreditsSnapshot)
    })

    void loadSnapshot()
    const timer = setInterval(() => void loadSnapshot(), CLOCK_MS)

    ctx.add(ComposerPill, {
      id: "credits",
      show(input): ComposerPillView | undefined {
        // The pill tracks what the session can spend on now: a model-scoped
        // provider, such as OpenRouter, shows only while the session's model
        // runs on it; flat billing, such as Exa, always shows. The host reruns
        // show when what it reads changes.
        const active = input.screen.composer.model()?.providerID
        const presentation = buildPillPresentation(snapshot(), visibleForSession(visibleIds(), active), warnBelow, now())
        if (!presentation) return undefined

        const rows: ComposerPillRow[] = [
          ...presentation.rows.map((row): ComposerPillRow => ({
            id: row.id,
            label: row.label,
            detail: row.detail,
            // A display-only row, such as the budget breakdown, carries no
            // icon and no click.
            ...(row.opensBilling === false
              ? {}
              : {
                  icon: row.unavailable ? "circle-exclamation" : "credit-card",
                  ...(row.tone ? { tone: row.tone } : {}),
                  run: () => ctx.system.openExternal(row.billingURL),
                }),
          })),
          {
            id: "refresh",
            label: "Refresh balances",
            icon: "refresh",
            run: () => {
              void refreshNow(false)
            },
          },
        ]

        return {
          label: presentation.label,
          title: "Provider credits",
          icon: "credit-card",
          ...(presentation.tone ? { tone: presentation.tone } : {}),
          rows,
        }
      },
    })

    ctx.add(Command, (): Command => ({
      id: "refresh",
      title: "Refresh provider credits",
      description: "Fetch current prepaid credit balances for configured providers",
      keywords: "credits balance openrouter exa billing prepaid",
      group: "Credits",
      slash: { name: "credits" },
      run: () => refreshNow(true),
    }))

    return () => {
      disposed = true
      clearInterval(timer)
      stopEvents()
    }
  },
})
