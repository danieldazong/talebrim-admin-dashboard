// How long ago something happened, in the dashboard's short words (D14: the
// reports waiting on Home and in Moderation). Server-side, so the page and the
// browser draw the same words; the clock is read here, never in a component.

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

/** "35 min", "5 h", "2 d". */
export function ageLabel(iso: string, now = Date.now()): string {
  const elapsed = Math.max(0, now - Date.parse(iso));
  if (elapsed < HOUR) return `${Math.max(1, Math.floor(elapsed / MINUTE))} min`;
  if (elapsed < DAY) return `${Math.floor(elapsed / HOUR)} h`;
  return `${Math.floor(elapsed / DAY)} d`;
}

/** Older than the app's promise to a reporter: every report reviewed within 24 hours. */
export function olderThanADay(iso: string, now = Date.now()): boolean {
  return now - Date.parse(iso) > DAY;
}
