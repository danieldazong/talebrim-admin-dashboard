// Slugs for series and tags. Pure: no React, no database.

export const MAX_SLUG_LENGTH = 60;

/** The series table's own check (migration 20261202080331). */
export const SLUG_PATTERN = /^[a-z0-9]+(-[a-z0-9]+)*$/;

/**
 * "Fated to the Alpha's Rival" → "fated-to-the-alphas-rival".
 *
 * Accents and apostrophes come off, and every other run of characters becomes
 * one hyphen. Empty when the text has no Latin letter or digit: the caller
 * decides what to do then, because the database refuses an empty slug.
 */
export function slugFrom(text: string): string {
  const slug = text
    .normalize("NFKD")
    .replace(/[\p{Mark}'’]/gu, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");

  if (slug.length <= MAX_SLUG_LENGTH) return slug;

  // Cut between words when there are any.
  const end = slug.lastIndexOf("-", MAX_SLUG_LENGTH);
  return slug.slice(0, end > 0 ? end : MAX_SLUG_LENGTH);
}

/** The nth slug to try: "moon-bride", then "moon-bride-2", "moon-bride-3"… */
export function slugCandidate(base: string, n: number): string {
  if (n === 1) return base;
  const suffix = `-${n}`;
  const room = MAX_SLUG_LENGTH - suffix.length;
  return `${base.slice(0, room).replace(/-+$/, "")}${suffix}`;
}
