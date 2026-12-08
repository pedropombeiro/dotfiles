/** @jsxImportSource @opentui/solid */
import { Plugin } from "@opencode/plugin/tui"
import { createMemo, createSignal, For, Show } from "solid-js"
import {
  creditsText,
  DEFAULT_FOOTER,
  DEFAULT_INTERVAL_MINUTES,
  DEFAULT_WARN_BELOW,
  expiryText,
  expiringSoon,
  isStale,
  openURL,
  providerList,
  tone,
  type Credits,
  type Provider,
  type Tone,
} from "./src/credits"
import { exa } from "./src/exa"
import { openrouter } from "./src/openrouter"

const PROVIDERS: readonly Provider[] = [openrouter, exa]
const PROVIDER_IDS = PROVIDERS.map((provider) => provider.id)
const provider = (id: string) => PROVIDERS.find((item) => item.id === id)

export default Plugin.define({
  id: "pedropombeiro.provider-credits",
  setup(context) {
    const numberOption = (name: string, fallback: number) => {
      const value = (context.options as Record<string, unknown> | undefined)?.[name]
      return typeof value === "number" && Number.isFinite(value) ? value : fallback
    }
    // Under one minute the poll outruns the lag of the balances.
    const intervalMs = Math.max(60_000, numberOption("intervalMinutes", DEFAULT_INTERVAL_MINUTES) * 60_000)
    const warnBelow = numberOption("warnBelow", DEFAULT_WARN_BELOW)
    const options = context.options as Record<string, unknown> | undefined
    // A missing sidebar option means every provider; a missing footer option
    // means none. `*` stands for every provider in both.
    const sidebarIds = () => providerList(options?.sidebar, PROVIDER_IDS, PROVIDER_IDS)
    const footerIds = () => providerList(options?.footer, PROVIDER_IDS, DEFAULT_FOOTER)

    const [credits, setCredits] = createSignal<Record<string, Credits>>({})
    const [failures, setFailures] = createSignal<Record<string, boolean>>({})
    const [stamps, setStamps] = createSignal<Record<string, number>>({})
    const [now, setNow] = createSignal<number>(Date.now())
    const controller = new AbortController()
    const inFlight = new Set<string>()
    let disposed = false

    // A provider without a key stays quiet: it renders nothing and does no
    // requests. A failed fetch keeps the last good value, because balances
    // lag recent usage anyway, and marks it stale once no poll has refreshed
    // it for three intervals. Only a first load that fails shows a
    // placeholder.
    const refresh = async (id: string) => {
      const target = provider(id)
      if (!target || disposed || inFlight.has(id)) return
      const key = target.getKey()
      if (!key) return
      inFlight.add(id)
      try {
        const value = await target.fetch(key, controller.signal)
        if (disposed) return
        // Stamps hold the time of each provider's last successful poll, and
        // the clock makes stale marks re-render even when a poll changes no
        // balance.
        setNow(Date.now())
        if (value) {
          setCredits((state) => ({ ...state, [id]: value }))
          setStamps((state) => ({ ...state, [id]: Date.now() }))
          setFailures((state) => ({ ...state, [id]: false }))
        } else if (!credits()[id]) {
          setFailures((state) => ({ ...state, [id]: true }))
        }
      } finally {
        inFlight.delete(id)
      }
    }

    const toneColor = (level: Tone) => {
      if (level === "error") return context.theme.text.feedback.error.base
      if (level === "warn") return context.theme.text.feedback.warning.base
      return context.theme.text.muted
    }

    const openBilling = (id: string) => {
      const target = provider(id)
      if (!target) return
      if (!openURL(target.billingURL)) context.ui.toast.show({ title: target.label, message: target.billingURL, variant: "info" })
    }

    function BalanceLine(props: { id: string }) {
      const target = () => provider(props.id)!
      const value = () => credits()[props.id]
      const color = () => {
        const item = value()
        if (!item) return context.theme.text.muted
        return toneColor(tone(item.balanceUSD, warnBelow))
      }
      const soon = () => {
        const item = value()
        return item ? expiringSoon(item, Date.now()) : undefined
      }
      const stale = () => isStale(stamps()[props.id], now(), intervalMs)
      return <box gap={0} flexShrink={0}>
        <Show
          when={value()}
          fallback={<Show when={failures()[props.id]}><text fg={context.theme.text.muted}>{target().label} unavailable</text></Show>}
        >
          {(item) => <text fg={color()} onMouseUp={() => openBilling(props.id)}>
            {target().label}{" "}<span style={{ fg: context.theme.text.base }}><b>{creditsText(item().balanceUSD)}</b></span> left
            <Show when={stale()}><span style={{ fg: context.theme.text.muted }}>{" · stale"}</span></Show>
          </text>}
        </Show>
        <Show when={soon()}>
          {(entry) => <text fg={context.theme.text.muted} onMouseUp={() => openBilling(props.id)}>{expiryText(entry())}</text>}
        </Show>
      </box>
    }

    function Sidebar() {
      return <Show when={sidebarIds().length}>
        <box gap={0} flexShrink={0}>
          <For each={sidebarIds()}>{(id) => <BalanceLine id={id} />}</For>
        </box>
      </Show>
    }

    function FooterRow() {
      // The segment tracks the model the prompt will spend on: only the
      // provider of the selected model shows, so one segment can exist at a
      // time and needs no label.
      const inUse = createMemo(() => context.ui.model.current()?.providerID)
      const items = createMemo(() => footerIds().flatMap((id) => {
        if (inUse() !== id) return []
        const item = credits()[id]
        if (!item) return []
        const staleMark = isStale(stamps()[id], now(), intervalMs) ? " · stale" : ""
        return [{ id, text: `${creditsText(item.balanceUSD)} left${staleMark}`, level: tone(item.balanceUSD, warnBelow) }]
      }))
      const desired = () => Bun.stringWidth(items().map((item) => item.text).join(" · "))
      return <Show when={desired() > 0}>
        <box width={desired()} flexShrink={100} minWidth={0} height={1} overflow="hidden" flexDirection="row">
          <For each={items()}>{(item, index) => <>
            <Show when={index() > 0}><text wrapMode="none" flexShrink={0} fg={context.theme.text.muted}>{" · "}</text></Show>
            <text wrapMode="none" flexShrink={0} fg={toneColor(item.level)} onMouseUp={() => openBilling(item.id)}>{item.text}</text>
          </>}</For>
        </box>
      </Show>
    }

    context.ui.slot({ append: "sidebar.content", render: () => <Sidebar /> })
    context.ui.slot({ append: "prompt.footer.status", render: () => <FooterRow /> })

    for (const { id } of PROVIDERS) void refresh(id)
    const timer = setInterval(() => {
      for (const { id } of PROVIDERS) void refresh(id)
    }, intervalMs)
    return () => {
      disposed = true
      controller.abort()
      clearInterval(timer)
    }
  },
})
