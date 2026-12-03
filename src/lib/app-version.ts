/** `1.2.3`: app_config's check on min_supported_app_version, each part at most nine digits. */
export const APP_VERSION_PATTERN = /^\d{1,9}\.\d{1,9}\.\d{1,9}$/;

/**
 * Negative when `a` is older than `b`, positive when newer, 0 when equal.
 * Both are `1.2.3` (APP_VERSION_PATTERN); parts compare as numbers, so 1.10.0
 * is newer than 1.9.0.
 */
export function compareVersions(a: string, b: string): number {
  const left = a.split(".").map(Number);
  const right = b.split(".").map(Number);
  for (let part = 0; part < 3; part += 1) {
    const difference = (left[part] ?? 0) - (right[part] ?? 0);
    if (difference !== 0) return difference;
  }
  return 0;
}

/**
 * True when saving `next` asks every older app to update: a version set where
 * there was none, or a newer one. Clearing it, or lowering it, asks nobody.
 */
export function raisesMinimumVersion(saved: string | null, next: string | null): boolean {
  if (!next) return false;
  if (!saved) return true;
  return compareVersions(next, saved) > 0;
}
