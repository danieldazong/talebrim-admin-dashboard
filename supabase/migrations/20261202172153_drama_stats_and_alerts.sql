-- The micro-drama statistics and new-episode alerts, part 1 of 2: the hourly
-- statistics, and the alert job's state and steps (the mobile app's prompt
-- D07; architecture § 9.5, § 9.6, § 9.8, § 9.10, § 10.6, § 10.9, § 12.3, in
-- the app repository's docs/MICRO-DRAMA-ARCHITECTURE.md). The job's schedule is
-- the next file, pushed after its Edge Function is deployed.
--
-- WHAT: three new tables (series_stats, episode_alerts, series_alerts), four
-- functions for the server (compute_series_stats(),
-- notify_find_new_episodes(), notify_due_series(),
-- notify_mark_episodes_sent()), and the hourly job compute-series-stats.
--
-- WHY: series_stats holds each published series' numbers for v1.1's lists
-- (§ 12.1; nothing reads it before). The three steps are the Edge Function
-- notify-new-episodes' (supabase/functions/notify-new-episodes): a series'
-- followers hear about a new episode within about a minute.
--
-- ADDITIVE. Nothing that exists is altered. The legacy job
-- (notify-new-chapters, its tables and its three steps) keeps serving the
-- read-and-listen app until D35; push_tokens, set_push_token() and
-- push_tickets are shared with it, unchanged.
--
-- LIVE IS ONE RULE: a row in episodes_catalog (published series, publish_at
-- reached, current video ready), which the steps read and never repeat. There
-- is NO TRIGGER on series or episodes: publishing never waits on, or fails
-- because of, an alert.
--
-- ALERTS GO OUT RIGHT AWAY (the owner, 2026-09-30; § 12.3): no quiet wait and
-- no cap. Episodes found in the same run share one alert. series_alerts
-- records each series' last alert, and nothing reads it as a cap.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- series_stats
-- ---------------------------------------------------------------------------

-- Each published series' numbers (§ 9.6), rewritten every hour by
-- compute_series_stats(). Aggregates only: no column holds a viewer's id.
-- Signed-in viewers only: a guest's progress stays on the phone.
create table public.series_stats (
  series_id uuid primary key references public.series (id) on delete cascade,
  -- Distinct viewers who started an episode.
  viewers_24h integer not null default 0,
  viewers_7d integer not null default 0,
  -- Episodes finished.
  completions_7d integer not null default 0,
  -- Viewers with the series on My List.
  follows_total integer not null default 0,
  -- Plain ranks by viewers_24h; none without viewers. The screens that show
  -- them apply § 12.2's thresholds (v1.1).
  rank_24h integer,
  rank_in_main_tag_24h integer,
  updated_at timestamptz not null default now(),

  constraint series_stats_counts_non_negative check (
    viewers_24h >= 0 and viewers_7d >= 0 and completions_7d >= 0 and follows_total >= 0
  ),
  constraint series_stats_ranks_positive check (
    coalesce(rank_24h, 1) > 0 and coalesce(rank_in_main_tag_24h, 1) > 0
  )
);

comment on table public.series_stats is
  'Hourly numbers per published series: viewers_24h and viewers_7d (distinct '
  'viewers who started an episode), completions_7d, follows_total, rank_24h '
  'and rank_in_main_tag_24h (null without viewers). Aggregates only, never a '
  'viewer''s id. Written by compute_series_stats(); everyone reads the rows of '
  'published series.';

-- ---------------------------------------------------------------------------
-- The alert job's own state. Server only: RLS on with no policy, and no grants
-- to anon or authenticated. service_role, which bypasses RLS, is the only
-- reader and writer.
-- ---------------------------------------------------------------------------

-- One row per live episode the job has seen: found, then sent.
create table public.episode_alerts (
  episode_id uuid primary key,
  -- Copied beside episode_id, and checked against it by the pair key below.
  series_id uuid not null,
  found_at timestamptz not null default now(),
  -- Null until the alert naming it has gone (or nobody followed the series).
  sent_at timestamptz,

  -- A row goes with its episode, or its series, and an episode moved to
  -- another series takes its row along.
  constraint episode_alerts_episode_id_series_id_fkey
    foreign key (episode_id, series_id)
    references public.episodes (id, series_id)
    on delete cascade
    on update cascade
);

comment on table public.episode_alerts is
  'New-episode alerts: each live episode the notify-new-episodes job has '
  'found, and when it was announced. Server only.';

-- The job's grouping by series.
create index episode_alerts_series_id_idx on public.episode_alerts (series_id);

-- When each series last alerted.
create table public.series_alerts (
  series_id uuid primary key references public.series (id) on delete cascade,
  last_sent_at timestamptz not null
);

comment on table public.series_alerts is
  'New-episode alerts: when each series last sent one. A record only: nothing '
  'reads it as a cap. Server only.';

-- ---------------------------------------------------------------------------
-- Backfill: nothing already out is new
-- ---------------------------------------------------------------------------

-- Every episode already live is recorded as found and sent, so the first run
-- announces nothing old.
insert into public.episode_alerts (episode_id, series_id, found_at, sent_at)
select ec.id, ec.series_id, now(), now()
from public.episodes_catalog ec
on conflict (episode_id) do nothing;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.series_stats enable row level security;
alter table public.episode_alerts enable row level security;
alter table public.series_alerts enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included, which RLS does not govern.
-- service_role keeps the default ALL and bypasses RLS.
revoke all on table
  public.series_stats,
  public.episode_alerts,
  public.series_alerts
from anon, authenticated;

-- Everyone reads the statistics, guests included (§ 9.10).
grant select on table public.series_stats to anon, authenticated;

-- Only while the series is published: one taken back to draft hides its row at
-- once, and the next run deletes it. The view runs the check as the caller,
-- who may read it.
create policy series_stats_select on public.series_stats
  for select
  to anon, authenticated
  using (series_id in (select c.id from public.series_catalog c));

-- ---------------------------------------------------------------------------
-- compute_series_stats()
-- ---------------------------------------------------------------------------

-- Run every hour (§ 10.9). One row per series in series_catalog, and no other:
--   viewers_24h, viewers_7d  distinct viewers whose first write for an episode
--                            of the series (watch_progress.created_at) is in
--                            the last 24 hours, or 7 days. A guest's history
--                            merged at sign-in counts on that day;
--   completions_7d           finished rows written in the last 7 days. One
--                            opened again that week counts in it, since every
--                            write moves updated_at;
--   follows_total            the series' My List rows;
--   rank_24h                 by viewers_24h, ties by follows_total, then the
--                            newest published_at, then id: no shared rank;
--   rank_in_main_tag_24h     the same within the main tag, the first of the
--                            series' active tags (series_catalog.tags).
-- Returns how many rows it wrote.
create function public.compute_series_stats()
returns integer
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_written integer;
begin
  delete from public.series_stats st
  where not exists (
    select 1
    from public.series_catalog sc
    where sc.id = st.series_id
  );

  with started as (
    select
      w.series_id,
      count(distinct w.user_id) filter (
        where w.created_at > now() - interval '24 hours'
      ) as viewers_24h,
      count(distinct w.user_id) as viewers_7d
    from public.watch_progress w
    where w.created_at > now() - interval '7 days'
    group by w.series_id
  ),
  finished as (
    select w.series_id, count(*) as completions_7d
    from public.watch_progress w
    where w.completed
      and w.updated_at > now() - interval '7 days'
    group by w.series_id
  ),
  saved as (
    select f.series_id, count(*) as follows_total
    from public.follows f
    group by f.series_id
  ),
  counted as (
    select
      sc.id,
      sc.published_at,
      (sc.tags -> 0 ->> 'id')::uuid as main_tag_id,
      coalesce(s.viewers_24h, 0)::integer as viewers_24h,
      coalesce(s.viewers_7d, 0)::integer as viewers_7d,
      coalesce(d.completions_7d, 0)::integer as completions_7d,
      coalesce(f.follows_total, 0)::integer as follows_total
    from public.series_catalog sc
    left join started s on s.series_id = sc.id
    left join finished d on d.series_id = sc.id
    left join saved f on f.series_id = sc.id
  )
  insert into public.series_stats as st (
    series_id, viewers_24h, viewers_7d, completions_7d, follows_total,
    rank_24h, rank_in_main_tag_24h, updated_at
  )
  select
    c.id, c.viewers_24h, c.viewers_7d, c.completions_7d, c.follows_total,
    case when c.viewers_24h > 0 then row_number() over (
      order by c.viewers_24h desc, c.follows_total desc, c.published_at desc nulls last, c.id
    ) end,
    case when c.viewers_24h > 0 and c.main_tag_id is not null then row_number() over (
      partition by c.main_tag_id
      order by c.viewers_24h desc, c.follows_total desc, c.published_at desc nulls last, c.id
    ) end,
    now()
  from counted c
  on conflict (series_id) do update
    set viewers_24h = excluded.viewers_24h,
        viewers_7d = excluded.viewers_7d,
        completions_7d = excluded.completions_7d,
        follows_total = excluded.follows_total,
        rank_24h = excluded.rank_24h,
        rank_in_main_tag_24h = excluded.rank_in_main_tag_24h,
        updated_at = excluded.updated_at;

  get diagnostics v_written = row_count;
  return v_written;
end;
$$;

comment on function public.compute_series_stats() is
  'The hourly job (pg_cron, compute-series-stats): rewrites series_stats, one '
  'row per series in series_catalog, and deletes every other row. Returns how '
  'many it wrote. service_role and the job only.';

-- ---------------------------------------------------------------------------
-- notify_find_new_episodes(): step 1
-- ---------------------------------------------------------------------------

-- Records every live episode not seen yet, so two runs at once record each
-- once, and returns how many. Then it tells the app: a scheduled episode going
-- live is no database write, so no trigger sees it (§ 8.9, § 10.6). One
-- message on D03's private topic, with D03's event and payload
-- (20261202080350): {"series_ids", "episode_ids"}, episode_ids null past 100.
-- Nothing recorded, nothing sent. An episode taken back and scheduled again is
-- not found twice; the app's catch-up refresh covers it.
create function public.notify_find_new_episodes()
returns integer
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_episode_ids uuid[];
  v_series_ids uuid[];
begin
  with recorded as (
    insert into public.episode_alerts (episode_id, series_id)
    select ec.id, ec.series_id
    from public.episodes_catalog ec
    where not exists (
      select 1
      from public.episode_alerts a
      where a.episode_id = ec.id
    )
    on conflict (episode_id) do nothing
    returning episode_id, series_id
  )
  select
    coalesce(array_agg(r.episode_id), '{}'),
    coalesce(array_agg(distinct r.series_id), '{}')
    into v_episode_ids, v_series_ids
  from recorded r;

  if cardinality(v_episode_ids) > 0 then
    -- On its own: a failed send never undoes what was recorded, nor holds up
    -- the alert.
    begin
      perform realtime.send(
        jsonb_build_object(
          'series_ids', to_jsonb(v_series_ids),
          'episode_ids', case when cardinality(v_episode_ids) > 100 then null else to_jsonb(v_episode_ids) end
        ),
        'catalog_changed',
        'drama_catalog',
        true
      );
    exception when others then
      raise warning 'notify_find_new_episodes: the broadcast was skipped: %', sqlerrm;
    end;
  end if;

  return cardinality(v_episode_ids);
end;
$$;

comment on function public.notify_find_new_episodes() is
  'Step 1 of notify-new-episodes (service_role): records every live episode '
  'not yet in episode_alerts, broadcasts them as catalog_changed on '
  'drama_catalog, and returns how many. A failed broadcast is a warning.';

-- ---------------------------------------------------------------------------
-- notify_due_series(): step 2
-- ---------------------------------------------------------------------------

-- The series with an unannounced live episode, at once: each with its unsent
-- episodes by number ([{id, number, title}]) and the distinct push tokens of
-- the viewers who have it on My List. An episode taken down meanwhile waits
-- until it is live again.
create function public.notify_due_series()
returns table (series_id uuid, title text, episodes jsonb, tokens text[])
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  with unsent as (
    select ec.series_id, ec.id, ec.number, ec.title
    from public.episode_alerts a
    join public.episodes_catalog ec on ec.id = a.episode_id
    where a.sent_at is null
  ),
  due as (
    select distinct u.series_id
    from unsent u
  )
  select
    d.series_id,
    sc.title,
    (
      select jsonb_agg(
        jsonb_build_object('id', u.id, 'number', u.number, 'title', u.title)
        order by u.number
      )
      from unsent u
      where u.series_id = d.series_id
    ),
    coalesce(
      (
        select array_agg(distinct t.token)
        from public.follows f
        join public.push_tokens t on t.user_id = f.user_id
        where f.series_id = d.series_id
      ),
      '{}'::text[]
    )
  from due d
  join public.series_catalog sc on sc.id = d.series_id;
$$;

comment on function public.notify_due_series() is
  'Step 2 of notify-new-episodes (service_role): every series with a live '
  'episode not yet announced: series_id, title, episodes ([{id, number, '
  'title}] by number) and its followers'' distinct push tokens.';

-- ---------------------------------------------------------------------------
-- notify_mark_episodes_sent(): step 3
-- ---------------------------------------------------------------------------

-- Marks the named unsent episodes of a series sent, and no other: one found
-- meanwhile waits for the next run. p_sent records the alert's time; false, for
-- a series nobody follows, records no alert. Named apart from the legacy
-- notify_mark_sent(uuid, uuid[], boolean), which serves chapter_alerts.
create function public.notify_mark_episodes_sent(
  p_series_id uuid,
  p_episode_ids uuid[],
  p_sent boolean
)
returns void
language sql
volatile
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  update public.episode_alerts
    set sent_at = now()
    where series_id = p_series_id
      and episode_id = any (p_episode_ids)
      and sent_at is null;

  insert into public.series_alerts (series_id, last_sent_at)
    select p_series_id, now()
    where p_sent
    on conflict (series_id) do update set last_sent_at = excluded.last_sent_at;
$$;

comment on function public.notify_mark_episodes_sent(uuid, uuid[], boolean) is
  'Step 3 of notify-new-episodes (service_role): marks the named unsent '
  'episodes sent; p_sent true records the series'' last alert.';

-- Postgres grants EXECUTE to PUBLIC, and this project's default privileges to
-- anon and authenticated by name as well. The server's alone.
revoke all on function public.compute_series_stats() from public, anon, authenticated;
revoke all on function public.notify_find_new_episodes() from public, anon, authenticated;
revoke all on function public.notify_due_series() from public, anon, authenticated;
revoke all on function public.notify_mark_episodes_sent(uuid, uuid[], boolean)
  from public, anon, authenticated;
grant execute on function public.compute_series_stats() to service_role;
grant execute on function public.notify_find_new_episodes() to service_role;
grant execute on function public.notify_due_series() to service_role;
grant execute on function public.notify_mark_episodes_sent(uuid, uuid[], boolean) to service_role;

-- ---------------------------------------------------------------------------
-- The hourly job
-- ---------------------------------------------------------------------------

-- On the hour, inside the database, as this migration's owner (§ 10.9): no
-- Edge Function, no secret, no network.
select cron.schedule(
  'compute-series-stats',
  '0 * * * *',
  $$select public.compute_series_stats()$$
);

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), after the
-- schedule's file's:
-- ---------------------------------------------------------------------------
-- select cron.unschedule('compute-series-stats');
-- drop function if exists public.notify_mark_episodes_sent(uuid, uuid[], boolean);
-- drop function if exists public.notify_due_series();
-- drop function if exists public.notify_find_new_episodes();
-- drop function if exists public.compute_series_stats();
-- drop table if exists public.series_alerts;
-- drop table if exists public.episode_alerts;
-- drop table if exists public.series_stats;
