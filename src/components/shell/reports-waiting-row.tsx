"use client";

import { useRouter } from "next/navigation";
import { Button } from "@/components/ui/button";
import { TableCell, TableRow } from "@/components/ui/table";

/**
 * Home's row for the comments viewers reported (D14), in "Series: needs
 * attention". It opens Moderation, as the legacy queue's rows open their
 * chapter. "Over 24 hours" marks a wait longer than the app's promise to a
 * reporter: every report reviewed within 24 hours.
 */
export function ReportsWaitingRow({
  count,
  oldest,
  overADay,
}: {
  count: number;
  /** How long ago the oldest open report came in: "5 h", "2 d". */
  oldest: string;
  overADay: boolean;
}) {
  const router = useRouter();
  const open = () => router.push("/moderation");

  return (
    <TableRow onClick={open} className="h-12 cursor-pointer">
      <TableCell className="text-text">
        {count.toLocaleString("en-US")} reported {count === 1 ? "comment" : "comments"} waiting
      </TableCell>
      <TableCell>
        <div className="flex flex-wrap items-center gap-2">
          <span className="text-helper text-muted">oldest {oldest}</span>
          {overADay && (
            <span className="status-pill status-pill--destructive w-fit">Over 24 hours</span>
          )}
        </div>
      </TableCell>
      <TableCell className="text-right">
        <Button
          variant="muted"
          size="sm"
          onClick={(event) => {
            event.stopPropagation();
            open();
          }}
        >
          Open
        </Button>
      </TableCell>
    </TableRow>
  );
}
