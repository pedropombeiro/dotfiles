import { Database } from "bun:sqlite"
import { readFileSync } from "node:fs"
import { fetchTimeout, type Credits, type Provider } from "./credits"

// OpenRouter bills a prepaid balance, and its credits endpoint publishes both
// sides of it.

export const OPENROUTER_CREDITS_URL = "https://openrouter.ai/credits"
const CREDITS_API_URL = "https://openrouter.ai/api/v1/credits"
const KEY_API_URL = "https://openrouter.ai/api/v1/key"
const TIMEOUT_MS = 10_000

// Where OpenCode keeps its data, such as the credential store.
function dataDir(): string {
  const base = process.env.XDG_DATA_HOME?.trim() || `${process.env.HOME}/.local/share`
  return `${base}/opencode`
}

// The key from the server's credential store, where recent versions keep it.
function credentialKey(): string | undefined {
  try {
    const db = new Database(`${dataDir()}/opencode.db`, { readonly: true })
    try {
      const row = db.query("SELECT value FROM credential WHERE integration_id = ? AND active = 1 ORDER BY time_updated DESC LIMIT 1").get("openrouter") as { value?: string } | undefined
      return row?.value ? (JSON.parse(row.value) as { key?: string }).key : undefined
    } finally {
      db.close()
    }
  } catch {
    return undefined
  }
}

// The key from the auth file that older versions wrote.
function authFileKey(): string | undefined {
  try {
    const parsed = JSON.parse(readFileSync(`${dataDir()}/auth.json`, "utf8")) as { openrouter?: { key?: string } }
    return parsed.openrouter?.key
  } catch {
    return undefined
  }
}

// The key the OpenRouter requests already run on. The environment wins, since
// it is the visible source, then the credential store, then the auth file.
export function openRouterKey(): string | undefined {
  const env = process.env.OPENROUTER_API_KEY
  if (env) return env
  return credentialKey() ?? authFileKey()
}

// The unused part of the prepaid balance, in dollars. Undefined means the
// payload reports no usable numbers.
export function parseCredit(payload: unknown): Credits | undefined {
  if (!payload || typeof payload !== "object") return undefined
  const data = (payload as Record<string, unknown>).data
  if (!data || typeof data !== "object") return undefined
  const record = data as Record<string, unknown>
  if (typeof record.total_credits !== "number" || !Number.isFinite(record.total_credits)) return undefined
  if (typeof record.total_usage !== "number" || !Number.isFinite(record.total_usage)) return undefined
  const remaining = record.total_credits - record.total_usage
  return Number.isFinite(remaining) ? { balanceUSD: remaining, expiring: [] } : undefined
}

// The unused part of a key's spending limit, in dollars. Undefined means the
// key has no limit, so nothing is left to count. The API's own remaining is
// period-aware, so it comes first: `usage` is the key's lifetime total, and
// subtracting it from a daily limit only fits a key whose usage never reset.
export function parseKeyAllowance(payload: unknown): Credits | undefined {
  if (!payload || typeof payload !== "object") return undefined
  const data = (payload as Record<string, unknown>).data
  if (!data || typeof data !== "object") return undefined
  const record = data as Record<string, unknown>
  if (typeof record.limit_remaining === "number" && Number.isFinite(record.limit_remaining)) {
    return { balanceUSD: record.limit_remaining, expiring: [] }
  }
  if (typeof record.limit !== "number" || !Number.isFinite(record.limit)) return undefined
  const usage = typeof record.usage === "number" && Number.isFinite(record.usage) ? record.usage : 0
  return { balanceUSD: record.limit - usage, expiring: [] }
}

// Reads the unused balance. Undefined means the API refused, the answer
// holds no numbers, or the request failed, so the caller keeps the last good
// value. The account credits endpoint comes first; keys that may not read it,
// such as budget keys, fall back to their own limit.
export async function fetchOpenRouterCredit(key: string, signal?: AbortSignal, timeoutMs = TIMEOUT_MS): Promise<Credits | undefined> {
  const headers = { Authorization: `Bearer ${key}` }
  try {
    const credits = await fetch(CREDITS_API_URL, { headers, signal: fetchTimeout(signal, timeoutMs) })
    if (credits.ok) return parseCredit(await credits.json())
  } catch {
    return undefined
  }
  try {
    const info = await fetch(KEY_API_URL, { headers, signal: fetchTimeout(signal, timeoutMs) })
    if (!info.ok) return undefined
    return parseKeyAllowance(await info.json())
  } catch {
    return undefined
  }
}

export const openrouter: Provider = {
  id: "openrouter",
  label: "OpenRouter",
  billingURL: OPENROUTER_CREDITS_URL,
  getKey: openRouterKey,
  fetch: (key, signal) => fetchOpenRouterCredit(key, signal),
}
