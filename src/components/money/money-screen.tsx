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
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { Input } from "@/components/ui/input";
import { Switch } from "@/components/ui/switch";
import { CoinPacksCard } from "@/components/money/coin-packs-card";
import { RewardTasksCard } from "@/components/money/reward-tasks-card";
import { updateMoneySettings } from "@/app/actions/money";
import {
  MAX_WAIT_HOURS,
  moneySettingsSchema,
  watchingTaskCap,
  type MoneySettingsInput,
} from "@/lib/money-schema";
import type { AppConfig, CoinPack, RewardTask } from "@/types/money";

const MONEY_FORM_ID = "money-settings-form";

function defaultValuesFor(config: AppConfig): MoneySettingsInput {
  return {
    dailyRewardLadder: [...config.dailyRewardLadder],
    streakSaverPerWeek: config.streakSaverPerWeek,
    waitUnlockEnabled: config.waitUnlockEnabled,
    waitUnlockHours: config.waitUnlockHours,
    earnedCoinExpiryDays: config.earnedCoinExpiryDays,
    restOfSeriesDiscountPct: config.restOfSeriesDiscountPct,
  };
}

/** As Settings': the screen's one ember button, live while there is something to save. */
function SaveButton({ pending }: { pending: boolean }) {
  const { formState } = useFormContext<MoneySettingsInput>();
  return (
    <Button
      type="submit"
      form={MONEY_FORM_ID}
      disabled={!formState.isDirty || !formState.isValid || pending}
    >
      {pending ? "Saving…" : "Save changes"}
    </Button>
  );
}

/**
 * Money (architecture § 14.2): the coin packs, the daily reward, free after a
 * wait, the coins' expiry and discount, and the reward tasks. The three
 * settings cards are one form with the header's Save; packs and tasks save
 * through their own dialogs, and sit outside that form so a dialog's submit
 * never reaches it.
 */
export function MoneyScreen({
  config,
  packs,
  tasks,
}: {
  config: AppConfig;
  packs: CoinPack[];
  tasks: RewardTask[];
}) {
  const form = useForm<MoneySettingsInput>({
    resolver: zodResolver(moneySettingsSchema),
    defaultValues: defaultValuesFor(config),
    mode: "onChange",
  });
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleSave(values: MoneySettingsInput) {
    setFormError(null);
    setPending(true);

    let result;
    try {
      result = await updateMoneySettings(values);
    } catch {
      setPending(false);
      setFormError("Couldn't reach the database. Check your connection and try again.");
      return;
    }

    setPending(false);

    if (!result.ok) {
      setFormError(result.formError);
      for (const [field, message] of Object.entries(result.fieldErrors ?? {})) {
        form.setError(field as FieldPath<MoneySettingsInput>, { message });
      }
      return;
    }

    toast.success("Money settings saved");
    // resetDefaultValues(), never reset(): the dashboard's AGENTS.md, Debugging Playbooks.
    form.resetDefaultValues(values);
  }

  return (
    <FormProvider {...form}>
      <div className="flex flex-col gap-6">
        <PageHeader
          breadcrumbs={[{ label: "Money" }]}
          title="Money"
          action={<SaveButton pending={pending} />}
        />

        <div className="flex max-w-[720px] flex-col gap-6">
          {formError && (
            <p className="field-group__helper field-group__helper--error">{formError}</p>
          )}

          <CoinPacksCard packs={packs} />

          <form
            id={MONEY_FORM_ID}
            onSubmit={form.handleSubmit(handleSave)}
            className="flex flex-col gap-6"
          >
            <DailyRewardCard />
            <WaitCard />
            <CoinsCard />
          </form>

          <RewardTasksCard
            tasks={tasks}
            watchingCap={watchingTaskCap(config.dailyRewardLadder)}
          />
        </div>
      </div>
    </FormProvider>
  );
}

const DAYS = [0, 1, 2, 3, 4, 5, 6] as const;

function DailyRewardCard() {
  const { control, formState } = useFormContext<MoneySettingsInput>();
  const ladder = useWatch({ control, name: "dailyRewardLadder" });
  const week = ladder.reduce((sum, day) => sum + (Number.isFinite(day) ? day : 0), 0);
  const ladderErrors = formState.errors.dailyRewardLadder;
  const ladderError =
    ladderErrors?.message ??
    DAYS.map((day) => ladderErrors?.[day]?.message).find(Boolean);

  return (
    <div className="card flex flex-col gap-6 p-6">
      <div className="flex flex-col gap-1">
        <h2 className="card__header-title">Daily reward</h2>
        <p className="card__sub-line">
          Earned coins for each day in a row, then Day 1 again. A change reaches the next claim.
        </p>
      </div>

      <div className="flex flex-col gap-1.5">
        <div className="grid grid-cols-7 gap-2">
          {DAYS.map((day) => (
            <FormField
              key={day}
              control={control}
              name={`dailyRewardLadder.${day}`}
              render={({ field }) => (
                <FormItem className="field-group">
                  <FormLabel className="field-group__label">Day {day + 1}</FormLabel>
                  <FormControl>
                    <Input
                      type="number"
                      min={0}
                      step={1}
                      value={Number.isNaN(field.value) ? "" : field.value}
                      onChange={(event) => field.onChange(event.target.valueAsNumber)}
                      onBlur={field.onBlur}
                      name={field.name}
                      ref={field.ref}
                      className="font-mono text-mono"
                    />
                  </FormControl>
                </FormItem>
              )}
            />
          ))}
        </div>
        <p className="field-group__helper">
          {week.toLocaleString("en-US")} coins a week. A watching task pays at most{" "}
          {watchingTaskCap(ladder)} coins.
        </p>
        {ladderError && (
          <p className="field-group__helper field-group__helper--error">{ladderError}</p>
        )}
      </div>

      <NumberField
        name="streakSaverPerWeek"
        label="Streak savers a week"
        min={0}
        helper="How many single missed days a streak survives in any 7 days."
      />
    </div>
  );
}

function WaitCard() {
  const { control } = useFormContext<MoneySettingsInput>();

  return (
    <div className="card flex flex-col gap-6 p-6">
      <div className="flex flex-col gap-1">
        <h2 className="card__header-title">Free after a wait</h2>
        <p className="card__sub-line">
          One locked episode of a series opens free after the wait. Subscribers don&apos;t need it.
        </p>
      </div>

      <FormField
        control={control}
        name="waitUnlockEnabled"
        render={({ field }) => (
          <FormItem className="flex items-center justify-between gap-4">
            <FormLabel className="text-body text-text">Free after a wait</FormLabel>
            <FormControl>
              <Switch checked={field.value} onCheckedChange={field.onChange} />
            </FormControl>
          </FormItem>
        )}
      />

      <NumberField
        name="waitUnlockHours"
        label="Hours to wait"
        min={1}
        max={MAX_WAIT_HOURS}
        helper={`1 to ${MAX_WAIT_HOURS}. A change reaches waits already running.`}
      />
    </div>
  );
}

function CoinsCard() {
  return (
    <div className="card flex flex-col gap-6 p-6">
      <h2 className="card__header-title">Coins</h2>

      <NumberField
        name="earnedCoinExpiryDays"
        label="Days before earned coins expire"
        min={1}
        helper="Earned coins already given keep their date. Bought coins never expire."
      />

      <NumberField
        name="restOfSeriesDiscountPct"
        label="Rest-of-series discount"
        min={0}
        max={50}
        suffix="%"
        helper="Off the coins for unlocking the rest of a series at once, 0 to 50. Reaches the next quote."
      />
    </div>
  );
}

function NumberField({
  name,
  label,
  min,
  max,
  suffix,
  helper,
}: {
  name: "streakSaverPerWeek" | "waitUnlockHours" | "earnedCoinExpiryDays" | "restOfSeriesDiscountPct";
  label: string;
  min: number;
  max?: number;
  suffix?: string;
  helper: string;
}) {
  const { control } = useFormContext<MoneySettingsInput>();

  return (
    <FormField
      control={control}
      name={name}
      render={({ field }) => (
        <FormItem className="field-group">
          <FormLabel className="field-group__label">{label}</FormLabel>
          <div className="flex items-center gap-2">
            <FormControl>
              <Input
                type="number"
                min={min}
                max={max}
                step={1}
                value={Number.isNaN(field.value) ? "" : field.value}
                onChange={(event) => field.onChange(event.target.valueAsNumber)}
                onBlur={field.onBlur}
                name={field.name}
                ref={field.ref}
                className="w-32 font-mono text-mono"
              />
            </FormControl>
            {suffix && <span className="text-body text-muted">{suffix}</span>}
          </div>
          <p className="field-group__helper">{helper}</p>
          <FormMessage />
        </FormItem>
      )}
    />
  );
}
