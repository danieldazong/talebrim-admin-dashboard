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
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { SegmentedControl } from "@/components/ui/segmented-control";
import { createTag, updateTag } from "@/app/actions/tags";
import type { Tag, TagKind } from "@/types/series";

const KINDS = [
  { value: "genre", label: "Genre" },
  { value: "trope", label: "Trope" },
];

/** Creates a tag, or edits one. Its slug is made once and never changes. */
export function TagDialog({
  tag,
  nextSort,
  onClose,
}: {
  /** The tag being edited, or null for a new one. */
  tag: Tag | null;
  /** The order a new tag of each kind starts at: after the last one. */
  nextSort: Record<TagKind, number>;
  onClose: () => void;
}) {
  const [label, setLabel] = useState(tag?.label ?? "");
  const [kind, setKind] = useState<TagKind>(tag?.kind ?? "genre");
  // Until the admin types an order, a new tag's follows its kind.
  const [sortText, setSortText] = useState<string | null>(
    tag ? String(tag.sort) : null,
  );
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  const sort = sortText ?? String(nextSort[kind]);

  async function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    setErrors({});
    setFormError(null);
    setPending(true);

    const input = {
      label,
      kind,
      sort: sort.trim() === "" ? Number.NaN : Number(sort),
    };

    let result;
    try {
      result = tag ? await updateTag(tag.id, input) : await createTag(input);
    } catch {
      setPending(false);
      setFormError(
        "Couldn't reach the database. Check your connection and try again.",
      );
      return;
    }

    setPending(false);

    if (!result.ok) {
      setErrors(result.fieldErrors ?? {});
      if (!result.fieldErrors) setFormError(result.formError);
      return;
    }

    toast.success(tag ? "Tag saved" : "Tag created");
    onClose();
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{tag ? "Edit tag" : "New tag"}</DialogTitle>
          <DialogDescription>
            {tag
              ? `Its slug stays ${tag.slug}.`
              : "Viewers browse series by genre and trope."}
          </DialogDescription>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="flex flex-col gap-4">
          <div className="field-group">
            <Label htmlFor="tag-label" className="field-group__label">
              Label
            </Label>
            <Input
              id="tag-label"
              value={label}
              onChange={(event) => setLabel(event.target.value)}
              maxLength={60}
              autoComplete="off"
              disabled={pending}
            />
            {errors.label && (
              <p className="field-group__helper field-group__helper--error">
                {errors.label}
              </p>
            )}
          </div>

          <div className="field-group">
            <span className="field-group__label">Kind</span>
            <SegmentedControl
              value={kind}
              onChange={(value) => setKind(value as TagKind)}
              options={KINDS}
              disabled={pending}
              aria-label="Kind"
            />
          </div>

          <div className="field-group">
            <Label htmlFor="tag-sort" className="field-group__label">
              Order
            </Label>
            <Input
              id="tag-sort"
              type="number"
              min={0}
              value={sort}
              onChange={(event) => setSortText(event.target.value)}
              disabled={pending}
              className="w-32 font-mono text-mono"
            />
            <p className="field-group__helper">Lower numbers come first.</p>
            {errors.sort && (
              <p className="field-group__helper field-group__helper--error">
                {errors.sort}
              </p>
            )}
          </div>

          {formError && (
            <p className="field-group__helper field-group__helper--error">
              {formError}
            </p>
          )}

          <DialogFooter>
            <Button
              type="button"
              variant="muted"
              disabled={pending}
              onClick={onClose}
            >
              Cancel
            </Button>
            <Button
              type="submit"
              variant="outline"
              disabled={pending || label.trim() === ""}
            >
              {pending ? "Saving…" : tag ? "Save" : "Create"}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
