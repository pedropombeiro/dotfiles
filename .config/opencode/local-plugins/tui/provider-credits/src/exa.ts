import { fetchTimeout, type Credits, type ExpiringCredits, type Provider } from "./credits"

// Exa Team Management API. The endpoint needs a service key from the Service
// keys tab, which a team gets after Exa enables the Team Management API for
// it. The regular search API key is rejected with 401.

export const CREDITS_URL = "https://admin-api.exa.ai/team-management/credits"
export const EXA_BILLING_URL = "https://dashboard.exa.ai/billing"

// The unused part of the prepaid balance, in dollars, with the credits that
// expire, soonest first. Undefined means the payload has no usable balance.
export function parseCredits(payload: unknown): Credits | undefined {
  if (!payload || typeof payload !== "object") return undefined
  const record = payload as Record<string, unknown>
  if (typeof record.credits_usd !== "number" || !Number.isFinite(record.credits_usd)) return undefined
  let expiring: ExpiringCredits[] = []
  if (Array.isArray(record.expiring_credits)) {
    expiring = record.expiring_credits.flatMap((entry) => {
      if (!entry || typeof entry !== "object") return []
      const item = entry as Record<string, unknown>
      const amountUSD = typeof item.amount_usd === "number" && Number.isFinite(item.amount_usd) ? item.amount_usd : Number.NaN
      const expiresAt = typeof item.expires_at === "string" ? Date.parse(item.expires_at) : Number.NaN
      if (!Number.isFinite(amountUSD) || !Number.isFinite(expiresAt)) return []
      return [{ amountUSD, expiresAt }]
    })
    expiring.sort((left, right) => left.expiresAt - right.expiresAt)
  }
  return { balanceUSD: record.credits_usd, expiring }
}

// Reads the balance. Undefined means the request failed, was refused, or
// timed out, so the caller keeps the last good value.
export async function fetchCredits(key: string, signal?: AbortSignal, timeoutMs = 10_000): Promise<Credits | undefined> {
  try {
    const response = await fetch(CREDITS_URL, { headers: { "x-api-key": key }, signal: fetchTimeout(signal, timeoutMs) })
    if (!response.ok) return undefined
    return parseCredits(await response.json())
  } catch {
    return undefined
  }
}

export const exa: Provider = {
  id: "exa",
  label: "Exa",
  billingURL: EXA_BILLING_URL,
  getKey: () => process.env.EXA_SERVICE_KEY?.trim() || undefined,
  fetch: (key, signal) => fetchCredits(key, signal),
}
