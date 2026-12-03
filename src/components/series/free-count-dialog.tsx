"use client";

import { useState } from "react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { applyFreeCount } from "@/app/actions/series";
import type { FreeCountChange } from "@/types/series";

/** Lists every episode the new free count would change, then asks. */
export function FreeCountDialog({
  seriesId,
  changes,
  onClose,
  onSettled,
}: {
  seriesId: string;
  changes: FreeCountChange[];
  /** Closed without an answer: the review stays on the card. */
  onClose: () => void;
  /** Applied, or kept as they are. */
  onSettled: () => void;
}) {
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleApply() {
    setError(null);
    setPending(true);

    let result;
    try {
      result = await applyFreeCount(
        seriesId,
        changes.map((change) => change.id),
      );
    } catch {
      setPending(false);
      setError(
        "Couldn't reach the database. Check your connection and try again.",
      );
      return;
    }

    setPending(false);

    if (!result.ok) {
      setError(result.formError);
      return;
    }

    const { changed } = result.data;
    toast.success(
      changed === 1 ? "1 episode updated" : `${changed} episodes updated`,
    );
    onSettled();
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Apply the new free count?</DialogTitle>
          <DialogDescription>
            These episodes keep their access until you change it here.
          </DialogDescription>
        </DialogHeader>

        <ul className="max-h-[304px] overflow-y-auto rounded-input border border-border">
          {changes.map((change) => (
            <li
              key={change.id}
              className="border-b border-border px-3 py-2 text-body text-text last:border-0"
            >
              Episode {change.number} · becomes {change.access}
            </li>
          ))}
        </ul>

        {error && (
          <p className="field-group__helper field-group__helper--error">
            {error}
          </p>
        )}

        <DialogFooter>
          <Button variant="muted" disabled={pending} onClick={onSettled}>
            Keep them as they are
          </Button>
          <Button variant="outline" disabled={pending} onClick={handleApply}>
            {pending
              ? "Applying…"
              : changes.length === 1
                ? "Apply to 1 episode"
                : `Apply to ${changes.length} episodes`}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
