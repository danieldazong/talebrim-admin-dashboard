"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { toast } from "sonner";
import { restoreComment } from "@/app/actions/moderation";
import {
  CommentBody,
  CommentStatusPill,
  EpisodeLink,
} from "@/components/moderation/comment-parts";
import { LocalTime } from "@/components/shell/local-time";
import { Button } from "@/components/ui/button";
import type { ModeratedLists } from "@/types/moderation";

const UNREACHABLE = "Couldn't reach the server. Check your connection and try again.";

/**
 * Hidden and removed, the newest decision first. Restore takes one click, as
 * Keep does: the comment is visible again and its open reports close. Its
 * author's suspension, if any, stays.
 */
export function ModeratedList({ lists }: { lists: ModeratedLists }) {
  const router = useRouter();
  const [restored, setRestored] = useState<ReadonlySet<string>>(new Set());
  const [pendingId, setPendingId] = useState<string | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});

  const rows = lists.comments.filter((comment) => !restored.has(comment.commentId));

  function setError(commentId: string, message: string | null) {
    setErrors((current) => {
      const next = { ...current };
      if (message === null) delete next[commentId];
      else next[commentId] = message;
      return next;
    });
  }

  async function restore(commentId: string, suspended: boolean) {
    setPendingId(commentId);
    setError(commentId, null);

    let result;
    try {
      result = await restoreComment({ commentId });
    } catch {
      setPendingId(null);
      setError(commentId, UNREACHABLE);
      return;
    }

    setPendingId(null);

    if (!result.ok) {
      // A failed restore keeps the row and says why above its button.
      setError(commentId, result.formError);
      return;
    }
    if (result.data.stale) {
      toast.error(result.data.message);
      router.refresh();
      return;
    }
    toast.success(
      suspended ? `${result.data.message} Its author's suspension stays.` : result.data.message,
    );
    setRestored((current) => new Set(current).add(commentId));
    router.refresh();
  }

  if (rows.length === 0) {
    return (
      <div className="card p-6">
        <p className="text-body text-text">Nothing hidden or removed.</p>
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-3">
      <ul className="card flex flex-col">
        {rows.map((comment) => {
          const bodyId = `comment-${comment.commentId}`;
          const pending = pendingId === comment.commentId;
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
                {comment.decidedAt && (
                  <span className="text-helper text-muted">
                    {comment.status === "removed" ? "Removed" : "Hidden"}{" "}
                    <LocalTime iso={comment.decidedAt} />
                  </span>
                )}
              </div>

              <CommentBody id={bodyId} body={comment.body} />

              {errors[comment.commentId] && (
                <p className="field-group__helper field-group__helper--error">
                  {errors[comment.commentId]}
                </p>
              )}

              <div>
                <Button
                  variant="outline"
                  size="sm"
                  aria-describedby={bodyId}
                  disabled={pending}
                  onClick={() => void restore(comment.commentId, comment.suspendedUntil !== null)}
                >
                  {pending ? "Saving…" : "Restore"}
                </Button>
              </div>
            </li>
          );
        })}
      </ul>
      {(lists.hiddenFull || lists.removedFull) && (
        <p className="text-helper text-muted">The newest 200 of each.</p>
      )}
    </div>
  );
}
