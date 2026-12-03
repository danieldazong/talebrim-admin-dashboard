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
import { deleteTag } from "@/app/actions/tags";
import type { Tag } from "@/types/series";

export function DeleteTagDialog({
  tag,
  onClose,
}: {
  tag: Tag;
  onClose: () => void;
}) {
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleDelete() {
    setError(null);
    setPending(true);

    let result;
    try {
      result = await deleteTag(tag.id);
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

    toast.success(`${tag.label} deleted.`);
    onClose();
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Delete this tag?</DialogTitle>
          <DialogDescription>
            {tag.label} will be deleted. No series uses it. This can&apos;t be
            undone.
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
            {pending ? "Deleting…" : "Delete tag"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
