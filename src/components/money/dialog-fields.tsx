"use client";

import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";

// The two field shapes the coin pack and reward task dialogs share.

/** A whole-number field, kept as text until the dialog reads it. */
export function NumberInput({
  id,
  label,
  value,
  onChange,
  min,
  disabled,
  error,
  helper,
}: {
  id: string;
  label: string;
  value: string;
  onChange: (value: string) => void;
  min: number;
  disabled: boolean;
  error?: string;
  helper?: string;
}) {
  return (
    <div className="field-group w-36">
      <Label htmlFor={id} className="field-group__label">
        {label}
      </Label>
      <Input
        id={id}
        type="number"
        min={min}
        step={1}
        value={value}
        onChange={(event) => onChange(event.target.value)}
        disabled={disabled}
        className="font-mono text-mono"
      />
      {helper && <p className="field-group__helper">{helper}</p>}
      {error && <p className="field-group__helper field-group__helper--error">{error}</p>}
    </div>
  );
}

/** A labelled switch with its helper line. */
export function SwitchRow({
  id,
  label,
  helper,
  checked,
  onChange,
  disabled,
}: {
  id: string;
  label: string;
  helper: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
  disabled: boolean;
}) {
  return (
    <div className="flex items-start justify-between gap-4">
      <div className="flex flex-col gap-1">
        <Label htmlFor={id} className="text-body text-text">
          {label}
        </Label>
        <p className="field-group__helper">{helper}</p>
      </div>
      <Switch id={id} checked={checked} onCheckedChange={onChange} disabled={disabled} />
    </div>
  );
}

/** Text a number field holds, read as a number; empty reads as NaN, which the schema refuses. */
export const numberFrom = (text: string) => (text.trim() === "" ? Number.NaN : Number(text));
