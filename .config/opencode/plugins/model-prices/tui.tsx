// Toasts the current model's per-1M-token prices whenever the model changes.
//
// Prices come from the server's model list (models.dev data). Variant-only
// changes (e.g. reasoning-effort cycling) do not retrigger the toast.
import { createEffect, createRoot } from "solid-js"
import { Plugin } from "@opencode/plugin/tui"

function formatPrice(value: number | undefined | null): string {
  if (value === undefined || value === null) return "$0"
  if (value >= 10) return `$${value.toFixed(0)}`
  return `$${value.toFixed(2).replace(/\.?0+$/, "")}`
}

export default Plugin.define({
  id: "model-prices",
  setup(context) {
    let lastKey: string | undefined
    return createRoot((dispose) => {
      createEffect(() => {
        const current = context.ui.model.current()
        const providerID = current?.providerID
        const modelID = current?.modelID
        if (!providerID || !modelID) return
        const key = `${providerID}/${modelID}`
        if (key === lastKey) return
        // The first run happens at TUI startup: record the model without toasting.
        lastKey = key

        const location = context.location ?? context.data.location.default()
        const model = context.data.location.model
          .list(location)
          ?.find((m) => m.providerID === providerID && m.modelID === modelID)
        const name = model?.name ?? key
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
      return () => dispose()
    })
  },
})
