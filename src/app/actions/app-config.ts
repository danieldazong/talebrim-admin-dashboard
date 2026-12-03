"use server";

import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import {
  appConfigSchema,
  parseBlockedWords,
  type AppConfigInput,
} from "@/lib/money-schema";
import { serverSupabase } from "@/lib/server-supabase";
import { logActivity } from "@/app/actions/activity";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";
import { SOCIAL_PROOF_KEYS } from "@/types/money";

// App settings (D13, D14): what the Talebrim app reads from app_config through
// reader_config(), the defaults D11 copies into a new series, and the comment
// settings (D08's columns). The poster address is shown, not edited (the
// owner's call at D13's review).

const STORED_COLUMNS =
  "default_free_episodes, default_coins_per_episode, min_supported_app_version, social_proof, comments_enabled, comment_auto_hide_reports, comment_limit_per_minute, comment_limit_per_day, comment_blocked_words";

function sameList(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((word, index) => word === b[index]);
}

/**
 * Saves the whole form: the defaults, the minimum app version, the social-proof
 * thresholds and the comment settings. social_proof is written back merged over
 * the stored object, so a key this screen doesn't know is never lost. The log
 * gets one entry for each part that changed, and never the blocked words.
 *
 * An error is told by its message alone: a check violation on app_config
 * carries the whole row, word list included, in its details, which nothing
 * here reads or logs.
 */
export async function updateAppConfig(input: AppConfigInput): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = appConfigSchema.safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const values = parsed.data;
  const client = await serverSupabase();

  const stored = await client
    .from("app_config")
    .select(STORED_COLUMNS)
    .eq("id", 1)
    .maybeSingle();
  if (stored.error) return actionError(describeDbError(stored.error));
  if (!stored.data) return actionError("Nothing was saved. Reload the page and try again.");

  const before = stored.data;
  const storedProof =
    before.social_proof &&
    typeof before.social_proof === "object" &&
    !Array.isArray(before.social_proof)
      ? before.social_proof
      : {};
  const version = values.minSupportedAppVersion || null;
  const blockedWords = parseBlockedWords(values.comments.blockedWords);

  const appChanged =
    before.default_free_episodes !== values.defaultFreeEpisodes ||
    before.default_coins_per_episode !== values.defaultCoinsPerEpisode ||
    before.min_supported_app_version !== version ||
    SOCIAL_PROOF_KEYS.some((key) => storedProof[key] !== values.socialProof[key]);
  const switched = before.comments_enabled !== values.comments.enabled;
  const commentSettingsChanged =
    before.comment_auto_hide_reports !== values.comments.autoHideReports ||
    before.comment_limit_per_minute !== values.comments.limitPerMinute ||
    before.comment_limit_per_day !== values.comments.limitPerDay ||
    !sameList(before.comment_blocked_words, blockedWords);

  const { data, error } = await client
    .from("app_config")
    .update({
      default_free_episodes: values.defaultFreeEpisodes,
      default_coins_per_episode: values.defaultCoinsPerEpisode,
      min_supported_app_version: version,
      social_proof: { ...storedProof, ...values.socialProof },
      comments_enabled: values.comments.enabled,
      comment_auto_hide_reports: values.comments.autoHideReports,
      comment_limit_per_minute: values.comments.limitPerMinute,
      comment_limit_per_day: values.comments.limitPerDay,
      comment_blocked_words: blockedWords,
    })
    .eq("id", 1)
    .select("id")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  // An update RLS filters out answers 200 with no row: that is not a save.
  if (!data) return actionError("Nothing was saved. Reload the page and try again.");

  if (switched) {
    await logActivity(
      client,
      actorId,
      values.comments.enabled ? "Comments turned on" : "Comments turned off",
    );
  }
  if (commentSettingsChanged) await logActivity(client, actorId, "Comment settings updated");
  if (appChanged) await logActivity(client, actorId, "App settings updated");

  revalidatePath("/app-settings");
  // Moderation's status line says whether comments are on.
  revalidatePath("/moderation");

  return actionOk(undefined);
}
