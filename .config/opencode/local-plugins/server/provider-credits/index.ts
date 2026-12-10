// Polls prepaid provider credit balances in the background service and serves
// snapshots and live updates to CLI and Desktop clients over RPC.
import type { Plugin } from "@opencode/plugin"
import { intervalMsFromOptions } from "./src/credits"
import { acquireMonitor } from "./src/monitor"
import { ProviderCreditsRpc } from "./src/rpc"

export default {
  id: "pedropombeiro.provider-credits",
  async setup(ctx) {
    // OpenCode runs one plugin instance per location; they share one poll loop.
    const lease = acquireMonitor({ intervalMs: intervalMsFromOptions(ctx.options) })
    const { monitor } = lease
    const rpc = await ctx.rpc.register(ProviderCreditsRpc, {
      snapshot: async () => monitor.snapshot(),
      refresh: async () => monitor.refresh(),
    })
    const unsubscribe = monitor.subscribe((snapshot) => {
      void rpc.events.emit("changed", snapshot).catch(() => {})
    })
    return async () => {
      unsubscribe()
      lease.release()
      await rpc.dispose()
    }
  },
} satisfies Plugin.Plugin
