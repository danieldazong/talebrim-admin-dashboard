"use client";

import { useFormContext, useWatch } from "react-hook-form";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import {
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { SegmentedControl } from "@/components/ui/segmented-control";
import { Switch } from "@/components/ui/switch";
import { TagPicker } from "@/components/series/tag-picker";
import { LANGUAGES } from "@/data/languages";
import { MATURITY_LEVELS } from "@/data/maturity-levels";
import type { SeriesInput } from "@/lib/series-schema";
import type { Tag } from "@/types/series";

export const SERIES_FORM_ID = "series-form";

/** Radix's Select can't hold an empty value, so "none" stands for it. */
const NOT_SET = "none";

const PRODUCTION_TYPES = [
  { value: "live_action", label: "Live action" },
  { value: "animation", label: "Animation" },
];

const RELEASE_STATUSES = [
  { value: "ongoing", label: "Ongoing" },
  { value: "complete", label: "Complete" },
];

const MATURE = MATURITY_LEVELS.find((level) => level.value === "mature_17");

/** A select of nullable values. Its first option clears it. */
function NullableSelect({
  name,
  label,
  options,
  helper,
}: {
  name: "originalLanguage" | "audioLanguage" | "productionType";
  label: string;
  options: readonly { value: string; label: string }[];
  helper?: string;
}) {
  const { control } = useFormContext<SeriesInput>();

  return (
    <FormField
      control={control}
      name={name}
      render={({ field }) => (
        <FormItem className="field-group">
          <FormLabel className="field-group__label">{label}</FormLabel>
          <Select
            value={field.value ?? NOT_SET}
            onValueChange={(value) =>
              field.onChange(value === NOT_SET ? null : value)
            }
          >
            <FormControl>
              <SelectTrigger>
                <SelectValue />
              </SelectTrigger>
            </FormControl>
            <SelectContent>
              <SelectItem value={NOT_SET}>Not set</SelectItem>
              {options.map((option) => (
                <SelectItem key={option.value} value={option.value}>
                  {option.label}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          {helper && <p className="field-group__helper">{helper}</p>}
          <FormMessage />
        </FormItem>
      )}
    />
  );
}

const LANGUAGE_OPTIONS = LANGUAGES.map(({ code, label }) => ({
  value: code,
  label,
}));

export function SeriesDetailsCard({
  onSave,
  formError,
  tags,
  slugFixed,
}: {
  onSave: (values: SeriesInput) => void;
  formError: string | null;
  tags: Tag[];
  /** True once the series has been published: share links use the slug. */
  slugFixed: boolean;
}) {
  const form = useFormContext<SeriesInput>();
  const logline = useWatch({ control: form.control, name: "logline" });
  const synopsis = useWatch({ control: form.control, name: "synopsis" });
  const isDubbed = useWatch({ control: form.control, name: "isDubbed" });

  return (
    <div className="card flex flex-col gap-6 p-6">
      <h2 className="card__header-title">Series details</h2>

      {formError && (
        <p className="field-group__helper field-group__helper--error">
          {formError}
        </p>
      )}

      <form
        id={SERIES_FORM_ID}
        onSubmit={form.handleSubmit(onSave)}
        className="flex flex-col gap-6"
      >
        <FormField
          control={form.control}
          name="title"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">Title</FormLabel>
              <FormControl>
                <Input {...field} />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        <FormField
          control={form.control}
          name="slug"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">Slug</FormLabel>
              <FormControl>
                <Input
                  {...field}
                  readOnly={slugFixed}
                  className={
                    slugFixed
                      ? "bg-page font-mono text-mono"
                      : "font-mono text-mono"
                  }
                />
              </FormControl>
              <p className="field-group__helper">
                {slugFixed
                  ? "Fixed since it was first published."
                  : "Share links will use it from v1.1."}
              </p>
              <FormMessage />
            </FormItem>
          )}
        />

        <FormField
          control={form.control}
          name="logline"
          render={({ field }) => (
            <FormItem className="field-group">
              <div className="flex items-center justify-between">
                <FormLabel className="field-group__label">Logline</FormLabel>
                <span className="font-mono text-mono text-muted">
                  {logline.length} / 120
                </span>
              </div>
              <FormControl>
                <Input {...field} maxLength={120} />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        <FormField
          control={form.control}
          name="synopsis"
          render={({ field }) => (
            <FormItem className="field-group">
              <div className="flex items-center justify-between">
                <FormLabel className="field-group__label">Synopsis</FormLabel>
                <span className="font-mono text-mono text-muted">
                  {synopsis.length} / 600
                </span>
              </div>
              <FormControl>
                <Textarea {...field} rows={5} maxLength={600} />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        <FormField
          control={form.control}
          name="tagIds"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">Tags</FormLabel>
              <FormControl>
                <TagPicker
                  value={field.value}
                  onChange={field.onChange}
                  tags={tags}
                />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        <div className="field-group">
          <span className="field-group__label">Maturity</span>
          <p className="text-body text-text">{MATURE?.label}</p>
          <p className="field-group__helper">Every series is for adults.</p>
        </div>

        <NullableSelect
          name="originalLanguage"
          label="Original language"
          options={LANGUAGE_OPTIONS}
        />

        <FormField
          control={form.control}
          name="isDubbed"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">Dubbed</FormLabel>
              <FormControl>
                <Switch checked={field.value} onCheckedChange={field.onChange} />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        {/*
          Hidden, not unmounted: a field that mounts after the form registers
          during its own render, which sets state in the editor (AGENTS.md,
          Debugging Playbooks).
        */}
        <div className={isDubbed ? undefined : "hidden"}>
          <NullableSelect
            name="audioLanguage"
            label="Audio language"
            options={LANGUAGE_OPTIONS}
            helper="The language spoken in the video. Generated captions use it."
          />
        </div>

        <NullableSelect
          name="productionType"
          label="Production type"
          options={PRODUCTION_TYPES}
        />

        <FormField
          control={form.control}
          name="releaseStatus"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">
                Release status
              </FormLabel>
              <FormControl>
                <SegmentedControl
                  value={field.value}
                  onChange={field.onChange}
                  options={RELEASE_STATUSES}
                  aria-label="Release status"
                />
              </FormControl>
              <FormMessage />
            </FormItem>
          )}
        />

        <FormField
          control={form.control}
          name="featureRank"
          render={({ field }) => (
            <FormItem className="field-group">
              <FormLabel className="field-group__label">
                Editorial order
              </FormLabel>
              <FormControl>
                <Input
                  type="number"
                  min={1}
                  value={
                    field.value === null || Number.isNaN(field.value)
                      ? ""
                      : field.value
                  }
                  onChange={(event) =>
                    field.onChange(
                      event.target.value === ""
                        ? null
                        : event.target.valueAsNumber,
                    )
                  }
                  onBlur={field.onBlur}
                  name={field.name}
                  ref={field.ref}
                  className="w-32 font-mono text-mono"
                />
              </FormControl>
              <p className="field-group__helper">
                Lower numbers come first for viewers with no history. Leave empty
                to sort by newest.
              </p>
              <FormMessage />
            </FormItem>
          )}
        />
      </form>
    </div>
  );
}
