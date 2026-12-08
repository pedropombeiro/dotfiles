// Shared machinery for prepaid credit balances: types, formatting, tones, URL
// opening, and option parsing. Provider modules turn their API payload into
// Credits and describe where their key and balance come from.

export interface ExpiringCredits {
  amountUSD: number
  expiresAt: number
}

export interface Credits {
  balanceUSD: number
  expiring: ExpiringCredits[]
}

// A provider knows where its key and balance come from. getKey returns
// undefined when the key is missing, which makes the provider quiet.
export interface Provider {
  id: string
  label: string
  billingURL: string
  getKey: () => string | undefined
  fetch: (key: string, signal?: AbortSignal) => Promise<Credits | undefined>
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

export function tone(balance: number, warnBelow: number): Tone {
  if (balance <= 0) return "error"
  if (balance <= warnBelow) return "warn"
  return "normal"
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

type Spawn = (cmd: string[], options?: { stdout?: "ignore"; stderr?: "ignore" }) => unknown

// Opens a URL in the desktop browser. False means there was no browser to
// send it to, such as a TUI over SSH, so the caller can show the URL instead.
export function openURL(url: string, spawn: Spawn = (cmd, options) => Bun.spawn(cmd, options)): boolean {
  const open = process.platform === "darwin" ? "open" : process.platform === "linux" ? "xdg-open" : undefined
  if (!url || !open) return false
  try {
    spawn([open, url], { stdout: "ignore", stderr: "ignore" })
    return true
  } catch {
    return false
  }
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
