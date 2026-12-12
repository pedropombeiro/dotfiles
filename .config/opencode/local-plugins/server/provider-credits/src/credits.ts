// Shared pure machinery for prepaid credit balances: types, metadata,
// formatting, tones, option parsing, and Desktop pill summaries. Keeps
// Node/Bun built-ins out so the Desktop GUI bundle can import it cleanly.

export interface ExpiringCredits {
  amountUSD: number
  expiresAt: number
}

// One budget that enforcement checks against the balance: a cap, what it
// still has, and when its window rolls over. `scope` says which kind of cap
// it is, such as `workspace`, `member`, or `key_limit`.
export interface CreditBudget {
  scope: string
  limitUSD: number
  remainingUSD: number
  resetInterval: "daily" | "weekly" | "monthly" | null
  resetsAt: number | null
}

export interface Credits {
  balanceUSD: number
  expiring: ExpiringCredits[]
  // The cap the balance counts against, when the source names one.
  ceilingUSD?: number
  // When the binding cap's window rolls over, when the source names it.
  resetsAt?: number
  resetInterval?: "daily" | "weekly" | "monthly" | null
  // Every cap the source enforces, for the extended details.
  budgets?: CreditBudget[]
}

export interface ProviderMeta {
  id: string
  label: string
  billingURL: string
  // True when the provider serves the session's model, so its balance only
  // applies while the session's model runs on it. Providers without it, such
  // as a search service, apply to every session.
  modelScoped?: boolean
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
  { id: "openrouter", label: "OpenRouter", billingURL: "https://openrouter.ai/credits", modelScoped: true },
  { id: "exa", label: "Exa", billingURL: "https://dashboard.exa.ai/billing" },
]

export const PROVIDER_IDS: readonly string[] = PROVIDER_META.map((item) => item.id)

export function providerMeta(id: string): ProviderMeta | undefined {
  return PROVIDER_META.find((item) => item.id === id)
}

// The provider ids that apply to the session's model: flat billing, such as
// Exa, always applies; a model-scoped provider, such as OpenRouter, applies
// only while the session's model runs on it. An unknown id passes through, so
// the caller's own validation decides.
export function visibleForSession(ids: readonly string[], activeProviderID: string | undefined): string[] {
  return ids.filter((id) => {
    const meta = providerMeta(id)
    if (!meta?.modelScoped) return true
    return meta.id === activeProviderID
  })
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

// `$1.05 of $6.00`: the balance with the ceiling it counts against. Without
// a usable ceiling it is the plain balance.
export function creditsWithCeilingText(balance: number, ceiling?: number): string {
  if (ceiling === undefined || !Number.isFinite(ceiling) || ceiling <= 0) return creditsText(balance)
  return `${creditsText(balance)} of ${creditsText(ceiling)}`
}

// `resets 01:00` inside a day, `resets 22 Jan 01:00` beyond it, in the
// terminal's time zone.
export function resetText(resetsAt: number, now: number): string {
  const date = new Date(resetsAt)
  const time = date.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" })
  if (resetsAt - now <= 24 * 60 * 60 * 1000) return `resets ${time}`
  return `resets ${date.toLocaleDateString("en-GB", { day: "numeric", month: "short" })} ${time}`
}

// `just now`, `2m ago`, `3h ago`, `5d ago`. Undefined without a timestamp.
export function fetchedAgoText(lastGoodAt: number | undefined, now: number): string | undefined {
  if (lastGoodAt === undefined) return undefined
  const seconds = Math.max(0, Math.floor((now - lastGoodAt) / 1000))
  if (seconds < 60) return "just now"
  const minutes = Math.floor(seconds / 60)
  if (minutes < 60) return `${minutes}m ago`
  const hours = Math.floor(minutes / 60)
  if (hours < 24) return `${hours}h ago`
  return `${Math.floor(hours / 24)}d ago`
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
  // False marks a display-only row, such as a budget breakdown: the Desktop
  // part gives it no icon and no click.
  opensBilling?: boolean
}

export interface PillPresentation {
  label: string
  tone?: PillTone
  rows: PillRowData[]
}

// `key cap`, `daily`, `weekly`, `monthly`, or a short form of the scope, for
// one budget entry in the extended details.
function budgetWord(budget: CreditBudget): string {
  if (budget.scope === "key_limit") return "key cap"
  if (budget.scope === "api_key") return "api key"
  if (budget.scope === "member") return "member"
  if (budget.scope.startsWith("workspace_default")) return "guardrail"
  if (budget.scope === "workspace") return budget.resetInterval ?? "workspace"
  return budget.scope
}

// `Daily`, `Key cap`, `API key`, ... one budget's row label.
function budgetLabel(budget: CreditBudget): string {
  const word = budgetWord(budget)
  if (word === "api key") return "API key"
  return word.charAt(0).toUpperCase() + word.slice(1)
}

export function buildPillPresentation(
  snapshot: CreditsSnapshot | undefined,
  ids: readonly string[],
  warnBelow: number,
  now: number,
): PillPresentation | undefined {
  if (!snapshot) return undefined

  const rows: PillRowData[] = []
  const capsuleSegments: { label: string; balance: string; range: string; stale: boolean }[] = []

  for (const id of ids) {
    const meta = providerMeta(id)
    const state = snapshot.providers[id]
    if (!meta || !state || (!state.credits && !state.failed)) continue

    if (state.credits) {
      const stale = isStale(state.lastGoodAt, now, snapshot.intervalMs)
      const soon = expiringSoon(state.credits, now)
      const ago = fetchedAgoText(state.lastGoodAt, now)
      // A reset in the past belongs to a window the polled numbers predate,
      // so only a future reset time is worth showing.
      const reset = state.credits.resetsAt !== undefined && state.credits.resetsAt > now
        ? resetText(state.credits.resetsAt, now)
        : undefined
      const range = creditsWithCeilingText(state.credits.balanceUSD, state.credits.ceilingUSD)
      // The balance already shows in the pill's label, so the row carries
      // only the facts around it: a near expiry, the reset, and the data's
      // age. Stale shows on the label too.
      const detailParts: string[] = []
      if (soon) detailParts.push(expiryText(soon))
      if (reset) detailParts.push(reset)
      if (ago) detailParts.push(ago)
      rows.push({
        id,
        label: meta.label,
        detail: detailParts.join(" · "),
        billingURL: meta.billingURL,
        tone: toPillTone(tone(state.credits.balanceUSD, warnBelow)),
        unavailable: false,
      })
      if (state.credits.budgets && state.credits.budgets.length > 1) {
        state.credits.budgets.forEach((budget, index) => {
          rows.push({
            id: `${id}-budget-${index}`,
            label: budgetLabel(budget),
            detail: `${creditsText(budget.remainingUSD)} of ${creditsText(budget.limitUSD)}`,
            billingURL: meta.billingURL,
            unavailable: false,
            opensBilling: false,
          })
        })
      }
      capsuleSegments.push({
        label: meta.label,
        balance: creditsText(state.credits.balanceUSD),
        range,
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
        label: meta.label,
        balance: "unavailable",
        range: "unavailable",
        stale: false,
      })
    }
  }

  if (rows.length === 0) return undefined

  const single = capsuleSegments.length === 1 && !rows[0]!.unavailable
  const anyStale = capsuleSegments.some((segment) => segment.stale)
  const label = single
    ? `${capsuleSegments[0]!.label} ${capsuleSegments[0]!.range} left${anyStale ? " · stale" : ""}`
    : `${capsuleSegments.map((segment) => `${segment.label} ${segment.balance}`).join(" · ")}${anyStale ? " · stale" : ""}`

  return {
    label,
    tone: worstPillTone(rows.map((row) => row.tone)),
    rows,
  }
}

// One line per provider for the refresh toast: the balance, a near expiry,
// and the stale mark. The reset and the data's age stay in the pill menu,
// because a toast right after a refresh can only ever say `just now`.
export function formatRefreshToast(
  snapshot: CreditsSnapshot | undefined,
  ids: readonly string[],
  now: number,
): string {
  if (!snapshot) return "No provider credit keys configured"
  const parts: string[] = []
  for (const id of ids) {
    const meta = providerMeta(id)
    const state = snapshot.providers[id]
    if (!meta || !state?.credits) continue
    const segments = [`${creditsWithCeilingText(state.credits.balanceUSD, state.credits.ceilingUSD)} left`]
    const soon = expiringSoon(state.credits, now)
    if (soon) segments.push(expiryText(soon))
    if (isStale(state.lastGoodAt, now, snapshot.intervalMs)) segments.push("stale")
    parts.push(`${meta.label} ${segments.join(" · ")}`)
  }
  return parts.length > 0 ? parts.join(" · ") : "No provider credit keys configured"
}
