import type { Database } from "@/types/database";

// Row shapes come from the generated types (types/database.ts, never
// hand-edited). These are what the series and tag screens render.
type SeriesRow = Database["public"]["Tables"]["series"]["Row"];
type EpisodeRow = Database["public"]["Tables"]["episodes"]["Row"];
type TagRow = Database["public"]["Tables"]["tags"]["Row"];

export type SeriesStatus = SeriesRow["status"];

// `text` columns with a check constraint, which the generator can only type as
// `string`. Each union restates its constraint (migration 20261202080331).
export type ReleaseStatus = "ongoing" | "complete";
export type TagKind = "genre" | "trope";
export type EpisodeAccess = "free" | "locked";

/** The row keeps a poster's path and its size in pixels, and nothing else. */
export type Poster = {
  url: string;
  width: SeriesRow["poster_width"];
  height: SeriesRow["poster_height"];
};

export type SeriesListRow = {
  id: SeriesRow["id"];
  title: SeriesRow["title"];
  status: SeriesStatus;
  poster: Poster | null;
  /** `ready` counts the episodes whose current video is ready to play. */
  episodes: { ready: number; total: number };
  freeEpisodes: number;
  coinsPerEpisode: SeriesRow["coins_per_episode"];
  publishedAt: SeriesRow["published_at"];
};

export type SeriesTag = {
  id: TagRow["id"];
  label: TagRow["label"];
  kind: TagKind;
  isActive: TagRow["is_active"];
};

export type Tag = SeriesTag & {
  slug: TagRow["slug"];
  sort: TagRow["sort"];
  seriesCount: number;
};

export type Series = {
  id: SeriesRow["id"];
  title: SeriesRow["title"];
  slug: SeriesRow["slug"];
  logline: string;
  synopsis: string;
  status: SeriesStatus;
  poster: Poster | null;
  /** In the series' own order. The first active one is its main tag. */
  tags: SeriesTag[];
  originalLanguage: SeriesRow["original_language"];
  isDubbed: SeriesRow["is_dubbed"];
  audioLanguage: SeriesRow["audio_language"];
  productionType: SeriesRow["production_type"];
  releaseStatus: ReleaseStatus;
  featureRank: SeriesRow["feature_rank"];
  coinsPerEpisode: SeriesRow["coins_per_episode"];
  freeEpisodeCount: SeriesRow["free_episode_count"];
  publishedAt: SeriesRow["published_at"];
};

/** What the publish checklist and the free-count review need of an episode. */
export type EpisodeSummary = {
  id: EpisodeRow["id"];
  number: EpisodeRow["number"];
  access: EpisodeAccess;
  hasReadyVideo: boolean;
};

/** An episode whose access differs from the free count, and what it would become. */
export type FreeCountChange = {
  id: EpisodeRow["id"];
  number: EpisodeRow["number"];
  access: EpisodeAccess;
};
