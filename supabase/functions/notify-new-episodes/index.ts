// notify-new-episodes: new-episode alerts for the Talebrim mobile app (its
// prompt D07; architecture § 10.6). An adapted copy of notify-new-chapters, so
// the legacy job is never redeployed; that one goes at D35.
//
// Called every minute by pg_cron through pg_net, with the same shared secret as
// the legacy job in the `x-notify-secret` header: Supabase Vault's
// `notify_new_chapters_secret`, which the schedule reads, and this project's
// NOTIFY_CRON_SECRET. Any other caller gets 403. It is deployed with
// verify_jwt off (supabase/config.toml), as Supabase's docs require for a
// function not called with a user's token under the sb_publishable_/sb_secret_
// keys; the secret is its authentication.
//
// Each run:
//   1. Checks the receipts of tickets at least 15 minutes old, deletes the
//      tokens Expo reports as DeviceNotRegistered, counts every other
//      receipt error by its code in the run's report (`receipt_errors`), and
//      drops tickets older than a day. The legacy job does the same with the
//      same tickets until D35: handling one twice changes nothing.
//   2. Records episodes newly live (notify_find_new_episodes()), which also
//      tells the app about scheduled ones.
//   3. For each series with an episode not yet announced (notify_due_series():
//      at once, with no quiet wait and no cap), sends one message per phone of
//      each viewer with the series on My List, in batches of 100, then marks
//      those episodes sent (notify_mark_episodes_sent()). Episodes found in the
//      same run share one alert. A series nobody follows is marked sent with
//      nothing sent. A failed send leaves its episodes for the next run.
//
// It never runs inside a dashboard write, so nothing it does can fail one.
//
// Secrets, none of which leave this function: its own project's secret key
// (injected by Supabase), EXPO_ACCESS_TOKEN (Expo's enhanced push security)
// and NOTIFY_CRON_SECRET. Never the mobile app's, and never in a repo.
// Tokens, account ids and an alert's words are never logged.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

const EXPO_SEND_URL = "https://exp.host/--/api/v2/push/send";
const EXPO_RECEIPTS_URL = "https://exp.host/--/api/v2/push/getReceipts";
/**
 * The mobile app's Android channel for new episodes (architecture § 10.6),
 * which its prompt D22 creates, at high importance, so the alert pops up. A
 * phone that hasn't made it yet uses expo-notifications' fallback channel.
 */
const CHANNEL_ID = "episode-alerts";
/** Expo takes at most 100 messages per request. */
const SEND_BATCH = 100;
/** And at most 1000 receipt ids per request. */
const RECEIPT_BATCH = 1000;
/** Expo's receipts are ready within 15 minutes of the send. */
const RECEIPT_AFTER_MS = 15 * 60_000;
/** A ticket whose receipt never came is dropped after a day. */
const TICKET_TTL_MS = 24 * 60 * 60_000;
/**
 * FCM's high priority. Expo's default on Android is normal, which a phone
 * holds while it is idle (Doze), and an aggressive battery manager can hold
 * indefinitely. High is for exactly this, a message the viewer sees as a
 * notification.
 */
const PRIORITY = "high";
/**
 * The phone's default notification sound. Expo's API: `sound` is iOS only,
 * "default" plays the default sound and leaving it out plays none. Android
 * ignores it, because a channel sets its sound there.
 */
const SOUND = "default";

type Episode = { id: string; number: number; title: string | null };
type DueSeries = { series_id: string; title: string | null; episodes: Episode[] | null; tokens: string[] };

type Ticket = { status: "ok"; id: string } | { status: "error"; message?: string; details?: { error?: string } };
type Receipt = { status: "ok" } | { status: "error"; message?: string; details?: { error?: string } };

type Report = {
  receipts_checked: number;
  found: number;
  series_due: number;
  series_sent: number;
  series_without_followers: number;
  series_failed: number;
  messages: number;
  tokens_removed: number;
  /** Tickets Expo refused at send, and receipts that came back an error, by error code. */
  ticket_errors: Record<string, number>;
  receipt_errors: Record<string, number>;
};

function countError(counts: Record<string, number>, code: string): void {
  counts[code] = (counts[code] ?? 0) + 1;
}

/** The project's secret key, from the runtime: sb_secret_ first, the legacy service-role key as a fallback. */
function secretKey(): string {
  const keys = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (keys) {
    const parsed = JSON.parse(keys) as Record<string, string>;
    if (parsed.default) return parsed.default;
  }
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  throw new Error("no secret key in the function's environment");
}

/** Compares the secret in constant time, so its length and prefix can't be probed. */
function sameSecret(given: string, expected: string): boolean {
  const a = new TextEncoder().encode(given);
  const b = new TextEncoder().encode(expected);
  let diff = a.length ^ b.length;
  for (let i = 0; i < b.length; i++) diff |= (a[i] ?? 0) ^ b[i];
  return diff === 0;
}

/** The alert's words. Plain, never promotional, never a task. `episodes` is by number, at least one. */
export function alertCopy(seriesTitle: string | null, episodes: Episode[]): { title: string; body: string } {
  const series = seriesTitle?.trim() || "a series on My List";
  const first = episodes[0].number;
  if (episodes.length === 1) {
    const name = episodes[0].title?.trim();
    return {
      title: `New episode of ${series}`,
      body: name ? `Episode ${first}: ${name}` : `Episode ${first}`,
    };
  }
  const last = episodes[episodes.length - 1].number;
  const consecutive = last - first === episodes.length - 1;
  return {
    title: `${episodes.length} new episodes of ${series}`,
    body: consecutive ? `Episodes ${first}–${last}` : `Episode ${first} and ${episodes.length - 1} more`,
  };
}

function chunks<T>(items: T[], size: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < items.length; i += size) out.push(items.slice(i, i + size));
  return out;
}

async function expoPost<T>(url: string, accessToken: string, body: unknown): Promise<T> {
  const response = await fetch(url, {
    method: "POST",
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      Authorization: `Bearer ${accessToken}`,
    },
    body: JSON.stringify(body),
  });
  const json = (await response.json().catch(() => null)) as { data?: T; errors?: { code?: string }[] } | null;
  if (!response.ok || json === null || json.data === undefined) {
    // Codes only: Expo's messages and details can name a token.
    const errors = Array.isArray(json?.errors) ? json.errors : [];
    throw new Error(`Expo answered ${response.status}: ${errors.map((error) => error.code ?? "unknown").join(", ") || "no code"}`);
  }
  return json.data;
}

async function removeTokens(db: SupabaseClient, tokens: string[]): Promise<number> {
  if (tokens.length === 0) return 0;
  const { error, count } = await db.from("push_tokens").delete({ count: "exact" }).in("token", tokens);
  if (error) throw error;
  return count ?? 0;
}

/** Step 1: receipts of tickets old enough to have one; unregistered phones are forgotten. */
async function checkReceipts(db: SupabaseClient, accessToken: string, report: Report): Promise<void> {
  const now = Date.now();
  const { error: dropError } = await db
    .from("push_tickets")
    .delete()
    .lt("created_at", new Date(now - TICKET_TTL_MS).toISOString());
  if (dropError) throw dropError;

  const { data: tickets, error } = await db
    .from("push_tickets")
    .select("id, token")
    .lte("created_at", new Date(now - RECEIPT_AFTER_MS).toISOString())
    .order("created_at")
    .limit(RECEIPT_BATCH);
  if (error) throw error;
  if (!tickets || tickets.length === 0) return;

  const receipts = await expoPost<Record<string, Receipt>>(EXPO_RECEIPTS_URL, accessToken, {
    ids: tickets.map((ticket) => ticket.id),
  });

  const answered: string[] = [];
  const unregistered: string[] = [];
  for (const ticket of tickets) {
    const receipt = receipts[ticket.id];
    // Not ready yet: tried again next run, until the ticket is a day old.
    if (!receipt) continue;
    answered.push(ticket.id);
    if (receipt.status !== "error") continue;
    const code = receipt.details?.error ?? "unknown";
    countError(report.receipt_errors, code);
    if (code === "DeviceNotRegistered") unregistered.push(ticket.token);
    // Never the token: the ticket id is enough to look the receipt up.
    else console.warn(`[notify] receipt ${ticket.id} came back ${code}`);
  }
  report.receipts_checked = answered.length;
  report.tokens_removed += await removeTokens(db, unregistered);
  if (answered.length > 0) {
    const { error: deleteError } = await db.from("push_tickets").delete().in("id", answered);
    if (deleteError) throw deleteError;
  }
}

/**
 * Step 3 for one series. True once every batch reached Expo. A ticket that
 * errors for one phone doesn't fail the series: only a request Expo refused, or
 * one that never arrived, does.
 */
async function sendSeries(db: SupabaseClient, accessToken: string, series: DueSeries, report: Report): Promise<boolean> {
  const episodes = series.episodes ?? [];
  const { title, body } = alertCopy(series.title, episodes);
  // A tap opens the alert's first new episode, its lowest number.
  const data = { series_id: series.series_id, episode_id: episodes[0].id };
  const tickets: { id: string; token: string }[] = [];
  const unregistered: string[] = [];
  let failed = false;

  for (const batch of chunks(series.tokens, SEND_BATCH)) {
    const messages = batch.map((to) => ({
      to,
      title,
      body,
      data,
      channelId: CHANNEL_ID,
      priority: PRIORITY,
      sound: SOUND,
    }));
    try {
      const results = await expoPost<Ticket[]>(EXPO_SEND_URL, accessToken, messages);
      results.forEach((ticket, i) => {
        const token = batch[i];
        if (ticket.status === "ok") {
          tickets.push({ id: ticket.id, token });
          return;
        }
        const code = ticket.details?.error ?? "unknown";
        countError(report.ticket_errors, code);
        if (code === "DeviceNotRegistered") unregistered.push(token);
        else console.warn(`[notify] a message for series ${series.series_id} was refused: ${code}`);
      });
      report.messages += results.filter((ticket) => ticket.status === "ok").length;
    } catch (error) {
      failed = true;
      console.error(`[notify] sending for series ${series.series_id} failed`, error);
    }
  }

  if (tickets.length > 0) {
    const { error } = await db.from("push_tickets").insert(tickets);
    if (error) console.error("[notify] recording tickets failed", error);
  }
  report.tokens_removed += await removeTokens(db, unregistered);
  return !failed;
}

async function markSent(db: SupabaseClient, series: DueSeries, sent: boolean): Promise<void> {
  const { error } = await db.rpc("notify_mark_episodes_sent", {
    p_series_id: series.series_id,
    p_episode_ids: (series.episodes ?? []).map((episode) => episode.id),
    p_sent: sent,
  });
  if (error) throw error;
}

async function run(db: SupabaseClient, accessToken: string): Promise<Report> {
  const report: Report = {
    receipts_checked: 0,
    found: 0,
    series_due: 0,
    series_sent: 0,
    series_without_followers: 0,
    series_failed: 0,
    messages: 0,
    tokens_removed: 0,
    ticket_errors: {},
    receipt_errors: {},
  };

  // Receipts never hold up new alerts.
  await checkReceipts(db, accessToken, report).catch((error) => console.error("[notify] receipts failed", error));

  const found = await db.rpc("notify_find_new_episodes");
  if (found.error) throw found.error;
  report.found = found.data ?? 0;

  const due = await db.rpc("notify_due_series");
  if (due.error) throw due.error;
  const dueSeries = (due.data ?? []) as DueSeries[];
  report.series_due = dueSeries.length;

  for (const series of dueSeries) {
    if ((series.episodes ?? []).length === 0) continue;
    if (series.tokens.length === 0) {
      await markSent(db, series, false);
      report.series_without_followers += 1;
      continue;
    }
    if (await sendSeries(db, accessToken, series, report)) {
      await markSent(db, series, true);
      report.series_sent += 1;
    } else {
      report.series_failed += 1;
    }
  }

  return report;
}

Deno.serve(async (request) => {
  const expected = Deno.env.get("NOTIFY_CRON_SECRET");
  const given = request.headers.get("x-notify-secret");
  if (!expected || !given || !sameSecret(given, expected)) {
    return new Response("Forbidden", { status: 403 });
  }
  if (request.method !== "POST") return new Response("Method not allowed", { status: 405 });

  const accessToken = Deno.env.get("EXPO_ACCESS_TOKEN");
  if (!accessToken) {
    console.error("[notify] EXPO_ACCESS_TOKEN is not set");
    return new Response("Not configured", { status: 500 });
  }

  const url = Deno.env.get("SUPABASE_URL");
  if (!url) return new Response("Not configured", { status: 500 });
  const db = createClient(url, secretKey(), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  try {
    const report = await run(db, accessToken);
    console.log("[notify]", JSON.stringify(report));
    return Response.json(report);
  } catch (error) {
    console.error("[notify] run failed", error);
    return new Response("Failed", { status: 500 });
  }
});
