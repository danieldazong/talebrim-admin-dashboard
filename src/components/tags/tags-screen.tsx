"use client";

import { useState } from "react";
import { MoreHorizontal } from "lucide-react";
import { toast } from "sonner";
import { PageHeader } from "@/components/shell/page-header";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { Switch } from "@/components/ui/switch";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { DeleteTagDialog } from "@/components/tags/delete-tag-dialog";
import { TagDialog } from "@/components/tags/tag-dialog";
import { setTagActive } from "@/app/actions/tags";
import type { Tag, TagKind } from "@/types/series";

const CARDS: { kind: TagKind; title: string; empty: string }[] = [
  { kind: "genre", title: "Genres", empty: "No genres yet." },
  { kind: "trope", title: "Tropes", empty: "No tropes yet." },
];

type OpenDialog =
  | { kind: "create" }
  | { kind: "edit"; tag: Tag }
  | { kind: "delete"; tag: Tag };

export function TagsScreen({ tags }: { tags: Tag[] }) {
  const [dialog, setDialog] = useState<OpenDialog | null>(null);

  const nextSortOf = (kind: TagKind) =>
    Math.max(
      0,
      ...tags.filter((tag) => tag.kind === kind).map((tag) => tag.sort),
    ) + 1;

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        breadcrumbs={[{ label: "Tags" }]}
        title="Tags"
        subLine="Turning a tag off removes it from the app and from the series editor's picker at once. Series keep it until you remove it from them."
        action={
          <Button type="button" onClick={() => setDialog({ kind: "create" })}>
            New tag
          </Button>
        }
      />

      {tags.length === 0 ? (
        <div className="card flex flex-col gap-3 p-6">
          <p className="text-body text-text">No tags yet</p>
          <p className="card__sub-line">
            Create the genres and tropes viewers browse by.
          </p>
          <div>
            <Button
              type="button"
              variant="outline"
              onClick={() => setDialog({ kind: "create" })}
            >
              New tag
            </Button>
          </div>
        </div>
      ) : (
        CARDS.map(({ kind, title, empty }) => {
          const rows = tags.filter((tag) => tag.kind === kind);
          return (
            <div key={kind} className="card">
              <h2 className="card__header-title p-6 pb-4">{title}</h2>
              {rows.length === 0 ? (
                <p className="card__sub-line px-6 pb-6">{empty}</p>
              ) : (
                <div className="table-wrapper">
                  {/* Fixed widths, so the two cards' columns line up. */}
                  <Table className="table-fixed">
                    <TableHeader>
                      <TableRow>
                        <TableHead className="w-[28%]">Label</TableHead>
                        <TableHead className="w-[28%]">Slug</TableHead>
                        <TableHead className="w-[11%]">Order</TableHead>
                        <TableHead className="w-[14%]">Used by</TableHead>
                        <TableHead className="w-[11%]">Active</TableHead>
                        <TableHead className="w-[8%]" />
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {rows.map((tag) => (
                        <TagRow
                          key={tag.id}
                          tag={tag}
                          onEdit={() => setDialog({ kind: "edit", tag })}
                          onDelete={() => setDialog({ kind: "delete", tag })}
                        />
                      ))}
                    </TableBody>
                  </Table>
                </div>
              )}
            </div>
          );
        })
      )}

      {(dialog?.kind === "create" || dialog?.kind === "edit") && (
        <TagDialog
          tag={dialog.kind === "edit" ? dialog.tag : null}
          nextSort={{ genre: nextSortOf("genre"), trope: nextSortOf("trope") }}
          onClose={() => setDialog(null)}
        />
      )}

      {dialog?.kind === "delete" && (
        <DeleteTagDialog tag={dialog.tag} onClose={() => setDialog(null)} />
      )}
    </div>
  );
}

function TagRow({
  tag,
  onEdit,
  onDelete,
}: {
  tag: Tag;
  onEdit: () => void;
  onDelete: () => void;
}) {
  const [pending, setPending] = useState(false);
  const used = tag.seriesCount > 0;
  const reasonId = `delete-reason-${tag.id}`;

  async function handleActive(isActive: boolean) {
    setPending(true);
    try {
      const result = await setTagActive(tag.id, isActive);
      if (!result.ok) toast.error(result.formError);
    } catch {
      toast.error(
        "Couldn't reach the database. Check your connection and try again.",
      );
    }
    setPending(false);
  }

  return (
    <TableRow className={tag.isActive ? undefined : "text-muted"}>
      <TableCell>
        <span className="break-words text-body">{tag.label}</span>
      </TableCell>
      <TableCell>
        <span className="break-words font-mono text-mono text-muted">
          {tag.slug}
        </span>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{tag.sort}</span>
      </TableCell>
      <TableCell>
        <span className="whitespace-nowrap text-body">
          {tag.seriesCount} series
        </span>
      </TableCell>
      <TableCell>
        <Switch
          checked={tag.isActive}
          onCheckedChange={(isActive) => void handleActive(isActive)}
          disabled={pending}
          aria-label={`${tag.label} is active`}
        />
      </TableCell>
      <TableCell>
        <div className="flex justify-end">
          <DropdownMenu>
            <DropdownMenuTrigger asChild>
              <Button
                variant="muted"
                size="icon"
                className="w-10"
                aria-label={`Actions for ${tag.label}`}
              >
                <MoreHorizontal className="h-4 w-4" />
              </Button>
            </DropdownMenuTrigger>
            <DropdownMenuContent
              align="end"
              collisionPadding={16}
              avoidCollisions
            >
              <DropdownMenuItem
                onClick={(event) => {
                  event.stopPropagation();
                  onEdit();
                }}
              >
                Edit
              </DropdownMenuItem>
              <DropdownMenuItem
                disabled={used}
                aria-describedby={used ? reasonId : undefined}
                className="text-destructive"
                onClick={(event) => {
                  event.stopPropagation();
                  onDelete();
                }}
              >
                Delete
              </DropdownMenuItem>
              {used && (
                <p id={reasonId} className="px-2 pb-1.5 text-helper text-muted">
                  Used by {tag.seriesCount} series. Turn it off instead.
                </p>
              )}
            </DropdownMenuContent>
          </DropdownMenu>
        </div>
      </TableCell>
    </TableRow>
  );
}
