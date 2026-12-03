import type { SupabaseClient } from "@supabase/supabase-js";
import { storageUrl } from "@/lib/catalog-mappers";
import { fail, withRetry, type QueryResult } from "@/lib/queries";
import type { Database } from "@/types/database";
import type {
  EpisodeAccess,
  EpisodeSummary,
  Poster,
  ReleaseStatus,
  Series,
  SeriesListRow,
  Tag,
  TagKind,
} from "@/types/series";

// The micro-drama reads, apart from lib/queries.ts so D35 can delete the legacy
// ones alone. Same discipline: every read is retried on a transport failure and
// returns a QueryResult, so a failed read never looks like an empty one.

type Client = SupabaseClient<Database>;

/** The API answers at most this many rows, whatever is asked for. */
const PAGE_SIZE = 1_000;

// ---------------------------------------------------------------------------
// app_config
// ---------------------------------------------------------------------------

export type SeriesConfig = {
  defaultFreeEpisodes: number;
  defaultCoinsPerEpisode: number;
  posterCdnDomain: string;
};

/** The three values of app_config's one row that the series screens use. */
export async function getSeriesConfig(
  client: Client,
): Promise<QueryResult<SeriesConfig>> {
  const { data, error } = await withRetry(() =>
    client
      .from("app_config")
      .select("default_free_episodes, default_coins_per_episode, poster_cdn_domain")
      .eq("id", 1)
      .maybeSingle(),
  );

  if (error) return fail("Could not load the app settings", error);
  if (!data) {
    return fail("Could not load the app settings", {
      message: "The settings row is missing.",
    });
  }

  return {
    ok: true,
    data: {
      defaultFreeEpisodes: data.default_free_episodes,
      defaultCoinsPerEpisode: data.default_coins_per_episode,
      posterCdnDomain: data.poster_cdn_domain,
    },
  };
}

/** `poster_path is null` means no poster. */
function toPoster(
  row: {
    poster_path: string | null;
    poster_width: number | null;
    poster_height: number | null;
  },
  cdnDomain: string,
): Poster | null {
  if (!row.poster_path) return null;
  return {
    url: storageUrl(cdnDomain, "posters", row.poster_path),
    width: row.poster_width,
    height: row.poster_height,
  };
}

// ---------------------------------------------------------------------------
// Series
// ---------------------------------------------------------------------------

/**
 * Every series, by title.
 *
 * Read in pages of 1,000 against an exact count, so a list the API cut short is
 * a failure rather than a shorter list.
 */
export async function getSeriesList(
  client: Client,
): Promise<QueryResult<SeriesListRow[]>> {
  const [config, rows] = await Promise.all([
    getSeriesConfig(client),
    readSeriesRows(client),
  ]);

  if (!config.ok) return config;
  if (!rows.ok) return rows;

  return {
    ok: true,
    data: rows.data.map((row) => ({
      id: row.id,
      title: row.title,
      status: row.status,
      poster: toPoster(row, config.data.posterCdnDomain),
      episodes: {
        ready: row.episodes.filter(
          (episode) => episode.video_assets?.status === "ready",
        ).length,
        total: row.episodes.length,
      },
      freeEpisodes: row.episodes.filter((episode) => episode.access === "free")
        .length,
      coinsPerEpisode: row.coins_per_episode,
      publishedAt: row.published_at,
    })),
  };
}

/** One page of the list. The foreign key is named: `episodes` has two to `video_assets`. */
function readSeriesPage(client: Client, from: number) {
  return client
    .from("series")
    .select(
      "id, title, status, poster_path, poster_width, poster_height, coins_per_episode, published_at, episodes(access, video_assets!episodes_video_asset_id_fkey(status))",
      { count: "exact" },
    )
    .order("title")
    .order("id")
    .range(from, from + PAGE_SIZE - 1);
}

type SeriesPageRow = NonNullable<
  Awaited<ReturnType<typeof readSeriesPage>>["data"]
>[number];

async function readSeriesRows(
  client: Client,
): Promise<QueryResult<SeriesPageRow[]>> {
  const rows: SeriesPageRow[] = [];

  for (;;) {
    const { data, error, count } = await withRetry(() =>
      readSeriesPage(client, rows.length),
    );

    if (error) return fail("Could not load series", error);

    rows.push(...data);
    if (count !== null && rows.length >= count) return { ok: true, data: rows };
    if (data.length === 0) {
      return fail("Could not load every series", {
        message: "The list changed while it was loading. Try again.",
      });
    }
  }
}

export async function getSeries(
  client: Client,
  seriesId: string,
): Promise<QueryResult<Series | null>> {
  const [config, result] = await Promise.all([
    getSeriesConfig(client),
    withRetry(() =>
      client
        .from("series")
        .select("*, series_tags(position, tags(id, label, kind, is_active))")
        .eq("id", seriesId)
        .maybeSingle(),
    ),
  ]);

  if (result.error) return fail("Could not load this series", result.error);
  if (!config.ok) return config;

  const row = result.data;
  if (!row) return { ok: true, data: null };

  return {
    ok: true,
    data: {
      id: row.id,
      title: row.title,
      slug: row.slug,
      logline: row.logline ?? "",
      synopsis: row.synopsis ?? "",
      status: row.status,
      poster: toPoster(row, config.data.posterCdnDomain),
      tags: [...row.series_tags]
        .sort((a, b) => a.position - b.position)
        .map(({ tags: tag }) => ({
          id: tag.id,
          label: tag.label,
          kind: tag.kind as TagKind,
          isActive: tag.is_active,
        })),
      originalLanguage: row.original_language,
      isDubbed: row.is_dubbed,
      audioLanguage: row.audio_language,
      productionType: row.production_type,
      releaseStatus: row.release_status as ReleaseStatus,
      featureRank: row.feature_rank,
      coinsPerEpisode: row.coins_per_episode,
      freeEpisodeCount: row.free_episode_count,
      publishedAt: row.published_at,
    },
  };
}

/** A series' episodes, for the publish checklist and the free-count review. */
export async function getSeriesEpisodes(
  client: Client,
  seriesId: string,
): Promise<QueryResult<EpisodeSummary[]>> {
  const { data, error } = await withRetry(() =>
    client
      .from("episodes")
      .select("id, number, access, video_assets!episodes_video_asset_id_fkey(status)")
      .eq("series_id", seriesId)
      .order("number"),
  );

  if (error) return fail("Could not load this series' episodes", error);

  return {
    ok: true,
    data: data.map((row) => ({
      id: row.id,
      number: row.number,
      access: row.access as EpisodeAccess,
      hasReadyVideo: row.video_assets?.status === "ready",
    })),
  };
}

// ---------------------------------------------------------------------------
// Tags
// ---------------------------------------------------------------------------

/** Every tag, turned-off ones included, with how many series use it. */
export async function getTags(client: Client): Promise<QueryResult<Tag[]>> {
  const { data, error } = await withRetry(() =>
    client
      .from("tags")
      .select("id, slug, label, kind, sort, is_active, series_tags(count)")
      .order("sort")
      .order("label"),
  );

  if (error) return fail("Could not load tags", error);

  return {
    ok: true,
    data: data.map((row) => ({
      id: row.id,
      slug: row.slug,
      label: row.label,
      kind: row.kind as TagKind,
      sort: row.sort,
      isActive: row.is_active,
      seriesCount: row.series_tags[0]?.count ?? 0,
    })),
  };
}
