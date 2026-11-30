import { afterEach, expect, test } from "bun:test"
import { mkdir, mkdtemp, realpath, rm, symlink, utimes, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { preferredFile, sessionFile, writtenPaths, type Message, type Source } from "./session"

const directories: string[] = []
afterEach(async () => {
  await Promise.all(directories.splice(0).map((path) => rm(path, { recursive: true, force: true })))
})
const tool = (name: string, input: Record<string, unknown>, status = "completed"): Message => ({
  content: [{ type: "tool", name, state: { status, input } }],
})

test("collects write/edit/patch destinations, excluding reads, failed calls, and patch deletions", () => {
  expect(writtenPaths(tool("write", { path: "/temp/a" }))).toEqual(["/temp/a"])
  expect(writtenPaths(tool("edit", { filePath: "/temp/b" }, "running"))).toEqual(["/temp/b"])
  expect(writtenPaths(tool("patch", { patchText: "*** Add File: /temp/a\n*** Update File: /temp/b\n*** Delete File: /temp/c" }))).toEqual(["/temp/a", "/temp/b"])
  expect(writtenPaths(tool("read", { path: "/temp/a" }))).toEqual([])
  expect(writtenPaths(tool("write", { path: "/temp/a" }, "error"))).toEqual([])
})

test("shell writes include redirect targets and common command destinations, not read operands", () => {
  expect(writtenPaths(tool("shell", { command: 'cat /temp/read > "/temp/new file" && cp /temp/source /temp/copy; tail -F /temp/read | tee -a /temp/log' })))
    .toEqual(["/temp/new file", "/temp/copy", "/temp/log"])
  expect(writtenPaths(tool("shell", { command: "cat /temp/read; tail -F /temp/read; bat /temp/read" }))).toEqual([])
  expect(writtenPaths(tool("shell", { command: "echo 'touch /temp/not-written'; cat > /temp/doc <<'EOF'\ntouch /temp/not-written\nEOF" })))
    .toEqual(["/temp/doc"])
  expect(writtenPaths(tool("shell", { command: "touch output.log", workdir: "/temp/opencode" }))).toEqual(["/temp/opencode/output.log"])
})

test("recognizes the supplied redirects, including a variable destination before a Python heredoc", () => {
  const directory = "/private/var/folders/example/T/opencode"
  expect(writtenPaths(tool("shell", {
    command: `git for-each-ref --format='%(refname) %(objectname)' refs/heads/ > ${directory}/pre-rebase-branches-20261111.txt`,
  }))).toEqual([`${directory}/pre-rebase-branches-20261111.txt`])
  expect(writtenPaths(tool("shell", {
    command: `T=${directory}; git diff HEAD --stat | wc -l; git status --short; glab api projects/1/merge_requests/2 | jq -r .description > $T/586457-mr-cur3.md; python3 - <<'EOF'\nT='${directory}'\ns=open(T+'/586457-mr-cur3.md').read()\nEOF`,
  }))).toEqual([`${directory}/586457-mr-cur3.md`])
})

test("expands chained variables and log environment assignments without counting plain log reads", () => {
  expect(writtenPaths(tool("shell", {
    command: 'T="$TMPDIR/opencode"; LOG="${T}/run.log"; bash "$T/script.sh" > "$LOG" 2>&1',
  }))).toContain("$TMPDIR/opencode/run.log")
  expect(writtenPaths(tool("shell", {
    command: 'T=/temp/opencode; RUN_LOG="$T/run.log" bash "$T/script.sh"',
  }))).toEqual(["/temp/opencode/run.log"])
  expect(writtenPaths(tool("shell", { command: 'LOG=/temp/opencode/read.log; cat "$LOG"' }))).toEqual([])
})

test("continues past here-strings, process substitutions, and heredocs, and resolves mktemp templates", async () => {
  const base = await mkdtemp(join(tmpdir(), "opencode-session-test-"))
  directories.push(base)
  const directory = join(base, "opencode")
  await mkdir(directory)
  const reviewDir = join(base, "guard-backend-review.tQbUywPo")
  await mkdir(reviewDir)
  const pushLog = join(reviewDir, "push")
  await writeFile(pushLog, "push output")
  const gpsupLog = join(base, "guard-backend-gpsup.JFgYBxc6")
  await writeFile(gpsupLog, "gpsup output")
  await utimes(gpsupLog, 1000, 1000)
  await utimes(pushLog, 2000, 2000)

  const command = [
    "set -euo pipefail",
    'jq -e \'.state=="opened"\' <<< "$m" >/dev/null',
    'diff -u <(sort "$a") <(sort "$b") >/dev/null',
    "desc=$(cat <<'EOF'",
    "body text",
    "EOF",
    ")",
    'gpsup_log=$(mktemp "${TMPDIR:-/tmp}/guard-backend-gpsup.XXXXXXXX")',
    'run-in-tmux-pane "gpsup" </dev/null >"$gpsup_log" 2>&1',
    'log=$(mktemp -d "${TMPDIR%/}/guard-backend-review.XXXXXXXX")',
    'git push </dev/null > "$log/push" 2>&1',
  ].join("\n")

  expect(new Set(writtenPaths(tool("shell", { command })))).toEqual(new Set([
    "$TMPDIR/guard-backend-gpsup.XXXXXXXX",
    "$TMPDIR/guard-backend-review.XXXXXXXX",
    "$TMPDIR/guard-backend-review.XXXXXXXX/push",
  ]))

  const source: Source = {
    async messages() { return { data: [tool("shell", { command })], cursor: {} } },
    async children() { return { data: [], cursor: {} } },
  }
  expect(await sessionFile(directory, "parent", source)).toBe(await realpath(pushLog))
})

test("selects latest modified session/descendant write across pages with canonical paths and TMPDIR expansion", async () => {
  const base = await mkdtemp(join(tmpdir(), "opencode-session-test-"))
  directories.push(base)
  const directory = join(base, "opencode")
  await mkdir(directory)
  await symlink(directory, join(base, "alias"))
  for (const [name, time] of [["parent", 1000], ["child", 2000], ["read-only", 3000], ["global", 4000]] as const) {
    await writeFile(join(directory, name), name)
    await utimes(join(directory, name), time, time)
  }
  const calls: string[] = []
  const source: Source = {
    async messages(id, cursor) {
      calls.push(`${id}:${cursor ?? "first"}`)
      if (id === "parent" && !cursor) return { data: [tool("read", { path: join(directory, "read-only") })], cursor: { next: "older" } }
      return {
        data: [tool("write", { path: id === "parent" ? join(base, "alias", "parent") : "${TMPDIR}/opencode/child" })],
        cursor: {},
      }
    },
    async children(id) { return { data: id === "parent" ? [{ id: "child" }] : [], cursor: {} } },
  }
  expect(await sessionFile(directory, "parent", source)).toBe(await realpath(join(directory, "child")))
  expect(calls).toContain("parent:older")
  expect(calls).toContain("child:first")
})

test("prefers a running push log directly under TMPDIR over a handoff file", async () => {
  const base = await mkdtemp(join(tmpdir(), "opencode-session-test-"))
  directories.push(base)
  const directory = join(base, "opencode")
  await mkdir(directory)
  const handoff = join(directory, "handoff-home-assistant-ios-mtls.md")
  const log = join(base, "mtls-issuance-push.log")
  await writeFile(handoff, "handoff")
  await writeFile(log, "push")
  await utimes(handoff, 1000, 1000)
  await utimes(log, 2000, 2000)
  const source: Source = {
    async messages() {
      return { data: [
        tool("write", { path: handoff }),
        tool("shell", { command: 'git push > "$TMPDIR/mtls-issuance-push.log" 2>&1' }, "running"),
      ], cursor: {} }
    },
    async children() { return { data: [], cursor: {} } },
  }
  expect(await preferredFile(directory, "parent", source)).toBe(await realpath(log))
  for (const path of [log, "${TMPDIR}/mtls-issuance-push.log"]) {
    source.messages = async () => ({ data: [tool("write", { path })], cursor: {} })
    expect(await sessionFile(directory, "parent", source)).toBe(await realpath(log))
  }
  source.messages = async () => ({ data: [tool("read", { path: log })], cursor: {} })
  expect(await preferredFile(directory, "parent", source)).toBe(handoff)
})

test("ignores outside paths and missing writes, and resolves files inside written directories", async () => {
  const base = await mkdtemp(join(tmpdir(), "opencode-session-test-"))
  directories.push(base)
  const directory = join(base, "opencode")
  await mkdir(join(directory, "report"), { recursive: true })
  await writeFile(join(directory, "report", "out"), "")
  const source: Source = {
    async messages() {
      return { data: [tool("shell", { command: `mkdir '${directory}/report'; touch '${directory}/missing'; touch '${directory}/../../outside'` })], cursor: {} }
    },
    async children() { return { data: [], cursor: {} } },
  }
  expect(await sessionFile(directory, "parent", source)).toContain("report/out")
  source.messages = async () => ({ data: [tool("read", { path: join(directory, "report", "out") })], cursor: {} })
  expect(await sessionFile(directory, "parent", source)).toBeUndefined()
  expect(await preferredFile(directory, "parent", source)).toContain("report/out")
  source.messages = async () => { throw new Error("must not fetch on home screen") }
  expect(await preferredFile(directory, undefined, source)).toContain("report/out")
})

test("rejects pagination loops instead of silently falling back", async () => {
  const source: Source = {
    async messages() { return { data: [], cursor: { next: "loop" } } },
    async children() { return { data: [], cursor: {} } },
  }
  await expect(sessionFile("/missing/opencode", "parent", source)).rejects.toThrow("Repeated pagination cursor")
})
