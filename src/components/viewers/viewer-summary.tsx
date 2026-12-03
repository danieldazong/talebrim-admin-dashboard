"use client";

import { useState } from "react";
import { PageHeader } from "@/components/shell/page-header";
import { Button } from "@/components/ui/button";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { AdjustCoinsDialog } from "@/components/viewers/adjust-coins-dialog";
import { SUMMARY_LIMITS, type ViewerSummary } from "@/types/money";

/** Whether Clerk knows the account: only a confirmed account can be adjusted. */
export type ClerkAccountState = "exists" | "missing" | "failed";

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/**
 * A time in UTC, written the same way on the server and in the browser, so the
 * page renders without a mismatch and support reads one clock.
 */
function utc(iso: string): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]} ${date.getUTCFullYear()}, ${pad(date.getUTCHours())}:${pad(date.getUTCMinutes())} UTC`;
}

const count = (n: number) => n.toLocaleString("en-US");
const signed = (n: number) => (n > 0 ? `+${count(n)}` : n < 0 ? `−${count(-n)}` : "0");

const KIND = {
  credit: "Credit",
  spend: "Spend",
  expire: "Expired",
  refund: "Refund",
  adjust: "Adjustment",
} as const;

const LOT_SOURCE: Record<string, string> = {
  purchase: "Purchase",
  daily_reward: "Daily reward",
  task: "Task",
  admin: "Admin adjustment",
};

const UNLOCK_SOURCE: Record<string, string> = {
  coins: "Coins",
  rest_of_series: "Rest of series",
  wait: "Free after a wait",
  ad: "Ad",
  gift: "Gift",
  admin: "Admin",
};

/**
 * One viewer's money (architecture § 14.2), by Clerk id: coins, lots, history,
 * unlocks and the plan mirror. No email, name or photo. This screen is for
 * reading, so it has no ember: Adjust coins is outlined.
 */
export function ViewerSummaryView({
  summary,
  account,
  earnedCoinExpiryDays,
  renderedAt,
}: {
  summary: ViewerSummary;
  account: ClerkAccountState;
  /** Null when the setting couldn't be read. */
  earnedCoinExpiryDays: number | null;
  /** When the server read it, so "expired" means the same thing on both sides. */
  renderedAt: string;
}) {
  const [adjusting, setAdjusting] = useState(false);
  const now = new Date(renderedAt).getTime();

  function placeOf(seriesId: string | null, episodeId: string | null): string {
    if (!seriesId && !episodeId) return "—";
    const title = seriesId ? (summary.seriesTitles[seriesId] ?? "Deleted series") : "A series";
    if (!episodeId) return title;
    const number = summary.episodeNumbers[episodeId];
    return number === undefined ? `${title}, deleted episode` : `${title}, episode ${number}`;
  }

  const expiring = summary.lots
    .filter(
      (lot) =>
        lot.bucket === "earned" &&
        lot.remaining > 0 &&
        lot.expiresAt !== null &&
        new Date(lot.expiresAt).getTime() > now,
    )
    .sort((a, b) => (a.expiresAt ?? "").localeCompare(b.expiresAt ?? ""))
    .slice(0, 5);

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        breadcrumbs={[{ label: "Viewer support", href: "/viewers" }, { label: "Viewer" }]}
        backLink={{ href: "/viewers", label: "Viewer support" }}
        title={summary.userId}
        action={
          account === "exists" ? (
            <Button type="button" variant="outline" onClick={() => setAdjusting(true)}>
              Adjust coins
            </Button>
          ) : undefined
        }
      />

      <div className="flex max-w-[1040px] flex-col gap-6">
        {account === "missing" && (
          <p className="rounded-input border border-status-warn/30 bg-status-warn/10 p-3 text-helper text-text">
            Clerk has no account with this id, but these rows remain.
          </p>
        )}
        {account === "failed" && (
          <p className="rounded-input border border-status-warn/30 bg-status-warn/10 p-3 text-helper text-text">
            Couldn&apos;t check the account with Clerk. Coins can be adjusted once it answers:
            reload the page to try again.
          </p>
        )}

        <div className="card flex flex-col gap-6 p-6">
          <h2 className="card__header-title">Coins</h2>
          <div className="grid grid-cols-2 gap-4 sm:grid-cols-4">
            <Stat label="Available" value={count(summary.balance.available)} />
            <Stat label="Bought" value={count(summary.balance.purchased)} />
            <Stat label="Earned" value={count(summary.balance.earned)} />
            <Stat label="Debt" value={count(summary.balance.debt)} />
          </div>
          <dl className="grid grid-cols-[max-content_1fr] gap-x-6 gap-y-2 text-body">
            <dt className="text-muted">Auto-unlock</dt>
            <dd className="text-text">{summary.account?.autoUnlock ? "On" : "Off"}</dd>
            <dt className="text-muted">First purchase</dt>
            <dd className="text-text">
              {summary.account?.firstTopUpAt ? utc(summary.account.firstTopUpAt) : "Never bought"}
            </dd>
          </dl>
          <div className="field-group">
            <span className="field-group__label">Next earned coins to expire</span>
            {expiring.length === 0 ? (
              <p className="text-body text-muted">None</p>
            ) : (
              <ul className="flex flex-col gap-1 text-body text-text">
                {expiring.map((lot) => (
                  <li key={lot.id}>
                    <span className="font-mono text-mono">{count(lot.remaining)}</span> on{" "}
                    {utc(lot.expiresAt ?? "")}
                  </li>
                ))}
              </ul>
            )}
          </div>
        </div>

        <TableCard
          title="Lots"
          empty="No coins yet."
          full={summary.lots.length >= SUMMARY_LIMITS.lots ? SUMMARY_LIMITS.lots : null}
          head={["Kind", "Given", "Left", "Expires", "Source", "Reference", "Date"]}
          rows={summary.lots.map((lot) => {
            const expired =
              lot.remaining > 0 &&
              lot.expiresAt !== null &&
              new Date(lot.expiresAt).getTime() <= now;
            return {
              key: lot.id,
              cells: [
                lot.bucket === "purchased" ? "Bought" : "Earned",
                <span key="given" className="font-mono text-mono">{count(lot.originalAmount)}</span>,
                <span key="left" className="font-mono text-mono">{count(lot.remaining)}</span>,
                lot.expiresAt ? (
                  <span key="expires" className="flex flex-col gap-1">
                    <span>{utc(lot.expiresAt)}</span>
                    {expired && <span className="status-pill status-pill--warn w-fit">Expired</span>}
                  </span>
                ) : (
                  "Never"
                ),
                LOT_SOURCE[lot.source] ?? lot.source,
                <span key="ref" className="block truncate font-mono text-mono" title={lot.sourceRef ?? ""}>
                  {lot.sourceRef ?? "—"}
                </span>,
                utc(lot.createdAt),
              ],
            };
          })}
        />

        <TableCard
          title="History"
          empty="No coin history yet."
          full={
            summary.transactions.length >= SUMMARY_LIMITS.transactions
              ? SUMMARY_LIMITS.transactions
              : null
          }
          head={["Date", "Kind", "Coins", "Balance after", "Series and episode", "Note"]}
          rows={summary.transactions.map((row) => ({
            key: row.id,
            cells: [
              utc(row.createdAt),
              KIND[row.kind],
              <span key="amount" className="font-mono text-mono">{signed(row.amount)}</span>,
              <span key="after" className="font-mono text-mono">{count(row.balanceAfter)}</span>,
              placeOf(row.seriesId, row.episodeId),
              <span key="note" className="break-words">{row.note ?? "—"}</span>,
            ],
          }))}
        />

        <TableCard
          title="Unlocks"
          empty="No episodes unlocked yet."
          full={summary.unlocks.length >= SUMMARY_LIMITS.unlocks ? SUMMARY_LIMITS.unlocks : null}
          head={["Series and episode", "Source", "Coins spent", "Date"]}
          rows={summary.unlocks.map((row) => ({
            key: row.episodeId,
            cells: [
              placeOf(row.seriesId, row.episodeId),
              UNLOCK_SOURCE[row.source] ?? row.source,
              <span key="spent" className="font-mono text-mono">{count(row.coinsSpent)}</span>,
              utc(row.createdAt),
            ],
          }))}
        />

        <div className="card flex flex-col gap-4 p-6">
          <h2 className="card__header-title">Plan</h2>
          {summary.plan ? (
            <dl className="grid grid-cols-[max-content_1fr] gap-x-6 gap-y-2 text-body">
              <dt className="text-muted">Entitlement</dt>
              <dd className="break-all font-mono text-mono text-text">{summary.plan.entitlement}</dd>
              <dt className="text-muted">Store</dt>
              <dd className="text-text">{summary.plan.store ?? "—"}</dd>
              <dt className="text-muted">Product</dt>
              <dd className="break-all font-mono text-mono text-text">
                {summary.plan.productId ?? "—"}
              </dd>
              <dt className="text-muted">Ends</dt>
              <dd className="text-text">
                {summary.plan.expiresAt ? utc(summary.plan.expiresAt) : "No end date"}
              </dd>
              <dt className="text-muted">Environment</dt>
              <dd className="text-text">{summary.plan.environment ?? "—"}</dd>
              <dt className="text-muted">Last synced</dt>
              <dd className="text-text">{utc(summary.plan.syncedAt)}</dd>
            </dl>
          ) : (
            <p className="text-body text-muted">No plan</p>
          )}
        </div>
      </div>

      {adjusting && (
        <AdjustCoinsDialog
          userId={summary.userId}
          earnedCoinExpiryDays={earnedCoinExpiryDays}
          onClose={() => setAdjusting(false)}
        />
      )}
    </div>
  );
}

function Stat({ label, value }: { label: string; value: string }) {
  return (
    <div className="flex flex-col gap-1">
      <span className="field-group__label">{label}</span>
      <span className="font-mono text-[24px] font-semibold leading-none text-text">{value}</span>
    </div>
  );
}

function TableCard({
  title,
  empty,
  full,
  head,
  rows,
}: {
  title: string;
  empty: string;
  /** The function's limit when the list reached it, so the card says it's the newest. */
  full: number | null;
  head: string[];
  rows: { key: string; cells: React.ReactNode[] }[];
}) {
  return (
    <div className="card">
      <div className="flex flex-col gap-1 p-6 pb-4">
        <h2 className="card__header-title">{title}</h2>
        {full !== null && <p className="card__sub-line">The newest {full}.</p>}
      </div>
      {rows.length === 0 ? (
        <p className="card__sub-line px-6 pb-6">{empty}</p>
      ) : (
        <div className="table-wrapper">
          <Table>
            <TableHeader>
              <TableRow>
                {head.map((label) => (
                  <TableHead key={label}>{label}</TableHead>
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.map((row) => (
                <TableRow key={row.key}>
                  {row.cells.map((cell, index) => (
                    <TableCell key={index} className="align-top text-body">
                      {cell}
                    </TableCell>
                  ))}
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      )}
    </div>
  );
}
