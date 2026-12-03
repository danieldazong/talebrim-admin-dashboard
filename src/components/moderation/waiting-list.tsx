"use client";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { toast } from "sonner";
import { resolveReport, type ResolveReportInput } from "@/app/actions/moderation";
import {
  CommentBody,
  CommentStatusPill,
  EpisodeLink,
  REASON_WORDS,
} from "@/components/moderation/comment-parts";
import { LocalTime } from "@/components/shell/local-time";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { SegmentedControl } from "@/components/ui/segmented-control";
import {
  REPORT_REASONS,
  SUSPENSION_DAYS,
  type ModeratedComment,
  type SuspensionDays,
} from "@/types/moderation";

/** A waiting comment, with how long ago its first open report came in (worked out on the server). */
export type WaitingComment = ModeratedComment & { firstReportAge: string };

type OpenDialog =
  | { kind: "remove"; comment: WaitingComment }
  | { kind: "suspend"; comment: WaitingComment; days: SuspensionDays };

const UNREACHABLE = "Couldn't reach the server. Check your connection and try again.";

const daysWord = (days: number) => `${days} ${days === 1 ? "day" : "days"}`;

function reportedWords(comment: WaitingComment): string {
  return comment.reports === 1
    ? `Reported by 1 viewer, ${comment.firstReportAge} ago`
    : `Reported by ${comment.reports} viewers, the first ${comment.firstReportAge} ago`;
}

function reasonWords(comment: WaitingComment): string {
  return REPORT_REASONS.filter((reason) => comment.reasons[reason])
    .map((reason) => `${REASON_WORDS[reason]} ${comment.reasons[reason]}`)
    .join(" · ");
}

/**
 * Waiting (§ 14.2): comments with an open report, the oldest report first.
 * One list, scrolled by the page. Keep takes one click; Remove and "Remove and
 * suspend" ask first, showing the comment. A decided row leaves the list.
 */
export function WaitingList({ comments }: { comments: WaitingComment[] }) {
  const router = useRouter();
  const [decided, setDecided] = useState<ReadonlySet<string>>(new Set());
  const [pendingId, setPendingId] = useState<string | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [dialog, setDialog] = useState<OpenDialog | null>(null);

  const rows = comments.filter((comment) => !decided.has(comment.commentId));

  function setError(commentId: string, message: string | null) {
    setErrors((current) => {
      const next = { ...current };
      if (message === null) delete next[commentId];
      else next[commentId] = message;
      return next;
    });
  }

  async function decide(comment: WaitingComment, decision: ResolveReportInput) {
    setPendingId(comment.commentId);
    setError(comment.commentId, null);

    let result;
    try {
      result = await resolveReport(decision);
    } catch {
      setPendingId(null);
      setDialog(null);
      setError(comment.commentId, UNREACHABLE);
      return;
    }

    setPendingId(null);
    setDialog(null);

    if (!result.ok) {
      // A failed decision keeps the row and says why above its buttons.
      setError(comment.commentId, result.formError);
      return;
    }
    if (result.data.stale) {
      toast.error(result.data.message);
      router.refresh();
      return;
    }
    toast.success(result.data.message);
    setDecided((current) => new Set(current).add(comment.commentId));
    router.refresh();
  }

  if (rows.length === 0) {
    return (
      <div className="card p-6">
        <p className="text-body text-text">No reports waiting.</p>
      </div>
    );
  }

  return (
    <>
      <ul className="card flex flex-col">
        {rows.map((comment) => {
          const bodyId = `comment-${comment.commentId}`;
          const pending = pendingId === comment.commentId;
          const reportId = comment.reportId;
          return (
            <li
              key={comment.commentId}
              className="flex flex-col gap-3 border-b border-border p-6 last:border-0"
            >
              <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
                <CommentStatusPill status={comment.status} />
                <EpisodeLink
                  seriesId={comment.seriesId}
                  seriesTitle={comment.seriesTitle}
                  episodeNumber={comment.episodeNumber}
                />
                <span className="text-helper text-muted">{reportedWords(comment)}</span>
              </div>

              <CommentBody id={bodyId} body={comment.body} />

              <p className="text-helper text-muted">{reasonWords(comment)}</p>

              <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-helper text-muted">
                <span className="text-text">{comment.authorName ?? "No name"}</span>
                <Link
                  href={`/moderation?view=viewer&viewer=${comment.authorId}`}
                  className="font-mono text-mono underline-offset-2 hover:text-text hover:underline"
                >
                  {comment.authorId}
                </Link>
                {comment.suspendedUntil && (
                  <span>
                    Suspended until <LocalTime iso={comment.suspendedUntil} />
                  </span>
                )}
              </div>

              {errors[comment.commentId] && (
                <p className="field-group__helper field-group__helper--error">
                  {errors[comment.commentId]}
                </p>
              )}

              <div className="flex flex-wrap gap-2">
                <Button
                  variant="outline"
                  size="sm"
                  aria-describedby={bodyId}
                  disabled={pending || reportId === null}
                  onClick={() =>
                    reportId && void decide(comment, { reportId, action: "keep" })
                  }
                >
                  {pending ? "Saving…" : "Keep"}
                </Button>
                <Button
                  variant="destructive"
                  size="sm"
                  aria-describedby={bodyId}
                  disabled={pending || reportId === null}
                  onClick={() => setDialog({ kind: "remove", comment })}
                >
                  Remove
                </Button>
                <Button
                  variant="destructive"
                  size="sm"
                  aria-describedby={bodyId}
                  disabled={pending || reportId === null}
                  onClick={() => setDialog({ kind: "suspend", comment, days: 7 })}
                >
                  Remove and suspend
                </Button>
              </div>
            </li>
          );
        })}
      </ul>

      {dialog && (
        <Dialog
          open
          onOpenChange={(open) => !open && pendingId === null && setDialog(null)}
        >
          <DialogContent>
            <DialogHeader>
              <DialogTitle>
                {dialog.kind === "remove"
                  ? "Remove this comment?"
                  : "Remove this comment and suspend its author?"}
              </DialogTitle>
              <DialogDescription>
                {dialog.kind === "remove"
                  ? "Viewers won't see it. It can be restored from Hidden and removed."
                  : "Viewers won't see it, and its author can't comment for the time you choose. A longer suspension they already have stays. It can be restored from Hidden and removed."}
              </DialogDescription>
            </DialogHeader>

            <div className="max-h-[40vh] overflow-y-auto rounded-input border border-border bg-page p-4">
              <CommentBody body={dialog.comment.body} />
            </div>

            {dialog.kind === "suspend" && (
              <div className="flex flex-col gap-2">
                <span className="field-group__label">Suspend for</span>
                <SegmentedControl
                  aria-label="Suspend for"
                  value={String(dialog.days)}
                  options={SUSPENSION_DAYS.map((days) => ({
                    value: String(days),
                    label: daysWord(days),
                  }))}
                  disabled={pendingId !== null}
                  onChange={(value) =>
                    setDialog({ ...dialog, days: Number(value) as SuspensionDays })
                  }
                />
              </div>
            )}

            <DialogFooter>
              <Button
                type="button"
                variant="muted"
                disabled={pendingId !== null}
                onClick={() => setDialog(null)}
              >
                Cancel
              </Button>
              <Button
                type="button"
                variant="destructive"
                disabled={pendingId !== null}
                onClick={() => {
                  const reportId = dialog.comment.reportId;
                  if (!reportId) return;
                  void decide(
                    dialog.comment,
                    dialog.kind === "remove"
                      ? { reportId, action: "remove" }
                      : { reportId, action: "remove_and_suspend", suspendDays: dialog.days },
                  );
                }}
              >
                {pendingId !== null
                  ? "Saving…"
                  : dialog.kind === "remove"
                    ? "Remove"
                    : `Remove and suspend for ${daysWord(dialog.days)}`}
              </Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
      )}
    </>
  );
}
