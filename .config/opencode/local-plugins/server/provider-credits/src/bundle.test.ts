import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"

test("gui-experimental.cjs requires only host-provided Desktop GUI modules", () => {
  const source = readFileSync(join(import.meta.dir, "..", "gui-experimental.cjs"), "utf8")
  const imports = [...source.matchAll(/require\(["']([^"']+)["']\)/g)].map((match) => match[1])
  const allowed = new Set(["@opencode/plugin/gui", "solid-js", "solid-js/web"])

  expect(imports.length).toBeGreaterThan(0)
  for (const mod of new Set(imports)) {
    expect(allowed.has(mod)).toBe(true)
  }
})
