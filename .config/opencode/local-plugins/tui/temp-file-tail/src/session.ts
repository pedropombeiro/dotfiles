import { readdir, realpath, stat } from "node:fs/promises"
import { basename, isAbsolute, join, relative, resolve, sep } from "node:path"
import { latestFile } from "./tail"

interface Tool {
  type: string
  name?: string
  state?: { status?: string; input?: Record<string, unknown> }
}
export interface Message { content?: Tool[] }
interface Page<T> { data: T[]; cursor: { next?: string | null } }
export interface Source {
  messages(id: string, cursor?: string): Promise<Page<Message>>
  children(id: string, cursor?: string): Promise<Page<{ id: string }>>
}

function stripHeredocs(command: string): string {
  const lines = command.split("\n")
  const out: string[] = []
  let delimiter: string | undefined
  let stripTabs = false
  for (const line of lines) {
    if (delimiter !== undefined) {
      const check = stripTabs ? line.replace(/^\t+/, "") : line
      if (check === delimiter) delimiter = undefined
      continue
    }
    const match = line.match(/(?:^|[^<])<<(-?)\s*(?:"([^"]+)"|'([^']+)'|([A-Za-z_][A-Za-z0-9_]*))(?=\s|$|[;&|)])/)
    if (match) {
      out.push(line.slice(0, match.index! + (match[0].startsWith("<<") ? 0 : 1)))
      stripTabs = match[1] === "-"
      delimiter = match[2] ?? match[3] ?? match[4]
      continue
    }
    out.push(line)
  }
  return out.join("\n")
}

function unquote(raw: string): string {
  return raw.replace(/"((?:\\.|[^"\\])*)"|'([^']*)'/g, (_, double, single) =>
    single ?? double.replace(/\\(["\\$`])/g, (_, ch) => ch),
  )
}

// This deliberately recognizes common shell writes, not arbitrary shell programs.
// Quoted tokens stay intact; only unquoted operators split commands.
function shellWrites(command: string): string[] {
  const variables = new Map<string, string>()
  const expand = (value: string): string =>
    value.replace(/\$\{([A-Za-z_][A-Za-z0-9_]*)(?:%\/|:-[^}]*)?\}|\$([A-Za-z_][A-Za-z0-9_]*)/g, (match, braced, plain) => {
      const name = braced ?? plain
      if (name === "TMPDIR") return "$TMPDIR"
      return variables.get(name) ?? match
    })
  const paths: string[] = []
  const cleaned = stripHeredocs(command)
    .replace(/\\\n/g, " ")
    .replace(/<<<\s*(?:"(?:\\.|[^"\\])*"|'[^']*'|[^\s;&|<>()]+)/g, " ")
    .replace(/[<>]\([^()]*\)/g, " ")
    .replace(/\$\(\s*mktemp\b([^)\n]*)\)/g, (_, rest: string) => {
      const args = [...rest.matchAll(/(?:"(?:\\.|[^"\\])*"|'[^']*'|[^\s"']+)+/g)]
        .map(([raw]) => unquote(raw))
        .filter((arg) => !arg.startsWith("-"))
      const template = args.at(-1) ?? "$TMPDIR/tmp.XXXXXX"
      paths.push(template)
      return JSON.stringify(template)
    })
  const items = [
    ...cleaned.matchAll(
      /(?:\d*|&)>+&\d+|(?:\d*|&)>+|\d*<+|[;&|()]+|\n|(?:"(?:\\.|[^"\\])*"|'[^']*'|[^\s;&|<>()"']+)+/g,
    ),
  ].map(([raw]) => ({ raw, value: unquote(raw) }))
  let logAssignments: string[] = []
  let args: string[] = []
  const flush = () => {
    const name = basename(args[0] ?? "")
    const operands = args.slice(1).filter((arg) => !arg.startsWith("-"))
    // Log destinations are often passed into a script rather than redirected here.
    // Only count assignments on executable commands, not a standalone declaration.
    if (args.length && name !== "export") paths.push(...logAssignments)
    if (["tee", "touch", "mkdir", "mktemp"].includes(name)) paths.push(...operands)
    if (["cp", "mv", "install"].includes(name) && operands.length >= 2) paths.push(operands.at(-1)!)
    args = []
    logAssignments = []
  }
  for (let i = 0; i < items.length; i++) {
    const entry = items[i]!
    if (/^[;&|()]+$/.test(entry.raw) || entry.raw === "\n") { flush(); continue }
    if (/^(?:\d*|&)>+&\d+$/.test(entry.raw)) continue
    if (/^(?:\d*|&)>+$/.test(entry.raw)) {
      const target = items[++i]
      if (target && !target.raw.startsWith("&")) paths.push(expand(target.value))
      continue
    }
    if (/^\d*<+$/.test(entry.raw)) {
      i++
      continue
    }
    const assignment = entry.value.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s)
    if (assignment && (!args.length || args[0] === "export")) {
      const name = assignment[1]!
      const value = expand(assignment[2]!)
      if (!value.startsWith("$(") && !value.startsWith("`")) {
        variables.set(name, value)
        // Explicit log variables on a command invocation associate its output.
        if (/^[A-Z_]*LOG$/.test(name)) logAssignments.push(value)
      }
      continue
    }
    args.push(expand(entry.value))
  }
  flush()
  return paths.map(expand).filter((path) => path !== "/dev/null")
}

export function writtenPaths(message: Message): string[] {
  const paths: string[] = []
  for (const tool of message.content ?? []) {
    if (tool.type !== "tool" || !["running", "completed"].includes(tool.state?.status ?? "")) continue
    const input = tool.state?.input ?? {}
    const name = tool.name?.replace(/^functions\./, "")
    if (["write", "edit"].includes(name ?? "")) {
      const path = input.path ?? input.file_path ?? input.filePath
      if (typeof path === "string") paths.push(path)
    }
    if (["patch", "apply_patch"].includes(name ?? "")) {
      const patch = input.patchText ?? input.patch
      if (typeof patch === "string") {
        for (const match of patch.matchAll(/^\*\*\* (?:Add File|Update File|Move to): (.+)$/gm)) paths.push(match[1]!)
      }
    }
    if (["shell", "bash"].includes(name ?? "") && typeof input.command === "string") {
      for (const path of shellWrites(input.command)) {
        paths.push(!isAbsolute(path) && !path.startsWith("$") && typeof input.workdir === "string" ? resolve(input.workdir, path) : path)
      }
    }
  }
  return paths
}

async function pages<T>(load: (cursor?: string) => Promise<Page<T>>): Promise<T[]> {
  const values: T[] = []
  const seen = new Set<string>()
  let cursor: string | undefined
  for (let page = 0; page < 1000; page++) {
    const result = await load(cursor)
    values.push(...result.data)
    if (!result.cursor.next) return values
    if (seen.has(result.cursor.next)) throw new Error("Repeated pagination cursor")
    cursor = result.cursor.next
    seen.add(cursor)
  }
  throw new Error("Session history exceeds the pagination limit")
}

async function expandCandidates(rawPath: string): Promise<string[]> {
  if (!/X{3,}/.test(rawPath)) {
    const resolved = await realpath(rawPath).catch(() => undefined)
    return resolved ? [resolved] : []
  }
  const parts = rawPath.split(sep).filter(Boolean)
  let current = [sep]
  for (const part of parts) {
    const next: string[] = []
    if (!/X{3,}/.test(part)) {
      for (const base of current) next.push(join(base, part))
      current = next
      continue
    }
    const pattern = new RegExp(`^${part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/X{3,}/g, (match) => `[A-Za-z0-9._-]{${match.length}}`)}$`)
    for (const base of current) {
      const entries = await readdir(base).catch(() => [])
      for (const name of entries) {
        if (pattern.test(name)) next.push(join(base, name))
      }
    }
    current = next
    if (!current.length) return []
  }
  const resolved = await Promise.all(current.map((path) => realpath(path).catch(() => undefined)))
  return resolved.filter((path): path is string => Boolean(path))
}

export async function sessionFile(directory: string, sessionID: string, source: Source): Promise<string | undefined> {
  // Session writes may live directly in TMPDIR; only the global fallback is
  // restricted to its opencode subdirectory.
  const temporary = resolve(directory, "..")
  const root = await realpath(temporary).catch(() => temporary)
  const contains = (path: string) => {
    const suffix = relative(root, path)
    return suffix !== ".." && !suffix.startsWith(`..${sep}`) && !isAbsolute(suffix)
  }
  const queue = [sessionID]
  const visited = new Set<string>()
  const candidates = new Set<string>()
  while (queue.length) {
    const id = queue.shift()!
    if (visited.has(id)) continue
    visited.add(id)
    const [messages, children] = await Promise.all([
      pages((cursor) => source.messages(id, cursor)),
      pages((cursor) => source.children(id, cursor)),
    ])
    queue.push(...children.map((child) => child.id))
    for (const message of messages) {
      for (const raw of writtenPaths(message)) {
        const expanded = raw.replace(/^\$(?:TMPDIR|\{TMPDIR(?:%\/|:-[^}]*)?\})\/?(?=\/|$)/, `${temporary}/`).replace(/\/+/g, "/")
        if (!isAbsolute(expanded)) continue
        for (const path of await expandCandidates(expanded)) {
          if (contains(path)) candidates.add(path)
        }
      }
    }
  }
  let latest: { path: string; mtime: number } | undefined
  for (const candidate of candidates) {
    try {
      const info = await stat(candidate)
      const path = info.isDirectory() ? await latestFile(candidate) : info.isFile() ? candidate : undefined
      if (!path) continue
      const mtime = (await stat(path)).mtimeMs
      if (!latest || mtime > latest.mtime || (mtime === latest.mtime && path < latest.path)) latest = { path, mtime }
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error
    }
  }
  return latest?.path
}

export async function preferredFile(directory: string, sessionID: string | undefined, source: Source): Promise<string | undefined> {
  return (sessionID ? await sessionFile(directory, sessionID, source) : undefined) ?? await latestFile(directory)
}
