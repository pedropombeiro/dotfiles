// Stamps tool results with the call parameter the model did not send.
//
// Shell: every shell tool result is stamped with the directory the command
// ran in, and calls that sent no workdir parameter are marked. A command that
// runs in the wrong directory then shows the directory in its output instead
// of surfacing only as a confusing failure, so the caller can re-send the call
// with workdir set instead of retrying identical calls
// (agent-friction#105, #125, #148).
//
// Read: a completed read result whose call sent no offset parameter is
// stamped "offset not set". The result header shows "lines 1-N" either way,
// so without the stamp the caller cannot tell "the tool ignored my offset"
// from "my call had no offset" (agent-friction#154, #132).
import type { Plugin } from "@opencode/plugin"

// Treats the same unset forms as the shell tool: empty and ".".
function sentWorkdir(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined
  const workdir = value.trim()
  return workdir === "" || workdir === "." ? undefined : workdir
}

// Reports whether the call sent an offset at all; validity is the tool's job.
function sentOffset(value: unknown): boolean {
  return value !== undefined && value !== null
}

export function createPlugin() {
  return {
    id: "pedropombeiro.tool-params-stamp",
    async setup(ctx) {
      const sessionDirs = new Map<string, string>()
      const sessionDirectory = async (sessionID: string): Promise<string | undefined> => {
        const cached = sessionDirs.get(sessionID)
        if (cached) return cached
        try {
          const session = await ctx.session.get({ sessionID })
          // 2.4.x keeps the directory under `location`; newer builds lift it.
          const directory =
            session?.directory ?? (session as { location?: { directory?: string } } | undefined)?.location?.directory
          if (directory) {
            sessionDirs.set(sessionID, directory)
            return directory
          }
        } catch {
          // Leave the result unstamped when the session is not readable.
        }
        return undefined
      }
      const registration = await ctx.tool.hook("execute.after", async (event) => {
        if (event.status !== "completed") return
        const result = event.result as { content?: unknown } | undefined
        if (!result || !Array.isArray(result.content) || result.content.length === 0) return
        const content = result.content as Array<{ type: string; text?: string }>
        let line: string
        if (event.tool === "read") {
          if (sentOffset((event.input as { offset?: unknown } | undefined)?.offset)) return
          line = "offset not set"
        } else if (event.tool === "shell" || event.tool === "bash") {
          const workdir = sentWorkdir((event.input as { workdir?: unknown } | undefined)?.workdir)
          if (workdir) {
            line = `workdir: ${workdir}`
          } else {
            const directory = await sessionDirectory(event.sessionID)
            if (!directory) return
            line = `cwd: ${directory} (workdir not set)`
          }
        } else {
          return
        }
        const last = content[content.length - 1]
        if (last && typeof last.text === "string") {
          last.text += `\n${line}`
          return
        }
        content.push({ type: "text", text: line })
      })
      return async () => {
        await registration.dispose()
      }
    },
  } satisfies Plugin.Plugin
}

export default createPlugin()
