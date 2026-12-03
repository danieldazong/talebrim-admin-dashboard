import Link from "next/link";
import type { CommentStatus, ReportReason } from "@/types/moderation";

/** The app's words for each report reason (design § 10.15), so both sides read the same. */
export const REASON_WORDS: Record<ReportReason, string> = {
  spam: "Spam",
  harassment: "Harassment or hate",
  sexual: "Sexual content",
  spoiler: "Spoiler",
  other: "Something else",
};

const STATUS_PILL: Record<CommentStatus, { label: string; className: string }> = {
  visible: { label: "Visible", className: "status-pill--ok" },
  hidden: { label: "Hidden", className: "status-pill--warn" },
  removed: { label: "Removed", className: "status-pill--destructive" },
};

/** A comment's status as a labelled pill, never colour alone. */
export function CommentStatusPill({ status }: { status: CommentStatus }) {
  const pill = STATUS_PILL[status];
  return <span className={`status-pill ${pill.className} w-fit shrink-0`}>{pill.label}</span>;
}

/** "{series}, episode 7", opening that series' editor. */
export function EpisodeLink({
  seriesId,
  seriesTitle,
  episodeNumber,
}: {
  seriesId: string;
  seriesTitle: string;
  episodeNumber: number;
}) {
  return (
    <Link
      href={`/series/${seriesId}`}
      className="text-helper text-muted underline-offset-2 hover:text-text hover:underline"
    >
      {seriesTitle}, episode {episodeNumber}
    </Link>
  );
}

/**
 * A comment in full, as plain text. React escapes it, so it is never HTML, and
 * it is never cut short: a decision is made on the whole comment.
 */
export function CommentBody({ id, body }: { id?: string; body: string }) {
  return (
    <p id={id} className="whitespace-pre-wrap break-words text-body text-text">
      {body}
    </p>
  );
}
