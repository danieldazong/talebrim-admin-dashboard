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
import { adjustViewerCoins } from "@/app/actions/viewers";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { adjustCoinsSchema, type AdjustCoinsInput } from "@/lib/money-schema";

const DIRECTIONS = [
  { value: "add", label: "Add" },
  { value: "remove", label: "Remove" },
];

const BUCKETS = [
  { value: "purchased", label: "Bought" },
  { value: "earned", label: "Earned" },
];

const BUCKET_WORD = { purchased: "bought", earned: "earned" } as const;

/**
 * Adds or removes coins through admin_adjust_coins(), which writes the
 * viewer's history and the activity log itself. The reason is saved where the
 * viewer reads it. A confirm names it all before anything changes.
 */
export function AdjustCoinsDialog({
  userId,
  earnedCoinExpiryDays,
  onClose,
}: {
  userId: string;
  /** Null when the setting couldn't be read. */
  earnedCoinExpiryDays: number | null;
  onClose: () => void;
}) {
  const [direction, setDirection] = useState<AdjustCoinsInput["direction"]>("add");
  const [amount, setAmount] = useState("");
  const [bucket, setBucket] = useState<AdjustCoinsInput["bucket"]>("purchased");
  const [reason, setReason] = useState("");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [confirming, setConfirming] = useState<AdjustCoinsInput | null>(null);
  const [pending, setPending] = useState(false);

  function handleReview(event: React.FormEvent) {
    event.preventDefault();
    event.stopPropagation();
    setErrors({});
    setFormError(null);

    const parsed = adjustCoinsSchema.safeParse({
      userId,
      direction,
      amount: amount.trim() === "" ? Number.NaN : Number(amount),
      bucket,
      reason,
    });
    if (!parsed.success) {
      setErrors(fieldErrorsFrom(parsed.error));
      return;
    }
    setConfirming(parsed.data);
  }

  async function handleConfirm() {
    if (!confirming) return;
    setPending(true);

    let result;
    try {
      result = await adjustViewerCoins(confirming);
    } catch {
      setPending(false);
      setConfirming(null);
      setFormError("Couldn't reach the database. Check your connection and try again.");
      return;
    }

    setPending(false);

    if (!result.ok) {
      setConfirming(null);
      setErrors(result.fieldErrors ?? {});
      if (!result.fieldErrors) setFormError(result.formError);
      return;
    }

    toast.success(
      `Coins ${confirming.direction === "add" ? "added" : "removed"}. Available now: ${result.data.available.toLocaleString("en-US")}.`,
    );
    onClose();
  }

  const summary =
    confirming &&
    `${confirming.direction === "add" ? "Add" : "Remove"} ${confirming.amount.toLocaleString("en-US")} ${BUCKET_WORD[confirming.bucket]} coins ${confirming.direction === "add" ? "to" : "from"} ${userId}?`;

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent className="max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>{confirming ? "Check the change" : "Adjust coins"}</DialogTitle>
          <DialogDescription>
            {confirming ? (
              <span className="break-all">{summary}</span>
            ) : (
              "The change and its reason go in the viewer's coin history."
            )}
          </DialogDescription>
        </DialogHeader>

        {confirming ? (
          <div className="flex flex-col gap-4">
            <div className="field-group">
              <span className="field-group__label">Reason</span>
              <p className="whitespace-pre-wrap break-words text-body text-text">
                {confirming.reason}
              </p>
            </div>
            <DialogFooter>
              <Button
                type="button"
                variant="muted"
                disabled={pending}
                onClick={() => setConfirming(null)}
              >
                Back
              </Button>
              <Button
                type="button"
                variant="outline"
                disabled={pending}
                onClick={() => void handleConfirm()}
              >
                {pending
                  ? "Saving…"
                  : confirming.direction === "add"
                    ? "Add coins"
                    : "Remove coins"}
              </Button>
            </DialogFooter>
          </div>
        ) : (
          <form onSubmit={handleReview} className="flex flex-col gap-4">
            <div className="field-group">
              <span className="field-group__label">Change</span>
              <SegmentedControl
                value={direction}
                onChange={(value) => setDirection(value as AdjustCoinsInput["direction"])}
                options={DIRECTIONS}
                aria-label="Add or remove"
              />
            </div>

            <div className="field-group">
              <Label htmlFor="adjust-amount" className="field-group__label">
                Coins
              </Label>
              <Input
                id="adjust-amount"
                type="number"
                min={1}
                step={1}
                value={amount}
                onChange={(event) => setAmount(event.target.value)}
                className="w-36 font-mono text-mono"
              />
              {errors.amount && (
                <p className="field-group__helper field-group__helper--error">{errors.amount}</p>
              )}
            </div>

            <div className="field-group">
              <span className="field-group__label">Kind</span>
              <SegmentedControl
                value={bucket}
                onChange={(value) => setBucket(value as AdjustCoinsInput["bucket"])}
                options={BUCKETS}
                aria-label="Bought or earned coins"
              />
              <p className="field-group__helper">
                {bucket === "purchased"
                  ? "Bought coins never expire, and pay off any debt first."
                  : earnedCoinExpiryDays === null
                    ? "Earned coins expire after the days set in Money."
                    : `Earned coins expire after ${earnedCoinExpiryDays} days.`}
              </p>
            </div>

            <div className="field-group">
              <Label htmlFor="adjust-reason" className="field-group__label">
                Reason
              </Label>
              <Textarea
                id="adjust-reason"
                value={reason}
                onChange={(event) => setReason(event.target.value)}
                maxLength={500}
                rows={3}
              />
              <p className="field-group__helper">
                Saved in the viewer&apos;s coin history. Write it as a sentence the viewer could
                read.
              </p>
              {errors.reason && (
                <p className="field-group__helper field-group__helper--error">{errors.reason}</p>
              )}
            </div>

            {formError && (
              <p className="field-group__helper field-group__helper--error">{formError}</p>
            )}

            <DialogFooter>
              <Button type="button" variant="muted" onClick={onClose}>
                Cancel
              </Button>
              <Button type="submit" variant="outline">
                Review
              </Button>
            </DialogFooter>
          </form>
        )}
      </DialogContent>
    </Dialog>
  );
}
