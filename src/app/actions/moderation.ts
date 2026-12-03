"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { requireAdmin } from "@/lib/auth";
import { clerkUserIdSchema } from "@/lib/money-schema";
import { getViewerComments } from "@/lib/moderation-queries";
import { serverSupabase } from "@/lib/server-supabase";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";
import type { DecisionOutcome, ViewerCommentsPage } from "@/types/moderation";

// Moderation (D14; architecture § 14.2). Each decision calls one of D08's
// admin functions and nothing else: the function takes the comment's lock,
// settles every open report of the comment, and writes the one activity_log
// row itself, naming no viewer. So these actions log nothing.

const UNKNOWN_ANSWER =
  "The answer wasn't one this screen knows. Reload the page to see what changed.";

function revalidateModeration() {
  revalidatePath("/moderation");
  // Home's row counts the comments waiting.
  revalidatePath("/");
}

const resolveSchema = z.discriminatedUnion("action", [
  z.strictObject({ reportId: z.guid(), action: z.literal("keep") }),
  z.strictObject({ reportId: z.guid(), action: z.literal("remove") }),
  z.strictObject({
    reportId: z.guid(),
    action: z.literal("remove_and_suspend"),
    suspendDays: z.union([z.literal(1), z.literal(7), z.literal(30)]),
  }),
]);

export type ResolveReportInput = z.infer<typeof resolveSchema>;

const resolveAnswer = z.object({
  status: z.enum(["resolved", "already_resolved", "unavailable"]),
});

function resolvedWords(decision: ResolveReportInput): string {
  switch (decision.action) {
    case "keep":
      return "Comment kept.";
    case "remove":
      return "Comment removed.";
    case "remove_and_suspend":
      return `Comment removed. Its author can't comment for ${decision.suspendDays} ${
        decision.suspendDays === 1 ? "day" : "days"
      }.`;
  }
}

/** Keep, Remove, or Remove and suspend: one decision settles every open report of the comment. */
export async function resolveReport(
  input: ResolveReportInput,
): Promise<ActionResult<DecisionOutcome>> {
  await requireAdmin();

  const parsed = resolveSchema.safeParse(input);
  if (!parsed.success) return actionError("This decision couldn't be read. Reload the page and try again.");

  const decision = parsed.data;
  const client = await serverSupabase();
  const { data, error } = await client.rpc("admin_resolve_report", {
    p_report_id: decision.reportId,
    p_action: decision.action,
    p_suspend_days: decision.action === "remove_and_suspend" ? decision.suspendDays : undefined,
  });

  if (error) return actionError(describeDbError(error));

  const answer = resolveAnswer.safeParse(data);
  if (!answer.success) return actionError(UNKNOWN_ANSWER);

  revalidateModeration();

  switch (answer.data.status) {
    case "resolved":
      return actionOk({ stale: false, message: resolvedWords(decision) });
    case "already_resolved":
      return actionOk({ stale: true, message: "Another decision was made on this comment first." });
    case "unavailable":
      // No such report: the author deleted the comment, and its reports went with it.
      return actionOk({ stale: true, message: "Its author deleted this comment." });
  }
}

const restoreSchema = z.strictObject({ commentId: z.guid() });

const restoreAnswer = z.object({
  status: z.enum(["restored", "already_visible", "unavailable"]),
});

/** Makes a hidden or removed comment visible again, and closes its open reports as kept. */
export async function restoreComment(
  input: z.infer<typeof restoreSchema>,
): Promise<ActionResult<DecisionOutcome>> {
  await requireAdmin();

  const parsed = restoreSchema.safeParse(input);
  if (!parsed.success) return actionError("This comment couldn't be read. Reload the page and try again.");

  const client = await serverSupabase();
  const { data, error } = await client.rpc("admin_restore_comment", {
    p_comment_id: parsed.data.commentId,
  });

  if (error) return actionError(describeDbError(error));

  const answer = restoreAnswer.safeParse(data);
  if (!answer.success) return actionError(UNKNOWN_ANSWER);

  revalidateModeration();

  switch (answer.data.status) {
    case "restored":
      return actionOk({ stale: false, message: "Comment restored." });
    case "already_visible":
      return actionOk({ stale: true, message: "This comment is already visible." });
    case "unavailable":
      return actionOk({ stale: true, message: "This comment no longer exists." });
  }
}

const liftSchema = z.strictObject({ userId: clerkUserIdSchema });

const liftAnswer = z.object({ status: z.enum(["lifted", "not_suspended"]) });

/** Ends a viewer's suspension from commenting. Their comments stay as they are. */
export async function liftSuspension(
  input: z.infer<typeof liftSchema>,
): Promise<ActionResult<DecisionOutcome>> {
  await requireAdmin();

  const parsed = liftSchema.safeParse(input);
  if (!parsed.success) return actionError("That isn't a Clerk user id.");

  const client = await serverSupabase();
  const { data, error } = await client.rpc("admin_lift_suspension", {
    p_user_id: parsed.data.userId,
  });

  if (error) return actionError(describeDbError(error));

  const answer = liftAnswer.safeParse(data);
  if (!answer.success) return actionError(UNKNOWN_ANSWER);

  revalidateModeration();

  return answer.data.status === "lifted"
    ? actionOk({ stale: false, message: "Suspension lifted. They can comment again." })
    : actionOk({ stale: true, message: "This viewer's suspension had already ended." });
}

const moreSchema = z.strictObject({
  userId: clerkUserIdSchema,
  cursor: z.string().min(1).max(200),
});

/** "Show more" in By viewer: the next 20 of one viewer's comments. A read, so nothing is revalidated. */
export async function loadViewerComments(
  input: z.infer<typeof moreSchema>,
): Promise<ActionResult<ViewerCommentsPage>> {
  await requireAdmin();

  const parsed = moreSchema.safeParse(input);
  if (!parsed.success) return actionError("Reload the page and try again.");

  const page = await getViewerComments(
    await serverSupabase(),
    parsed.data.userId,
    parsed.data.cursor,
  );
  return page.ok ? actionOk(page.data) : actionError(page.error);
}
