// Moderation (D14): the comments D08 lets viewers report, as the dashboard
// shows them, and the comment settings on App settings. Every row comes from
// D08's admin functions: admins hold no rights on the comment tables
// themselves (architecture § 9.10).

export type CommentStatus = "visible" | "hidden" | "removed";

/** The app's report reasons, in the order its sheet lists them (design § 10.15). */
export const REPORT_REASONS = ["spam", "harassment", "sexual", "spoiler", "other"] as const;
export type ReportReason = (typeof REPORT_REASONS)[number];

/** The lengths "Remove and suspend" offers (the owner's call at D14's review; D08 takes 1 to 365). */
export const SUSPENSION_DAYS = [1, 7, 30] as const;
export type SuspensionDays = (typeof SUSPENSION_DAYS)[number];

/** One comment of admin_moderation_queue(): waiting, hidden or removed. */
export type ModeratedComment = {
  commentId: string;
  body: string;
  status: CommentStatus;
  createdAt: string;
  episodeId: string;
  episodeNumber: number;
  seriesId: string;
  seriesTitle: string;
  /** Its open reports, and their counts by reason; 0 and none when nothing is open. */
  reports: number;
  reasons: Partial<Record<ReportReason, number>>;
  /** The oldest open report, which a decision names; null when none is open. */
  reportId: string | null;
  reportedAt: string | null;
  /** A removed comment's last decision, a hidden one's newest report. */
  decidedAt: string | null;
  /** The author's comment name; null when they never set one. */
  authorName: string | null;
  authorId: string;
  /** Only a suspension still running: an ended one reads as null. */
  suspendedUntil: string | null;
};

/** The hidden and removed lists, merged newest decision first. */
export type ModeratedLists = {
  comments: ModeratedComment[];
  /** The function's limit was reached, so older ones aren't shown. */
  hiddenFull: boolean;
  removedFull: boolean;
};

/** One comment of admin_viewer_comments(). */
export type ViewerComment = {
  commentId: string;
  body: string;
  status: CommentStatus;
  createdAt: string;
  episodeId: string;
  episodeNumber: number;
  seriesId: string;
  seriesTitle: string;
  likeCount: number;
  reportCount: number;
};

export type ViewerCommentsPage = {
  comments: ViewerComment[];
  /** Set when a full page came back, so there may be more. */
  nextCursor: string | null;
  /** From the viewer's rows: unknown (null) when they have none. */
  displayName: string | null;
  suspendedUntil: string | null;
};

/** Home's row: the comments waiting, and when the oldest open report came in. */
export type ReportsWaiting = {
  count: number;
  oldestReportedAt: string | null;
};

/** app_config's comment columns (D08), read only by App settings. */
export type CommentSettings = {
  commentsEnabled: boolean;
  autoHideReports: number;
  limitPerMinute: number;
  limitPerDay: number;
  blockedWords: string[];
};

/** What a decision came to: done, or overtaken by a change the list didn't show yet. */
export type DecisionOutcome = {
  message: string;
  /** The comment had changed first: the message explains, and the list reloads. */
  stale: boolean;
};
