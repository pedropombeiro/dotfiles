/** @jsxImportSource @opentui/solid */
// OpenCode loads this CLI entry point automatically because the server entry
// point in index.ts is configured in opencode.json. Balances come from the
// server over RPC so TUI tabs and Desktop share one poll loop.
import { Plugin } from "@opencode/plugin/tui"
import { createMemo, createSignal, For, Show } from "solid-js"
import {
  creditsWithCeilingText,
  DEFAULT_FOOTER,
  expiryText,
  expiringSoon,
  intervalMsFromOptions,
  isStale,
  PROVIDER_IDS,
  providerList,
  providerMeta,
  tone,
  warnBelowFromOptions,
  type CreditsSnapshot,
  type Tone,
} from "./src/credits"
import { openURL } from "./src/open-url"
import { ProviderCreditsRpc } from "./src/rpc"

const CLOCK_MS = 30_000
const CONNECT_REFRESH_MS = 1_000

export default Plugin.define({
  id: "pedropombeiro.provider-credits",
  setup(context) {
    const rpc = context.client.rpc(ProviderCreditsRpc)
    const location = () => context.location ?? context.data.location.default()
    const options = context.options as Record<string, unknown> | undefined
    const warnBelow = warnBelowFromOptions(options)
    const fallbackIntervalMs = intervalMsFromOptions(options)
    // A missing sidebar option means every provider; a missing footer option
    // means none. `*` stands for every provider in both.
    const sidebarIds = () => providerList(options?.sidebar, PROVIDER_IDS, PROVIDER_IDS)
    const footerIds = () => providerList(options?.footer, PROVIDER_IDS, DEFAULT_FOOTER)

    const [snapshot, setSnapshot] = createSignal<CreditsSnapshot>({
      intervalMs: fallbackIntervalMs,
      providers: {},
    })
    const [now, setNow] = createSignal<number>(Date.now())
    let disposed = false

    const apply = (next: CreditsSnapshot | undefined) => {
      if (!next || disposed) return
      setSnapshot(next)
      setNow(Date.now())
    }

    const loadSnapshot = async () => {
      try {
        const next = (await rpc.snapshot({}, { location: location() })) as CreditsSnapshot
        apply(next)
      } catch {
        // Keep the last good snapshot while the server reconnects; the local
        // clock will mark it stale if polling stays down past three intervals.
        if (!disposed) setNow(Date.now())
      }
    }

    const toneColor = (level: Tone) => {
      if (level === "error") return context.theme.text.feedback.error.base
      if (level === "warn") return context.theme.text.feedback.warning.base
      return context.theme.text.muted
    }

    const openBilling = (id: string) => {
      const target = providerMeta(id)
      if (!target) return
      if (!openURL(target.billingURL)) {
        context.ui.toast.show({ title: target.label, message: target.billingURL, variant: "info" })
      }
    }

    function BalanceLine(props: { id: string }) {
      const target = () => providerMeta(props.id)!
      const state = () => snapshot().providers[props.id]
      const value = () => state()?.credits
      const color = () => {
        const item = value()
        if (!item) return context.theme.text.muted
        return toneColor(tone(item.balanceUSD, warnBelow))
      }
      const soon = () => {
        const item = value()
        return item ? expiringSoon(item, now()) : undefined
      }
      const stale = () => isStale(state()?.lastGoodAt, now(), snapshot().intervalMs)
      return <box gap={0} flexShrink={0}>
        <Show
          when={value()}
          fallback={<Show when={state()?.failed}><text fg={context.theme.text.muted}>{target().label} unavailable</text></Show>}
        >
          {(item) => <text fg={color()} onMouseUp={() => openBilling(props.id)}>
            {target().label}{" "}<span style={{ fg: context.theme.text.base }}><b>{creditsWithCeilingText(item().balanceUSD, item().ceilingUSD)}</b></span> left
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
        const state = snapshot().providers[id]
        const item = state?.credits
        if (!item) return []
        const staleMark = isStale(state.lastGoodAt, now(), snapshot().intervalMs) ? " · stale" : ""
        return [{ id, text: `${creditsWithCeilingText(item.balanceUSD, item.ceilingUSD)} left${staleMark}`, level: tone(item.balanceUSD, warnBelow) }]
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

    let connectTimer: ReturnType<typeof setTimeout> | undefined
    const stops = [
      context.ui.slot({ append: "sidebar.content", render: () => <Sidebar /> }),
      context.ui.slot({ append: "prompt.footer.status", render: () => <FooterRow /> }),
      rpc.events.on("changed", (event) => apply(event.data as unknown as CreditsSnapshot)),
      context.data.on("server.connected", () => {
        clearTimeout(connectTimer)
        connectTimer = setTimeout(() => {
          connectTimer = undefined
          void loadSnapshot()
        }, CONNECT_REFRESH_MS)
      }),
    ]

    void loadSnapshot()
    // Events are live-only, so periodic snapshot reads recover from missed
    // events and advance the local clock so stale marks update promptly.
    const timer = setInterval(() => void loadSnapshot(), CLOCK_MS)

    return () => {
      disposed = true
      clearTimeout(connectTimer)
      clearInterval(timer)
      for (const stop of stops) stop()
    }
  },
})
