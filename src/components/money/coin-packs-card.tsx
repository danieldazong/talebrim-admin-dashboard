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
import { Switch } from "@/components/ui/switch";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { CoinPackDialog } from "@/components/money/coin-pack-dialog";
import { setCoinPackActive } from "@/app/actions/money";
import type { CoinPack } from "@/types/money";

const OFFLINE = "Couldn't reach the database. Check your connection and try again.";

type OpenDialog = { kind: "create" } | { kind: "edit"; pack: CoinPack };

/**
 * The packs the stores sell, with no price anywhere: the stores set prices.
 * A pack is never deleted, only turned off, and its product id never changes.
 */
export function CoinPacksCard({ packs }: { packs: CoinPack[] }) {
  const [dialog, setDialog] = useState<OpenDialog | null>(null);
  const [turningOff, setTurningOff] = useState<CoinPack | null>(null);

  const nextSort = Math.max(0, ...packs.map((pack) => pack.sort)) + 10;

  return (
    <div className="card">
      <div className="card__header p-6 pb-4">
        <div className="flex flex-col gap-1">
          <h2 className="card__header-title">Coin packs</h2>
          <p className="card__sub-line">
            Prices are set in Google Play and the App Store, never here.
          </p>
        </div>
        <div className="card__header-actions">
          <Button
            type="button"
            variant="outline"
            onClick={() => setDialog({ kind: "create" })}
          >
            Add coin pack
          </Button>
        </div>
      </div>

      {packs.length === 0 ? (
        <p className="card__sub-line px-6 pb-6">No coin packs yet. Add the first one.</p>
      ) : (
        <div className="table-wrapper">
          <Table className="table-fixed">
            <TableHeader>
              <TableRow>
                <TableHead className="w-[30%]">Product id</TableHead>
                <TableHead className="w-[11%]">Coins</TableHead>
                <TableHead className="w-[11%]">Bonus</TableHead>
                <TableHead className="w-[20%]">Offer</TableHead>
                <TableHead className="w-[9%]">Order</TableHead>
                <TableHead className="w-[9%]">On</TableHead>
                <TableHead className="w-[10%]" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {packs.map((pack) => (
                <CoinPackRow
                  key={pack.productId}
                  pack={pack}
                  onEdit={() => setDialog({ kind: "edit", pack })}
                  onTurnOff={() => setTurningOff(pack)}
                />
              ))}
            </TableBody>
          </Table>
        </div>
      )}

      {dialog && (
        <CoinPackDialog
          pack={dialog.kind === "edit" ? dialog.pack : null}
          nextSort={nextSort}
          onClose={() => setDialog(null)}
        />
      )}

      {turningOff && (
        <TurnOffPackDialog pack={turningOff} onClose={() => setTurningOff(null)} />
      )}
    </div>
  );
}

function CoinPackRow({
  pack,
  onEdit,
  onTurnOff,
}: {
  pack: CoinPack;
  onEdit: () => void;
  onTurnOff: () => void;
}) {
  const [pending, setPending] = useState(false);

  async function turnOn() {
    setPending(true);
    try {
      const result = await setCoinPackActive(pack.productId, true);
      if (!result.ok) toast.error(result.formError);
    } catch {
      toast.error(OFFLINE);
    }
    setPending(false);
  }

  return (
    <TableRow className={pack.isActive ? undefined : "text-muted"}>
      <TableCell>
        <span className="block truncate font-mono text-mono" title={pack.productId}>
          {pack.productId}
        </span>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{pack.coins.toLocaleString("en-US")}</span>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">
          {pack.bonusCoins > 0 ? `+${pack.bonusCoins.toLocaleString("en-US")}` : "—"}
        </span>
      </TableCell>
      <TableCell>
        <div className="flex flex-wrap gap-1.5">
          {pack.isFirstTopUp && <span className="status-pill status-pill--warn">First top-up</span>}
          {pack.bestValue && <span className="status-pill status-pill--ok">Best value</span>}
          {!pack.isFirstTopUp && !pack.bestValue && <span className="text-body text-muted">—</span>}
        </div>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{pack.sort}</span>
      </TableCell>
      <TableCell>
        <Switch
          checked={pack.isActive}
          onCheckedChange={(on) => (on ? void turnOn() : onTurnOff())}
          disabled={pending}
          aria-label={`${pack.productId} is on`}
        />
      </TableCell>
      <TableCell>
        <div className="flex justify-end">
          <Button
            type="button"
            variant="muted"
            size="sm"
            onClick={onEdit}
            aria-label={`Edit ${pack.productId}`}
          >
            Edit
          </Button>
        </div>
      </TableCell>
    </TableRow>
  );
}

function TurnOffPackDialog({ pack, onClose }: { pack: CoinPack; onClose: () => void }) {
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleTurnOff() {
    setError(null);
    setPending(true);
    let result;
    try {
      result = await setCoinPackActive(pack.productId, false);
    } catch {
      setPending(false);
      setError(OFFLINE);
      return;
    }
    setPending(false);
    if (!result.ok) {
      setError(result.formError);
      return;
    }
    toast.success("Coin pack turned off");
    onClose();
  }

  return (
    <Dialog open onOpenChange={(open) => !open && !pending && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Turn off {pack.productId}?</DialogTitle>
          <DialogDescription>
            Viewers stop seeing this pack at once. A purchase made just before still credits.
          </DialogDescription>
        </DialogHeader>
        {error && <p className="field-group__helper field-group__helper--error">{error}</p>}
        <DialogFooter>
          <Button type="button" variant="muted" disabled={pending} onClick={onClose}>
            Cancel
          </Button>
          <Button type="button" variant="outline" disabled={pending} onClick={handleTurnOff}>
            {pending ? "Turning off…" : "Turn off"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
