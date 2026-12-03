"use client";

import { useState } from "react";
import { zodResolver } from "@hookform/resolvers/zod";
import {
  FormProvider,
  useForm,
  useFormContext,
  useWatch,
  type FieldPath,
} from "react-hook-form";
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
import { Switch } from "@/components/ui/switch";
import { Textarea } from "@/components/ui/textarea";
import { updateAppConfig } from "@/app/actions/app-config";
import { raisesMinimumVersion } from "@/lib/app-version";
import {
  appConfigSchema,
  parseBlockedWords,
  type AppConfigInput,
} from "@/lib/money-schema";
import type { AppConfig, SocialProofKey } from "@/types/money";
import type { CommentSettings } from "@/types/moderation";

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

/** What a save asks first, in the order it asks. */
type ConfirmStep = "commentsOn" | "commentsOff" | "version";

function defaultValuesFor(config: AppConfig, comments: CommentSettings): AppConfigInput {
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
    comments: {
      enabled: comments.commentsEnabled,
      autoHideReports: comments.autoHideReports,
      limitPerMinute: comments.limitPerMinute,
      limitPerDay: comments.limitPerDay,
      blockedWords: comments.blockedWords.join("\n"),
    },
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
 * reader_config(), the defaults a new series copies, and the comment settings
 * (D14). One form, one ember Save.
 */
export function AppSettingsScreen({
  config,
  comments,
}: {
  config: AppConfig;
  comments: CommentSettings;
}) {
  const form = useForm<AppConfigInput>({
    resolver: zodResolver(appConfigSchema),
    defaultValues: defaultValuesFor(config, comments),
    mode: "onChange",
  });
  const [savedVersion, setSavedVersion] = useState(config.minSupportedAppVersion);
  const [savedCommentsOn, setSavedCommentsOn] = useState(comments.commentsEnabled);
  const [confirming, setConfirming] = useState<{
    values: AppConfigInput;
    steps: ConfirmStep[];
  } | null>(null);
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
    setSavedCommentsOn(values.comments.enabled);
    // resetDefaultValues(), never reset(): the dashboard's AGENTS.md, Debugging Playbooks.
    form.resetDefaultValues(values);
  }

  function handleSubmit(values: AppConfigInput) {
    const steps: ConfirmStep[] = [];
    if (values.comments.enabled !== savedCommentsOn) {
      steps.push(values.comments.enabled ? "commentsOn" : "commentsOff");
    }
    if (raisesMinimumVersion(savedVersion, values.minSupportedAppVersion || null)) {
      steps.push("version");
    }
    if (steps.length === 0) {
      void save(values);
      return;
    }
    setConfirming({ values, steps });
  }

  /** The step on screen is agreed: the next one, or the save once none is left. */
  function confirmStep() {
    if (!confirming) return;
    const rest = confirming.steps.slice(1);
    if (rest.length === 0) {
      void save(confirming.values);
      return;
    }
    setConfirming({ ...confirming, steps: rest });
  }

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

          <CommentsCard />
        </form>
      </div>

      {confirming && (
        <ConfirmDialog
          step={confirming.steps[0]}
          values={confirming.values}
          pending={pending}
          onCancel={() => setConfirming(null)}
          onConfirm={confirmStep}
        />
      )}
    </FormProvider>
  );
}

/** The Comments card (D14; architecture § 12.6). */
function CommentsCard() {
  const { control } = useFormContext<AppConfigInput>();
  const blockedWords = useWatch({ control, name: "comments.blockedWords" });
  const count = parseBlockedWords(blockedWords ?? "").length;

  return (
    <div className="card flex flex-col gap-6 p-6">
      <div className="flex flex-col gap-1">
        <h2 className="card__header-title">Comments</h2>
        <p className="card__sub-line">
          Viewers comment under each episode. Their reports go to Moderation.
        </p>
      </div>

      <FormField
        control={control}
        name="comments.enabled"
        render={({ field }) => (
          <FormItem className="flex flex-col gap-1">
            <div className="flex items-center justify-between gap-4">
              <FormLabel className="text-body text-text">Comments</FormLabel>
              <FormControl>
                <Switch checked={field.value} onCheckedChange={field.onChange} />
              </FormControl>
            </div>
            <p className="field-group__helper">
              Off, the app shows no comments and nobody can post one. Nothing is deleted.
            </p>
          </FormItem>
        )}
      />

      <NumberField
        name="comments.autoHideReports"
        label="Hide a comment after"
        suffix="reports from different viewers"
        min={1}
        helper="Applies from the next report."
      />
      <NumberField
        name="comments.limitPerMinute"
        label="Comments per minute"
        min={1}
        helper="For each account."
      />
      <NumberField
        name="comments.limitPerDay"
        label="Comments per day"
        min={1}
        helper="For each account, in any 24 hours."
      />

      <FormField
        control={control}
        name="comments.blockedWords"
        render={({ field }) => (
          <FormItem className="field-group">
            <FormLabel className="field-group__label">Blocked words</FormLabel>
            <FormControl>
              <Textarea
                {...field}
                rows={10}
                placeholder="One word or phrase per line"
                autoComplete="off"
                spellCheck={false}
                className="font-mono text-mono"
              />
            </FormControl>
            <p className="field-group__helper">
              {count.toLocaleString("en-US")} {count === 1 ? "word" : "words"}. Each line
              blocks that word or phrase whole, in any case: “ass” doesn&apos;t block
              “class”. Put plurals and other spellings on their own lines. Comments already
              posted aren&apos;t checked again. Names that pose as Talebrim or its staff are
              refused without being listed.
            </p>
            <FormMessage />
          </FormItem>
        )}
      />
    </div>
  );
}

/** One confirm of a save, in the order handleSubmit queued them. */
function ConfirmDialog({
  step,
  values,
  pending,
  onCancel,
  onConfirm,
}: {
  step: ConfirmStep;
  values: AppConfigInput;
  pending: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  const version = values.minSupportedAppVersion;
  const listEmpty = parseBlockedWords(values.comments.blockedWords).length === 0;

  const words: Record<ConfirmStep, { title: string; body: React.ReactNode; action: string }> = {
    commentsOn: {
      title: "Turn comments on?",
      body: (
        <>
          Someone must check Moderation every day: the app tells viewers that every report is
          reviewed within 24 hours.
          {listEmpty && " The blocked-word list is empty."}
        </>
      ),
      action: "Turn comments on",
    },
    commentsOff: {
      title: "Turn comments off?",
      body: "Viewers won't see or post comments until you turn them on again. Nothing is deleted.",
      action: "Turn comments off",
    },
    version: {
      title: `Raise the minimum app version to ${version}?`,
      body: `Every Talebrim app older than ${version} will ask its viewer to update. Raise it only once ${version} is live in both stores.`,
      action: "Raise it",
    },
  };
  const { title, body, action } = words[step];

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onCancel()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>{body}</DialogDescription>
        </DialogHeader>
        <DialogFooter>
          <Button type="button" variant="muted" disabled={pending} onClick={onCancel}>
            Cancel
          </Button>
          <Button type="button" variant="outline" disabled={pending} onClick={onConfirm}>
            {pending ? "Saving…" : action}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function NumberField({
  name,
  label,
  min,
  helper,
  suffix,
}: {
  name:
    | "defaultFreeEpisodes"
    | "defaultCoinsPerEpisode"
    | `socialProof.${SocialProofKey}`
    | "comments.autoHideReports"
    | "comments.limitPerMinute"
    | "comments.limitPerDay";
  label: string;
  min: number;
  helper: string;
  /** Words after the field, as in "Hide a comment after [3] reports from different viewers". */
  suffix?: string;
}) {
  const { control } = useFormContext<AppConfigInput>();

  return (
    <FormField
      control={control}
      name={name}
      render={({ field }) => (
        <FormItem className="field-group">
          <FormLabel className="field-group__label">{label}</FormLabel>
          <div className="flex items-center gap-3">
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
            {suffix && <span className="text-body text-text">{suffix}</span>}
          </div>
          <p className="field-group__helper">{helper}</p>
          <FormMessage />
        </FormItem>
      )}
    />
  );
}
