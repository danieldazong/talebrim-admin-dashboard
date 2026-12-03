"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { adjustCoinsSchema, type AdjustCoinsInput } from "@/lib/money-schema";
import { serverSupabase } from "@/lib/server-supabase";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";

// Viewer support (D13; architecture § 14.2). Coins change only through
// admin_adjust_coins(), which takes the viewer's lock, writes the transaction
// the viewer reads in their history, and writes its own activity_log row: this
// action calls it and nothing else, and logs nothing (one adjustment, one row).

const balanceSchema = z.object({
  available: z.number().int(),
  purchased: z.number().int(),
  earned: z.number().int(),
  debt: z.number().int(),
});

const answerSchema = z.discriminatedUnion("status", [
  z.object({ status: z.literal("adjusted"), balance: balanceSchema }),
  z.object({ status: z.literal("insufficient"), coins: z.number().int() }),
  z.object({ status: z.literal("invalid") }),
]);

const BUCKET_WORD = { purchased: "bought", earned: "earned" } as const;

/** Adds or removes coins in one bucket, with a reason the viewer reads. */
export async function adjustViewerCoins(
  input: AdjustCoinsInput,
): Promise<ActionResult<{ available: number }>> {
  await requireAdmin();

  const parsed = adjustCoinsSchema.safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const { userId, direction, amount, bucket, reason } = parsed.data;
  const client = await serverSupabase();
  const { data, error } = await client.rpc("admin_adjust_coins", {
    p_user_id: userId,
    p_amount: direction === "add" ? amount : -amount,
    p_bucket: bucket,
    p_reason: reason,
  });

  if (error) return actionError(describeDbError(error));

  const answer = answerSchema.safeParse(data);
  if (!answer.success) {
    return actionError("The answer wasn't one this screen knows. Reload the page to see what changed.");
  }

  revalidatePath(`/viewers/${userId}`);

  switch (answer.data.status) {
    case "adjusted":
      return actionOk({ available: answer.data.balance.available });
    case "insufficient":
      return actionError(
        `This viewer has only ${answer.data.coins.toLocaleString("en-US")} ${BUCKET_WORD[bucket]} coins.`,
      );
    case "invalid":
      return actionError("Check the amount and the reason.");
  }
}
