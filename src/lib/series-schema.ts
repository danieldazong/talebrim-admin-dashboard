import { z } from "zod";
import { LANGUAGES } from "@/data/languages";
import { MAX_SLUG_LENGTH, SLUG_PATTERN } from "@/lib/slug";

// The series editor's form and updateSeries() validate with this one schema,
// so a field the form accepts is never one the server refuses.

const languageCode = z.enum(LANGUAGES.map((language) => language.code));

/** Catches a typing slip before the column's own limit answers in raw Postgres text. */
const MAX_NUMBER = 9_999;

function wholeNumber(min: number, label: string) {
  const message = `Enter a whole number from ${min} to 9,999 for ${label}`;
  return z.number({ message }).int(message).min(min, message).max(MAX_NUMBER, message);
}

export const seriesInputSchema = z.object({
  title: z.string().trim().min(1, "Title is required"),
  slug: z
    .string()
    .trim()
    .min(1, "Slug is required")
    .max(MAX_SLUG_LENGTH, `Keep it to ${MAX_SLUG_LENGTH} characters`)
    .regex(SLUG_PATTERN, "Use lowercase letters, numbers and single hyphens"),
  logline: z.string().trim().max(120, "Keep it to 120 characters"),
  synopsis: z.string().trim().max(600, "Keep it to 600 characters"),
  /** In the series' own order. */
  tagIds: z.array(z.string().uuid()),
  originalLanguage: languageCode.nullable(),
  isDubbed: z.boolean(),
  /** Kept only while the series is dubbed. */
  audioLanguage: languageCode.nullable(),
  // No "ai": AI-made series wait until after launch (the owner, 2026-12-02).
  productionType: z.enum(["live_action", "animation"]).nullable(),
  releaseStatus: z.enum(["ongoing", "complete"]),
  featureRank: wholeNumber(1, "the editorial order").nullable(),
  coinsPerEpisode: wholeNumber(1, "the coins"),
  freeEpisodeCount: wholeNumber(0, "the free episodes"),
});

export type SeriesInput = z.infer<typeof seriesInputSchema>;
