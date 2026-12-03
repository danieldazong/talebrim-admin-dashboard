"use client";

import { useState } from "react";
import { useFormContext, type Control } from "react-hook-form";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { FreeCountDialog } from "@/components/series/free-count-dialog";
import { SERIES_FORM_ID } from "@/components/series/series-details-card";
import type { SeriesInput } from "@/lib/series-schema";
import type { FreeCountChange } from "@/types/series";

/**
 * Coins per episode and free episodes, part of the same form as the details.
 *
 * Neither number touches an existing episode: a price reaches later unlocks
 * only, and a new free count asks before it changes any episode's access
 * (architecture § 14.5).
 */
export function PricingCard({
  seriesId,
  episodeCount,
  changes,
  onChangesSettled,
}: {
  seriesId: string;
  episodeCount: number;
  /** The episodes out of step with a free count just saved. */
  changes: FreeCountChange[];
  onChangesSettled: () => void;
}) {
  const { control } = useFormContext<SeriesInput>();
  const [reviewing, setReviewing] = useState(false);

  return (
    <div className="card flex flex-col gap-6 p-6">
      <h2 className="card__header-title">Pricing</h2>

      <NumberField
        control={control}
        name="coinsPerEpisode"
        label="Coins per episode"
        min={1}
        helper="Applies to unlocks from now on. Episodes already unlocked stay unlocked."
      />

      <NumberField
        control={control}
        name="freeEpisodeCount"
        label="Free episodes"
        min={0}
        helper={
          episodeCount === 0
            ? "New episodes get the free count as they're added."
            : "New episodes get this. Existing episodes keep their own access."
        }
      />

      {changes.length > 0 && (
        <div className="flex flex-col items-start gap-3 rounded-input border border-status-warn/30 bg-status-warn/10 p-3">
          <p className="text-helper text-text">
            {changes.length === 1
              ? "1 episode doesn't match the new free count"
              : `${changes.length} episodes don't match the new free count`}
          </p>
          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={() => setReviewing(true)}
          >
            Review
          </Button>
        </div>
      )}

      {reviewing && (
        <FreeCountDialog
          seriesId={seriesId}
          changes={changes}
          onClose={() => setReviewing(false)}
          onSettled={() => {
            setReviewing(false);
            onChangesSettled();
          }}
        />
      )}
    </div>
  );
}

function NumberField({
  control,
  name,
  label,
  min,
  helper,
}: {
  control: Control<SeriesInput>;
  name: "coinsPerEpisode" | "freeEpisodeCount";
  label: string;
  min: number;
  helper: string;
}) {
  return (
    <FormField
      control={control}
      name={name}
      render={({ field }) => (
        <FormItem className="field-group">
          <FormLabel className="field-group__label">{label}</FormLabel>
          <FormControl>
            <Input
              type="number"
              min={min}
              // Enter saves from here too: this card sits outside the form.
              form={SERIES_FORM_ID}
              value={Number.isNaN(field.value) ? "" : field.value}
              onChange={(event) => field.onChange(event.target.valueAsNumber)}
              onBlur={field.onBlur}
              name={field.name}
              ref={field.ref}
              className="w-32 font-mono text-mono"
            />
          </FormControl>
          <p className="field-group__helper">{helper}</p>
          <FormMessage />
        </FormItem>
      )}
    />
  );
}
