// Shared pure machinery for prepaid credit balances: types, metadata,
// formatting, tones, option parsing, and Desktop pill summaries. Keeps
// Node/Bun built-ins out so the Desktop GUI bundle can import it cleanly.

export interface ExpiringCredits {
  amountUSD: number
  expiresAt: number
}

export interface Credits {
  balanceUSD: number
  expiring: ExpiringCredits[]
}

export interface ProviderMeta {
  id: string
  label: string
  billingURL: string
}

// A provider knows where its key and balance come from. getKey returns
// undefined when the key is missing, which makes the provider quiet.
export interface Provider extends ProviderMeta {
  getKey: () => string | undefined
  fetch: (key: string, signal?: AbortSignal) => Promise<Credits | undefined>
}

export interface ProviderState {
  credits?: Credits
  failed?: boolean
  lastGoodAt?: number
}

export interface CreditsSnapshot {
  intervalMs: number
  providers: Record<string, ProviderState>
}

export const PROVIDER_META: readonly ProviderMeta[] = [
  { id: "openrouter", label: "OpenRouter", billingURL: "https://openrouter.ai/credits" },
  { id: "exa", label: "Exa", billingURL: "https://dashboard.exa.ai/billing" },
]

export const PROVIDER_IDS: readonly string[] = PROVIDER_META.map((item) => item.id)

export function providerMeta(id: string): ProviderMeta | undefined {
  return PROVIDER_META.find((item) => item.id === id)
}

// The balances can lag recent usage, so polling more often than every five
// minutes adds requests without adding accuracy.
export const DEFAULT_INTERVAL_MINUTES = 5

// A balance at or below this many dollars turns the line amber. Zero or less
// always turns it red.
export const DEFAULT_WARN_BELOW = 5

// A balance older than this many poll intervals no longer comes from the
// provider's answer, so lines mark it stale. One failed poll can be a
// timeout; three missed polls mean the source is done answering.
export const STALE_AFTER_POLLS = 3

// The footer placement shows only the providers the option names: the plugin
// opts into nothing on its own. The sidebar shows every provider with a key
// unless the option narrows it.
export const DEFAULT_FOOTER: readonly string[] = []

// Only an expiry within this horizon gets its own line.
const EXPIRY_HORIZON_MS = 30 * 24 * 60 * 60 * 1000

const TIMEOUT_MS = 10_000

export function numberOption(options: unknown, name: string, fallback: number): number {
  const value = (options as Record<string, unknown> | undefined)?.[name]
  return typeof value === "number" && Number.isFinite(value) ? value : fallback
}

// Under one minute the poll outruns the lag of the balances.
export function intervalMsFromOptions(options: unknown): number {
  return Math.max(60_000, numberOption(options, "intervalMinutes", DEFAULT_INTERVAL_MINUTES) * 60_000)
}

export function warnBelowFromOptions(options: unknown): number {
  return numberOption(options, "warnBelow", DEFAULT_WARN_BELOW)
}

// Combines the caller's abort signal with a timeout.
export function withTimeout(signal: AbortSignal | undefined, ms: number): AbortSignal | undefined {
  if (typeof AbortSignal.timeout !== "function") return signal
  const timeout = AbortSignal.timeout(ms)
  if (!signal) return timeout
  if (typeof AbortSignal.any !== "function") return timeout
  return AbortSignal.any([signal, timeout])
}

// `$412.37` for a positive balance, `-$1.25` for a negative one.
export function creditsText(balance: number): string {
  return balance < 0 ? `-$${Math.abs(balance).toFixed(2)}` : `$${balance.toFixed(2)}`
}

export type Tone = "normal" | "warn" | "error"
export type PillTone = "warning" | "danger"

export function tone(balance: number, warnBelow: number): Tone {
  if (balance <= 0) return "error"
  if (balance <= warnBelow) return "warn"
  return "normal"
}

export function toPillTone(level: Tone): PillTone | undefined {
  if (level === "error") return "danger"
  if (level === "warn") return "warning"
  return undefined
}

export function worstPillTone(tones: readonly (PillTone | undefined)[]): PillTone | undefined {
  let worst: PillTone | undefined
  for (const item of tones) {
    if (item === "danger") return "danger"
    if (item === "warning") worst = "warning"
  }
  return worst
}

// True when the last refresh is older than the stale horizon. A missing
// timestamp means no refresh has happened, so nothing can be stale yet.
export function isStale(lastGoodAt: number | undefined, now: number, intervalMs: number): boolean {
  if (lastGoodAt === undefined) return false
  return now - lastGoodAt > intervalMs * STALE_AFTER_POLLS
}

// The soonest expiry that is still in the future and inside the horizon.
export function expiringSoon(credits: Credits, now: number, horizonMs = EXPIRY_HORIZON_MS): ExpiringCredits | undefined {
  return credits.expiring.find((item) => item.expiresAt > now && item.expiresAt - now <= horizonMs)
}

// `$20.00 expires 1 Feb`, in the terminal's time zone.
export function expiryText(item: ExpiringCredits): string {
  return `${creditsText(item.amountUSD)} expires ${new Date(item.expiresAt).toLocaleDateString("en-GB", { day: "numeric", month: "short" })}`
}

// Normalizes a placement option to the known provider ids, in their canonical
// order, without duplicates. `*` stands for every provider. When the option is
// missing or not an array, the caller's fallback takes its place, so each
// placement decides its own default.
export function providerList(option: unknown, all: readonly string[], fallback: readonly string[] = []): string[] {
  const wanted = Array.isArray(option) ? option : fallback
  if (wanted.includes("*")) return [...all]
  const chosen = wanted.filter((id): id is string => typeof id === "string" && all.includes(id))
  return all.filter((id) => chosen.includes(id))
}

// The request timeout that provider fetches pass on with their signal.
export function fetchTimeout(signal: AbortSignal | undefined, timeoutMs = TIMEOUT_MS): AbortSignal | undefined {
  return withTimeout(signal, timeoutMs)
}

export interface PillRowData {
  id: string
  label: string
  detail: string
  billingURL: string
  tone?: PillTone
  unavailable: boolean
}

export interface PillPresentation {
  label: string
  tone?: PillTone
  rows: PillRowData[]
}

export function buildPillPresentation(
  snapshot: CreditsSnapshot | undefined,
  ids: readonly string[],
  warnBelow: number,
  now: number,
): PillPresentation | undefined {
  if (!snapshot) return undefined

  const rows: PillRowData[] = []
  const capsuleSegments: { text: string; stale: boolean }[] = []

  for (const id of ids) {
    const meta = providerMeta(id)
    const state = snapshot.providers[id]
    if (!meta || !state || (!state.credits && !state.failed)) continue

    if (state.credits) {
      const stale = isStale(state.lastGoodAt, now, snapshot.intervalMs)
      const soon = expiringSoon(state.credits, now)
      const detailParts = [`${creditsText(state.credits.balanceUSD)} left`]
      if (soon) detailParts.push(expiryText(soon))
      if (stale) detailParts.push("stale")
      rows.push({
        id,
        label: meta.label,
        detail: detailParts.join(" · "),
        billingURL: meta.billingURL,
        tone: toPillTone(tone(state.credits.balanceUSD, warnBelow)),
        unavailable: false,
      })
      capsuleSegments.push({
        text: `${meta.label} ${creditsText(state.credits.balanceUSD)}`,
        stale,
      })
    } else {
      rows.push({
        id,
        label: meta.label,
        detail: "unavailable",
        billingURL: meta.billingURL,
        unavailable: true,
      })
      capsuleSegments.push({
        text: `${meta.label} unavailable`,
        stale: false,
      })
    }
  }

  if (rows.length === 0) return undefined

  const single = rows.length === 1 && !rows[0]!.unavailable
  const anyStale = capsuleSegments.some((segment) => segment.stale)
  const label = single
    ? `${capsuleSegments[0]!.text} left${anyStale ? " · stale" : ""}`
    : `${capsuleSegments.map((segment) => segment.text).join(" · ")}${anyStale ? " · stale" : ""}`

  return {
    label,
    tone: worstPillTone(rows.map((row) => row.tone)),
    rows,
  }
}

export function formatRefreshToast(
  snapshot: CreditsSnapshot | undefined,
  ids: readonly string[],
  now: number,
): string {
  const presentation = buildPillPresentation(snapshot, ids, DEFAULT_WARN_BELOW, now)
  if (!presentation) return "No provider credit keys configured"
  return presentation.rows.map((row) => `${row.label} ${row.detail}`).join(" · ")
}
