"use client";

import Link from "next/link";
import { X } from "lucide-react";
import {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectLabel,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import type { Tag, TagKind } from "@/types/series";

const KINDS: { kind: TagKind; label: string }[] = [
  { kind: "genre", label: "Genres" },
  { kind: "trope", label: "Tropes" },
];

/**
 * A series' tags, in its own order.
 *
 * The first active tag is the main one. A tag that has been turned off is no
 * longer offered, but one the series already has stays, muted, until it is
 * removed: viewers don't see it either way.
 */
export function TagPicker({
  value,
  onChange,
  tags,
  ...control
}: {
  value: string[];
  onChange: (next: string[]) => void;
  /** Every tag, turned-off ones included. */
  tags: Tag[];
  id?: string;
  "aria-describedby"?: string;
  "aria-invalid"?: boolean;
}) {
  const byId = new Map(tags.map((tag) => [tag.id, tag]));
  const chosen = value.flatMap((id) => byId.get(id) ?? []);
  const mainId = chosen.find((tag) => tag.isActive)?.id;
  const available = tags.filter(
    (tag) => tag.isActive && !value.includes(tag.id),
  );

  function remove(id: string) {
    onChange(value.filter((other) => other !== id));
  }

  function makeMain(id: string) {
    onChange([id, ...value.filter((other) => other !== id)]);
  }

  if (tags.length === 0) {
    return (
      <p className="text-body text-muted">
        No tags yet.{" "}
        <Link href="/tags" className="text-text underline">
          Create the first one
        </Link>
        .
      </p>
    );
  }

  return (
    <div className="flex min-h-input flex-wrap items-center gap-2 rounded-input border border-border bg-card px-3 py-2">
      {chosen.map((tag) => (
        <span
          key={tag.id}
          className={`inline-flex items-center gap-2 rounded-full border border-border bg-page px-2.5 py-1 text-helper ${
            tag.isActive ? "text-text" : "text-muted"
          }`}
        >
          {tag.label}
          {!tag.isActive && " (off)"}
          {tag.id === mainId ? (
            <span className="font-medium text-status-ok">Main</span>
          ) : (
            tag.isActive && (
              <button
                type="button"
                onClick={() => makeMain(tag.id)}
                aria-label={`Make ${tag.label} the main tag`}
                className="text-muted underline hover:text-text"
              >
                Make main
              </button>
            )
          )}
          <button
            type="button"
            onClick={() => remove(tag.id)}
            aria-label={`Remove ${tag.label}`}
            className="text-muted hover:text-text"
          >
            <X className="h-3 w-3" />
          </button>
        </span>
      ))}

      {available.length > 0 && (
        <Select value="" onValueChange={(id) => onChange([...value, id])}>
          <SelectTrigger
            {...control}
            className="h-7 w-auto min-w-[8rem] border-0 bg-transparent px-2 text-helper"
          >
            <SelectValue placeholder="Add tag..." />
          </SelectTrigger>
          <SelectContent>
            {KINDS.map(({ kind, label }) => {
              const options = available.filter((tag) => tag.kind === kind);
              if (options.length === 0) return null;
              return (
                <SelectGroup key={kind}>
                  <SelectLabel>{label}</SelectLabel>
                  {options.map((tag) => (
                    <SelectItem key={tag.id} value={tag.id}>
                      {tag.label}
                    </SelectItem>
                  ))}
                </SelectGroup>
              );
            })}
          </SelectContent>
        </Select>
      )}
    </div>
  );
}
