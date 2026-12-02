-- The micro-drama viewer rows, part 1 of 2: progress, My List and tastes (the
-- mobile app's prompt D04; architecture § 4.9, § 4.10, § 8.7, § 9.3, § 9.8 to
-- § 9.10, in the app repository's docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: three tables the app writes itself, each viewer only their own rows
-- (watch_progress, follows, viewer_profiles); the progress clock; and two
-- functions, merge_guest_progress() and continue_watching(). The likes are the
-- next file (20261202092047).
--
-- WHY: these are the only rows the app writes directly (its AGENTS.md, rule
-- 2). The progress writer (D21) writes watch_progress, My List (D22) follows,
-- the tastes (D25) viewer_profiles. The rewards (D06) and the statistics (D07)
-- read them.
--
-- ADDITIVE: three new tables, two new functions and one new trigger function.
-- Nothing that exists is altered: the catalogue, the legacy reader tables
-- (reading_positions, library_items, unlocks) and their policies are
-- untouched, and set_updated_at() is reused as it is.
--
-- A VIEWER IS user_id text, the Clerk id from auth.jwt() ->> 'sub', never a
-- uuid; there is no viewers table. Every user_id defaults to the caller, so the
-- app never sends one.
--
-- EVERY COPIED series_id IS CHECKED: a foreign key on (episode_id, series_id)
-- against episodes_id_series_id_key (20261202080331), so a row can't name an
-- episode with another series, and Continue, D06's tasks and D07's statistics
-- count only what is true. It cascades on delete (an episode the dashboard
-- deletes takes its rows with it) and on update (an episode moved to another
-- series takes its series_id along).

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- watch_progress
-- ---------------------------------------------------------------------------

-- Where a viewer is in each episode, per account (architecture § 8.7). One
-- writer in the app owns it (D21). The server keeps both times
-- (watch_progress_set_clock, below): the app never sets either.
create table public.watch_progress (
  user_id text not null default (auth.jwt() ->> 'sub'),
  episode_id uuid not null,
  -- Copied beside episode_id so history reads by series without a join, and
  -- checked against it by the pair key below.
  series_id uuid not null references public.series (id) on delete cascade,
  position_seconds numeric not null,
  -- The episode's length as the player saw it; none before it knows.
  duration_seconds numeric,
  -- Set by the writer at 90% watched or at the end (architecture § 8.7).
  completed boolean not null default false,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),

  primary key (user_id, episode_id),
  constraint watch_progress_episode_id_series_id_fkey
    foreign key (episode_id, series_id)
    references public.episodes (id, series_id)
    on delete cascade
    on update cascade,
  constraint watch_progress_position_seconds_non_negative check (position_seconds >= 0),
  constraint watch_progress_duration_seconds_non_negative
    check (duration_seconds is null or duration_seconds >= 0)
);

comment on table public.watch_progress is
  'Where each viewer is in each episode, one row per viewer per episode. '
  'Written by the app (own rows, under RLS) and by merge_guest_progress(); '
  'read by continue_watching(), the rewards and the statistics. Both times '
  'are the server''s (watch_progress_set_clock).';
comment on column public.watch_progress.series_id is
  'The episode''s series, copied for history; the pair key '
  'watch_progress_episode_id_series_id_fkey keeps it true.';
comment on column public.watch_progress.completed is
  'The episode was finished: 90% watched, or played to the end.';
comment on column public.watch_progress.updated_at is
  'The last write, by the server''s clock (clock_timestamp()): the newest '
  'server write wins. Whatever a client sends is overwritten.';
comment on column public.watch_progress.created_at is
  'The first write, by the server''s clock, kept on every update: when the '
  'viewer started the episode. D07''s viewers_24h counts by it.';

-- Continue and History: a viewer's newest rows.
create index watch_progress_user_id_updated_at_idx
  on public.watch_progress (user_id, updated_at desc);
-- A viewer's rows in one series (the player, the Episodes sheet).
create index watch_progress_user_id_series_id_idx
  on public.watch_progress (user_id, series_id);
-- The cascades look rows up by these: without them, deleting one episode or
-- series would scan every viewer's progress.
create index watch_progress_episode_id_series_id_idx
  on public.watch_progress (episode_id, series_id);
create index watch_progress_series_id_idx
  on public.watch_progress (series_id);

-- ---------------------------------------------------------------------------
-- The progress clock
-- ---------------------------------------------------------------------------

-- The server's clock on both times, whatever the client sent (architecture
-- § 8.7, § 9.9):
--   * updated_at is clock_timestamp(), not the transaction's now(), so rows
--     written in one call get distinct times in the order written, and a
--     guest's merged history keeps its order;
--   * created_at is the first write's time: the same time on insert, the old
--     row's on every update. An upsert that meets an existing row fires the
--     insert trigger and then the update trigger, so it keeps the first
--     write's time too.
create function public.set_progress_clock()
returns trigger
language plpgsql
-- Empty search_path so the function cannot be steered to an object planted
-- earlier on the path. It runs as the caller and touches only the row.
set search_path = ''
as $$
begin
  new.updated_at := clock_timestamp();
  if tg_op = 'INSERT' then
    new.created_at := new.updated_at;
  else
    new.created_at := old.created_at;
  end if;
  return new;
end;
$$;

comment on function public.set_progress_clock() is
  'Trigger only (watch_progress_set_clock): sets watch_progress.updated_at to '
  'clock_timestamp() on every write, and created_at to the first write''s '
  'time, overwriting whatever the client sent.';

-- Triggers only. Nothing should call it directly, and trigger firing does not
-- check EXECUTE, so no client role needs it. The project's default privileges
-- grant EXECUTE on a new public function to anon and authenticated by name,
-- so both are revoked explicitly.
revoke execute on function public.set_progress_clock() from public, anon, authenticated;

create trigger watch_progress_set_clock
  before insert or update on public.watch_progress
  for each row
  execute function public.set_progress_clock();

comment on trigger watch_progress_set_clock on public.watch_progress is
  'The progress clock: the server sets updated_at and keeps created_at on '
  'every write (set_progress_clock()).';

-- ---------------------------------------------------------------------------
-- follows
-- ---------------------------------------------------------------------------

-- The series a viewer saved: "My List" in the app, whose words never say
-- "follow" (architecture § 3.1). D07's alerts go to a series' followers.
create table public.follows (
  user_id text not null default (auth.jwt() ->> 'sub'),
  series_id uuid not null references public.series (id) on delete cascade,
  created_at timestamptz not null default now(),

  primary key (user_id, series_id)
);

comment on table public.follows is
  'The series each viewer saved to My List, one row per viewer per series. '
  'Written by the app (own rows, under RLS); D07''s alerts and statistics '
  'read it. The app never says "follow".';

-- A series' followers (D07's alerts), and the cascade from series.
create index follows_series_id_idx on public.follows (series_id);

-- ---------------------------------------------------------------------------
-- viewer_profiles
-- ---------------------------------------------------------------------------

-- A viewer's tastes (D25): the ids of the tags they picked, as
-- series_catalog.tags carries them. No foreign key on array elements: the app
-- ignores an id no live series carries.
create table public.viewer_profiles (
  user_id text primary key default (auth.jwt() ->> 'sub'),
  taste_tag_ids uuid[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint viewer_profiles_taste_tag_ids_max check (cardinality(taste_tag_ids) <= 50)
);

comment on table public.viewer_profiles is
  'One row per viewer: the tags they picked (taste_tag_ids, the tags'' ids, at '
  'most 50). Written by the app (own row, under RLS; never deleted by it).';

-- updated_at, with the existing set_updated_at(), unchanged.
create trigger viewer_profiles_set_updated_at
  before update on public.viewer_profiles
  for each row
  execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.watch_progress enable row level security;
alter table public.follows enable row level security;
alter table public.viewer_profiles enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included, which RLS does not govern.
-- anon (a guest) gets nothing: a guest's progress stays on the phone until
-- merge_guest_progress(). authenticated gets exactly the operations the
-- policies below decide. service_role keeps the default ALL and bypasses RLS.
revoke all on table public.watch_progress, public.follows, public.viewer_profiles
from anon, authenticated;

grant select, insert, update, delete on table public.watch_progress, public.follows
to authenticated;

-- No delete: a profile goes only with the account (delete-account, D08).
grant select, insert, update on table public.viewer_profiles to authenticated;

-- A viewer touches only their own rows. There is deliberately no is_admin()
-- branch: an admin is a viewer here too, with no view of anyone else's rows
-- (support reads go through admin functions, architecture § 9.10). (select
-- ...) makes Postgres read the claim once per statement, not once per row.
-- Supabase's advisor flags these policies with auth_rls_initplan: a false
-- positive (the app's AGENTS.md, Standing lessons).
create policy watch_progress_select on public.watch_progress
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy watch_progress_insert on public.watch_progress
  for insert
  to authenticated
  with check (user_id = (select auth.jwt() ->> 'sub'));

create policy watch_progress_update on public.watch_progress
  for update
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'))
  with check (user_id = (select auth.jwt() ->> 'sub'));

create policy watch_progress_delete on public.watch_progress
  for delete
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy follows_select on public.follows
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy follows_insert on public.follows
  for insert
  to authenticated
  with check (user_id = (select auth.jwt() ->> 'sub'));

create policy follows_update on public.follows
  for update
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'))
  with check (user_id = (select auth.jwt() ->> 'sub'));

create policy follows_delete on public.follows
  for delete
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy viewer_profiles_select on public.viewer_profiles
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy viewer_profiles_insert on public.viewer_profiles
  for insert
  to authenticated
  with check (user_id = (select auth.jwt() ->> 'sub'));

create policy viewer_profiles_update on public.viewer_profiles
  for update
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'))
  with check (user_id = (select auth.jwt() ->> 'sub'));

-- ---------------------------------------------------------------------------
-- merge_guest_progress()
-- ---------------------------------------------------------------------------

-- A guest's progress, uploaded once at sign-in (architecture § 4.10; D21). The
-- app sends the guest store's rows NEWEST FIRST, at most 200 (the store keeps
-- 200, § 8.4), each:
--   {"episode_id": "<uuid>", "position_seconds": <number>,
--    "duration_seconds": <number or null>, "completed": <boolean>}
-- Other keys are ignored: a user_id or a series_id in a row never counts.
--
-- The rules:
--   * the caller is auth.jwt() ->> 'sub'; without one it raises 42501;
--   * p_rows that isn't a JSON array of at most 200 elements raises 22023 (a
--     call that can't be valid);
--   * each element is read strictly: an object whose episode_id is a uuid
--     string, position_seconds a number of at least 0, duration_seconds null,
--     absent or a number of at least 0, and completed a boolean. Anything else
--     is skipped, never an error, so no check constraint can fail the call;
--   * an episode that appears again counts once, as its first well-formed
--     (newest) element;
--   * the kept rows are inserted oldest first, so the progress clock gives the
--     newest the latest time; series_id is the episode's own; an episode that
--     no longer exists is skipped;
--   * on conflict the server's own row wins (do nothing), counted as skipped.
-- It answers {"inserted": n, "skipped": n}, every element counted once. It
-- compares no device time (§ 8.7).
create function public.merge_guest_progress(p_rows jsonb)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_elem jsonb;
  v_episode uuid;
  v_position numeric;
  v_duration numeric;
  v_episodes uuid[] := '{}';
  v_positions numeric[] := '{}';
  v_durations numeric[] := '{}';
  v_completed boolean[] := '{}';
  v_inserted integer := 0;
  v_skipped integer := 0;
  v_count integer;
begin
  if v_caller is null then
    raise exception using
      errcode = '42501',
      message = 'merge_guest_progress() needs a signed-in caller';
  end if;

  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception using
      errcode = '22023',
      message = 'p_rows must be a JSON array';
  end if;

  if jsonb_array_length(p_rows) > 200 then
    raise exception using
      errcode = '22023',
      message = 'p_rows holds at most 200 rows';
  end if;

  -- First pass, in the array's order (newest first): keep each well-formed
  -- element the first time its episode appears.
  for v_elem in
    select e.value
    from jsonb_array_elements(p_rows) with ordinality as e (value, ord)
    order by e.ord
  loop
    -- Types only: none of these can raise, whatever the element holds.
    if jsonb_typeof(v_elem) = 'object'
      and jsonb_typeof(v_elem -> 'episode_id') = 'string'
      and (v_elem ->> 'episode_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      and jsonb_typeof(v_elem -> 'position_seconds') = 'number'
      and coalesce(jsonb_typeof(v_elem -> 'duration_seconds'), 'null') in ('null', 'number')
      and jsonb_typeof(v_elem -> 'completed') = 'boolean'
    then
      -- Every type is right, so these casts cannot fail.
      v_episode := (v_elem ->> 'episode_id')::uuid;
      v_position := (v_elem -> 'position_seconds')::numeric;
      v_duration := case
        when jsonb_typeof(v_elem -> 'duration_seconds') = 'number'
          then (v_elem -> 'duration_seconds')::numeric
      end;

      if v_position >= 0
        and (v_duration is null or v_duration >= 0)
        and not (v_episode = any (v_episodes))
      then
        v_episodes := array_append(v_episodes, v_episode);
        v_positions := array_append(v_positions, v_position);
        v_durations := array_append(v_durations, v_duration);
        v_completed := array_append(v_completed, (v_elem -> 'completed')::boolean);
        continue;
      end if;
    end if;

    v_skipped := v_skipped + 1;
  end loop;

  -- Second pass, oldest first, one insert each, so the progress clock orders
  -- them. The episode's own series_id; the caller's existing row wins.
  for i in reverse coalesce(array_length(v_episodes, 1), 0) .. 1 loop
    insert into public.watch_progress (
      user_id, episode_id, series_id, position_seconds, duration_seconds, completed
    )
    select v_caller, e.id, e.series_id, v_positions[i], v_durations[i], v_completed[i]
    from public.episodes e
    where e.id = v_episodes[i]
    on conflict (user_id, episode_id) do nothing;

    get diagnostics v_count = row_count;
    if v_count = 1 then
      v_inserted := v_inserted + 1;
    else
      v_skipped := v_skipped + 1;
    end if;
  end loop;

  return jsonb_build_object('inserted', v_inserted, 'skipped', v_skipped);
end;
$$;

comment on function public.merge_guest_progress(jsonb) is
  'A guest''s progress, uploaded at sign-in: p_rows is a JSON array of at most '
  '200 {episode_id, position_seconds, duration_seconds, completed} objects, '
  'newest first. Malformed elements, repeats, unknown episodes and episodes '
  'the caller already has a row for are skipped; the rest are inserted oldest '
  'first. Answers {"inserted": n, "skipped": n}. Raises 42501 without a '
  'caller and 22023 for anything but an array of at most 200.';

-- Postgres grants EXECUTE to PUBLIC by default, and this project's default
-- privileges grant it to anon by name: revoke both. service_role keeps its
-- default EXECUTE and, having no caller, gets 42501.
revoke all on function public.merge_guest_progress(jsonb) from public, anon;
grant execute on function public.merge_guest_progress(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- continue_watching()
-- ---------------------------------------------------------------------------

-- Every series the caller watched, newest first (architecture § 4.9, § 12.4),
-- with the episode to resume. Only live episodes count (episodes_catalog, the
-- one definition of "live"):
--   * the latest row in the series (by updated_at, then episode_id) is the
--     last episode watched;
--   * the episode to resume is that one at its position_seconds if it isn't
--     completed; else the lowest-numbered live episode above it, at 0, locked
--     or not (the lock moment takes over in the app, § 4.3); else none: the
--     viewer has caught up, and episode_id, episode_number and
--     position_seconds are null.
-- Continue uses the rows with an episode; My List's History uses all of them
-- (D21). p_limit is clamped to 1-100. Without a caller (service_role holds
-- EXECUTE by default) it returns no row.
create function public.continue_watching(p_limit integer default 20)
returns table (
  series_id uuid,
  episode_id uuid,
  episode_number integer,
  position_seconds numeric,
  last_episode_id uuid,
  last_episode_number integer,
  updated_at timestamptz
)
language sql
stable
security definer
-- Empty search_path, as above. It reads every table as its owner, so it
-- filters the caller's rows itself.
set search_path = ''
as $$
  with last_watched as (
    select distinct on (w.series_id)
      w.series_id,
      w.episode_id,
      ec.number,
      w.position_seconds,
      w.completed,
      w.updated_at
    from public.watch_progress w
      join public.episodes_catalog ec on ec.id = w.episode_id
    where w.user_id = (select auth.jwt() ->> 'sub')
    order by w.series_id, w.updated_at desc, w.episode_id desc
  )
  select
    l.series_id,
    case when l.completed then nx.id else l.episode_id end,
    case when l.completed then nx.number else l.number end,
    case when not l.completed then l.position_seconds when nx.id is not null then 0 end,
    l.episode_id,
    l.number,
    l.updated_at
  from last_watched l
    -- After a finished episode, the next live one.
    left join lateral (
      select ec.id, ec.number
      from public.episodes_catalog ec
      where l.completed
        and ec.series_id = l.series_id
        and ec.number > l.number
      order by ec.number
      limit 1
    ) nx on true
  order by l.updated_at desc, l.series_id
  limit greatest(1, least(100, coalesce(p_limit, 20)));
$$;

comment on function public.continue_watching(integer) is
  'The caller''s series, newest first, over live episodes only: series_id, '
  'the episode to resume (episode_id, episode_number, position_seconds: the '
  'last one unless it was completed, then the next live one at 0; all null '
  'when caught up), last_episode_id, last_episode_number and updated_at (the '
  'last row''s). p_limit is clamped to 1-100. No caller, no rows.';

-- As merge_guest_progress(): authenticated only; service_role keeps its
-- default EXECUTE and gets no row.
revoke all on function public.continue_watching(integer) from public, anon;
grant execute on function public.continue_watching(integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), after
-- the likes file's:
-- ---------------------------------------------------------------------------
-- drop function if exists public.continue_watching(integer);
-- drop function if exists public.merge_guest_progress(jsonb);
-- drop table if exists public.viewer_profiles;
-- drop table if exists public.follows;
-- drop table if exists public.watch_progress;
-- drop function if exists public.set_progress_clock();
