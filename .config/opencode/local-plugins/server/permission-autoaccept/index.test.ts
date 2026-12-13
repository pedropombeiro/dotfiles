import { afterEach, describe, expect, test } from "bun:test"
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { configPath, createPlugin, readPermissionMode } from "./index.ts"

const directories: string[] = []
const savedXdg = process.env.XDG_CONFIG_HOME

async function fixture(text?: string) {
  const dir = await mkdtemp(join(tmpdir(), "opencode-permission-autoaccept-"))
  directories.push(dir)
  const configHome = join(dir, "config")
  await mkdir(join(configHome, "opencode"), { recursive: true })
  const path = join(configHome, "opencode", "cli.json")
  if (text !== undefined) await writeFile(path, text)
  return { configHome, path }
}

afterEach(async () => {
  if (savedXdg === undefined) delete process.env.XDG_CONFIG_HOME
  else process.env.XDG_CONFIG_HOME = savedXdg
  await Promise.all(directories.splice(0).map((dir) => rm(dir, { recursive: true })))
})

describe("readPermissionMode", () => {
  test("reads autoaccept from cli.json", async () => {
    const { path } = await fixture(JSON.stringify({ session: { permissions: "autoaccept" } }))
    expect(await readPermissionMode(path)).toBe("autoaccept")
  })

  test("defaults to prompt for other values, keys, and files", async () => {
    for (const text of [
      JSON.stringify({ session: { permissions: "prompt" } }),
      JSON.stringify({ session: { sidebar: "hide" } }),
      JSON.stringify({ session: { permissions: "unknown" } }),
      "{}",
      "{",
      "null",
    ]) {
      const { path } = await fixture(text)
      expect(await readPermissionMode(path)).toBe("prompt")
    }
  })

  test("defaults to prompt when the file does not exist", async () => {
    const { path } = await fixture()
    expect(await readPermissionMode(path)).toBe("prompt")
  })
})

describe("configPath", () => {
  test("respects XDG_CONFIG_HOME", () => {
    expect(configPath({ XDG_CONFIG_HOME: "/custom/config" })).toBe("/custom/config/opencode/cli.json")
    expect(configPath({})).toEndWith("/.config/opencode/cli.json")
  })
})

describe("evaluate hook", () => {
  type Evaluation = {
    sessionID: string
    agent?: string
    action: string
    resources: string[]
    effect: "allow" | "ask" | "deny"
    message?: string
  }

  type Hook = (event: Evaluation) => Promise<void>

  async function setupWithFakeCtx(): Promise<Hook> {
    let hook: Hook | undefined
    const ctx = {
      permission: {
        hook: async (_name: string, fn: Hook) => {
          hook = fn
          return { dispose: async () => {} }
        },
      },
    }
    const dispose = await createPlugin().setup(ctx as never)
    expect(typeof dispose).toBe("function")
    if (!hook) throw new Error("evaluate hook was not registered")
    return hook
  }

  function ask(overrides?: Partial<Evaluation>): Evaluation {
    return {
      sessionID: "ses_test",
      action: "shell",
      resources: ["rm -rf /"],
      effect: "ask",
      ...overrides,
    }
  }

  test("flips an ask to allow while cli.json says autoaccept", async () => {
    const { configHome } = await fixture(JSON.stringify({ session: { permissions: "autoaccept" } }))
    process.env.XDG_CONFIG_HOME = configHome
    const hook = await setupWithFakeCtx()
    const event = ask()
    await hook(event)
    expect(event.effect).toBe("allow")
    expect(event.message).toContain("autoaccept")
  })

  test("leaves an ask untouched while cli.json says prompt", async () => {
    const { configHome } = await fixture(JSON.stringify({ session: { permissions: "prompt" } }))
    process.env.XDG_CONFIG_HOME = configHome
    const hook = await setupWithFakeCtx()
    const event = ask()
    await hook(event)
    expect(event.effect).toBe("ask")
    expect(event.message).toBeUndefined()
  })

  test("leaves an ask untouched when cli.json is missing", async () => {
    const { configHome } = await fixture()
    process.env.XDG_CONFIG_HOME = configHome
    const hook = await setupWithFakeCtx()
    const event = ask()
    await hook(event)
    expect(event.effect).toBe("ask")
  })

  test("follows a toggle between requests", async () => {
    const { configHome, path } = await fixture(JSON.stringify({ session: { permissions: "autoaccept" } }))
    process.env.XDG_CONFIG_HOME = configHome
    const hook = await setupWithFakeCtx()
    const first = ask()
    await hook(first)
    expect(first.effect).toBe("allow")
    await writeFile(path, JSON.stringify({ session: { permissions: "prompt" } }))
    const second = ask()
    await hook(second)
    expect(second.effect).toBe("ask")
  })

  test("does not touch decisions that are not asks", async () => {
    const { configHome } = await fixture(JSON.stringify({ session: { permissions: "autoaccept" } }))
    process.env.XDG_CONFIG_HOME = configHome
    const hook = await setupWithFakeCtx()
    const allowed = ask({ effect: "allow" })
    await hook(allowed)
    expect(allowed.effect).toBe("allow")
    const denied = ask({ effect: "deny" })
    await hook(denied)
    expect(denied.effect).toBe("deny")
  })
})
