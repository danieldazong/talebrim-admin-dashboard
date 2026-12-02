-- The micro-drama viewer rows, part 2 of 2: likes on episodes (the mobile
-- app's prompt D04; architecture § 9.3, § 9.9, § 9.10, § 12.7, in the app
-- repository's docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: episode_likes (one like for each viewer on each episode, written by
-- the app under RLS), episode_like_counts (one count for each episode, kept by
-- a trigger), and like_count appended to episodes_catalog.
--
-- WHY: the rail's heart (D19). A viewer likes or takes back a like by
-- inserting or deleting their own row, and everyone reads the real count
-- through episodes_catalog; nobody can see who liked what.
--
-- ADDITIVE: two new tables and one new trigger function. episodes_catalog
-- gains one column at its end, and nothing else about it changes: its nine
-- columns, their order, its rule for a live episode, its options, its grants
-- and series_catalog, which reads it. Nothing else that exists is altered.
--
-- A LIKE NEVER TOUCHES episodes, so it sends no catalogue broadcast: other
-- viewers' likes arrive with the next catalogue refresh (§ 12.7).

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- episode_like_counts
-- ---------------------------------------------------------------------------

-- How many viewers like each episode. Written only by the count trigger
-- (count_episode_like(), below); no client role writes it, and viewers read
-- it only through episodes_catalog.like_count.
--
-- Created BEFORE episode_likes, on purpose: when an episode is deleted,
-- Postgres runs the cascades from episodes in the order their keys were made,
-- so this row goes first and the likes after it. The count trigger then meets
-- a like whose count row is already gone, which is why it must never insert
-- on a delete.
create table public.episode_like_counts (
  episode_id uuid primary key references public.episodes (id) on delete cascade,
  like_count integer not null default 0,

  constraint episode_like_counts_like_count_non_negative check (like_count >= 0)
);

comment on table public.episode_like_counts is
  'One like count for each liked episode, kept by the episode_likes_count '
  'trigger. Nobody else writes it; admins read it, and viewers and guests read '
  'it only through episodes_catalog.like_count.';

-- ---------------------------------------------------------------------------
-- episode_likes
-- ---------------------------------------------------------------------------

-- One like for each viewer on each episode (§ 12.7). Inserted or deleted by
-- the app, never updated (no grant). A like needs a live episode
-- (episode_likes_insert, below); taking one back doesn't.
create table public.episode_likes (
  user_id text not null default (auth.jwt() ->> 'sub'),
  episode_id uuid not null,
  -- Copied beside episode_id so one query reads a viewer's likes in a series,
  -- and checked against it by the pair key below.
  series_id uuid not null references public.series (id) on delete cascade,
  created_at timestamptz not null default now(),

  primary key (user_id, episode_id),
  -- As watch_progress's: the pair must be a real episode of that series
  -- (episodes_id_series_id_key, 20261202080331).
  constraint episode_likes_episode_id_series_id_fkey
    foreign key (episode_id, series_id)
    references public.episodes (id, series_id)
    on delete cascade
    on update cascade
);

comment on table public.episode_likes is
  'Each viewer''s likes, one row per viewer per episode. Written by the app '
  '(own rows, under RLS: insert on a live episode only, and delete). The count '
  'is episode_like_counts, kept by a trigger.';

-- The viewer's likes in the series open in the player (§ 12.7).
create index episode_likes_user_id_series_id_idx
  on public.episode_likes (user_id, series_id);
-- The cascades look rows up by these.
create index episode_likes_episode_id_series_id_idx
  on public.episode_likes (episode_id, series_id);
create index episode_likes_series_id_idx
  on public.episode_likes (series_id);

-- ---------------------------------------------------------------------------
-- The count trigger
-- ---------------------------------------------------------------------------

-- An insert adds 1 to the episode's count, making the row the first time. A
-- delete takes 1 away, never below 0, and NEVER INSERTS: when an episode or
-- its series is deleted, its likes go by cascade after its count row (see
-- episode_like_counts, above), and an upsert there would recreate the count
-- row of an episode being deleted, failing its foreign key and the delete
-- with it. Likes are never updated (no grant), so there is no update branch.
create function public.count_episode_like()
returns trigger
language plpgsql
-- Definer rights: the count is written as its owner, so no client role needs
-- any privilege on episode_like_counts beyond reading.
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.episode_like_counts (episode_id, like_count)
    values (new.episode_id, 1)
    on conflict (episode_id) do update
      set like_count = episode_like_counts.like_count + 1;
  else
    update public.episode_like_counts
    set like_count = like_count - 1
    where episode_id = old.episode_id
      and like_count > 0;
  end if;
  return null;
end;
$$;

comment on function public.count_episode_like() is
  'Trigger only (episode_likes_count): keeps episode_like_counts, +1 for each '
  'like inserted, -1 for each deleted, never below 0. A delete never makes a '
  'count row.';

-- Triggers only, as set_progress_clock(): no client role executes it.
revoke execute on function public.count_episode_like() from public, anon, authenticated;

create trigger episode_likes_count
  after insert or delete on public.episode_likes
  for each row
  execute function public.count_episode_like();

comment on trigger episode_likes_count on public.episode_likes is
  'Keeps episode_like_counts for every like inserted or deleted '
  '(count_episode_like()).';

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.episode_likes enable row level security;
alter table public.episode_like_counts enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included. anon (a guest) gets nothing:
-- liking needs an account, and guests read counts through episodes_catalog.
-- service_role keeps the default ALL and bypasses RLS.
revoke all on table public.episode_likes, public.episode_like_counts from anon, authenticated;

-- No update: a like is added or taken back, never changed.
grant select, insert, delete on table public.episode_likes to authenticated;

-- Admins read the counts directly; nobody but the trigger writes them.
grant select on table public.episode_like_counts to authenticated;

-- A viewer touches only their own likes, with no is_admin() branch (as the
-- other viewer tables). A like is inserted only on a live episode, tested by a
-- row in episodes_catalog, the one definition of "live": never a draft, a
-- scheduled episode or one whose video isn't ready. Its columns are qualified
-- because the view has a series_id too. Taking a like back works whether the
-- episode is live or not.
create policy episode_likes_select on public.episode_likes
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy episode_likes_insert on public.episode_likes
  for insert
  to authenticated
  with check (
    user_id = (select auth.jwt() ->> 'sub')
    and exists (
      select 1
      from public.episodes_catalog ec
      where ec.id = episode_likes.episode_id
    )
  );

create policy episode_likes_delete on public.episode_likes
  for delete
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

-- Admins only. (select ...) makes Postgres check is_admin() once per
-- statement, not once per row.
create policy episode_like_counts_select on public.episode_like_counts
  for select
  to authenticated
  using ((select public.is_admin()));

-- ---------------------------------------------------------------------------
-- episodes_catalog gains like_count
-- ---------------------------------------------------------------------------

-- 20261202080338's definition, unchanged, with like_count appended: the only
-- way `create or replace view` may add a column. 0 for an episode nobody
-- likes. The options are RESTATED: a `create or replace view` resets any it
-- leaves out, and without security_invoker = off the view would run with the
-- caller's RLS, under which a viewer reads no episode at all. series_catalog
-- reads this view and is unchanged. D08 appends comment_count after
-- like_count.
create or replace view public.episodes_catalog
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
  v.thumbnail_seconds,
  coalesce(lc.like_count, 0) as like_count
from public.episodes e
  join public.series s on s.id = e.series_id
  join public.video_assets v on v.id = e.video_asset_id
  left join public.episode_like_counts lc on lc.episode_id = e.id
where s.status = 'published'
  and e.publish_at <= now()
  and v.status = 'ready';

-- 20261202080338's comment, with like_count named.
comment on view public.episodes_catalog is
  'Live episodes, for viewers and guests: the series is published, publish_at '
  'has passed and the current video is ready. THE one definition of a live '
  'episode: later rules test "live" by a row here. No vendor ids. like_count '
  'is the episode''s likes (episode_like_counts), 0 when none. Runs as its '
  'owner (security_invoker off, security_barrier on); SELECT for anon and '
  'authenticated only.';

-- A replaced view keeps its grants; restated anyway, so this file alone says
-- who reads it: anon and authenticated SELECT, PUBLIC nothing.
revoke all on table public.episodes_catalog from public, anon, authenticated;
grant select on table public.episodes_catalog to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), before
-- the viewer rows file's. episode_likes goes first (its insert policy reads
-- episodes_catalog); a view can't lose a column in place, so both views are
-- dropped and made again as 20261202080338 made them:
-- ---------------------------------------------------------------------------
-- drop table if exists public.episode_likes;
-- drop view if exists public.series_catalog;
-- drop view if exists public.episodes_catalog;
--   then recreate both views from 20261202080338 (definitions, options,
--   comments and grants);
-- drop table if exists public.episode_like_counts;
-- drop function if exists public.count_episode_like();
