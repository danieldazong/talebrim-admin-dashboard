"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { requireAdmin } from "@/lib/auth";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { serverSupabase } from "@/lib/server-supabase";
import { slugFrom } from "@/lib/slug";
import { logActivity } from "@/app/actions/activity";
import {
  actionError,
  actionOk,
  describeDbError,
  type ActionResult,
} from "@/app/actions/types";

const tagId = z.string().uuid();

const SORT_MESSAGE = "Enter a whole number from 0 to 9,999 for the order";

const tagInputSchema = z.object({
  label: z
    .string()
    .trim()
    .min(1, "Label is required")
    .max(60, "Keep it to 60 characters"),
  kind: z.enum(["genre", "trope"]),
  sort: z
    .number({ message: SORT_MESSAGE })
    .int(SORT_MESSAGE)
    .min(0, SORT_MESSAGE)
    .max(9_999, SORT_MESSAGE),
});

export type TagInput = z.infer<typeof tagInputSchema>;

const GONE =
  "That tag no longer exists, or your account lacks permission to change it.";

export async function createTag(input: TagInput): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = tagInputSchema.safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const { label, kind, sort } = parsed.data;
  const slug = slugFrom(label);
  if (!slug) {
    return actionError("Check the highlighted fields.", {
      label: "Use at least one letter from A to Z, or a number.",
    });
  }

  const client = await serverSupabase();
  const { data, error } = await client
    .from("tags")
    .insert({ slug, label, kind, sort })
    .select("id")
    .single();

  // Refused rather than given "-2": two tags that read the same would split a
  // genre's series between them.
  if (error?.code === "23505") {
    return actionError("Check the highlighted fields.", {
      label: "A tag with this name already exists.",
    });
  }
  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await logActivity(client, actorId, `${label} — tag created`);

  revalidatePath("/tags");

  return actionOk(undefined);
}

/** The slug never changes: analytics read it (architecture § 13.2). */
export async function updateTag(
  id: string,
  input: TagInput,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!tagId.safeParse(id).success) return actionError("Missing tag id.");

  const parsed = tagInputSchema.safeParse(input);
  if (!parsed.success) {
    return actionError("Check the highlighted fields.", fieldErrorsFrom(parsed.error));
  }

  const { label, kind, sort } = parsed.data;
  const client = await serverSupabase();
  const { data, error } = await client
    .from("tags")
    .update({ label, kind, sort })
    .eq("id", id)
    .select("id")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await logActivity(client, actorId, `${label} — tag updated`);

  revalidatePath("/tags");

  return actionOk(undefined);
}

export async function setTagActive(
  id: string,
  isActive: boolean,
): Promise<ActionResult> {
  const actorId = await requireAdmin();

  const parsed = z
    .object({ id: tagId, isActive: z.boolean() })
    .safeParse({ id, isActive });
  if (!parsed.success) return actionError("Missing tag id.");

  const client = await serverSupabase();
  const { data, error } = await client
    .from("tags")
    .update({ is_active: isActive })
    .eq("id", id)
    .select("label")
    .maybeSingle();

  if (error) return actionError(describeDbError(error));
  if (!data) return actionError(GONE);

  await logActivity(
    client,
    actorId,
    `${data.label} — tag turned ${isActive ? "on" : "off"}`,
  );

  revalidatePath("/tags");

  return actionOk(undefined);
}

export async function deleteTag(id: string): Promise<ActionResult> {
  const actorId = await requireAdmin();

  if (!tagId.safeParse(id).success) return actionError("Missing tag id.");

  const client = await serverSupabase();

  const tag = await client
    .from("tags")
    .select("label, series_tags(count)")
    .eq("id", id)
    .maybeSingle();

  if (tag.error) return actionError(describeDbError(tag.error));
  if (!tag.data) return actionError(GONE);

  const seriesCount = tag.data.series_tags[0]?.count ?? 0;
  if (seriesCount > 0) {
    return actionError(`Used by ${seriesCount} series. Turn it off instead.`);
  }

  const { error, count } = await client
    .from("tags")
    .delete({ count: "exact" })
    .eq("id", id);

  // A series took it between the count and the delete: its key refuses.
  if (error?.code === "23503") {
    return actionError("A series uses this tag now. Turn it off instead.");
  }
  if (error) return actionError(describeDbError(error));
  if (!count) return actionError(GONE);

  await logActivity(client, actorId, `${tag.data.label} — tag deleted`);

  revalidatePath("/tags");

  return actionOk(undefined);
}
