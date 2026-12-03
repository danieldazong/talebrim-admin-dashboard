"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import {
  coinPackSchema,
  moneySettingsSchema,
  productIdSchema,
  rewardTaskSchema,
  taskSlugSchema,
  type CoinPackInput,
  type MoneySettingsInput,
  type RewardTaskInput,
} from "@/lib/money-schema";
import { serverSupabase } from "@/lib/server-supabase";
import { logActivity } from "@/app/actions/activity";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";

// Money (D13; architecture § 14.2, § 14.4). Packs and tasks are never deleted,
// only turned off, and a pack's product id or a task's slug never changes once
// saved: the stores know a pack by its id, late purchases and refunds find it
// by it (credit_coin_purchase(), refund_coin_purchase()), and task_claims
// points at a task's slug. Prices never appear here: the stores set them.

const CHECK_FIELDS = "Check the highlighted fields.";
const PACK_GONE =
  "That coin pack no longer exists, or your account lacks permission to change it.";
const TASK_GONE =
  "That reward task no longer exists, or your account lacks permission to change it.";
const FIRST_TOP_UP_TAKEN = "Only one first top-up pack can be on at a time.";
const DAILY_WATCHING_TAKEN = "Only one daily watching task can be on at a time.";

/** 23505 on coin_packs is either its key or the one-active-first-top-up index. */
function isFirstTopUpClash(error: { code?: string; message: string }) {
  return (
    error.code === "23505" &&
    error.message.includes("coin_packs_one_active_first_top_up_idx")
  );
}

// ---------------------------------------------------------------------------
// Coin packs
// ---------------------------------------------------------------------------

/**
 * Adds a pack (saved turned off, the owner's call at D13's review: until its
 * store products exist), or saves an existing pack's details. The product id
 * of an existing pack is the key it is found by, never a value it changes to.
 */
export async function saveCoinPack(
  input: CoinPackInput,
  mode: "create" | "update",
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = coinPackSchema.safeParse(input);
  if (!parsed.success) return actionError(CHECK_FIELDS, fieldErrorsFrom(parsed.error));
  if (mode !== "create" && mode !== "update") return actionError("Unknown save.");

  const { productId, coins, bonusCoins, isFirstTopUp, bestValue, sort } = parsed.data;
  const values = {
    coins,
    bonus_coins: bonusCoins,
    is_first_top_up: isFirstTopUp,
    badge: bestValue ? "best_value" : null,
    sort,
  };

  const client = await serverSupabase();
  const { data, error } =
    mode === "create"
      ? await client
          .from("coin_packs")
          .insert({ product_id: productId, ...values, is_active: false })
          .select("product_id")
          .maybeSingle()
      : await client
          .from("coin_packs")
          .update(values)
          .eq("product_id", productId)
          .select("product_id")
          .maybeSingle();

  if (error && isFirstTopUpClash(error)) return actionError(FIRST_TOP_UP_TAKEN);
  if (error?.code === "23505") {
    return actionError(CHECK_FIELDS, {
      productId: "Another pack already uses this product id.",
    });
  }
  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(PACK_GONE);

  await logActivity(
    client,
    actorId,
    `Coin pack ${productId} ${mode === "create" ? "added" : "updated"}`,
  );

  revalidatePath("/money");

  return actionOk(undefined);
}

export async function setCoinPackActive(
  productId: string,
  isActive: boolean,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = z
    .strictObject({ productId: productIdSchema, isActive: z.boolean() })
    .safeParse({ productId, isActive });
  if (!parsed.success) return actionError("Missing product id.");

  const client = await serverSupabase();
  const { data, error } = await client
    .from("coin_packs")
    .update({ is_active: parsed.data.isActive })
    .eq("product_id", parsed.data.productId)
    .select("product_id")
    .maybeSingle();

  if (error && isFirstTopUpClash(error)) return actionError(FIRST_TOP_UP_TAKEN);
  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(PACK_GONE);

  await logActivity(
    client,
    actorId,
    `Coin pack ${parsed.data.productId} turned ${parsed.data.isActive ? "on" : "off"}`,
  );

  revalidatePath("/money");

  return actionOk(undefined);
}

// ---------------------------------------------------------------------------
// Money settings
// ---------------------------------------------------------------------------

/**
 * The ladder, the streak saver, free after a wait, the expiry and the
 * discount. Each reaches the server at once (D05, D06): the ladder and the
 * saver at the next claim; the wait's switch and hours at once, waits already
 * running included; the expiry for coins earned from then on; the discount at
 * the next quote.
 */
export async function updateMoneySettings(
  input: MoneySettingsInput,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = moneySettingsSchema.safeParse(input);
  if (!parsed.success) return actionError(CHECK_FIELDS, fieldErrorsFrom(parsed.error));

  const values = parsed.data;
  const client = await serverSupabase();
  const { data, error } = await client
    .from("app_config")
    .update({
      daily_reward_ladder: values.dailyRewardLadder,
      streak_saver_per_week: values.streakSaverPerWeek,
      wait_unlock_enabled: values.waitUnlockEnabled,
      wait_unlock_hours: values.waitUnlockHours,
      earned_coin_expiry_days: values.earnedCoinExpiryDays,
      rest_of_series_discount_pct: values.restOfSeriesDiscountPct,
    })
    .eq("id", 1)
    .select("id")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  // An update RLS filters out answers 200 with no row: that is not a save.
  if (!data) return actionError("Nothing was saved. Reload the page and try again.");

  await logActivity(client, actorId, "Money settings updated");

  revalidatePath("/money");

  return actionOk(undefined);
}

// ---------------------------------------------------------------------------
// Reward tasks
// ---------------------------------------------------------------------------

type Client = Awaited<ReturnType<typeof serverSupabase>>;

/**
 * True when another daily watching task is on. Each pays up to the cap, so one
 * is on at a time (the owner's call at D13's review). Answers an error message
 * when the read fails.
 */
async function anotherDailyWatchingTaskOn(
  client: Client,
  slug: string,
): Promise<boolean | string> {
  const { data, error } = await client
    .from("reward_tasks")
    .select("slug")
    .eq("is_active", true)
    .eq("cadence", "daily")
    .eq("rule->>type", "episodes_finished")
    .neq("slug", slug)
    .limit(1);

  if (error) return describeDbError(error);
  return data.length > 0;
}

function isDailyWatching(task: { cadence: string; ruleType: string }) {
  return task.cadence === "daily" && task.ruleType === "episodes_finished";
}

/**
 * Adds a task (saved turned off, as reward_tasks' default), or saves an
 * existing task's details, found by its slug. A changed cadence reopens the
 * task to everyone who claimed it; a changed rule, count or coins reaches later
 * claims only (D06). The dialog says so before it calls this.
 */
export async function saveRewardTask(
  input: RewardTaskInput,
  mode: "create" | "update",
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = rewardTaskSchema.safeParse(input);
  if (!parsed.success) return actionError(CHECK_FIELDS, fieldErrorsFrom(parsed.error));
  if (mode !== "create" && mode !== "update") return actionError("Unknown save.");

  const task = parsed.data;
  const values = {
    label: task.label,
    description: task.description,
    coins: task.coins,
    cadence: task.cadence,
    rule: { type: task.ruleType, count: task.ruleCount },
    sort: task.sort,
  };

  const client = await serverSupabase();

  if (mode === "update" && isDailyWatching(task)) {
    const current = await client
      .from("reward_tasks")
      .select("is_active")
      .eq("slug", task.slug)
      .maybeSingle();
    if (current.error) return actionError(describeDbError(current.error));
    if (current.data?.is_active) {
      const clash = await anotherDailyWatchingTaskOn(client, task.slug);
      if (typeof clash === "string") return actionError(clash);
      if (clash) return actionError(DAILY_WATCHING_TAKEN);
    }
  }

  const { data, error } =
    mode === "create"
      ? await client
          .from("reward_tasks")
          .insert({ slug: task.slug, ...values, is_active: false })
          .select("slug")
          .maybeSingle()
      : await client
          .from("reward_tasks")
          .update(values)
          .eq("slug", task.slug)
          .select("slug")
          .maybeSingle();

  if (error?.code === "23505") {
    return actionError(CHECK_FIELDS, { slug: "Another task already uses this slug." });
  }
  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(TASK_GONE);

  await logActivity(
    client,
    actorId,
    `Reward task ${task.slug} ${mode === "create" ? "added" : "updated"}`,
  );

  revalidatePath("/money");

  return actionOk(undefined);
}

export async function setRewardTaskActive(
  slug: string,
  isActive: boolean,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = z
    .strictObject({ slug: taskSlugSchema, isActive: z.boolean() })
    .safeParse({ slug, isActive });
  if (!parsed.success) return actionError("Missing task slug.");

  const client = await serverSupabase();

  if (parsed.data.isActive) {
    const current = await client
      .from("reward_tasks")
      .select("cadence, rule")
      .eq("slug", parsed.data.slug)
      .maybeSingle();
    if (current.error) return actionError(describeDbError(current.error));
    if (!current.data) return actionError(TASK_GONE);

    const ruleType = z
      .object({ type: z.string() })
      .safeParse(current.data.rule).data?.type;
    if (isDailyWatching({ cadence: current.data.cadence, ruleType: ruleType ?? "" })) {
      const clash = await anotherDailyWatchingTaskOn(client, parsed.data.slug);
      if (typeof clash === "string") return actionError(clash);
      if (clash) return actionError(DAILY_WATCHING_TAKEN);
    }
  }

  const { data, error } = await client
    .from("reward_tasks")
    .update({ is_active: parsed.data.isActive })
    .eq("slug", parsed.data.slug)
    .select("slug")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(TASK_GONE);

  await logActivity(
    client,
    actorId,
    `Reward task ${parsed.data.slug} turned ${parsed.data.isActive ? "on" : "off"}`,
  );

  revalidatePath("/money");

  return actionOk(undefined);
}
