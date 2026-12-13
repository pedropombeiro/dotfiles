import { describe, expect, test } from "bun:test"
import { createPlugin } from "./index.ts"

type AfterEvent = {
  status: string
  tool: string
  sessionID: string
  input?: Record<string, unknown>
  result?: { content?: Array<{ type: string; text?: string }> }
}

type Hook = (event: AfterEvent) => Promise<void>

async function setupWithFakeCtx(): Promise<Hook> {
  let hook: Hook | undefined
  const ctx = {
    tool: {
      hook: async (_name: string, fn: Hook) => {
        hook = fn
        return { dispose: async () => {} }
      },
    },
    session: {
      get: async ({ sessionID }: { sessionID: string }) => ({ directory: `/session/${sessionID}` }),
    },
  }
  const dispose = await createPlugin().setup(ctx as never)
  expect(typeof dispose).toBe("function")
  if (!hook) throw new Error("execute.after hook was not registered")
  return hook
}

function textResult(text: string): { content: Array<{ type: string; text?: string }> } {
  return { content: [{ type: "text", text }] }
}

describe("read stamp", () => {
  test("stamps a completed read that sent no offset", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("Read file /x/doc.md, lines 1-30")
    await hook({ status: "completed", tool: "read", sessionID: "s1", input: { path: "/x/doc.md", limit: 30 }, result })
    expect(result.content[0].text).toBe("Read file /x/doc.md, lines 1-30\noffset not set")
  })

  test("does not stamp a read that sent an offset", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("Read file /x/doc.md, lines 195-224")
    await hook({
      status: "completed",
      tool: "read",
      sessionID: "s1",
      input: { path: "/x/doc.md", offset: 195, limit: 30 },
      result,
    })
    expect(result.content[0].text).toBe("Read file /x/doc.md, lines 195-224")
  })

  test("skips a failed read", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("Error: file not found")
    await hook({ status: "error", tool: "read", sessionID: "s1", input: { path: "/x" }, result })
    expect(result.content[0].text).toBe("Error: file not found")
  })

  test("does not stamp other tools", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("Edit applied.")
    await hook({ status: "completed", tool: "write", sessionID: "s1", input: { filePath: "/x" }, result })
    expect(result.content[0].text).toBe("Edit applied.")
  })
})

describe("shell stamp regressions", () => {
  test("stamps the session directory when no workdir was sent", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("/session/s1")
    await hook({ status: "completed", tool: "shell", sessionID: "s1", input: { command: "pwd" }, result })
    expect(result.content[0].text).toBe("/session/s1\ncwd: /session/s1 (workdir not set)")
  })

  test("stamps the sent workdir when one was sent", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("/y")
    await hook({
      status: "completed",
      tool: "shell",
      sessionID: "s1",
      input: { command: "pwd", workdir: "/y" },
      result,
    })
    expect(result.content[0].text).toBe("/y\nworkdir: /y")
  })

  test("treats an empty workdir like the shell tool does", async () => {
    const hook = await setupWithFakeCtx()
    const result = textResult("/session/s1")
    await hook({ status: "completed", tool: "shell", sessionID: "s1", input: { command: "pwd", workdir: "" }, result })
    expect(result.content[0].text).toBe("/session/s1\ncwd: /session/s1 (workdir not set)")
  })
})
