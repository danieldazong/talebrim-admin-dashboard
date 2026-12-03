"use client";

import { useRef, useState } from "react";
import { zodResolver } from "@hookform/resolvers/zod";
import { FormProvider, useForm, useFormContext } from "react-hook-form";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { PageHeader } from "@/components/shell/page-header";
import { PosterCard } from "@/components/series/poster-card";
import { PricingCard } from "@/components/series/pricing-card";
import { PublishingCard } from "@/components/series/publishing-card";
import {
  SERIES_FORM_ID,
  SeriesDetailsCard,
} from "@/components/series/series-details-card";
import { previewFreeCount, updateSeries } from "@/app/actions/series";
import { seriesInputSchema, type SeriesInput } from "@/lib/series-schema";
import type {
  EpisodeSummary,
  FreeCountChange,
  Series,
  Tag,
} from "@/types/series";

/** A stored value the form doesn't offer reads as "Not set". */
function defaultValuesFor(series: Series): SeriesInput {
  const { shape } = seriesInputSchema;
  return {
    title: series.title,
    slug: series.slug,
    logline: series.logline,
    synopsis: series.synopsis,
    tagIds: series.tags.map((tag) => tag.id),
    originalLanguage:
      shape.originalLanguage.safeParse(series.originalLanguage).data ?? null,
    isDubbed: series.isDubbed,
    audioLanguage:
      shape.audioLanguage.safeParse(series.audioLanguage).data ?? null,
    productionType:
      shape.productionType.safeParse(series.productionType).data ?? null,
    releaseStatus: series.releaseStatus,
    featureRank: series.featureRank,
    coinsPerEpisode: series.coinsPerEpisode,
    freeEpisodeCount: series.freeEpisodeCount,
  };
}

/** As the Story editor's: ember "Save" while there is something to save. */
function SaveButton({ pending }: { pending: boolean }) {
  const { formState } = useFormContext<SeriesInput>();
  const clean = !formState.isDirty && !pending;

  return (
    <Button
      type="submit"
      form={SERIES_FORM_ID}
      variant={clean ? "outline" : "primary"}
      disabled={!formState.isDirty || !formState.isValid || pending}
    >
      {pending ? "Saving…" : clean ? "Saved" : "Save"}
    </Button>
  );
}

export function SeriesEditor({
  series,
  tags,
  episodes,
}: {
  series: Series;
  tags: Tag[];
  episodes: EpisodeSummary[];
}) {
  const form = useForm<SeriesInput>({
    resolver: zodResolver(seriesInputSchema),
    defaultValues: defaultValuesFor(series),
    mode: "onChange",
  });
  const savedTagIds = useRef(series.tags.map((tag) => tag.id));
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [freeCountChanges, setFreeCountChanges] = useState<FreeCountChange[]>([]);

  async function handleSave(values: SeriesInput) {
    setFormError(null);
    setPending(true);

    let result;
    try {
      result = await updateSeries(series.id, values);
    } catch {
      setPending(false);
      setFormError(
        "Couldn't reach the database. Check your connection and try again.",
      );
      return;
    }

    setPending(false);

    if (!result.ok) {
      setFormError(result.formError);
      for (const [field, message] of Object.entries(result.fieldErrors ?? {})) {
        form.setError(field as keyof SeriesInput, { message });
      }
      return;
    }

    const { freeCountChanged, tagsError } = result.data;

    if (tagsError) {
      setFormError(
        `The details were saved, but the tags weren't. ${tagsError}`,
      );
    } else {
      savedTagIds.current = values.tagIds;
      toast.success("Series saved");
    }

    // The baseline moves to what was stored, and so do the values the server
    // stored differently, or Save would stay dirty over saved work.
    // resetDefaultValues(), never reset(): AGENTS.md, Debugging Playbooks.
    const stored: SeriesInput = {
      ...values,
      audioLanguage: values.isDubbed ? values.audioLanguage : null,
    };
    for (const name of [
      "title",
      "slug",
      "logline",
      "synopsis",
      "audioLanguage",
    ] as const) {
      if (form.getValues(name) !== stored[name]) {
        form.setValue(name, stored[name]);
      }
    }
    form.resetDefaultValues({ ...stored, tagIds: savedTagIds.current });

    if (freeCountChanged) await reviewFreeCount();
  }

  async function reviewFreeCount() {
    try {
      const preview = await previewFreeCount(series.id);
      if (preview.ok) {
        setFreeCountChanges(preview.data);
        return;
      }
    } catch {
      // Same answer as a refusal, below.
    }
    toast.error("Couldn't check the episodes against the new free count.");
  }

  return (
    <FormProvider {...form}>
      <div className="flex flex-col gap-6">
        <PageHeader
          breadcrumbs={[
            { label: "Series", href: "/series" },
            { label: series.title },
          ]}
          backLink={{ href: "/series", label: "Series" }}
          title={series.title}
          action={<SaveButton pending={pending} />}
        />

        <div className="grid grid-cols-3 gap-6">
          <div className="col-span-2">
            <SeriesDetailsCard
              onSave={handleSave}
              formError={formError}
              tags={tags}
              slugFixed={series.publishedAt !== null}
            />
          </div>
          <div className="col-span-1 flex flex-col gap-6">
            <PosterCard seriesId={series.id} poster={series.poster} />
            <PricingCard
              seriesId={series.id}
              episodeCount={episodes.length}
              changes={freeCountChanges}
              onChangesSettled={() => setFreeCountChanges([])}
            />
          </div>
        </div>

        <PublishingCard series={series} episodes={episodes} saving={pending} />
      </div>
    </FormProvider>
  );
}
