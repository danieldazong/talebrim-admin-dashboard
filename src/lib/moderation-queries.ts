import type { SupabaseClient } from "@supabase/supabase-js";
import { z } from "zod";
import { fail, withRetry, type QueryResult } from "@/lib/queries";
import type { Database } from "@/types/database";
import {
  REPORT_REASONS,
  type CommentSettings,
  type ModeratedComment,
  type ModeratedLists,
  type ReportReason,
  type ReportsWaiting,
  type ViewerComment,
  type ViewerCommentsPage,
} from "@/types/moderation";

// The reads of Moderation, Home's reports row and App settings' Comments card
// (D14), beside D13's. Every read is retried on a transport failure and returns
// a QueryResult, so a failed read never looks like an empty queue. All run as
// the signed-in admin: the comment rows come only through D08's admin
// functions, which answer 42501 to anyone else.

type Client = SupabaseClient<Database>;

/** admin_viewer_comments() returns 20 by default; "Show more" asks for the next 20. */
export const VIEWER_COMMENTS_PAGE = 20;

/** admin_moderation_queue() returns at most this many hidden, and as many removed. */
export const MODERATED_LIST_LIMIT = 200;

const statusSchema = z.enum(["visible", "hidden", "removed"]);

/**
 * admin_moderation_queue()'s rows. The generated types mark report_id,
 * reported_at, decided_at, author_name and suspended_until non-null, and they
 * can be null (D08's note), so each row is parsed: a shape this doesn't expect
 * is a failed read, never an empty list.
 */
const queueRowSchema = z.object({
  comment_id: z.string(),
  body: z.string(),
  status: statusSchema,
  created_at: z.string(),
  episode_id: z.string(),
  episode_number: z.number().int(),
  series_id: z.string(),
  series_title: z.string(),
  reports: z.number().int(),
  reasons: z.record(z.string(), z.number()).nullable(),
  report_id: z.string().nullable(),
  reported_at: z.string().nullable(),
  decided_at: z.string().nullable(),
  author_name: z.string().nullable(),
  author_id: z.string(),
  suspended_until: z.string().nullable(),
});

/** admin_viewer_comments()'s rows; display_name and suspended_until can be null too. */
const viewerRowSchema = z.object({
  comment_id: z.string(),
  body: z.string(),
  status: statusSchema,
  created_at: z.string(),
  episode_id: z.string(),
  episode_number: z.number().int(),
  series_id: z.string(),
  series_title: z.string(),
  like_count: z.number().int(),
  report_count: z.number().int(),
  display_name: z.string().nullable(),
  suspended_until: z.string().nullable(),
  cursor: z.string(),
});

/** An ended suspension still has a date: only one still running counts. */
function running(until: string | null, now: number): string | null {
  return until !== null && Date.parse(until) > now ? until : null;
}

function readReasons(stored: Record<string, number> | null): Partial<Record<ReportReason, number>> {
  const reasons: Partial<Record<ReportReason, number>> = {};
  for (const reason of REPORT_REASONS) {
    const count = stored?.[reason];
    if (typeof count === "number" && count > 0) reasons[reason] = count;
  }
  return reasons;
}

function readQueue(data: unknown, context: string): QueryResult<ModeratedComment[]> {
  const parsed = z.array(queueRowSchema).safeParse(data);
  if (!parsed.success) {
    return fail(context, { message: "The answer wasn't in the shape this screen reads." });
  }

  const now = Date.now();
  return {
    ok: true,
    data: parsed.data.map((row) => ({
      commentId: row.comment_id,
      body: row.body,
      status: row.status,
      createdAt: row.created_at,
      episodeId: row.episode_id,
      episodeNumber: row.episode_number,
      seriesId: row.series_id,
      seriesTitle: row.series_title,
      reports: row.reports,
      reasons: readReasons(row.reasons),
      reportId: row.report_id,
      reportedAt: row.reported_at,
      decidedAt: row.decided_at,
      authorName: row.author_name,
      authorId: row.author_id,
      suspendedUntil: running(row.suspended_until, now),
    })),
  };
}

/** Comments with an open report, the oldest report first (§ 14.2): no limit. */
export async function getModerationQueue(
  client: Client,
): Promise<QueryResult<ModeratedComment[]>> {
  const { data, error } = await withRetry(() =>
    client.rpc("admin_moderation_queue", { p_status: "open" }),
  );
  if (error) return fail("Could not load the reports", error);
  return readQueue(data, "Could not load the reports");
}

/** The newest decision first, nulls last, as the function orders each list. */
function byDecision(a: ModeratedComment, b: ModeratedComment): number {
  if (a.decidedAt === b.decidedAt) return a.commentId.localeCompare(b.commentId);
  if (a.decidedAt === null) return 1;
  if (b.decidedAt === null) return -1;
  return Date.parse(b.decidedAt) - Date.parse(a.decidedAt);
}

/** Hidden and removed comments, merged newest decision first. */
export async function getModeratedComments(client: Client): Promise<QueryResult<ModeratedLists>> {
  const [hidden, removed] = await Promise.all([
    withRetry(() => client.rpc("admin_moderation_queue", { p_status: "hidden" })),
    withRetry(() => client.rpc("admin_moderation_queue", { p_status: "removed" })),
  ]);
  if (hidden.error) return fail("Could not load the hidden comments", hidden.error);
  if (removed.error) return fail("Could not load the removed comments", removed.error);

  const hiddenRows = readQueue(hidden.data, "Could not load the hidden comments");
  if (!hiddenRows.ok) return hiddenRows;
  const removedRows = readQueue(removed.data, "Could not load the removed comments");
  if (!removedRows.ok) return removedRows;

  return {
    ok: true,
    data: {
      comments: [...hiddenRows.data, ...removedRows.data].sort(byDecision),
      hiddenFull: hiddenRows.data.length >= MODERATED_LIST_LIMIT,
      removedFull: removedRows.data.length >= MODERATED_LIST_LIMIT,
    },
  };
}

/** One viewer's comments in every status, newest first, 20 at a time. */
export async function getViewerComments(
  client: Client,
  userId: string,
  cursor: string | null,
): Promise<QueryResult<ViewerCommentsPage>> {
  const { data, error } = await withRetry(() =>
    client.rpc("admin_viewer_comments", {
      p_user_id: userId,
      p_cursor: cursor ?? undefined,
      p_limit: VIEWER_COMMENTS_PAGE,
    }),
  );
  if (error) return fail("Could not load this viewer's comments", error);

  const parsed = z.array(viewerRowSchema).safeParse(data);
  if (!parsed.success) {
    return fail("Could not load this viewer's comments", {
      message: "The answer wasn't in the shape this screen reads.",
    });
  }

  const rows = parsed.data;
  const comments: ViewerComment[] = rows.map((row) => ({
    commentId: row.comment_id,
    body: row.body,
    status: row.status,
    createdAt: row.created_at,
    episodeId: row.episode_id,
    episodeNumber: row.episode_number,
    seriesId: row.series_id,
    seriesTitle: row.series_title,
    likeCount: row.like_count,
    reportCount: row.report_count,
  }));

  return {
    ok: true,
    data: {
      comments,
      nextCursor: rows.length === VIEWER_COMMENTS_PAGE ? rows[rows.length - 1].cursor : null,
      displayName: rows[0]?.display_name ?? null,
      suspendedUntil: running(rows[0]?.suspended_until ?? null, Date.now()),
    },
  };
}

/** Home's row: how many comments wait, and the oldest open report's time. */
export async function getReportsWaiting(client: Client): Promise<QueryResult<ReportsWaiting>> {
  const queue = await getModerationQueue(client);
  if (!queue.ok) return queue;
  return {
    ok: true,
    data: {
      count: queue.data.length,
      // The queue comes oldest report first.
      oldestReportedAt: queue.data[0]?.reportedAt ?? null,
    },
  };
}

/** Whether comments are on, for Moderation's status line. */
export async function getCommentsEnabled(client: Client): Promise<QueryResult<boolean>> {
  const { data, error } = await withRetry(() =>
    client.from("app_config").select("comments_enabled").eq("id", 1).maybeSingle(),
  );
  if (error) return fail("Could not check whether comments are on", error);
  if (!data) {
    return fail("Could not check whether comments are on", {
      message: "The settings row is missing.",
    });
  }
  return { ok: true, data: data.comments_enabled };
}

/** app_config's comment columns, for App settings' Comments card only. */
export async function getCommentSettings(client: Client): Promise<QueryResult<CommentSettings>> {
  const { data, error } = await withRetry(() =>
    client
      .from("app_config")
      .select(
        "comments_enabled, comment_auto_hide_reports, comment_limit_per_minute, comment_limit_per_day, comment_blocked_words",
      )
      .eq("id", 1)
      .maybeSingle(),
  );
  if (error) return fail("Could not load the comment settings", error);
  if (!data) {
    return fail("Could not load the comment settings", {
      message: "The settings row is missing.",
    });
  }
  return {
    ok: true,
    data: {
      commentsEnabled: data.comments_enabled,
      autoHideReports: data.comment_auto_hide_reports,
      limitPerMinute: data.comment_limit_per_minute,
      limitPerDay: data.comment_limit_per_day,
      blockedWords: data.comment_blocked_words,
    },
  };
}
