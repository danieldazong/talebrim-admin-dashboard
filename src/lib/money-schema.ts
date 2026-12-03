import { z } from "zod";
import { APP_VERSION_PATTERN } from "@/lib/app-version";

// The Money, App settings and Viewer support forms and their server actions
// validate with these schemas, so a field a form accepts is never one the
// server refuses. They repeat the database's checks (D03, D05, D06, D08) so an
// error shows beside its field; the database stays the boundary. Every schema
// is strict: an unknown field, a price say, is refused.

/** Nine digits always fit an integer column. */
const NINE_DIGITS = 999_999_999;

const formatted = (value: number) => value.toLocaleString("en-US");

function wholeNumber(min: number, label: string, max = NINE_DIGITS) {
  const message = `Enter a whole number from ${formatted(min)} to ${formatted(max)} for ${label}`;
  return z.number({ message }).int(message).min(min, message).max(max, message);
}

/** The order of packs and tasks, as D11's tags use it. */
const sortOrder = wholeNumber(0, "the order", 9_999);

// ---------------------------------------------------------------------------
// Coin packs
// ---------------------------------------------------------------------------

/**
 * Narrower than coin_packs' own check (`^[a-z0-9][a-z0-9_.]{0,99}$`), as its
 * comment expects: a letter first, then lowercase letters, digits and
 * underscores, a string both stores accept (architecture § 11.3).
 */
export const PRODUCT_ID_PATTERN = /^[a-z][a-z0-9_]{0,99}$/;

export const productIdSchema = z
  .string()
  .trim()
  .min(1, "Product id is required")
  .max(100, "Keep it to 100 characters")
  .regex(
    PRODUCT_ID_PATTERN,
    "Start with a letter, then use lowercase letters, numbers and underscores",
  );

/** A pack's details. Its product id is set once; on or off is its own action. */
export const coinPackSchema = z.strictObject({
  productId: productIdSchema,
  coins: wholeNumber(1, "the coins"),
  bonusCoins: wholeNumber(0, "the bonus"),
  isFirstTopUp: z.boolean(),
  bestValue: z.boolean(),
  sort: sortOrder,
});

export type CoinPackInput = z.infer<typeof coinPackSchema>;

// ---------------------------------------------------------------------------
// Reward tasks
// ---------------------------------------------------------------------------

/** Narrower than reward_tasks' check (`^[a-z0-9_]{2,40}$`): a letter first. */
export const TASK_SLUG_PATTERN = /^[a-z][a-z0-9_]{1,39}$/;

export const taskSlugSchema = z
  .string()
  .trim()
  .min(2, "Use at least 2 characters")
  .max(40, "Keep it to 40 characters")
  .regex(
    TASK_SLUG_PATTERN,
    "Start with a letter, then use lowercase letters, numbers and underscores",
  );

/**
 * A task's details. Its slug is set once; on or off is its own action.
 *
 * A "follow" task is once only (the owner's call at D13's review): `follows`
 * counts the follows a viewer has now, whatever the cadence, so a daily one
 * would pay every day for the same follows.
 */
export const rewardTaskSchema = z
  .strictObject({
    slug: taskSlugSchema,
    label: z.string().trim().min(1, "Label is required").max(60, "Keep it to 60 characters"),
    description: z.string().trim().max(160, "Keep it to 160 characters"),
    coins: wholeNumber(1, "the coins"),
    cadence: z.enum(["once", "daily"]),
    ruleType: z.enum(["follows", "episodes_finished"]),
    ruleCount: wholeNumber(1, "the count"),
    sort: sortOrder,
  })
  .refine((task) => !(task.ruleType === "follows" && task.cadence === "daily"), {
    path: ["cadence"],
    message: "A follow task can only be once.",
  });

export type RewardTaskInput = z.infer<typeof rewardTaskSchema>;

// ---------------------------------------------------------------------------
// Money settings (app_config)
// ---------------------------------------------------------------------------

/** The wait's bound (the owner's call at D13's review: a week). */
export const MAX_WAIT_HOURS = 168;

export const moneySettingsSchema = z.strictObject({
  dailyRewardLadder: z
    .array(wholeNumber(0, "each day"))
    .length(7, "Enter coins for each of the seven days"),
  streakSaverPerWeek: wholeNumber(0, "the streak saver"),
  waitUnlockEnabled: z.boolean(),
  waitUnlockHours: wholeNumber(1, "the hours", MAX_WAIT_HOURS),
  earnedCoinExpiryDays: wholeNumber(1, "the days"),
  restOfSeriesDiscountPct: wholeNumber(0, "the discount", 50),
});

export type MoneySettingsInput = z.infer<typeof moneySettingsSchema>;

/** What an `episodes_finished` task pays at most: a fourteenth of the ladder's week (D06). */
export function watchingTaskCap(ladder: number[]): number {
  const week = ladder.reduce((sum, day) => sum + (Number.isFinite(day) ? day : 0), 0);
  return Math.floor(week / 14);
}

// ---------------------------------------------------------------------------
// App settings (app_config)
// ---------------------------------------------------------------------------

const socialProofCount = (label: string) => wholeNumber(1, label);

/** A blocked entry longer than this is no word or phrase (*proposed* at D14's build). */
export const BLOCKED_WORD_MAX_LENGTH = 100;
/** Each post checks every entry, so the list stays a list (*proposed* at D14's build). */
export const BLOCKED_WORDS_MAX = 2_000;

/**
 * The Blocked words box as the stored list (D14): each line read as the
 * filter reads an entry (comment_checked_text(): no zero-width characters,
 * runs of spaces as one, trimmed), without empty lines and repeats. A repeat
 * in another case is one too, since the filter matches in any case.
 */
export function parseBlockedWords(text: string): string[] {
  const seen = new Set<string>();
  const words: string[] = [];
  for (const line of text.split(/\r?\n/)) {
    const entry = line
      .replace(/[​-‍⁠﻿]/g, "")
      .replace(/\s+/g, " ")
      .trim();
    const key = entry.toLowerCase();
    if (entry === "" || seen.has(key)) continue;
    seen.add(key);
    words.push(entry);
  }
  return words;
}

const blockedWordsSchema = z.string().superRefine((text, ctx) => {
  const words = parseBlockedWords(text);
  if (words.length > BLOCKED_WORDS_MAX) {
    ctx.addIssue({
      code: "custom",
      message: `Keep the list to ${formatted(BLOCKED_WORDS_MAX)} lines`,
    });
  }
  if (words.some((word) => word.length > BLOCKED_WORD_MAX_LENGTH)) {
    ctx.addIssue({
      code: "custom",
      message: `Keep each line to ${BLOCKED_WORD_MAX_LENGTH} characters`,
    });
  }
});

export const appConfigSchema = z.strictObject({
  // The same bounds as the series editor's, so a default never exceeds what a
  // series accepts.
  defaultFreeEpisodes: wholeNumber(0, "the free episodes", 9_999),
  defaultCoinsPerEpisode: wholeNumber(1, "the coins", 9_999),
  /** Empty means none: every app version is fine. */
  minSupportedAppVersion: z
    .string()
    .trim()
    .refine((value) => value === "" || APP_VERSION_PATTERN.test(value), {
      message: "Write it as 1.2.3, or leave it empty",
    }),
  socialProof: z.strictObject({
    like_count_min: socialProofCount("the likes"),
    comment_count_min: socialProofCount("the comments"),
    new_label_days: socialProofCount("the days"),
    rising_top_percent: wholeNumber(1, "the percent", 100),
    rising_min_viewers_24h: socialProofCount("the viewers"),
    top_in_tag_min_series: socialProofCount("the series"),
  }),
  /** D14's card: app_config's comment columns (D08). */
  comments: z.strictObject({
    enabled: z.boolean(),
    autoHideReports: wholeNumber(1, "the reports"),
    limitPerMinute: wholeNumber(1, "comments per minute"),
    limitPerDay: wholeNumber(1, "comments per day"),
    /** The text box, one word or phrase per line; the action stores parseBlockedWords() of it. */
    blockedWords: blockedWordsSchema,
  }),
});

export type AppConfigInput = z.infer<typeof appConfigSchema>;

// ---------------------------------------------------------------------------
// Viewer support
// ---------------------------------------------------------------------------

/** The shape entitlements, admin_adjust_coins() and delete-account check. */
export const CLERK_USER_ID_PATTERN = /^user_[A-Za-z0-9]+$/;

export const clerkUserIdSchema = z
  .string()
  .trim()
  .regex(CLERK_USER_ID_PATTERN, "A Clerk user id starts with user_, then letters and numbers");

export const adjustCoinsSchema = z.strictObject({
  userId: clerkUserIdSchema,
  direction: z.enum(["add", "remove"]),
  amount: wholeNumber(1, "the amount"),
  bucket: z.enum(["purchased", "earned"]),
  reason: z.string().trim().min(1, "Write a reason").max(500, "Keep it to 500 characters"),
});

export type AdjustCoinsInput = z.infer<typeof adjustCoinsSchema>;
