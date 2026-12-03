"use server";

import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { appConfigSchema, type AppConfigInput } from "@/lib/money-schema";
import { serverSupabase } from "@/lib/server-supabase";
import { logActivity } from "@/app/actions/activity";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";

// App settings (D13): what the Talebrim app reads from app_config through
// reader_config(), and the defaults D11 copies into a new series. The poster
// address is shown, not edited (the owner's call at D13's review). D14 adds the
// comment settings to this action.

/**
 * Saves the defaults, the minimum app version and the social-proof thresholds.
 * social_proof is written back merged over the stored object, so a key this
 * screen doesn't know is never lost.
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
    .select("social_proof")
    .eq("id", 1)
    .maybeSingle();
  if (stored.error) return actionError(describeDbError(stored.error));
  if (!stored.data) return actionError("Nothing was saved. Reload the page and try again.");

  const storedProof =
    stored.data.social_proof &&
    typeof stored.data.social_proof === "object" &&
    !Array.isArray(stored.data.social_proof)
      ? stored.data.social_proof
      : {};

  const { data, error } = await client
    .from("app_config")
    .update({
      default_free_episodes: values.defaultFreeEpisodes,
      default_coins_per_episode: values.defaultCoinsPerEpisode,
      min_supported_app_version: values.minSupportedAppVersion || null,
      social_proof: { ...storedProof, ...values.socialProof },
    })
    .eq("id", 1)
    .select("id")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  // An update RLS filters out answers 200 with no row: that is not a save.
  if (!data) return actionError("Nothing was saved. Reload the page and try again.");

  await logActivity(client, actorId, "App settings updated");

  revalidatePath("/app-settings");

  return actionOk(undefined);
}
