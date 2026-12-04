// Toasts the current model's pricing whenever the model changes.
//
// Non-Duo models show per-1M-token USD prices from the server's model list
// (models.dev data). GitLab Duo models (gitlab/*) show only GitLab Credits per
// full call, fetched from CustomersDot pricing_multipliers.yml with a fallback
// to the public GitLab Credits docs and a built-in snapshot. Variant-only
// changes (e.g. reasoning-effort cycling) do not retrigger the toast.
import { createEffect, createRoot } from "solid-js"
import { Plugin } from "@opencode/plugin/tui"
import { createDuoCreditsStore, formatDuoCreditsToast } from "./src/duo-credits"

function formatPrice(value: number | undefined | null): string {
  if (value === undefined || value === null) return "$0"
  if (value >= 10) return `$${value.toFixed(0)}`
  return `$${value.toFixed(2).replace(/\.?0+$/, "")}`
}

export function createModelPricesPlugin(
  createStore: typeof createDuoCreditsStore = createDuoCreditsStore,
) {
  return Plugin.define({
    id: "model-prices",
    setup(context) {
      let lastKey: string | undefined
      let disposed = false
      const controller = new AbortController()
      const duoCredits = createStore({ signal: controller.signal })
      if (!duoCredits.isFresh()) {
        void duoCredits.refresh()
      }

      return createRoot((dispose) => {
        createEffect(() => {
          const current = context.ui.model.current()
          const providerID = current?.providerID
          const modelID = current?.modelID
          if (!providerID || !modelID) return
          const key = `${providerID}/${modelID}`
          if (key === lastKey) return
          lastKey = key

          const location = context.location ?? context.data.location.default()
          const model = context.data.location.model
            .list(location)
            ?.find((m) => m.providerID === providerID && m.modelID === modelID)
          const name = model?.name ?? key

          if (providerID === "gitlab") {
            const rate = duoCredits.lookup(modelID)
            const toast = formatDuoCreditsToast(name, rate)
            context.ui.toast.show({ ...toast, variant: "info", duration: 5000 })
            if (!rate && !duoCredits.isFresh()) {
              void duoCredits.refresh().then((updated) => {
                if (!updated || disposed || lastKey !== key) return
                const refreshed = duoCredits.lookup(modelID)
                if (!refreshed) return
                context.ui.toast.show({
                  ...formatDuoCreditsToast(name, refreshed),
                  variant: "info",
                  duration: 5000,
                })
              })
            }
            return
          }

          const cost = model?.cost?.[0]
          let message: string
          let title = name
          if (!cost) {
            message = "No pricing data available"
            void context.data.location.model.sync(location)
          } else {
            const rows: Array<[string, number | undefined | null]> = [
              ["input", cost.input],
              ["output", cost.output],
              ["cache read", cost.cache?.read],
              ["cache write", cost.cache?.write],
            ]
            // One line per item; the toast text node renders "\n" as a line break.
            const lines = rows
              .filter(([label, value]) => !label.startsWith("cache") || Boolean(value))
              .map(([label, value]) => `${label.padEnd(12)}${formatPrice(value)}`)
            message = lines.join("\n")
            title = `${name} · $/1M tokens`
          }

          context.ui.toast.show({ title, message, variant: "info", duration: 5000 })
        })
        return () => {
          disposed = true
          controller.abort()
          dispose()
        }
      })
    },
  })
}

export default createModelPricesPlugin()
