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
import { Textarea } from "@/components/ui/textarea";
import { NumberInput, numberFrom } from "@/components/money/dialog-fields";
import { saveRewardTask } from "@/app/actions/money";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { rewardTaskSchema, type RewardTaskInput } from "@/lib/money-schema";
import type { RewardTask, TaskCadence, TaskRuleType } from "@/types/money";

const OFFLINE = "Couldn't reach the database. Check your connection and try again.";

const RULES = [
  { value: "follows", label: "Follow series" },
  { value: "episodes_finished", label: "Finish episodes" },
];

const CADENCES = [
  { value: "once", label: "Once" },
  { value: "daily", label: "Daily" },
];

/**
 * Adds a task, or edits one. Its rule is one of the two types D06's functions
 * check, with the count as a field, never typed as JSON. The slug is set once.
 * A "follow" task is once only. Changing a saved task's cadence asks first,
 * because it reopens the task to everyone who claimed it.
 */
export function RewardTaskDialog({
  task,
  nextSort,
  watchingCap,
  onClose,
}: {
  /** The task being edited, or null for a new one. */
  task: RewardTask | null;
  nextSort: number;
  watchingCap: number;
  onClose: () => void;
}) {
  const [slug, setSlug] = useState(task?.slug ?? "");
  const [label, setLabel] = useState(task?.label ?? "");
  const [description, setDescription] = useState(task?.description ?? "");
  const [ruleType, setRuleType] = useState<TaskRuleType>(task?.rule?.type ?? "follows");
  const [ruleCount, setRuleCount] = useState(task?.rule ? String(task.rule.count) : "");
  const [cadence, setCadence] = useState<TaskCadence>(task?.cadence ?? "once");
  const [coins, setCoins] = useState(task ? String(task.coins) : "");
  const [sort, setSort] = useState(String(task?.sort ?? nextSort));
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [confirmingCadence, setConfirmingCadence] = useState(false);
  const [pending, setPending] = useState(false);

  // A follow task is once only: choosing it sets the cadence.
  const effectiveCadence: TaskCadence = ruleType === "follows" ? "once" : cadence;
  const locked = pending || confirmingCadence;

  function readInput(): RewardTaskInput | null {
    const parsed = rewardTaskSchema.safeParse({
      slug,
      label,
      description,
      coins: numberFrom(coins),
      cadence: effectiveCadence,
      ruleType,
      ruleCount: numberFrom(ruleCount),
      sort: numberFrom(sort),
    });
    if (!parsed.success) {
      setErrors(fieldErrorsFrom(parsed.error));
      return null;
    }
    return parsed.data;
  }

  async function save(input: RewardTaskInput) {
    setPending(true);
    let result;
    try {
      result = await saveRewardTask(input, task ? "update" : "create");
    } catch {
      setPending(false);
      setConfirmingCadence(false);
      setFormError(OFFLINE);
      return;
    }
    setPending(false);

    if (!result.ok) {
      setConfirmingCadence(false);
      setErrors(result.fieldErrors ?? {});
      if (!result.fieldErrors) setFormError(result.formError);
      return;
    }

    toast.success(task ? "Reward task saved" : "Reward task added. It's off until you turn it on.");
    onClose();
  }

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    event.stopPropagation();
    setErrors({});
    setFormError(null);

    const input = readInput();
    if (!input) return;

    if (task && input.cadence !== task.cadence && !confirmingCadence) {
      setConfirmingCadence(true);
      return;
    }
    void save(input);
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>{task ? "Edit reward task" : "Add reward task"}</DialogTitle>
          <DialogDescription>
            {task
              ? "Claims already made keep what they paid. A change reaches later claims."
              : "Only things done inside the app. It's saved off, so you can check it first."}
          </DialogDescription>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="flex flex-col gap-4">
          <div className="field-group">
            <Label htmlFor="task-slug" className="field-group__label">
              Slug
            </Label>
            {task ? (
              <p id="task-slug" className="break-all font-mono text-mono text-text">
                {task.slug}
              </p>
            ) : (
              <Input
                id="task-slug"
                value={slug}
                onChange={(event) => setSlug(event.target.value)}
                maxLength={40}
                autoComplete="off"
                spellCheck={false}
                disabled={locked}
                className="font-mono text-mono"
              />
            )}
            <p className="field-group__helper">
              {task
                ? "It stays as it is: claims point at it."
                : "Lowercase letters, numbers and underscores, starting with a letter, such as follow_three. It can't change once saved."}
            </p>
            {errors.slug && (
              <p className="field-group__helper field-group__helper--error">{errors.slug}</p>
            )}
          </div>

          <div className="field-group">
            <Label htmlFor="task-label" className="field-group__label">
              Label
            </Label>
            <Input
              id="task-label"
              value={label}
              onChange={(event) => setLabel(event.target.value)}
              maxLength={60}
              autoComplete="off"
              disabled={locked}
            />
            <p className="field-group__helper">What viewers read in Rewards.</p>
            {errors.label && (
              <p className="field-group__helper field-group__helper--error">{errors.label}</p>
            )}
          </div>

          <div className="field-group">
            <Label htmlFor="task-description" className="field-group__label">
              Description
            </Label>
            <Textarea
              id="task-description"
              value={description}
              onChange={(event) => setDescription(event.target.value)}
              maxLength={160}
              rows={2}
              disabled={locked}
            />
            {errors.description && (
              <p className="field-group__helper field-group__helper--error">
                {errors.description}
              </p>
            )}
          </div>

          <div className="field-group">
            <span className="field-group__label">Rule</span>
            <SegmentedControl
              value={ruleType}
              onChange={(value) => setRuleType(value as TaskRuleType)}
              options={RULES}
              disabled={locked}
              aria-label="Rule"
            />
          </div>

          <div className="flex flex-wrap gap-4">
            <NumberInput
              id="task-count"
              label={ruleType === "follows" ? "Series to follow" : "Episodes to finish"}
              value={ruleCount}
              onChange={setRuleCount}
              min={1}
              disabled={locked}
              error={errors.ruleCount}
            />
            <NumberInput
              id="task-coins"
              label="Coins"
              value={coins}
              onChange={setCoins}
              min={1}
              disabled={locked}
              error={errors.coins}
            />
            <NumberInput
              id="task-sort"
              label="Order"
              value={sort}
              onChange={setSort}
              min={0}
              disabled={locked}
              error={errors.sort}
            />
          </div>
          {ruleType === "episodes_finished" && (
            <p className="field-group__helper -mt-2">
              Pays at most {watchingCap} coins, whatever is set here: a fourteenth of the daily
              reward&apos;s week.
            </p>
          )}

          <div className="field-group">
            <span className="field-group__label">Cadence</span>
            {ruleType === "follows" ? (
              <p className="text-body text-text">Once</p>
            ) : (
              <SegmentedControl
                value={cadence}
                onChange={(value) => setCadence(value as TaskCadence)}
                options={CADENCES}
                disabled={locked}
                aria-label="Cadence"
              />
            )}
            <p className="field-group__helper">
              {ruleType === "follows"
                ? "A follow task is once only: a daily one would pay every day for the same follows."
                : effectiveCadence === "daily"
                  ? "Once each day, counting the episodes finished that day. One daily watching task can be on at a time."
                  : "Once per viewer, counting every episode they've finished."}
            </p>
            {errors.cadence && (
              <p className="field-group__helper field-group__helper--error">{errors.cadence}</p>
            )}
          </div>

          {confirmingCadence && (
            <div className="flex flex-col gap-1 rounded-input border border-status-warn/30 bg-status-warn/10 p-3">
              <p className="text-helper font-medium text-text">Change the cadence?</p>
              <p className="text-helper text-text">
                Everyone who has claimed this task can claim it again.
              </p>
            </div>
          )}

          {formError && (
            <p className="field-group__helper field-group__helper--error">{formError}</p>
          )}

          <DialogFooter>
            <Button
              type="button"
              variant="muted"
              disabled={pending}
              onClick={confirmingCadence ? () => setConfirmingCadence(false) : onClose}
            >
              {confirmingCadence ? "Back" : "Cancel"}
            </Button>
            <Button type="submit" variant="outline" disabled={pending}>
              {pending
                ? "Saving…"
                : confirmingCadence
                  ? "Change cadence"
                  : task
                    ? "Save"
                    : "Add task"}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
