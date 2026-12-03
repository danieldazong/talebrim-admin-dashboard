// The money, app-settings and viewer-support screens (D13), as the dashboard
// uses them. Rows are read from app_config, coin_packs, reward_tasks and
// admin_viewer_summary(); none of them carries a price, and none ever will:
// prices live in the stores.

export type CoinPack = {
  productId: string;
  coins: number;
  bonusCoins: number;
  isFirstTopUp: boolean;
  /** The pack carries the "Best value" badge (`badge = 'best_value'`). */
  bestValue: boolean;
  sort: number;
  isActive: boolean;
};

export type TaskCadence = "once" | "daily";
export type TaskRuleType = "follows" | "episodes_finished";

export type RewardTask = {
  slug: string;
  label: string;
  description: string;
  coins: number;
  cadence: TaskCadence;
  /** Null only if a row ever holds a rule this dashboard can't read. */
  rule: { type: TaskRuleType; count: number } | null;
  sort: number;
  isActive: boolean;
};

/** social_proof's keys, as D03 stored them (architecture § 12.2). */
export const SOCIAL_PROOF_KEYS = [
  "like_count_min",
  "comment_count_min",
  "new_label_days",
  "rising_top_percent",
  "rising_min_viewers_24h",
  "top_in_tag_min_series",
] as const;

export type SocialProofKey = (typeof SOCIAL_PROOF_KEYS)[number];

/** app_config's one row, without the comment columns (D14's CommentSettings). */
export type AppConfig = {
  defaultFreeEpisodes: number;
  defaultCoinsPerEpisode: number;
  posterCdnDomain: string;
  minSupportedAppVersion: string | null;
  /** A key missing or not a number in the stored object reads as null. */
  socialProof: Record<SocialProofKey, number | null>;
  dailyRewardLadder: number[];
  streakSaverPerWeek: number;
  waitUnlockEnabled: boolean;
  waitUnlockHours: number;
  earnedCoinExpiryDays: number;
  restOfSeriesDiscountPct: number;
};

export type CoinBalance = {
  available: number;
  purchased: number;
  earned: number;
  debt: number;
};

export type CoinLot = {
  id: string;
  bucket: "purchased" | "earned";
  originalAmount: number;
  remaining: number;
  expiresAt: string | null;
  source: string;
  sourceRef: string | null;
  createdAt: string;
};

export type CoinTransaction = {
  id: string;
  kind: "credit" | "spend" | "expire" | "refund" | "adjust";
  amount: number;
  balanceAfter: number;
  episodeId: string | null;
  seriesId: string | null;
  note: string | null;
  createdAt: string;
};

export type EpisodeUnlock = {
  seriesId: string;
  episodeId: string;
  source: string;
  coinsSpent: number;
  createdAt: string;
};

export type ViewerPlan = {
  entitlement: string;
  store: string | null;
  productId: string | null;
  expiresAt: string | null;
  environment: string | null;
  syncedAt: string;
};

export type ViewerSummary = {
  userId: string;
  account: {
    autoUnlock: boolean;
    debt: number;
    firstTopUpAt: string | null;
  } | null;
  balance: CoinBalance;
  lots: CoinLot[];
  transactions: CoinTransaction[];
  unlocks: EpisodeUnlock[];
  plan: ViewerPlan | null;
  /** Series titles and episode numbers for the ids above; a deleted one is absent. */
  seriesTitles: Record<string, string>;
  episodeNumbers: Record<string, number>;
};

/** The summary function's own limits: a full list says so. */
export const SUMMARY_LIMITS = { lots: 200, transactions: 100, unlocks: 200 } as const;
