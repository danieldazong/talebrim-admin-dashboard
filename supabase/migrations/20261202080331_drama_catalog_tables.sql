-- The micro-drama catalogue, part 1 of 4: its tables, their triggers, who may
-- touch them, and reader_config() (the mobile app's prompt D03; architecture
-- § 9.2, § 9.5, § 9.8-§ 9.10, in the app repository's
-- docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: six new tables (series, video_assets, episodes, tags, series_tags, and
-- app_config with its one row), their triggers, row level security and
-- grants, and one function, reader_config(). The views, the buckets and the
-- broadcast are the next three files (20261202080338, 20261202080344,
-- 20261202080350).
--
-- WHY: every later group of the conversion points at series and episodes:
-- progress, follows and likes (D04), unlocks (D05), alerts and statistics
-- (D07), comments (D08). Admins write the catalogue through this dashboard
-- (D11, D12) and the video functions write video_assets (D09); viewers and
-- guests read it only through the views and reader_config().
--
-- ADDITIVE, WITH ONE OWNER-APPROVED CHANGE TO A TABLE THIS DASHBOARD OWNS:
-- activity_log gains two nullable columns, series_id and episode_id (on
-- delete set null), so a new entry can name the series or episode it
-- changed, beside book_id and chapter_id, which stay exactly as they are. No
-- row is written, and its policies (admins read and insert; no update or
-- delete for anyone) don't change. Nothing else that exists is altered:
-- books, chapters, app_settings, the legacy views, functions, buckets,
-- triggers and the `catalog` topic are untouched, and set_updated_at() and
-- set_published_at() are reused as they are.

-- Best effort: give up on a table lock after 5 seconds rather than queue the
-- dashboard's saves behind a long one (a local setting, gone at the end of
-- this migration's transaction). activity_log is the one busy table here.
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- series
-- ---------------------------------------------------------------------------

-- A story told in many episodes. Its maturity and status reuse the books'
-- enums, so "Mature 18+" (mature_17) and draft/published stay one rule each.
create table public.series (
  id uuid primary key default gen_random_uuid(),
  -- For share links (v1.1): lowercase words joined by single hyphens.
  slug text not null,
  -- Stored as typed; the app formats it for display.
  title text not null,
  logline text,
  synopsis text,
  maturity public.maturity not null default 'mature_17',
  status public.book_status not null default 'draft',
  -- In the posters bucket. No path means the app draws a placeholder.
  poster_path text,
  poster_width integer,
  poster_height integer,
  -- NO COLUMN DEFAULT on these two, on purpose: the dashboard's create action
  -- (D11) copies app_config's defaults in, so the defaults live in one place
  -- and a series written without them is refused, not silently given a
  -- number nobody chose.
  coins_per_episode integer not null,
  free_episode_count integer not null,
  release_status text not null default 'ongoing',
  -- BCP 47, e.g. en or pt-BR.
  original_language text,
  is_dubbed boolean not null default false,
  -- The language spoken in the video when it is dubbed; none means
  -- original_language. Generated captions need it (architecture § 9.2).
  audio_language text,
  -- The open content-source question (architecture § 20 item 1). Kept out of
  -- the views until it is answered.
  production_type text,
  -- Editorial order for viewers with no history, lowest first.
  feature_rank integer,
  -- Stamped once, the first time the series goes live
  -- (series_set_published_at, below).
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint series_slug_key unique (slug),
  constraint series_slug_format check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  constraint series_logline_length check (logline is null or char_length(logline) <= 120),
  constraint series_coins_per_episode_positive check (coins_per_episode > 0),
  constraint series_free_episode_count_non_negative check (free_episode_count >= 0),
  constraint series_release_status_check check (release_status in ('ongoing', 'complete')),
  constraint series_original_language_format
    check (original_language is null or original_language ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$'),
  constraint series_audio_language_format
    check (audio_language is null or audio_language ~ '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$'),
  constraint series_production_type_check
    check (production_type is null or production_type in ('live_action', 'animation', 'ai'))
);

comment on table public.series is
  'A micro-drama series. Written by admins through the dashboard; viewers and '
  'guests read published ones through series_catalog only.';
comment on column public.series.coins_per_episode is
  'Coins one locked episode costs. No column default: the dashboard copies '
  'app_config.default_coins_per_episode in when it creates a series.';
comment on column public.series.free_episode_count is
  'How many episodes, from number 1, start free. Used only when an episode is '
  'inserted without an access (episodes_set_access): lowering it changes no '
  'episode. No column default: copied from app_config.default_free_episodes.';
comment on column public.series.published_at is
  'When the series first went live, stamped by series_set_published_at. Kept '
  'through a take-down and a second publish.';

-- The dashboard's Series list filters by status.
create index series_status_idx on public.series (status);

-- ---------------------------------------------------------------------------
-- video_assets
-- ---------------------------------------------------------------------------

-- A video at the streaming vendor, referenced vendor-neutrally (architecture
-- § 6.12). Only service_role writes it (video-admin and video-webhook, D09);
-- admins read it. Vendor ids never reach a viewer: the views leave them out,
-- and playback (D09) is the only way one leaves the database.
create table public.video_assets (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  -- Cloudflare's video id, or Mux's asset id.
  provider_asset_id text not null,
  -- Mux only.
  provider_playback_id text,
  status text not null default 'uploading',
  -- The vendor's reason code, e.g. ERR_DURATION_EXCEED_CONSTRAINT.
  error_reason text,
  duration_seconds numeric,
  -- The uploaded file's size, from the webhook.
  size_bytes bigint,
  width integer,
  height integer,
  -- The caption files this video has, e.g. {en}: copies live in the captions
  -- bucket at <video_asset_id>/<language>.vtt.
  caption_languages text[] not null default '{}',
  -- MP4 downloads (v1.1).
  download_status text not null default 'none',
  thumbnail_seconds numeric not null default 1,
  -- Set when the video is replaced: a cleanup job deletes it at the vendor
  -- then (architecture § 6.5 step 7).
  delete_after timestamptz,
  -- The admin's Clerk id. Text, never uuid.
  created_by text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint video_assets_provider_check check (provider in ('cloudflare_stream', 'mux')),
  constraint video_assets_provider_provider_asset_id_key unique (provider, provider_asset_id),
  constraint video_assets_status_check check (status in ('uploading', 'processing', 'ready', 'error')),
  constraint video_assets_duration_non_negative check (duration_seconds is null or duration_seconds >= 0),
  constraint video_assets_size_non_negative check (size_bytes is null or size_bytes >= 0),
  constraint video_assets_download_status_check
    check (download_status in ('none', 'processing', 'ready', 'error')),
  constraint video_assets_thumbnail_seconds_non_negative check (thumbnail_seconds >= 0)
);

comment on table public.video_assets is
  'Videos at the streaming vendor, vendor-neutral. Written only by service_role '
  '(the video functions); admins read. Never exposed to viewers: the views omit '
  'every vendor id.';

-- ---------------------------------------------------------------------------
-- episodes
-- ---------------------------------------------------------------------------

-- One episode of a series. It is LIVE when its series is published, its
-- publish_at has passed and its current video is ready: episodes_catalog
-- (20261202080338) is the one place that rule is written.
create table public.episodes (
  id uuid primary key default gen_random_uuid(),
  series_id uuid not null references public.series (id) on delete cascade,
  number integer not null,
  -- Shown as "Episode 3" when empty.
  title text,
  -- NO COLUMN DEFAULT, on purpose: a missing value reaches
  -- episodes_set_access as null, which decides it from the series' free
  -- count. After that, only the dashboard's choice counts: an episode's own
  -- access decides, never its number.
  access text not null,
  -- None: a draft. Past: live. Future: scheduled.
  publish_at timestamptz,
  -- The current video. RESTRICT: a video an episode plays can't be deleted.
  video_asset_id uuid references public.video_assets (id) on delete restrict,
  -- A replacement still processing. SET NULL (this group's choice): an
  -- abandoned upload can be cleaned up without touching the episode.
  pending_video_asset_id uuid references public.video_assets (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint episodes_number_positive check (number > 0),
  constraint episodes_series_id_number_key unique (series_id, number),
  constraint episodes_access_check check (access in ('free', 'locked')),
  -- A foreign key target only: later groups (D04's likes, D05's unlocks) copy
  -- series_id beside episode_id and check the pair with a foreign key.
  constraint episodes_id_series_id_key unique (id, series_id)
);

comment on table public.episodes is
  'Episodes of a series. Written by admins through the dashboard and by the '
  'video functions; viewers read live ones through episodes_catalog only.';
comment on column public.episodes.publish_at is
  'Null: a draft. In the past: live, once its video is ready and its series is '
  'published. In the future: scheduled.';

-- The foreign keys into video_assets look rows up by these: without them,
-- deleting or replacing one video would scan every episode. The cascade from
-- series is served by episodes_series_id_number_key.
create index episodes_video_asset_id_idx on public.episodes (video_asset_id);
create index episodes_pending_video_asset_id_idx on public.episodes (pending_video_asset_id);

-- ---------------------------------------------------------------------------
-- tags and series_tags
-- ---------------------------------------------------------------------------

-- Genres and tropes. A tag turned off (is_active false) leaves every series'
-- tags in series_catalog at once, as well as the dashboard's picker.
create table public.tags (
  id uuid primary key default gen_random_uuid(),
  -- Lowercase words joined by - or _, so today's genre slugs (dark_romance)
  -- fit.
  slug text not null,
  label text not null,
  kind text not null,
  -- The dashboard's order, e.g. for Discover's tag strip.
  sort integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint tags_slug_key unique (slug),
  constraint tags_slug_format check (slug ~ '^[a-z0-9]+([_-][a-z0-9]+)*$'),
  constraint tags_kind_check check (kind in ('genre', 'trope'))
);

comment on table public.tags is
  'Genres and tropes, written by admins. A tag in use can''t be deleted (turn '
  'it off instead), and one turned off leaves series_catalog at once.';

-- Which tags a series carries, in its own order.
create table public.series_tags (
  series_id uuid not null references public.series (id) on delete cascade,
  -- NO CASCADE, on purpose: deleting a tag a series uses is refused, never
  -- silently taken off every series. Turn it off instead.
  tag_id uuid not null references public.tags (id),
  -- The lowest is the series' main tag. Not unique: the dashboard (D11)
  -- upserts the chosen rows, then deletes the rest.
  position integer not null,

  primary key (series_id, tag_id),
  constraint series_tags_position_non_negative check (position >= 0)
);

comment on table public.series_tags is
  'The tags a series carries, in its own order (lowest position first, the main '
  'tag). Written by admins.';

-- Deleting a tag checks it is unused through this.
create index series_tags_tag_id_idx on public.series_tags (tag_id);

-- ---------------------------------------------------------------------------
-- app_config (one row)
-- ---------------------------------------------------------------------------

-- The micro-drama app's settings. This group adds only the catalogue's keys;
-- later groups add theirs, each with a default. Admins read and update the one
-- row through the dashboard (D13's App settings); nobody inserts or deletes
-- one. The app reads it only through reader_config(), below. app_settings
-- stays for the read-and-listen app until D35.
create table public.app_config (
  -- Exactly one row: the only id allowed is 1.
  id integer primary key default 1,
  -- How many episodes a new series starts with free, and a new series' coins
  -- per episode: copied into a series when the dashboard creates it (D11).
  -- Counts, never prices. No column defaults: the values are the row's.
  default_free_episodes integer not null,
  default_coins_per_episode integer not null,
  -- Builds poster URLs: <poster_cdn_domain>/storage/v1/object/public/posters/<poster_path>.
  poster_cdn_domain text not null,
  -- A release can ask older builds to update. None: every build is fine.
  min_supported_app_version text,
  -- The thresholds of architecture § 12.2: below them the app shows no number.
  social_proof jsonb not null,
  updated_at timestamptz not null default now(),

  constraint app_config_single_row check (id = 1),
  constraint app_config_default_free_episodes_non_negative check (default_free_episodes >= 0),
  constraint app_config_default_coins_per_episode_positive check (default_coins_per_episode > 0),
  constraint app_config_min_supported_app_version_format
    check (min_supported_app_version is null or min_supported_app_version ~ '^\d+\.\d+\.\d+$'),
  constraint app_config_social_proof_object check (jsonb_typeof(social_proof) = 'object')
);

comment on table public.app_config is
  'The micro-drama app''s settings, one row (id 1). Admins read and update it; '
  'nobody inserts or deletes a row. The app reads its app-facing keys through '
  'reader_config(). Later migration groups add their own columns, each with a '
  'default.';
comment on column public.app_config.social_proof is
  'Thresholds below which the app shows no number (architecture § 12.2): '
  'like_count_min, comment_count_min, new_label_days, rising_top_percent, '
  'rising_min_viewers_24h, top_in_tag_min_series.';

-- The one row. The two defaults are the owner's numbers (D03, 2026-12-02: 10
-- free episodes, 20 coins per episode). poster_cdn_domain is the value of
-- app_settings.public_cdn_domain. social_proof holds architecture § 12.2's
-- starting values.
insert into public.app_config (
  id,
  default_free_episodes,
  default_coins_per_episode,
  poster_cdn_domain,
  min_supported_app_version,
  social_proof
) values (
  1,
  10,
  20,
  'https://fwjrdzzdtshbqrfkgivd.supabase.co',
  null,
  '{"like_count_min": 1, "comment_count_min": 1, "new_label_days": 14, "rising_top_percent": 10, "rising_min_viewers_24h": 200, "top_in_tag_min_series": 20}'
);

-- ---------------------------------------------------------------------------
-- activity_log: two new nullable columns (the one change to a dashboard table)
-- ---------------------------------------------------------------------------

-- So a new admin action can name the series or episode it changed (D11, D12),
-- beside book_id and chapter_id. SET NULL on delete, as book_id's is: deleting
-- a series or an episode keeps the audit entry and empties the id. That is the
-- foreign key's own action, so activity_log still has no update or delete
-- policy. Adding a nullable column with no default writes no row.
alter table public.activity_log
  add column series_id uuid references public.series (id) on delete set null,
  add column episode_id uuid references public.episodes (id) on delete set null;

comment on column public.activity_log.series_id is
  'The series an admin action changed, if any. Emptied when the series is '
  'deleted.';
comment on column public.activity_log.episode_id is
  'The episode an admin action changed, if any. Emptied when the episode is '
  'deleted.';

-- The set-null actions look entries up by these: without them, deleting a
-- series or an episode would scan the whole log.
create index activity_log_series_id_idx on public.activity_log (series_id);
create index activity_log_episode_id_idx on public.activity_log (episode_id);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------

-- updated_at, with the existing set_updated_at(), unchanged.
create trigger series_set_updated_at
  before update on public.series
  for each row
  execute function public.set_updated_at();

create trigger episodes_set_updated_at
  before update on public.episodes
  for each row
  execute function public.set_updated_at();

create trigger video_assets_set_updated_at
  before update on public.video_assets
  for each row
  execute function public.set_updated_at();

create trigger tags_set_updated_at
  before update on public.tags
  for each row
  execute function public.set_updated_at();

create trigger app_config_set_updated_at
  before update on public.app_config
  for each row
  execute function public.set_updated_at();

-- First publish, with the existing set_published_at() (20261006190100),
-- unchanged: it serves any row with a status and a published_at, and
-- series.status is the same enum as books.status. It stamps now() when a row
-- is inserted as published, or updated from anything else to published, and
-- has no value yet; a take-down and a second publish keep the first time.
create trigger series_set_published_at
  before insert or update on public.series
  for each row
  execute function public.set_published_at();

comment on trigger series_set_published_at on public.series is
  'Stamps series.published_at the first time a series goes live, with the '
  'function books_set_published_at uses. The catalogue uses '
  'set_published_at() now, so the function outlives the books table: D35 '
  'keeps it.';

-- Default access: when an episode is inserted without an access, free for a
-- number up to its series' free_episode_count, otherwise locked. A given value
-- is kept. INSERT ONLY, so lowering a series' free count later changes no
-- episode (architecture § 14.5): the dashboard lists them and asks.
create function public.set_episode_access()
returns trigger
language plpgsql
-- Empty search_path so the function cannot be steered to an object planted
-- earlier on the path. It runs as the caller (an admin or service_role), who
-- can read the series.
set search_path = ''
as $$
begin
  if new.access is null then
    new.access := coalesce(
      (
        select case when new.number <= s.free_episode_count then 'free' else 'locked' end
        from public.series s
        where s.id = new.series_id
      ),
      -- No such series: give the row a value so its foreign key refuses it
      -- (23503), which names the real problem, rather than the null check.
      'locked'
    );
  end if;
  return new;
end;
$$;

comment on function public.set_episode_access() is
  'Trigger only (episodes_set_access): fills a missing episodes.access from the '
  'series'' free_episode_count on insert. A given value is kept.';

-- Triggers only. Nothing should call it directly, and trigger firing does not
-- check EXECUTE, so no client role needs it. The project's default privileges
-- grant EXECUTE on a new public function to anon and authenticated by name,
-- so both are revoked explicitly.
revoke execute on function public.set_episode_access() from public, anon, authenticated;

create trigger episodes_set_access
  before insert on public.episodes
  for each row
  execute function public.set_episode_access();

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.series enable row level security;
alter table public.episodes enable row level security;
alter table public.video_assets enable row level security;
alter table public.tags enable row level security;
alter table public.series_tags enable row level security;
alter table public.app_config enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included, which RLS does not govern.
-- anon (a guest) gets nothing: guests read the catalogue through the views.
-- authenticated gets exactly the operations the policies below decide, and
-- they decide is_admin(): a viewer reads and writes none of it. service_role
-- keeps the default ALL and bypasses RLS (the video functions, D09).
revoke all on table
  public.series,
  public.episodes,
  public.video_assets,
  public.tags,
  public.series_tags,
  public.app_config
from anon, authenticated;

grant select, insert, update, delete on table
  public.series,
  public.episodes,
  public.tags,
  public.series_tags
to authenticated;

-- Read only: only service_role writes videos (video-admin, video-webhook).
grant select on table public.video_assets to authenticated;

-- Read and update the one row: no insert, no delete.
grant select, update on table public.app_config to authenticated;

-- Admins only. (select ...) makes Postgres check is_admin() once per
-- statement, not once per row.
create policy series_select on public.series
  for select
  to authenticated
  using ((select public.is_admin()));

create policy series_insert on public.series
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy series_update on public.series
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy series_delete on public.series
  for delete
  to authenticated
  using ((select public.is_admin()));

create policy episodes_select on public.episodes
  for select
  to authenticated
  using ((select public.is_admin()));

create policy episodes_insert on public.episodes
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy episodes_update on public.episodes
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy episodes_delete on public.episodes
  for delete
  to authenticated
  using ((select public.is_admin()));

create policy tags_select on public.tags
  for select
  to authenticated
  using ((select public.is_admin()));

create policy tags_insert on public.tags
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy tags_update on public.tags
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy tags_delete on public.tags
  for delete
  to authenticated
  using ((select public.is_admin()));

create policy series_tags_select on public.series_tags
  for select
  to authenticated
  using ((select public.is_admin()));

create policy series_tags_insert on public.series_tags
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy series_tags_update on public.series_tags
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy series_tags_delete on public.series_tags
  for delete
  to authenticated
  using ((select public.is_admin()));

-- Admins read videos; nobody but service_role writes them.
create policy video_assets_select on public.video_assets
  for select
  to authenticated
  using ((select public.is_admin()));

-- Admins read and update the one row; there is no insert or delete policy
-- (and no grant for either).
create policy app_config_select on public.app_config
  for select
  to authenticated
  using ((select public.is_admin()));

create policy app_config_update on public.app_config
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

-- ---------------------------------------------------------------------------
-- reader_config()
-- ---------------------------------------------------------------------------

-- The app-facing keys of app_config, for viewers and guests (architecture
-- § 9.8; the app reads them at D17), in one JSON object:
--   poster_cdn_domain, default_coins_per_episode, min_supported_app_version,
--   social_proof.
-- Not default_free_episodes: the app shows each series' live count. Never a
-- comment word list or a limit. Null when the row is missing, which the app
-- treats as an error rather than invent defaults (reader_settings()'s rule).
--
-- WHY A FUNCTION: app_config is admin-only, and a policy or a view for viewers
-- would hand them the whole row. A security definer function returns these
-- keys and nothing else. WHY anon TOO: guests watch free episodes and see
-- posters before they sign in.
--
-- LATER GROUPS REPLACE ITS BODY to add their app-facing keys (D05
-- earned_coin_expiry_days, D08 comments_enabled), keeping this signature: one
-- jsonb return needs no drop and create, so no live caller ever breaks. It
-- generates as `Returns: Json`, so the app reads the answer as untrusted data.
-- reader_settings() stays for the read-and-listen app.
create function public.reader_config()
returns jsonb
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select jsonb_build_object(
    'poster_cdn_domain', c.poster_cdn_domain,
    'default_coins_per_episode', c.default_coins_per_episode,
    'min_supported_app_version', c.min_supported_app_version,
    'social_proof', c.social_proof
  )
  from public.app_config c
  where c.id = 1;
$$;

comment on function public.reader_config() is
  'The app-facing keys of app_config, as one JSON object: poster_cdn_domain, '
  'default_coins_per_episode, min_supported_app_version, social_proof. Runs '
  'with definer rights so viewers and guests can call it; app_config itself '
  'stays admin-only. Null when the row is missing - callers must treat that as '
  'an error, not invent defaults. Later migrations replace the body to add '
  'keys, keeping this signature.';

-- Postgres grants EXECUTE to PUBLIC by default; name the audience explicitly.
revoke all on function public.reader_config() from public;
grant execute on function public.reader_config() to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database). Run the
-- later files' teardowns first (broadcast, storage, views), then:
-- ---------------------------------------------------------------------------
-- drop function if exists public.reader_config();
-- alter table public.activity_log drop column if exists episode_id;
-- alter table public.activity_log drop column if exists series_id;
-- drop table if exists public.app_config;
-- drop table if exists public.series_tags;
-- drop table if exists public.tags;
-- drop table if exists public.episodes;
-- drop table if exists public.video_assets;
-- drop table if exists public.series;
-- drop function if exists public.set_episode_access();
