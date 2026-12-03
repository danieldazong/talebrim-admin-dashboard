import type { SupabaseClient } from "@supabase/supabase-js";
import { z } from "zod";
import { fail, withRetry, type QueryResult } from "@/lib/queries";
import type { Database } from "@/types/database";
import {
  SOCIAL_PROOF_KEYS,
  type AppConfig,
  type CoinPack,
  type RewardTask,
  type SocialProofKey,
  type ViewerSummary,
} from "@/types/money";

// The reads of Money, App settings and Viewer support (D13), beside D11's
// series reads. Same discipline: every read is retried on a transport failure
// and returns a QueryResult, so a failed read never looks like an empty one.
// All run as the signed-in admin; a viewer's rows come only through
// admin_viewer_summary(), since admins hold no policy on per-viewer tables
// (architecture § 9.10).

type Client = SupabaseClient<Database>;

// ---------------------------------------------------------------------------
// app_config
// ---------------------------------------------------------------------------

const CONFIG_COLUMNS =
  "default_free_episodes, default_coins_per_episode, poster_cdn_domain, min_supported_app_version, social_proof, daily_reward_ladder, streak_saver_per_week, wait_unlock_enabled, wait_unlock_hours, earned_coin_expiry_days, rest_of_series_discount_pct";

/** A stored key that is missing, or not a whole number, reads as null. */
function readSocialProof(stored: unknown): Record<SocialProofKey, number | null> {
  const object =
    stored && typeof stored === "object" && !Array.isArray(stored)
      ? (stored as Record<string, unknown>)
      : {};
  const values = {} as Record<SocialProofKey, number | null>;
  for (const key of SOCIAL_PROOF_KEYS) {
    const value = object[key];
    values[key] = typeof value === "number" && Number.isInteger(value) ? value : null;
  }
  return values;
}

/** app_config's one row, without the comment columns: getCommentSettings() reads those (D14). */
export async function getAppConfig(client: Client): Promise<QueryResult<AppConfig>> {
  const { data, error } = await withRetry(() =>
    client.from("app_config").select(CONFIG_COLUMNS).eq("id", 1).maybeSingle(),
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
      minSupportedAppVersion: data.min_supported_app_version,
      socialProof: readSocialProof(data.social_proof),
      dailyRewardLadder: data.daily_reward_ladder,
      streakSaverPerWeek: data.streak_saver_per_week,
      waitUnlockEnabled: data.wait_unlock_enabled,
      waitUnlockHours: data.wait_unlock_hours,
      earnedCoinExpiryDays: data.earned_coin_expiry_days,
      restOfSeriesDiscountPct: data.rest_of_series_discount_pct,
    },
  };
}

// ---------------------------------------------------------------------------
// coin_packs and reward_tasks
// ---------------------------------------------------------------------------

/** Every pack, on or off, in the order the app lists them. */
export async function getCoinPacks(client: Client): Promise<QueryResult<CoinPack[]>> {
  const { data, error } = await withRetry(() =>
    client
      .from("coin_packs")
      .select("product_id, coins, bonus_coins, is_first_top_up, badge, sort, is_active")
      .order("sort")
      .order("product_id"),
  );

  if (error) return fail("Could not load the coin packs", error);

  return {
    ok: true,
    data: data.map((row) => ({
      productId: row.product_id,
      coins: row.coins,
      bonusCoins: row.bonus_coins,
      isFirstTopUp: row.is_first_top_up,
      bestValue: row.badge === "best_value",
      sort: row.sort,
      isActive: row.is_active,
    })),
  };
}

/** reward_tasks' check allows exactly this shape (D06). */
const ruleSchema = z.strictObject({
  type: z.enum(["follows", "episodes_finished"]),
  count: z.number().int().positive(),
});

/** Every task, on or off, in the order task_status() lists them. */
export async function getRewardTasks(client: Client): Promise<QueryResult<RewardTask[]>> {
  const { data, error } = await withRetry(() =>
    client
      .from("reward_tasks")
      .select("slug, label, description, coins, cadence, rule, sort, is_active")
      .order("sort")
      .order("slug"),
  );

  if (error) return fail("Could not load the reward tasks", error);

  return {
    ok: true,
    data: data.map((row) => ({
      slug: row.slug,
      label: row.label,
      description: row.description,
      coins: row.coins,
      cadence: row.cadence === "daily" ? "daily" : "once",
      rule: ruleSchema.safeParse(row.rule).data ?? null,
      sort: row.sort,
      isActive: row.is_active,
    })),
  };
}

// ---------------------------------------------------------------------------
// One viewer
// ---------------------------------------------------------------------------

const count = z.number().int();
const timestamp = z.string();

/**
 * admin_viewer_summary()'s answer (D05). It generates as `Json`, so it is
 * parsed as untrusted: a shape this doesn't expect is a failed read, never an
 * empty viewer. Extra keys are ignored.
 */
const summarySchema = z.object({
  status: z.literal("ok"),
  user_id: z.string(),
  account: z
    .object({
      auto_unlock: z.boolean(),
      debt: count,
      first_top_up_at: timestamp.nullable(),
    })
    .nullable(),
  balance: z.object({
    available: count,
    purchased: count,
    earned: count,
    debt: count,
  }),
  lots: z.array(
    z.object({
      id: z.string(),
      bucket: z.enum(["purchased", "earned"]),
      original_amount: count,
      remaining: count,
      expires_at: timestamp.nullable(),
      source: z.string(),
      source_ref: z.string().nullable(),
      created_at: timestamp,
    }),
  ),
  transactions: z.array(
    z.object({
      id: z.string(),
      kind: z.enum(["credit", "spend", "expire", "refund", "adjust"]),
      amount: count,
      balance_after: count,
      episode_id: z.string().nullable(),
      series_id: z.string().nullable(),
      note: z.string().nullable(),
      created_at: timestamp,
    }),
  ),
  unlocks: z.array(
    z.object({
      series_id: z.string(),
      episode_id: z.string(),
      source: z.string(),
      coins_spent: count,
      created_at: timestamp,
    }),
  ),
  plan: z
    .object({
      entitlement: z.string(),
      store: z.string().nullish(),
      product_id: z.string().nullish(),
      expires_at: timestamp.nullish(),
      environment: z.string().nullish(),
      synced_at: timestamp,
    })
    .nullable(),
});

/** Ids per request: 100 uuids keep the address well inside the API's limit. */
const ID_CHUNK = 100;

function chunks<T>(items: T[]): T[][] {
  const out: T[][] = [];
  for (let start = 0; start < items.length; start += ID_CHUNK) {
    out.push(items.slice(start, start + ID_CHUNK));
  }
  return out;
}

/** Names the summary's ids. An id with no row (a deleted series or episode) stays unnamed. */
async function nameIds(
  client: Client,
  seriesIds: string[],
  episodeIds: string[],
): Promise<
  QueryResult<{ seriesTitles: Record<string, string>; episodeNumbers: Record<string, number> }>
> {
  const seriesTitles: Record<string, string> = {};
  const episodeNumbers: Record<string, number> = {};

  const [seriesResults, episodeResults] = await Promise.all([
    Promise.all(
      chunks(seriesIds).map((ids) =>
        withRetry(() => client.from("series").select("id, title").in("id", ids)),
      ),
    ),
    Promise.all(
      chunks(episodeIds).map((ids) =>
        withRetry(() => client.from("episodes").select("id, number").in("id", ids)),
      ),
    ),
  ]);

  for (const { data, error } of seriesResults) {
    if (error) return fail("Could not load the viewer's series", error);
    for (const row of data) seriesTitles[row.id] = row.title;
  }
  for (const { data, error } of episodeResults) {
    if (error) return fail("Could not load the viewer's episodes", error);
    for (const row of data) episodeNumbers[row.id] = row.number;
  }

  return { ok: true, data: { seriesTitles, episodeNumbers } };
}

/** One viewer's coins, lots, history, unlocks and plan, by Clerk id. */
export async function getViewerSummary(
  client: Client,
  userId: string,
): Promise<QueryResult<ViewerSummary>> {
  const { data, error } = await withRetry(() =>
    client.rpc("admin_viewer_summary", { p_user_id: userId }),
  );

  if (error) return fail("Could not load this viewer", error);

  const parsed = summarySchema.safeParse(data);
  if (!parsed.success) {
    return fail("Could not load this viewer", {
      message: "The answer wasn't in the shape this screen reads.",
    });
  }

  const summary = parsed.data;
  const seriesIds = new Set<string>();
  const episodeIds = new Set<string>();
  for (const row of [...summary.transactions, ...summary.unlocks]) {
    if (row.series_id) seriesIds.add(row.series_id);
    if (row.episode_id) episodeIds.add(row.episode_id);
  }

  const names = await nameIds(client, [...seriesIds], [...episodeIds]);
  if (!names.ok) return names;

  return {
    ok: true,
    data: {
      userId: summary.user_id,
      account: summary.account && {
        autoUnlock: summary.account.auto_unlock,
        debt: summary.account.debt,
        firstTopUpAt: summary.account.first_top_up_at,
      },
      balance: summary.balance,
      lots: summary.lots.map((lot) => ({
        id: lot.id,
        bucket: lot.bucket,
        originalAmount: lot.original_amount,
        remaining: lot.remaining,
        expiresAt: lot.expires_at,
        source: lot.source,
        sourceRef: lot.source_ref,
        createdAt: lot.created_at,
      })),
      transactions: summary.transactions.map((row) => ({
        id: row.id,
        kind: row.kind,
        amount: row.amount,
        balanceAfter: row.balance_after,
        episodeId: row.episode_id,
        seriesId: row.series_id,
        note: row.note,
        createdAt: row.created_at,
      })),
      unlocks: summary.unlocks.map((row) => ({
        seriesId: row.series_id,
        episodeId: row.episode_id,
        source: row.source,
        coinsSpent: row.coins_spent,
        createdAt: row.created_at,
      })),
      plan: summary.plan && {
        entitlement: summary.plan.entitlement,
        store: summary.plan.store ?? null,
        productId: summary.plan.product_id ?? null,
        expiresAt: summary.plan.expires_at ?? null,
        environment: summary.plan.environment ?? null,
        syncedAt: summary.plan.synced_at,
      },
      ...names.data,
    },
  };
}
