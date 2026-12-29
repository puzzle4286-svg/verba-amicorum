// Day/week maths in the mailbox owner's local time.
// `offset` is minutes east of UTC (e.g. Berlin winter = 60).

export const MIN = 60_000;
export const DAY = 86_400_000;

export function clampOffset(n: unknown): number {
  const v = typeof n === "number" ? n : Number(n);
  if (!Number.isFinite(v)) return 0;
  return Math.max(-840, Math.min(840, Math.round(v)));
}

/** Days since 1970-01-01 in the owner's local time. */
export function localDay(nowMs: number, offset: number): number {
  return Math.floor((nowMs + offset * MIN) / DAY);
}

/** UTC ms of local midnight today. */
export function dayStartUtc(nowMs: number, offset: number): number {
  return localDay(nowMs, offset) * DAY - offset * MIN;
}

/** Monday-based week number. 1970-01-01 was a Thursday, so Monday = day 7w-3. */
export function weekIndex(nowMs: number, offset: number): number {
  return Math.floor((localDay(nowMs, offset) + 3) / 7);
}

/** UTC ms when the next week (Monday 00:00 local) starts. */
export function nextWeekStartUtc(nowMs: number, offset: number): number {
  const w = weekIndex(nowMs, offset);
  return ((w + 1) * 7 - 3) * DAY - offset * MIN;
}
