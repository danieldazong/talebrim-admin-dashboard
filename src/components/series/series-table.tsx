"use client";

import { useState } from "react";
import Image from "next/image";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { MoreHorizontal } from "lucide-react";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { SegmentedControl } from "@/components/ui/segmented-control";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { DeleteSeriesDialog } from "@/components/series/delete-series-dialog";
import { NewSeriesButton } from "@/components/series/new-series-button";
import { SeriesStatusPill } from "@/components/series/series-status-pill";
import { images } from "@/constants/images";
import type { Poster, SeriesListRow } from "@/types/series";

const STATUS_FILTERS = [
  { value: "all", label: "All" },
  { value: "draft", label: "Draft" },
  { value: "published", label: "Published" },
];

/** A fixed locale and zone, so the server and the browser draw the same date. */
const dateFormat = new Intl.DateTimeFormat("en-US", {
  dateStyle: "medium",
  timeZone: "UTC",
});

/**
 * Every series, filtered here by title and status.
 *
 * A plain table rather than TanStack's: two conditions over one list need no
 * table state, and its hook is one the React Compiler has to skip.
 */
export function SeriesTable({ rows }: { rows: SeriesListRow[] }) {
  const router = useRouter();
  const [search, setSearch] = useState("");
  const [status, setStatus] = useState("all");
  const [pendingDelete, setPendingDelete] = useState<SeriesListRow | null>(null);

  const query = search.trim();
  const visibleRows = rows.filter(
    (row) =>
      (status === "all" || row.status === status) &&
      row.title.toLowerCase().includes(query.toLowerCase()),
  );

  return (
    <div className="flex flex-col gap-4">
      <div className="flex items-center gap-3">
        <Input
          value={search}
          onChange={(event) => setSearch(event.target.value)}
          placeholder="Search series by title..."
          aria-label="Search series by title"
        />
        <div className="shrink-0">
          <SegmentedControl
            value={status}
            onChange={setStatus}
            options={STATUS_FILTERS}
            aria-label="Status"
          />
        </div>
      </div>

      <div className="card">
        {rows.length === 0 ? (
          <div className="flex flex-col gap-3 p-6">
            <p className="text-body text-text">No series yet</p>
            <p className="card__sub-line">
              Create a series to add its poster, tags and episodes.
            </p>
            <div>
              <NewSeriesButton variant="outline" />
            </div>
          </div>
        ) : visibleRows.length === 0 ? (
          <div className="flex flex-col gap-3 p-6">
            <p className="text-body text-text">
              {noMatch(query, status)}
            </p>
            <p className="card__sub-line">
              Clear the search and the status to see every series.
            </p>
            <div>
              <Button
                variant="muted"
                size="sm"
                onClick={() => {
                  setSearch("");
                  setStatus("all");
                }}
              >
                Clear
              </Button>
            </div>
          </div>
        ) : (
          <div className="table-wrapper">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Poster</TableHead>
                  <TableHead>Title</TableHead>
                  <TableHead>Status</TableHead>
                  <TableHead>Episodes</TableHead>
                  <TableHead>Free</TableHead>
                  <TableHead>Price</TableHead>
                  <TableHead>Published</TableHead>
                  <TableHead />
                </TableRow>
              </TableHeader>
              <TableBody>
                {visibleRows.map((row) => (
                  <SeriesRow
                    key={row.id}
                    row={row}
                    onOpen={() => router.push(`/series/${row.id}`)}
                    onDelete={() => setPendingDelete(row)}
                  />
                ))}
              </TableBody>
            </Table>
          </div>
        )}
      </div>

      <p className="text-helper text-muted">{rows.length} series</p>

      {pendingDelete && (
        <DeleteSeriesDialog
          seriesId={pendingDelete.id}
          title={pendingDelete.title}
          onClose={() => setPendingDelete(null)}
        />
      )}
    </div>
  );
}

function noMatch(query: string, status: string): string {
  const which = status === "all" ? "series" : `${status} series`;
  return query === "" ? `No ${which}` : `No ${which} match "${query}"`;
}

function SeriesRow({
  row,
  onOpen,
  onDelete,
}: {
  row: SeriesListRow;
  onOpen: () => void;
  onDelete: () => void;
}) {
  const { ready, total } = row.episodes;
  const reasonId = `delete-reason-${row.id}`;

  return (
    <TableRow className="cursor-pointer" onClick={onOpen}>
      <TableCell>
        <PosterThumbnail poster={row.poster} alt={`Poster for ${row.title}`} />
      </TableCell>
      <TableCell>
        <Link
          href={`/series/${row.id}`}
          onClick={(event) => event.stopPropagation()}
          className="text-body text-text"
        >
          {row.title}
        </Link>
      </TableCell>
      <TableCell>
        <SeriesStatusPill status={row.status} />
      </TableCell>
      <TableCell>
        <span className="whitespace-nowrap font-mono text-mono">
          <span className={ready < total ? "text-status-warn" : "text-text"}>
            {ready}
          </span>
          <span className="text-muted"> / {total}</span>
        </span>
      </TableCell>
      <TableCell>
        <span className="font-mono text-mono">{row.freeEpisodes}</span>
      </TableCell>
      <TableCell>
        <span className="whitespace-nowrap text-body">
          {row.coinsPerEpisode} {row.coinsPerEpisode === 1 ? "coin" : "coins"}
        </span>
      </TableCell>
      <TableCell>
        <span className="whitespace-nowrap text-body text-muted">
          {row.publishedAt ? dateFormat.format(new Date(row.publishedAt)) : "—"}
        </span>
      </TableCell>
      <TableCell>
        <div className="flex justify-end">
          <DropdownMenu>
            <DropdownMenuTrigger asChild>
              <Button
                variant="muted"
                size="icon"
                className="w-10"
                onClick={(event) => event.stopPropagation()}
                aria-label={`Actions for ${row.title}`}
              >
                <MoreHorizontal className="h-4 w-4" />
              </Button>
            </DropdownMenuTrigger>
            <DropdownMenuContent
              align="end"
              collisionPadding={16}
              avoidCollisions
              // A portal's clicks still bubble to the row through React's tree.
              onClick={(event) => event.stopPropagation()}
            >
              <DropdownMenuItem
                onClick={(event) => {
                  event.stopPropagation();
                  onOpen();
                }}
              >
                Open
              </DropdownMenuItem>
              <DropdownMenuItem
                disabled={total > 0}
                aria-describedby={total > 0 ? reasonId : undefined}
                className="text-destructive"
                onClick={(event) => {
                  event.stopPropagation();
                  onDelete();
                }}
              >
                Delete series
              </DropdownMenuItem>
              {total > 0 && (
                <p
                  id={reasonId}
                  className="px-2 pb-1.5 text-helper text-muted"
                >
                  Delete its episodes first.
                </p>
              )}
            </DropdownMenuContent>
          </DropdownMenu>
        </div>
      </TableCell>
    </TableRow>
  );
}

function PosterThumbnail({ poster, alt }: { poster: Poster | null; alt: string }) {
  if (!poster) {
    return (
      <div className="flex h-[60px] w-10 shrink-0 items-center justify-center rounded border border-border bg-page">
        <Image
          src={images.coverPlaceholder}
          alt=""
          width={20}
          height={30}
          aria-hidden="true"
        />
      </div>
    );
  }

  return (
    <Image
      src={poster.url}
      alt={alt}
      width={40}
      height={60}
      className="h-[60px] w-10 shrink-0 rounded object-cover"
    />
  );
}
