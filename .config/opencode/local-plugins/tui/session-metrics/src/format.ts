import type { aggregate } from "./metrics"

// Durations above a day read as days, so a weekly reset doesn't show as 168.0h.
export const duration = (ms: number) => ms >= 86_400_000 ? `${(ms / 86_400_000).toFixed(1)}d` : ms >= 3_600_000 ? `${(ms / 3_600_000).toFixed(1)}h` : ms >= 60_000 ? `${Math.floor(ms / 60_000)}m` : `${Math.floor(ms / 1000)}s`
export const percent = (value: number | undefined) => value === undefined ? "unavailable" : `${value.toFixed(0)}%`

// Which detail view an indicator opens when clicked.
export type Indicator = "compaction" | "cache" | "timing" | "allowance"

// How loudly a segment speaks. The footer keeps the muted tone unless the
// segment needs attention.
export type SegmentTone = "normal" | "warn" | "error"

export interface Segment { kind: Indicator; text: string; tone?: SegmentTone; url?: string }

// The footer shows the timing and, for Go or OpenRouter sessions, the account
// status. Compaction and cache stay in the sidebar and the details.
export function segments(active: number, extra?: { text: string; tone?: SegmentTone; url?: string }): Segment[] {
  const items: Segment[] = active >= 1000 ? [{ kind: "timing", text: `active ${duration(active)}` }] : []
  // The account status goes last, so a narrow footer drops it before the timing.
  if (extra) items.push({ kind: "allowance", text: extra.text, tone: extra.tone, url: extra.url })
  return items
}

export const join = (items: readonly Segment[]) => items.map((item) => item.text).join(" · ")

// Drops trailing indicators until the rest fit.
export function fit(items: readonly Segment[], width: number): Segment[] {
  const output = [...items]
  while (output.length && Bun.stringWidth(join(output)) > width) output.pop()
  return output
}

type Total = ReturnType<typeof aggregate>

export const TIMING_NOTE = "Recorded intervals, not billing time. Overlaps are merged for wall time. Summed execution excludes subagent delegation waits. Tool durations may include permission/question waits. Earlier retry attempts and compaction generation time may be absent."
export const CACHE_NOTE = "Reuse = cache reads / (uncached input + cache reads + cache writes). Providers can omit cache counters, which OpenCode normalizes to zero. Zero-only histories are unavailable; mixed-provider totals may understate reuse."

export const timingText = (total: Total) =>
  `Active wall time ${duration(total.active)}\nModel wall time ${duration(total.modelTime)}\nTool wall time ${duration(total.toolTime)}\nDelegation wait ${duration(total.delegateTime)}\nSummed execution ${duration(total.summed)}`

export const cacheText = (total: Total) =>
  `Reported cache reuse ${percent(total.cache.percent)}\nRead ${total.cache.read.toLocaleString()} · write ${total.cache.write.toLocaleString()} tokens\nInput coverage ${total.cache.reported}/${total.cache.requests} completed requests`
