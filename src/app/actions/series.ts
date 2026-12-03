"use server";

import { revalidatePath } from "next/cache";
import type { SupabaseClient } from "@supabase/supabase-js";
import { z } from "zod";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { serverSupabase } from "@/lib/server-supabase";
import { getSeriesConfig, getSeriesEpisodes } from "@/lib/series-queries";
import { freeCountChanges, publishChecklist } from "@/lib/series-rules";
import { seriesInputSchema, type SeriesInput } from "@/lib/series-schema";
import { slugCandidate, slugFrom } from "@/lib/slug";
import { logActivity } from "@/app/actions/activity";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";
import type { Database } from "@/types/database";
import type { EpisodeAccess, FreeCountChange } from "@/types/series";

type Client = SupabaseClient<Database>;

const seriesId = z.string().uuid();

const GONE =
  "That series no longer exists, or your account lacks permission to change it.";

function revalidateSeries(id: string) {
  // Never "/": the dashboard revalidates on its own navigation (AGENTS.md,
  // Performance Rules).
  revalidatePath("/series");
  revalidatePath(`/series/${id}`);
}

// ---------------------------------------------------------------------------
// Create and edit
// ---------------------------------------------------------------------------

/** How many slugs to try for one title before giving up. */
const MAX_SLUG_TRIES = 50;

export async function createSeries(input: {
  title: string;
}): Promise<ActionResult<{ id: string }>> {
  const actorId = await requireAdmin();

  const parsed = z
    .object({ title: z.string().trim().min(1, "Title is required") })
    .safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const { title } = parsed.data;
  const client = await serverSupabase();

  // The defaults live in app_config only. With no row to copy them from, the
  // series is refused rather than given a number nobody chose.
  const config = await getSeriesConfig(client);
  if (!config.ok) return actionError(config.error);

  const base = slugFrom(title) || "series";

  for (let attempt = 1; attempt <= MAX_SLUG_TRIES; attempt += 1) {
    const { data, error } = await client
      .from("series")
      .insert({
        title,
        slug: slugCandidate(base, attempt),
        status: "draft",
        maturity: "mature_17",
        release_status: "ongoing",
        is_dubbed: false,
        coins_per_episode: config.data.defaultCoinsPerEpisode,
        free_episode_count: config.data.defaultFreeEpisodes,
      })
      .select("id")
      .single();

    // The slug is the table's only unique column besides the generated id.
    if (error?.code === "23505") continue;
    if (error) return actionError(describeDbError(error));

    await logActivity(client, actorId, `${title} — series created`, {
      seriesId: data.id,
    });

    revalidatePath("/series");

    return actionOk({ id: data.id });
  }

  return actionError(
    "Too many series share this title. Choose a slightly different one.",
  );
}

/**
 * The details and the tags are separate requests, so one can be saved without
 * the other: `tagsError` says the tags weren't, and why.
 */
export async function updateSeries(
  id: string,
  input: SeriesInput,
): Promise<
  ActionResult<{ freeCountChanged: boolean; tagsError: string | null }>
> {
  const actorId = await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  const parsed = seriesInputSchema.safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const values = parsed.data;
  const client = await serverSupabase();

  const current = await client
    .from("series")
    .select("slug, published_at, free_episode_count, series_tags(tag_id, position)")
    .eq("id", id)
    .maybeSingle();

  if (current.error) return actionError(describeDbError(current.error));
  if (!current.data) return actionError(GONE);

  if (current.data.published_at !== null && values.slug !== current.data.slug) {
    return actionError("Check the highlighted fields.", {
      slug: "Fixed since it was first published.",
    });
  }

  const { data, error } = await client
    .from("series")
    .update({
      title: values.title,
      slug: values.slug,
      logline: values.logline || null,
      synopsis: values.synopsis || null,
      original_language: values.originalLanguage,
      is_dubbed: values.isDubbed,
      audio_language: values.isDubbed ? values.audioLanguage : null,
      production_type: values.productionType,
      release_status: values.releaseStatus,
      feature_rank: values.featureRank,
      coins_per_episode: values.coinsPerEpisode,
      free_episode_count: values.freeEpisodeCount,
    })
    .eq("id", id)
    .select("id")
    .maybeSingle();

  if (error?.code === "23505") {
    return actionError("Check the highlighted fields.", {
      slug: "Another series already uses this slug.",
    });
  }
  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await logActivity(client, actorId, `${values.title} — series updated`, {
    seriesId: id,
  });

  const tagIds = [...new Set(values.tagIds)];
  const tagsBefore = current.data.series_tags;
  const positionBefore = new Map(
    tagsBefore.map((row) => [row.tag_id, row.position]),
  );
  const tagsChanged =
    tagIds.length !== tagsBefore.length ||
    tagIds.some((tagId, position) => positionBefore.get(tagId) !== position);

  const tagsError = tagsChanged
    ? await saveTags(
        client,
        id,
        tagIds,
        tagsBefore.map((row) => row.tag_id),
      )
    : null;

  revalidateSeries(id);
  if (tagsChanged) revalidatePath("/tags");

  return actionOk({
    freeCountChanged:
      values.freeEpisodeCount !== current.data.free_episode_count,
    tagsError,
  });
}

/**
 * Upserts the chosen tags at their positions, then removes the series' others.
 * Never the other way round: a failure half-way must not leave a series with
 * fewer tags than it had.
 *
 * Returns what went wrong, or null.
 */
async function saveTags(
  client: Client,
  id: string,
  tagIds: string[],
  before: string[],
): Promise<string | null> {
  if (tagIds.length > 0) {
    const { error } = await client.from("series_tags").upsert(
      tagIds.map((tagId, position) => ({
        series_id: id,
        tag_id: tagId,
        position,
      })),
      { onConflict: "series_id,tag_id" },
    );
    if (error?.code === "23503") {
      return "One of them no longer exists. Reload the page and save again.";
    }
    if (error) return describeDbError(error);
  }

  const removed = before.filter((tagId) => !tagIds.includes(tagId));
  if (removed.length === 0) return null;

  const { error } = await client
    .from("series_tags")
    .delete()
    .eq("series_id", id)
    .in("tag_id", removed);

  return error ? describeDbError(error) : null;
}

// ---------------------------------------------------------------------------
// Poster
// ---------------------------------------------------------------------------

const MAX_POSTER_BYTES = 2 * 1024 * 1024; // 2 MB, matching the bucket limit

const posterUploadSchema = z.object({
  seriesId,
  contentType: z.literal("image/webp", { message: "Posters are saved as WebP." }),
  sizeBytes: z
    .number()
    .int()
    .positive()
    .max(MAX_POSTER_BYTES, "Posters must be 2 MB or smaller."),
});

/**
 * Mints a signed upload URL for a new poster. The browser uploads straight to
 * Storage with it; this check is the boundary, the browser's a courtesy.
 *
 * The path is always fresh: a poster is served with a one-year Cache-Control,
 * so a path is never reused.
 */
export async function createPosterUploadUrl(input: {
  seriesId: string;
  contentType: string;
  sizeBytes: number;
}): Promise<ActionResult<{ path: string; token: string }>> {
  await requireAdmin();

  const parsed = posterUploadSchema.safeParse(input);
  if (!parsed.success) {
    return actionError(parsed.error.issues[0]?.message ?? "Invalid poster file.");
  }

  const client = await serverSupabase();
  const path = `${parsed.data.seriesId}/${crypto.randomUUID()}.webp`;

  // Independent, so they share one round trip. Minting before the check is
  // confirmed is safe: storage RLS is the real boundary and an unused URL
  // simply expires (see createCoverUploadUrl).
  const [check, signed] = await Promise.all([
    client
      .from("series")
      .select("id")
      .eq("id", parsed.data.seriesId)
      .maybeSingle(),
    client.storage.from("posters").createSignedUploadUrl(path),
  ]);

  if (check.error) return actionError(describeDbError(check.error));
  if (!check.data) return actionError(GONE);
  if (signed.error) {
    return actionError(`Couldn't start the upload: ${signed.error.message}`);
  }

  return actionOk({ path: signed.data.path, token: signed.data.token });
}

const posterSchema = z
  .object({
    seriesId,
    path: z.string(),
    width: z.number().int().positive(),
    height: z.number().int().positive(),
  })
  .refine(
    ({ seriesId: id, path }) =>
      path.startsWith(`${id}/`) && /^[^/]+\/[0-9a-f-]{36}\.webp$/.test(path),
    { message: "That isn't a poster of this series." },
  );

/**
 * Points the series at an uploaded poster, then deletes the one it replaced.
 *
 * Called only after the object exists: a row must never name an upload that
 * didn't finish. The old path is read here, never taken from the browser, and a
 * failed delete is logged and tolerated: it can only orphan a file.
 */
export async function setSeriesPoster(
  input: z.infer<typeof posterSchema>,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = posterSchema.safeParse(input);
  if (!parsed.success) {
    return actionError(parsed.error.issues[0]?.message ?? "Invalid poster.");
  }

  const { seriesId: id, path, width, height } = parsed.data;
  const client = await serverSupabase();

  const before = await client
    .from("series")
    .select("poster_path")
    .eq("id", id)
    .maybeSingle();
  if (before.error) return actionError(describeDbError(before.error));

  const { data, error } = await client
    .from("series")
    .update({ poster_path: path, poster_width: width, poster_height: height })
    .eq("id", id)
    .select("title")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await removePosterObject(client, before.data?.poster_path, path);
  await logActivity(client, actorId, `${data.title} — poster updated`, {
    seriesId: id,
  });

  revalidateSeries(id);

  return actionOk(undefined);
}

export async function removeSeriesPoster(id: string): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  const client = await serverSupabase();

  const before = await client
    .from("series")
    .select("poster_path")
    .eq("id", id)
    .maybeSingle();
  if (before.error) return actionError(describeDbError(before.error));

  const { data, error } = await client
    .from("series")
    .update({ poster_path: null, poster_width: null, poster_height: null })
    .eq("id", id)
    .select("title")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await removePosterObject(client, before.data?.poster_path);
  await logActivity(client, actorId, `${data.title} — poster removed`, {
    seriesId: id,
  });

  revalidateSeries(id);

  return actionOk(undefined);
}

async function removePosterObject(
  client: Client,
  path: string | null | undefined,
  keep?: string,
): Promise<void> {
  if (!path || path === keep) return;

  const { error } = await client.storage.from("posters").remove([path]);
  if (error) {
    console.warn(`A replaced poster was not deleted (${path}): ${error.message}`);
  }
}

// ---------------------------------------------------------------------------
// Free episodes
// ---------------------------------------------------------------------------

/** The episodes out of step with the saved free count, and what each would become. */
export async function previewFreeCount(
  id: string,
): Promise<ActionResult<FreeCountChange[]>> {
  await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  const result = await readFreeCount(await serverSupabase(), id);
  return result.ok ? actionOk(result.data.changes) : result;
}

async function readFreeCount(
  client: Client,
  id: string,
): Promise<ActionResult<{ title: string; changes: FreeCountChange[] }>> {
  const [series, episodes] = await Promise.all([
    client
      .from("series")
      .select("title, free_episode_count")
      .eq("id", id)
      .maybeSingle(),
    getSeriesEpisodes(client, id),
  ]);

  if (series.error) return actionError(describeDbError(series.error));
  if (!series.data) return actionError(GONE);
  if (!episodes.ok) return actionError(episodes.error);

  return actionOk({
    title: series.data.title,
    changes: freeCountChanges(series.data.free_episode_count, episodes.data),
  });
}

const applyFreeCountSchema = z.object({
  seriesId,
  episodeIds: z.array(z.string().uuid()).min(1, "No episode to change."),
});

/** Ids go in the request's address, so a long season is changed in steps. */
const EPISODES_PER_UPDATE = 100;

/**
 * Sets the listed episodes' access to what the saved free count gives them. The
 * list is computed again here, so an episode that has been put right since is
 * left alone.
 */
export async function applyFreeCount(
  id: string,
  episodeIds: string[],
): Promise<ActionResult<{ changed: number }>> {
  const actorId = await requireAdmin();

  const parsed = applyFreeCountSchema.safeParse({ seriesId: id, episodeIds });
  if (!parsed.success) {
    return actionError(parsed.error.issues[0]?.message ?? "Invalid request.");
  }

  const client = await serverSupabase();
  const current = await readFreeCount(client, id);
  if (!current.ok) return current;

  const asked = new Set(parsed.data.episodeIds);
  const changes = current.data.changes.filter((change) => asked.has(change.id));

  const changed: Record<EpisodeAccess, number> = { free: 0, locked: 0 };
  let failure: string | null = null;

  for (const access of ["free", "locked"] as const) {
    const ids = changes
      .filter((change) => change.access === access)
      .map((change) => change.id);

    for (
      let from = 0;
      from < ids.length && !failure;
      from += EPISODES_PER_UPDATE
    ) {
      const { data, error } = await client
        .from("episodes")
        .update({ access })
        .in("id", ids.slice(from, from + EPISODES_PER_UPDATE))
        .select("id");

      if (error) failure = describeDbError(error);
      else changed[access] += data.length;
    }
  }

  const total = changed.free + changed.locked;

  if (total > 0) {
    await logActivity(
      client,
      actorId,
      `${current.data.title} — ${describeAccessChange(changed)}`,
      { seriesId: id },
    );
    revalidateSeries(id);
  }

  if (failure) {
    return actionError(
      `${total} of ${changes.length} episodes were changed. ${failure}`,
    );
  }

  return actionOk({ changed: total });
}

/** "4 episodes set locked", or "3 episodes set free, 1 set locked". */
function describeAccessChange(changed: Record<EpisodeAccess, number>): string {
  return (["free", "locked"] as const)
    .filter((access) => changed[access] > 0)
    .map((access, index) => {
      const count = changed[access];
      const noun = index > 0 ? "" : count === 1 ? " episode" : " episodes";
      return `${count}${noun} set ${access}`;
    })
    .join(", ");
}

// ---------------------------------------------------------------------------
// Publishing and deleting
// ---------------------------------------------------------------------------

export async function publishSeries(id: string): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  const client = await serverSupabase();

  const [series, episodes] = await Promise.all([
    client.from("series").select("poster_path").eq("id", id).maybeSingle(),
    getSeriesEpisodes(client, id),
  ]);

  if (series.error) return actionError(describeDbError(series.error));
  if (!series.data) return actionError(GONE);
  if (!episodes.ok) return actionError(episodes.error);

  const needed = publishChecklist(
    series.data.poster_path !== null,
    episodes.data,
  ).filter((item) => !item.done);

  if (needed.length > 0) {
    return actionError(
      `Not published. Still needed: ${needed.map((item) => item.need).join("; ")}.`,
    );
  }

  return setStatus(client, actorId, id, "published", "series published");
}

export async function takeDownSeries(id: string): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  return setStatus(
    await serverSupabase(),
    actorId,
    id,
    "draft",
    "series taken down",
  );
}

async function setStatus(
  client: Client,
  actorId: string,
  id: string,
  status: "draft" | "published",
  event: string,
): Promise<ActionResult> {
  const { data, error } = await client
    .from("series")
    .update({ status })
    .eq("id", id)
    .select("title")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await logActivity(client, actorId, `${data.title} — ${event}`, {
    seriesId: id,
  });

  revalidateSeries(id);

  return actionOk(undefined);
}

export async function deleteSeries(id: string): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!seriesId.safeParse(id).success) return actionError("Missing series id.");

  const client = await serverSupabase();

  // The episodes would go with the series (their key cascades), so a series
  // with any is refused here. The title and poster path are read now because
  // they are gone once the row is.
  const [series, episodes] = await Promise.all([
    client.from("series").select("title, poster_path").eq("id", id).maybeSingle(),
    client
      .from("episodes")
      .select("id", { count: "exact", head: true })
      .eq("series_id", id),
  ]);

  if (series.error) return actionError(describeDbError(series.error));
  if (!series.data) return actionError(GONE);
  if (episodes.error) return actionError(describeDbError(episodes.error));
  if (episodes.count !== 0) return actionError("Delete its episodes first.");

  const { error, count } = await client
    .from("series")
    .delete({ count: "exact" })
    .eq("id", id);

  if (error?.code === "23503") {
    return actionError(
      "Viewers have unlocked an episode of this series, so it can't be deleted. Take it down instead.",
    );
  }
  if (error) return actionError(describeDbError(error));
  if (!count) return actionError(GONE);

  await removePosterObject(client, series.data.poster_path);

  // No series id: the row it would name is gone.
  await logActivity(client, actorId, `${series.data.title} — series deleted`);

  revalidatePath("/series");
  revalidatePath("/tags");

  return actionOk(undefined);
}
