"use client";

import { useState } from "react";
import { useFormContext } from "react-hook-form";
import { toast } from "sonner";
import { Check, Circle } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { SeriesStatusPill } from "@/components/series/series-status-pill";
import { publishSeries, takeDownSeries } from "@/app/actions/series";
import { publishChecklist } from "@/lib/series-rules";
import type { SeriesInput } from "@/lib/series-schema";
import type { EpisodeSummary, Series } from "@/types/series";

const NETWORK_ERROR =
  "Couldn't reach the database. Check your connection and try again.";

/**
 * The only place a series' status changes. The server checks the list again, so
 * what is shown here is a reading of it, not the gate.
 */
export function PublishingCard({
  series,
  episodes,
  saving,
}: {
  series: Series;
  episodes: EpisodeSummary[];
  saving: boolean;
}) {
  const { formState } = useFormContext<SeriesInput>();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [confirmingTakeDown, setConfirmingTakeDown] = useState(false);

  const isPublished = series.status === "published";
  const unsaved = formState.isDirty;
  const checklist = publishChecklist(series.poster !== null, episodes);

  // Worth knowing, never a reason to refuse: a series may go live without them.
  const gaps = [
    series.logline === "" && "logline",
    series.synopsis === "" && "synopsis",
    !series.tags.some((tag) => tag.isActive) && "tags",
    series.originalLanguage === null && "language",
  ].filter((gap): gap is string => typeof gap === "string");

  async function run(
    action: (seriesId: string) => ReturnType<typeof publishSeries>,
    done: string,
  ): Promise<void> {
    setError(null);
    setPending(true);

    let result;
    try {
      result = await action(series.id);
    } catch {
      setPending(false);
      setError(NETWORK_ERROR);
      return;
    }

    setPending(false);

    if (!result.ok) {
      setError(result.formError);
      return;
    }

    setConfirmingTakeDown(false);
    toast.success(done);
  }

  return (
    <div className="card flex flex-col gap-4 p-6">
      <div className="card__header">
        <div className="flex items-center gap-3">
          <h2 className="card__header-title">Publishing</h2>
          <SeriesStatusPill status={series.status} />
        </div>
        {isPublished ? (
          <Button
            type="button"
            variant="destructive"
            disabled={pending}
            onClick={() => {
              setError(null);
              setConfirmingTakeDown(true);
            }}
          >
            Take down
          </Button>
        ) : (
          <div className="flex items-center gap-3">
            {unsaved && (
              <span className="text-helper text-muted">
                Save your changes first
              </span>
            )}
            <Button
              type="button"
              // One ember button at a time: Save has it while there are changes.
              variant={unsaved ? "outline" : "primary"}
              disabled={unsaved || saving || pending}
              onClick={() => void run(publishSeries, "Series published")}
            >
              {pending ? "Publishing…" : "Publish"}
            </Button>
          </div>
        )}
      </div>

      <ul className="flex flex-col gap-2">
        {checklist.map((item) => (
          <li key={item.key} className="flex items-center gap-2 text-body">
            {item.done ? (
              <Check className="h-4 w-4 text-status-ok" aria-hidden="true" />
            ) : (
              <Circle className="h-4 w-4 text-muted" aria-hidden="true" />
            )}
            <span className="text-text">{item.label}</span>
            {item.done ? (
              <span className="sr-only">Done</span>
            ) : item.key === "poster" ? (
              <a href="#poster" className="text-helper text-muted underline">
                {item.missing}
              </a>
            ) : (
              // TODO(dashboard-episodes): link to the Episodes screen (D12).
              <span className="text-helper text-muted">{item.missing}</span>
            )}
          </li>
        ))}
      </ul>

      {gaps.length > 0 && (
        <p className="field-group__helper text-status-warn">
          {isPublished ? "Published" : "Draft"} · missing {gaps.join(", ")}.
        </p>
      )}

      {error && !confirmingTakeDown && (
        <p className="field-group__helper field-group__helper--error">{error}</p>
      )}

      <Dialog
        open={confirmingTakeDown}
        onOpenChange={(open) => {
          if (pending) return;
          setConfirmingTakeDown(open);
          if (!open) setError(null);
        }}
      >
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Take down this series?</DialogTitle>
            <DialogDescription>
              Viewers lose access at once. Coins already spent stay as unlocks.
            </DialogDescription>
          </DialogHeader>
          {error && (
            <p className="field-group__helper field-group__helper--error">
              {error}
            </p>
          )}
          <DialogFooter>
            <Button
              variant="muted"
              disabled={pending}
              onClick={() => setConfirmingTakeDown(false)}
            >
              Cancel
            </Button>
            <Button
              variant="destructive"
              disabled={pending}
              onClick={() => void run(takeDownSeries, "Series taken down")}
            >
              {pending ? "Taking down…" : "Take down"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
