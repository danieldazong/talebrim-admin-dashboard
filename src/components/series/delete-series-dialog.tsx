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
import { deleteSeries } from "@/app/actions/series";

/**
 * Only a series with no episodes can be deleted, so this takes a yes rather than
 * the typed title a story's delete asks for.
 */
export function DeleteSeriesDialog({
  seriesId,
  title,
  onClose,
}: {
  seriesId: string;
  title: string;
  onClose: () => void;
}) {
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleDelete() {
    setError(null);
    setPending(true);

    let result;
    try {
      result = await deleteSeries(seriesId);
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

    toast.success(`${title} deleted.`);
    onClose();
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Delete this series?</DialogTitle>
          <DialogDescription>
            {title} and its poster will be deleted. This can&apos;t be undone.
          </DialogDescription>
        </DialogHeader>

        {error && (
          <p className="field-group__helper field-group__helper--error">
            {error}
          </p>
        )}

        <DialogFooter>
          <Button variant="muted" disabled={pending} onClick={onClose}>
            Cancel
          </Button>
          <Button
            variant="destructive"
            disabled={pending}
            onClick={handleDelete}
          >
            {pending ? "Deleting…" : "Delete series"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
