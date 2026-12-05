# AGENTS.md — Talebrim Admin Dashboard

You are an expert Next.js + TypeScript engineer helping build a production-quality internal content management dashboard.

You write clean, simple, maintainable code. You prioritize clarity over unnecessary abstraction because this dashboard is built feature by feature and must stay easy to reason about.

You should think like a senior web developer, and implement like someone building an operational tool that real people use every day to get work done.

---

## Project Overview

We are building the **Talebrim Admin Dashboard**, the internal CMS used to load content into the Talebrim mobile reading app.

> **Renamed from NovelNow on 2026-09-18**, when the app was deployed to `talebrim.com`. The rename covered every user-visible string — the sidebar wordmark, the sign-in and accept-invitation headings, the browser tab title and meta description, the `global-error` title, and the not-authorised copy — plus the Clerk application name, which renders in the sign-in card and in invitation emails. `package.json` keeps its internal `novelnow-admin` name: never rendered, and renaming it churns the lockfile for nothing. Older notes in this file may still say NovelNow in prose; they refer to the same product.

Its entire purpose is to ensure content exists to consume. Without it there are no books, no chapter text and no audio streams to develop or test the mobile app against.

The dashboard handles:

- book and chapter management — titles, authors, descriptions, synopsis, genres, maturity
- cover image uploads
- chapter script uploads and inline text editing
- direct-to-storage narration audio uploads with automatic duration detection
- chapter access control (free vs locked)
- a work queue showing what content is unfinished
- seeding 2–3 multi-chapter serials with real audio, cover art and formatted chapter text

This is an **internal, desktop-web, admin-only tool**. It is not a public authoring platform and it is not responsive to mobile. It is not an analytics product.

---

## The micro-drama conversion

Added 2026-12-02 by prompt D02 of the app repository's micro-drama series. On 2026-12-01 the owner decided that Talebrim converts from the read-and-listen app to a vertical micro-drama app (short drama series, filmed upright and watched full screen), and that this dashboard converts with it. Talebrim creates every series itself, and only its admins upload them, through this dashboard.

- **The plan** is the app repository's `docs/MICRO-DRAMA-ARCHITECTURE.md`, and the build order is its `prompts/drama/`. Each prompt names the repository it works in; D03 to D15 work here, and some later ones (money, the stores, the release, the legacy removal) have parts here.
- **The new tables and who writes them** (architecture § 9, who may do what in § 9.10): the catalogue (`series`, `episodes`, `video_assets`, `tags`, `series_tags`, `app_config`) is written by admins through this dashboard and by the video functions; the viewers' own rows (`watch_progress`, `follows`, `episode_likes`, `viewer_profiles`) by the app, under RLS; the money, reward and comment tables only through database functions and Edge Functions.
- **The new sections** (architecture § 14.2): Series and the series editor, Episodes with bulk upload, captions and scheduling, Tags, Money, Moderation, App settings, Viewer support, and a new Home. The admin guard, team management, the shell and the public pages stay (§ 14.1), the pages with their content updated.
- **Books and chapters stay live** under a "Legacy (read and listen)" menu group until D35 removes them (architecture § 17, stage 7). Nothing that serves them changes before then.
- **Every new migration follows this file's existing discipline:** additive, RLS from the start, the owner's yes before `supabase db push`, a verify script that rolls back, regenerated types diffed to show additions only (in both repositories), and the three gates.
- **The app's AGENTS.md before 2026-12-02** is now the app repository's `docs/AGENTS-READER-V1.md`. This file's citations of "the mobile app's AGENTS.md, Decisions — …" point there.
- **Both repositories carry the tag `reader-v1-final`** (2026-12-02), this one at `cdb1838`: the read-and-listen era's last commit. This repository keeps working on `dev`.
- **The catalogue is live** (D03, migrations `20261202080331` to `20261202080350`, applied 2026-12-02 with the owner's yes). Who writes what:
  - **Admins, through this dashboard** (`is_admin()`; no viewer reads or writes any of it, and `anon` holds nothing): `series`, `episodes`, `tags` and `series_tags` (select, insert, update, delete); `app_config`'s one row (select and update only: nobody inserts or deletes a row). A new series needs `coins_per_episode` and `free_episode_count` written explicitly: neither has a column default, so the create action (D11) copies them from `app_config` (`default_coins_per_episode` 20 and `default_free_episodes` 10, the owner's numbers). An episode inserted without an `access` gets one from its series' free count (`episodes_set_access`), on insert only; `series.published_at` is stamped on the first publish (`series_set_published_at`).
  - **The video functions, with the service role** (D09): `video_assets` (admins only read it) and the `captions` bucket (`<video_asset_id>/<language>.vtt`; admins read). A video an episode plays can't be deleted, and a tag a series uses can't be deleted (turn it off instead).
  - **Admins, to Storage:** the public `posters` bucket (WebP only, 2 MB, a new `<seriesId>/<uuid>.webp` path every time, a one-year `Cache-Control`).
  - **Viewers and guests read only** `series_catalog`, `episodes_catalog` (the one definition of a live episode) and `reader_config()`. A write that changes what they see sends `catalog_changed` on the private Realtime topic `drama_catalog`; the legacy `catalog` topic is untouched.
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_catalog_rls.sql` (379 checks; its broadcast checks say `none live` when today's `realtime.messages` partition is missing). The app's AGENTS.md, Decisions — 2026-12-02, "D03 as built", has the full record.
- **The viewer rows are live** (D04, migrations `20261202092039` and `20261202092047`, applied 2026-12-02 with the owner's yes). Who writes what:
  - **Viewers, through the app, their own rows only** (`user_id = auth.jwt() ->> 'sub'`, which every `user_id` defaults to; no `is_admin()` branch, so an admin sees none of them here; `anon` holds nothing): `watch_progress` and `follows` (My List) select, insert, update and delete; `viewer_profiles` select, insert and update; `episode_likes` select, insert (a live episode only, a row in `episodes_catalog`) and delete. A `series_id` copied beside an `episode_id` is checked by a key on the pair against `episodes (id, series_id)`.
  - **The server's clock, never the phone's:** `watch_progress_set_clock` sets `updated_at` to `clock_timestamp()` on every write and keeps `created_at` as the first write's time, for every role.
  - **Only the trigger:** `episode_like_counts`, one count per liked episode (`episode_likes_count`, security definer). Admins read it; viewers and guests read `episodes_catalog.like_count`, the view's new tenth column. A like never touches `episodes`, so it sends no catalogue broadcast.
  - **Functions for signed-in viewers:** `merge_guest_progress(p_rows)` (a guest's progress at sign-in; the server's rows win) and `continue_watching(p_limit)`.
  - **Deleting an episode or a series here still works:** every key into them cascades and takes its progress, likes, counts and follows with it.
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_viewer_rows_rls.sql` (240 checks). The app's AGENTS.md, Decisions — 2026-12-02, "D04 as built", has the full record.
- **The money is live** (D05, migrations `20261202120324`, `20261202120332` and `20261202120338`, applied 2026-12-02 with the owner's yes). Who writes what:
  - **Only the money functions,** each under the viewer's advisory lock (`hashtextextended('viewer:' || <Clerk id>, 0)`): `coin_accounts`, `coin_lots`, `coin_transactions`, `episode_unlocks` and `coin_pending_refunds`. Viewers read their own rows of the first four. Admins see a viewer's money only through `admin_viewer_summary()` and change it only through `admin_adjust_coins()`, which writes its own `activity_log` row: a dashboard action that calls it logs nothing more.
  - **Admins write `coin_packs`** (D13): coins and bonus coins per store product id, never a price, and one active first top-up pack at most. Viewers read the active ones.
  - **`app_config`** gained `rest_of_series_discount_pct` (15) and `earned_coin_expiry_days` (30), the owner's values, which D13's Money section edits. `reader_config()` is unchanged.
  - **The lock rule** is `can_watch_episode()` for viewers and `playback_grants()` for the playback function (D09, service role).
  - **The expiry job** `expire-earned-coins` runs `expire_earned_coins()` every hour at :15, inside the database, at most 500 viewers a run.
  - **An episode or series someone unlocked can't be deleted** (23503): take it down instead.
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_coins.sql` (339 checks) and `-f supabase/verify/drama_playback_grants.sql` (60). The app's AGENTS.md, Decisions — 2026-12-02, "D05 as built", has the full record.
- **The rewards are live** (D06, migration `20261202155214`, applied 2026-12-02 with the owner's yes). Who writes what:
  - **Admins write `reward_tasks`** (D13): label, description, coins, cadence (`once`, `daily`), rule, order, on or off. `rule` is exactly `{"type", "count"}`, its type `follows` or `episodes_finished`: the check refuses anything else (23514), so no task can pay for notifications, tracking, sharing or a rating. A task starts off, and one somebody claimed can't be deleted or renamed (23503): turn it off. Viewers read the active ones. Nothing is seeded.
  - **Only the reward functions,** each under the viewer's lock: `daily_checkins`, `task_claims`, and the `wait` rows of `episode_unlocks`. Viewers read their own rows; there is no `is_admin()` branch. Their coins are earned lots in D05's ledger, through `credit_coins()`.
  - **`app_config`** gained `daily_reward_ladder` (10, 15, 15, 20, 20, 25, 35), `streak_saver_per_week` (1), `wait_unlock_enabled` (true) and `wait_unlock_hours` (24), the owner's values, which D13's Money section edits. A change reaches later claims and lots only, except `wait_unlock_hours`, which reaches the waits already running. `reader_config()` is unchanged.
  - **A watching task** (`episodes_finished`) counts only episodes the viewer could open, and pays at most `floor(sum(daily_reward_ladder) / 14)`, 10 today, whatever coins an admin typed. The cap is per task. A changed cadence opens a task again to viewers who claimed it.
  - **The viewers' functions:** `daily_reward_status(p_timezone)`, `claim_daily_reward(p_timezone)`, `task_status()`, `claim_task(p_slug)`, `wait_unlock_status(p_series_id)`, `claim_wait_unlock(p_episode_id)`. `unlock_quote()`'s `wait` is null while the wait is off, else `{"seconds_left", "hours"}`.
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_rewards.sql` (385 checks; it won't start in the two minutes before 00:00 or 10:00 UTC). The app's AGENTS.md, Decisions — 2026-12-02, "D06 as built", has the full record.
- **The statistics and the new-episode alerts are live** (D07, migrations `20261202172153` and `20261202173601`, and the Edge Function `notify-new-episodes`, all on 2026-12-02 with the owner's yes):
  - **`series_stats`** holds each published series' viewers, completions, follows and ranks, aggregates only. `compute_series_stats()` rewrites it every hour on the hour (cron job `compute-series-stats`, inside the database). Everyone reads the rows of published series, guests included; nobody but `service_role` writes. Nothing shows it before v1.1.
  - **The alert job** is the Edge Function `supabase/functions/notify-new-episodes`, an adapted copy of `notify-new-chapters`, which stays untouched until D35. `pg_cron` calls it every minute through `pg_net`. It finds episodes newly in `episodes_catalog`, tells the app about scheduled ones on `drama_catalog`, and sends one alert per series to the phones of the viewers who have it on My List: at once, with no quiet wait and no cap (the owner, 2026-09-30). Its state, `episode_alerts` and `series_alerts`, and its three steps (`notify_find_new_episodes()`, `notify_due_series()`, `notify_mark_episodes_sent()`) are the server's alone. There is **no trigger on `series` or `episodes`**: publishing here never waits on, or fails because of, an alert.
  - **The secret is today's:** Vault's `notify_new_chapters_secret`, read at each run, and `NOTIFY_CRON_SECRET`, with `EXPO_ACCESS_TOKEN`. D35 must keep the Vault entry when it removes the legacy job.
  - **Deploy** with `npx supabase functions deploy notify-new-episodes --no-verify-jwt --use-api --project-ref fwjrdzzdtshbqrfkgivd` (`npx deno check` first). **Check it** with `cron.job_run_details`, and `net._http_response` (kept six hours; its answers have `series_due`, the legacy job's `books_due`). **Stop it** with `select cron.unschedule('notify-new-episodes');`.
  - **The app's side is D22's:** the Android channel `episode-alerts`, and the tap, which carries `{"series_id", "episode_id"}` (the alert's lowest-numbered episode).
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_stats_and_alerts.sql` (138 checks; its broadcast checks say `none live` when today's `realtime.messages` partition is missing). The app's AGENTS.md, Decisions — 2026-12-02, "D07 as built", has the full record.
- **The comments are live, switched off** (D08, migrations `20261202194354` and `20261202204141`, a wording in the log, applied 2026-12-02 with the owner's yes). Who writes what:
  - **Only the comment functions:** `comments`, `comment_likes`, `comment_reports`, `viewer_blocks`, `commenters` and `episode_comment_counts`. `anon` and `authenticated` hold no right on them and there is no policy (Supabase's advisor notes it: expected). Viewers and guests read through `comments_feed()` and `comment_replies()`, which never return a viewer's id; the other viewer functions need an account.
  - **Admins** act only through `admin_moderation_queue(p_status)` (`open`, `hidden`, `removed`), `admin_viewer_comments(p_user_id)`, `admin_resolve_report(p_report_id, p_action, p_suspend_days)` (`keep`, `remove`, `remove_and_suspend`), `admin_restore_comment(p_comment_id)` and `admin_lift_suspension(p_user_id)`. Each decision, restore and lift writes its own `activity_log` row, without a viewer's id or the text: a dashboard action that calls one logs nothing more.
  - **`app_config`** gained `comments_enabled` (false until the owner turns it on, D34), `comment_auto_hide_reports` (3), `comment_limit_per_minute` (5), `comment_limit_per_day` (60) and `comment_blocked_words` (empty). D14's Comments card edits them. The words are the owner's data: never in a migration, a verify script, a log or the activity log, since this repository is public. `reader_config()` gained `comments_enabled` and nothing else.
  - **The counts are triggers'** (`count_comment()`, `count_comment_likes()`, `count_comment_reports()`): each locks the row that holds the count `for no key update`, then recounts in a later statement. Never `for update`, and never both in one statement. `episodes_catalog.comment_count` (its eleventh column) reads them; a comment never writes `episodes`, so it sends no catalogue broadcast.
  - **`delete_viewer_rows(p_user_id)`** (service_role) deletes a viewer's rows from the sixteen micro-drama tables. **Every later table that holds a viewer's id joins it in its own migration;** the verify script compares the two.
  - **Verify** with `npx supabase db query --linked -f supabase/verify/drama_comments.sql` (569 checks). The app's AGENTS.md, Decisions — 2026-12-02, "D08 as built", has the full record.
- **The series and tag screens are built** (D11, 2026-12-03; A8 to A10 in Screen Inventory). Dashboard code only: no table, policy, function or bucket changed.
  - **Where it is:** reads in `lib/series-queries.ts` (apart from `lib/queries.ts`, which now exports `withRetry()` and `fail()`), actions in `app/actions/series.ts` and `tags.ts`, and pure rules in `lib/series-schema.ts` (the one schema the editor's form and `updateSeries()` share), `lib/series-rules.ts` (the publish checklist and the free-count rule, shared by the screen and the actions) and `lib/slug.ts`. D12 adds its episode reads to `lib/series-queries.ts`.
  - **An embed of a video must name its foreign key:** `video_assets!episodes_video_asset_id_fkey(status)`. `episodes` points at `video_assets` twice, so without it the API answers 300 (`PGRST201`).
  - **The activity log:** `logActivity()` takes `seriesId`. A deleted series' entry carries none, because its key would refuse one. Tags' entries carry none. `activityGroupLabel()` says "chapters" only for messages that begin "Chapter n", and "… · 3 times" for any other repeat.
  - **The owner's decisions it holds:** every series is Mature 18+ (shown, never chosen); "AI-made" is not offered before the owner allows AI-made series; a tag with the same name is refused; a series is deleted only while it has no episodes, a tag only while no series uses it.
  - **Left for D12:** the two `TODO(dashboard-episodes)` rows of the Publishing card, `logActivity()`'s `episodeId`, and `/series?new=1`.
  - The app's AGENTS.md, Decisions — 2026-12-03, "D11 as built", has the full record.
- **Money, App settings and Viewer support are built** (D13, 2026-12-03; A11 to A13 in Screen Inventory). Dashboard code only: no table, policy, function or bucket changed. Built before D09, D10 and D12, at the owner's word.
  - **Where it is:** reads in `lib/money-queries.ts` (`getAppConfig`, `getCoinPacks`, `getRewardTasks`, `getViewerSummary`); the shared schemas in `lib/money-schema.ts` (the forms and the actions validate with the same ones, all strict); `lib/app-version.ts`; actions in `app/actions/money.ts`, `app-config.ts` and `viewers.ts`; types in `types/money.ts`.
  - **An update asks for its row back** (`.select(…).maybeSingle()`): an update RLS filters out answers 200 with no row, and that is never reported as a save.
  - **`admin_viewer_summary()` generates as `Json`:** it is parsed with zod, and a shape the screen doesn't expect is a failed read, never an empty viewer.
  - **For D14:** `updateAppConfig` and App settings' one form take the Comments card; the menu's Moderation goes after Viewer support.
  - The app's AGENTS.md, Decisions — 2026-12-03, "D13 as built", has the full record.
- **Moderation is built** (D14, 2026-12-03; A14 in Screen Inventory, the Comments card in A12, the reports row in A1). Dashboard code only: no table, policy, function or bucket changed. Built before D09, D10 and D12, at the owner's word.
  - **Where it is:** reads in `lib/moderation-queries.ts` (`getModerationQueue`, `getModeratedComments`, `getViewerComments`, `getReportsWaiting`, `getCommentsEnabled`, `getCommentSettings`); actions in `app/actions/moderation.ts` (`resolveReport`, `restoreComment`, `liftSuspension`, and `loadViewerComments` for "Show more"); types in `types/moderation.ts`; `lib/age.ts` ("5 h", "2 d", and over a day); `components/shell/local-time.tsx` (a time in UTC from the server, then in the admin's own zone once hydrated, through `useSyncExternalStore`).
  - **Every comment row comes from D08's admin functions,** never the tables, which admins hold no rights on. Each decision calls one function, which settles every open report of the comment and writes its own `activity_log` row, so the actions log nothing.
  - **The generated types mark nullable columns non-null** (the queue's `report_id`, `reported_at`, `decided_at`, `author_name` and `suspended_until`; the viewer list's `display_name` and `suspended_until`): every row is parsed with zod, and only a suspension still running counts.
  - **The Comments card:** `updateAppConfig` saves it with the rest of App settings and logs one entry for each part that changed ("Comments turned on" or "off", "Comment settings updated", "App settings updated"), never the words. An `app_config` error is told by its message alone: its `details` hold the whole row, word list included.
  - **For D12:** Home's "Series: needs attention" card is D14's, first on Home, with the reports row. D12 adds its four kinds to it, each read beside `getReportsWaiting()`, and "Nothing needs attention" shows only when every read succeeded.
  - The app's AGENTS.md, Decisions — 2026-12-03, "D14 as built", has the full record.

---

## Tech Stack

Use the following stack:

- Next.js (App Router)
- TypeScript
- Tailwind CSS
- shadcn/ui
- TanStack Table (for sorting, filtering, pagination)
- Clerk for authentication (`@clerk/nextjs`), admin role enforced
- Supabase PostgreSQL for data (`@supabase/supabase-js`)
- Supabase Storage for media, buckets `audio/`, `covers/`, `scripts/`
- `tus-js-client` for resumable large-file uploads — **installed and in use** as of prompt 16 (`^4.3.1`, ships its own types). Chosen over Uppy, which brings its own dashboard UI and DOM that would fight the cards already built to the design system; `tus-js-client` is the protocol client alone. See Prompt Series Notes for the three settings that are load-bearing.
- Server Actions or Route Handlers for anything requiring privileged access

Do not introduce new major libraries unless there is a strong reason.

**Explicitly not in scope:** charting libraries, analytics SDKs, telemetry, dashboards-of-metrics. See UI Quality Bar.

---

## Development Philosophy

Build feature by feature.

For every feature:

1. Understand the user request.
2. Check this file before coding.
3. Keep the implementation simple.
4. Avoid overengineering.
5. Prefer readable code over clever code.
6. Build the smallest useful version first.
7. Refactor only when repetition or complexity appears.
8. Finish vertically — a screen is done when it reads and writes real Supabase data and handles loading, empty, error and failure states.

The bias of this tool is toward **operator throughput**. Every screen should reduce the number of clicks between "content is missing" and "content is loaded".

---

## Decision Making & Clarifications

If something is unclear or could be improved:

- Proactively suggest better approaches
- If a new library would significantly simplify the implementation:
  - Recommend the library
  - Clearly explain why it is useful
  - Ask the user for permission before adding or installing it

Example:

> "Chapter tables run past 100 rows, so adding TanStack Table's virtualizer would keep scrolling smooth. Do you want me to add it?"

Do not install or use new libraries without user approval.

Also:

- Never replace a documented pattern with a deprecated one, even if an older snippet shows it (see Supabase Rules).
- Never invent product data — counts, durations, file sizes, dates and totals come from the database, never from the design frames.
- Never add a metric, chart or statistic that was not asked for.

---

## Architecture Guidelines

Use this structure unless there is a strong reason to change it:

```txt
app/
  (dashboard)/
    page.tsx              # Dashboard work queue
    books/
    uploads/
    settings/
  api/
components/
  ui/                     # shadcn/ui primitives
  books/
  chapters/
  uploads/
constants/
data/
hooks/
lib/
types/
```

### app/

Routes and pages only.

Pages compose components and call hooks or server actions. They should not contain large reusable UI blocks or business logic.

Prefer Server Components for reading data. Use Client Components only where interactivity requires it — forms, tables with client-side sort, upload widgets, editors.

### components/

Create a component only when:

- it is reused in multiple places
- it makes a page easier to read
- it represents a clear UI concept like `BooksTable`, `ChapterRow`, `CoverDropzone`, `AudioUploadCard`, `StatusPill`, or `UploadProgressRow`

Do not create tiny one-off components too early.

When unsure, ask:

> Should this UI be extracted into a reusable component, or should I keep it inside the current page for now?

---

## UI Implementation Rules (VERY IMPORTANT)

For any UI-related task:

- The goal is to **replicate the provided design exactly**
- Match the UI **pixel-perfectly**

When the user provides a design image:

You MUST:

- match layout exactly
- match spacing and padding
- match font sizes and hierarchy
- match colors precisely
- match border radius and border widths
- match alignment and positioning
- match proportions of elements
- replicate all visible UI elements
- match component states: default, hover, focus, disabled, draft, published, locked, free, uploading, processing, complete, failed
- match which option is filled in every segmented control

Do not approximate. Do not simplify unless explicitly asked.

### What is NOT binding in a design image

The V1 frames were produced by a UI generator. **All content inside them is placeholder** and must never be hardcoded:

- book titles, author names, descriptions, synopsis and chapter titles
- counts and totals — book counts, chapter counts, audio ratios, missing-audio counts, footer tallies, stat tiles
- durations, word counts, read times, file names, file sizes, IDs
- dates, timestamps, activity-log rows
- user names, emails, team rows
- bucket names, CDN domains, provider selections

All of it renders from Supabase or from settings config. Placeholder values are useful only as a hint at realistic string lengths — build for overflow, truncation and wrapping.

Numeric disagreements between frames (the same serial showing different chapter counts on two screens) are placeholder noise, not defects. Do not reconcile them and do not preserve them as data.

### Known design-file defects — fix, do not replicate

- book titles truncated where the column has room
- doubled breadcrumb separators — one separator between segments
- segmented controls filled on the wrong option; the **selected** option is dark-filled with light text, unselected is white with a `#E7E1DC` border. Defaults: Maturity `Mature 18+`, chapter Access `Locked`
- **`Mature 17+` vs `Mature 18+` — the label is `Mature 18+` everywhere.** The Settings frame (`material/5.png`) and prompt 08's own spec text both read `Mature 17+`, as did earlier frames. This file, `data/maturity-levels.ts`, and an explicit user rename during the prompt-21 follow-ups all say `Mature 18+`. The Settings screen renders the label from `MATURITY_LEVELS` rather than the prompt's literal string, so the two maturity segmented controls (Book editor and Settings) cannot drift apart. Flagged rather than silently chosen, per the provenance note above: the image wins for layout, this file wins for tokens and copy. Note the underlying enum value is still `mature_17` — only the display label is 18+; renaming the enum is a schema change belonging to prompt 12, not a copy fix.
- duplicate upload buttons on the upload surfaces — one path only
- invented telemetry in earlier frames (catalog status, bandwidth, session IDs, CDN info, ISBN lines) — delete all of it, do not build it

## Debugging Playbooks

Procedures for classes of bug this project has already lost time to. Each one records what the symptom looks like, what the cause turned out to be, and — most importantly — which plausible-sounding explanations are **already ruled out**, so they are not re-investigated.

### Debugging `setState`-during-render (React + react-hook-form)

**Symptom:** `Cannot update a component ('X') while rendering a different component ('Controller')`, usually after a form submit succeeds.

**Step 1 — get the real stack before theorising.** The error overlay shows ~4 frames by default: the component *tree* (`FormField → SomeForm → SomeParent → SomePage`). That tells you where React was standing, **not who called `setState`**. Click **"Show N ignore-listed frame(s)"** and read the expanded trace. Three wrong fixes were shipped on this project by reasoning from the collapsed view. Do not skip this step; ask the user for the expanded stack if you cannot reproduce it yourself.

**Step 2 — read the middle of the stack, not the ends.** The frames between React's scheduler and the component tree name the mechanism. On this project the answer was:

```
Controller → useController → register → updateValidAndValue
  → _setValid → _runSchema → _updateIsValidating
  → subject.next() → sibling Controller's subscriber → dispatchSetState
```

**Step 3 — understand the RHF cascade this reveals.** A form with N `Controller`s shares **one notification subject**. Anything that re-registers a field re-runs the resolver (when `mode: "onChange"` plus a schema resolver is configured) and publishes to that subject, which synchronously calls `setState` in *every other* field's subscriber. If React is mid-render when that fires, you get this warning. React names the *owner* of the updated component, which is often not where the offending call lives — see the owner/renderer note below.

**Step 4 — find which API triggered the re-registration.** On this project it was `form.reset(values)` used to clear the dirty flag after a successful save.

**The rule that prevents it: `reset()` is for discarding a form. `resetDefaultValues()` is for accepting a save.** `reset()` tears down and re-registers every field. `resetDefaultValues(values)` moves the dirty baseline **without touching user values**, so nothing re-registers, the resolver never re-runs, and the cascade never starts. RHF's own JSDoc names this exact use case: *"After a successful submission, update defaults to the submitted values so that dirtyFields/isDirty reflect changes made after that point."*

**Already ruled out on this project — do not re-investigate:**

| Suspected cause | Why it is not the cause |
| --- | --- |
| `await` inside `startTransition` | A real latent hazard, and the rewrite off `useTransition` was kept — but the warning reproduced from interactions containing no `await` at all. |
| `ChapterComposer`'s `useEffect` → `form.setValue` | Targets the composer's *own* `useForm` instance; it can never name a different component as the updater. |
| The submit path (`handleSubmit` → `setFormError`/`setSaving`) | `handleSubmit` is `async` and awaits `_runSchema()` before invoking the handler, so those land in a microtask continuation of the submit event, never in a render phase. |
| `Controller` writing state during render | `Controller` is `(props) => props.render(useController(props))` — no side effects by design. |
| `router.refresh()` | Async and wrapped in Next's own router transition. Never a synchronous trigger. |
| `useWatch` re-renders on keystroke | Would fire while typing; this warning fired only after Save. Confirmed by user repro. |

**A third way in, found 2026-12-03 (D11): a field that mounts after the form does.** `{isDubbed && <FormField …/>}` registers its `Controller` during that render, and `register → updateValidAndValue → _setValid → _updateIsValidating` publishes to the component that called `useForm`. Keep such a field mounted and hide it (`className="hidden"`), as the series editor's Audio language does.

**Deferring is not fixing.** A `queueMicrotask(() => form.reset(values))` version shipped briefly and appeared to help. The next stack contained `processRootScheduleInMicrotask` — React flushing the same cascade *inside the microtask the fix had created*. It relocated the collision to a different tick. **Treat `queueMicrotask` / `setTimeout` / "defer it" as a smell whenever the root cause is not yet identified**: symptoms move, evidence gets muddier, and a testing round is burned.

---

**A second RHF trap in the same family, found 2026-09-18: a form does not re-seed from a changed prop, and the two obvious fixes each solve half of it.**

**Symptom:** a server-side write persists and revalidates correctly, and the screen keeps showing the old value until a manual browser reload. On this project: a script upload stored a 50,978-word file, `router.refresh()` fired, and the textarea still read `0 words`. The file-name row beside it updated instantly — because that reads `chapter.script` directly, while the textarea reads `form.watch()`. **That asymmetry is the tell**: if one part of a card updates and another does not, the stale part is almost certainly behind form state.

**Cause:** `useForm` reads `defaultValues` **once, at mount**. `router.refresh()` refetches the route and React hands the component a new prop, but RHF has no reason to look at it again. The form keeps whatever it was born with, indefinitely.

**Two things are needed to fix it, and shipping either alone looks like the fix silently doing nothing:**

| API | Updates | Alone, you get |
|---|---|---|
| `resetDefaultValues(v)` | the clean **baseline** | Save correctly stays disabled — and the textarea still shows the old text, because `watch()` reads values |
| `setValue(n, v, {shouldDirty:false})` | the **values** | The text appears — and the form may read dirty over work the server already stored |

Call both. The baseline keeps `Save` honest; the values make the screen match the row.

**The subscription trap that made the first attempt a no-op.** The guard was written as `if (form.formState.defaultValues?.x === serverX) return;` inside a `useEffect`. `formState` is a **Proxy** backed by `_proxyFormState`, and it only registers a subscription for a field when that field is read **during render**. Read solely inside an effect, it closes over a mount-time snapshot: the guard compared fresh server text against a stale copy, judged them equal, and returned early on every single upload. Typecheck, lint and build were all clean, and the behaviour was identical to having written no fix at all.

**The rule: never use `formState` as an effect's comparison baseline.** Use a `useRef` you write yourself. A ref has no subscription semantics to get wrong, and it holds exactly what this component last seeded — which is the only question the guard is asking.

**Related React behaviour worth knowing: a component passed as a prop is rendered by the receiver but owned by the sender.** `<PageHeader action={<SaveButton />} />` creates `SaveButton` in the parent's render but renders it inside `PageHeader`. When it subscribes to external state, React attributes its updates to the *sender*. This is why these warnings routinely name two components that look unrelated to the actual call site — and why the component names in the message are a weak signal compared to the expanded stack.

### A failed read must not become a confident lie

The Dashboard once rendered `Could not count missing audio:` — a context string, a colon, and nothing at all — while the card below it announced **"No books yet"** over a catalog of two books whose activity was listed underneath. One dropped packet, two distinct defects. Both are now fixed; the reasoning is what matters when the next one appears.

**An empty message is not a message.** postgrest-js surfaces a caught transport failure as an error object whose body it never got to read, so `.message` can be `""`. Any `` `${context}: ${error.message}` `` template turns that into a visibly broken sentence. `describeDbError` in `lib/db-errors.ts` guards it. Note the ordering inside that function: **code tests run before the empty-message check**, because an error can carry `42501` *and* no message, and that is a permission problem, not a connectivity one.

**Translate errors once, for reads and writes alike.** `describeDbError` used to live in `app/actions/types.ts`, which made it reachable only by Server Actions — so every read in `lib/queries.ts` rendered raw Postgres strings straight to the operator. It lives in `lib/db-errors.ts` now and `types.ts` re-exports it. If a file in the actions folder ever gains `"use server"`, a pure synchronous function exported from it silently becomes an async RPC stub; that is why the shared layer belongs in `lib/`.

**Never collapse "unknown" into "empty".** `hasBooks = counts.ok && counts.data.books > 0` treats a *failed* count exactly like a count of zero. The fix is three states, not two (`"unknown" | "empty" | "populated"`), and — more durably — **ordering the render so data that did arrive wins**: the Dashboard now checks `attention.data.length > 0` *before* it consults the catalog size, which makes the card structurally incapable of claiming emptiness beside a populated table. Prefer that kind of fix to a guard, because a guard can be forgotten and an ordering cannot.

**Retry transport failures only, and only in the read path.** `withRetry` in `lib/queries.ts` makes three attempts, backing off 300ms then 900ms, when the message is empty or network-shaped. (It retried *once* after ~250ms until 2026-09-18, which was inside the same cold-connection window as the original failure and so failed identically — see the `RETRY_DELAYS_MS` comment for the measurement.) A permission denial is deterministic — retrying it wastes a round trip and delays an error the operator needs now. It is deliberately **not** installed on the Supabase client's `fetch`: that would silently retry *writes*, and replaying a non-idempotent insert after an ambiguous timeout is how a book ends up with two copies of chapter one.

**Don't let an error card guess.** `QueryErrorCard` used to assert "your account may not have operator access to this data" on every failure, which sent an operator to audit Clerk roles in response to a Cloudflare routing blip. It now varies by `DbErrorKind` and, for an unclassifiable error, says nothing beyond the translated message. Saying nothing beats guessing wrong.

### Debugging "this looks like our bug but is actually the network"

Several failures on this project presented as application errors and were not. Before changing code in response to a `fetch`/auth/load failure, check reachability from the machine itself:

- **Clock skew.** A clock more than ~60s off makes every freshly-minted JWT look expired. This cost a debugging session once (184s skew produced an endless Clerk redirect loop that looked exactly like misconfigured keys). Compare local time against a server's `Date` header.
- **Direct reachability.** `Invoke-WebRequest` the exact failing URL a few times. If it returns `200` repeatedly from the shell while the browser fails intermittently, it is a transport problem (on this machine: flaky IPv6 routing to Cloudflare), not a code defect.
- **Known instances of this:** Clerk `/touch` timeouts, `ClerkRuntimeError: Failed to load Clerk JS`, and a `TypeError: fetch failed` that reached the UI. The first two required **no code change at all**. See `docs/AUTH-SETUP.md`.

**But check whether the app handles it gracefully, which is a separate question.** The `fetch failed` incident revealed two genuine defects worth fixing even though the trigger was environmental: `describeDbError` leaked a raw `TypeError` string to the operator, and the cover upload hung forever at `0.0 KB` because no timeout guarded a Server Action call that could never resolve. A transient network fault is not your bug; silently hanging or showing a stack trace in response to one is.

### Leave a way out of every terminal state

The Manuscript card had two states — `unreadable` and `too-few-sections` — that rendered a message and **no control at all**. The file input is hidden, the Discard/Confirm row only exists in the `preview` branch, and `reset()` was bound to nothing visible. A page reload was the only escape.

It was the only component in the codebase with this defect: the other three dashed drop zones and `chapter-script-card` all keep their picker mounted in every reachable state, disabling it rather than removing it.

**Make the control structural, not per-state.** The fix renders the picker once for every state except the transient `extracting`, so a fourth terminal state added later inherits the way out instead of recreating the trap. A button added to each branch individually is a fix that the next branch forgets.

Two related rules worth carrying:

- **Re-picking the same file must work.** `event.target.value = ""` on every change means an operator who fixed the file on disk can select it again and still get an `onChange`.
- **An escape hatch is not a reason to reword the guidance.** "No chapter breaks found. Add chapters one at a time in the Chapter script card instead." stayed verbatim; the button added an option rather than replacing the advice.

### An in-app way back, on every screen deep enough to need one

Breadcrumbs are real links (`Breadcrumbs` renders any non-final item with an `href` as a `<Link>`), but muted inline text does not read as a control — operators reached for the browser's back button instead. The Chapter editor and New chapter screens render `← Back to <book>` under the breadcrumb, matching `← Back to Settings` in `app/account/`. `PageHeader` takes an optional `backLink` prop for screens that compose through it.

**Not an arrow icon button.** `ChevronLeft`/`ChevronRight` already mean *previous/next chapter* in the Chapter settings card; a second left-arrow meaning something else is a genuine ambiguity, not a style preference. The same reasoning picked `PanelLeftClose`/`PanelRightClose` for the editor/preview collapse controls.

### Known implementation defects — fix, do not replicate

- **Chapters table column misalignment** — Text, Audio and Access header cells must share one column definition with their body cells so values line up under their own headers, not bunched under Title. The action column is fixed-width and right-aligned so `⋯` and `>` sit on a single vertical axis for every row.
- **Nested scroll container** — ~~the Chapters table must not have its own inner scrollbar inside the page scroll~~. **Reversed for bounded cards (2026-09-19), including the Chapters table itself.** The original rule was written against a table that grew without limit inside the page scroll, where a second scrollbar competed for the same gesture over the same content. The fix it prescribed — let the page own the scroll, sticky header, virtualise — solves the gesture conflict but not the height: a 13-chapter story pushed the danger zone off the screen and a 148-chapter import was unusable. Three tables now window and scroll internally at a fixed height with a sticky header: the Dashboard's `Needs attention` (304px) and `Recent activity` (360px), and the book editor's **Chapters table** (304px). All three are one card among several on a composed screen, so the page scroll still has its own content to move — that is the distinction that matters, not which table it is. Each cuts a row in half at the boundary, deliberately: a container ending flush on a row looks complete and invites no scroll. **What survives of the original rule:** never nest a scroll container inside another scroll container, and never put one on a screen whose entire content is the one list.
- **Overflow menu escapes the card** — the Stories list and Chapters table `⋯` menus must use collision-aware placement so they flip inside the viewport/card on the last rows, rather than rendering past the edge.
- **Cover fixture format mismatch** — a seed cover file name must match the accepted-formats copy shown next to it. The original defect was a `.png` fixture paired with "JPG or WebP" copy — fixed at the time by converting the fixtures to real `.jpg`, not by widening the allowlist. The allowlist itself was later deliberately widened to include PNG (constraint line now "JPG, PNG or WebP") at explicit user request — that's a real product decision, not a case of this defect recurring. The rule this entry protects is narrower than "never widen the allowlist": it's "the fixture's actual file format and the copy shown next to it must always agree."
- **Overflow menu items** — `Open` is a live action everywhere, not a disabled placeholder — including in the Chapters table, where it now navigates to `/books/<id>/chapters/<n>` (re-enabled once prompt 06 built that page; see the Chapters-table-specific note below). In the Chapters table, `Set free`/`Set locked` and `Delete chapter` (with a confirm dialog) are also live, operating on the book editor's local chapter state — see "Local-only chapter creation". `Delete story` (Stories list) stays disabled — deleting a whole book with its cover/chapters/assets is a materially bigger, more destructive action than a single local-only chapter edit, and remains gated on a real delete path. The Stories list overflow menu's `Add chapter` item was removed entirely — since the Chapter composer only exists on the book editor page, it could only ever navigate to the same place as `Open` (`router.push('/books/<id>')`), making it a redundant duplicate of an item already in the same menu.
- **Chapters table row click, `Open`, and `+ Upload text`/`+ Upload audio`** all navigate to `/books/<bookId>/chapters/<number>` (`ChaptersCard` takes `bookId` again). These were disabled or replaced with in-row-only file pickers during prompt 21's work because that destination page didn't exist yet — re-enabled once prompt 06 built it, restoring the Project Rules' "single upload surface" intent (see Upload Rules). Every `DropdownMenuItem`'s `onClick` still calls `event.stopPropagation()` so a menu click can't bubble up through React's portal tree and trigger the row's own navigation — that was the actual cause of a 404 the first time this was tried, not the navigation itself.
- **Locally-created chapters now open correctly — on an existing book.** A chapter created via the Chapter composer or Manuscript import used to be a dead end — it exists only in `book-editor.tsx`'s React state, never in `mock-catalog.ts`, so clicking into it 404'd on the chapter editor's Server Component page (which only reads mock data). Fixed by mirroring locally-created chapters (the delta between current state and the seeded `mode.chapters`) into `sessionStorage`, keyed by book id, via `lib/local-chapters.ts` (`readLocalChapters`/`writeLocalChapters`). When the chapter editor route's server-side mock lookup misses, it now renders `ChapterEditorResolver` (`components/chapters/chapter-editor-resolver.tsx`) — a Client Component that checks `sessionStorage` via `useSyncExternalStore` (not `useEffect` + `setState`, which the React Compiler's lint rule correctly flags as cascading-render-prone for this exact "read external state once per mount" case) before falling back to "not found." This is still not persistence: a new tab, a real reload of the underlying mock data, or simply not having visited the book editor first in that tab all see nothing — same honesty rule as everything else in this app. **Known remaining gap**: previous/next navigation computed from a *seeded* chapter (the normal, non-resolver path) does not know about locally-created chapters interleaved in the sequence, since that computation happens server-side before any client-only data exists — only the resolver path (opened directly on a local chapter) merges both sets. Flagged, not fixed, since extending it would require the Server Component to somehow know about client-only state, which it structurally cannot.
- **Chapter rows are not clickable on `/books/new` (create mode).** The fix above only works because an *existing* book has a real, stable `book.id` to key `sessionStorage` by and to route to (`/books/<id>/chapters/<n>`). On the create screen `book` is `null`, so `ChaptersCard` receives `bookId=""`, and a chapter link built from that collapses to a malformed URL (`/books//chapters/1` → normalized to `/books/chapters/1`), a genuine 404 unrelated to the sessionStorage fix. `ChaptersCard` now derives `canOpenChapter = bookId !== ""` and disables every navigation surface when it's false — row click (no `onClick`, no `cursor-pointer`), `+ Upload text`/`+ Upload audio`, and the `Open` menu item — rather than link to a page that cannot exist yet. A chapter composed on the create screen is still fully visible and editable via the composer itself; only "open it as its own page" is unavailable, which is correct, since there is no id for that page to be at until the book is actually created (and book creation itself does not persist yet either — see "Create Story dialog").

### Mockup artifacts — do not implement

The Chapter composer mockup (`material/new-story-page-update.png`) contains four errors. Match its structure and card composition; do not replicate these:

- Chapter number pre-filled as a nonzero value (e.g. `13`) on a book with zero chapters — always compute it (`highest existing number + 1`, or `1`).
- Populated chapter rows with a sub-line reading `0 chapters · 0 with text · 0 with narration` that disagrees with the rows shown — the two cannot both be true; the sub-line is always computed from the same chapters actually rendered in the table, never hardcoded independently of it.
- Narration audio card missing its dashed dropzone frame while Cover and Manuscript keep theirs — Narration audio keeps the same frame treatment.

> Superseded note: two earlier revisions of this file described the composer's script file-row as locked — first book-level-locked in create mode, then chapter-level-locked in both modes. Neither holds any more: the script file picker reads `.txt`/`.md` client-side with no storage write (see "Local-only chapter creation" above), so it was never actually subject to the governing rule and is live in both modes, same as the rest of the composer.

---

## Design System

### Colors

| Token            | Hex       | Use                                      |
| ---------------- | --------- | ---------------------------------------- |
| `page`           | `#FBF9F7` | Page background                          |
| `card`           | `#FFFFFF` | Surfaces                                 |
| `border`         | `#E7E1DC` | 1dp borders, dividers                    |
| `primary`        | `#E8663F` | Primary action (hover `#D4552F`)         |
| `text`           | `#1A1420` | Primary text                             |
| `muted`          | `#6E6478` | Secondary text, muted buttons            |
| `sidebar`        | `#1F1530` | Sidebar background                       |
| `sidebar-active` | `#2C1E42` | Active nav item                          |
| `status-ok`      | `#2F8C7F` | Published, verified, connected, complete |
| `status-warn`    | `#B07C2E` | Draft, missing audio                     |
| `destructive`    | `#C0432F` | Danger zone, errors, failed uploads      |

Rules: flat surfaces; no shadows, no gradients; maximum 1dp borders; **exactly one ember button per screen**, on the primary action; status is always a labelled pill, never color alone.

**Admin ember buttons take white labels.** This differs from the mobile app, where ember labels are `#1A1420`. The two are not interchangeable.

### Typography

Inter throughout:

- page titles — 24px / 600
- section labels — 13px / 600, uppercase
- body — 14px / 400
- table headers — 12px / 600

JetBrains Mono for durations, file names, byte sizes and IDs.

### Layout

1440 × 1024 frames. 200px sidebar, full frame height. Max content width 1040px. 32px page padding. 8px card radius. 40px inputs at 8px radius. 48px table rows. 8px spacing grid.

Breadcrumb row sits inside the main area, not in the sidebar.

Sidebar order is fixed: **Dashboard, Series, Tags, Money, Viewer support, Moderation, App settings, Settings**, then a group headed **Legacy (read and listen)** holding **Stories** (D11, 2026-12-03; D13 added Money, Viewer support and App settings, and D14 Moderation, the same day). The group's label is `text-helper text-white/60`, the menu's own colour: `/40` is 3.8:1 on the sidebar. Settings stays in the main group because it holds the Team and Account cards, which aren't legacy. Moderation carries no count badge: Home carries the count. (Uploads was removed from the sidebar — see A6/A7 below.)

**The sidebar header is the mark plus the wordmark (2026-09-19).** A 24px logo sits before the `Talebrim` text, 8px gap. Two details are load-bearing and easy to undo by accident: the image takes `alt=""` because the wordmark beside it already reads the name — a real alt makes a screen reader announce "Talebrim" twice — and it takes `rounded-[5px]` because the artwork is drawn on its own dark tile with rounded corners, so a square image against the sidebar shows a visible corner mismatch. The same artwork is the favicon (`app/favicon.ico`, four resolutions at 16/32/48/64).

---

## Screen Inventory

> Provenance note: these specs come from the design prompts and design-review notes for this project. Where a design image disagrees, **the image wins for layout and this file wins for tokens** — and flag the conflict rather than silently choosing.

> **The rename was finished on 2026-09-19, not 2026-09-18.** The first pass renamed what was easy to grep — `label:` breadcrumb values and page `title=` props — and declared itself complete because `grep '"Books"'` came back empty. It had missed every string where the word was lowercase, inflected, interpolated or mid-sentence: the `Book saved` toast, `Search books by title...`, the footer `13 books`, `Delete book`, the `Book details` card heading, `Book not found`, `Browse books`, `Open book`, `Free chapters at start of book`, both list empty states, and roughly a dozen action errors like `That book no longer exists.` **The lesson: a rename is not done when the capitalised exact-match is clean.** Search case-insensitively, for singular and plural, inside template literals and ternaries, and read the prose of every error string — the misses clustered exactly where a grep for the tidy form could not reach.

> **Vocabulary: the UI says Story, the code says book (2026-09-19).** Every user-visible label reads `Stories` / `Story` — the sidebar item, page titles, breadcrumbs, buttons (`New Story`, `Create Story`), empty states and toasts. **Nothing underneath was renamed**: the table is `books`, the columns are `book_id` / `bookId`, the route is `/books/<id>`, the components are `book-editor.tsx` / `books-table.tsx`, and the types are `Book` / `BookRow`. That split is deliberate — a display label is a copy change, a schema rename is a migration with RLS policies, foreign keys, generated types and a mobile app hanging off it.
>
> So in this file: **a quoted or backticked label is what renders and says Story; unquoted prose, identifiers and paths say book and mean the code.** Specs below were written before the rename and their prose still says "book" in the second sense. Do not "fix" a `books` table reference to `stories`, and do not ship a UI string that says Book.

**A1 · Dashboard (work queue)**

Breadcrumb and title "Dashboard". Muted sub-line "What needs finishing." Ember `New Story` top-right.

**`Series: needs attention`** (D14, 2026-12-03), the first card: the micro-drama's work queue, built before D12 with one row, the comments viewers reported. "3 reported comments waiting", "oldest 5 h", a destructive `Over 24 hours` pill once the oldest open report is older than the app's promise (every report reviewed within 24 hours), and `Open` to Moderation; the row opens it too. Its read is retried and fails on its own ("Couldn't load the reports"); `Nothing needs attention` shows only when it succeeded with nothing waiting. It scrolls inside 304px, as `Needs attention` does. D12 adds its four kinds.

Three plain stat tiles: Stories, Chapters, Audio coverage. Plain tiles — no sparklines, no trends, no percentage *deltas*. Each carries a computed sub-line (`n published · n draft`, `n free · n locked`, `n chapters still need narration`).

**The third tile is a ratio, not a deficit (2026-09-18).** It read `MISSING AUDIO 20` — the catalog's most important fact stated as a bare negative with no denominator, so 20-of-22 and 20-of-2000 rendered identically. It now reads `AUDIO COVERAGE 2/22` with a 4px proportion bar beneath, matching the ratio format the Stories list has always used (A2). The bar is a readout of one known ratio — no axis, no series, no time dimension, nothing inferred — which is why it does not violate the no-charts rule below. A catalog with zero chapters shows `—`, never `0%` and never `NaN`.

`Needs attention` card: a table of chapter number and title, the missing item as a **labelled status pill** (`Script`/`Narration` warn, `Script and audio` destructive), and a right-aligned muted `Open` button per row. Rows are **grouped under a muted story sub-header**, which replaced a Book column that repeated the same title on every row; the header is suppressed when only one story is in the queue. Titles truncate to one line with a `title` attribute — the cell needs `max-w-0` for `truncate` to work inside a table, or a long title widens the column and breaks the 48px row. Footer count line.

**Both lower cards scroll internally rather than growing (2026-09-19).** `Needs attention` windows at 304px (five rows + sticky header) and `Recent activity` at 360px. Neither caps its rows any more — the ten-row and twelve-group caps were removed when the scroll went in, because hiding entries inside a container that already looks scrollable reads as a bug, and the footer's own "20 chapters need attention" then disagreed with the ten rows above it. The queue's `View all in Stories` link is now unconditional: it leads to the whole catalog, not just the overflow.

`Recent activity` card: timestamped rows, **grouped by local day** (`Today`/`Yesterday`/date) with consecutive same-kind entries collapsed into one expandable row (`6 chapters set locked`). Only *consecutive* entries collapse — a run broken by a different event stays three groups, because the order work happened in is part of what the card is for. The expand affordance is `<details>`/`<summary>`, deliberately: `useState` would make the card a Client Component and forfeit the Suspense streaming that gets the tiles up a round trip sooner.

**No charts, no graphs, no telemetry of any kind.** This screen is a queue, not analytics.

> **Prompt 22 was implemented in part, on purpose (2026-09-18).** `Prompts/22-Dashboard-screen-with-infographics` specified a full infographic redesign: a four-segment readiness strip, per-story completion bars, an access-mix bar and a 14-day activity column chart, plus recharts. Every one of those is individually banned by this file (lines above, plus "Explicitly not in scope" and the UI Quality Bar's "Do not add" list), and that ban records a deletion that already happened once — see "invented telemetry in earlier frames". Rather than silently pick one document over the other, the conflict was raised and the scope was cut to the parts that need no chart and no new dependency: the coverage-ratio tile, the Needs attention rebuild, the activity grouping, and the edge states. **The prompt's diagnosis was correct and its prescription overshot** — the screen's real problem was labelling and grouping, not visual encoding, and three of its strongest sections needed no chart to land. If the catalog grows past ~20 stories the per-story completion card becomes genuinely useful and this decision is worth revisiting; at two stories it would have been redundant with the queue two cards below it. Sections 3, 5, 6 and 0.1 of that prompt remain unimplemented and are the place to start if so.

**A2 · Stories list** (route `/books`, component `books-table.tsx`)

Breadcrumb `Stories`, title `Stories`, ember `New Story`.

A search input and nothing else in the toolbar. No filter dropdowns, no status tabs, no stat cards.

Table columns: 40 × 60 cover thumbnail, Title (full, not truncated), Chapters as a ratio, Audio as a ratio (amber when incomplete), trailing overflow menu.

Footer story count.

**A3 · Story editor (create and edit)** (route `/books/<id>`, component `book-editor.tsx`)

One shared component drives both a story's creation and its editing — there is no separate `New Story` screen design. Layout, card order, field order, helper lines, dimensions and spacing are identical across both modes, so an operator sees the whole shape of a book, including its Chapters card, on first visit.

The table below is the full set of differences. **Note the chapter composer is create-mode only** — that is the one place where card *composition* differs, not just field state; see the UX pass in Prompt Series Notes for why.

| field            | create               | edit           |
| ---------------- | -------------------- | -------------- |
| breadcrumb       | `Stories / New Story`  | `Stories / <title>` |
| page title       | `New Story`          | `<story title>` |
| primary button   | `Create Story`       | `Save`         |
| status field     | not shown (see below)| shown, live    |
| cover card       | live (local-only)    | live           |
| manuscript card  | live (local-only)    | live           |
| chapter composer | live                 | **not shown**  |
| chapters card    | live (local-only)    | live           |

Every card is live in create mode, including before the book has an id — none of them lock. This reverses the original locked-card design (kept below for history and because Project Rules' governing rule about needing a saved parent row before a real upload still holds — it's just that nothing in this app performs a real upload yet). Each card that looks like a file upload is actually client-side-only today: Cover previews a picked image via `URL.createObjectURL` with nothing sent anywhere; Manuscript and the composer's Chapter script both extract file contents entirely in the browser (`file.text()` for `.txt`/`.md`, `mammoth` for `.docx`, see Upload Rules); Narration audio reads a picked file's metadata client-side. None of this needs a saved parent row because none of it writes to storage — see "Local-only chapter creation" below for the equivalent reasoning applied to chapter creation itself.

Breadcrumb `Stories / <title>` in edit mode (or `Stories / New Story` in create mode), one ember button on the title row.

Two-column 2:1 layout.

Left card **Story details**: Title, Author, Short description (160-char counter), Synopsis (600-char counter), Genres multi-select, Maturity segmented control (General / Mature 18+ — **Mature 18+ dark-filled by default**), **Default chapter access** (Select, Free / Locked — see Project Rules). **Status is not a field on this card in create mode** — see "Create Story dialog" below; in edit mode it reappears as a Select (Draft / Published), unchanged from before, so an operator can still flip an existing book's publication state directly on the card.

**Create Story dialog.** The primary button no longer submits the form directly in create mode — it opens a modal (`components/books/create-book-dialog.tsx`) with two choices, `Save as draft` and `Publish`, replacing the old inline Status select for the moment of creation. Choosing either sets the form's `status` field and shows the same "isn't wired to a backend yet" toast as every other create action in this app (see "Local-only chapter creation" and Prompt Series Notes) — nothing is actually created or persisted. In edit mode the button still submits the form directly, unchanged, and the dialog does not render at all.

Right column, stacked: **Cover thumbnail** (2:3 dashed dropzone, file name and size, Replace and Remove links — picks a local image file and previews it via an object URL; nothing is uploaded), then **Manuscript** (upload one document and split it into chapters — dashed dropzone, constraint line `DOCX, TXT or MD · max 10 MB`; Confirm on the split preview actually appends the resulting chapters to the Chapters card below, same local-only behaviour as the composer). Manuscript's sub-line reads "For a whole book in one file — splits it into many chapters at once. For a single chapter, use Chapter script below instead." — a deliberate cross-reference so an operator never has to guess which card is for one chapter versus a whole book.

Below the Book details row, full width, the **Chapter composer**: one row at 2:1 with a 24px gap, same ratio and gap as the row above it. Left column **Chapter script** — a sub-line reads "Text for this one chapter — for a whole book in one file, use the Manuscript card instead." (a deliberate deviation from the original spec's "no sub-line" — the two cards' overlapping file-upload mechanism made the distinction genuinely unclear to operators without it). File upload is the primary path, accepting `.txt`, `.md` and `.docx` (all three extracted client-side via `src/lib/docx.ts`/`file.text()` and dropped straight into the prose textarea below it; a genuinely unreadable file shows an honest error, never a silent failure), with the textarea itself staying editable underneath as a fallback for pasting/tweaking, live word count. Right column stacked: **Narration audio** (dashed dropzone, live — a real local file picker reading name/size/duration client-side) then **Chapter settings** (Chapter number, Title, Access — pre-filled with the next available number and the book's Default chapter access, live). This is the only chapter-creation surface in the app (see Project Rules); it renders live in **both** create and edit mode — see "Local-only chapter creation" below for why create mode can be live without a saved book. The Chapters card's `Add chapter` button scrolls to and focuses this composer rather than navigating — see A4a.

**Local-only chapter creation, editing and deletion (no backend yet).** Pressing `Create chapter` (composer) or `Confirm` (Manuscript split preview) appends the resulting chapter(s) to the book editor's in-memory state and they appear in the Chapters card immediately, in both create and edit mode. The Chapters table's overflow menu can also flip a chapter's `Set free`/`Set locked` state and, behind a confirm dialog, delete a chapter — both operate on that same in-memory state. None of this is written to `mock-catalog.ts` or a database. A page reload loses it, and on `/books/new` everything (cover preview, chapters, the book itself) is lost if `Create book` is never pressed (there is no book id to attach any of it to yet). This holds until prompt 22 (or later) wires real `createChapter`/`createBook`/`importManuscript`/`updateChapter`/`deleteChapter` server actions; treat every card's file, preview and any chapter row it produces, edits or removes as client-local UI state, not persistence, same honesty rule as every other create/save action in this app (see Prompt Series Notes). None of Cover, Manuscript or the composer's script file picker upload to storage — they only read a file's bytes in the browser — so none of them need a saved parent row and none are subject to the governing rule below.

Below the composer, full width, **Chapters** card. The header row inside the card carries `Import chapters` and `Add chapter`, both primary-outline. **This supersedes the earlier "no bulk-upload button here" rule**, which held only while bulk import lived at an unbuilt A7 address: it is now a real screen at `/books/<id>/import` (prompt 10), and the card's own empty state has promised "or import a folder of scripts" since prompt 05 with nothing behind it. `Import chapters` is disabled in create mode — bulk import needs a saved book to import into, the same constraint `Add chapter` carries — and rendered disabled rather than hidden so the capability stays discoverable. Sub-line is computed at render: `<n> chapters · <n> with text · <n> with narration`.

Table columns: Number, Title, Text status, Audio status, Access pill, overflow menu. Row behaviour is specified below under Actionable Rows.

**Locked-card pattern (retired from A3).** Earlier revisions of this file locked Cover, Manuscript, the composer and the Chapters card in create mode, with a muted 12px reason line ("Save the book first to upload a cover.", etc.) in place of each card's primary affordance, on the reasoning that a file upload requires a saved parent row (see the governing rule under Project Rules). That reasoning still holds for a *real* upload — but nothing in A3 performs one today: every card only reads a file's bytes client-side (object URL preview for Cover, text extraction for Manuscript/Chapter script, metadata read for Narration audio) and holds the result in local state. None of that needs a saved parent row, so none of it locks any more — see the table above and "Local-only chapter creation". The pattern itself (real heading/sub-line/frame at full opacity, controls disabled, one muted reason line, identical dimensions locked or not) is still the correct one to reach for **when a real upload is wired up** and genuinely needs a saved id first — do not delete it from institutional memory just because A3 doesn't currently use it.

**A4a · Chapter creation (superseded, unlinked)**

Chapter creation now happens inline, in the Chapter composer embedded in A3 (see A3's card list). The dedicated route `/books/<id>/chapters/new` and its page are **no longer the entry point and are no longer linked from anywhere** — nothing in the app navigates to it. It is not deleted; removal is pending a decision (see Prompt Series Notes / open question 1). Until that decision, it stays in the codebase as an unlinked, directly-reachable-by-URL-only surface, rendering the same extracted chapter-card components as the composer so it does not drift from them.

**A4 · Chapter editor**

The edit surface for an existing chapter, at `/books/<id>/chapters/<n>` (`components/chapters/chapter-editor.tsx`, orchestrated by a Server Component page that resolves the book/chapter from mock data and computes prev/next chapter numbers). Unaffected by the Chapter composer (A3) — the composer only replaces chapter *creation*, not editing an already-created chapter.

Breadcrumb `Books / <book> / Chapter N` (Books and the book title are links; the chapter segment is not). Page title `Chapter <n> · <chapter title>`, with a 12px muted status line baseline-aligned beside it — `Unsaved changes` while the form is dirty (including narration changes, tracked separately from the react-hook-form instance since audio isn't a schema field), `Saved <n> min ago` after a successful save this session, or nothing before the first save. Ember `Save chapter`, disabled until dirty and valid — the only ember button on the screen; the circular narration play button and the Edit duration dialog's confirm button are deliberately not ember (`outline`), since a modal's own confirm action doesn't get an exemption from "one ember button per screen."

Two-column 2:1 layout, 24px gap.

Left card **Chapter script** (`chapter-editor-script-card.tsx`) — the file row and prose editor share one card, separated by a divider, not split into two cards. Ready state: a document icon, mono file name, right-aligned `Replace file` (muted) / `Remove` (destructive). Empty state: a muted instruction and `Choose file`, accepting `.docx` (extracted via `extractDocxText`), `.txt`/`.md` (read directly) — an unreadable file shows an inline error rather than failing silently. Beneath the divider, a formatting toolbar (`B`, `I`, `H2`, paste-as-plain-text) that applies plain text transforms (markdown-style wrapping) directly to the textarea — no rich-text editor, no `contenteditable`. The prose area is a plain textarea that grows with content; **it renders in the sans font (Inter), not a serif face** — flagged design-system gap, see Design Assets. Footer, past another divider, shows `<n> words` computed live via `countWords`, never stored.

Right column, stacked:

**Narration audio** (`chapter-editor-audio-card.tsx`) — ready state: a music icon and mono file name, a circular ember-colored play/pause button (native `<audio>`, no waveform/scrubber/volume), then `Duration <mm:ss>` with `Detected` (status-ok check) when `durationSource` is `"detected"` or `Edited` (muted, no check) when `"manual"`, an `Edit duration` link, `Size <n>`, then a divider and `Replace`/`Remove`. Missing state: a dashed dropzone with `Upload audio`. Both states share one constraint line — **`.m4a or .mp3 · max 100MB`, deliberately narrower than `SETTINGS_DEFAULTS.acceptedAudioFormats` (which also allows `.wav`)** — this screen follows the frame's exact copy; the composer's `NarrationAudioCard` still reads from `SETTINGS_DEFAULTS` and so still advertises `.wav` too. This is a real, pre-existing inconsistency between the two Narration audio cards, not introduced by this prompt — flagged, not resolved. `Edit duration` opens a dialog with an `mm:ss` input (validated, rejects malformed input inline), `Cancel`/`Save duration` — saving flips `durationSource` to `"manual"`. This control is always available regardless of state, since automatic detection can report `Infinity`/`NaN`.

**Chapter settings** (`chapter-editor-settings-card.tsx`) — field order is Chapter number, Title, Access (per the design frame, which differs from a plain alphabetical/spec-table reading — the frame wins). Access is a segmented control, Free / Locked, filled state always tracking the chapter's actual value (chapter 1 defaults to `Free` selected, chapter 10 to `Locked`, per fixture). A trailing row holds previous/next chapter chevron buttons (muted outline, disabled at the first/last chapter) — not in the original design frame, added per AGENTS.md's throughput bias so an operator can work a serial without returning to the Book editor each time.

No loading spinner: a route-specific `loading.tsx` shows skeletons shaped like these three cards during navigation (the parent `[bookId]/loading.tsx` was shaped for the Book editor and would otherwise flash briefly for this different layout).

**A5 · Settings**

Title, ember `Save changes` — the only ember button on the screen, disabled until the form is dirty and valid. Single scrolling column of six cards, capped at 720px (`max-w-[720px]`), 24px gap, left-aligned inside the 1040px content area. Every card carries a 16px/600 heading with a 12px `muted` sub-line directly beneath it; every field is a field group (label, control, 12px `muted` helper line).

One `react-hook-form` instance with a single zod schema spans the whole screen, so `Save changes` reflects dirty state across every card (`components/settings/settings-form.tsx`). The page (`app/(dashboard)/settings/page.tsx`) is a Server Component that renders one Client Component shell (`settings-screen.tsx`) holding the `FormProvider`, so the header's save button and the cards share one form context. All state is local — nothing persists until the Supabase prompts land.

1. **Account** — read-only rows (label above value, no input boxes): name, email in mono, role as a labelled pill, then an underlined `muted` `Change password` link. Values come from `SETTINGS_ACCOUNT` in `data/settings-defaults.ts`; Clerk (prompt 11) replaces them with the real session user, and `Change password` belongs to Clerk too, so it renders inert today.
2. **Storage** — Provider select, Bucket name (mono), Public CDN domain (mono, helper "Prefix for cover and audio URLs served to the app"), muted `Test connection` button with a teal check and Connected status. **Keep this button** — it is the fastest diagnosis for broken audio playback. All four connection states are built (`storage-connection-test.tsx`): idle, `Testing…`, `Connected` (status-ok check), and a `destructive` failure message. The success path is wired by default; the failure branch renders but nothing triggers it yet, since there is no storage client to fail against.
3. **Upload defaults** — Max audio size (number input with a `MB` suffix inside the control), accepted audio formats as removable mono chips, accepted script formats likewise, `Detect audio duration automatically` toggle default ON with helper note. Chips reuse the Genres control's pattern (`settings/format-chips.tsx` mirrors `books/genre-multi-select.tsx`) with a `+ Add format` select inside the container so a removed format can be added back — the add-back list (`SELECTABLE_AUDIO_FORMATS` / `SELECTABLE_SCRIPT_FORMATS`) is a superset of the defaults. The script list is deliberately **not** widened to include PDF — see Upload Rules.
4. **Publishing defaults** — Default chapter access segmented control (Locked dark-filled), free-chapters-at-start number, Default maturity segmented control (Mature 18+ dark-filled).
5. **Team** — rows of name, email (mono), role pill, `Remove` link; muted `Invite member` button beneath. A plain `<Table>`, not TanStack — three static rows with no sorting, filtering or pagination. `Remove` mutates local state only; `Invite member` opens a dialog with an email input and a role select that closes without effect (no invite path exists until Clerk lands). Empty state is a single muted line inside the card, with the `Invite member` action still available. Rows come from `SETTINGS_TEAM`.
6. **Danger zone** — card with a 1dp `#C0432F` border, heading in `#C0432F`, row label, helper text, right-aligned outlined destructive button sized to its label on one line. The button opens a confirm dialog requiring the operator to type `delete seed data` before the destructive confirm enables; confirming closes and toasts, deleting nothing.

Loading is a route-specific `loading.tsx` with skeletons shaped like the six cards, never a spinner.

**A6 · Upload Queue** _(removed from sidebar — see below)_

Breadcrumb, title, ember `Add files`.

Active uploads card: rows showing file, target book and chapter, progress bar, and state — uploading with percent and bytes, processing ("Detecting duration…"), complete with a teal check, failed with a `#C0432F` error message and a retry action.

Seed import card: heading, description, dropzone, target book select, match-audio checkbox, primary import action.

Recent activity log.

**A7 · Bulk Script Import** _(BUILT, at `/books/<id>/import` — not the address below)_

Dropzone accepting a folder of `.txt` / `.docx` / `.md`. A filename-to-chapter matching preview table with per-row override of number and title. Confirm button.

Without this, seeding an 85–200 chapter serial is not viable — this was previously called the highest-value remaining screen, and that assessment stood until prompt 10 built it.

**It has no target-book select, deliberately.** The screen mounts under the book, so the target is a route parameter rather than a form field. That deletes the original spec's Step 1 card, its `Choose a target book first` disabled state, and the class of error where an operator imports 148 chapters into the wrong serial. Reached from the Chapters card's `Import chapters` button and its empty state, never from a sidebar.

**A8 · Series** (route `/series`, component `series-table.tsx`; D11)

Breadcrumb and title `Series`, ember `New series`: a dialog asking for the title only. It creates a draft with `app_config`'s defaults and opens the editor.

A title search and a status filter (All, Draft, Published): the plan asks for filters here, unlike A2's search-only rule. Columns: the 40 × 60 poster, the title in full, a status pill, episodes as `ready / total` (warn while short), free episodes, the price in coins, the first-published date (UTC). A row opens the editor; `⋯` holds Open and Delete series, which is off while it has episodes and says why. Footer count. A plain `<Table>`, not TanStack: two conditions over one list, and its hook would add a lint warning.

**A9 · Series editor** (route `/series/<id>`, component `series-editor.tsx`; D11)

Breadcrumb `Series / <title>`, `← Back to Series`, a 2:1 layout, one form over Series details and Pricing. Save as A3's. An address that isn't a uuid, or names no row, is "Series not found", never a failed read.

Left, **Series details**: Title; Slug (mono, editable until the first publish, then read-only); Logline (120); Synopsis (600); Tags (chips in order, the first active one marked Main, "Make main" on the others, a turned-off one muted and removable); Maturity (read-only: Mature 18+); Original language, Dubbed and, while it is on, Audio language (`data/languages.ts`); Production type; Release status; Editorial order.

Right, **Poster** (Upload Rules, "Posters") and **Pricing** (coins per episode, free episodes). A save that changes the free count lists the episodes out of step and asks: "Apply to n episodes" or "Keep them as they are". Nothing else changes an existing episode's access.

Below, full width, **Publishing**: the status pill, the checklist (poster, a ready episode, a free episode 1), warnings that don't block, and Publish or Take down. The only place a series' status changes; the server checks the list again. One ember at a time: Save while there are changes, otherwise Publish.

**A10 · Tags** (route `/tags`, component `tags-screen.tsx`; D11)

Ember `New tag` (Label, Kind, Order). Two cards, Genres and Tropes: label, slug (mono, made once), order, used by, an Active switch, and `⋯` with Edit and Delete (off while a series uses the tag, saying why). A turned-off tag stays listed, muted, and leaves the app and the picker at once.

**A11 · Money** (route `/money`, component `money/money-screen.tsx`; D13)

One column, 720px at most. The header's ember `Save changes` saves one form of three cards: **Daily reward** (Day 1 to Day 7, the streak savers a week; the week's total and the watching cap worked out from the fields, never stored), **Free after a wait** (a switch, the hours, 1 to 168) and **Coins** (the days before earned coins expire; the rest-of-series discount, 0 to 50%). Each helper says when a change takes effect. Above the form, **Coin packs**; below it, **Reward tasks**: each a table with an On switch and Edit, and an outlined Add button opening a dialog. Both cards sit outside the form, so a dialog's submit never reaches it.

- **Packs and tasks are never deleted, only turned off, and a pack's product id or a task's slug never changes once saved.** The stores know a pack by its id (Apple never lets one be used again), late purchases and refunds find it by it, and `task_claims` points at a task's slug. Product ids are `^[a-z][a-z0-9_]{0,99}$` and slugs `^[a-z][a-z0-9_]{1,39}$`, narrower than the database's checks. New packs and tasks are saved off.
- **No price anywhere**: no column, field or figure, only the note "Prices are set in Google Play and the App Store, never here." Every schema is strict, so an unknown field is refused.
- **Asks first:** a saved pack's coins changed ("The next purchase credits the new number. Change the store product's name to match."), a pack turned off, a saved task's cadence changed ("Everyone who has claimed this task can claim it again.").
- **Refused by the action:** a second active first top-up pack (the database's index, in words), a second daily watching task on (each pays up to the cap). A "Follow series" task is once only: `follows` counts the follows a viewer has now, so a daily one would pay every day for the same follows.

**A12 · App settings** (route `/app-settings`, component `app-settings/app-settings-screen.tsx`; D13)

What the app reads through `reader_config()`, under "What the Talebrim app reads. Your team and account are in Settings." One form, ember `Save changes`: **Defaults for new series** (free episodes, coins per episode; D11 copies them in), **Posters** (the address, read-only: a new host also needs `next.config.ts`), **The app** (the minimum version, `1.2.3` or empty; raising it asks first) and **Social proof** (one field per key, "(v1.1)" on the Rising and Top 10 thresholds; written back merged over the stored object, so an unknown key is never lost).

**Comments** (D14), the form's last card: the switch (a save that turns it on asks first, "Someone must check Moderation every day: the app tells viewers that every report is reviewed within 24 hours.", adding "The blocked-word list is empty." when it is; turning it off asks too, "Nothing is deleted."), "Hide a comment after {n} reports from different viewers", comments per minute and per day for each account, and **Blocked words**, one word or phrase per line. The list is stored as the filter reads it (no zero-width characters, runs of spaces as one, trimmed), without empty lines and repeats in any case, at most 2,000 lines of 100 characters; the helper counts it and says the filter matches whole words in any case. Confirms queue, the version's last. Each save logs one entry per part that changed, never the words.

**A13 · Viewer support** (routes `/viewers` and `/viewers/<id>`, components `viewers/`; D13)

`/viewers`: a Clerk user id field and ember `Look up`; by Clerk id only, never email. `/viewers/<id>` (it calls `requireAdmin()` itself, beside the Clerk lookup) asks Clerk only whether the account exists, then shows `admin_viewer_summary()`: **Coins** (available, bought, earned, debt, auto-unlock, the first purchase, the next five earned lots to expire), **Lots**, **History**, **Unlocks** and **Plan**. Series titles and episode numbers are read by id; times are UTC, written the same on server and browser. No email, name or photo. No ember: outlined `Adjust coins` opens Add or Remove, the amount, Bought or Earned, and a required reason (500 at most), then a confirm naming it all. It calls `admin_adjust_coins()` only, which writes the history and the activity entry itself: the action logs nothing. A Clerk 404 with no rows is "No Talebrim account has this id"; a 404 with rows, or any other Clerk failure, shows the rows with a warning and no Adjust.

**A14 · Moderation** (route `/moderation`, components `moderation/`; D14)

Under the title, "Comments are on." or "Comments are off." and `Change in App settings`. A segmented control picks one of three views, kept in the address (`?view=hidden`, `?view=viewer&viewer=<id>`); each is one list, 880px at most, and the page scrolls it. No ember: every decision belongs to its comment.

- **Waiting:** comments with an open report, the oldest report first. Each row: a `Visible` or `Hidden` pill, "{series}, episode n" (to the series editor), "Reported by 3 viewers, the first 5 h ago", the text in full (plain text, never cut), the reasons with counts in the app's words (Spam, Harassment or hate, Sexual content, Spoiler, Something else), the author's comment name ("No name") and Clerk id (to By viewer), and "Suspended until …" while one runs. `Keep` is outlined and one click; `Remove` and `Remove and suspend` are outlined destructive and ask first, the dialog showing the comment (1, 7 or 30 days, 7 chosen first). A decided row leaves with a past-tense toast. Another admin's decision first, or the author's delete, says so and reloads the list. A failed decision keeps the row and says why above its buttons.
- **Hidden and removed:** the newest decision first, a `Hidden` or `Removed` pill with its date, and `Restore` (outlined, one click), after which the author's suspension stays and the toast says so. "The newest 200 of each." when a list is full.
- **By viewer:** a Clerk id field with outlined `Show comments`, the comment name, and that viewer's comments newest first with status, date, likes and reports, 20 at a time with `Show more`. A running suspension shows "Can't comment until …" and `Lift suspension`, which asks first.

Times are drawn in UTC on the server and in the admin's own zone once the page has hydrated. A full load streams the route's own skeleton; a dev-server click shows Home's first, since the dev server doesn't prefetch.

> **Uploads removed from the sidebar.** Both `/uploads` and `/uploads/bulk-import` were empty placeholder pages (a title and breadcrumb, no actual content) — A6/A7 above were "approved, not yet designed/built" specs that never got implemented behind them. The sidebar link, the `Uploads` nav item, both route files, and the two "Use bulk import" links that pointed at the bulk-import placeholder (Manuscript card's too-few-sections message, and the unlinked `/books/<id>/chapters/new` page) were all removed, since a nav item and links pointing at nothing is worse than not having them. The Stories list already shows per-story chapter/audio completion ratios, which covers the "what's been uploaded" need this screen would have shown at a glance. If A6/A7 are built later, re-add the sidebar item and route files together — do not leave a nav item pointing at an empty page again.

### Actionable Rows

In the Story editor's Chapters table, a missing asset is a task, not a label:

- **Present** → mono duration (`09:14`) or word count with a teal check
- **Absent** → compact muted outlined button, `Upload text` or `Upload audio`. Never a static "Missing" string with no affordance. Currently these buttons open a local file picker directly (see the Upload Rules deviation note above) rather than opening A4, since A4 doesn't exist yet.
- Every row keeps its trailing chevron as a visual affordance for A4, but rows do **not** currently navigate anywhere on click — A4 is an unbuilt placeholder (see A4), and navigating to it produced a 404. Re-enable row-click-to-open once A4 is real.
- The overflow menu must sit inside the card bounds, unclipped. Every `DropdownMenuItem`'s `onClick` must also call `event.stopPropagation()` — Radix portals a menu's content outside the row's DOM subtree, but React's synthetic events still bubble through the *logical* component tree, so a click on a menu item reaches the row's own `onClick` unless stopped explicitly at the item, not just at the trigger button.

An operator should never see that something is missing without being able to fix it from where they are standing.

### Public pages: Terms, Privacy, Help, account deletion

Added 2026-10-01 for the mobile app's readers and its Google Play listing, at the owner's request (the mobile app's AGENTS.md, Decisions — 2026-10-01, "Legal pages, support and analytics deletion"). The only pages here a reader sees.

- **Routes:** `/terms`, `/privacy`, `/help` and `/delete-account`, in the `(public)` route group. It sits outside `(dashboard)`, so `requireAdmin()` runs only on the drafts' preview (below), and `proxy.ts` guards nothing by design. They need no sign-in. Checked signed out on the dev server: each answered 200, while `/` still redirected to `/sign-in` (307).
- **Drafts for the micro-drama app** (D15, 2026-12-03; approved by the owner the same day). `src/data/public-pages-draft.ts` holds five drafts, Help, Community guidelines (new), Terms of Use, Privacy Policy and Delete your account, as `PublicDocument`s, with `DRAFT_PAGES` in the footer's order. The live documents, `PUBLIC_PAGES`, the footer and the four live routes are unchanged: `public-pages.ts` only exports its helpers (`p`, `list`, `steps`, `email`, `OPERATOR`, `OPERATOR_FULL`) and allows `/community-guidelines` as a path.
  - **The preview,** `(public)/drafts/[page]`, awaits `requireAdmin()` before anything else, answers `notFound()` for any other page, carries `noindex, nofollow` and one title for every draft, and shows a draft under "Draft, not published. Links inside open the published pages." Checked: signed out 307 to `/sign-in`, a viewer on `/not-authorised`, an admin 200 for all five, an unknown page 404. If `main` moves before D34 for other work, the preview goes live behind the admin sign-in: check on talebrim.com that it is guarded.
  - **No number the owner sets** in Money or App settings appears on a page (the wait, the expiry, the ladder, coin amounts, the comment limits, prices), so a change there never makes a page untrue. The promises that aren't settings stay: every report reviewed within 24 hours, deletion by email within 30 days.
  - **The hand-off to D34:** check every statement against the built app; build the email the Changes sections promise before a significant change (the owner, 2026-12-03); move the drafts into `public-pages.ts` in place of the live documents, with `PUBLIC_PAGES` holding all five; add `(public)/community-guidelines/page.tsx`; delete the draft module and the preview; set `updated`; publish with the owner's yes; check live that the five pages answer 200 and `/drafts/privacy` 404. The app's AGENTS.md, Decisions — 2026-12-03, "D15 as built", has the full record.
- **Content:** typed, in `src/data/public-pages.ts` (this file's data/ rule: no prose in components). `components/public/public-document.tsx` renders it, and `(public)/layout.tsx` adds the header (the mark and wordmark, as the sidebar draws them) and a footer linking all four pages and the support address.
- **Look:** this repo's own tokens, as one readable column (720px at most) sized for a phone first, since readers open the pages from the app. Body text is 15px on a 24px line. Links are `text` with an underline, because `primary` on `page` is about 3:1, under AA for body text. No frame: for design review.
- **`SUPPORT_EMAIL`** (`support@nouvrix.com`, the parent company's inbox, since 2026-10-01) lives in the same file. `contact-support`'s `SUPPORT_EMAIL_TO` holds the same address: change both together. The mobile app shows no address since 2026-10-01.
- **The subscription is "Talebrim Unlimited"**, not "Ad-Free", since 2026-10-01 (the mobile app's AGENTS.md, Decisions — 2026-10-01, "The paywall for a first visit"). The Terms, Help and deletion pages name it. The mobile app's `constants/plan.ts` holds the name: change both together.
- **The operator is Nouvrix LLC**, registered in North Carolina, United States (the owner, 2026-10-02). `OPERATOR` in `public-pages.ts` holds the name.
  - Privacy opens with "Who we are", which names it as responsible for the data. Its Contact section names it too.
  - The Terms are "an agreement between you and" it, and the stories belong to it "or to their authors and licensors". A "Governing law" section names North Carolina's law, without its conflict-of-law rules, and keeps the non-waivable consumer protections of a reader's own country.
  - The deletion page names it, and every page's footer carries `OPERATOR_LINE`.
  - There is no court, venue or arbitration clause: that needs a lawyer.
  - Published 2026-10-02.
- **Keep them true.** Every statement describes what the app does today. When the app changes what it collects or keeps (rewarded ads with AdMob would, and they are version 2: the mobile app's prompt 23, deferred on 2026-10-06), change these pages in the same change and move `updated`.
- **The subscription status, since 2026-10-02** (the mobile app's prompt 22a): Privacy says the status is also kept on our servers (active, end, plan and store) so the chapters it opens can be served, lists it with Supabase, and says deletion removes it and the record at RevenueCat; the deletion page's "What's deleted" adds both. Published the same day with the owner's yes (commit `527930f`, `main` fast-forwarded from `f63d269`); about a minute later both lines were live and all four pages answered 200.
- **Live since 2026-10-01.** Published at the owner's approval, by fast-forwarding `main` to `dev` (`fd615ad`). All four pages answered 200 about 50 seconds after the push, giving `support@nouvrix.com`. The mobile app's Terms and Privacy links (M1, M10, M11) open them. The app's Help no longer opens `/help`: it opens an in-app form that emails support through the `contact-support` function (Data Model Notes). `/help` stays for the website and the store listing.

---

## Image Generation Rules

Do **not** generate, synthesize or substitute cover art, avatars or illustrations. Cover art is uploaded by operators through A3.

Do not describe or imply AI-generated imagery in shipped UI copy.

If the user explicitly enables image generation for a local asset such as an empty-state illustration:

- match the provided reference exactly — do not change style, colors or composition
- keep consistency with the design system above
- place output in `public/images/` with clear naming:

```txt
public/images/
  empty-books.svg
  empty-uploads.svg
  cover-placeholder.png
```

---

## Design Assets

A3 create mode, A4a (Chapter creation), and the Manuscript card have no design frames. Build them by composing existing design-system tokens and card patterns already in the app — never a new colour, type size, radius, spacing value, shadow, component library or icon set. Where a value cannot be derived from an existing card elsewhere in the app or the token table above, report the gap rather than choosing a value.

**Serif font gap (A4).** The Chapter editor's design frame calls for chapter prose in a serif face. The Typography section defines exactly two families — Inter (sans) and JetBrains Mono — with no serif token. Rather than invent an unreviewed third family, the prose area renders in Inter at a larger size (17px) and generous line-height (leading-8) for reading comfort, matching the sans-only rule everywhere else prose appears in this app (the Manuscript/composer script textareas). If a serif face is wanted for real, it needs to be chosen and wired up via `next/font` the same way Inter and JetBrains Mono are — a deliberate type-system addition, not a one-off inline font-family.

---

## Styling Rules

Use Tailwind classes for styling strictly. Do not use inline `style` objects or CSS modules unless the thing cannot be expressed with Tailwind classnames.

Prioritize clean, dense, readable admin UI.

When building from an attached design image:

- match spacing closely
- match typography hierarchy
- match border radius and border widths
- match layout structure
- use consistent reusable styles

Design tokens live in `tailwind.config.ts` as named colors, so classes read `bg-page`, `bg-card`, `border-border`, `text-muted`. **Raw hex appears in exactly one place: the config.**

Prefer reusable class patterns through utilities in `globals.css`. If no utility exists and you see a repeated pattern, create one there following the BEM method.

Avoid large inline styles unless required.

---

## shadcn/ui Rule

Use the shadcn/ui components already installed in this project.

Before implementing a component:

- Check whether the primitive already exists in `components/ui/`
- If it does not, add it with the shadcn CLI rather than hand-rolling it
- Follow the patterns and API of the installed version
- Do not upgrade shadcn/ui or Radix versions unless the user explicitly approves it

shadcn/ui has no prebuilt data-table component. Tables are composed from the `<Table />` primitive plus TanStack Table for sorting, filtering and pagination. Build them that way rather than reaching for an external grid library.

Restyle shadcn primitives through Tailwind classes and the token config. Do not fork a primitive to change its appearance.

---

## Style Exception Rules

Use inline styles or CSS for these components/scenarios instead of Tailwind classes:

| Component / Scenario                                    | Why                                   | Use Instead                             |
| ------------------------------------------------------- | ------------------------------------- | --------------------------------------- |
| **Upload progress bar width**                           | Percentage computed at runtime        | Inline `style={{ width: \`${pct}%\` }}` |
| **Waveform / audio scrub position**                     | Runtime pixel values                  | Inline styles                           |
| **Radix portal positioning**                            | Managed by Radix, not by classes      | Component props                         |
| **CSS custom properties for theme tokens**              | Defined once, consumed by Tailwind    | `globals.css`                           |
| **Dynamic table column widths**                         | Sized from TanStack Table state       | Inline styles from `column.getSize()`   |
| **Third-party widget styling (Uppy dashboard)**         | Library owns its DOM                  | Library theme options or scoped CSS     |
| **Print or export stylesheets**                         | Media queries outside component scope | `globals.css`                           |
| **`dangerouslySetInnerHTML` sanitized chapter preview** | Content-owned markup                  | Scoped CSS in `globals.css`             |

### When to Use Inline Styles

- The value is dynamic or calculated at runtime
- The DOM is owned by a third-party library
- The property is a CSS custom property definition

### Progress Bar Example

```tsx
// ✅ CORRECT — dynamic width inline, everything else in classes
<div className="h-1.5 w-full overflow-hidden rounded-full bg-border">
  <div
    className="h-full rounded-full bg-primary transition-all"
    style={{ width: `${percent}%` }}
  />
</div>

// ❌ INCORRECT — arbitrary value cannot be dynamic at build time
<div className={`h-full bg-primary w-[${percent}%]`} />
```

Otherwise, always stick to Tailwind utilities.

---

## UI Quality Bar

The dashboard should feel:

- dense
- calm
- utilitarian
- fast
- visually close to the provided design references

Avoid consumer polish. This is not a marketing surface.

Use:

- flat white cards on a warm off-white page
- 1dp borders instead of shadows
- labelled status pills
- clear empty states that explain the next action
- inline validation on forms
- generous click targets (≥ 32px)

**Do not add** charts, graphs, sparklines, trend arrows, percentage deltas, bandwidth readouts, session IDs, CDN diagnostics beyond the Settings connection test, or any metric nobody asked for. Earlier design iterations were full of invented telemetry. All of it was deleted deliberately.

Every screen implements loading, empty, error and failure states. A spinner on a blank page is not a loading state — use skeleton rows matching the table structure.

Meet WCAG 2.2 AA contrast: 4.5:1 body, 3:1 large text.

Before calling a screen done, test every table with the longest plausible title and with an empty result set.

---

## Image Rule

Use centralized image imports.

Before using any image asset:

1. Check if `constants/images.ts` exists.
2. If it does not exist, create it.
3. Import and export all app images from `constants/images.ts`.
4. Use images through the centralized object.

**The file holds public paths, not static imports.** An earlier revision of this section showed `import coverPlaceholder from "@/public/images/..."`, which is not what the codebase does and does not work from `public/` in this setup. As implemented:

```ts
export const images = {
  coverPlaceholder: "/images/cover-placeholder.svg",
  logo: "/images/talebrim-logo.png",
};
```

Use images like this:

```tsx
<Image src={images.coverPlaceholder} alt="" width={40} height={60} />
```

Do not import image assets directly inside pages or components unless there is a strong reason.

**Ship a sized asset, not the source file.** The Talebrim mark arrived as a 2795×2552 PNG (~195KB) and is served as a 256px square (~20KB) — crisp at 2× on the 24px the sidebar renders it, rather than sending a 195KB file to draw a 24px square. The favicon is generated **from that same artwork** rather than exported separately, so the tab icon and the sidebar cannot drift apart.

Cover thumbnails come from Supabase Storage / CDN URLs stored in the database. Render them with `next/image`, always with explicit width and height and a 2:3 aspect ratio. Configure the Supabase CDN hostname in `next.config.ts` rather than disabling optimization.

---

## data/

Use this for static config and seed manifests.

```txt
data/
  genres.ts
  maturity-levels.ts
  seed-manifest.ts
```

Content must be typed. Never inline catalog data or prose into components.

---

## lib/

Use this for external service helpers and pure functions.

```txt
lib/
  supabase.ts
  supabase-admin.ts
  clerk.ts
  upload.ts
  audio-duration.ts
  format.ts
  cn.ts
```

No React, no hooks, no JSX in `lib/`.

`supabase-admin.ts` uses the service-role key and must be imported **only** from Server Components, Server Actions or Route Handlers. Never from a Client Component.

Never expose secret keys to the browser.

---

## State Management Rules

Server data is fetched in Server Components where possible, and mutated through Server Actions.

For client-side interactivity:

- form state via `react-hook-form` with the shadcn form primitives
- table state (sorting, filtering, pagination) via TanStack Table's own state
- upload queue state via local component state or a small context — uploads are ephemeral and do not belong in a global store

Do not introduce a global client store for data the server already owns. Revalidate instead.

After any mutation, call `revalidatePath` so lists and counts reflect reality. Stale counts are the fastest way to lose an operator's trust in this tool.

---

## TypeScript Rules

Use TypeScript strictly.

Avoid `any`. No non-null `!` on genuinely nullable values. No `@ts-ignore` without a one-line justification.

Derive row types from the generated `types/database.ts` rather than redeclaring shapes. **Never hand-edit that file.**

Prefer discriminated unions over optional-field soup for asset and upload states (`missing | uploading | processing | ready | failed`).

Validate all form input and all Server Action arguments with a schema. Never trust a client payload.

Keep types simple and readable.

---

## Feature Implementation Rules

When the user asks to build a feature:

1. Read this file first.
2. Identify files to change.
3. Keep changes focused.
4. Do not rewrite unrelated code.
5. Follow existing patterns.
6. Ensure the feature works end-to-end against real Supabase data and real Storage.
7. Fix errors before finishing.

---

## Supabase Rules

### Client creation

Create the client with an `accessToken` callback that returns the Clerk session token:

```ts
// lib/supabase.ts
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/types/database";

export function createSupabaseClient(
  getToken: () => Promise<string | null>,
): SupabaseClient<Database> {
  return createClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    { accessToken: async () => (await getToken()) ?? null },
  );
}
```

Get `getToken` from `auth()` in Server Components and Server Actions, or from `useAuth()` in Client Components.

### Deprecated pattern — do not use

```ts
// ❌ DEPRECATED — do not reintroduce
createClient(URL, ANON_KEY, {
  global: { headers: { Authorization: `Bearer ${clerkToken}` } },
});
```

Supabase documents the former Clerk Integration (project JWT secret + Clerk JWT templates) as **deprecated as of 1 April 2025**, because sharing the project JWT secret with a third party is a poor security practice, rotating that secret causes significant downtime, and minting a separate JWT adds latency versus using Clerk session tokens directly. Projects on the deprecated integration are excluded from Third-Party MAU charges only until at least 1 January 2026.

The architecture handover document for this project contains the deprecated snippet. It is superseded by this section.

### Setup

Configure the Clerk instance for Supabase compatibility, then register Clerk under **Supabase Dashboard → Authentication → Third-Party Auth**. Clerk session tokens must carry a `role` claim valued `authenticated` for signed-in users. For local development or self-hosting, add the Clerk third-party config to `supabase/config.toml`.

### RLS

Identify the caller with `auth.jwt() ->> 'sub'` (the Clerk user ID, stored as `text`, never `uuid`). Roles come from Clerk `publicMetadata` via session-token claims.

**RLS is the enforcement boundary.** Next.js middleware and client-side role checks are UX, not security. Every admin-writable table needs a policy. Do not rely on the dashboard being behind a login — assume an attacker has a valid reader token and is calling the API directly.

Storage buckets get policies too: `covers/` public read, `audio/` read gated by entitlement, `scripts/` admin-only.

---

## Clerk Rules

Use Clerk for authentication. Do not build custom auth.

- Publishable key only in the browser. Secret keys stay server-side.
- Admin role lives in Clerk `publicMetadata` and is enforced in RLS **and** in route protection.
- Protect the entire `(dashboard)` route group. An authenticated reader must not reach any admin page.
- Token retrieval always goes through Clerk's `getToken`. Never cache a token in a module-level variable.

> **Setting auth up, onboarding an operator, or debugging it? Read `docs/AUTH-SETUP.md` first.** It holds the four required setup steps (including the session-token claim, without which every user is locked out), and a troubleshooting playbook covering the failures actually hit building this: clock skew misreported by Clerk as a key mismatch, the Cloudflare block from using a LAN IP instead of `localhost`, redirects escaping to `accounts.dev`, and the initials-instead-of-photo avatar. This section stays the source of truth for the *design*; that file covers *operating* it.

### As implemented (prompt 11)

**Two independent layers, deliberately.** `src/proxy.ts` runs `clerkMiddleware()` with `createRouteMatcher(["/sign-in(.*)"])` and calls `auth.protect()` on everything else — that handles the *unauthenticated* redirect only. Authorisation is a separate server-side check: `(dashboard)/layout.tsx` awaits `requireAdmin()` from `lib/auth.ts`. Removing the proxy file must still leave a non-admin blocked by the layout; that is the test prompt 11 specifies, and it is the reason the check is not folded into the proxy. Next's own proxy docs agree: proxy "should not be used as a full session management or authorization solution."

**`proxy.ts`, not `middleware.ts`.** Next 16 renamed the file convention (`node_modules/next/dist/docs/01-app/01-getting-started/16-proxy.md`); functionality is unchanged and `next build` reports it as `ƒ Proxy (Middleware)`. Clerk's `clerkMiddleware()` helper keeps its own name — only the file moved.

**Roles read from the session token, not the Clerk API.** `lib/auth.ts` exposes `isAdmin()` and `requireAdmin()`, both reading `sessionClaims.metadata.role`, typed via the `CustomJwtSessionClaims` declaration in `types/globals.d.ts`. This requires a session-token claim configured in the Clerk Dashboard (Sessions → Customize session token → `{"metadata": "{{user.public_metadata}}"}`). Without that claim the role is always undefined and **every** admin is locked out — that is the first thing to check if auth appears broken. Never mirror roles into Postgres; RLS reads them from the JWT.

**`requireAdmin()` is the guard every future Server Action calls first.** It returns the Clerk user id, redirects to `/sign-in` when there is no session, and to `/not-authorised` when the session lacks the admin role.

**Surfaces added:** `/sign-in/[[...sign-in]]` (prebuilt `<SignIn />`, **no general sign-up route** — operators are provisioned in the Clerk Dashboard or by invitation; see the ticket-gated exception below), `/not-authorised` (heading, one muted line, `Sign out`), and `/account/[[...rest]]` (Clerk's `<UserProfile />`, where `Change password` on the Settings Account card now links). The last three sit outside the `(dashboard)` group so they render without the sidebar shell and without tripping the admin gate. The sidebar gained a footer (`components/shell/sidebar-user.tsx`, `<UserButton />` plus the operator's name, `mt-auto` so it sits flush at the bottom); the three nav items above it are unchanged.

**Every dashboard route is now dynamic** (`ƒ` in the build output) rather than statically prerendered, because the layout calls `auth()`. That is expected and correct for an authenticated admin tool.

**One ticket-gated sign-up surface exists, added 2026-09-18 with the Team card.** `/accept-invitation/[[...accept-invitation]]` renders `<SignUp>`, and `proxy.ts` treats it as public alongside `/sign-in`. This narrows the "no sign-up route" rule rather than reversing it: Clerk only completes the flow when the request carries a valid `__clerk_ticket` from an invitation an admin actually sent, so it cannot be used to self-provision. Without it an invitation is undeliverable in practice — two failures proved it, both seen in the browser:

1. **`redirectUrl` must be ABSOLUTE.** It was passing `NEXT_PUBLIC_CLERK_SIGN_IN_URL`, the bare path `/sign-in`, which Clerk resolved against its own `*.accounts.dev` domain — so Accept landed on a 404 on Clerk's host, not this app. `NEXT_PUBLIC_APP_URL` was added for this; **a deployed environment must set it** or every invitation points at localhost.
2. **The target must be the sign-UP surface.** The email's Accept button carries `__clerk_status=sign_up` because the invitee has no account yet, so `<SignIn>` cannot complete it. Fixing only the origin would have moved the same dead end onto this app's domain.

**Clerk styling** goes through the appearance API in `lib/clerk-appearance.ts`, applied at `<ClerkProvider>` and per-component. It restates the design tokens as raw CSS values — the one sanctioned exception to "raw hex lives only in tailwind.config.ts", since Clerk's appearance API sits outside Tailwind and takes CSS values directly.

---

## Project Rules

**A file upload requires a saved parent row.** Every storage path embeds the owning row id — `covers/<bookId>/<uuid>.jpg`, `scripts/<bookId>/<chapterId>/<uuid>.docx`, `audio/<bookId>/<chapterId>/<uuid>.m4a` — and Supabase mints a signed upload URL for that exact path, file name included. An unsaved book and an unsaved chapter therefore cannot receive files. Forbidden workarounds: temp or placeholder paths, a staging bucket, client-side file buffers held across a navigation, deferred upload queues, optimistic row ids. Instead surface the constraint in the UI using the locked-card pattern (see A3).

**Single upload surface per asset.** Do not build in-row uploading in a table as a second path alongside the editor upload — for example the Chapters table's "+ Upload text" / "+ Upload audio" affordances should navigate to the chapter editor rather than opening a picker inline. Two upload surfaces per asset means two progress implementations, two failure surfaces, and two places for TUS conflict handling to drift.

> **Current deviation, explicit and temporary.** There is no chapter editor page to navigate to yet (`/books/<id>/chapters/<n>` is an unbuilt placeholder — see A4). The Chapters table's row previously navigated there on any click, including clicks inside its own `⋯` menu (a React-portal event-bubbling bug — a `DropdownMenuItem` click was reaching the row's `onClick` because Radix portals preserve React's synthetic-event tree, not the DOM tree, so `stopPropagation` has to be called inside the portalled content too, not just on the trigger), which produced a real 404. Rather than leave "+ Upload text" / "+ Upload audio" disabled indefinitely, they now open a local file picker directly in the row (`UploadTextButton`/`UploadAudioButton` in `chapters-table.tsx`) and read the file client-side — same extraction path as the Manuscript card and composer (`file.text()`/`extractDocxText` for scripts, `Audio.onloadedmetadata` for narration). This is a second upload surface, in violation of the rule above, kept deliberately narrow (client-side read only, no real upload) until a real chapter editor exists to become the single surface. Remove `UploadTextButton`/`UploadAudioButton` from the table once that page is built, rather than keeping both.

**Single chapter-creation surface.** The Chapter composer embedded in A3 is the only place a chapter is created. Do not add a second one — the former dedicated route (A4a) is superseded and unlinked, not a parallel path.

---

## Upload Rules

### Audio — resumable, not standard

Chapter narration runs 20–100MB per file, far above the ~6MB threshold at which Supabase recommends standard uploads. Therefore:

- Upload with the **TUS resumable protocol** via `tus-js-client` or Uppy, directly from the browser to Supabase Storage. Never proxy a 100MB file through a Next.js route handler.
- Authorize with `createSignedUploadUrl` and pass the returned token in the `x-signature` header of the resumable upload.
- A resumable upload URL is valid for up to **24 hours**. Expect clients to request a new one after expiry; TUS clients typically do this automatically.
- Only one client may write to a given upload URL at a time. Competing clients receive `409 Conflict`. Two clients uploading to the same path via different URLs also produce `409` for the loser. Surface this as a clear, specific error with a retry action — not a generic failure.
- **Do not use `x-upsert` to replace audio.** Supabase advises against overwriting because CDN propagation lag serves stale content. Replacing a narration writes a **new immutable path** and updates the row to point at it.
- Show real per-file progress with percent and bytes, plus distinct processing, complete and failed-with-retry states.

### Narration format

Decided by the owner on 2026-09-25, during the mobile app's downloads review.

**Narration is AAC in `.m4a`, mono, 64 kbps, with the moov atom first ("fast start").** That is about 0.5 MB a minute. WAV runs about 2.8 MB a minute, so a 10-minute chapter shrinks from about 28 MB to about 5 MB. Use 96 kbps when a chapter carries music or effects. The mobile app plays `.m4a` natively on Android and iOS.

Why it matters beyond storage:
- **Start delay.** The mobile player buffers about 2.5 seconds of audio before it starts, so on a slow network a WAV file's size, not the code, sets most of the delay.
- **Egress.** Every play and every download moves the whole file.
- **Offline downloads.** A 40-chapter book is about 1.7 GB as WAV and under 300 MB as AAC.

**Convert before upload.** The dashboard does not transcode: uploads go straight from the browser to Storage over TUS (see above). With ffmpeg:

```bash
ffmpeg -i chapter.wav -ac 1 -ar 44100 -c:a aac -b:a 64k -movflags +faststart chapter.m4a
```

`-movflags +faststart` is the part most converters leave out, and without it the player may have to fetch the end of the file before it can start.

**Settings accept `.m4a` and `.mp3` only.** Keep `.wav` out of the accepted audio formats. MP3 at 64–96 kbps mono is an acceptable fallback. Do not list `.aac`: `createAudioUploadUrl`'s `MIME_BY_EXTENSION` has no mapping for it, and the `audio` bucket's `allowed_mime_types` has no `audio/aac`. A listed `.aac` therefore fails with "configured in Settings but not supported for upload yet". The live list held both `.wav` and `.aac` on 2026-09-25, and the owner removes them in Settings. The bucket still allows `audio/wav`; removing it would take a migration, which is not planned.

**Live on 2026-09-25:** 8 narrated chapters. 6 were already `.m4a`, at about 190 kbps; they are short and stay as they are. 2 were WAV: Eternal Eclipse ch1 and Man of Ashes 001 ch1. The owner is converting both and replacing them through the chapter editor, which writes a new immutable path and measures the duration again. Readers' audio positions stay valid, because the timing doesn't change.

### Cover images

Standard uploads, direct to storage rather than through a route handler.

**Covers are compressed to WebP in the browser before upload** (`lib/cover-image.ts`, decided 2026-09-25). Every mobile reader downloads the stored file on every cover card, so it is compressed once here rather than on every phone.

- WebP at quality 0.85, at the same resolution. Only a source larger than 1200×1800 is scaled down: the mobile app's widest cover, the Discover hero, is about 1080px wide on a 3x phone.
- Measured 2026-09-25 in Chrome on the three live covers, 848×1264 PNGs: 1.58–1.72 MB each became 130–163 KB, with no visible difference, title lettering included.
- The original is uploaded instead when the browser can't encode WebP (Safari hands back a PNG), when the WebP is no smaller and no resize was needed, or when the image can't be decoded.
- A chosen file may be up to 20 MB. The 2 MB limit, the bucket's, applies to the file uploaded.
- The card shows "Compressing…" meanwhile. The preview, file name and size it shows are the uploaded file's.
- **Every cover upload sends `Cache-Control: max-age=31536000`** (`COVER_CACHE_CONTROL`), and Storage serves it back. A cover path is never reused, so a year is safe. Without the header Storage stores `no-cache`: Supabase's CDN missed on every request, and a browser re-checked each cover on every view. Storage's CORS allows the header.
- Supabase's on-the-fly image transformations (`/storage/v1/render/image/`) would resize per screen, but they are a paid-plan feature and answer `403 FeatureNotEnabled` on this project.
- **The three live covers were replaced on 2026-09-25**, with the owner's approval, by a one-off script using the service-role key. It was not added to the repo. Each became a WebP at quality 85 and the same 848×1264, 1.58–1.72 MB → 123–150 KB, uploaded with the one-year header to a new path. The script checked each new file loaded before pointing the book at it, logged "`<title>` — cover updated", and deleted the old PNG. Afterwards the CDN answered HIT for all three.

### Posters

Cover images' rules and code path, for the public `posters` bucket (D11, `components/series/poster-card.tsx`), with these differences:

- **WebP only.** The bucket takes nothing else, so `prepareCover(file, { webpOnly: true })` keeps the WebP even when it is larger than the original. An image that can't be read, or a browser that can't encode WebP (Safari), is refused in words before any upload.
- **2:3.** An image more than 2% off gets a note, never a refusal. The stored size in pixels is all the row keeps, so the card shows no file name or bytes.
- **A new `<seriesId>/<uuid>.webp` path every time,** never reused or upserted. The row is pointed at the new object first; then the old one is deleted, its path read on the server and never taken from the browser. Deleting a series deletes its poster.
- **Retry sends the same prepared file again;** "Choose another file" is the other way out.

### Scripts

`.txt`, `.docx` and `.md`. **PDF is not an accepted script format anywhere in this app** — not the Chapter editor, not the Manuscript card, not bulk import. PDF encodes fixed page layout rather than document structure, so extraction bleeds headers, footers, page numbers and column breaks into the prose and corrupts hyphenated line breaks. The mobile reader reflows text at three type sizes and stores a character offset for parity; corrupted extraction silently corrupts every bookmark in the chapter. Do not widen the accepted-formats list to include it.

Parse server-side, store the extracted text on the chapter row, and keep the original file in `scripts/` for reference. All three hold as of prompt 17:

- **Extraction is server-side**, in `extractAndSetChapterScript` (`app/actions/scripts.ts`). The browser uploads the file to `scripts/` and never parses it; the action downloads from the bucket, extracts, normalises, persists and revalidates. `src/lib/docx.ts` keeps both entry points — the server one for that action, the browser one for the Manuscript card and the create-mode composer, which still split text client-side before any row exists to attach it to.
- **The extracted text IS persisted**, in `script_text`. (An earlier revision of this note said the text "lives only in client state" — that stopped being true at prompt 14.)
- **The original file IS kept**, at `scripts/<bookId>/<chapterId>/<uuid>.<ext>`, with `script_path` populated. A `.docx` whose extraction went badly can now be re-parsed from the source.

**Server-side extraction is a boundary, not a preference.** Parsing in the browser means the rules — normalisation, the empty-file rejection, the format allowlist — are enforced by whichever client happens to run, and a second client (bulk import, a future API) re-implements them or skips them. Doing it in the action makes them structural.

**A rejected extraction deletes its own upload.** If the file yields no readable text the action removes the object it just downloaded before returning the error, so a refusal never leaves an orphan behind a row that does not reference it.

### Script formatting and the preview pane

The Chapter editor's toolbar emits exactly three marks — `**bold**`, `_italic_`, `## heading` — parsed and rendered by `lib/script-markup.ts`.

**`script_text` stays plain Markdown. Do not change what is stored.** The mobile reader consumes that column directly (see the RLS migration's comment on `chapters_select`). A true WYSIWYG editor storing HTML or editor-specific JSON would break the reader silently, from a codebase that cannot see or test it. That constraint is why the formatting is shown in a **rendered preview beside** the textarea rather than by replacing the editing surface — a `<textarea>` renders plain text and nothing else, so no amount of styling makes `**bold**` appear bold inside one.

**The renderer is hand-rolled, and deliberately so.** Three marks did not justify a Markdown dependency, which would also bring syntax the reader may not support. It parses to data (`ScriptBlock[]`), and the preview renders **React elements, never `dangerouslySetInnerHTML`** — this prose arrives from uploaded DOCX files and pasted clipboard content, so it is untrusted input on a page carrying an admin session.

**Toolbar buttons toggle, and reflect the selection.** `hasMark` drives an active state; a second click unwraps. Before this, clicking Bold on bold text produced `****text****`. Both selection shapes are handled — text inside the markers and text including them.

**A regex parser with offset arithmetic typechecks cleanly while being wrong.** This one was verified against 19 cases (nested `**bold _both_**`, unmatched `**` left literal, both toggle-off shapes, heading on a middle line, round-trips) before being trusted. Do the same to anything that touches those offsets.

**Normalisation is a pure function, and only removes what is unambiguously noise.** `lib/script-normalise.ts` runs on every server-side extraction: CRLF → LF, trailing whitespace trimmed, runs of three or more blank lines collapsed to one, and a redundant leading heading stripped. Everything else is left exactly as authored — `**bold**`, `_italic_`, `## `, smart quotes, em dashes and internal blank lines all survive, because the toolbar's three marks and the reader both depend on them.

**The heading strip is deliberately conservative.** It removes a first line only when that line is *nothing but* the chapter's own identity (`Chapter 7`, the chapter title, or both) — never a line that merely begins with it. A `.docx` whose first line is the chapter title repeated is the common case; a chapter that opens with a sentence starting on the title's words is not noise, and guessing wrong deletes authored prose with nothing to recover it from.

**`hasReadableText()` gates persistence.** A file that extracts to whitespace only is rejected rather than written, so a corrupt or empty upload cannot replace a chapter's text with nothing. Verified with 22 probe cases before being wired — the same discipline the markup parser's 19 cases exist for, and for the same reason: offset and whitespace logic typechecks cleanly while being wrong.

**The clipboard button copies; it must never write into the document.** It previously read the *system* clipboard and replaced the selection with it — with an empty clipboard that destroyed the operator's highlighted text, and the `focus()` afterwards scrolled the page. It calls `writeText(selection)` now, mutates nothing, and moves no focus.

### Audio duration

Detect duration client-side after upload and persist it with the chapter.

`<audio>` `loadedmetadata` can report `Infinity` or `NaN` for some encodings. The UI must **still show a success state** and must **always** expose the `Edit duration` manual override. Never block publishing on automatic detection, and never show a failed upload because duration detection failed.

### Cost

Supabase bills roughly $0.09/GB uncached egress against $0.03/GB cached, with 250GB cached included on Pro. Audio streaming economics depend on Smart CDN hit rate. Keep audio paths immutable and long-cached, and never append cache-busting query strings to media URLs.

---

## Performance Rules

### Measure before diagnosing

Timings in the dev log are the starting point, not the answer. `POST /books/… 200 in 4.5s` with `updateBook … in 1300ms` means **3.2s of that response was not your action** — find where it went before changing the action.

Measure the database floor directly before blaming code. A trivial `select id limit 1` against this project takes **~450ms** from the developer's machine (`us-east-1`, `t3.nano`). That number is the floor under every query, so a 1300ms action doing three serial round trips is *already near optimal* and restructuring it wins nothing.

Two measurements that redirected the whole performance pass, and why:

- **Parallel vs serial barely differed** (1355ms vs 1620ms for 3 queries). If latency were pure network distance, 3 parallel queries would cost about the same as 1. They didn't, which means queries **queue on the instance**, not on the wire. Parallelising helps far less than intuition suggests on a small instance.
- **A `HEAD` request (near-zero server work) took 1244ms — longer than a real `select *` at 472ms.** Connection setup, not query work, dominates. That is the signature of an undersized instance, not a distant one.

The conclusion to carry: on `t3.nano`, **instance size outranks every code-level fix**. Say so plainly rather than shipping refactors that cannot deliver what the numbers allow.

### Show progress by counting real work, never by estimating

Creating a story runs `createBook`, then a cover upload, then one `createChapter` per manuscript chapter, then the composer's chapter — sequential by necessity, since chapter numbers race for the `(book_id, number)` unique constraint otherwise. On this database that is ~11 round trips at roughly a second each behind a single unchanging `Saving…`.

`CreateBookDialog` now shows a step-counted bar. The rule that makes it honest: **the denominator is collected before any work starts** — each card exposes `pendingSteps()` alongside `flush()` — and the numerator only moves when a round trip has actually returned. `4 of 12` is a report, not a prediction.

**`pendingSteps()` must use the same test its own `flush()` uses.** The composer checks `title.trim()` in both; the manuscript card counts `sections.length` in both. Otherwise the bar promises work that never happens.

Steps report **even on failure** — a bar frozen mid-way is indistinguishable from one that hung, which is the problem it exists to solve. And it holds at 100% with a final label rather than vanishing, because `router.push` takes a moment and a bar that disappears at 99% reads as a crash.

No smooth animated percentage: between real milestones that motion is invented, and observed steps vary from ~1s to ~2.4s, so it would stall and jump.

### Never pay for the same data twice

**A Server Action's response already carries the refreshed RSC payload for any route it revalidated.** Calling `router.refresh()` after an action that called `revalidatePath` fires a **second full round trip** for data already in flight. On this database that cost ~3s per save.

Rule: if the action calls `revalidatePath` for the route the component is on, the component must **not** call `router.refresh()`. Removed from the Book editor save, the Chapter editor save, and the cover upload for exactly this reason.

The exception is a callback fired from a *child* component about data owned by the *parent* route — verify the revalidation actually reaches the parent before removing it. Staleness there is silent and has no error to trace it back to, which is far worse than one extra request. `onImport` / `onCreate` / `onChanged` in `book-editor.tsx` were left alone on that basis; they fire on rare operations, not on every save.

### Revalidate only what is on screen

`revalidatePath("/")` invalidates the **dashboard**, which runs five queries (3 counts + the attention view + activity). Book and chapter mutations were calling it on every write, rebuilding the dashboard before the response could return — while the operator was looking at a book.

Rule: revalidate the routes the mutation actually affects and that the operator can see. The dashboard revalidates on its own navigation.

### One client per request

`serverSupabase()` is wrapped in React's `cache()`. Without it, every call built a fresh client — a single render made several, each opening a connection and registering stream listeners, which produced the recurring `MaxListenersExceededWarning: 11 drain listeners added to [Gzip]`. Deduping is per-request, so a client is never shared between users and the auth boundary is unchanged.

### Don't ship columns the page never renders

`getBooks` deliberately omits `script_text` and documents why. The same discipline applies per-route: `/books/[bookId]` renders only `script.state` and `script.wordCount`, never `script.text`, yet `getChapters` selected `*` — shipping every chapter's full prose to a page that displays word counts.

Fixed by the `chapters_list` view (migration `20260917000003`), which omits `script_text` and counts words in Postgres. Measured on two real 10-chapter books:

| | bytes | time |
|---|---|---|
| `chapters` `select *` | 1,044,123 | 1510ms / 1222ms |
| `chapters_list` | 10,223 | 538ms / 533ms |

**99% less transferred.** The win is in transfer, not database work — Postgres still reads `script_text` to count words. That is the right trade when the wire is the bottleneck, and it is why the fix is a view rather than a stored column.

**Not a stored aggregate.** The schema forbids a `word_count` column, because a persisted rollup drifts from its source. A view recomputes per read and cannot drift. The prohibition is on *storing* the aggregate, not deriving it in SQL. The view's expression mirrors `countWords()` exactly and was verified against live data (20 chapters, 0 mismatches) plus round-tripped edge cases (empty string, whitespace-only, tabs/newlines, repeated spaces) — if one changes, change both.

**`ChapterListItem` is a separate type, not `Chapter` with an optional field.** An optional `text` would let a list row flow into the chapter editor and silently render an empty textarea. These shapes are not interchangeable and the compiler should enforce that.

**Verify the column is unused before dropping it.** "It's slow to fetch" and "it isn't needed" are different claims and were conflated once during this pass; `toChapter` builds `script.text` from that column, so removing it naively blanks every word count.

---

## Data Model Notes

`books` carries a `default_chapter_access` column (`chapter_access` enum, `not null default 'locked'`), **migrated in prompt 13** (`20260917000001`) — an earlier revision of this note called it "planned but not yet migrated", which stopped being true then. Every chapter created inside a book — manually, by manuscript split, or by bulk import — inherits this value unless `app_settings.free_chapters_at_start` places the chapter inside the free run at the start of the book.

That rule is implemented in two places and they must not drift: `createChapter` (`app/actions/chapters.ts`) resolves explicit access → book default → `app_settings`, and `createImportTarget` (`app/actions/bulk-import.ts`) resolves `number <= freeChaptersAtStart ? "free" : <book default>`. Bulk import resolves the free run itself because it inserts rows directly rather than calling `createChapter` — it needs the chapter id back to mint an upload path against. If either rule changes, change both.

**`books` and `chapters` carry broadcast triggers** (`20260923000002`, applied 2026-09-23 for the mobile app's live updates). After every insert, update or delete touching a published book, `broadcast_catalog_change()` sends the changed ids on the private Realtime topic `catalog`. The function swallows its own errors, so it can never fail a save here. Don't drop or rewrite the triggers without updating the mobile app. They are statement-level on purpose: one message per statement, however many rows it touches.

**Three per-reader tables belong to the mobile app** (`20260923121634` `reading_positions`, `20260923121638` `unlocks`, `20260923121642` `library_items`, applied 2026-09-23). The files live here because this repo holds the database's only migration history. The dashboard does not read them, and they must not be dropped or altered from this side. What they mean for this app:

- **Deleting a book or chapter still works.** Every foreign key into `books` and `chapters` is `on delete cascade` and indexed, so the delete removes readers' positions, unlocks and list entries instead of failing on them.
- **An admin sees none of these rows.** Their policies scope every row to `auth.jwt() ->> 'sub'`, with no `is_admin()` branch. Inspecting a reader's library needs a deliberate new policy or a server-side function, not a change to these.
- **`unlocks` is server-written only.** Readers can select their own rows and nothing more. A subscription never writes here, and in version 1 nothing does: the free `wait` unlock (`claim_wait_unlock()`, `20261003120000`) was built and taken out again on 2026-10-06 (below). A later grant comes from a server function, after an ad or a purchase is verified or under a rule the function enforces itself, never from the app.
- **Verify after any change to them** with `npx supabase db query --linked -f supabase/verify/reader_tables_rls.sql`. It runs 40 impersonation checks (two readers, `anon`, an admin) and rolls back everything it seeds.
- Supabase's advisor flags their nine policies with `auth_rls_initplan`. That is a false positive of the lint's text match: `EXPLAIN` shows the claim read once per query as an InitPlan. Leave them as they are.

The mobile repo's `AGENTS.md` (Data Contract) holds the full contract.

**New-chapter alerts belong to the mobile app too** (`20260928120000`, applied 2026-09-28, the mobile app's prompt 23a). Additive: nothing was added to `books`, `chapters`, `app_settings` or `activity_log`, and there is **no trigger on `chapters`** — publishing a chapter here never waits on, or fails because of, an alert.

- **`push_tokens`**: the phones readers asked to alert, one account per phone. Readers select their own rows and write only through `set_push_token(token, enabled, platform)`, a `security definer` function (the platform, `android` or `ios`, defaults to `android` and is recorded since `20261006190000`).
- **`chapter_alerts`, `book_alerts`, `push_tickets`**: the job's own state. Server only (RLS on, no policy, no grants to `anon` or `authenticated`). Every foreign key into `books` and `chapters` is `on delete cascade` and indexed, so deleting a book or chapter still works.
- **The job** is this project's first Edge Function, `supabase/functions/notify-new-chapters`. `pg_cron` calls it every minute through `pg_net` (migration `20260928130000`, every 5 minutes until `20260930130000`); both extensions were enabled by `20260928120000`. It finds chapters newly readable in published books and announces them at once to the readers with the book on My List, through Expo's push API, then marks them sent. Chapters found in the same run (a bulk import) share one alert. Since `20260930130000` (the owner, 2026-09-30) there is no quiet wait and no 24-hour cap: the admin decides the pace by when chapters are published, and a reader hears within about a minute. `book_alerts` still records each book's last alert, used for nothing else. Its three SQL steps (`notify_find_new_chapters()`, `notify_due_books()`, `notify_mark_sent()`) run as `service_role` only.
- **Publishing a book that was a draft** announces its readable chapters to anyone who already has it on My List, in one alert. A book on no one's list is marked sent with nothing sent.
- **Secrets, all outside the repo:** `NOTIFY_CRON_SECRET` in the function's secrets and the same value in Vault as `notify_new_chapters_secret` (the schedule sends it as `x-notify-secret`; any other caller gets 403), and `EXPO_ACCESS_TOKEN` (Expo's enhanced push security). The function uses its own project's secret key from `SUPABASE_SECRET_KEYS`. To rotate the shared secret, set both copies; no migration.
- **Deploy** with `npx supabase functions deploy notify-new-chapters --no-verify-jwt --use-api --project-ref fwjrdzzdtshbqrfkgivd`. `verify_jwt` is off (also in `supabase/config.toml`) because the caller is `pg_cron`, not a user: Supabase's docs for the `sb_` keys have such a function check its own credential. Its logs are in the Supabase dashboard → Edge Functions → `notify-new-chapters`; `net._http_response` holds each scheduled call's answer.
- **`supabase/functions/` is Deno, not Next.js:** `tsconfig.json` excludes it and `eslint.config.mjs` ignores it, so the three gates don't type-check Deno imports.
- **Verify after any change to them** with `npx supabase db query --linked -f supabase/verify/new_chapter_alerts_rls.sql`: 67 checks since 2026-10-06 (53 from 2026-09-30, and 14 for the platform label), covering readers, `anon`, an admin and `service_role`, and the job's due and mark-sent logic, all rolled back.
- **Live since 2026-09-28.** Both migrations are applied, and the schedule's first run (17:50 UTC) answered 200. The 25 chapters already readable then were backfilled as sent, so nothing old was announced. After the change, the 57 checks and `reader_tables_rls.sql` (47) all passed, as did this repo's `typecheck`, `lint` (0 errors, its 4 existing React Hook Form warnings) and `build`. Regenerated `src/types/database.ts` gained 171 lines and lost none.
- **Checking it:** `select * from cron.job_run_details order by start_time desc limit 5` lists the runs. `select id, status_code, content from net._http_response order by id desc limit 5` shows each run's answer, a JSON count (`found`, `books_due`, `books_sent`, `books_without_readers`, `books_failed`, `messages`, `tokens_removed`, `receipts_checked`). A 403 there means the Vault copy of the secret and the function's no longer match; a 500 "Not configured" means `EXPO_ACCESS_TOKEN` is missing.
- **`EXPO_ACCESS_TOKEN` is a robot user's token** on the Expo account `ayoko123` (`supabase-push`, Developer role), with enhanced push security on, so Expo refuses a push without it. Expo doesn't document which role may send: if the function's log shows messages refused for permissions, put a token with a higher role in the same secret. No code changes.
- **To stop the alerts** without touching anything else: `select cron.unschedule('notify-new-chapters');`. The tables stay, and a later `cron.schedule` (as in `20260928130000`) resumes; chapters published meanwhile go out in the next alert.
- **The channel is `chapter-alerts` since 2026-09-30.** The owner's alert for Whispers chapter 8 was delivered 39 seconds after the chapter was added, but went silently into the phone's notification shade: the app's first channel, `new-chapters`, had default importance, which never pops up. The app now makes `chapter-alerts` at high importance and deletes the old one, and the function's `CHANNEL_ID` matches (redeployed the same day). Change both together: a message for a channel the phone lacks falls back to Firebase's default channel.
- **The first real alert, and two fixes (2026-09-30).** The owner added chapters to Whispers In the Mist with it on their My List; the job found them (13:55 and 14:00 UTC), sent one message at 14:10, and Expo accepted it (an `ok` ticket, which also proves the robot token may send). The receipt, checked at 14:25, was not `DeviceNotRegistered`, and nothing showed on the phone. What the receipt said is lost: the function dropped every other receipt error without a trace. Fixed and redeployed the same day: every message is sent with `priority: "high"` (Expo's default on Android is FCM normal priority, which an idle phone holds in Doze and an aggressive battery manager, such as the owner's itel, can hold indefinitely), and each run's report now counts ticket and receipt errors by code (`ticket_errors`, `receipt_errors`, visible in `net._http_response`), logging each with its ticket id, never the token. The FCM V1 key on EAS was checked the same day: present for `com.talebrim.app`, project `talebrim-4ba77`, the same project as the app's `google-services.json`. `new_chapter_alerts_rls.sql` no longer depends on live data: it sets aside the test book's real 24-hour cap inside its rolled-back transaction, and checks that the test phone is among the phones named, since real readers are named too (57 of 57).

**The `audio` bucket signs only what a reader may play** (`20260928140000`, applied 2026-09-28, the mobile app's deferred setup step 8). This is the second sanctioned change to an object this dashboard owns, after the broadcast triggers. It rewrites the `using` clause of `audio_read` (with `alter policy`, so there is never a moment without one) and adds one function. The other audio policies, the `covers` and `scripts` policies and every table are unchanged. `20260916000004`'s comment ("Do not assume this bucket enforces a paywall") describes the policy as it was.

- **The rule:** `bucket_id = 'audio' and (is_admin() or can_play_audio(name))`. An admin reads everything, as before, so playback in the Chapter editor (`createAudioPlaybackUrl`) and uploads are unaffected.
- **`can_play_audio(object_name)`** is `security definer`, `stable`, `set search_path = ''`, plpgsql. It returns true only when the object is a chapter's **current** `audio_path` (the chapter id is the path's second segment, looked up by primary key), the book is published, and the chapter is free by its own `access` or has an `unlocks` row for the caller. (Until `20260930120000` it was also free by position, `number <= app_settings.free_chapters_at_start`: see "A chapter's own access decides" below.) Since `20261002120000` it is also true when the caller holds Talebrim Unlimited (`has_active_plan()`, the entitlement mirror below), which makes it the mobile app's whole lock rule. A malformed path returns false, never an error. Executable by `authenticated` only.
- **What it means here:** replacing a chapter's narration writes a new path, and readers can sign only the new one at once; the old object, if kept, is signable by admins only. A chapter moved to a draft book, or locked in its editor (chapter 1 included), stops playing for readers immediately. Changing `free_chapters_at_start` in Settings changes nothing for existing chapters: it only sets the access new chapters are created with.
- **Grants:** this project's default privileges grant `EXECUTE` on a new `public` function to `anon` by name, not only through `PUBLIC`, so `revoke … from public` alone leaves `anon` able to call it. Revoke `from public, anon`, as `set_push_token()` does. The dry run caught exactly this.
- **Verify after any change to it** with `npx supabase db query --linked -f supabase/verify/audio_read_policy.sql`: 20 impersonation checks through `storage.objects` (readers A and B, `anon`, an admin), with one unlock seeded and rolled back. It picks its chapters by kind from the live catalog, and reports "none live" for a kind that doesn't exist (a narrated chapter locked inside the free run, narration in a draft book) rather than skipping silently. Since `20260930120000` it expects that locked-inside-the-free-run chapter to be refused.
- **The mobile app's downloads rely on it** (its prompt 24): a download signs through this policy, so a locked chapter's narration can never be downloaded, and a reader who loses access loses the download at the app's next online check.
- **Proven over HTTP on 2026-09-28**, as § Storage policies' method requires: a non-admin reader (Clerk development instance, `talebrim.reader.b+clerk_test@example.com`) signed Whispers 1 and Eternal Eclipse 1 (free), and each signed URL served bytes (206); Whispers 4 and 5 and Man of Ashes 13 (locked) answered 400 `NoSuchKey`. After an `unlocks` row for Whispers 4 was inserted, that chapter signed and the other two stayed denied; the row was then deleted. `anon` signed nothing, and the admin signed all eight objects. 13 of 13 checks passed before the unlock and 13 of 13 after. The test sessions were revoked. `audio_read_policy.sql` (20), `reader_tables_rls.sql` (47) and `new_chapter_alerts_rls.sql` (57) all pass, as do `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build`. Regenerated `src/types/database.ts` gained one line, `can_play_audio`, and lost none.
- **A chapter's own access decides, never its number** (`20260930120000`, applied 2026-09-30 with the owner's yes, after they locked Whispers In the Mist 2 and 3 in the Chapter editor and found them still open in the mobile app). It drops the position branch from `can_play_audio()`, so `free_chapters_at_start` means what `createChapter` and bulk import already use it for: the access a new chapter is created with. Only the function body changed (same signature, `security definer`, grants `authenticated` only); `audio_read` is untouched. The Settings hint for the field now reads "New chapters up to this number are created free. You can lock any chapter afterwards in its editor.", replacing "Chapters below this number are always free." The mobile app's lock rule changed with it (its AGENTS.md, Decisions — 2026-09-30). Effect on the live catalog: Whispers 2 and 3 and Man of Ashes 001 2 and 3, all `locked` in `chapters`, became locked for readers. Checked: regenerated types unchanged; `audio_read_policy.sql` 20 of 20, with the locked-inside-the-free-run check running live on Whispers 2; `reader_tables_rls.sql` 47 of 47; over HTTP, under a fresh token for reader B, Whispers 1 signed (200) and Whispers 2 was refused (400 `NoSuchKey`), the session then revoked. `new_chapter_alerts_rls.sql` showed 2 failures the same day, from live job data, not from this change (the mobile app's AGENTS.md records the cause).

**`chapters_catalog` carries two sizes for the mobile app's downloads** (`20260928150000`, applied 2026-09-28, the mobile app's prompt 24). The view is the mobile app's own (`20260920000001`); nothing here reads it. It appends `audio_size_bytes` (the size this dashboard records at upload) and `text_bytes` (`octet_length(script_text)`, a number, never the text) at its end, and changes nothing else: no table, no policy, nothing on `books` or `chapters`.

- **What it means here:** the app confirms "12 chapters, 48 MB" before downloading, and checks the phone's free space, from `audio_size_bytes`. Keep recording it on every narration upload, as the upload action does now. A null size makes the app estimate from the duration at 64 kbps, and say "about".
- **`create or replace view` only appends.** A later change to the view must keep every existing column in its place, and restate its options: leaving one out resets it. After this change `pg_class.reloptions` still read `security_invoker=on` and the grants were unchanged. **Since `20261002130000` the options to restate are `security_invoker = off, security_barrier = on`** (locked chapter text, below): turning `security_invoker` back on would hide locked chapters from the app's lists and change `books_catalog`'s counts.
- **Checked on 2026-09-28:** regenerated `src/types/database.ts` gained two lines and lost none, in both repos. `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build` passed, as did `reader_tables_rls.sql` (47), `new_chapter_alerts_rls.sql` (57) and `audio_read_policy.sql` (20).
- **Two narrations are still WAV** on 2026-09-28: Eternal Eclipse 1 (29.4 MB) and Man of Ashes 001 1 (31.1 MB), at 384 kbps. Their `.m4a` conversions (Upload Rules, "Narration format") wait to be uploaded; until then, a reader who downloads either book's first chapter downloads the WAV.

**Readers delete their own accounts through `delete-account`** (`supabase/functions/delete-account`, the mobile app's prompt 25, M11 Profile). Google Play and Apple both require account deletion inside the app. **Deployed 2026-10-01 with the owner's yes, and proven over HTTP the same night** (below). It needed no migration then; since 2026-12-02 it calls `delete_viewer_rows()` (D08's migration).

- **The caller** is the mobile app, with a `POST` and the reader's Clerk session token as the bearer. `verify_jwt` is off (`supabase/config.toml`), because the token is Clerk's, not Supabase's. The function verifies it itself with `jose`, against `{CLERK_ISSUER}/.well-known/jwks.json`: RS256, the issuer, and `exp` and `sub` required, allowing 5 seconds of clock skew as Clerk's SDK does. The account is the token's `sub`, never anything in the body. A missing or bad token gets 401.
- **Admins get 403**, and nothing is deleted. The test is `is_admin()`'s rule: the nested `metadata.role` is `admin`. Admin accounts are deleted from this dashboard.
- **The rows go first.** With the project's secret key, in this order: the `push_tickets` of the account's push tokens, then its `push_tokens`, `reading_positions`, `library_items`, `unlocks` and (since 2026-10-02) `entitlements` rows. Then, since 2026-12-02 (the mobile app's prompt D08), one call to the database's `delete_viewer_rows()`, which deletes the sixteen micro-drama tables' rows in one transaction under the viewer's locks: `watch_progress`, `follows`, `episode_likes`, `viewer_profiles`, `comments` (with the replies under them), `comment_likes`, `comment_reports`, `commenters`, `viewer_blocks` (both ways), `episode_unlocks`, `coin_accounts`, `coin_lots`, `coin_transactions`, `coin_pending_refunds`, `daily_checkins` and `task_claims`. The answer has one count per table. Any failure answers 500 `rows_failed` and leaves the RevenueCat customer, the PostHog person and the Clerk user for a retry. Redeployed on 2026-12-02 with the owner's yes (version 13), and proven over HTTP with two throwaway viewers holding rows in every table: 200 with each count, everyone else's rows unchanged.
- **Then the RevenueCat customer** (added 2026-10-02, the mobile app's prompt 22a): `DELETE https://api.revenuecat.com/v2/projects/{REVENUECAT_PROJECT_ID}/customers/{id}` through `_shared/entitlements.ts`. A 404 counts as done (`revenuecat_customer: "already_gone"`); anything else answers 502 `revenuecat_failed` while the reader can still retry. It doesn't cancel a Google Play subscription: the app warns a renewing subscriber to cancel in Google Play first. Needs `REVENUECAT_SECRET_KEY` and `REVENUECAT_PROJECT_ID`, or every deletion answers `not_configured`, so both were set before the redeploy.
- **Then the PostHog person** (added 2026-10-01, the owner's call): `POST {POSTHOG_HOST}/api/projects/{POSTHOG_PROJECT_ID}/persons/bulk_delete/` with the Clerk id as the one `distinct_ids` entry and `delete_events` and `delete_recordings` true. PostHog answers 202 and deletes the events in the background. It runs before Clerk, so a failure (502 `posthog_failed`) leaves the reader signed in to try again. The app flushes its queued events before the call, and afterwards sends `account_deleted` only under a new anonymous id, so nothing makes the person again. **Deployed 2026-10-01** with `POSTHOG_PERSONAL_API_KEY` (the owner's `talebrim-delete-account` key: `person:write`, project `Talebrim_app` only; it lives in this repo's `.env`), `POSTHOG_HOST` `https://us.posthog.com` and `POSTHOG_PROJECT_ID` `628093`. Without all three the function answers `not_configured`, so they were set before the deploy. **Proven the same day:** a throwaway reader with a real PostHog person (an event sent under its Clerk id) was deleted with 200 `posthog_person: "deleted"`, `clerk_user: "deleted"`; PostHog then had no person for the id, and Clerk answered 404.
- **Then the Clerk user,** through `DELETE https://api.clerk.com/v1/users/{id}`. A 404 counts as done, so a retry after a half-way failure finishes the job. Anything else answers 502. Success answers 200 with the counts.
- **It writes nothing this dashboard owns.** `books`, `chapters`, `app_settings` and `activity_log` are untouched, and so is every admin account.
- **CORS** answers the mobile app's web preview, with supabase-js's own `corsHeaders`. **The log** holds counts and error codes only: never a token, an account id, an email or a name.
- **Secrets, outside the repo:** `CLERK_SECRET_KEY` (the development instance's, which this repo's `.env` holds) and `CLERK_ISSUER` (`https://cheerful-walleye-3066.clerk.accounts.dev`), plus the project's own secret key, which Supabase injects. Since the PostHog step: `POSTHOG_PERSONAL_API_KEY` (a personal API key with person write access, limited to the `Talebrim_app` project), `POSTHOG_HOST` (`https://us.posthog.com`) and `POSTHOG_PROJECT_ID` (`628093`). Without all of them the function answers 500 `not_configured` rather than delete an account but leave its analytics. **The PostHog step is written and type-checked, and not deployed:** the deployed version has no PostHog step until the key exists. **At the production Clerk cutover (Deferred Security Tasks, item 3), change both Clerk secrets together**, or every deletion fails as an unverified token.
- **Deploy** with `npx supabase functions deploy delete-account --no-verify-jwt --use-api --project-ref fwjrdzzdtshbqrfkgivd`. Both secrets were set with `npx supabase secrets set`, the Clerk key read from `.env` without being printed.
- **Proven over HTTP on 2026-10-01**, against the deployed function:
  - A CORS preflight answered 200 and a `GET` 405. No token, a garbage token, and a forged token naming a real reader each answered 401.
  - Two throwaway `+clerk_test` readers, made through Clerk's Backend API, were each seeded with a position, a My List book, an unlock, a push token and a push ticket.
  - The first, with a freshly minted session token, answered 200 with one row from each table and `clerk_user: "deleted"`. Clerk then answered 404 for it, and its rows were gone.
  - The second, with a token left to expire, answered 401 with nothing deleted. Then it was deleted in Clerk first, and a fresh token answered 200 with `clerk_user: "already_gone"`: a retry after a half-way failure finishes the job.
  - An admin (the dashboard's admin account, with the owner's yes; the token was decoded first and carried `metadata.role: admin`) answered 403. The session was revoked, and nothing changed.
  - Every other reader's rows (count and md5 of their ids, per table) were the same before and after.
- **Done 2026-10-02:** it also deletes the reader's RevenueCat customer and `entitlements` row (above). Redeployed with the owner's yes, and proven over HTTP with three throwaway readers: one with a plan row and a RevenueCat customer answered 200 with `entitlements: 1, revenuecat_customer: "deleted"`, and RevenueCat then answered 404 for it; one RevenueCat never saw answered `"already_gone"`; one with a promotional entitlement granted through RevenueCat's API answered `"deleted"`. Readers without a PostHog person still answered `posthog_person: "deleted"`: PostHog's bulk delete accepts an unknown id.
- **Checked 2026-10-01:** `deno check` passes. So do `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build`, since `supabase/functions/` is outside them.

**Readers write to support through `contact-support`** (`supabase/functions/contact-support`, 2026-10-01, the owner's request: the mobile app's M11 Help opens a form). It emails each message to `support@nouvrix.com`, the parent company's inbox (the owner, 2026-10-01; first planned as `support@talebrim.com`), through Resend. **Deployed 2026-10-01.** It needs no migration and stores nothing in the database.

- **The caller** is the mobile app, with a `POST`, the reader's Clerk session token as the bearer (verified as `delete-account` verifies it), and `{ topic, message, context }`. The topic is one of the micro-drama app's `watching`, `coins`, `account` or `other` (D20, 2026-12-05), or the read-and-listen app's `reading`, `downloads` or `subscription`, kept for its older builds, as in the app's `lib/support.ts`: change both together. The message runs from 1 to 4000 characters, and the context strings (app version, platform, OS version, phone model, and since D20 `seriesId` and `episodeNumber`, the episode a "Report a problem" is about; a whole number reads as its digits) are capped at 60 characters each. Anything else gets 400.
- **The reply goes to the account.** The function reads the account's primary email and name from Clerk's Backend API and makes the email the Reply-To. Nothing in the request can set it.
- **5 messages an hour per account**, counted in the account's Clerk private metadata (`support.sent`, only the server sees it). Beyond that: 429 with Retry-After.
- **The email** is built by `email.ts` (`buildEmail()`, pure; the owner asked for a clean, professional one on 2026-10-01). It has HTML in Talebrim's colours (inline styles and tables) with a plain-text twin, and the subject "{Topic} — {start of the message}". The sender is "Talebrim Support". The body has the topic, "New message from {name}" and their email, the message in a card, a "Reply to {name}" button, then App, Device, Episode ("Series {id} · episode 7", when the context names both; D20) and Account. Everything from the reader or the app is escaped. Resend refusing or unreachable answers 502. The log names outcomes and codes only. Redeployed 2026-10-01 with the owner's yes; a throwaway reader's test answered 200. Redeployed as version 11 on 2026-12-05 (D20's Part F, the owner's yes of 2026-12-04) with the new topics and the Episode row; `deno check`, `typecheck`, `lint` and `build` passed first.
- **Settings:** `SUPPORT_EMAIL_TO` (`support@nouvrix.com` since 2026-10-01, confirmed by its stored fingerprint without printing it; `support@talebrim.com` before) and `SUPPORT_EMAIL_FROM` (`Talebrim Support <support@talebrim.com>` since 2026-10-02, when talebrim.com was verified in Resend through Cloudflare's Domain Connect: CNAMEs `send` and `rsend` to Resend's return path, TXT `resend._domainkey`, nothing at the root; before that `Talebrim Support <onboarding@resend.dev>`, and "Talebrim app" until the email was cleaned up on 2026-10-01) are set, as are the two Clerk secrets it shares with `delete-account`. Until a sending domain (talebrim.com or nouvrix.com) is verified in Resend, Resend's own sender delivers only to the address the Resend account signed up with, so the account must sign up as `support@nouvrix.com`. Afterwards `SUPPORT_EMAIL_FROM` moves to an address on the verified domain, with no code change. **`RESEND_API_KEY` is set (2026-10-01):** the owner's Resend account (team "nouvrix", signed up as `support@nouvrix.com`) made a Sending-access key. The key lives in this repo's `.env`, and reached the functions' secrets through a temporary env file, unprinted; its stored fingerprint matches.
- **Proven 2026-10-01:** a CORS preflight answered 200 and a `GET` 405, and no token or a garbage token 401. With a throwaway reader's real token, an unknown topic, an empty message, a 4001-character message and no body each answered 400, and a valid message answered 500 `not_configured`. The reader was then deleted. **With the key, the same day:** a second throwaway reader's message answered 200 `{"sent":true}` (Resend accepted it for `support@nouvrix.com`), and with five sends recorded in its private metadata the next answered 429 `rate_limited`, `retry_after` 3297. That reader was deleted too. The owner confirms the email in the inbox, with Reply-To the test address.

**The server knows who subscribes: the entitlement mirror** (`20261002120000`, applied 2026-10-02 with the owner's yes, the mobile app's prompt 22a). RevenueCat is the truth about Talebrim Unlimited; this is the server's copy, for its own checks. Additive, plus one function body.

- **`public.entitlements`**: one row per reader while RevenueCat says their `ad_free` entitlement is active, keyed `(user_id, entitlement)`, with `expires_at` (null for no end date), `product_id`, `store`, `environment` and `synced_at`. `user_id` must look like a Clerk user id. Server only: RLS on, no policy, no grants to `anon` or `authenticated`.
- **`public.has_active_plan()`**: `security definer`, `stable`, `set search_path = ''`, `authenticated` only. True when the caller has an `ad_free` row whose `expires_at` is null or later than `now()`: the server's clock ends a plan, webhook or not.
- **`can_play_audio()`** gained `or public.has_active_plan()` where its `-- TODO(paywall)` was: subscribers play and download every locked narration. Only the body changed.
- **Two Edge Functions write it**, through `supabase/functions/_shared/entitlements.ts` (`syncCustomer()`): each reads the customer's active entitlements from RevenueCat's REST API v2 with the secret key, upserts the row while `ad_free` is active, deletes it otherwise, and never trusts what the caller says about a plan.
  - **`revenuecat-webhook`**, called by RevenueCat for every event, production and sandbox (Test Store purchases included). Its `Authorization` header must equal `REVENUECAT_WEBHOOK_AUTH`, compared in constant time, else 401. A `TEST` event answers 200 and changes nothing. Every other event syncs each Clerk-shaped id it names (`app_user_id`, `original_app_user_id`, `aliases`, and `transferred_from`/`transferred_to` for a `TRANSFER`); a failure answers 500 so RevenueCat retries. Set up by the owner on 2026-10-02 in RevenueCat → Integrations → Webhooks ("Talebrim server", both environments, all apps, all events); RevenueCat's test event answered 200.
  - **`sync-entitlement`**, called by the mobile app with the reader's Clerk token (verified as `delete-account` verifies it), after a purchase or restore, once a session while the plan is active, and when a chapter the plan opens is refused. It syncs the caller only and answers `{ active, expires_at }`. A row synced in the last 10 seconds answers from the table, and so does a reader without a row this function instance asked about in the last 10 seconds, so no reader can spend RevenueCat's rate limit (480 a minute).
  - Both run with `verify_jwt` off (`supabase/config.toml`). Deploy with `npx supabase functions deploy <name> --no-verify-jwt --use-api --project-ref fwjrdzzdtshbqrfkgivd`; the CLI uploads `_shared/entitlements.ts` with each.
- **Settings** (function secrets, set through a temporary env file and confirmed by their stored digests, never printed): `REVENUECAT_SECRET_KEY` (the owner's v2 key `talebrim-server`: Customer information read & write, nothing else; it lives in this repo's `.env`), `REVENUECAT_PROJECT_ID` (`ce9557c5`), `REVENUECAT_ENTITLEMENT_ID` (`entlb97eb9391d`, `ad_free`'s internal id, which v2 lists active entitlements by and the key can't look up) and `REVENUECAT_WEBHOOK_AUTH` (generated into this repo's `.env`). To rotate the webhook value, change it here and in RevenueCat together.
- **RevenueCat's v2 API, as found on 2026-10-02:** an unknown customer answers 404, and reading never creates one; `DELETE` answers 404 for an unknown one too. A plan's details come from the customer's subscriptions list, whose `entitlements` carry `id` and `lookup_key` only while the subscription gives access. A promotional grant appears there with `store: "promotional"`. A new purchase shows at once: bought from the app's paywall at 19:25:15 UTC, its row was in the mirror 1.3 seconds later, written by the webhook. (A note here first said a purchase took two minutes to show; that came from reading the wrong customer.) Around a Test Store renewal the active entitlements read empty for up to six minutes (16:45 to 16:51 UTC), then caught up a period at once. A promotional grant made again after a revoke answers 201 but never shows active: proofs use a fresh reader for each grant.
- **Verify** with `supabase/verify/entitlements_rls.sql` (31 checks: the table refuses readers, `anon` and admins, `service_role` writes it, `has_active_plan()` for an active, ended, missing, lifetime and other-entitlement row, and the audio policy for each). `audio_read_policy.sql` gained the subscriber cases (27 checks).

**Locked chapter text is served only to a reader who may open it** (`20261002130000`, applied 2026-10-02, the mobile app's prompt 22a, Part C). **The third sanctioned change to an object this dashboard owns**, after the broadcast triggers and the audio policy, with the owner's yes on the design first. `20260916000003`'s comment ("LOCKED CHAPTERS ARE NOT PROTECTED AT THE ROW LEVEL") describes the policy as it was.

- **`chapters_select`** (rewritten in place with `alter policy`): `is_admin()`, or a published book's chapter that is free by its own `access`, unlocked by the caller, or opened by `has_active_plan()`. Every admin read passes `is_admin()`, so this dashboard sees exactly what it saw. A reader without access gets no row from `chapters` for a locked chapter: no `script_text`, no `audio_path`.
- **`books_catalog` and `chapters_catalog`** keep listing every published chapter, the locked ones included, as the app's lists, lock icons and paywall need, with the same counts. They now run as their owner (`security_invoker = off`) with `security_barrier = on`, so a caller's filter never runs before their own `published` filter. They hold no text and no `audio_path`. Their grants narrowed from Supabase's default ALL for `anon` and `authenticated` to SELECT for `authenticated`. No signed-out screen of the app reads them. Supabase's advisor flags both as security-definer views: expected.
- **`chapters_list` and `chapters_needing_attention`** still run with the caller's RLS: admins see everything, and a reader now sees only what they may open.
- **Verify** with `supabase/verify/locked_text_rls.sql` (29 checks: readers with no access, an unlock, a plan and an ended plan; drafts; `anon`; the admin, `chapters_list` included; the views' counts and grants).

**Checked on 2026-10-02:** both migrations were first run against the live database inside a transaction that rolled back, with every verify script; then pushed. Live: `entitlements_rls.sql` 31, `locked_text_rls.sql` 29, `audio_read_policy.sql` 27, `reader_tables_rls.sql` 47, `new_chapter_alerts_rls.sql` 53, all passing. Regenerated `src/types/database.ts` gained 31 lines (the table and the function) and lost none, in both repos. `deno check` passes for the four function files; `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build` pass. Over HTTP, with throwaway readers made through Clerk's Backend API and deleted afterwards: a free chapter's text read and a locked one's returned no row; with an `unlocks` row, or an `entitlements` row written as the functions write it, the locked text read and Storage signed and served its narration; past the row's expiry, refused again; `chapters_catalog` still listed the locked chapter, and `books_catalog`'s counts matched the tables; signed out, both views answered 401. A promotional `ad_free` granted through RevenueCat's API, then `sync-entitlement`: `{ active: true }` and the narration served; revoked and synced: refused again. The webhook answered 401 without its value or with a wrong one, 405 to a GET, 400 to a body without an event, and 200 to a test event.

**Wait-for-free was built here, and taken out again: it is version 2** (`20261003120000_wait_unlock.sql`, applied 2026-10-03; undone by `20261006120000_remove_wait_unlock.sql`, applied 2026-10-06; each with the owner's yes; the mobile app's prompt 23, Part A). Version 1 is subscription-only (the owner, 2026-10-06), so nothing writes the mobile app's `unlocks` table today.

- **What the removal does, and why it had to be done in the database.** It drops `public.claim_wait_unlock(uuid)` and `public.wait_unlock_status(uuid)` and puts `unlocks_source_check` back to `source in ('ad', 'purchase')`, in one `ALTER TABLE`. The two functions were executable by every signed-in reader through the API, whatever the app drew, so with the app's "Unlock free" button gone anyone who knew a name could still open one chapter per story per day without a subscription. It touches only the mobile app's own objects: no policy, no view, no grant on `unlocks`, nothing on `books`, `chapters`, `app_settings` or `activity_log`. **It never deletes a reader's unlock:** putting the check back fails, and the migration rolls back whole, if any `wait` row exists. The table held none.
- **Proven on 2026-10-06:** a 12-check dry run inside a transaction that rolled back (the live database unchanged after it), then the same 12 live: both functions gone, the check back to `ad` and `purchase`, a `wait` unlock refused again (23514), `ad` and `purchase` still accepted, signed-in readers and `anon` finding no such function (42883), readers still unable to write `unlocks` (42501). The older scripts are unchanged: `reader_tables_rls.sql` 47, `new_chapter_alerts_rls.sql` 53, `audio_read_policy.sql` 27, `entitlements_rls.sql` 31, `locked_text_rls.sql` 29. Regenerated `src/types/database.ts` is identical to the committed file, here and in the mobile repo.
- **Kept for version 2.** The applied migration file stays in `supabase/migrations/`: an applied migration is history, and deleting the file would stop `supabase db push`. Version 2 brings the feature back as a NEW migration with that file's SQL. Its verify script moved to `supabase/verify/v2/wait_unlock_rls.sql` (58 checks) and fails every check against version 1's database, by design. Rehearsed on 2026-10-06: the saved migration's SQL, then the script, inside a transaction that rolled back, passed 58 of 58. The mobile repo's `docs/v2/README.md` says how to bring the app side back.
- **The design, for that day.** `wait_unlock_status(p_book_id)` returned the whole seconds, rounded up, until the caller's next free unlock in the story (0 when available), counting only the caller's `wait` rows: the newest `created_at` plus 24 hours against the server's `now()`. `claim_wait_unlock(p_chapter_id)` answered as data, never an error: `unavailable` (no caller, no such chapter, a draft book), `not_locked` (free, or already unlocked), `subscribed` (`has_active_plan()`: a plan never spends it), `cooldown` with `seconds_left`, or `claimed`. The caller was always `auth.jwt() ->> 'sub'`. A `pg_advisory_xact_lock` on `hashtextextended(caller || ':' || book, 0)` serialised two claims at once, and the unique `(user_id, chapter_id)` turned a lost race with another source into `not_locked`, not a spent cooldown. Both were `security definer` with `set search_path = ''`. **Revoke `anon` explicitly:** this project's default privileges grant `EXECUTE` on a new `public` function to `anon` by name (as `can_play_audio()` found). No new policy was needed: `chapters_select` and `can_play_audio()` already open a locked chapter for a reader holding an `unlocks` row. An unlock by a rewarded ad or a purchase didn't start the cooldown.
- **What proved it on 2026-10-03,** which version 2 should repeat: the script run first inside a transaction that rolled back, six deliberately broken copies each failing it (no cooldown, a subscriber not recognised, `floor` for `ceil`, `anon` allowed, an ad unlock starting the cooldown, no advisory lock), and over HTTP with five throwaway readers made through Clerk's Backend API and deleted afterwards through `delete-account`: a first claim served a chapter's text and narration where both were refused before; a second chapter of the story answered `cooldown`; a subscriber got `subscribed` with no row; no token, or only the anon key, 401; and five simultaneous claims on five chapters of one story gave exactly one `claimed` and four `cooldown`, while five on one chapter gave one `claimed` and four `not_locked`.

**Two changes for the mobile app on 2026-10-06, each with the owner's yes** (`20261006190000_push_token_platform.sql` and `20261006190100_books_published_at.sql`, applied together). Both are additive and were run first against the live database inside a transaction that was made to fail on purpose, with their verify scripts and nine deliberately broken copies, each of which failed the script it should; then pushed with `npx supabase db push`.

- **The platform label** (`20261006190000`). `push_tokens.platform` accepts `ios` beside `android`, and `set_push_token(p_token, p_enabled, p_platform default 'android')` records it, and corrects a token's label when it registers again. The function was dropped and created again, not replaced: a second parameter list would have left the two-argument function beside it, and PostgREST can't choose between two functions that both fit a call made with two named arguments. The new one fits that call alone through its default, so every Android build already in the field, which sends two arguments, still works. Nothing reads the label yet. It touches only the mobile app's own objects. `new_chapter_alerts_rls.sql` gained 14 checks (67).
- **The alert's sound** (the `notify-new-chapters` function, redeployed the same day with `--no-verify-jwt --use-api`). Every message now carries `sound: "default"`: iOS-only in Expo's API, where leaving it out plays no sound, and ignored on Android, whose channel sets its own. No migration.
- **`books.published_at`** (`20261006190100`), a sanctioned change to a dashboard-owned table, after the broadcast triggers and the audio and text policies. Why: `books` held `created_at` and `updated_at` only, and the mobile app dated "new story" by `created_at`, which is when a draft was started, not when readers could see it: a story drafted before a reader last looked could read as already seen the day it went live. What it is: one nullable column, one `BEFORE` trigger (`books_set_published_at`, `set_published_at()`), and `books_catalog` gains `published_at` as its last column. **The trigger stamps `now()` when a row is inserted as published, or updated from anything else to published, and has no value yet.** So saving an already published story, which the editor does on every save, doesn't stamp it; unpublishing and publishing again keeps the first time, so a story taken down for a fix isn't announced twice; and a value written explicitly is kept. **It writes nothing to existing rows, on purpose:** a backfill would be an `UPDATE` of every published book, which would bump `updated_at` (and reorder the app's "New Audio Releases", which sorts by it) and broadcast a catalog change. The column is null for every story published before it existed, and `books_catalog` returns `coalesce(published_at, created_at)`, which is what the app used until then, so nothing live moved. The view's options (`security_invoker = off`, `security_barrier = on`) are restated in the migration, since a `create or replace view` replaces them; its grants are kept (select for `authenticated` only). The dashboard has no field for it: nothing here writes it.
- **Proven on 2026-10-06:** `supabase/verify/books_published_at.sql`, 31 checks, all rolled back: a draft has none; inserting as published, or publishing a draft, stamps it; a past value written explicitly is kept; taking a story down and publishing it again keeps the first time; a save with the status unchanged stamps nothing; the view reads `created_at` for a story with none and never returns a null; a reader can't change or insert one (`rows=0`, `42501`) or call the trigger function (`42501`); `anon` reads nothing; the view kept its options, its grants and its place as the last column. Live, with the five older scripts unchanged: `reader_tables_rls.sql` 47, `audio_read_policy.sql` 27, `entitlements_rls.sql` 31, `locked_text_rls.sql` 29, `new_chapter_alerts_rls.sql` 67. Regenerated `src/types/database.ts` gained four `published_at` lines (`books` Row, Insert and Update, and the view) and one optional argument on `set_push_token`, in both repos, and lost nothing but that function's old argument line. `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build` pass. The test books are inserted and changed inside the script's rolled-back subtransaction; no real book is touched.

**`activity_log` gained `series_id` and `episode_id`** (`20261202080331_drama_catalog_tables.sql`, applied 2026-12-02 with the owner's yes, which named the two columns; the app repository's micro-drama prompt D03). A sanctioned change to a table this dashboard owns, after the broadcast triggers, the audio and text policies and `books.published_at`. Why: the micro-drama sections (D11, D12) log their actions here, and an entry should name the series or episode it changed, as `book_id` and `chapter_id` name a book or chapter.

- **What it is:** two nullable `uuid` columns, `series_id` → `series` and `episode_id` → `episodes`, each `on delete set null` (`activity_log_series_id_fkey`, `activity_log_episode_id_fkey`) and indexed (`activity_log_series_id_idx`, `activity_log_episode_id_idx`), so deleting a series or an episode keeps the entry and empties the id, as deleting a book does today. That is the foreign key's own action, so the log still has no update or delete policy. `book_id`, `chapter_id`, the two policies (admins read and insert) and the grants are unchanged.
- **It wrote no row.** A nullable column with no default is a catalog-only change, and the log's 351 rows read the same afterwards.
- **Proven on 2026-12-02** by `supabase/verify/drama_catalog_rls.sql`: both columns are nullable `uuid`s whose foreign keys set null; the admin inserts an entry naming a series and its episode; deleting the series leaves that entry with both ids empty; a viewer reads no entry and can't insert one; `book_id`'s and `chapter_id`'s foreign keys and the two policies are as they were. Run first inside a transaction that rolled back, then live; the six older scripts unchanged (`reader_tables_rls.sql` 47, `new_chapter_alerts_rls.sql` 67, `audio_read_policy.sql` 27, `entitlements_rls.sql` 31, `locked_text_rls.sql` 29, `books_published_at.sql` 31). Regenerated `src/types/database.ts` gained the two columns (Row, Insert, Update) and their relationships among D03's 402 added lines, and lost none against a baseline regenerated before the push. `typecheck`, `lint` (0 errors, the 4 existing warnings) and `build` pass.
- **Found, not changed:** like Supabase's default for every new table, `activity_log` holds ALL privileges for `anon` and `authenticated`, TRUNCATE included. RLS governs its rows and PostgREST can't send a TRUNCATE, so the API can't reach it; revoking it is a change to this table for the owner to decide.

**Book-level audiobook upload is not built, and must not be.** A single whole-book audio file cannot be reliably split into per-chapter tracks; the mobile player queues one track per chapter, and read/listen parity stores an audio position scoped to a chapter id. A whole-book file breaks that parity, which this document ranks above every other feature. Narration is per-chapter only. Do not re-propose a book-level audio drop.

---

## Glossary

- **free / locked** — the only two `chapter_access` enum values, and the only two words used for this concept in both admin and app copy. Never "Premium" — the mobile paywall (and, in version 2, its free-unlock flows) says locked, and a "Premium" label in admin would make the two surfaces describe one state with two words.
- **script** — chapter prose. Never called a "document".
- **manuscript** — a whole-book document that is split into scripts.
- **narration** — chapter audio. Never called an "audiobook" — see Data Model Notes on why book-level audio is not built.

---

## Content Rules

Seed target: 2–3 multi-chapter serials with real chapter text, real cover art and real narration audio.

Load seed content **through this dashboard**, not by SQL insert. The point of seeding is to exercise the upload path end to end and surface its bugs before the mobile app depends on it.

Seeding a 100+ chapter serial one chapter at a time is not viable. A7 is a prerequisite for seeding at scale.

The maturity flag is set per book in A3. The mobile app respects it per title, so setting it correctly here is a compliance obligation, not a nicety.

---

## Code Simplicity Rules

Avoid overengineering.

Duplicate twice; extract on the third use. No barrel-file re-export webs. No wrapper around a wrapper — if a component only forwards props, delete it. Delete dead code rather than commenting it out.

Refactor only when needed.

---

## Component Creation Rule

Only create reusable components when necessary. Ask if unsure.

Check `components/ui/` first — `Button`, `Input`, `Textarea`, `Select`, `Table`, `Badge`, `Dialog`, `DropdownMenu` and `Switch` already exist or should be added via the shadcn CLI.

Components take data via props and do not fetch. Fetching lives in Server Components or `hooks/`.

Every interactive component implements its full state set and has an accessible label.

Name by role, not appearance: `PrimaryButton`, not `OrangeButton`. `StatusPill`, not `GreenBadge`.

`SegmentedControl` must default to the correct option — `Mature 18+` for maturity, `Locked` for chapter access. This is a known defect source in the design frames.

---

## Linting and Validation

Run:

```bash
npm run lint
npm run typecheck
```

Fix errors. A change that does not typecheck is not done.

Do not disable a rule to silence an error; fix the cause. An inline disable needs a justification comment. Do not reformat files you did not otherwise change.

---

## Communication Style

Be concise.

Lead with what changed and where — file paths, then the reason. Explain how to test.

Flag deviations from this file explicitly, with the source that justifies them. State assumptions and mark them as assumptions. If a design image and this file disagree, say so rather than silently choosing.

No progress narration. No restating the request. No summarising work visible in the diff.

---

## Important Constraints

**Supabase is the database.** All catalog and chapter data lives in Postgres. No local JSON as a system of record.

Use:

- Supabase Postgres for books, chapters, chapter text, access flags
- Supabase Storage for covers, narration audio and script files
- Supabase Smart CDN for delivery
- Server Components and Server Actions for reads and mutations
- Route Handlers only where a webhook or a streaming response requires one

**No secrets in the browser.** Service-role keys, signing secrets and Clerk secret keys stay server-side. Anything needing elevated access runs in a Server Action, Route Handler or Edge Function.

**Never hand-edit generated files** — `types/database.ts` and already-applied migrations.

**Desktop only.** 1440 × 1024 is the target. Do not spend effort on mobile breakpoints for this surface.

**This tool is internal.** No public sign-up, no author self-service, no creator-facing analytics in V1.

---

## Deferred Security Tasks — DO BEFORE PRODUCTION

These are known, accepted-for-now gaps, deliberately deferred while the dashboard is still being built against a Clerk **development** instance. None is safe to carry into production. Work through this list before the first real deployment, and delete each line only once it is actually done.

1. **Rotate the Clerk secret key — TWICE OVER NOW, and the production one is the urgent half (2026-09-19).**

   **The PRODUCTION `sk_live_` key is compromised.** It was pasted into a screenshot during the production cutover and is now in an assistant transcript — the same mistake as the original 2026-09-16 exposure, repeated on a key that guards the live site. Rotate it in this order, which is not optional: Clerk (Production) → API keys → **+ Add new key** → copy it with the **copy button, never the reveal eye** → update `CLERK_SECRET_KEY` in Vercel → **redeploy** → confirm sign-in still works → **then** delete the old key. Deleting first leaves a window with no working key.

   > **The rule this earns: never reveal a secret on screen while a session is being screenshotted.** Both exposures happened because the value was made visible in order to copy it. Every dashboard that shows a secret also has a copy-to-clipboard button; use that one. A key that is never rendered cannot be captured.

   **The original development-instance task, still open:**

   **Rotate the Clerk secret key.** The current `CLERK_SECRET_KEY` in `.env` was exposed in an assistant conversation on 2026-09-16 (read out of the file into a chat transcript). `.env` is gitignored and was confirmed untracked, and the key showed "Never used" in the Clerk Dashboard at the time, so there is no evidence of misuse — but it has left its intended home and must be replaced. Clerk has no in-place "regenerate": API keys → **+ Add new key** → put the new value in `.env` → **then** delete the old `default` key (in that order, or there is a window with no working key).
2. ~~**Turn off "Sign-up with email"**~~ — **DO NOT DO THIS. Tested 2026-09-18 and it breaks a working feature.**

   Turning that toggle off makes Clerk refuse every invitation with `400 invitations_not_supported` — *"Invitations are only supported on instances that accept email addresses."* It fails at **send**, so the Team card's `Invite member` stops working entirely; it is not a subtlety about ticketed acceptance. **Task 2 and the invitation flow are mutually exclusive**, and the invitation flow is the one this app actually uses to provision operators (see Clerk Rules, `/accept-invitation`).

   The original reasoning still stands on its own terms — Clerk's hosted sign-up URL is reachable while the toggle is on — but the exposure it describes is small and the cost of closing it is large:

   - Anyone who self-signs-up gets **no role**, so `requireAdmin()` sends them to `/not-authorised`. Task 5's verification proves that guard holds without the proxy. They can see nothing.
   - The residue is a junk Clerk user record, which the Team card renders as **No access** — visible, and now deletable in one click from that row (see "Delete means delete" below; this stopped being a permanent residue on 2026-09-18).

   **Trading a working invite flow for junk-record hygiene is the wrong trade.** Leave the toggle on.

   If self-signup ever must be closed, the options are: provision operators directly in the Clerk Dashboard and drop invitations entirely; or move to Clerk Organizations, where organization invitations follow different rules. Both are larger changes than this line implies, and neither is a toggle.

   `inviteTeamMember` now recognises `invitations_not_supported` and names the toggle, rather than reporting a connection failure — the request reaches Clerk and is deliberately refused, so "check your connection" sent an operator to debug their network over a setting they had just changed.
3. **Provision a production Clerk instance.** — **DEFERRED BY DECISION, 2026-09-19. Not a pending task.** The cutover was completed, verified, and then rolled back when the sign-in card stopped rendering (below). Asked whether to keep chasing it, the answer was to stay on the development instance: **this dashboard is in-house**, and every symptom of a dev instance is external-facing — invitation emails landing in spam, `[Development]` in their subject lines, and the dev-mode badge under the avatar. A handful of operators who can be told "check your spam folder" is a smaller cost than an unresolved rendering failure on the screen they sign in through.

   Nothing about authentication, RLS, or data access differs between the two instances. This is a deliverability-and-polish trade, not a security one.

   **Revisit if** the tool is ever used by people outside the team, invitations start being missed, or the instance needs to send mail that must not land in spam.

   **A cutover now also moves the `delete-account` function's two secrets** (Data Model Notes, "Readers delete their own accounts", 2026-10-01): `CLERK_SECRET_KEY` and `CLERK_ISSUER` change together with the instance, or every reader's account deletion fails as an unverified token.

   **Was: CONFIGURED BUT ROLLED BACK, 2026-09-19.** Everything was set up and verified working, then the sign-in card stopped rendering on `talebrim.com` and the app was rolled back to the development instance by restoring the `pk_test_`/`sk_test_` values in Vercel. **The cause is unresolved.** The production instance retains every setting — DNS, certificates, the Supabase issuer registration, the session-token claim, the Supabase integration, Google OAuth — so retrying is swapping two environment variables back. `docs/PRODUCTION-CLERK-CUTOVER.md` holds the full procedure, the evidence table of what is ruled out, and the browser-side diagnostic to run **first** next time.

   **Do not re-test bot protection.** It was disabled with no effect, and the development instance runs the same Smart CAPTCHA while rendering correctly — so it was never a plausible cause. That check was available from the start and was run only after the setting had been changed, which is the same "theorise before gathering evidence" failure this file's Debugging Playbooks already record. Everything reachable by `curl` was healthy throughout; that proved only that the fault was somewhere `curl` cannot see.

   **Originally recorded as DONE 2026-09-19** on the strength of a working sign-in and a Dashboard rendering real counts. That verification was real but did not hold.

   **Was: DONE 2026-09-19.** `talebrim.com` runs on a Clerk **production** instance: DNS verified (all five CNAMEs incl. `clkmail`), certificates issued, `https://clerk.talebrim.com` registered as a second Supabase Third-Party Auth issuer beside the dev one, Clerk's Supabase integration enabled, the session-token claim set, and `pk_live_`/`sk_live_` swapped in Vercel. Verified in the browser: sign-in works, the "Development mode" badge is gone, and **the Dashboard renders real counts** — which is the check that proves the issuer registration landed, since a wrong issuer signs in fine and then reads nothing. Full procedure, the two traps hit, and the rollback are in `docs/PRODUCTION-CLERK-CUTOVER.md`.

   **Two traps worth knowing before repeating this.** Cloning the dev instance **fails on the Hobby plan** — it tries to carry "Hide Clerk branding", which is paid on production — so a **default** instance was created instead, and a default instance carries *none* of the settings the app depends on (session-token claim, Supabase integration, application name). And **Vercel locks an environment variable's Type at first save**: `NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY` cannot be saved as `Secret` (Vercel refuses a `NEXT_PUBLIC_` prefix marked secret, correctly — Next inlines it into the browser bundle), and a variable already saved as Secret can only be moved to Config by deleting and re-adding it.

   The original blocked note follows, kept for the four-symptoms table which is still the best record of what a development instance looks like from the outside.

   **Was: BLOCKED, deliberately — no domain owned and no deploy planned as of 2026-09-18.** Verified that day: the instance reports `environment_type: "development"` with one domain, `cheerful.walleye-3066.lcl.dev` (Clerk's auto-generated dev domain), and the repo has no deploy config at all — no `vercel.json`, no `netlify.toml`, no Dockerfile.

   **This is not a standalone task. It is one step inside deploying the app**, because a production instance needs DNS records on a domain resolving to a live origin. Creating one with nowhere to point it just means maintaining two instances and swapping keys by hand. Do not start it before there is a domain and a deploy target.

   **Four symptoms already hit separately all trace to this one cause.** Recorded together so they stop being rediscovered as unrelated bugs — every one of them is correct behaviour for a development instance, and every one disappears when this task is done:

   | Symptom | Why |
   |---|---|
   | Invitation emails land in spam | Sent from `invitations@accounts.dev`, a domain shared by every Clerk dev instance, with no SPF/DKIM/DMARC alignment to this app |
   | `[Development]` prefix in the subject line | Added automatically by Clerk on dev instances; not editable in the email template |
   | "Development mode" badge under `<UserButton />` | Rendered by Clerk whenever the key is `pk_test_`; no appearance option removes it |
   | `pk_test_` / `sk_test_` keys in `.env` | The instance itself |

   None is worth chasing individually. Three of them were investigated as separate problems on 2026-09-18 before the common cause was obvious.

   **When it is time, the order matters and step 5 is the one that gets missed:**

   1. Deploy the app to a host
   2. Point the domain at it
   3. Create the production Clerk instance (Dashboard → environment switcher → Production)
   4. Add Clerk's DNS records, **including `clkmail`** — that subdomain is what moves invitations out of spam
   5. **Re-register the issuer in Supabase → Authentication → Third-Party Auth.** A production instance has a *different issuer domain*, and RLS validates tokens against the registered issuer. Miss this and every policy stops recognising every token: the app signs in fine and then reads nothing, which looks like a total data failure rather than an auth setting.
   6. Swap to `pk_live_` / `sk_live_` in the deployed environment only — local `.env` stays on the dev instance
   7. Set `NEXT_PUBLIC_APP_URL` to the real origin, or every invitation link will point at `localhost:3000`
4. ~~**Migrate off `createRouteMatcher`.**~~ — **done 2026-09-18.**

   `src/proxy.ts` no longer imports it and no longer guards anything: it mounts `clerkMiddleware()` with an empty handler. Clerk's stated reason for the deprecation is what drove the shape, not the deprecation itself — *"middleware-based auth checks rely on path matching, which can diverge from how Next.js routes requests and leave protected resources reachable."* An allowlist is a second, parallel description of the route tree, and nothing forces the two to agree when a route is added.

   Every protected surface now guards itself at the resource:

   | Route | Guard |
   |---|---|
   | `(dashboard)/*` | `requireAdmin()` in the group layout — proven standalone by item 5 |
   | `/account` | **`requireUser()`, added by this migration** |
   | `/sign-in`, `/accept-invitation`, `/not-authorised` | public by design, no longer named anywhere |

   **`/account` was the real find.** It renders Clerk's `<UserProfile>` and sits outside the `(dashboard)` group, so it never passed through `requireAdmin()` — the proxy's `auth.protect()` was its only guard. Deleting the matcher without noticing would have left a signed-out visitor able to reach it. `requireUser()` rather than `requireAdmin()`, deliberately: a non-admin must still be able to manage credentials on an account they legitimately hold.

   **`clerkMiddleware()` stays mounted, and that is load-bearing.** `auth()` throws when it cannot detect it, so deleting the file breaks every server-side auth call rather than merely removing a redirect — the failure mistaken for a passing security test earlier the same day (see item 5).

   One deliberate behaviour change: an unauthenticated visitor to a dashboard route is now redirected by `requireAdmin()` rather than by the proxy. Same destination, one layer later. Prompt 11 specified `createRouteMatcher` explicitly, so this supersedes that part of it.
5. **Re-run prompt 11's verification against live sessions.** ~~Confirm a signed-in user *without* `role: admin` cannot reach `/`, `/books` or `/settings`~~ — **done 2026-09-18.** Verified with two real Clerk users against the development instance: the non-admin was redirected to `/not-authorised` on all three routes. `requireAdmin()`'s redirect path is confirmed working.

   **Re-verified in production against a real stranger, 2026-09-19.** A genuinely uninvited account signed up through the live site and landed on `Not authorised` — *"This account doesn't have operator access to the Talebrim dashboard."* Every earlier run of this test used deliberately-created test users on the development instance; this one was the real condition the guard exists for.

   **The second half is also done — 2026-09-18.** With `auth.protect()` commented out and `clerkMiddleware` still mounted, a signed-in non-admin visiting `/books` still landed on `/not-authorised`. That is `requireAdmin()` in the `(dashboard)` layout blocking on its own, with the proxy guarding nothing. **Authorisation is not proxy-dependent**, which is the entire reason the role check lives in the layout rather than the proxy. `auth.protect()` was restored immediately afterwards.

   **The test described here originally does NOT work, and must not be used again.** It said to delete `src/proxy.ts` and confirm `requireAdmin()` still blocks. That isolates nothing: Clerk's `auth()` **throws** when it cannot detect `clerkMiddleware`, so removing the proxy makes the layout throw before any role check runs. The throw lands in `global-error.tsx` (above every segment boundary) and blocks admin and non-admin identically — a crash, not an authorisation decision. Attempted first on 2026-09-18 and it produced exactly that, and was briefly recorded as a pass before a probe showed the error page was a crash rather than the redirect.

   **The version that works** keeps `clerkMiddleware` mounted so `auth()` retains its request context, and disables only the guarding:

   ```ts
   export default clerkMiddleware(async (auth, request) => {
     if (!isPublicRoute(request)) {
       // await auth.protect();   ← comment out, restart, retest, restore
     }
   });
   ```

   Re-run it this way after any change to `proxy.ts`, `lib/auth.ts`, or the `(dashboard)` layout. **Never commit it commented out** — while it is, the app has no unauthenticated redirect at all.

   > **The lesson, which generalises past this test.** "Still blocked" is not the same finding as "blocked by the layer I was testing". The first attempt produced a blocked page and was read as success; only checking *which* mechanism blocked revealed it was a crash that blocked everyone. When a test's pass condition is "access is denied", confirm the denial came from the thing under test.

## Prompt Series Notes

The book/chapter workflow correction prompt (20) supersedes: the disabled `Add chapter` / `Delete book` overflow-menu placeholders from the Books-list prompt (04); the separate new-book-mode layout and the old two-button Chapters-card header from the Book-editor prompt (05); and the book-editor entry point referenced by the bulk-script-import and bulk-import-wiring prompts (10, 18). It adds one column (`default_chapter_access`) to the Supabase schema prompt (12).

**Correction (2026-09-17).** The paragraph that stood here said prompts 11–18 "have not been implemented — there is no backend, no auth and no real file upload anywhere in this app yet", that every server action was "stubbed as a typed no-op", and that `default_chapter_access` existed "on the mock `Book` type and fixture only". Every one of those statements is now false. Prompts 11–17 all landed (Clerk auth, schema/RLS, reads, writes, cover upload, audio TUS upload, script upload/parse), the mock fixtures were deleted in prompt 13, and prompt 10 — rewritten and implemented on 2026-09-17 — closed bulk import. **Prompt 18 was superseded, not implemented**: it was a wiring prompt for a screen prompt 10 never built, so its scope folded back into the rewritten prompt 10. Its file carries a SUPERSEDED banner explaining what was and was not carried over.

Treat writes in this app as real. The honesty caveats scattered through the notes below — "nothing reaches a database", "validates and toasts without persisting" — describe states this codebase has left, and are kept only because they record *why* each surface was built the way it was.

The chapter-composer prompt (21) supersedes A4a (Chapter creation) as a dedicated route: chapter creation moves into an inline composer on A3, and `/books/<id>/chapters/new` is superseded and unlinked, not deleted (open question 1 below). Its three cards (Chapter script, Narration audio, Chapter settings) were extracted out of the former chapter-creation page into shared components under `components/chapters/` so the composer and the unlinked route render identical UI rather than forked copies. Like prompt 20, this is a UI-shell-only pass — no server action, no Supabase call, and no migration were added; "Create chapter" in the composer validates and toasts without persisting, same as the rest of this app until prompts 11–18 land.

Following prompt 21, the composer's Chapter script textarea and Narration audio picker were unlocked, `Create chapter` was wired to actually append the new chapter to the Chapters card, and — at a further, explicit follow-up request — this liveness was extended to **create mode too** (`/books/new`), not just edit mode. A third follow-up request replaced the script card's paste-only textarea with a real `.txt`/`.md` file picker (client-side `file.text()` read, same approach as the Manuscript card) as the primary path, keeping the textarea as a fallback for pasting/tweaking — because the operator's actual workflow is uploading finished chapter files, not typing prose into the dashboard by hand. This goes beyond prompt 21's "no real chapter creation" UI-shell scope and beyond its own §7.1 (book-level lock in create mode). A fourth follow-up request installed `mammoth` (see Scripts, under Upload Rules) and wired real client-side `.docx` extraction into both the composer's script card and the Manuscript card, replacing their earlier "not wired up yet" messages — this is real text extraction, verified against mammoth's own test fixtures, not a stub. A fifth follow-up request unlocked Cover thumbnail and Manuscript in create mode too (both were client-side-only already — object URL preview, text extraction — so the same reasoning applied), and wired Manuscript's `Confirm` to actually append the split chapters rather than just toasting. A sixth follow-up request made the Chapters table's `Set free`/`Set locked` and `Delete chapter` overflow-menu items live (the latter behind a confirm `Dialog`), operating on the same local chapter state. The result is still not a backend: chapters live only in the book editor's React state (`useState` in `book-editor.tsx`, seeded from the server-passed chapters in edit mode, empty in create mode), never reach `mock-catalog.ts`, and any create/edit/delete is lost on reload — and in create mode, lost immediately if `Create book` is never pressed, since there is no book id for the chapters to belong to. `ChaptersCard`'s own `locked` prop and `CoverThumbnailCard`'s `locked` prop were both removed as dead code once this landed, along with `NarrationAudioCard`'s unused `reason` prop (its `LockedCardNotice` branch is now unreachable everywhere, but the component itself was kept per the "Locked-card pattern (retired from A3)" note above). The "Adding many chapters? Use bulk import." line was removed from the composer at the same request.

Making `Set free`/`Set locked`/`Delete chapter` live surfaced a real bug, not a scope question: the Chapters table's row-level `onClick` navigated to `/books/<id>/chapters/<n>` (A4, unbuilt) on **any** click anywhere in the row, including clicks on `DropdownMenuItem`s inside the portalled `⋯` menu — a React-portal event-bubbling gotcha (see Actionable Rows above) that produced a 404 the moment `Set free`/`Delete chapter` were wired up. Fixed by adding `stopPropagation()` to every dropdown item and removing the row's click-to-navigate entirely, and disabled `Open` alongside it since A4 doesn't exist. A follow-up request then pointed out `+ Upload text` / `+ Upload audio` had the identical dead-route bug and asked for them to work rather than stay disabled — per an explicit, flagged deviation from the single-upload-surface rule (see Upload Rules), both now open a local file picker in-row and read the file client-side (`UploadTextButton`/`UploadAudioButton` in `chapters-table.tsx`, reusing `extractDocxText` and the same `Audio.onloadedmetadata` duration-read approach as `NarrationAudioCard`), writing straight into the same local chapter state via new `onUploadScript`/`onUploadAudio` callbacks on `BookEditor`. `bookId` and `useRouter` were removed from `ChaptersCard` as dead code once nothing in it navigated any more.

A final follow-up asked what actually distinguishes Manuscript from Chapter script, since both accept the same file formats — a fair question given their overlapping mechanism (whole-book-split versus one-chapter-text). Rather than leave that to be re-explained per operator, both cards' sub-lines were rewritten to cross-reference each other (see A3 above), including adding a sub-line to Chapter script at all, which the original prompt 21 spec (§3.1) said should have none.

A further request moved book-creation's Status field out of the Book details card and into a **Create Story dialog** (`components/books/create-book-dialog.tsx`): the primary button, renamed `Create book` → `Create Story` (and `New book` → `New Story` in this screen's title/breadcrumb), now opens a modal with `Save as draft` / `Publish` instead of submitting the form directly. Status stays a visible, editable field on the Book details card in **edit mode only**, so an operator can still change an existing book's publication state without a dedicated action for it. `BookEditorSaveButton` now branches on `isCreate` to either open the dialog (`type="button"`, no longer `type="submit"`) or submit the form as before. Same honesty rule as everywhere else: choosing Draft or Publish in the dialog only sets local form state and toasts — no book is actually created either way, since there is no backend yet.

A follow-up request extended the `New book` → `New Story` rename to every remaining instance in the app: the Books list header button, both Dashboard `New book` buttons (header and the "Needs attention" empty state), and the Books table's own empty-state button — all four now read `New Story`. This supersedes the narrower scoping recorded above (this-screen-only); there is no longer any "New book" text anywhere in the app.

A further request removed the Books list overflow menu's `Add chapter` item — it duplicated `Open` (both navigated to `/books/<id>`), since the Chapter composer only exists on the book editor page itself and this menu item could never scroll-and-focus it from a different page.

A final request removed the **Uploads** sidebar item and both its route files (`/uploads`, `/uploads/bulk-import`) — see the "Uploads removed from the sidebar" note under A6/A7 above for the full reasoning and what to do if those screens get built later.

**Prompt 06 (Chapter editor)** replaced the `/books/<id>/chapters/<n>` placeholder (a bare title/breadcrumb from prompt 04's work) with the real editor described under A4 above. Built as fully mock-data, no-backend UI, same as everything before it: `Save chapter` validates, updates local component state and the status line, and toasts — nothing reaches `mock-catalog.ts` or a database. Two gaps were flagged rather than silently resolved: no serif font exists in the type system (see Design Assets), and this screen's narration format copy (`.m4a` or `.mp3` only) intentionally diverges from `SETTINGS_DEFAULTS.acceptedAudioFormats` (which also lists `.wav`) because the design frame's copy is exact and literal — the composer's own Narration audio card still shows `.wav` too, so the two cards currently disagree with each other until that's reconciled one way or the other.

A follow-up fix then re-pointed the Chapters table's row click, `Open` menu item, and `+ Upload text`/`+ Upload audio` fallback buttons at this new page — all four had been disabled or turned into in-row-only file pickers during prompt 21's work specifically because this destination didn't exist yet (see the "Chapters table row click..." bullet under Known Implementation Defects for the mechanics).

A second follow-up closed the resulting gap where a chapter created via the composer or Manuscript import still 404'd when opened, since it only existed in `book-editor.tsx`'s memory and the chapter editor page reads from `mock-catalog.ts`. See the "Locally-created chapters now open correctly" bullet under Known Implementation Defects for the `sessionStorage`-mirroring fix (`lib/local-chapters.ts`, `ChapterEditorResolver`) and its one remaining known gap (prev/next navigation doesn't yet merge seeded and locally-created chapter numbers when starting from a seeded chapter).

A third follow-up reported that the *same* symptom (a broken chapter link) still occurred on `/books/new` specifically — a different bug from the two above, not a regression of them. The create screen has no `book.id` at all, so `ChaptersCard`'s chapter links were built from an empty string and collapsed to a malformed URL. See the "Chapter rows are not clickable on `/books/new`" bullet under Known Implementation Defects — every chapter navigation surface is now disabled on the create screen instead of linking to a page that cannot exist until the book itself is saved.

**Prompt 08 (Settings)** replaced the `/settings` placeholder (a bare title/breadcrumb from the app-shell prompt) with the real six-card screen described under A5 above. Same no-backend rule as everything before it: `Save changes` validates the whole-screen schema, toasts, and resets the form's dirty baseline — no settings row is written, because there is no settings table until the Supabase prompts land. `Test connection` simulates its round trip, `Invite member` closes without effect, `Remove` drops a row from local state only, and the Danger zone's type-to-confirm dialog deletes nothing.

Three things worth recording about that prompt:

- **`data/settings-defaults.ts` was extended, not bypassed.** Prompt 08 sources the Account rows and Team roster from that file, but it held neither — only storage/upload/publishing defaults. Rather than inline operator names and emails into components (which the Content Rules forbid), the file gained typed `SETTINGS_ACCOUNT`, `SETTINGS_TEAM`, `TEAM_ROLE_OPTIONS` and a `TeamRole` union, following the same `as const satisfies` shape as `STORAGE_PROVIDER_OPTIONS` and `MATURITY_LEVELS`. All of it is placeholder that Clerk/Supabase replace later.
- **Storage provider defaults to Supabase Storage, not the frame's Cloudflare R2**, per prompt 08's own override list — the frame's provider, bucket name and CDN domain are placeholder, and Supabase is this project's actual storage layer.
- **The frame's Team table shows a toggle inside the `ROLE` column on one row** while the other two show pills. Treated as the generator artifact prompt 08 says it is: every row renders a labelled role pill.

**Prompt 11 (Clerk auth)** is the first prompt in this series that does something real. Every screen before it was mock-data UI with stubbed actions; auth actually authenticates, and a wrong role check is a genuine access-control bug rather than a no-op. See "As implemented" under Clerk Rules for the two-layer design, the `proxy.ts` rename, and the session-token claim that the whole role gate depends on.

Three things it changed outside its own files:

- **`SETTINGS_ACCOUNT` was deleted from `data/settings-defaults.ts`** and the Settings Account card now reads the live session user (`useUser()` for name and primary email, `useAuth().sessionClaims` for the role pill). Every other default on that screen is untouched, per prompt 11's explicit instruction. The card's design is unchanged and the three values remain read-only — Clerk owns them.
- **`Change password` now links to `/account`** instead of toasting "not wired up yet". That toast was correct while no auth existed; it is obsolete now.
- **`@clerk/nextjs` was installed** (the first new dependency since `mammoth`), on the user's explicit instruction to implement this prompt. `@clerk/types` was deliberately *not* added — `lib/clerk-appearance.ts` lets its object type be inferred rather than pulling in a fourth Clerk package for one type annotation.

Still outstanding after this prompt: `getToken` is not yet consumed anywhere, because nothing calls Supabase yet. Prompt 12 wires it through the `accessToken` callback — and note AGENTS.md's Supabase Rules on the *deprecated* Clerk integration; the JWT-template pattern must not be reintroduced.

**Prompt 12 (Supabase schema & RLS)** created the catalog schema as four migrations under `supabase/migrations/`, plus three storage buckets. **No UI changed and no mock data was replaced** — that is prompt 13's job. The app looks and behaves exactly as it did before; the database simply exists alongside it now, unconnected.

What landed: `books`, `chapters`, `activity_log`, `app_settings` (single-row, check-constrained), four enums, an `updated_at` trigger attached to books/chapters/app_settings, a `chapters_needing_attention` view (`security_invoker = on`, so the underlying RLS still applies), RLS on every table, and the `covers`/`audio`/`scripts` buckets with size and MIME limits. Supabase env placeholders were added to `.env.example` with the service-role key commented server-only. `supabase` was installed as a devDependency (the CLI) and `supabase init` scaffolded `config.toml`.

Decisions worth keeping:

- **No stored aggregates**, per the prompt and this file's existing rule — no `chapter_count`, `audio_count`, `word_count` or `read_time` columns. Asset presence is derived from nullability (`script_text is null`, `audio_path is null`), and the view's missing-asset `case` mirrors `chapterMissingAsset()` in `lib/catalog.ts`. **If one changes, change both** — that duplication is deliberate (the view exists so the Dashboard reads one relation instead of every chapter row) but it is a real coupling.
- **`activity_log` is append-only**: select and insert policies for admins, and deliberately *no* update or delete policy for anyone. With RLS on and no policy, both are denied even to admins. An audit trail that can be rewritten isn't one.
- **Genres are not constrained in the database.** `genres text[]` is validated against `data/genres.ts` at the application layer, because that list is product copy that shouldn't need a migration to change.
- **Clerk ids are `text` everywhere** (`activity_log.actor_id`, `app_settings.updated_by`) and are never cast to `uuid`.

Two hazards recorded in the SQL itself rather than left implicit:

1. **`is_admin()`'s claim path is unverified.** It reads `auth.jwt() -> 'metadata' ->> 'role'`, matching the Clerk session-token claim configured in prompt 11. The prompt explicitly says to decode a real token and confirm the path before writing the function — that was impossible at authoring time (no linked project, no Docker). **If the path is wrong, every policy denies everything.** That fails closed rather than open, but it will present as a total outage, not a permissions bug. The function carries a comment saying so and how to check (`select auth.jwt();` as a known admin).
2. **Locked chapters are not protected at the row level.** `chapters_select` lets any authenticated non-admin read `script_text` for a published book, including chapters where `access = 'locked'`, because the mobile reader needs the prose. The same is true of the `audio` bucket. `locked` is a paywall state the *mobile app* enforces through entitlements — it is not a row-level secret. Both migrations say this in comments so nobody later assumes otherwise.

**Applied to a live project.** The migrations are no longer unexecuted SQL. Project `story-app-dashboad` (`fwjrdzzdtshbqrfkgivd`, `us-east-1`) was created and linked, and `supabase db push` applied all four cleanly. Introspection confirms: four tables all with `rls=true`, the four enums, the `chapters_needing_attention` view, the three buckets, and every policy including the storage ones. `types/database.ts` was generated from the live schema and typechecks.

Regenerating types: `npx supabase gen types typescript --linked`. **Do not pipe it through PowerShell's `Out-File -Encoding utf8`** — that writes a UTF-8 BOM (`EF BB BF`) into the file, which had to be stripped by hand. Redirect with a BOM-free writer, or strip the first three bytes after generating.

**Still not delivered, and genuinely blocked:**

- ~~`types/catalog.ts` has not been reconciled~~ **Done.** It now derives every primitive from the generated row types: the four enums come from `Database["public"]["Enums"]`, and each field from the matching `books`/`chapters` Row property (`NonNullable<...>` where the app type is narrower than the column). The discriminated unions (`CoverAsset`, `ScriptAsset`, `AudioAsset`) stay, because they model as an exhaustive `missing | ready` split what the database expresses as nullable columns — their *field* types still derive from the rows.

  Three things deliberately stay hand-declared, each for a stated reason:
  - **`MissingAsset`** is NOT derived from the `chapters_needing_attention` view. The view's `missing` column generates as `string | null` — Postgres types a bare `case` as `text`, and every view column is nullable because non-nullability can't be proven across a join. Deriving it would *widen* the type and lose exhaustiveness checking at every call site. It must be kept in step with the view's `case` and with `chapterMissingAsset()` in `lib/catalog.ts`.
  - **`Book.defaultChapterAccess`** has no column yet — planned for the schema but not migrated (see Data Model Notes). It types as `ChapterAccess`, which *is* derived.
  - **`ActivityEntry`** does not match `activity_log`'s row shape (the table has `actor_id`, `book_id`, `chapter_id`; the UI type has `timestamp`). Left alone until prompt 13 decides what that screen actually reads.
- ~~`is_admin()`'s claim path is still unverified~~ **Confirmed correct.** Clerk is now registered under Supabase → Authentication → Third-Party Auth (domain `https://cheerful-walleye-3066.clerk.accounts.dev`) with the Clerk-side Supabase integration enabled. A live admin session token was decoded server-side and carries both claims the design depends on: `role: "authenticated"` at the top level (injected by the integration — every policy targets `to authenticated`, so nothing works without it) and `metadata: { role: "admin" }`. `is_admin()`'s path `auth.jwt() -> 'metadata' ->> 'role'` is therefore right as written and needs no corrective migration.

  Note the **two different `role` claims** in a Clerk token, which is a live trap: the top-level one is Postgres's role and is always `authenticated`; the operator role is the nested `metadata.role`. Conflating them makes `is_admin()` false for everyone and every policy denies everything.

- ~~The Verification section has not been run~~ **Run, and the policies hold.** Tested by impersonating JWT claims in SQL (`set local role authenticated` plus `set local request.jwt.claims`), which is exactly how Postgres evaluates `auth.jwt()`:

  | Check | Non-admin | Admin |
  | --- | --- | --- |
  | `is_admin()` | false | true |
  | books visible | 1 (published only) | 2 (incl. draft) |
  | draft books | 0 | 1 |
  | chapters visible | 1 (published parent only) | 2 |
  | `activity_log` | 0 | 1 |
  | `app_settings` | 0 | 1 |
  | `chapters_needing_attention` | 1 | 2 |

  Every non-admin write was refused: `books`/`chapters`/`activity_log` inserts raised `violates row-level security policy`; `update`/`delete` on `books`, `app_settings` and `activity_log` ran but matched zero rows because the `using` clause filters them out first. That second outcome was then confirmed as genuine filtering rather than absent rows — reading back as admin showed the published book still titled correctly (not `HACKED`), the draft book intact, no `HACK` rows created, the activity row surviving its delete, and `app_settings.bucket_name` unmodified.

  The view also confirmed `security_invoker` works: a non-admin sees only the published book's chapter through it, and its derived `missing` value matched `chapterMissingAsset()`.

  Verification fixtures (two `VERIFY ...` books, their chapters, one `activity_log` row, the `app_settings` row) were inserted for this test and then deleted, so the database is empty again for prompt 13.

**Storage policies verified too**, against the live storage API with real HTTP requests (SQL impersonation cannot reach them — storage policies are enforced at the API layer). A probe object was uploaded into each bucket with the service-role key, fetched under three auth contexts, then deleted:

(`audio`'s column describes the policy as it was then. Since 2026-09-28 a reader signs only a chapter they may play: Data Model Notes, "The `audio` bucket signs only what a reader may play". SQL impersonation through `storage.objects` does reach these policies, since the Storage API reads that table under the caller's role and claims, and `audio_read_policy.sql` agreed with the HTTP results check for check. HTTP stays the proof that the API applies them.)

| Request | `covers` (public read) | `audio` (authed read) | `scripts` (admin only) |
| --- | --- | --- | --- |
| Public URL, no auth | **200** (correct) | denied | denied |
| anon key, no Clerk token | 200 | **`NoSuchKey`** | **`NoSuchKey`** |
| Valid admin Clerk token | 200 | 200 | **200** |
| Service role (control) | 200 | 200 | 200 |

So `scripts` refuses an unauthenticated reader and serves an admin — the behaviour the prompt asks for — and the three buckets genuinely differ rather than all denying by accident.

Two traps worth recording, because both produced convincing false results first:

1. **A Clerk session token minted via the backend API lives 60 seconds.** Using one even a minute later makes the storage API return `{"code":"NoSuchBucket","message":"Bucket not found"}` — *not* an auth error. An expired token resolves to no authenticated context, so no bucket is visible. This looked exactly like a broken policy until the token was re-minted and used immediately, whereupon every bucket returned 200. Mint and use in the same breath.
2. **Supabase Storage returns HTTP 400 with a 404-shaped JSON body** for these failures, and denial surfaces as `NoSuchKey` ("Object not found") rather than 403 — deliberately, so a denied read cannot be used to probe whether an object exists. Do not read a bare status code as an authorization result; read the body. An early pass at this verification mislabelled several 400s as "DENIED" when they were in fact malformed requests, which is a false pass on a security check.

Bucket MIME allowlists are also live: uploading `text/plain` into `covers` or `audio` is rejected, and the correct types (`image/jpeg`, `audio/mpeg`) succeed.

All probe objects were deleted afterwards; the three buckets are empty for prompt 13.

**Prompt 13 (Supabase reads)** replaced every mock-data read with a real query. `data/mock-catalog.ts` and `data/mock-activity.ts` are **deleted**; nothing imports them. No screen's layout, copy or component structure changed.

New modules:

- **`lib/supabase.ts`** — `createSupabaseClient(getToken)` using the `accessToken` callback. The deprecated JWT-template-in-a-global-header pattern is documented in the file as forbidden.
- **`lib/supabase-admin.ts`** — service-role client, unused by design. Its comment states the constraint: reaching for it to make a *read* work means the read is wrong.
- **`lib/server-supabase.ts`** — `serverSupabase()` and `serverSupabaseWithSettings()`. Almost every screen needs `app_settings.public_cdn_domain` before it can turn a storage path into a URL, so fetching both together avoids a second round trip per page.
- **`lib/catalog-mappers.ts`** — nullable columns → discriminated unions (`toScriptAsset`, `toAudioAsset`, `toCoverAsset`, `toBook`, `toChapter`) plus `storageUrl`. `audio_duration_source` is carried through so the Chapter editor keeps distinguishing `Detected` from `Edited`.
- **`lib/queries.ts`** — the ten screen reads.
- **`components/shell/query-error-card.tsx`** — the error state.

**`QueryResult<T>` is the core discipline here.** Every query returns `{ok:true,data}` or `{ok:false,error}` rather than throwing or returning `[]` on failure. A failed request and an empty table must look different to the operator: one means "something is broken", the other means "create something". Swallowing an error into an empty array shows a reassuring empty catalog over a real outage — including an RLS rejection, which is the case most likely to *look* like emptiness.

**`getBooks` deliberately does not select `script_text`.** It selects `book_id, script_text, audio_path` only to compute presence counts. Pulling every chapter's prose to render a list would move megabytes for a 148-chapter serial — the one performance mistake that actually bites at this schema's scale.

**A schema change was needed and made:** `books.default_chapter_access` (migration `20260917000001`). AGENTS.md's Data Model Notes already specified this column; prompt 12's table definition omitted it. Prompt 13 forbids schema changes, so this is an explicit, approved deviation — but it is *completing* prompt 12's intent, not inventing something. It is deliberately not the same as `app_settings.default_chapter_access`: that one is "what a new book defaults to", this one is "what this serial defaults to". Collapsing them would lose per-serial paywall shape (1–3 free then locked, versus a fully free backlist title). No UI changed — the Book editor's existing Select simply has a real column behind it now.

**`app_settings` has no row on a fresh database**, and prompt 12 forbids seeding one in a migration. `getAppSettings` therefore falls back to the `SETTINGS_DEFAULTS` constants when the table is empty. That is a real state the app must render in, not a placeholder — the row gets created by the Settings screen's own Save once writes land.

Two gaps flagged rather than silently closed:

1. **`NarrationAudioCard` still reads `SETTINGS_DEFAULTS`** for its accepted-formats line and max size, not `app_settings`. Threading real settings in would mean adding a prop to it and to every composer that renders it, which prompt 13 forbids. An operator who edits accepted formats in Settings will not see that card's constraint line change until the prop is added. Noted in the component too.
2. **Writes still bypass the database entirely.** The composer, Manuscript import and Chapter editor Save all mutate local state and `sessionStorage` only — `createChapter`/`updateChapter`/`importManuscript` land in prompt 14. For this one prompt the dashboard *reads* from Postgres but *creates* into memory, so a chapter composed on screen will not appear in the Books list ratios, which now come from the database. That looks like a regression and is not one; it resolves in prompt 14.

**Prompt 14 (Supabase writes)** made every form persist. `app/actions/` holds the mutation layer: `books.ts`, `chapters.ts`, `settings.ts`, plus `activity.ts` (the log helper) and `types.ts` (`ActionResult`). Nothing in the UI fabricates a row any more.

Every action follows the same shape, in this order: `requireAdmin()` as the **first statement**, zod validation of the input, the mutation through the user-token client so RLS applies, an `activity_log` row, `revalidatePath` for each affected route, then a typed result. `lib/supabase-admin.ts` is still unused — no action needed it, which is the intended signal that the policies are right.

**`ActionResult` carries form-level and field-level errors separately**, because a form needs to render "this field is wrong" inline and "the operation failed" above the primary action. Raw Supabase errors never reach the UI: `describeDbError` maps `42501`/`row-level security` to an authorisation message and `23505` to a conflict, and a chapter-number collision is resolved into a field error naming the conflicting chapter's title.

**A silent zero-row write is treated as failure, not success.** An `update` or `delete` that returns no error but affects no rows means RLS filtered it out. Every such action checks the returned row (or `count`) and surfaces an authorisation message rather than toasting success over a change that did not happen.

**Optimistic UI is used in exactly one place**, per the prompt: the chapter access toggle, where the change is one boolean and instant feedback matters while working down a list. It reverts on failure. Forms all wait for the server — a book save that showed success while silently failing is worse than one that took 300ms.

Two places prompt 14 described a screen this app does not have. Both were raised and the resolution approved:

1. **`Add chapter` does not create a blank row and navigate.** The prompt assumed it navigates to a chapter route; it actually scrolls to and focuses the Chapter composer, which is the single chapter-creation surface established in prompt 21. Following the prompt literally would have produced blank untitled chapters and made the composer redundant — a structural change. Instead the **composer's own `Create chapter` button** calls `createChapter`, which achieves the prompt's actual goal (a real row exists before the Chapter editor can open it) without discarding the composer.
2. **The Books list has no `Add chapter` item to enable.** It was removed earlier at explicit request because it duplicated `Open`. It stays removed. `Delete book` on that menu is wired as specified, behind a type-the-title confirm.

**The sessionStorage layer was deleted.** `lib/local-chapters.ts` and `components/chapters/chapter-editor-resolver.tsx` existed only because chapters lived in React state with no database behind them. Chapters persist now, so `writeLocalChapters` had no callers and the resolver was reading a store nothing wrote — its fallback path could never fire. Leaving it would have implied a mechanism that no longer exists. The chapter editor route now renders a plain "Chapter not found" when a chapter genuinely is not in the database.

**A real defect was introduced and caught during prompt 14's verification: the Manuscript card toasted success over a write that never happened.** Changing `onImport`'s contract in `book-editor.tsx` (from "append these chapters to local state" to `() => router.refresh()`) orphaned its caller: `ManuscriptCard` still built client-side `Chapter` objects, handed them to a callback that now discarded them, then unconditionally toasted `Created 9 chapters`. Nothing was created. On `/books/new` it could not have been, since there is no book id to attach chapters to.

That is precisely the failure this prompt exists to eliminate, so "bulk import stays as-is until prompt 18" could not mean "keeps lying". Fixed **within** prompt 14's scope by reusing the existing `createChapter` action in a sequential loop — each split section is just a chapter create, so no bulk path was added and prompt 18 still owns real bulk import. Sequential rather than parallel, because chapter numbers race for the `(book_id, number)` unique constraint otherwise. A partial failure now reports `Created N of M chapters, then stopped: <reason>` rather than claiming the whole import succeeded, and the card is disabled entirely when `bookId === ""`.

**`setState` during render on save.** The Book editor logged `Cannot update a component ('BookEditor') while rendering a different component ('Controller')` on every successful save. It took four attempts. The full root cause, the three wrong diagnoses, and the reusable procedure are consolidated under **"Debugging `setState`-during-render (React + react-hook-form)"** in the Debugging Playbooks section near the top of this file — read that, not this paragraph, when the class of error recurs.

Short version for this specific incident: the cause was `form.reset(values)` in the save tail, fixed with `form.resetDefaultValues(values)`. `settings-screen.tsx` had the identical pattern and got the identical fix. `create-book-dialog.tsx` never calls `reset` and is unaffected.

**Correction (2026-09-17).** This paragraph previously claimed `chapter-editor.tsx`'s `form.reset` was "a genuine discard-and-reload path … so it was left alone". That was wrong. There is exactly one `form.reset` in that file and it sits in the save-acceptance tail, immediately after `toast.success("Chapter saved")` — structurally identical to the Book editor's. It was a latent third instance of the same defect, fixed with `resetDefaultValues` during the performance pass. The lesson is the doc's own: a claim about a call site must be re-verified against the file, not inherited from an earlier note.

**Create mode now defers chapter work instead of blocking it.** The `bookId === ""` guard was correct — a chapter needs a saved parent — but the experience it produced was not: an operator could fill in a book, upload a manuscript, watch it split into nine chapters, compose a chapter, and then confirm none of it. The only path through was save → navigate to Books → reopen the book → re-upload everything. Work was being thrown away to satisfy a constraint that could be satisfied a moment later instead.

Now `Confirm` and `Create chapter` stay enabled in create mode and hold their work on screen, saying plainly that it is created when Create Story runs. `CreateBookDialog` takes an `onCreated(bookId)` callback that fires **after the row exists but before navigation**; `BookEditor` uses it to call `flush(newBookId)` on `ManuscriptCardHandle` and `ChapterComposerHandle`, both exposed via `useImperativeHandle`. The chapters still get a saved parent before insertion — the governing rule is intact — the operator simply no longer has to re-enter everything. `ManuscriptCard`'s `createSections` is shared between `Confirm` and `flush` so the two paths cannot drift.

**A copy addition was made under a prompt that forbids copy changes, deliberately and at explicit request.** On `/books/new` both the Chapter composer's `Create chapter` and the Manuscript card's `Confirm` are disabled, because `bookId === ""` until the story is saved — a chapter needs a parent row to belong to (Project Rules). That guard is correct and stays. But both buttons sat inert with **no stated reason**, which read as a broken screen rather than a precondition, and cost real confusion during verification. Each card now renders one muted line when `bookId === ""`: *"Press Create Story first — a chapter needs a saved story to belong to."* Nothing else changed: no layout, no guard removed, no control enabled. Flagged here because prompt 14 line 7 forbids copy changes without asking, and this one was asked for.

**Lesson worth keeping: changing a callback's contract is a change to every caller.** The type system did not catch this one because `(chapters: Chapter[]) => void` accepts a `() => void` handler at the call site. Grep for callers when a prop's meaning changes, not just when its type does.

**Known gap, flagged not fixed: `deleteBook` orphans storage objects.** Chapters cascade via the foreign key, but cover, audio and script files remain in their buckets — the action knows the book id, not the object paths, and no upload path exists yet to have recorded them. `deleteSeedData` does clean storage properly (it walks all three buckets and removes everything), so the leak is confined to single-book deletes. This should be closed when prompts 15–17 add real upload paths and the rows begin carrying storage paths worth deleting.

**Prompt 15 (Cover upload)** replaced the Cover thumbnail card's local-preview-only behaviour with real direct-to-storage uploads. `app/actions/covers.ts` holds three actions: `createCoverUploadUrl` (mints a signed upload URL), `setBookCover` (persists the five `cover_*` columns), `removeBookCover` (nulls them and deletes the object). The card keeps its exact layout — dashed 2:3 frame, mono file name and size, `Replace`/`Remove`, constraint line, empty dropzone.

**The file body never reaches the app server.** The browser gets a signed URL and uploads straight to Supabase Storage. `createCoverUploadUrl` validates type and size server-side (the browser check is a courtesy, this is the boundary) and confirms the book is visible to the caller before authorising a write under its id.

**Upload uses a hand-rolled `XMLHttpRequest`, not `supabase.storage.uploadToSignedUrl`.** The SDK method works but exposes no progress events, and prompt 15 requires a determinate progress bar with a `<uploaded> / <total>` readout. XHR is the only browser API that reports upload progress. The endpoint shape (`/storage/v1/object/upload/sign/covers/<path>?token=<token>`) was **verified end to end against the live project** before shipping — minted a URL, PUT a real JPEG, got `HTTP 200` and `{"Key":"covers/..."}`, then deleted the probe. That verification mattered: a wrong URL shape would fail only at runtime, and typecheck/lint/build would all pass regardless.

**PNG was kept, and the bucket widened to match.** Prompt 15 line 29 says "JPEG or WebP only", but the card's constraint line has read "JPG, PNG or WebP" since an explicit earlier product decision, and prompt 12 created the bucket with `image/jpeg` + `image/webp`. Three sources, two of them disagreeing with the UI. Resolved at the user's direction in favour of the product decision: migration `20260917000002` adds `image/png` to `allowed_mime_types`, so the copy, the client validation and the bucket now all agree. That agreement is the rule AGENTS.md actually protects (see the cover-fixture entry under Known implementation defects) — not "never widen the allowlist".

**Covers defer during story creation**, the same pattern as the Manuscript card and Chapter composer. A cover path embeds the book id (`covers/<bookId>/<uuid>.<ext>`), which does not exist on `/books/new`, so the picked file is held with an object-URL preview and uploaded by `CoverThumbnailCardHandle.flush(newBookId)` from `CreateBookDialog`'s `onCreated` callback. The governing rule still holds — the object is written only after the parent row exists.

**Replace ordering is upload → repoint row → delete old**, never delete-first. `setBookCover` takes the previous path and removes it only after the row points at the new object, so a failed delete orphans a file rather than leaving a book with no cover. A failed delete is logged and tolerated. Paths are immutable and `x-upsert` is never used: overwriting serves stale content through the CDN until propagation catches up.

**Dimension mismatch warns, it does not reject.** Type and size rejections discard the file with a specific toast; a non-800×1200 image uploads with a muted line stating the detected dimensions. Operators source art from many places, and a visibly-wrong cover is fixable where an unuploadable one is not.

**A raw network error was leaking straight to the operator.** A failed Book details Save once rendered the literal string `TypeError: fetch failed` under the "Book details" heading. Cause: `describeDbError` (`app/actions/types.ts`) only special-cased RLS and unique-constraint violations and returned every other error's `.message` verbatim. supabase-js/postgrest-js catches a failed `fetch()` internally and resolves with `{ error }` rather than throwing, so a transient connectivity blip's raw `TypeError` string flowed unmodified into `formError`. Not correlated with cover upload specifically — the call was inside `updateBook`'s own database update, so it could happen on any Save. Fixed with an `isNetworkError` shape-match (network failures never carry a Postgres error code, so they're matched on message pattern instead) returning "Couldn't reach the database. Check your connection and try again." Every action routes through this one function, so the fix covers `books.ts`, `chapters.ts`, `settings.ts` and `covers.ts` at once.

**Related hardening gap, closed at the same time:** `handleSave` in `book-editor.tsx` had no `try/catch` around the action call. A thrown exception (rather than a returned `ActionResult`) would have left `pending` stuck `true` forever with nothing shown to the operator — a permanently-disabled Save button with no explanation. Now wrapped, with the same network-failure message on a genuine throw.

**The `setState`-in-render warning was finally root-caused during this prompt's verification** — `form.reset()` in the save tail, fixed with `form.resetDefaultValues(values)` in both `book-editor.tsx` and `settings-screen.tsx`. Full mechanism, the expanded stack trace that revealed it, the three wrong diagnoses, and the ruled-out table live in **"Debugging `setState`-during-render (React + react-hook-form)"** under Debugging Playbooks. Not restated here — one canonical copy, so the two cannot drift apart.

**A transient `ClerkRuntimeError: Failed to load Clerk JS` was investigated and found to be a real network condition, not a code defect.** Checked directly: clock skew 1.0s (fine), Clerk's JS CDN returned `HTTP 200` three times in a row from the dev machine. The same class of intermittent failure as the earlier `/touch` timeout (see `docs/AUTH-SETUP.md`), most likely the same IPv6-routing flakiness. **No code change was made for this** — there is nothing in this app's Clerk integration to fix, and reload is the correct remedy.

**One real, narrow consequence of that was fixed: cover upload could hang forever with no visible failure.** When Clerk's session is unavailable (script load failure, or any other upstream stall), `createCoverUploadUrl`'s promise never resolves, so the upload progress bar sat at its initial `0.0 KB` state indefinitely — waiting on a promise that was never going to settle, rather than reaching the card's own `failed` state (which already existed and already renders correctly for other failure modes). Fixed in `cover-thumbnail-card.tsx`: `uploadFor` now wraps its whole body in `try/catch` and races both Server Action calls (`createCoverUploadUrl`, `setBookCover`) against a 20-second `withTimeout` helper, so a stalled upstream dependency reaches `{ status: "failed" }` with a specific message and the existing `Retry` action, instead of hanging. This is a general resilience fix — it protects against any stall (auth, network, server), not specifically against Clerk's load failure.

**Open questions from prompt 21 — now resolved, see the UX pass below:**

1. ~~Delete `/books/<id>/chapters/new`, or keep it unlinked?~~ **Kept and wired.** It persists through `createChapter` and is the destination of `Add chapter` in edit mode.
2. ~~Two ember buttons on the book editor.~~ **Resolved by consequence.** `Create chapter` left with the composer in edit mode, and `Save` renders `outline` when clean. Create mode still has two (`Create Story` + `Create chapter`) — the composer belongs there, so this is the one case left to decide.
3. The formatting toolbar exists on the Chapter editor's script card, not the composer's. Still open, but narrower now: the composer is create-mode only, so this only affects first-chapter authoring.

---

### UX pass (post-prompt-15, pre-prompt-16)

A review of the Book editor and Chapter editor against real content. Five changes, plus one prerequisite that had to land first.

**The composer is create-mode only.** In edit mode it duplicated the whole Chapter editor — script, narration and settings cards — under the book's own form, so the book page did two unrelated jobs and ran past 3,000px before reaching the Chapters table. It stays in create mode, where it earns its place: a new story and its first chapter in one pass, with no round trip through a book id that does not exist yet.

**That change had a prerequisite, and shipping without it would have been a regression.** `Add chapter` in edit mode now navigates to `/books/<id>/chapters/new` — a screen that still toasted *"Validated. Chapter creation isn't wired to a backend yet — nothing was saved."* True when written, false since prompt 14, and it sat stranded while the composer saved the identical form through `createChapter`. An operator reaching that route lost their work behind a success-coloured toast. It is wired now, with error handling and navigation into the new chapter.

> The general lesson: **two surfaces for one job drift, and the neglected one rots silently.** Removing a duplicate means first checking the survivor actually works — `grep` for the action the duplicate called and confirm the other path calls it too.

**A published book with no synopsis or genres now says so.** The schema permits it (none of those fields has a minimum), so nothing flagged a live book with nothing to show on its detail page and no way to be browsed. The Status field renders `Published · missing synopsis, genres.` in warn colour. Deliberately **not** validation: operators publish deliberately incomplete books, and blocking that would be wrong. Report the gap, leave the decision — the same shape as prompt 16's undetected-duration rule.

**Chapter state is a row of pills, not muted helper text.** `9 chapters · 9 of 9 with text · 0 of 9 with narration`, with `status-pill--warn` on any incomplete count. It was the most useful line on the page in its least prominent position.

**`Save` reports state instead of only withholding itself** — `outline` + `Saved` when clean, ember + `Save` when dirty. A disabled ember at low opacity read as a failed render.

**The Chapter editor's preview starts collapsed** unless the text already contains markup, and expands on first toolbar use. With no markup both panes render identical prose, so the split halved the editing width for nothing. (The detection regex is deliberately loose and can false-positive on prose containing `snake_case`; it self-corrects and is cosmetic.)

---

**Prompt 16 (Audio upload, resumable)** wired real narration uploads into the `audio` bucket via `tus-js-client`, with `app/actions/audio.ts` holding four actions: `createAudioUploadUrl` (validate + mint the path), `setChapterAudio` (persist the five `audio_*` columns), `removeChapterAudio`, `discardAudioUpload` (clean up a cancelled transfer), plus `createAudioPlaybackUrl`.

**The prompt's authorisation design could not work, and only a live probe revealed it.** Prompt 16 specified `createSignedUploadUrl` + the `x-signature` header. Against the live project: `x-signature` is rejected at JWT parsing (`Invalid Compact JWS`), and the same token sent as a bearer authenticates and then fails `audio_insert` with *"new row violates row-level security policy"* — a signed upload token carries no Clerk identity, so `is_admin()` is false. **The two auth models do not meet.** The browser now sends the operator's own Clerk session token, exactly as `createSupabaseClient` does everywhere else, and RLS stays the boundary. Note this project's Supabase keys are the newer non-JWT `sb_publishable_*` / `sb_secret_*` format, which the resumable endpoint also rejects at parse — so **that endpoint is unreachable from any Node script here.**

**Three tus settings are load-bearing and were each a real bug when wrong:**

- `chunkSize: 6 * 1024 * 1024` — Supabase's docs say *"it must be set to 6MB (for now) do not change it"*.
- `uploadDataDuringCreation: false`. With it **true**, tus sends the first chunk as the body of the creation POST; paired with the mandatory 6 MB chunk that makes every creation request a 6 MB upload. It also meant the first 6 MB moved before `onProgress` ever fired, so progress started at a lie.
- `storeFingerprintForResuming: false`, plus an explicit purge of stale `tus::*` keys before each upload. Fingerprints cannot work here: every attempt mints a fresh signed path, so a stored fingerprint names an upload URL whose token no longer exists. Left on, one failure made every later Retry try to **resume a dead URL** — failing inside the client with nothing in the server log and no request in the Network panel. **So resumption across a page reload is NOT achieved; Retry restarts.** Prompt 16 permits that provided it is said plainly rather than pretended.

**A null duration is a third state, and the mappers were lying about it.** `loadedmetadata` reports `Infinity`/`NaN` for some encodings, so a file can be validly in storage with no duration ever measured. `toAudioAsset` coerced `?? 0` and `?? "detected"`, rendering an unmeasured file as **`Duration 00:00 · Detected`** — a confident claim about a measurement that never happened. `AudioAsset.durationSeconds` and `.durationSource` are both nullable now; the card renders a `status-warn` *Duration not detected* pill with `Edit duration` beside it, and neither badge when the source is null.

**The audio bucket is private, so `AudioAsset` carries a `path`, not a `url`.** `storageUrl` builds `/object/public/…`, which returns **400** against a private bucket (measured; a signed URL returns 200 with the bytes). Playback signs on demand in the one card that streams, rather than making the mappers async — `audio.url` had exactly two readers, so the query layer never needed `Promise.all` over every row. That also deleted `audioPathFromUrl`, a helper that reverse-engineered a path out of a URL. Several `cdnDomain` parameters fell dead as a consequence and were removed: a parameter named for URL-building implies URLs are still built there.

**Free-plan Supabase has a FIXED 50 MB per-file upload ceiling that no bucket setting can raise.** The `audio` bucket says 100 MB and `SETTINGS_DEFAULTS.maxAudioSizeMb` said 100, so the card advertised a limit the platform refuses and a 60 MB file failed mid-transfer with `413 Maximum size exceeded`. The default is **50** now, so oversized files are refused at selection. On Pro this becomes configurable — raise it there, or set `app_settings.max_audio_size_mb`. Prompt 16's premise of *"20 to 100 MB narration"* does not hold on the free plan.

> **The debugging lesson, which is the part worth keeping.** That 413 cost four wrong diagnoses — stale fingerprints, the bucket's own size limit, the creation body, then DNS — and three Node probes that each died at `Invalid Compact JWS` before ever reaching a size check. **One click on the browser's Network → Response tab settled it: `Maximum size exceeded`.** When a failure only reproduces in the browser, ask for the response body before building another probe. A probe that cannot authenticate the way the real client does is not evidence, and reporting it as though it were is worse than having no probe at all.

**Uploads longer than a minute failed partway, from an expired token (2026-09-23).** A narration file under the 50 MB ceiling failed with the card's catch-all *"Upload failed. Check your connection and retry."* Cause: the Clerk session token was fetched **once** and replayed as a static `headers.authorization` on every 6 MB chunk. Clerk session tokens live **60 seconds** — the same lifetime prompt 12's storage probes recorded — so any transfer lasting longer than that began sending an expired token mid-upload and Storage rejected the next PATCH. **The failure scaled with upload time, not file size**, which is why "it's under 50 MB" did not rule it out. Fixed with `onBeforeRequest`, which calls `getToken()` per request; Clerk returns its cached token and mints a fresh one only near expiry, so the per-chunk cost is negligible. A null token throws `session expired` rather than sending an unauthenticated request.

**Three defects in the error mapping hid it, and each is worth recognising again:**

- **The fallback named the one cause already ruled out.** It read *"Check your connection"* — but network failures have their own branch immediately above it, so reaching the fallback meant the network was *not* the problem. It now states the HTTP status (`storage returned 403`) and points at the console, where `onError` logs the full error every time.
- **The response body was never read.** `String(error.originalResponse)` is `"[object Object]"`, so every reason Storage put in the body was invisible to the matching. It now reads `originalResponse.getBody()`.
- **The word `expired` matched the wrong branch.** A `jwt expired` body would have been reported as *"Upload link expired after 24 hours"* — right word, wrong cause, wrong remedy. Auth is now matched first, and a row-level-security denial is split from an expired token: both arrive as 403, and only the second is fixed by retrying. Status codes are now matched on the **number**, not by scanning the text, which also contains URLs and base64 upload ids that can hold `409` or `410`.

**That first fix was necessary and not sufficient — same day, second attempt.** The upload still failed, now with the correct *"sign-in lapsed"* message. The dev overlay's call stack put the failure at tus `upload.js:699`, the **chunk `PATCH`**, so creation had succeeded and a later chunk was refused on auth despite a fresh `getToken()` per request. Measured rather than guessed: clock skew **+1.7s** (ruled out), and one 6 MB chunk takes **~5s** to reach Cloudflare's nearest edge from this machine, longer to `us-east-1`. The gap is that `getToken()` keeps serving its **cached** token until ~10 seconds before expiry, so a chunk can start holding a token with seconds to live. Each request now decodes the token's `exp` and forces `getToken({ skipCache: true })` below 45 seconds, so every chunk starts with most of a minute. A failed refresh falls back to the cached token rather than failing the chunk.

**Verified in the browser, 2026-09-23.** After the second fix, a **29.7 MB `.wav` (10:48)** uploaded end to end with its duration detected — the size of file that had been failing. At ~5 seconds per 6 MB chunk that transfer runs well past the 60-second token lifetime, so it exercises exactly the path that broke. **Two attempts were needed, and the order is the lesson:** the first fix (a token per request) was reasoned from the code and was incomplete; the second came from measuring skew and chunk time and reading which request the stack said had failed. Measure first.

**One inconsistency left in place, deliberately.** The card's constraint line advertises `.aac` because an operator added it in Settings, but the `audio` bucket's `allowed_mime_types` does not include it and `MIME_BY_EXTENSION` has no entry for it. An `.aac` file is refused **before** upload with a specific message (*".aac is configured in Settings but not supported for upload yet"*), so nothing breaks silently — but the copy promises a format the platform refuses. Resolve it one way or the other: add `audio/aac` to the bucket and the map, or remove `.aac` from Settings.

**The first diagnostic log was useless, and that is its own lesson.** It logged `{ status, error }`, and the Next.js dev overlay rendered it as **`{}`** — an `Error` serialises to nothing — so the one line added to capture evidence captured none the first time it fired. It now logs a single plain string: which request (`POST`/`PATCH`/`HEAD`), the status, **how many seconds the token had left when sent**, and the response body. That last field is what separates "the token expired" from "a valid token was refused", which otherwise look identical. The token itself is never logged. **Log diagnostics as strings, not objects, anywhere a dev overlay or error reporter may serialise them.**

Probed with 11 cases (both known expired-token phrasings, RLS, a null session, 413, 415, 404, 409, offline, an unknown 500, and a URL containing `409`/`410`), all passing, and `tokenSecondsLeft` with 5 more (fresh, near-expiry, expired, missing `exp`, garbage — including base64url payloads containing `-`/`_` with padding stripped). **The expired-token response wording is assumed, not captured** — the first real failure after this fix will log the actual body to the console, and if it reads differently the auth branch's pattern should be widened to match it.

**`deleteBook` no longer orphans storage.** It read nothing before deleting, and chapters cascade via the foreign key the instant the book row goes — so every audio path became unrecoverable at exactly the moment it was needed. It now collects `cover_path` and every chapter `audio_path` **before** the delete (one `Promise.all`), then removes the objects after the row, tolerating and logging a failed delete rather than failing the action: the book *is* gone, and reporting failure would claim otherwise. Verified end to end against live storage — seeded a real cover and audio object, deleted the book, confirmed both objects removed. `scripts` was deliberately left out at the time, since nothing wrote to that bucket yet and speculative cleanup for an unpopulated path is worse than none. **Prompt 17 populated it and extended the same collect-then-delete pass to cover it** — verified the same way.

**Prompt 17 (Script upload and parse)** moved extraction off the client and started keeping the source file. `app/actions/scripts.ts` holds four actions: `createScriptUploadUrl` (validate format and size, mint a signed URL under `scripts/<bookId>/<chapterId>/`), `extractAndSetChapterScript` (download, extract, normalise, persist `script_text`/`script_path`/`script_file_name`, revalidate), `discardScriptUpload` and `removeChapterScript`. The mechanics of normalisation and the server-side boundary are under **Upload Rules → Scripts** and **Script formatting and the preview pane**; not restated here.

**`ScriptAsset` gained a `path`, which made a real state representable for the first time.** 38 existing chapters carry `script_text` with no `script_path` — text typed or pasted directly, or extracted client-side before this prompt. Without `path` on the type, "has text" and "has a source file" were the same bit, so those rows would have rendered a `Replace file` button over a file that does not exist. They now show `Choose file` instead, and the card distinguishes the two cases by construction rather than by a comment asking the next reader to remember.

**Two controls were dead when first written, and every gate passed.** `Replace` and `Remove` set state that nothing rendered — the confirmation dialogs did not exist yet — so both buttons were inert. Typecheck, lint and build were all clean, because a `useState` setter with no consumer is valid code. Caught by walking the states the card can actually reach rather than by trusting the gates. This is the same class as the Manuscript card's unreachable file input (see *Leave a way out of every terminal state*): **a control that sets state is not a control until something renders that state.**

**`acceptedScriptFormats` now comes from `app_settings`**, threaded through all three script cards and their five call sites, replacing the `SETTINGS_DEFAULTS` constant each read locally. That closes the same gap flagged against `NarrationAudioCard` in prompt 13 — an operator editing accepted formats in Settings now sees every constraint line and every `accept=` attribute change together.

**The file name renders from the server row, not from form state.** An upload extracts and persists server-side and then revalidates, so pushing the extracted text back through react-hook-form would mark the form dirty over work already saved — and leave `Save chapter` enabled with nothing to write. Same reasoning that took narration out of `audioDirty` in prompt 16. `scriptFileName` stays in the schema and in the submit payload so an ordinary Save still preserves it.

**Partly verified against live storage — and reported as more than that, which was wrong.** Two probes. The round trip minted a URL, `PUT` a chapter containing a redundant heading, CRLF endings, `**bold**`, smart quotes and a five-blank-line run, downloaded it server-side and normalised: `HTTP 200`, heading stripped, CRLF gone, markup and smart quotes intact, blank run collapsed, whitespace-only correctly reported unreadable. The second seeded a script object, ran `deleteBook`, confirmed the bucket left clean. Both genuinely passed.

> **Correction (2026-09-17).** This paragraph originally opened *"Verified against live storage, not inferred"*, and that claim was false for the case that mattered most. **Both probes used a `.txt` file.** `extractAndSetChapterScript` branches on extension, and only the `.docx` arm calls `extractDocxTextFromBuffer` — so the probe never executed it, and **every `.docx` upload through this action threw**. The cause: `mammoth.extractRawText({ arrayBuffer })` is browser-only. mammoth's `browser` field swaps `lib/docx/files.js` for a browser build, and only that build reads `arrayBuffer`; the Node build takes `path` or `buffer` and rejects anything else with `Could not find file in options`. Fixed by passing `{ buffer: Buffer.from(...) }`, verified against mammoth's own fixtures and a live upload.
>
> **The rule this earns: a probe that exercises one branch of a format switch verifies that branch and nothing else.** `.txt` and `.docx` take different code paths by design, so a `.txt` probe is not evidence about `.docx` — and calling it "verified end to end" made a stronger claim than the evidence supported. Probe every branch a switch can take, or name the branch that was actually tested.
>
> It stayed hidden for two prompts because the call site wrapped extraction in a bare `catch {}`, which discarded `Could not find file in options` and re-surfaced it as a generic "text not imported" — reading like a bad document rather than a broken call. **Both call sites now `console.error` the real exception.** See *Debugging Playbooks*: an error you swallow is an error you will diagnose by guessing.

**Prompt 10 (Bulk script import)**, implemented 2026-09-17, out of sequence and rewritten first. Four new files: `lib/bulk-import.ts` (pure parsing and conflict evaluation), `app/actions/bulk-import.ts` (four actions), `books/[bookId]/import/page.tsx` (server shell), `components/books/bulk-import-screen.tsx` (the workflow). One edit to existing code: two entry points in the Chapters card.

**The prompt was rewritten before implementation because most of it no longer described this app.** It specified `data/mock-catalog.ts` (deleted in prompt 13), forbade creating any Supabase client or Server Action, and told the implementer to mark `.docx` rows unreadable pending approval of `mammoth` — approved and shipped in prompt 17. The rewrite is recorded in the prompt file itself.

**Prompt 18 was superseded rather than implemented, and that was the substantive finding.** It opens *"Study the existing Bulk script import screen (`app/(dashboard)/uploads/bulk-import/page.tsx`), the pure parser in `lib/bulk-import.ts`"*. Neither existed: prompt 10 was never built, and `/uploads` had been removed from the sidebar along with both route files. A grep for `bulk-import|bulkImport|/uploads` across `src/` returned zero matches. Implementing 18 as written would have meant wiring up a screen that was not there. **Check that a prompt's anchors exist before starting it** — the build's own route listing settled this in seconds.

**Two of prompt 18's instructions were deliberately not carried over.** It asked for a shared `lib/script-text.ts`; `lib/script-normalise.ts` already *is* that module and `lib/docx.ts` already exposes both a browser and a server entry point, so creating a third would have been the duplication the instruction existed to prevent. It also required virtualising the preview table, which needs `@tanstack/react-virtual` — not installed, and AGENTS.md forbids installing without asking. Batches are capped at 150 files instead. **Raise that cap only alongside real virtualisation.**

**Bulk and single-file import share one pipeline, by construction.** `ingestImportedScript` calls the same `extractDocxTextFromBuffer`, the same `normaliseScriptText`, and the same `hasReadableText` gate as `extractAndSetChapterScript`, so the same file produces byte-identical `script_text` through either path. This is the reason prompt 17 moved extraction server-side: a second client would otherwise re-implement the rules or skip them.

**The client and the server call the same `evaluateBatch`.** The preview renders it locally; `preflightBulkImport` re-runs it against freshly-read chapter numbers and returns authoritative rows. When the two disagree — another operator added chapters while the files sat in the dropzone — the screen shows the corrected statuses and **imports nothing on that call**. A preview that disagrees with what the import does is the defect this design exists to prevent.

**One activity entry per batch, not one per chapter.** Per-row actions skip `revalidatePath` entirely; `finalizeBulkImport` is the batch's only cache invalidation and its only log write. 148 rows would otherwise mean 148 log entries and 148 revalidations. It runs even when rows failed, and even when the batch aborted — rows that already settled changed the book, and the screens must reflect them.

**Partial success is designed for, not tolerated.** A row whose chapter is created but whose extraction fails leaves a real chapter with `script_text` null. It is never rolled back: the chapter appears in the Dashboard's Needs attention queue and is fixable in the Chapter editor, and the failure copy says so — *"Chapter created, text not imported. Fix in the chapter editor."* Deleting it would discard a row the operator may have already edited.

**An RLS rejection aborts the batch; a per-row failure never does.** A permissions failure will fail identically for all 147 remaining rows, so stopping is kinder than 147 more identical errors. Everything else — a bad file, a duplicate number, a dropped connection — fails its own row and lets the batch continue.

**Probed before shipping**, because gates cannot see runtime failures. 36 probes against `parseFileName`/`evaluateBatch` covering the contract table, allocation collisions, duplicates, ordering and determinism; then a live round trip — mint a signed URL, `PUT` (HTTP 200), download server-side, normalise — confirming the heading stripped, CRLF gone, `**bold**` and smart quotes intact, blank runs collapsed, bucket clean afterwards.

**That round trip used `<uuid>.txt`, and inherited prompt 17's blind spot exactly.** The `.docx` arm was never executed here either, so bulk import shipped with the same broken mammoth call — see the correction under prompt 17 for the mechanism and the rule. Both were fixed together.

**Four defects survived every gate and were found in the browser, three of them in the preview table.** Worth listing, because they share a shape:

1. **`no_number` was a dead end.** A file whose name carried no number was allocated one, that number was rendered into an editable input, and the row then reported *No number found* with its checkbox disabled — the screen showing a resolved number while the status denied it, and the only escape being to retype the number already on display. The status was **deleted**, not patched: an allocated number continues from the book's highest chapter and skips anything claimed, so it *is* a resolution.
2. **A non-global regex.** `SEPARATORS` had no `g` flag, so `String.replace` substituted one separator and left the rest — `Say_It_Before_You_Stop_Trying` became `Say It_Before_You_Stop_Trying`, which reads as a truncated title rather than an unreplaced one.
3. **Every row arrived unchecked**, so the button permanently read `Import 0 chapters`. The auto-check lived in a `useEffect` over the evaluated rows, guarded by a "have I considered this row?" ref so an operator's unchecking would not be undone — but the guard marked rows considered on a pass where nothing was checked. Fixed by moving the decision into `addFiles`, the one moment the question has an unambiguous answer: the row did not exist a line ago, so nothing can have decided about it. The effect and the ref were deleted.
4. **`JWT not yet valid`** on clicking Import — the dev machine's clock running 2–3s behind Supabase, so Clerk minted tokens whose `nbf` was in the future. Three separate faults: `withRetry` did not treat it as transient, `classifyDbError` filed it under `unknown` (whose branch returns `error.message` raw, which is why Postgres text reached the screen), and `QueryErrorCard` had no guidance for it. Now a `skew` kind, classified **before** the network test, retried on a longer delay than a network blip because the wait must outlast the clock difference, with copy naming the actual remedy.

> **The shape they share.** Every one typechecked, linted and built clean. A dead-end status, a missing regex flag, a state guard that eats its own initial decision, and an error class that falls through to a raw-message branch are all *valid code*. This is the fourth entry in this file making the same point (see also prompt 17's dead controls and the Manuscript card's unreachable input) — **the gates prove the code compiles, never that it does the thing.** Walk the states a screen can actually reach.

> **Two probe failures were the probe's fault, not the code's, and saying so mattered.** One compared objects with `JSON.stringify`, which is key-order sensitive — all three allocated numbers were correct. The other asserted that `The 39 Steps.txt` parses to chapter 39, under a heading reading *"must NOT find a number"*. The code was right: digits must be **leading** to count, so that file is an unnumbered chapter titled "The 39 Steps". The temptation in both cases is to edit the expectation until it matches the output; the discipline is to work out which of the two is wrong first, and say which.

**Three defects were caught by reading the new code rather than by any gate**, all of which typechecked cleanly: a `useRef` referenced by a `useEffect` declared above it (a TDZ throw at runtime — `const` is not hoisted), a progress denominator computed from settled rows rather than batch size (`3 of 3` with nine rows still queued), and a `<Link>` used without its import. The first two are the same family as prompt 17's dead controls: **valid TypeScript, broken page.**

**Prompt 19 (States pass)**, implemented 2026-09-18, closes the series. No new features: every screen already worked on the happy path, and this made them behave when data is absent, slow or broken. Verified in the browser across all five of its runtime checks.

**The prompt was rewritten first**, like 16, 17 and 10 before it, because three of its seven sections described an app that no longer existed — `/uploads` and `/uploads/bulk-import` boundaries for deleted routes, in-page skeletons that had already been replaced, and a `New book` action renamed app-wide. The rewrite is recorded in the prompt file.

**`retry()`, not `reset()` — and the existing boundary was on the wrong side of it.** On next 16.3.5 both props exist and they are not interchangeable: `reset()` clears error state and re-renders *without re-fetching*, so against a Supabase read that is still failing it renders straight back into the same error and reads as a dead button. `retry()` re-fetches. `(dashboard)/error.tsx` predated this prompt, used `reset()`, and carried a comment asserting that `reset()` "re-renders the segment" — describing the wrong prop's behaviour for this version. Migrated, comment corrected. **Confirmed in the browser**: broke `NEXT_PUBLIC_SUPABASE_URL`, loaded the boundary, restored the URL, and pressed `Try again` *without reloading* — the books loaded, which only a re-fetch can do.

**Six boundaries share one `RouteErrorCard`** rather than existing as six near-identical files that would drift. What each must get right lives there once: `error.message` never rendered (Next redacts it in production anyway, and in development it reads as a stack trace to an operator who cannot act on it), `error.digest` always rendered as the only handle on the server-side stack, `console.error` on mount.

**A thrown error and a failed `QueryResult` are different paths, and must stay that way.** Most reads here return `{ok:false}` and never throw — which is why `QueryErrorCard` exists and why the `"Could not count missing audio: "` incident was fixed in `lib/db-errors.ts` rather than in a boundary. Routing `QueryResult` failures through a boundary would discard the error kind and the specific copy that goes with it.

**`notFound()` is for an absent row, never for a failed read.** Four pages converted from inline "not found" cards to `notFound()`, and in every one the `!result.ok` branch kept its `QueryErrorCard`. Collapsing the two would tell an operator their book was deleted when it is merely invisible to them behind RLS.

**`global-error.tsx` inherits nothing** — it replaces the root layout, so it declares its own `<html>`, `<body>`, `globals.css` and both font families, and its recovery is a plain `<a>`. That anchor is the one place `@next/next/no-html-link-for-pages` is wrong and is suppressed on a single line with the reasoning: `<Link>` performs a client-side navigation *inside the tree that just failed*, so it would likely land back in the same error, while a full document load is the actual recovery. Verified in the browser — the card renders with correct fonts and background, not the unstyled serif that a missing stylesheet would give.

**The Dashboard's activity card streams.** It was extracted into its own async component that runs its **own** query — a Suspense boundary only defers work that starts inside it, so a result awaited in the page and passed down as a prop would already have blocked the page. The tiles and the work queue are what an operator opens the Dashboard for; on a ~450ms-per-query database, letting the activity log resolve separately gets the useful half of the screen up a round trip sooner.

**Two things were deliberately not done.**

- **The Book editor's chapters table is not split.** It would mean lifting the table out of `BookEditor`, a client component owning the whole page through `FormProvider` — a structural happy-path change in a prompt that forbids them without asking. Flagged rather than forced; worth its own change if wanted.
- **Offline disables nothing.** The original required disabling every save and upload while offline. `navigator.onLine` reports whether a network interface is up, not whether anything is reachable: it returns `true` on a connected-but-dead network and `false` on some VPN configurations, so it would both fail to block when it matters and block saves that would have worked — while touching every form in the app. The banner informs; the existing error handling already catches a save that fails. Real gating needs a reachability check, as its own prompt.

**Event tracking (§7) was recommended against, not deferred.** This is a single-operator internal tool; the questions tracking answers are ones the operator can answer directly. The smallest future version is one `lib/track.ts` with a no-op default and four named events — not worth a dependency now.

---

### Team management, deployment and the rename (2026-09-18, post-prompt-19)

Work after the prompt series closed. Recorded here because none of it belongs to a prompt, and because four separate investigations today each ended at the same root cause.

**The Team card was fiction, and the fix had to start by refusing a feature.** It rendered three invented people from a `SETTINGS_TEAM` fixture, with a `Remove` link that mutated local state and a `Send invite` button whose own comment admitted it did nothing. Making it real surfaced a design question that could not be answered in code: the card offered **Admin / Editor / Audio Master**, but every gate in this app is `metadata.role === "admin"`. Inviting someone as an Editor would have created a user who **cannot sign in at all**. The dropdown is gone; the role is stated as Admin with a line explaining why. Bring the other roles back when there is behaviour behind them, not before.

`app/actions/team.ts` now reads live users and pending invitations from Clerk — there is no `team_members` table by design, and a local roster would drift the moment someone is removed in the Clerk Dashboard. `TeamMemberRecord` models three states a fixture could not: **Admin**, **Invited** (accepted nothing yet), and **No access** (a real Clerk user carrying no role, who cannot sign in). The third one immediately exposed an existing account in that state.

**`removeTeamMember` went through three spellings before it deleted the role, and a fourth later the same day replaced the whole approach.** `updateUser(id, {publicMetadata:{role:null}})` is deprecated for metadata and stored `{"role":null}` — the key still present. `updateUser(id, {publicMetadata:{}})` was worse: that path **merges**, so `{}` merges nothing and the role survives — a Remove button reporting success while revoking nothing. `replaceUserMetadata(id, {publicMetadata:{}})` was the correct fix for clearing a role, verified against the live instance: `updateUserMetadata` deep-merges, `replaceUserMetadata({})` clears. **Confirm merge-vs-replace empirically before trusting either.** That merge-vs-replace finding still stands as a general Clerk lesson — but `removeTeamMember` no longer calls either method. See "Delete means delete" below for what replaced it and why.

**Read Clerk's structured error codes, never its message.** `ClerkAPIResponseError.message` is only the HTTP status text — `"Unprocessable Entity"` — so an earlier handler that regex-matched `/duplicate|already exists|taken/` against it could never match, and every duplicate invitation surfaced as *"check your connection"* over a request that arrived and was understood perfectly. Branch on `errors[0].code`: `form_identifier_exists`, `invitations_not_supported`.

**An invitation needs a sign-up surface, and it needs an absolute URL.** Two failures, both only visible in a browser. `redirectUrl` was passing `NEXT_PUBLIC_CLERK_SIGN_IN_URL`, the bare path `/sign-in`, which Clerk resolved against **its own** `*.accounts.dev` domain — Accept landed on a 404 on Clerk's host. And the target was wrong even absolute: the email's Accept button carries `__clerk_status=sign_up`, so `<SignIn>` cannot complete it. `/accept-invitation` renders `<SignUp>` and is public in `proxy.ts`. This narrows the "no sign-up route" rule rather than reversing it — Clerk only completes the flow with a valid `__clerk_ticket`, so it cannot be used to self-provision. **A deployed environment must set `NEXT_PUBLIC_APP_URL`** or every invitation points at `localhost`.

**Deployed to Vercel at `talebrim.com`** (Cloudflare DNS, CNAME on `@`, **proxy disabled** — Cloudflare proxying terminates TLS itself and Vercel can never issue its certificate). Still on the **development** Clerk instance, deliberately: see Deferred Security Tasks item 3, which now records the four symptoms that all trace to it.

**One fix crossed from the browser back into the code, and it is filed in the playbooks.** A script upload persisted, revalidated, and displayed nothing until a manual reload. The mechanism — RHF not re-seeding from a changed prop, and `formState` being unusable as an effect's comparison baseline — is under **"Debugging `setState`-during-render"**, because it is the same library and the same family of trap. Not restated here; one canonical copy.

> **The pattern across today: four symptoms, one cause.** Invitations landing in spam, `[Development]` in email subjects, the "Development mode" badge under the avatar, and `pk_test_` keys were each investigated as separate problems before the common cause — a development Clerk instance — was obvious. When several unrelated-looking symptoms appear at once, look for the shared upstream before fixing any of them individually.

**Delete means delete, at explicit request — `removeTeamMember` now calls `clerkClient().users.deleteUser(id)`, irreversibly.** It cleared the role until this point, keeping the account intact: defensible in isolation (reversible, preserved an identity that might be used elsewhere), but it did not match what the button looked like it did. A deleted operator stayed in the roster as **No access** with a live `Remove` link beside them, so clicking it again reported success and changed nothing — the same "control that reports success while doing nothing" defect this codebase keeps rediscovering, except the *copy* was wrong this time, not the code. Asked directly, the answer was to make deletion real rather than to keep patching the appearance of it.

Every layer had to change together, or the UI would go on promising something the action no longer did:

- The confirmation dialog previously said *"Their account is not deleted, and access can be restored by inviting them again."* That line is now the opposite: *"…will be permanently deleted — not just their access. This can't be undone. Adding them back later means sending a fresh invitation."*
- Dialog title, both buttons, the row-level trigger, its `aria-label`, and the success toast all say **delete** — none still says "remove" while the action underneath deletes.
- The self-removal guard (`userId === actorId`) stays, and matters more now: it used to prevent a reversible lockout, and now prevents an **irreversible** one — deleting your own account with no recovery path from inside the app.
- `revokeTeamInvitation` is unaffected and is the sibling for someone who never accepted: it deletes the invitation, not an account.

**The lesson: when an action's severity changes, audit every string that describes it, not just the function that performs it.** A destructive action behind reassuring copy is worse than a merely-confusing one — the operator has no reason to hesitate.

**Sidebar and every "Books" screen label renamed to "Stories."** 16 files, all breadcrumb `label:` values and page `title`s — the sidebar nav item, the list page, every error/not-found boundary under `/books`, and the bulk-import screen. `/books` stays the URL path and `bookId` stays the internal name deliberately: renaming those would mean new routes and redirects for a change nobody using the app would ever see, since paths are not displayed. This is a display-label rename only, done everywhere at once so a breadcrumb never disagrees with the sidebar it came from.

---

## Final Reminder

Before every feature implementation:

- Read this file
- Follow it strictly
- Build clean, simple code
- Replicate UI exactly when designs are provided
- Treat placeholder content as data, never as constants
- Never add a metric nobody asked for
- Make every missing asset fixable from where the operator is standing

<!-- BEGIN:nextjs-agent-rules -->

# This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->
