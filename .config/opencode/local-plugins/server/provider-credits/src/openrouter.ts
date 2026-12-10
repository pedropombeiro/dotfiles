import { Database } from "bun:sqlite"
import { readFileSync } from "node:fs"
import { fetchTimeout, type CreditBudget, type Credits, type Provider } from "./credits"

// OpenRouter bills a prepaid balance, and its key endpoint publishes every
// budget a key's requests run under.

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

function resetInterval(value: unknown): "daily" | "weekly" | "monthly" | null {
  return value === "daily" || value === "weekly" || value === "monthly" ? value : null
}

// ISO 8601, such as `2026-12-11T00:00:00.000Z`, as epoch milliseconds. Null
// when the field is missing or unreadable.
function resetsAt(value: unknown): number | null {
  if (typeof value !== "string" || value === "") return null
  const ms = Date.parse(value)
  return Number.isFinite(ms) ? ms : null
}

// One budget from the key payload. Undefined drops entries the API filled
// with unusable numbers.
export function parseBudget(value: unknown): CreditBudget | undefined {
  if (!value || typeof value !== "object") return undefined
  const record = value as Record<string, unknown>
  if (typeof record.scope !== "string" || record.scope === "") return undefined
  if (typeof record.limit_usd !== "number" || !Number.isFinite(record.limit_usd)) return undefined
  if (typeof record.remaining_usd !== "number" || !Number.isFinite(record.remaining_usd)) return undefined
  return {
    scope: record.scope,
    limitUSD: record.limit_usd,
    remainingUSD: record.remaining_usd,
    resetInterval: resetInterval(record.reset_interval),
    resetsAt: resetsAt(record.resets_at),
  }
}

function parseBudgets(value: unknown): CreditBudget[] {
  if (!Array.isArray(value)) return []
  return value.map(parseBudget).filter((item): item is CreditBudget => item !== undefined)
}

// The tightest allowance the key can still spend, with the ceiling it counts
// against. Undefined means the payload reports no usable numbers. The
// effective budget comes first: it is the cap that blocks requests first, so
// its remaining beats the key's own limit. `usage` is the key's lifetime
// total, so subtracting it from a limit only fits a key whose usage never
// reset; `limit_remaining` is the API's own period-aware remaining.
export function parseKey(payload: unknown): Credits | undefined {
  if (!payload || typeof payload !== "object") return undefined
  const data = (payload as Record<string, unknown>).data
  if (!data || typeof data !== "object") return undefined
  const record = data as Record<string, unknown>
  const budgets = parseBudgets(record.budgets)
  const shared = budgets.length > 0 ? { budgets } : {}
  const effective = parseBudget(record.effective_budget)
  if (effective) {
    return {
      balanceUSD: effective.remainingUSD,
      expiring: [],
      ceilingUSD: effective.limitUSD,
      ...(effective.resetsAt !== null ? { resetsAt: effective.resetsAt, resetInterval: effective.resetInterval } : {}),
      ...shared,
    }
  }
  if (typeof record.limit_remaining === "number" && Number.isFinite(record.limit_remaining)) {
    const ceiling = typeof record.limit === "number" && Number.isFinite(record.limit) ? { ceilingUSD: record.limit } : {}
    return { balanceUSD: record.limit_remaining, expiring: [], ...ceiling, ...shared }
  }
  if (typeof record.limit !== "number" || !Number.isFinite(record.limit)) return undefined
  const usage = typeof record.usage === "number" && Number.isFinite(record.usage) ? record.usage : 0
  return { balanceUSD: record.limit - usage, expiring: [], ceilingUSD: record.limit, ...shared }
}

// Reads the unused balance. Undefined means the API refused, the answer
// holds no numbers, or the request failed, so the caller keeps the last good
// value. The account credits endpoint comes first; keys that may not read it,
// such as budget keys, fall back to their own budgets and limit.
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
    return parseKey(await info.json())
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
