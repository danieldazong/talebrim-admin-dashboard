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
import { NumberInput, SwitchRow, numberFrom } from "@/components/money/dialog-fields";
import { saveCoinPack } from "@/app/actions/money";
import { fieldErrorsFrom } from "@/lib/field-errors";
import { coinPackSchema, type CoinPackInput } from "@/lib/money-schema";
import type { CoinPack } from "@/types/money";

const OFFLINE = "Couldn't reach the database. Check your connection and try again.";

/**
 * Adds a pack, or edits one. No price field: the stores set prices. A new pack
 * is saved turned off, and a saved pack's product id is read-only. Changing a
 * saved pack's coins asks first, because the next purchase credits the new
 * number.
 */
export function CoinPackDialog({
  pack,
  nextSort,
  onClose,
}: {
  /** The pack being edited, or null for a new one. */
  pack: CoinPack | null;
  /** The order a new pack starts at: after the last one. */
  nextSort: number;
  onClose: () => void;
}) {
  const [productId, setProductId] = useState(pack?.productId ?? "");
  const [coins, setCoins] = useState(pack ? String(pack.coins) : "");
  const [bonusCoins, setBonusCoins] = useState(pack ? String(pack.bonusCoins) : "0");
  const [isFirstTopUp, setIsFirstTopUp] = useState(pack?.isFirstTopUp ?? false);
  const [bestValue, setBestValue] = useState(pack?.bestValue ?? false);
  const [sort, setSort] = useState(String(pack?.sort ?? nextSort));
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [confirmingCoins, setConfirmingCoins] = useState(false);
  const [pending, setPending] = useState(false);

  function readInput(): CoinPackInput | null {
    const parsed = coinPackSchema.safeParse({
      productId,
      coins: numberFrom(coins),
      bonusCoins: numberFrom(bonusCoins),
      isFirstTopUp,
      bestValue,
      sort: numberFrom(sort),
    });
    if (!parsed.success) {
      setErrors(fieldErrorsFrom(parsed.error));
      return null;
    }
    return parsed.data;
  }

  async function save(input: CoinPackInput) {
    setPending(true);
    let result;
    try {
      result = await saveCoinPack(input, pack ? "update" : "create");
    } catch {
      setPending(false);
      setConfirmingCoins(false);
      setFormError(OFFLINE);
      return;
    }
    setPending(false);

    if (!result.ok) {
      setConfirmingCoins(false);
      setErrors(result.fieldErrors ?? {});
      if (!result.fieldErrors) setFormError(result.formError);
      return;
    }

    toast.success(pack ? "Coin pack saved" : "Coin pack added. It's off until you turn it on.");
    onClose();
  }

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    event.stopPropagation();
    setErrors({});
    setFormError(null);

    const input = readInput();
    if (!input) return;

    if (pack && input.coins !== pack.coins && !confirmingCoins) {
      setConfirmingCoins(true);
      return;
    }
    void save(input);
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{pack ? "Edit coin pack" : "Add coin pack"}</DialogTitle>
          <DialogDescription>
            {pack
              ? "Its product id stays as it is: both stores know the pack by it."
              : "Use the product id you'll give it in both stores. It can't change once saved."}
          </DialogDescription>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="flex flex-col gap-4">
          <div className="field-group">
            <Label htmlFor="pack-product-id" className="field-group__label">
              Product id
            </Label>
            {pack ? (
              <p id="pack-product-id" className="break-all font-mono text-mono text-text">
                {pack.productId}
              </p>
            ) : (
              <Input
                id="pack-product-id"
                value={productId}
                onChange={(event) => setProductId(event.target.value)}
                maxLength={100}
                autoComplete="off"
                spellCheck={false}
                disabled={pending}
                className="font-mono text-mono"
              />
            )}
            {!pack && (
              <p className="field-group__helper">
                Lowercase letters, numbers and underscores, starting with a letter, such as
                talebrim_coins_550.
              </p>
            )}
            {errors.productId && (
              <p className="field-group__helper field-group__helper--error">{errors.productId}</p>
            )}
          </div>

          <div className="flex flex-wrap gap-4">
            <NumberInput
              id="pack-coins"
              label="Coins"
              value={coins}
              onChange={setCoins}
              min={1}
              disabled={pending || confirmingCoins}
              error={errors.coins}
            />
            <NumberInput
              id="pack-bonus"
              label="Bonus coins"
              value={bonusCoins}
              onChange={setBonusCoins}
              min={0}
              disabled={pending || confirmingCoins}
              error={errors.bonusCoins}
            />
            <NumberInput
              id="pack-sort"
              label="Order"
              value={sort}
              onChange={setSort}
              min={0}
              disabled={pending || confirmingCoins}
              error={errors.sort}
            />
          </div>
          <p className="field-group__helper -mt-2">
            Bonus coins are bought coins too, so they never expire. Lower orders come first.
          </p>

          <SwitchRow
            id="pack-first-top-up"
            label="First top-up"
            helper="Offered only to a viewer who has never bought coins. One can be on at a time."
            checked={isFirstTopUp}
            onChange={setIsFirstTopUp}
            disabled={pending || confirmingCoins}
          />
          <SwitchRow
            id="pack-best-value"
            label="Best value badge"
            helper="Shows “Best value” on this pack in the app."
            checked={bestValue}
            onChange={setBestValue}
            disabled={pending || confirmingCoins}
          />

          {confirmingCoins && (
            <div className="flex flex-col gap-1 rounded-input border border-status-warn/30 bg-status-warn/10 p-3">
              <p className="text-helper font-medium text-text">Change the coins?</p>
              <p className="text-helper text-text">
                The next purchase credits the new number. Change the store product&apos;s name
                to match.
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
              onClick={confirmingCoins ? () => setConfirmingCoins(false) : onClose}
            >
              {confirmingCoins ? "Back" : "Cancel"}
            </Button>
            <Button type="submit" variant="outline" disabled={pending}>
              {pending
                ? "Saving…"
                : confirmingCoins
                  ? "Change coins"
                  : pack
                    ? "Save"
                    : "Add pack"}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
