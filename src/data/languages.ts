export type Language = {
  /** BCP 47. */
  code: string;
  label: string;
};

/**
 * English, then the eleven other languages Cloudflare's AI captions support
 * (architecture § 6.2). More join as content arrives.
 */
export const LANGUAGES = [
  { code: "en", label: "English" },
  { code: "cs", label: "Czech" },
  { code: "nl", label: "Dutch" },
  { code: "fr", label: "French" },
  { code: "de", label: "German" },
  { code: "it", label: "Italian" },
  { code: "ja", label: "Japanese" },
  { code: "ko", label: "Korean" },
  { code: "pl", label: "Polish" },
  { code: "pt", label: "Portuguese" },
  { code: "ru", label: "Russian" },
  { code: "es", label: "Spanish" },
] as const satisfies Language[];

export type LanguageCode = (typeof LANGUAGES)[number]["code"];
