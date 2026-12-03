import type { EpisodeSummary, FreeCountChange } from "@/types/series";

// The two rules the series editor shows and the server enforces, in one place
// so the screen and the action cannot disagree. Pure.

export type ChecklistItem = {
  key: "poster" | "readyEpisode" | "freeFirstEpisode";
  label: string;
  done: boolean;
  /** What is missing, for the card's row. Empty when done. */
  missing: string;
  /** The same, as the end of "Still needed: …". */
  need: string;
};

/** What a series needs before it can be published (architecture § 14.2). */
export function publishChecklist(
  hasPoster: boolean,
  episodes: EpisodeSummary[],
): ChecklistItem[] {
  const first = episodes.find((episode) => episode.number === 1);
  const hasReady = episodes.some((episode) => episode.hasReadyVideo);
  const firstIsFree = first?.access === "free";

  return [
    {
      key: "poster",
      label: "Poster",
      done: hasPoster,
      missing: hasPoster ? "" : "No poster yet.",
      need: "a poster",
    },
    {
      key: "readyEpisode",
      label: "At least one ready episode",
      done: hasReady,
      missing: hasReady ? "" : "No episode has a ready video yet.",
      need: "an episode with a ready video",
    },
    {
      key: "freeFirstEpisode",
      label: "Episode 1 is free",
      done: firstIsFree,
      missing: firstIsFree
        ? ""
        : first
          ? "Episode 1 is locked."
          : "There is no episode 1 yet.",
      need: "a free episode 1",
    },
  ];
}

/**
 * The episodes whose access differs from a free count's rule: numbered up to it
 * free, above it locked. Nothing changes them but the admin's own choice
 * (architecture § 14.5).
 */
export function freeCountChanges(
  freeCount: number,
  episodes: EpisodeSummary[],
): FreeCountChange[] {
  return episodes.flatMap((episode) => {
    const access = episode.number <= freeCount ? "free" : "locked";
    return access === episode.access
      ? []
      : [{ id: episode.id, number: episode.number, access }];
  });
}
