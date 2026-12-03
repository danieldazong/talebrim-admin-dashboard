"use client";

import { useState } from "react";
import { zodResolver } from "@hookform/resolvers/zod";
import { FormProvider, useForm, useFormContext, type FieldPath } from "react-hook-form";
import { toast } from "sonner";
import { PageHeader } from "@/components/shell/page-header";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { Input } from "@/components/ui/input";
import { updateAppConfig } from "@/app/actions/app-config";
import { raisesMinimumVersion } from "@/lib/app-version";
import { appConfigSchema, type AppConfigInput } from "@/lib/money-schema";
import type { AppConfig, SocialProofKey } from "@/types/money";

const APP_SETTINGS_FORM_ID = "app-settings-form";

/** § 12.2's thresholds, in the words an admin reads; "(v1.1)" on what v1 doesn't show. */
const SOCIAL_PROOF_FIELDS: { key: SocialProofKey; label: string; helper: string }[] = [
  {
    key: "like_count_min",
    label: "Likes before a count shows",
    helper: "Below this, the app says “Like” instead of a number.",
  },
  {
    key: "comment_count_min",
    label: "Comments before a count shows",
    helper: "Below this, the app says “Comments” instead of a number.",
  },
  {
    key: "new_label_days",
    label: "Days a series is new",
    helper: "A series carries “New” for this many days after it launches.",
  },
  {
    key: "rising_top_percent",
    label: "Rising: top percent of new series (v1.1)",
    helper: "A new series in this top share by viewers in 24 hours is “Rising”. 1 to 100.",
  },
  {
    key: "rising_min_viewers_24h",
    label: "Rising: viewers in 24 hours (v1.1)",
    helper: "And it needs at least this many viewers in 24 hours.",
  },
  {
    key: "top_in_tag_min_series",
    label: "Top 10 in a tag: live series (v1.1)",
    helper: "“Top 10 in {tag}” shows only when the tag has at least this many live series.",
  },
];

function defaultValuesFor(config: AppConfig): AppConfigInput {
  const socialProof = {} as AppConfigInput["socialProof"];
  for (const { key } of SOCIAL_PROOF_FIELDS) {
    // A key missing from the stored object starts empty, so Save asks for it.
    socialProof[key] = config.socialProof[key] ?? Number.NaN;
  }
  return {
    defaultFreeEpisodes: config.defaultFreeEpisodes,
    defaultCoinsPerEpisode: config.defaultCoinsPerEpisode,
    minSupportedAppVersion: config.minSupportedAppVersion ?? "",
    socialProof,
  };
}

function SaveButton({ pending }: { pending: boolean }) {
  const { formState } = useFormContext<AppConfigInput>();
  return (
    <Button
      type="submit"
      form={APP_SETTINGS_FORM_ID}
      disabled={!formState.isDirty || !formState.isValid || pending}
    >
      {pending ? "Saving…" : "Save changes"}
    </Button>
  );
}

/**
 * App settings (architecture § 14.2): what the Talebrim app reads through
 * reader_config(), and the defaults a new series copies. One form, one ember
 * Save. D14 adds a Comments card to it.
 */
export function AppSettingsScreen({ config }: { config: AppConfig }) {
  const form = useForm<AppConfigInput>({
    resolver: zodResolver(appConfigSchema),
    defaultValues: defaultValuesFor(config),
    mode: "onChange",
  });
  const [savedVersion, setSavedVersion] = useState(config.minSupportedAppVersion);
  const [confirming, setConfirming] = useState<AppConfigInput | null>(null);
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function save(values: AppConfigInput) {
    setFormError(null);
    setPending(true);

    let result;
    try {
      result = await updateAppConfig(values);
    } catch {
      setPending(false);
      setConfirming(null);
      setFormError("Couldn't reach the database. Check your connection and try again.");
      return;
    }

    setPending(false);
    setConfirming(null);

    if (!result.ok) {
      setFormError(result.formError);
      for (const [field, message] of Object.entries(result.fieldErrors ?? {})) {
        form.setError(field as FieldPath<AppConfigInput>, { message });
      }
      return;
    }

    toast.success("App settings saved");
    setSavedVersion(values.minSupportedAppVersion || null);
    // resetDefaultValues(), never reset(): the dashboard's AGENTS.md, Debugging Playbooks.
    form.resetDefaultValues(values);
  }

  function handleSubmit(values: AppConfigInput) {
    if (raisesMinimumVersion(savedVersion, values.minSupportedAppVersion || null)) {
      setConfirming(values);
      return;
    }
    void save(values);
  }

  const version = confirming?.minSupportedAppVersion ?? "";

  return (
    <FormProvider {...form}>
      <div className="flex flex-col gap-6">
        <PageHeader
          breadcrumbs={[{ label: "App settings" }]}
          title="App settings"
          subLine="What the Talebrim app reads. Your team and account are in Settings."
          action={<SaveButton pending={pending} />}
        />

        <form
          id={APP_SETTINGS_FORM_ID}
          onSubmit={form.handleSubmit(handleSubmit)}
          className="flex max-w-[720px] flex-col gap-6"
        >
          {formError && (
            <p className="field-group__helper field-group__helper--error">{formError}</p>
          )}

          <div className="card flex flex-col gap-6 p-6">
            <h2 className="card__header-title">Defaults for new series</h2>
            <NumberField
              name="defaultFreeEpisodes"
              label="Free episodes"
              min={0}
              helper="Copied into a series when it's created. Existing series keep their own."
            />
            <NumberField
              name="defaultCoinsPerEpisode"
              label="Coins per episode"
              min={1}
              helper="Copied into a series when it's created. Existing series keep their own."
            />
          </div>

          <div className="card flex flex-col gap-2 p-6">
            <h2 className="card__header-title">Posters</h2>
            <span className="field-group__label">Poster address</span>
            <p className="break-all font-mono text-mono text-text">{config.posterCdnDomain}</p>
            <p className="field-group__helper">
              Every poster address starts with this. Changing it needs a developer.
            </p>
          </div>

          <div className="card flex flex-col gap-6 p-6">
            <h2 className="card__header-title">The app</h2>
            <FormField
              control={form.control}
              name="minSupportedAppVersion"
              render={({ field }) => (
                <FormItem className="field-group">
                  <FormLabel className="field-group__label">Minimum app version</FormLabel>
                  <FormControl>
                    <Input
                      {...field}
                      placeholder="None"
                      autoComplete="off"
                      spellCheck={false}
                      className="w-40 font-mono text-mono"
                    />
                  </FormControl>
                  <p className="field-group__helper">
                    Older apps ask their viewer to update. Leave it empty and every version is fine.
                  </p>
                  <FormMessage />
                </FormItem>
              )}
            />
          </div>

          <div className="card flex flex-col gap-6 p-6">
            <div className="flex flex-col gap-1">
              <h2 className="card__header-title">Social proof</h2>
              <p className="card__sub-line">
                Below these, the app shows no number. Every number it shows is real.
              </p>
            </div>
            {SOCIAL_PROOF_FIELDS.map(({ key, label, helper }) => (
              <NumberField
                key={key}
                name={`socialProof.${key}`}
                label={label}
                min={1}
                helper={helper}
              />
            ))}
          </div>
        </form>
      </div>

      {confirming && (
        <Dialog open onOpenChange={(open) => !open && !pending && setConfirming(null)}>
          <DialogContent>
            <DialogHeader>
              <DialogTitle>Raise the minimum app version to {version}?</DialogTitle>
              <DialogDescription>
                Every Talebrim app older than {version} will ask its viewer to update. Raise it
                only once {version} is live in both stores.
              </DialogDescription>
            </DialogHeader>
            <DialogFooter>
              <Button
                type="button"
                variant="muted"
                disabled={pending}
                onClick={() => setConfirming(null)}
              >
                Cancel
              </Button>
              <Button
                type="button"
                variant="outline"
                disabled={pending}
                onClick={() => void save(confirming)}
              >
                {pending ? "Saving…" : "Raise it"}
              </Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
      )}
    </FormProvider>
  );
}

function NumberField({
  name,
  label,
  min,
  helper,
}: {
  name: "defaultFreeEpisodes" | "defaultCoinsPerEpisode" | `socialProof.${SocialProofKey}`;
  label: string;
  min: number;
  helper: string;
}) {
  const { control } = useFormContext<AppConfigInput>();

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
              step={1}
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
