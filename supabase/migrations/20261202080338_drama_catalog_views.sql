-- The micro-drama catalogue, part 2 of 4: the two views viewers and guests
-- read it through (the mobile app's prompt D03; architecture § 9.7).
--
-- WHAT: episodes_catalog (live episodes) and series_catalog (published
-- series, with their active tags and their live-episode counts).
--
-- WHY: viewers read the catalogue only through views (the app's AGENTS.md,
-- rule 3). The tables are admin-only (20261202080331), so these views are the
-- one way a viewer or a guest sees a series or an episode, and what a view
-- leaves out can't leak: no vendor id, no status, no production_type, and not
-- the series' default free count.
--
-- ADDITIVE: two new views. No table, legacy view, function or policy changes.
--
-- episodes_catalog IS THE ONE DEFINITION OF A LIVE EPISODE: its series is
-- published, its publish_at has passed, and its current video is ready.
-- D04's like policy, D05's lock rule, D07's job and D08's comments test "live"
-- by a row here, never by repeating the rule.
--
-- BOTH RUN AS THEIR OWNER, BEHIND A BARRIER (security_invoker = off,
-- security_barrier = on), for 20261002130000's reasons:
--   - the tables are admin-only, so with the caller's RLS a viewer would see
--     nothing at all;
--   - each view selects only what is published and live by its own where
--     clause, so nothing unfinished shows without RLS;
--   - security_barrier keeps a caller's own filter from running before that
--     where clause, so it can never see an unpublished row's values;
--   - neither holds a vendor id or anything else a viewer shouldn't read.
-- Supabase's advisor flags both as security-definer views: expected (the
-- dashboard AGENTS.md, Data Model Notes, "Locked chapter text").
--
-- GUESTS READ THEM: anon gets SELECT, unlike the legacy catalogue views. That
-- is guest viewing, a deliberate change (architecture § 9.7).
--
-- A later `create or replace view` may only append columns (D04 appends
-- like_count to episodes_catalog, D08 comment_count), and must restate both
-- options: leaving one out resets it.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- Live episodes. Exactly these nine columns, in this order: the app (D17)
-- reads them, and the verify script checks them by position.
create view public.episodes_catalog
  with (security_invoker = off, security_barrier = on)
as
select
  e.id,
  e.series_id,
  e.number,
  e.title,
  e.access,
  v.duration_seconds,
  e.publish_at as published_at,
  cardinality(v.caption_languages) > 0 as has_captions,
  v.thumbnail_seconds
from public.episodes e
  join public.series s on s.id = e.series_id
  join public.video_assets v on v.id = e.video_asset_id
where s.status = 'published'
  and e.publish_at <= now()
  and v.status = 'ready';

comment on view public.episodes_catalog is
  'Live episodes, for viewers and guests: the series is published, publish_at '
  'has passed and the current video is ready. THE one definition of a live '
  'episode: later rules test "live" by a row here. No vendor ids. Runs as its '
  'owner (security_invoker off, security_barrier on); SELECT for anon and '
  'authenticated only.';

-- Published series. The series' own free_episode_count is left out: this
-- view's column of that name is the live count. A published series with no
-- live episode shows, with episode_count 0 (the app decides what to draw).
create view public.series_catalog
  with (security_invoker = off, security_barrier = on)
as
select
  s.id,
  s.slug,
  s.title,
  s.logline,
  s.synopsis,
  s.maturity,
  s.poster_path,
  s.poster_width,
  s.poster_height,
  s.coins_per_episode,
  s.release_status,
  s.original_language,
  s.is_dubbed,
  s.audio_language,
  s.feature_rank,
  s.published_at,
  s.created_at,
  s.updated_at,
  coalesce(t.tags, '[]'::jsonb) as tags,
  e.episode_count,
  e.free_episode_count,
  e.latest_episode_at
from public.series s
  -- The series' active tags, in its own order: position, then the tag's sort
  -- and slug, so equal positions never swap between calls. The ids are what
  -- viewer_profiles.taste_tag_ids stores; sort is the dashboard's order for
  -- Discover's tag strip. A tag turned off leaves at once.
  left join lateral (
    select jsonb_agg(
             jsonb_build_object(
               'id', tg.id,
               'slug', tg.slug,
               'label', tg.label,
               'kind', tg.kind,
               'sort', tg.sort
             )
             order by st.position, tg.sort, tg.slug
           ) as tags
    from public.series_tags st
      join public.tags tg on tg.id = st.tag_id
    where st.series_id = s.id
      and tg.is_active
  ) t on true
  -- Counted over episodes_catalog, so "live" stays defined in one place. An
  -- aggregate always returns one row: the counts are 0, never null.
  left join lateral (
    select
      count(*) as episode_count,
      count(*) filter (where ec.access = 'free') as free_episode_count,
      max(ec.published_at) as latest_episode_at
    from public.episodes_catalog ec
    where ec.series_id = s.id
  ) e on true
where s.status = 'published';

comment on view public.series_catalog is
  'Published series, for viewers and guests, with tags (a JSON list of the '
  'active tags'' id, slug, label, kind and sort, in the series'' own order; [] '
  'when none) and live-episode counts from episodes_catalog: episode_count, '
  'free_episode_count (the live count, not the series default) and '
  'latest_episode_at. No status or production_type. Runs as its owner '
  '(security_invoker off, security_barrier on); SELECT for anon and '
  'authenticated only.';

-- This project's default privileges hand every new relation ALL rights for
-- anon and authenticated. Both get SELECT and nothing else; PUBLIC nothing.
revoke all on table public.episodes_catalog, public.series_catalog from public, anon, authenticated;
grant select on table public.episodes_catalog, public.series_catalog to anon, authenticated;

-- Teardown (local resets only - never against the shared database), after the
-- broadcast's and the storage file's:
-- drop view if exists public.series_catalog;
-- drop view if exists public.episodes_catalog;
