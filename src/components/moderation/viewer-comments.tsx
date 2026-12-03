"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { toast } from "sonner";
import { liftSuspension, loadViewerComments } from "@/app/actions/moderation";
import {
  CommentBody,
  CommentStatusPill,
  EpisodeLink,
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
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { clerkUserIdSchema } from "@/lib/money-schema";
import type { ViewerComment, ViewerCommentsPage } from "@/types/moderation";

const UNREACHABLE = "Couldn't reach the server. Check your connection and try again.";

const count = (n: number, one: string, many: string) =>
  `${n.toLocaleString("en-US")} ${n === 1 ? one : many}`;

/** By viewer's field: by Clerk id only, never email or name (architecture § 14.2). */
export function ViewerCommentsLookup({
  initialId,
  initialError,
}: {
  initialId: string;
  initialError: string | null;
}) {
  const router = useRouter();
  const [userId, setUserId] = useState(initialId);
  const [error, setError] = useState(initialError);

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    const parsed = clerkUserIdSchema.safeParse(userId);
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? "Enter a Clerk user id");
      return;
    }
    setError(null);
    router.push(`/moderation?view=viewer&viewer=${parsed.data}`);
  }

  return (
    <form onSubmit={handleSubmit} className="card flex flex-col gap-4 p-6">
      <div className="field-group">
        <Label htmlFor="moderation-viewer-id" className="field-group__label">
          Clerk user id
        </Label>
        <div className="flex flex-wrap items-center gap-2">
          <Input
            id="moderation-viewer-id"
            value={userId}
            onChange={(event) => setUserId(event.target.value)}
            placeholder="user_…"
            autoComplete="off"
            spellCheck={false}
            aria-invalid={error !== null}
            className="w-full max-w-[420px] font-mono text-mono"
          />
          <Button type="submit" variant="outline">
            Show comments
          </Button>
        </div>
        {error && <p className="field-group__helper field-group__helper--error">{error}</p>}
      </div>
    </form>
  );
}

/**
 * One viewer's comments in every status, newest first, 20 at a time, with
 * their suspension and Lift suspension when one is running.
 */
export function ViewerComments({
  userId,
  page,
}: {
  userId: string;
  page: ViewerCommentsPage;
}) {
  const router = useRouter();
  const [more, setMore] = useState<ViewerComment[]>([]);
  const [cursor, setCursor] = useState(page.nextCursor);
  const [loading, setLoading] = useState(false);
  const [moreError, setMoreError] = useState<string | null>(null);
  const [confirmingLift, setConfirmingLift] = useState(false);
  const [lifting, setLifting] = useState(false);
  const [liftError, setLiftError] = useState<string | null>(null);

  const comments = [...page.comments, ...more];

  async function showMore() {
    if (!cursor) return;
    setLoading(true);
    setMoreError(null);
    let result;
    try {
      result = await loadViewerComments({ userId, cursor });
    } catch {
      setLoading(false);
      setMoreError(UNREACHABLE);
      return;
    }
    setLoading(false);
    if (!result.ok) {
      setMoreError(result.formError);
      return;
    }
    setMore((current) => [...current, ...result.data.comments]);
    setCursor(result.data.nextCursor);
  }

  async function lift() {
    setLifting(true);
    setLiftError(null);
    let result;
    try {
      result = await liftSuspension({ userId });
    } catch {
      setLifting(false);
      setConfirmingLift(false);
      setLiftError(UNREACHABLE);
      return;
    }
    setLifting(false);
    setConfirmingLift(false);
    if (!result.ok) {
      setLiftError(result.formError);
      return;
    }
    if (result.data.stale) toast.error(result.data.message);
    else toast.success(result.data.message);
    router.refresh();
  }

  if (comments.length === 0) {
    return (
      <div className="card p-6">
        <p className="text-body text-text">No comments from this viewer.</p>
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-6">
      {page.suspendedUntil && (
        <div className="card flex flex-col gap-3 p-6">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <p className="text-body text-text">
              Can&apos;t comment until <LocalTime iso={page.suspendedUntil} />
            </p>
            <Button
              variant="outline"
              size="sm"
              disabled={lifting}
              onClick={() => setConfirmingLift(true)}
            >
              Lift suspension
            </Button>
          </div>
          {liftError && (
            <p className="field-group__helper field-group__helper--error">{liftError}</p>
          )}
        </div>
      )}

      <div className="flex flex-col gap-3">
        <p className="text-helper text-muted">
          <span className="text-text">{page.displayName ?? "No comment name"}</span>
          {" · "}
          <span className="font-mono text-mono">{userId}</span>
        </p>

        <ul className="card flex flex-col">
          {comments.map((comment) => (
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
                <span className="text-helper text-muted">
                  <LocalTime iso={comment.createdAt} />
                </span>
                <span className="text-helper text-muted">
                  {count(comment.likeCount, "like", "likes")} ·{" "}
                  {count(comment.reportCount, "report", "reports")}
                </span>
              </div>
              <CommentBody body={comment.body} />
            </li>
          ))}
        </ul>

        {moreError && (
          <p className="field-group__helper field-group__helper--error">{moreError}</p>
        )}
        {cursor && (
          <div>
            <Button variant="outline" disabled={loading} onClick={() => void showMore()}>
              {loading ? "Loading…" : "Show more"}
            </Button>
          </div>
        )}
      </div>

      {confirmingLift && (
        <Dialog open onOpenChange={(open) => !open && !lifting && setConfirmingLift(false)}>
          <DialogContent>
            <DialogHeader>
              <DialogTitle>Lift the suspension?</DialogTitle>
              <DialogDescription>Their comments stay as they are.</DialogDescription>
            </DialogHeader>
            <DialogFooter>
              <Button
                type="button"
                variant="muted"
                disabled={lifting}
                onClick={() => setConfirmingLift(false)}
              >
                Cancel
              </Button>
              <Button type="button" variant="outline" disabled={lifting} onClick={() => void lift()}>
                {lifting ? "Saving…" : "Lift suspension"}
              </Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
      )}
    </div>
  );
}
