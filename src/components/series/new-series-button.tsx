"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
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
import { createSeries } from "@/app/actions/series";

/**
 * Asks for the title only. The series exists from then on, as a draft, so the
 * editor it opens can take a poster at once: an upload needs a saved row
 * (AGENTS.md, Project Rules).
 */
export function NewSeriesButton({
  variant = "primary",
}: {
  variant?: "primary" | "outline";
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [title, setTitle] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  function handleOpenChange(next: boolean) {
    if (pending) return;
    setOpen(next);
    if (!next) {
      setTitle("");
      setError(null);
    }
  }

  async function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    setError(null);
    setPending(true);

    let result;
    try {
      result = await createSeries({ title });
    } catch {
      setPending(false);
      setError(
        "Couldn't reach the database. Check your connection and try again.",
      );
      return;
    }

    if (!result.ok) {
      setPending(false);
      setError(result.fieldErrors?.title ?? result.formError);
      return;
    }

    toast.success("Series created");
    // Still pending: the dialog goes with this screen when the editor opens.
    router.push(`/series/${result.data.id}`);
  }

  return (
    <>
      <Button type="button" variant={variant} onClick={() => setOpen(true)}>
        New series
      </Button>

      <Dialog open={open} onOpenChange={handleOpenChange}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>New series</DialogTitle>
            <DialogDescription>
              It starts as a draft. Viewers see nothing until you publish it.
            </DialogDescription>
          </DialogHeader>

          <form onSubmit={handleSubmit} className="flex flex-col gap-4">
            <div className="field-group">
              <Label htmlFor="new-series-title" className="field-group__label">
                Title
              </Label>
              <Input
                id="new-series-title"
                value={title}
                onChange={(event) => {
                  setTitle(event.target.value);
                  setError(null);
                }}
                autoComplete="off"
                disabled={pending}
              />
              {error && (
                <p className="field-group__helper field-group__helper--error">
                  {error}
                </p>
              )}
            </div>

            <DialogFooter>
              <Button
                type="button"
                variant="muted"
                disabled={pending}
                onClick={() => handleOpenChange(false)}
              >
                Cancel
              </Button>
              <Button
                type="submit"
                variant="outline"
                disabled={pending || title.trim() === ""}
              >
                {pending ? "Creating…" : "Create"}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}
