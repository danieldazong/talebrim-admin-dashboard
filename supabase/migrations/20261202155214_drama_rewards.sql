-- The micro-drama rewards: the daily reward, the tasks and free after a wait
-- (the mobile app's prompt D06; architecture § 1.1, § 4.6, § 4.7, § 9.2, § 9.4,
-- § 9.8 to § 9.10, § 11.8, § 11.9, in the app repository's
-- docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: three new tables (reward_tasks, daily_checkins, task_claims); four new
-- app_config columns (daily_reward_ladder, streak_saver_per_week,
-- wait_unlock_enabled, wait_unlock_hours); six functions for signed-in viewers
-- (daily_reward_status() and claim_daily_reward(), task_status() and
-- claim_task(), wait_unlock_status() and claim_wait_unlock()); and the wait in
-- unlock_quote().
--
-- WHY: the app's Rewards screen, its streak chip and the wait on the unlock
-- sheet (D28) call these, and the dashboard's Money section (D13) edits the
-- tasks and the numbers they read.
--
-- ADDITIVE, WITH FOUR NEW COLUMNS ON app_config (D03's table) AND ONE FUNCTION
-- REPLACED: unlock_quote() (D05's, 20261202120332) answers the wait where it
-- answered null, and is otherwise as it was, grants included. No legacy object
-- is touched, and reader_config() is unchanged: the app reads these numbers
-- through the functions here.
--
-- EVERY FUNCTION is security definer with an empty search_path and
-- schema-qualified names. The caller is always auth.jwt() ->> 'sub', never an
-- argument, and time is always the server's clock: the phone sends only the
-- name of its timezone. Answers are data, a jsonb object with a "status" word,
-- never an error. Called without a caller (service_role keeps its default
-- EXECUTE) they answer {"status": "unavailable"}, null or no rows.
--
-- THE VIEWER'S LOCK, D05's one key for money and rewards: each of the three
-- claims first runs
--   pg_advisory_xact_lock(hashtextextended('viewer:' || <the viewer's id>, 0))
-- and then reads again everything it decides on, so two taps never claim twice,
-- and a free claim and a coin unlock of one episode never both pass. The three
-- readers take none.
--
-- THE COINS are always EARNED coins, in D05's ledger: credit_coins() adds the
-- lot once per (source, source_ref), and the claim writes its credit. They
-- last app_config.earned_coin_expiry_days. Nothing here makes a bought coin.
--
-- NO REWARD is for anything but a visit or a thing done inside the app:
-- nothing here reads or writes push_tokens, a notification permission or a
-- consent, and a task's rule can't name one (architecture § 1.1; Apple
-- 5.1.2(i)).

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
-- app_config is the one existing table locked here, for an instant.
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- reward_tasks
-- ---------------------------------------------------------------------------

-- What a viewer can do inside the app for coins (architecture § 9.2), written
-- by admins (D13). Seeded with nothing: the coins are the owner's numbers.
create table public.reward_tasks (
  -- For example follow_three. A claimed task keeps it (task_claims, below).
  slug text primary key,
  label text not null,
  description text not null default '',
  coins integer not null,
  -- once: a single time per viewer. daily: once each local day.
  cadence text not null,
  -- {"type": ..., "count": ...}: what claim_task() checks.
  rule jsonb not null,
  sort integer not null default 0,
  -- A task goes live when an admin turns it on.
  is_active boolean not null default false,

  constraint reward_tasks_slug_format check (slug ~ '^[a-z0-9_]{2,40}$'),
  constraint reward_tasks_coins_positive check (coins > 0),
  constraint reward_tasks_cadence_check check (cadence in ('once', 'daily')),
  -- Exactly a type and a count. ONLY THINGS DONE INSIDE THE APP: no type for
  -- notifications, tracking, sharing or a rating. Every part is written so a
  -- missing key is refused, not null (a check passes on null), and nothing is
  -- cast; nine digits always fit an integer.
  constraint reward_tasks_rule_check check (
    case when jsonb_typeof(rule) = 'object' then
      rule - array['type', 'count'] = '{}'::jsonb
      and coalesce(rule ->> 'type', '') in ('follows', 'episodes_finished')
      and coalesce(jsonb_typeof(rule -> 'count'), '') = 'number'
      and coalesce(rule ->> 'count', '') ~ '^[1-9][0-9]{0,8}$'
    else false end
  )
);

comment on table public.reward_tasks is
  'Reward tasks: a label, coins, a cadence (once or daily) and a rule the '
  'server checks ({"type": "follows" or "episodes_finished", "count": n}). '
  'Only things done inside the app, never notifications, tracking, sharing or '
  'ratings. Viewers read the active ones; admins write them (D13). A claimed '
  'task is turned off, never deleted or renamed.';

-- ---------------------------------------------------------------------------
-- daily_checkins
-- ---------------------------------------------------------------------------

-- One row per viewer per day they claimed the daily reward (§ 9.4, § 11.8).
create table public.daily_checkins (
  user_id text not null,
  -- The viewer's own day, in the timezone the claim was judged in.
  local_date date not null,
  -- The ladder's day, 1 to 7, then 1 again.
  streak_day integer not null,
  -- What it paid (0 on a ladder day worth nothing).
  coins integer not null,
  -- This claim bridged one missed day.
  used_streak_saver boolean not null default false,
  created_at timestamptz not null default now(),

  primary key (user_id, local_date),
  constraint daily_checkins_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$'),
  constraint daily_checkins_streak_day_range check (streak_day between 1 and 7),
  constraint daily_checkins_coins_non_negative check (coins >= 0)
);

comment on table public.daily_checkins is
  'Daily rewards claimed: one row per viewer per local day, with the ladder''s '
  'day, the coins and whether a streak saver bridged a missed day. Written '
  'only by claim_daily_reward().';

-- ---------------------------------------------------------------------------
-- task_claims
-- ---------------------------------------------------------------------------

-- One row per viewer per task per period (§ 9.4).
create table public.task_claims (
  user_id text not null,
  -- RESTRICT both ways: a claimed task can't be deleted or renamed.
  task_slug text not null references public.reward_tasks (slug)
    on delete restrict
    on update restrict,
  -- 'once', or the viewer's local date as YYYY-MM-DD.
  period_key text not null,
  -- What it paid.
  coins integer not null,
  created_at timestamptz not null default now(),

  primary key (user_id, task_slug, period_key),
  constraint task_claims_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$'),
  constraint task_claims_coins_non_negative check (coins >= 0)
);

comment on table public.task_claims is
  'Reward tasks claimed: one row per viewer, task and period ("once", or the '
  'local date), with the coins it paid. Written only by claim_task().';

-- ---------------------------------------------------------------------------
-- app_config: the reward settings
-- ---------------------------------------------------------------------------

-- The owner's values (D06, 2026-12-02): the ladder 10, 15, 15, 20, 20, 25, 35;
-- one streak saver a week; free after a wait on, every 24 hours. Admins change
-- them in D13's Money section. A change reaches later claims and lots only,
-- except wait_unlock_hours: the wait is worked out when it is read, so a change
-- reaches the waits already running. Adding a column with a constant default
-- rewrites no row.
alter table public.app_config
  add column daily_reward_ladder integer[] not null default '{10,15,15,20,20,25,35}',
  add column streak_saver_per_week integer not null default 1,
  add column wait_unlock_enabled boolean not null default true,
  add column wait_unlock_hours integer not null default 24,
  -- Seven values from subscript 1 (daily_reward_status() reads by day), none
  -- null or below 0.
  add constraint app_config_daily_reward_ladder_check check (
    array_ndims(daily_reward_ladder) = 1
    and array_lower(daily_reward_ladder, 1) = 1
    and cardinality(daily_reward_ladder) = 7
    and array_position(daily_reward_ladder, null::integer) is null
    and 0 <= all (daily_reward_ladder)
  ),
  add constraint app_config_streak_saver_per_week_non_negative
    check (streak_saver_per_week >= 0),
  add constraint app_config_wait_unlock_hours_positive
    check (wait_unlock_hours > 0);

comment on column public.app_config.daily_reward_ladder is
  'The daily reward''s coins for days 1 to 7, then day 1 again. A watching '
  'task pays at most a fourteenth of their sum: half an average day.';
comment on column public.app_config.streak_saver_per_week is
  'How many single missed days a streak survives in any 7 local days.';
comment on column public.app_config.wait_unlock_enabled is
  'Free after a wait, on or off.';
comment on column public.app_config.wait_unlock_hours is
  'Hours between a viewer''s free episodes of one series. Read when the wait '
  'is, so a change reaches the waits already running.';

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.reward_tasks enable row level security;
alter table public.daily_checkins enable row level security;
alter table public.task_claims enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included, which RLS does not govern.
-- anon (a guest) gets nothing: rewards need an account. authenticated gets
-- exactly what the policies below decide. service_role keeps the default ALL
-- and bypasses RLS (D08's account deletion).
revoke all on table
  public.reward_tasks,
  public.daily_checkins,
  public.task_claims
from anon, authenticated;

-- Admins write tasks (D13); viewers read the active ones.
grant select, insert, update, delete on table public.reward_tasks to authenticated;

-- Viewers read their own claims; the functions write them.
grant select on table public.daily_checkins, public.task_claims to authenticated;

-- (select ...) makes Postgres check is_admin() and read the claim once per
-- statement, not once per row.
create policy reward_tasks_select on public.reward_tasks
  for select
  to authenticated
  using (is_active or (select public.is_admin()));

create policy reward_tasks_insert on public.reward_tasks
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy reward_tasks_update on public.reward_tasks
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy reward_tasks_delete on public.reward_tasks
  for delete
  to authenticated
  using ((select public.is_admin()));

-- Own rows only, with no is_admin() branch (architecture § 9.10).
create policy daily_checkins_select on public.daily_checkins
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy task_claims_select on public.task_claims
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

-- ---------------------------------------------------------------------------
-- daily_reward_status(): the Rewards screen and the streak chip
-- ---------------------------------------------------------------------------

-- Writes nothing (§ 11.8, § 4.6). "status" is ok, invalid_timezone (p_timezone
-- isn't an IANA name) or unavailable (no caller, and no other key). Then:
--   claimed_today           today's reward is claimed
--   streak_day              today's ladder day, or the one a claim now gives
--   coins                   what today's claim paid, or what one now pays
--   days_in_a_row           the check-ins in the unbroken run, a bridged day
--                           not among them; 0 when it can't go on today
--   savers_left             streak savers left in the 7 local days ending today
--   ladder                  the seven values
--   timezone                the zone this answer is judged in
--   next_reset_at, seconds_until_reset
--                           the zone's next midnight, by the server's clock
--   earned_coin_expiry_days
--
-- THE ZONE: the phone's, when the viewer has none stored, or has no check-in,
-- or claimed last at least 20 hours ago; otherwise the stored one, so changing
-- the phone's timezone can't claim twice. UTC when an invalid name meets no
-- stored zone.
--
-- THE STREAK, by the days since the newest check-in: 1, the next ladder day;
-- 2 (one missed day) with a saver left, the next ladder day; more, or none,
-- day 1. A day already claimed, or one before the newest check-in's (a zone
-- change that moves the date backwards), is claimed_today.
create function public.daily_reward_status(p_timezone text)
returns jsonb
language plpgsql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_status text := 'ok';
  v_ladder integer[];
  v_savers integer;
  v_expiry_days integer;
  v_stored text;
  v_zone text;
  v_last record;
  v_today date;
  v_gap integer;
  v_claimed boolean;
  v_goes_on boolean;
  v_streak_day integer := 1;
  v_days integer := 0;
  v_reset timestamptz;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select c.daily_reward_ladder, c.streak_saver_per_week, c.earned_coin_expiry_days
    into v_ladder, v_savers, v_expiry_days
  from public.app_config c
  where c.id = 1;

  select a.reward_timezone
    into v_stored
  from public.coin_accounts a
  where a.user_id = v_caller;

  select d.local_date, d.streak_day, d.coins, d.created_at
    into v_last
  from public.daily_checkins d
  where d.user_id = v_caller
  order by d.local_date desc
  limit 1;

  -- pg_timezone_names reads every zone file: ask it only about a name that
  -- isn't the stored one.
  v_zone := coalesce(v_stored, 'UTC');
  if p_timezone is null or p_timezone is distinct from v_stored then
    if not exists (
      select 1
      from pg_catalog.pg_timezone_names z
      where z.name = p_timezone
    ) then
      v_status := 'invalid_timezone';
    elsif v_stored is null
      or v_last.created_at is null
      or v_last.created_at <= now() - interval '20 hours' then
      v_zone := p_timezone;
    end if;
  end if;

  v_today := (now() at time zone v_zone)::date;
  v_gap := v_today - v_last.local_date;
  v_claimed := coalesce(v_gap <= 0, false);

  select greatest(0, v_savers - count(*))
    into v_savers
  from public.daily_checkins d
  where d.user_id = v_caller
    and d.used_streak_saver
    and d.local_date > v_today - 7;

  v_goes_on := coalesce(v_gap <= 1 or (v_gap = 2 and v_savers > 0), false);

  if v_claimed then
    v_streak_day := v_last.streak_day;
  elsif v_goes_on then
    v_streak_day := v_last.streak_day % 7 + 1;
  end if;

  -- The run: every check-in from the newest one that doesn't follow on from
  -- the one before it (a day after it, or two with a saver).
  if v_goes_on then
    with steps as (
      select
        d.local_date,
        d.local_date - lag(d.local_date) over (order by d.local_date) as step,
        d.used_streak_saver
      from public.daily_checkins d
      where d.user_id = v_caller
    )
    select count(*)
      into v_days
    from steps s
    where s.local_date >= (
      select max(f.local_date)
      from steps f
      where (f.step = 1 or (f.step = 2 and f.used_streak_saver)) is not true
    );
  end if;

  v_reset := (v_today + 1)::timestamp at time zone v_zone;

  return jsonb_build_object(
    'status', v_status,
    'claimed_today', v_claimed,
    'streak_day', v_streak_day,
    'coins', case when v_claimed then v_last.coins else v_ladder[v_streak_day] end,
    'days_in_a_row', v_days,
    'savers_left', v_savers,
    'ladder', to_jsonb(v_ladder),
    'timezone', v_zone,
    'next_reset_at', v_reset,
    'seconds_until_reset', ceil(extract(epoch from (v_reset - now())))::integer,
    'earned_coin_expiry_days', v_expiry_days
  );
end;
$$;

comment on function public.daily_reward_status(text) is
  'The caller''s daily reward, writing nothing: status (ok, invalid_timezone, '
  'or unavailable without a caller), claimed_today, streak_day, coins, '
  'days_in_a_row, savers_left, ladder, timezone (the zone it is judged in), '
  'next_reset_at, seconds_until_reset and earned_coin_expiry_days. p_timezone '
  'is the phone''s IANA name, which counts only when no zone is stored or the '
  'last claim is at least 20 hours old.';

-- Postgres grants EXECUTE to PUBLIC, and this project's default privileges to
-- anon and authenticated by name as well. Signed-in viewers only.
revoke all on function public.daily_reward_status(text) from public, anon, authenticated;
grant execute on function public.daily_reward_status(text) to authenticated;

-- ---------------------------------------------------------------------------
-- claim_daily_reward()
-- ---------------------------------------------------------------------------

-- § 11.8. Answers, each with daily_reward_status()'s other keys as they stand
-- after the call (unavailable has none):
--   unavailable        no caller
--   invalid_timezone   p_timezone isn't an IANA name; nothing written
--   already_claimed    today's reward is claimed
--   claimed            the check-in, and its earned coins (none on a ladder day
--                      worth 0), with "saver_used"
-- The zone the claim is judged in is kept on the account, which is made if
-- missing. A refused change of zone doesn't refuse the claim.
create function public.claim_daily_reward(p_timezone text)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_status jsonb;
  v_zone text;
  v_today date;
  v_coins integer;
  v_saver_used boolean;
  v_lot_id uuid;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  -- The viewer's lock: a second tap waits here, then finds the check-in.
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  v_status := public.daily_reward_status(p_timezone);
  if v_status ->> 'status' <> 'ok' then
    return v_status;
  end if;

  v_zone := v_status ->> 'timezone';

  insert into public.coin_accounts as a (user_id, reward_timezone)
  values (v_caller, v_zone)
  on conflict (user_id) do update
    set reward_timezone = excluded.reward_timezone,
        -- A first zone is stored; only a later one is a change.
        last_timezone_change_at = case
          when a.reward_timezone is null then a.last_timezone_change_at
          else now()
        end
    where a.reward_timezone is distinct from excluded.reward_timezone;

  if (v_status ->> 'claimed_today')::boolean then
    return v_status || jsonb_build_object('status', 'already_claimed');
  end if;

  v_today := (now() at time zone v_zone)::date;
  v_coins := (v_status ->> 'coins')::integer;
  v_saver_used := (v_status ->> 'savers_left')::integer > 0
    and coalesce(v_today - (
      select max(d.local_date)
      from public.daily_checkins d
      where d.user_id = v_caller
    ) = 2, false);

  insert into public.daily_checkins (user_id, local_date, streak_day, coins, used_streak_saver)
  values (v_caller, v_today, (v_status ->> 'streak_day')::integer, v_coins, v_saver_used);

  if v_coins > 0 then
    v_lot_id := public.credit_coins(
      v_caller, 'earned', v_coins, 'daily_reward',
      v_caller || ':' || to_char(v_today, 'YYYY-MM-DD'),
      now() + make_interval(days => (v_status ->> 'earned_coin_expiry_days')::integer)
    );

    if v_lot_id is not null then
      insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id, note)
      values (
        v_caller, 'credit', v_coins,
        (public.coin_balance(v_caller) ->> 'available')::integer,
        v_lot_id, 'daily_reward'
      );
    end if;
  end if;

  return public.daily_reward_status(v_zone)
    || jsonb_build_object('status', 'claimed', 'saver_used', v_saver_used);
end;
$$;

comment on function public.claim_daily_reward(text) is
  'Claims the caller''s daily reward, under the viewer''s lock: claimed (with '
  'saver_used), already_claimed or invalid_timezone, each with '
  'daily_reward_status()''s keys as they stand after the call, or unavailable '
  'without a caller. Writes the check-in, the zone on the account, and earned '
  'coins once.';

revoke all on function public.claim_daily_reward(text) from public, anon, authenticated;
grant execute on function public.claim_daily_reward(text) to authenticated;

-- ---------------------------------------------------------------------------
-- task_status(): the Rewards screen's tasks
-- ---------------------------------------------------------------------------

-- One row per active task, by sort. Writes nothing; no caller, no rows.
--   coins      what a claim pays. A task for watching pays at most half an
--              average day's reward, a fourteenth of the ladder's sum, whatever
--              coins it was given: viewers write their own progress, so it is
--              one a determined viewer can meet through the API (the owner's
--              rule, 2026-12-02).
--   progress   towards target, where the count stops:
--              follows            the caller's My List series in series_catalog
--              episodes_finished  the caller's finished episodes they could
--                                 open now (episode_watch_state(): the same
--                                 rule); for a daily task, those written on
--                                 today's local date by the server's clock
--   claimed    claimed in this period: ever, for once; today, for daily
-- Today is the stored reward timezone's day; UTC's before the first daily
-- claim.
create function public.task_status()
returns table (
  slug text,
  label text,
  description text,
  coins integer,
  cadence text,
  target integer,
  progress integer,
  claimed boolean
)
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  with me as (
    select c.user_id, c.zone, (now() at time zone c.zone)::date as today
    from (
      select
        (auth.jwt() ->> 'sub') as user_id,
        coalesce((
          select a.reward_timezone
          from public.coin_accounts a
          where a.user_id = (auth.jwt() ->> 'sub')
        ), 'UTC') as zone
    ) c
    where c.user_id <> ''
  ),
  watching_cap as (
    select coalesce(floor(sum(l.coins) / 14.0), 0)::integer as coins
    from public.app_config c
    cross join lateral unnest(c.daily_reward_ladder) as l(coins)
    where c.id = 1
  )
  select
    t.slug,
    t.label,
    t.description,
    case t.rule ->> 'type'
      when 'episodes_finished' then least(t.coins, w.coins)
      else t.coins
    end,
    t.cadence,
    n.target,
    (case t.rule ->> 'type'
      when 'follows' then (
        select count(*)
        from (
          select 1
          from public.follows f
          where f.user_id = me.user_id
            and exists (
              select 1
              from public.series_catalog sc
              where sc.id = f.series_id
            )
          limit n.target
        ) x
      )
      when 'episodes_finished' then (
        select count(*)
        from (
          select 1
          from public.watch_progress wp
          where wp.user_id = me.user_id
            and wp.completed
            and (
              t.cadence = 'once'
              or (wp.updated_at at time zone me.zone)::date = me.today
            )
            and public.episode_watch_state(wp.episode_id, me.user_id)
              in ('free', 'unlocked', 'member')
          limit n.target
        ) x
      )
    end)::integer,
    exists (
      select 1
      from public.task_claims k
      where k.user_id = me.user_id
        and k.task_slug = t.slug
        and k.period_key = case t.cadence
          when 'daily' then to_char(me.today, 'YYYY-MM-DD')
          else 'once'
        end
    )
  from me
  cross join watching_cap w
  join public.reward_tasks t on t.is_active
  cross join lateral (select (t.rule ->> 'count')::integer as target) n
  order by t.sort, t.slug;
$$;

comment on function public.task_status() is
  'The active reward tasks for the caller, by sort: slug, label, description, '
  'coins (as paid: a watching task at most a fourteenth of the ladder''s sum), '
  'cadence, target, progress (stops at target) and claimed (this period). No '
  'caller, no rows.';

revoke all on function public.task_status() from public, anon, authenticated;
grant execute on function public.task_status() to authenticated;

-- ---------------------------------------------------------------------------
-- claim_task()
-- ---------------------------------------------------------------------------

-- § 9.8. Reads the task as task_status() answers it, under the viewer's lock:
--   unavailable       no caller, or no such active task
--   already_claimed   claimed in this period
--   not_done          progress below target (with both)
--   claimed           the claim and its earned coins (with "coins")
create function public.claim_task(p_slug text)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_task record;
  v_period_key text := 'once';
  v_expiry_days integer;
  v_lot_id uuid;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  -- The viewer's lock: a second tap waits here, then finds the claim.
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  select s.coins, s.cadence, s.target, s.progress, s.claimed
    into v_task
  from public.task_status() s
  where s.slug = p_slug;

  if not found then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if v_task.claimed then
    return jsonb_build_object('status', 'already_claimed');
  end if;
  if v_task.progress < v_task.target then
    return jsonb_build_object(
      'status', 'not_done', 'progress', v_task.progress, 'target', v_task.target
    );
  end if;

  -- task_status()'s day.
  if v_task.cadence = 'daily' then
    v_period_key := to_char(
      now() at time zone coalesce((
        select a.reward_timezone
        from public.coin_accounts a
        where a.user_id = v_caller
      ), 'UTC'),
      'YYYY-MM-DD'
    );
  end if;

  insert into public.task_claims (user_id, task_slug, period_key, coins)
  values (v_caller, p_slug, v_period_key, v_task.coins);

  -- A watching task pays 0 while the ladder's sum is below 14.
  if v_task.coins > 0 then
    select c.earned_coin_expiry_days
      into v_expiry_days
    from public.app_config c
    where c.id = 1;

    v_lot_id := public.credit_coins(
      v_caller, 'earned', v_task.coins, 'task',
      v_caller || ':' || p_slug || ':' || v_period_key,
      now() + make_interval(days => v_expiry_days)
    );

    if v_lot_id is not null then
      insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id, note)
      values (
        v_caller, 'credit', v_task.coins,
        (public.coin_balance(v_caller) ->> 'available')::integer,
        v_lot_id, p_slug
      );
    end if;
  end if;

  return jsonb_build_object('status', 'claimed', 'coins', v_task.coins);
end;
$$;

comment on function public.claim_task(text) is
  'Claims a reward task for the caller, under the viewer''s lock, when '
  'task_status() says it is done: unavailable, already_claimed, not_done '
  '(with progress and target) or claimed (with coins). Writes the claim and '
  'earned coins once per period.';

revoke all on function public.claim_task(text) from public, anon, authenticated;
grant execute on function public.claim_task(text) to authenticated;

-- ---------------------------------------------------------------------------
-- wait_unlock_status(): how long until the next free episode
-- ---------------------------------------------------------------------------

-- Whole seconds, rounded up, until the caller may claim a free episode of this
-- series again (§ 11.9): the newest 'wait' unlock there plus wait_unlock_hours,
-- by the server's clock. 0 when one is available, and for a caller who never
-- claimed there; null when the wait is off or there is no caller. Only 'wait'
-- rows count: an episode opened by coins, the rest of the series, an ad, a gift
-- or an admin neither starts nor stops the wait.
create function public.wait_unlock_status(p_series_id uuid)
returns integer
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select coalesce((
    select greatest(0, ceil(extract(epoch from (
      max(u.created_at) + make_interval(hours => c.wait_unlock_hours) - now()
    ))))::integer
    from public.episode_unlocks u
    where u.user_id = (auth.jwt() ->> 'sub')
      and u.series_id = p_series_id
      and u.source = 'wait'
  ), 0)
  from public.app_config c
  where c.id = 1
    and c.wait_unlock_enabled
    and (auth.jwt() ->> 'sub') <> '';
$$;

comment on function public.wait_unlock_status(uuid) is
  'Whole seconds, rounded up, until the caller may claim a free episode of '
  'this series again (wait_unlock_hours after the newest ''wait'' unlock, by '
  'the server''s clock). 0 when one is available; null when the wait is off or '
  'there is no caller.';

revoke all on function public.wait_unlock_status(uuid) from public, anon, authenticated;
grant execute on function public.wait_unlock_status(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- claim_wait_unlock(): the free episode
-- ---------------------------------------------------------------------------

-- § 11.9: one live locked episode of a series, opened for good, once every
-- wait_unlock_hours, for a viewer who can't open it otherwise. Answers:
--   unavailable   no caller, or the episode isn't live
--   disabled      the wait is off
--   not_locked    free by its own access, or unlocked already
--   subscribed    Talebrim Unlimited opens it: a plan never spends the wait
--   cooldown      claimed in this series too recently (with seconds_left)
--   claimed       opened, and the next wait starts (with its seconds_left)
create function public.claim_wait_unlock(p_episode_id uuid)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_enabled boolean;
  v_hours integer;
  v_state text;
  v_series_id uuid;
  v_seconds_left integer;
  v_written bigint;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select c.wait_unlock_enabled, c.wait_unlock_hours
    into v_enabled, v_hours
  from public.app_config c
  where c.id = 1;

  if v_enabled is not true then
    return jsonb_build_object('status', 'disabled');
  end if;

  -- The viewer's lock: a second tap, or a coin unlock of the same episode,
  -- waits here, then finds the first one's row.
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  v_state := public.can_watch_episode(p_episode_id);
  if v_state = 'unavailable' then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if v_state = 'member' then
    return jsonb_build_object('status', 'subscribed');
  end if;
  if v_state <> 'locked' then
    return jsonb_build_object('status', 'not_locked');
  end if;

  select ec.series_id
    into v_series_id
  from public.episodes_catalog ec
  where ec.id = p_episode_id;

  if not found then
    return jsonb_build_object('status', 'unavailable');
  end if;

  v_seconds_left := public.wait_unlock_status(v_series_id);
  if v_seconds_left is null then
    -- Turned off a moment ago.
    return jsonb_build_object('status', 'disabled');
  end if;
  if v_seconds_left > 0 then
    return jsonb_build_object('status', 'cooldown', 'seconds_left', v_seconds_left);
  end if;

  insert into public.episode_unlocks (user_id, episode_id, series_id, source, coins_spent)
  values (v_caller, p_episode_id, v_series_id, 'wait', 0)
  on conflict (user_id, episode_id) do nothing;
  get diagnostics v_written = row_count;

  if v_written = 0 then
    return jsonb_build_object('status', 'not_locked');
  end if;
  return jsonb_build_object('status', 'claimed', 'seconds_left', v_hours * 3600);
end;
$$;

comment on function public.claim_wait_unlock(uuid) is
  'Opens one live locked episode for the caller for good, once per series '
  'every wait_unlock_hours, under the viewer''s lock: unavailable, disabled '
  '(the wait is off), not_locked, subscribed (a plan never spends it), '
  'cooldown (with seconds_left) or claimed (with the next wait''s '
  'seconds_left). The only way a viewer writes a ''wait'' unlock.';

revoke all on function public.claim_wait_unlock(uuid) from public, anon, authenticated;
grant execute on function public.claim_wait_unlock(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- unlock_quote(): the wait
-- ---------------------------------------------------------------------------

-- D05's function (20261202120332) with one change: "wait", which answered null,
-- now answers
--   null                             free after a wait is off
--   {"seconds_left": n, "hours": n}  seconds until the next free episode of
--                                    this series (0: "Watch free now"), and the
--                                    wait's length for the row's words
-- The rest of the body, the signature and the grants (create or replace keeps
-- them) are D05's. {"status": <the lock rule>}, and when locked:
--   episode_id, series_id, episode_number,
--   price                   the series' coins per episode,
--   balance,
--   rest                    {"episodes", "full_price", "price"} for the rest
--                           of the series, by unlock_rest_of_series()'s rule;
--                           null when it would answer anything but a price
--                           (one episode left),
--   wait                    as above,
--   first_top_up_eligible   never bought coins, and a first top-up pack is on,
--   auto_unlock,
--   packs                   the active packs' coins (never a price): the first
--                           top-up first and only when eligible, then by sort.
create or replace function public.unlock_quote(p_episode_id uuid)
returns jsonb
language plpgsql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_state text;
  v_series_id uuid;
  v_number integer;
  v_price integer;
  v_left integer;
  v_discount_pct integer;
  v_eligible boolean;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  v_state := public.episode_watch_state(p_episode_id, v_caller);
  if v_state <> 'locked' then
    return jsonb_build_object('status', v_state);
  end if;

  select ec.series_id, ec.number, s.coins_per_episode
    into v_series_id, v_number, v_price
  from public.episodes_catalog ec
  join public.series s on s.id = ec.series_id
  where ec.id = p_episode_id;

  -- The rest of the series, as unlock_rest_of_series() counts it.
  select count(*)
    into v_left
  from public.episodes_catalog ec
  where ec.series_id = v_series_id
    and ec.access = 'locked'
    and not exists (
      select 1
      from public.episode_unlocks u
      where u.user_id = v_caller
        and u.episode_id = ec.id
    );

  select c.rest_of_series_discount_pct
    into v_discount_pct
  from public.app_config c
  where c.id = 1;

  v_eligible :=
    not exists (
      select 1
      from public.coin_accounts a
      where a.user_id = v_caller
        and a.first_top_up_at is not null
    )
    and exists (
      select 1
      from public.coin_packs p
      where p.is_first_top_up
        and p.is_active
    );

  return jsonb_build_object(
    'status', 'locked',
    'episode_id', p_episode_id,
    'series_id', v_series_id,
    'episode_number', v_number,
    'price', v_price,
    'balance', public.coin_balance(v_caller),
    'rest', case when v_left >= 2 then jsonb_build_object(
      'episodes', v_left,
      'full_price', v_left * v_price,
      'price', ceil(v_left * v_price * (100 - v_discount_pct) / 100.0)::integer
    ) end,
    'wait', (
      select jsonb_build_object('seconds_left', w.seconds_left, 'hours', c.wait_unlock_hours)
      from public.app_config c
      cross join lateral (select public.wait_unlock_status(v_series_id) as seconds_left) w
      where c.id = 1
        and w.seconds_left is not null
    ),
    'first_top_up_eligible', v_eligible,
    'auto_unlock', coalesce((
      select a.auto_unlock
      from public.coin_accounts a
      where a.user_id = v_caller
    ), false),
    'packs', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'product_id', p.product_id,
          'coins', p.coins,
          'bonus_coins', p.bonus_coins,
          'is_first_top_up', p.is_first_top_up,
          'badge', p.badge,
          'sort', p.sort
        )
        order by p.is_first_top_up desc, p.sort, p.product_id
      )
      from public.coin_packs p
      where p.is_active
        and (v_eligible or not p.is_first_top_up)
    ), '[]'::jsonb)
  );
end;
$$;

comment on function public.unlock_quote(uuid) is
  'The unlock sheet''s data, writing nothing: status (the lock rule; '
  'unavailable without a caller), and when locked: episode_id, series_id, '
  'episode_number, price, balance, rest ({episodes, full_price, price} or '
  'null), wait (null while free after a wait is off, else {seconds_left, '
  'hours}, 0 seconds meaning now), first_top_up_eligible, auto_unlock and '
  'packs (coins only; prices come from the stores).';

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database):
-- ---------------------------------------------------------------------------
-- First run unlock_quote()'s create function from 20261202120332 again, as
-- "create or replace", with its comment: this file's reads wait_unlock_status().
-- drop function if exists public.claim_wait_unlock(uuid);
-- drop function if exists public.wait_unlock_status(uuid);
-- drop function if exists public.claim_task(text);
-- drop function if exists public.task_status();
-- drop function if exists public.claim_daily_reward(text);
-- drop function if exists public.daily_reward_status(text);
-- alter table public.app_config
--   drop column if exists wait_unlock_hours,
--   drop column if exists wait_unlock_enabled,
--   drop column if exists streak_saver_per_week,
--   drop column if exists daily_reward_ladder;
-- drop table if exists public.task_claims;
-- drop table if exists public.daily_checkins;
-- drop table if exists public.reward_tasks;
