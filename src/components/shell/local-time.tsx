"use client";

import { useSyncExternalStore } from "react";

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

const pad = (n: number) => String(n).padStart(2, "0");

/** "3 Dec 2026, 14:05 UTC": what the server renders, and the browser's first paint. */
function utcText(date: Date): string {
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]} ${date.getUTCFullYear()}, ${pad(date.getUTCHours())}:${pad(date.getUTCMinutes())} UTC`;
}

/** The same time in the browser's own zone. */
function localText(date: Date): string {
  return `${date.getDate()} ${MONTHS[date.getMonth()]} ${date.getFullYear()}, ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

const noSubscription = () => () => {};

/**
 * A time in the admin's own zone. The server can't know that zone, so it
 * renders UTC, and the browser redraws the time in its own zone once hydrated.
 * useSyncExternalStore's server snapshot keeps the first browser render equal
 * to the server's, so there is no hydration mismatch and no effect setting
 * state (the React Compiler's rule).
 */
export function LocalTime({ iso }: { iso: string }) {
  const inBrowser = useSyncExternalStore(noSubscription, () => true, () => false);
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return <span>{iso}</span>;
  return <time dateTime={iso}>{inBrowser ? localText(date) : utcText(date)}</time>;
}
