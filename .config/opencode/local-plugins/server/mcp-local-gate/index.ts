// Restricts gated MCP servers to local models.
//
// Permission rules have no model dimension, so the gate lives in a
// permission hook: for a gated action it reads the session model and denies
// the call unless the model is on the local allowlist. The gate covers the
// whole delegation chain: a gated call runs only when the session and every
// parent session run local models, so a cloud session cannot pull gated data
// through a local subagent. It fails closed: an unreadable session or model
// denies the call.
//
// The allowlist is per model, not per provider. lumen/local-priority is
// hybrid (local first, cloud fallback), so it is excluded. The gated server
// list and the allowlist come from plugin options; see the README.
import type { Plugin } from "@opencode/plugin"
import {
  DEFAULT_LOCAL_MODELS,
  DEFAULT_SERVERS,
  chainIsLocal,
  denyMessage,
  firstNonLocalModel,
  gatedServer,
  type SessionModel,
} from "./src/guard"

export function createPlugin() {
  return {
    id: "mcp-local-gate",
    async setup(ctx) {
      const options = ctx.options ?? {}
      const servers: readonly string[] = Array.isArray(options.servers)
        ? options.servers
        : DEFAULT_SERVERS
      const localModels: readonly string[] = Array.isArray(options.localModels)
        ? options.localModels
        : DEFAULT_LOCAL_MODELS

      const registration = await ctx.permission.hook(
        "evaluate",
        async (event) => {
          const server = gatedServer(event.action, event.resources, servers)
          if (server === undefined) return

          // Walk the session up the parentID chain, collecting models.
          const models: (SessionModel | undefined)[] = []
          const visited = new Set<string>()
          let sessionID: string | undefined = event.sessionID
          while (sessionID !== undefined && !visited.has(sessionID)) {
            visited.add(sessionID)
            let session: { model?: SessionModel; parentID?: string } | undefined
            try {
              session = (await ctx.session.get({
                sessionID,
              })) as typeof session
            } catch {
              // Fail closed: an unreadable session means an unknown model.
              session = undefined
            }
            models.push(session?.model)
            sessionID = session?.parentID
          }

          if (chainIsLocal(models, localModels)) return

          event.effect = "deny"
          event.message = denyMessage(
            server,
            firstNonLocalModel(models, localModels),
            localModels,
          )
        },
      )

      return async () => {
        await registration.dispose()
      }
    },
  } satisfies Plugin.Plugin
}

export default createPlugin()
