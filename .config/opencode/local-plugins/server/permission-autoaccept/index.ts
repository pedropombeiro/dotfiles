// Auto-accepts permission requests in the background service when the TUI
// permission preference says autoaccept.
//
// cli.json holds session.permissions ("prompt" or "autoaccept"). The TUI reads
// it client-side: an open TUI answers every request itself in autoaccept mode,
// while a session without a TUI client has nobody to answer, so its asks wait
// for a config rule or an external responder. This plugin mirrors the
// preference server-side: the permission evaluate hook flips each ask to allow
// while the file says autoaccept, so background sessions progress like TUI
// sessions in autoaccept mode.
//
// The hook never runs for a configured deny, so deny rules and org policies
// stay enforced. The plugin reads cli.json on every ask, so a Shift+Tab toggle
// in any TUI (see local-plugins/tui/permission-mode) applies to the next
// request with no reload.
//
// Limits: --auto and OPENCODE_CLI_CONFIG_CONTENT override the preference
// inside the TUI process only. The service cannot see them, so cli.json stays
// the source of truth.
import type { Plugin } from "@opencode/plugin"
import { readFile } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"

export function configPath(env: NodeJS.ProcessEnv = process.env): string {
  return join(env.XDG_CONFIG_HOME || join(homedir(), ".config"), "opencode", "cli.json")
}

// Returns the mode from cli.json. A missing file, a parse error, or any value
// other than "autoaccept" resolves to "prompt", so the plugin stays silent
// unless autoaccept is configured.
export async function readPermissionMode(path: string): Promise<"prompt" | "autoaccept"> {
  let text: string
  try {
    text = await readFile(path, "utf8")
  } catch (err: unknown) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") {
      console.warn(`[permission-autoaccept] cannot read ${path}:`, err)
    }
    return "prompt"
  }
  try {
    const config = JSON.parse(text) as { session?: { permissions?: unknown } }
    return config.session?.permissions === "autoaccept" ? "autoaccept" : "prompt"
  } catch (err) {
    console.warn(`[permission-autoaccept] cannot parse ${path}:`, err)
    return "prompt"
  }
}

export function createPlugin() {
  return {
    id: "pedropombeiro.permission-autoaccept",
    async setup(ctx) {
      const cliPath = configPath()
      const registration = await ctx.permission.hook("evaluate", async (event) => {
        if (event.effect !== "ask") return
        if ((await readPermissionMode(cliPath)) !== "autoaccept") return
        event.effect = "allow"
        event.message = "auto-accepted: cli.json session.permissions is autoaccept"
        console.log(
          `[permission-autoaccept] auto-accepted ${event.action} ${event.resources.join(" ")} (session ${event.sessionID})`,
        )
      })
      return async () => {
        await registration.dispose()
      }
    },
  } satisfies Plugin.Plugin
}

export default createPlugin()
