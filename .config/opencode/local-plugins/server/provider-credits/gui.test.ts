import { expect, test } from "bun:test"
import { join } from "node:path"

test("Desktop GUI bundle renders composer pill, billing links, live updates, and /credits", async () => {
  const proc = Bun.spawn(
    [
      "node",
      "--conditions=browser",
      join(import.meta.dir, "gui.fixture.ts"),
      join(import.meta.dir, "gui-experimental.cjs"),
    ],
    { stdout: "pipe", stderr: "pipe" },
  )
  const [stderr, code] = await Promise.all([new Response(proc.stderr).text(), proc.exited])
  expect(stderr).toBe("")
  expect(code).toBe(0)
})
