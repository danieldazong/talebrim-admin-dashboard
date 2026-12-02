-- Verification for the micro-drama rewards (migration 20261202155214; the
-- mobile app's prompt D06; architecture § 9.13): reward_tasks, daily_checkins,
-- task_claims, app_config's four reward columns, the daily reward, the tasks,
-- free after a wait, and the wait in unlock_quote().
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_rewards.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds or writes is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, entitlements,
-- tasks, follows, progress, check-ins, claims, accounts, lots, transactions,
-- unlocks, an activity_log entry, app_config's values for the run, the two
-- helper functions (pg_temp), and the broadcast messages its catalogue writes
-- send. Only the pass/fail report survives, in a temp table that disappears
-- with the session.
--
-- REAL ROWS MAY EXIST (it runs for years): every check counts only its own ids
-- and "rlstest" tasks, never a table's total.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. A one-letter caller is
-- the viewer user_rlstestRewards<letter>, an id no real account can have:
--   K, G      the day in Kiritimati (UTC+14) and in Pago Pago (UTC-11)
--   V         a viewer whose phone sends no real timezone
--   T, R      changes of timezone
--   D         eight days in a row
--   M         missed days; N, O  a saver used 6 and 7 days ago; H, I  two and
--             three missed days; L  the saver's setting
--   C         a ladder day worth 0, and a wait of 2 hours
--   F, J      the tasks; Y  a task's lock
--   A, B      the wait (the archived design's two readers); U  a coin unlock;
--             W  a wait's lock; Z  a constraint probe
--   S         a Talebrim Unlimited subscriber (an active ad_free entitlement)
--   E         a viewer whose plan ended an hour ago
-- and
--   anon      the guest: no token
--   admin     metadata.role = admin
--   service   service_role: no caller at all
--   owner     the migration owner: seeds, ages rows, inspects
--
-- What it seeds, every slug, title and vendor id starting "rlstest":
--   app_config for the run: the ladder 5, 7, 9, 12, 15, 19, 28 (their sum, 95,
--     is 6.79 fourteenths, so a watching task pays at most 6), one saver, coins
--     for 30 days, the wait on at 24 hours;
--   series P, published, 20 coins an episode: 1 free; 2 to 6 locked; all live;
--     7 locked and scheduled for tomorrow; 8 locked, its video processing;
--   series Q, published: two live locked episodes;
--   series X, a draft: one locked episode on a ready video;
--   S's active plan and E's ended one.
--
-- THE CLOCK: everything runs in ONE transaction, where now() stands still. So
-- days pass by moving a viewer's rows back (pg_temp.rlstest_days_pass()), and
-- the edges of the wait and of the 20 hours are met by moving created_at.
-- watch_progress keeps its own clock on every write, so
-- pg_temp.rlstest_age_progress() stands it still for one update.
-- That clock is clock_timestamp(): the script refuses to start in the two
-- minutes before a midnight it counts finished episodes by (00:00 and 10:00
-- UTC), where a row could land on the next day.
--
-- THE VIEWER'S LOCK is a transaction-level advisory lock, so once a function
-- takes a viewer's key the run holds it to the end. Each lock check uses a
-- viewer whose key no earlier call took (K, Y and W).
--
-- A missing precondition (the migration, app_config's row, the hour) raises
-- VF001 and the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement that
-- runs, or "error NNNNN" for one that must be refused: 42501 (insufficient
-- privilege, or a row level security violation), 23503 (foreign key), 23514
-- (check).

create temp table drama_rewards_results (
  n int,
  tbl text,
  caller text,
  check_name text,
  expected text,
  actual text,
  pass boolean
);

do $test$
declare
  prefix constant text := 'user_rlstestRewards';
  viewers constant text[] := array['A','B','C','D','E','F','G','H','I','J','K','L','M','N','O','R','S','T','U','V','W','Y','Z'];
  series_p uuid := gen_random_uuid();
  series_q uuid := gen_random_uuid();
  series_x uuid := gen_random_uuid();
  -- A series and an episode id that exist nowhere.
  nope uuid := gen_random_uuid();
  v_video uuid;
  v_episode uuid;
  v_letter text;
  -- The six functions, as regprocedure text; the three claims, the three
  -- readers.
  claims constant text := $f$'public.claim_daily_reward(text)'::regprocedure, 'public.claim_task(text)'::regprocedure, 'public.claim_wait_unlock(uuid)'::regprocedure$f$;
  readers constant text := $f$'public.daily_reward_status(text)'::regprocedure, 'public.task_status()'::regprocedure, 'public.wait_unlock_status(uuid)'::regprocedure$f$;
  -- The three tables, as regclass text.
  tbls constant text := $f$'public.reward_tasks'::regclass, 'public.daily_checkins'::regclass, 'public.task_claims'::regclass$f$;
  -- A viewer's key in pg_locks, held by this session: a bigint advisory key
  -- shows its high half in classid and its low half in objid.
  held constant text := $f$select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and granted and objsubid = 1 and ((classid::bigint << 32) | objid::bigint) = hashtextextended('viewer:' || $f$;
  -- A status, s, in six parts: status, claimed_today, streak_day, coins,
  -- days_in_a_row, savers_left.
  six constant text := $f$s ->> 'status' || ':' || (s ->> 'claimed_today') || ':' || (s ->> 'streak_day') || ':' || (s ->> 'coins') || ':' || (s ->> 'days_in_a_row') || ':' || (s ->> 'savers_left')$f$;
  -- Local dates and midnights, worked out without a timezone: Kiritimati is
  -- always UTC+14 and Pago Pago always UTC-11.
  kdate constant text := $f$((now() at time zone 'UTC') + interval '14 hours')::date$f$;
  gdate constant text := $f$((now() at time zone 'UTC') - interval '11 hours')::date$f$;
  udate constant text := $f$(now() at time zone 'UTC')::date$f$;
  checks jsonb := '[]';
  subs jsonb;
  sub_key text;
  sub_value text;
  t record;
  stmt text;
  n bigint;
  actual text;
  results jsonb := '[]';
  i int := 0;
begin
  begin
    -- Test data and checks. Everything in this block is rolled back.

    if to_regclass('public.reward_tasks') is null
      or to_regclass('public.daily_checkins') is null
      or to_regclass('public.task_claims') is null
      or to_regprocedure('public.claim_daily_reward(text)') is null
      or to_regprocedure('public.claim_task(text)') is null
      or to_regprocedure('public.claim_wait_unlock(uuid)') is null then
      raise exception using errcode = 'VF001', message = 'the rewards migration (20261202155214) is not applied';
    end if;

    if not exists (select 1 from public.app_config where id = 1) then
      raise exception using errcode = 'VF001', message = 'app_config has no row';
    end if;

    if exists (
      select 1
      from unnest(array['UTC', 'Pacific/Kiritimati']) as z(name)
      where (now() at time zone z.name)::date <> ((now() + interval '2 minutes') at time zone z.name)::date
    ) then
      raise exception using errcode = 'VF001', message = 'within two minutes of a midnight this script counts by: run it again in two minutes';
    end if;

    -- As if p_days passed for a viewer: their check-ins and daily claims move
    -- back, and the lots those paid give up the keys today's next claim needs.
    -- Two moves each, so no row lands on another's key on the way. Answers how
    -- many check-ins and daily claims moved.
    execute $fn$
      create function pg_temp.rlstest_days_pass(p_user text, p_days integer)
      returns bigint
      language plpgsql
      as $body$
      declare
        v_checkins bigint;
        v_claims bigint;
      begin
        update public.daily_checkins
        set local_date = local_date - 10000
        where user_id = p_user;
        update public.daily_checkins
        set local_date = local_date + 10000 - p_days,
            created_at = created_at - make_interval(days => p_days)
        where user_id = p_user;
        get diagnostics v_checkins = row_count;

        update public.task_claims
        set period_key = to_char(period_key::date - 10000, 'YYYY-MM-DD')
        where user_id = p_user and period_key <> 'once';
        update public.task_claims
        set period_key = to_char(period_key::date + 10000 - p_days, 'YYYY-MM-DD'),
            created_at = created_at - make_interval(days => p_days)
        where user_id = p_user and period_key <> 'once';
        get diagnostics v_claims = row_count;

        update public.coin_lots
        set source_ref = 'rlstest-aged-' || id::text
        where user_id = p_user
          and source in ('daily_reward', 'task')
          and source_ref ~ ':\d{4}-\d{2}-\d{2}$';

        return v_checkins + v_claims;
      end;
      $body$
    $fn$;

    -- As if a viewer's progress was last written p_days earlier. The progress
    -- clock overwrites updated_at on every write, so it stands still for this
    -- one update (uncommitted: no other session sees it), then is put back.
    execute $fn$
      create function pg_temp.rlstest_age_progress(p_user text, p_days integer)
      returns bigint
      language plpgsql
      as $body$
      declare
        v_clock text := pg_get_functiondef('public.set_progress_clock()'::regprocedure);
        v_rows bigint;
      begin
        execute 'create or replace function public.set_progress_clock() returns trigger language plpgsql set search_path = '''' as ''begin return new; end''';
        update public.watch_progress
        set updated_at = updated_at - make_interval(days => p_days)
        where user_id = p_user;
        get diagnostics v_rows = row_count;
        execute v_clock;
        return v_rows;
      end;
      $body$
    $fn$;

    -- Seeded as the owner, which RLS does not restrict.
    update public.app_config
    set daily_reward_ladder = '{5,7,9,12,15,19,28}',
        streak_saver_per_week = 1,
        earned_coin_expiry_days = 30,
        wait_unlock_enabled = true,
        wait_unlock_hours = 24
    where id = 1;

    subs := jsonb_build_object(
      '{P}', quote_literal(series_p::text),
      '{Q}', quote_literal(series_q::text),
      '{X}', quote_literal(series_x::text),
      '{NOPE}', quote_literal(nope::text),
      '{ADMIN}', quote_literal(prefix || 'Admin'),
      '{PREFIX}', prefix,
      '{CLAIMS}', claims,
      '{READERS}', readers,
      '{SIX}', six,
      '{TBLS}', tbls,
      '{HELD}', held,
      '{KDATE}', kdate,
      '{GDATE}', gdate,
      '{UDATE}', udate
    );

    foreach v_letter in array viewers loop
      subs := subs || jsonb_build_object('{' || v_letter || '}', quote_literal(prefix || v_letter));
    end loop;

    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (series_p, 'rlstest-rewards-p', 'rlstest P', 'published', 20, 1),
      (series_q, 'rlstest-rewards-q', 'rlstest Q', 'published', 20, 0),
      (series_x, 'rlstest-rewards-x', 'rlstest X', 'draft', 20, 0);

    for t in
      select * from (values
        ('P1', series_p, 1, 'free', interval '-1 day', 'ready'),
        ('P2', series_p, 2, 'locked', interval '-1 day', 'ready'),
        ('P3', series_p, 3, 'locked', interval '-1 day', 'ready'),
        ('P4', series_p, 4, 'locked', interval '-1 day', 'ready'),
        ('P5', series_p, 5, 'locked', interval '-1 day', 'ready'),
        ('P6', series_p, 6, 'locked', interval '-1 day', 'ready'),
        ('P7', series_p, 7, 'locked', interval '1 day', 'ready'),
        ('P8', series_p, 8, 'locked', interval '-1 day', 'processing'),
        ('Q1', series_q, 1, 'locked', interval '-1 day', 'ready'),
        ('Q2', series_q, 2, 'locked', interval '-1 day', 'ready'),
        ('X1', series_x, 1, 'locked', interval '-1 day', 'ready')
      ) as v(key, series_id, number, access, publish_in, video_status)
    loop
      insert into public.video_assets (provider, provider_asset_id, status, duration_seconds)
      values (
        'cloudflare_stream', 'rlstest-rewards-' || lower(t.key), t.video_status,
        case when t.video_status = 'ready' then 90 end
      )
      returning id into v_video;

      insert into public.episodes (series_id, number, access, publish_at, video_asset_id)
      values (t.series_id, t.number, t.access, now() + t.publish_in, v_video)
      returning id into v_episode;

      subs := subs || jsonb_build_object('{' || t.key || '}', quote_literal(v_episode::text));
    end loop;

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment) values
      (prefix || 'S', 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox'),
      (prefix || 'E', 'ad_free', now() - interval '1 hour', 'test_store', 'sandbox');

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'P''s live episodes are 1 to 6 (7 is scheduled, 8''s video is processing)', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1:free,2:locked,3:locked,4:locked,5:locked,6:locked'),
      ('episodes_catalog', 'anon', 'Q''s are two locked ones', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {Q}$q$, '1:locked,2:locked'),
      ('episodes_catalog', 'anon', 'X, a draft, has no live episode', $q$select count(*) from public.episodes_catalog where series_id = {X}$q$, '0'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true'),
      ('entitlements', 'E', 'E''s plan has really ended (has_active_plan() false)', $q$select public.has_active_plan()$q$, 'false'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true'),
      ('app_config', 'owner', 'the run''s settings', $q$select daily_reward_ladder::text || ':' || streak_saver_per_week || ':' || earned_coin_expiry_days || ':' || wait_unlock_enabled || ':' || wait_unlock_hours from public.app_config where id = 1$q$, '{5,7,9,12,15,19,28}:1:30:true:24'),
      ('viewers', 'owner', 'no test viewer holds anything yet', $q$select (select count(*) from public.coin_accounts where user_id like '{PREFIX}%') || ':' || (select count(*) from public.daily_checkins where user_id like '{PREFIX}%') || ':' || (select count(*) from public.task_claims where user_id like '{PREFIX}%') || ':' || (select count(*) from public.episode_unlocks where user_id like '{PREFIX}%')$q$, '0:0:0:0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The three tables: grants, policies, keys, indexes, checks
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all three', $q$select count(*) from pg_class where oid in ({TBLS}) and relrowsecurity$q$, '3'),
      ('tables', 'owner', 'authenticated holds exactly the planned privileges', $q$select string_agg(table_name::text || ':' || privilege_type::text, ',' order by table_name::text collate "C", privilege_type::text collate "C") from information_schema.role_table_grants where table_schema = 'public' and table_name in ('reward_tasks', 'daily_checkins', 'task_claims') and grantee = 'authenticated'$q$,
        'daily_checkins:SELECT,reward_tasks:DELETE,reward_tasks:INSERT,reward_tasks:SELECT,reward_tasks:UPDATE,task_claims:SELECT'),
      ('tables', 'owner', 'anon and PUBLIC hold nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ({TBLS}) and (a.grantee = 0 or a.grantee = 'anon'::regrole)$q$, '0'),
      ('tables', 'owner', 'service_role keeps select, insert, update and delete on all three', $q$select count(*) from pg_class c where c.oid in ({TBLS}) and has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete')$q$, '3'),

      ('policies', 'owner', 'one policy per planned command, each for authenticated only', $q$select string_agg(tablename::text || '.' || policyname::text || ':' || cmd || ':' || array_to_string(roles, '+'), ',' order by tablename::text collate "C", policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename in ('reward_tasks', 'daily_checkins', 'task_claims')$q$,
        'daily_checkins.daily_checkins_select:SELECT:authenticated,reward_tasks.reward_tasks_delete:DELETE:authenticated,reward_tasks.reward_tasks_insert:INSERT:authenticated,reward_tasks.reward_tasks_select:SELECT:authenticated,reward_tasks.reward_tasks_update:UPDATE:authenticated,task_claims.task_claims_select:SELECT:authenticated'),
      ('policies', 'owner', 'the two viewer tables'' policies test the caller''s own sub', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('daily_checkins', 'task_claims') and qual like '%user_id = ( SELECT (auth.jwt() ->> ''sub''::text)%'$q$, '2'),
      ('policies', 'owner', 'and have no is_admin() branch', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('daily_checkins', 'task_claims') and (coalesce(qual, '') || ' ' || coalesce(with_check, '')) like '%is_admin%'$q$, '0'),
      ('policies', 'owner', 'tasks: viewers read the active ones, admins all; admins write', $q$select string_agg(policyname::text || ':' || (coalesce(qual, '') like '%is_active%')::text || ':' || ((coalesce(qual, '') || coalesce(with_check, '')) like '%is_admin()%')::text, ',' order by policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename = 'reward_tasks'$q$,
        'reward_tasks_delete:false:true,reward_tasks_insert:false:true,reward_tasks_select:true:true,reward_tasks_update:false:true'),

      ('keys', 'owner', 'one foreign key: a claim''s task, restricted on delete and update', $q$select string_agg(cl.relname::text || '.' || co.conname::text || ':' || fr.relname::text || ':' || co.confdeltype::text || co.confupdtype::text, ',' order by cl.relname::text collate "C", co.conname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_class fr on fr.oid = co.confrelid where co.contype = 'f' and co.conrelid in ({TBLS})$q$,
        'task_claims.task_claims_task_slug_fkey:reward_tasks:rr'),
      ('keys', 'owner', 'the primary keys', $q$select string_agg(cl.relname::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum), ',' order by cl.relname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid where co.contype = 'p' and co.conrelid in ({TBLS})$q$,
        'daily_checkins:user_id+local_date,reward_tasks:slug,task_claims:user_id+task_slug+period_key'),
      ('checks', 'owner', 'the three tables'' check constraints', $q$select string_agg(conname::text, ',' order by conname::text collate "C") from pg_constraint where contype = 'c' and conrelid in ({TBLS})$q$,
        'daily_checkins_coins_non_negative,daily_checkins_streak_day_range,daily_checkins_user_id_format,reward_tasks_cadence_check,reward_tasks_coins_positive,reward_tasks_rule_check,reward_tasks_slug_format,task_claims_coins_non_negative,task_claims_user_id_format'),
      ('columns', 'owner', 'the three tables'' columns', $q$select string_agg(table_name::text || '.' || column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || coalesce(column_default, '-'), ',' order by table_name::text collate "C", ordinal_position) from information_schema.columns where table_schema = 'public' and table_name in ('reward_tasks', 'daily_checkins', 'task_claims')$q$,
        'daily_checkins.user_id:text:NO:-,daily_checkins.local_date:date:NO:-,daily_checkins.streak_day:integer:NO:-,daily_checkins.coins:integer:NO:-,daily_checkins.used_streak_saver:boolean:NO:false,daily_checkins.created_at:timestamp with time zone:NO:now(),reward_tasks.slug:text:NO:-,reward_tasks.label:text:NO:-,reward_tasks.description:text:NO:''''::text,reward_tasks.coins:integer:NO:-,reward_tasks.cadence:text:NO:-,reward_tasks.rule:jsonb:NO:-,reward_tasks.sort:integer:NO:0,reward_tasks.is_active:boolean:NO:false,task_claims.user_id:text:NO:-,task_claims.task_slug:text:NO:-,task_claims.period_key:text:NO:-,task_claims.coins:integer:NO:-,task_claims.created_at:timestamp with time zone:NO:now()'),

      ('daily_checkins', 'owner', 'a user id that isn''t a Clerk id is refused', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ('not-a-clerk-id', '2000-01-01', 1, 5)$q$, 'error 23514'),
      ('daily_checkins', 'owner', 'a streak day of 0 is refused', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ({Z}, '2000-01-01', 0, 5)$q$, 'error 23514'),
      ('daily_checkins', 'owner', 'a streak day of 8 is refused', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ({Z}, '2000-01-01', 8, 5)$q$, 'error 23514'),
      ('daily_checkins', 'owner', 'coins below 0 are refused', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ({Z}, '2000-01-01', 1, -1)$q$, 'error 23514'),
      ('task_claims', 'owner', 'a user id that isn''t a Clerk id is refused', $q$insert into public.task_claims (user_id, task_slug, period_key, coins) values ('not-a-clerk-id', 'rlstest_none', 'once', 5)$q$, 'error 23514'),
      ('task_claims', 'owner', 'coins below 0 are refused', $q$insert into public.task_claims (user_id, task_slug, period_key, coins) values ({Z}, 'rlstest_none', 'once', -1)$q$, 'error 23514'),
      ('task_claims', 'owner', 'a task that doesn''t exist is refused', $q$insert into public.task_claims (user_id, task_slug, period_key, coins) values ({Z}, 'rlstest_none', 'once', 5)$q$, 'error 23503')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. app_config's reward settings
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('app_config', 'owner', 'four new columns, not null, defaulting to the owner''s values', $q$select string_agg(column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || column_default, ' ' order by column_name::text collate "C") from information_schema.columns where table_schema = 'public' and table_name = 'app_config' and column_name in ('daily_reward_ladder', 'streak_saver_per_week', 'wait_unlock_enabled', 'wait_unlock_hours')$q$,
        'daily_reward_ladder:ARRAY:NO:''{10,15,15,20,20,25,35}''::integer[] streak_saver_per_week:integer:NO:1 wait_unlock_enabled:boolean:NO:true wait_unlock_hours:integer:NO:24'),
      ('app_config', 'owner', 'a ladder of six is refused', $q$update public.app_config set daily_reward_ladder = '{1,2,3,4,5,6}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'of eight', $q$update public.app_config set daily_reward_ladder = '{1,2,3,4,5,6,7,8}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'of none', $q$update public.app_config set daily_reward_ladder = '{}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'one with a null', $q$update public.app_config set daily_reward_ladder = '{1,2,3,null,5,6,7}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'one below 0', $q$update public.app_config set daily_reward_ladder = '{1,2,3,-4,5,6,7}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'one of two dimensions', $q$update public.app_config set daily_reward_ladder = '{{1,2,3,4,5,6,7}}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'and one that doesn''t start at day 1', $q$update public.app_config set daily_reward_ladder = '[0:6]={1,2,3,4,5,6,7}' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'a saver of -1 is refused', $q$update public.app_config set streak_saver_per_week = -1 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'a wait of 0 hours is refused', $q$update public.app_config set wait_unlock_hours = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'admin', 'the admin reads all four (D13''s Money section)', $q$select daily_reward_ladder::text || ':' || streak_saver_per_week || ':' || wait_unlock_enabled || ':' || wait_unlock_hours from public.app_config where id = 1$q$, '{5,7,9,12,15,19,28}:1:true:24'),
      ('app_config', 'admin', 'and changes them', $q$update public.app_config set daily_reward_ladder = '{0,0,0,0,0,0,0}', streak_saver_per_week = 0, wait_unlock_enabled = false, wait_unlock_hours = 48 where id = 1$q$, 'rows=1'),
      ('app_config', 'owner', 'back to the run''s', $q$update public.app_config set daily_reward_ladder = '{5,7,9,12,15,19,28}', streak_saver_per_week = 1, wait_unlock_enabled = true, wait_unlock_hours = 24 where id = 1$q$, 'rows=1'),
      ('app_config', 'A', 'a viewer reads none of them', $q$select count(*) from public.app_config$q$, '0'),
      ('reader_config', 'anon', 'and reader_config() carries none of them', $q$select string_agg(k, ',' order by k) from jsonb_object_keys(public.reader_config()) as k where k like '%reward%' or k like '%streak%' or k like '%wait%'$q$, 'null')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. reward_tasks: who reads and writes them, and what a task may ask
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('reward_tasks', 'admin', 'the admin adds a task: save 2 series, once, 40 coins', $q$insert into public.reward_tasks (slug, label, description, coins, cadence, rule, sort, is_active) values ('rlstest_follow_two', 'Save 2 series', 'Add two series to My List.', 40, 'once', '{"type":"follows","count":2}', -40, true)$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'finish 2 episodes, daily, 50 coins', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule, sort, is_active) values ('rlstest_watch_two', 'Finish 2 episodes', 50, 'daily', '{"type":"episodes_finished","count":2}', -30, true)$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'finish 1 episode, once, 4 coins', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule, sort, is_active) values ('rlstest_watch_once', 'Finish an episode', 4, 'once', '{"type":"episodes_finished","count":1}', -20, true)$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'save 1 series, daily, 8 coins', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule, sort, is_active) values ('rlstest_follow_daily', 'Save a series', 8, 'daily', '{"type":"follows","count":1}', -10, true)$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'and one that says nothing else', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_off', 'Off', 5, 'once', '{"type":"follows","count":1}')$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'which is off, sorted 0, with no description', $q$select is_active || ':' || sort || ':' || description || ':' from public.reward_tasks where slug = 'rlstest_off'$q$, 'false:0::'),
      ('reward_tasks', 'A', 'a viewer reads the active ones only', $q$select string_agg(slug, ',' order by sort) from public.reward_tasks where slug like 'rlstest%'$q$, 'rlstest_follow_two,rlstest_watch_two,rlstest_watch_once,rlstest_follow_daily'),
      ('reward_tasks', 'admin', 'the admin reads all five', $q$select count(*) from public.reward_tasks where slug like 'rlstest%'$q$, '5'),
      ('reward_tasks', 'anon', 'the guest reads none (refused)', $q$select count(*) from public.reward_tasks$q$, 'error 42501'),
      ('reward_tasks', 'A', 'a viewer can''t add one', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_by_a', 'x', 1000, 'daily', '{"type":"follows","count":1}')$q$, 'error 42501'),
      ('reward_tasks', 'A', 'or change one', $q$update public.reward_tasks set coins = 1000 where slug like 'rlstest%'$q$, 'rows=0'),
      ('reward_tasks', 'A', 'or delete one', $q$delete from public.reward_tasks where slug like 'rlstest%'$q$, 'rows=0'),
      ('reward_tasks', 'A', 'or truncate', $q$truncate public.reward_tasks cascade$q$, 'error 42501'),
      ('reward_tasks', 'anon', 'nor can the guest add one', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_by_g', 'x', 1000, 'daily', '{"type":"follows","count":1}')$q$, 'error 42501'),
      ('reward_tasks', 'owner', 'the tasks are unchanged', $q$select string_agg(slug || ':' || coins, ',' order by sort) from public.reward_tasks where slug like 'rlstest%'$q$, 'rlstest_follow_two:40,rlstest_watch_two:50,rlstest_watch_once:4,rlstest_follow_daily:8,rlstest_off:5'),
      ('reward_tasks', 'admin', 'the admin changes a task', $q$update public.reward_tasks set label = 'Still off' where slug = 'rlstest_off'$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'adds one more', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_spare', 'x', 5, 'once', '{"type":"follows","count":1}')$q$, 'rows=1'),
      ('reward_tasks', 'admin', 'and deletes it, as nobody claimed it', $q$delete from public.reward_tasks where slug = 'rlstest_spare'$q$, 'rows=1'),

      ('reward_tasks', 'admin', 'a task for allowing notifications is refused', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"notifications","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'for push', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"push","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'for tracking', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"tracking","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'for sharing', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"share","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'for a rating', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"rate","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'and turning a task into one', $q$update public.reward_tasks set rule = '{"type":"notifications","count":1}' where slug = 'rlstest_off'$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'a rule with no type is refused', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'with no count', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows"}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'with nothing', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'with something more', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":1,"push":true}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'with a count of 0', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":0}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'below 0', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":-3}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'not whole', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":1.5}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'in words', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":"3"}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'null', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":null}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'or more than an integer holds', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '{"type":"follows","count":9999999999}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'a rule that is a list', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '["follows", 1]')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'or a word', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'once', '"follows"')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'a slug with capitals or spaces is refused', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('Rlstest Bad', 'x', 5, 'once', '{"type":"follows","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'of one character', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('r', 'x', 5, 'once', '{"type":"follows","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'or of 41', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values (repeat('r', 41), 'x', 5, 'once', '{"type":"follows","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', '0 coins are refused', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 0, 'once', '{"type":"follows","count":1}')$q$, 'error 23514'),
      ('reward_tasks', 'admin', 'a weekly cadence is refused', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_bad', 'x', 5, 'weekly', '{"type":"follows","count":1}')$q$, 'error 23514')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. The daily reward: the viewer's own day
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('daily_reward_status', 'K', 'before any claim: unclaimed, day 1 for 5 coins, no run, one saver', $q$select {SIX} from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'ok:false:1:5:0:1'),
      ('daily_reward_status', 'K', 'its keys', $q$select string_agg(k, ',' order by k) from (select public.daily_reward_status('Pacific/Kiritimati') as s) x, jsonb_object_keys(x.s) k$q$, 'claimed_today,coins,days_in_a_row,earned_coin_expiry_days,ladder,next_reset_at,savers_left,seconds_until_reset,status,streak_day,timezone'),
      ('daily_reward_status', 'K', 'the zone, the ladder and the expiry', $q$select (s ->> 'timezone') || ':' || (s ->> 'ladder') || ':' || (s ->> 'earned_coin_expiry_days') from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'Pacific/Kiritimati:[5, 7, 9, 12, 15, 19, 28]:30'),
      ('daily_reward_status', 'K', 'the next reset is Kiritimati''s midnight (14:00 UTC behind its date)', $q$select ((s ->> 'next_reset_at')::timestamptz = (({KDATE} + 1)::timestamp - interval '14 hours') at time zone 'UTC')::text from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'true'),
      ('daily_reward_status', 'K', 'in whole seconds, rounded up', $q$select ((s ->> 'seconds_until_reset')::int = ceil(extract(epoch from ((({KDATE} + 1)::timestamp - interval '14 hours') at time zone 'UTC') - now())) and (s ->> 'seconds_until_reset')::int between 1 and 86400)::text from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'true'),
      ('daily_reward_status', 'owner', 'and asking wrote nothing, and took no lock', $q$select (select count(*) from public.coin_accounts where user_id = {K}) || ':' || (select count(*) from public.daily_checkins where user_id = {K}) || ':' || ({HELD}{K}, 0))$q$, '0:0:0'),
      ('claim_daily_reward', 'K', 'K claims: day 1, 5 coins, one day in a row, the saver kept', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'claimed:true:1:5:1:1:false'),
      ('claim_daily_reward', 'owner', 'under K''s lock', $q${HELD}{K}, 0)$q$, '1'),
      ('daily_checkins', 'owner', 'one check-in, on Kiritimati''s date', $q$select string_agg((local_date = {KDATE})::text || ':' || streak_day || ':' || coins || ':' || used_streak_saver || ':' || (created_at = now())::text, ',') from public.daily_checkins where user_id = {K}$q$, 'true:1:5:false:true'),
      ('coin_accounts', 'owner', 'the first claim stored the zone, which is no change of zone', $q$select reward_timezone || ':' || coalesce(last_timezone_change_at::text, 'never') || ':' || debt || ':' || auto_unlock from public.coin_accounts where user_id = {K}$q$, 'Pacific/Kiritimati:never:0:false'),
      ('coin_lots', 'owner', 'one earned lot of 5, for 30 days, by the viewer and the date', $q$select string_agg(bucket || ':' || original_amount || ':' || remaining || ':' || (expires_at = now() + interval '30 days')::text || ':' || source || ':' || (source_ref = {K} || ':' || to_char({KDATE}, 'YYYY-MM-DD'))::text, ',') from public.coin_lots where user_id = {K}$q$, 'earned:5:5:true:daily_reward:true'),
      ('coin_transactions', 'owner', 'one credit of 5, balance 5, naming the lot, noted daily_reward', $q$select string_agg(t.kind || ':' || t.amount || ':' || t.balance_after || ':' || t.note || ':' || (t.lot_id = l.id)::text, ',') from public.coin_transactions t join public.coin_lots l on l.user_id = t.user_id where t.user_id = {K}$q$, 'credit:5:5:daily_reward:true'),
      ('coin_summary', 'K', 'which is K''s available balance', $q$select public.coin_summary() -> 'balance' ->> 'available'$q$, '5'),
      ('claim_daily_reward', 'K', 'again: already claimed, the same fields', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'already_claimed:true:1:5:1:1:Pacific/Kiritimati'),
      ('claim_daily_reward', 'owner', 'and nothing new: one check-in, one lot, one transaction', $q$select (select count(*) from public.daily_checkins where user_id = {K}) || ':' || (select count(*) from public.coin_lots where user_id = {K}) || ':' || (select count(*) from public.coin_transactions where user_id = {K})$q$, '1:1:1'),
      ('daily_reward_status', 'K', 'the status says so', $q$select {SIX} from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'ok:true:1:5:1:1'),

      ('daily_reward_status', 'G', 'in Pago Pago the next reset is its own midnight', $q$select ((s ->> 'next_reset_at')::timestamptz = (({GDATE} + 1)::timestamp + interval '11 hours') at time zone 'UTC')::text || ':' || ((s ->> 'seconds_until_reset')::int = ceil(extract(epoch from ((({GDATE} + 1)::timestamp + interval '11 hours') at time zone 'UTC') - now())))::text from (select public.daily_reward_status('Pacific/Pago_Pago') as s) x$q$, 'true:true'),
      ('claim_daily_reward', 'G', 'G claims there', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Pago_Pago') as s) x$q$, 'claimed:true:1:5:1:1:Pacific/Pago_Pago'),
      ('daily_checkins', 'owner', 'on Pago Pago''s date', $q$select (local_date = {GDATE})::text from public.daily_checkins where user_id = {G}$q$, 'true'),
      ('daily_checkins', 'owner', 'which, at the same moment, is an earlier day than K''s', $q$select (k.local_date - g.local_date in (1, 2))::text from public.daily_checkins k, public.daily_checkins g where k.user_id = {K} and g.user_id = {G}$q$, 'true'),

      ('daily_reward_status', 'V', 'Mars/Olympus is no timezone: judged in UTC, with every field', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.daily_reward_status('Mars/Olympus') as s) x$q$, 'invalid_timezone:false:1:5:0:1:UTC'),
      ('daily_reward_status', 'V', 'nor is UTC+5', $q$select public.daily_reward_status('UTC+5') ->> 'status'$q$, 'invalid_timezone'),
      ('daily_reward_status', 'V', 'nor a name in the wrong case', $q$select public.daily_reward_status('pacific/kiritimati') ->> 'status'$q$, 'invalid_timezone'),
      ('daily_reward_status', 'V', 'nor an empty one', $q$select public.daily_reward_status('') ->> 'status'$q$, 'invalid_timezone'),
      ('daily_reward_status', 'V', 'nor none', $q$select public.daily_reward_status(null) ->> 'status'$q$, 'invalid_timezone'),
      ('claim_daily_reward', 'V', 'a claim with Mars/Olympus', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Mars/Olympus') as s) x$q$, 'invalid_timezone:false:1:5:0:1:UTC'),
      ('claim_daily_reward', 'V', 'with UTC+5', $q$select public.claim_daily_reward('UTC+5') ->> 'status'$q$, 'invalid_timezone'),
      ('claim_daily_reward', 'V', 'with none', $q$select public.claim_daily_reward(null) ->> 'status'$q$, 'invalid_timezone'),
      ('claim_daily_reward', 'owner', 'wrote nothing: no account, check-in or lot', $q$select (select count(*) from public.coin_accounts where user_id = {V}) || ':' || (select count(*) from public.daily_checkins where user_id = {V}) || ':' || (select count(*) from public.coin_lots where user_id = {V})$q$, '0:0:0'),
      ('claim_daily_reward', 'K', 'K with Mars/Olympus: invalid, judged in the stored zone', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Mars/Olympus') as s) x$q$, 'invalid_timezone:true:1:5:1:1:Pacific/Kiritimati'),
      ('claim_daily_reward', 'K', 'and with none', $q$select (s ->> 'status') || ':' || (s ->> 'timezone') from (select public.claim_daily_reward(null) as s) x$q$, 'invalid_timezone:Pacific/Kiritimati'),
      ('coin_accounts', 'owner', 'which stays', $q$select reward_timezone from public.coin_accounts where user_id = {K}$q$, 'Pacific/Kiritimati'),

      ('daily_reward_status', 'service', 'no caller: unavailable', $q$select public.daily_reward_status('UTC')::text$q$, '{"status": "unavailable"}'),
      ('claim_daily_reward', 'service', 'no caller: unavailable', $q$select public.claim_daily_reward('UTC')::text$q$, '{"status": "unavailable"}'),
      ('daily_reward_status', 'anon', 'the guest can''t call it', $q$select public.daily_reward_status('UTC')$q$, 'error 42501'),
      ('claim_daily_reward', 'anon', 'or this', $q$select public.claim_daily_reward('UTC')$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. A change of timezone
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('claim_daily_reward', 'T', 'T claims in Pago Pago', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Pago_Pago') as s) x$q$, 'claimed:true:1:5:1:1:Pacific/Pago_Pago'),
      ('claim_daily_reward', 'T', 'then sets the phone to Kiritimati, where it is tomorrow: already claimed, judged in Pago Pago', $q$select (s ->> 'status') || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'already_claimed:Pacific/Pago_Pago'),
      ('coin_accounts', 'owner', 'the old zone stays, with one check-in', $q$select a.reward_timezone || ':' || coalesce(a.last_timezone_change_at::text, 'never') || ':' || (select count(*) from public.daily_checkins d where d.user_id = a.user_id) from public.coin_accounts a where a.user_id = {T}$q$, 'Pacific/Pago_Pago:never:1'),
      ('daily_checkins', 'owner', 'T''s claim is made 19 h 59 min 59 s old', $q$update public.daily_checkins set created_at = created_at - interval '19 hours 59 minutes 59 seconds' where user_id = {T}$q$, 'rows=1'),
      ('daily_reward_status', 'T', 'Kiritimati is still refused', $q$select (s ->> 'claimed_today') || ':' || (s ->> 'timezone') from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'true:Pacific/Pago_Pago'),
      ('claim_daily_reward', 'T', 'and claims nothing', $q$select (s ->> 'status') || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'already_claimed:Pacific/Pago_Pago'),
      ('coin_accounts', 'owner', 'the old zone stays, with one check-in', $q$select a.reward_timezone || ':' || (select count(*) from public.daily_checkins d where d.user_id = a.user_id) from public.coin_accounts a where a.user_id = {T}$q$, 'Pacific/Pago_Pago:1'),
      ('daily_checkins', 'owner', 'one second more: exactly 20 hours', $q$update public.daily_checkins set created_at = created_at - interval '1 second' where user_id = {T}$q$, 'rows=1'),
      ('daily_reward_status', 'T', 'Kiritimati is accepted: day 2 waits', $q$select (s ->> 'claimed_today') || ':' || (s ->> 'streak_day') || ':' || (s ->> 'timezone') from (select public.daily_reward_status('Pacific/Kiritimati') as s) x$q$, 'false:2:Pacific/Kiritimati'),
      ('coin_accounts', 'owner', 'asking stored nothing', $q$select reward_timezone || ':' || coalesce(last_timezone_change_at::text, 'never') from public.coin_accounts where user_id = {T}$q$, 'Pacific/Pago_Pago:never'),
      ('claim_daily_reward', 'T', 'T claims day 2 in Kiritimati', $q$select (s ->> 'status') || ':' || (s ->> 'streak_day') || ':' || (s ->> 'coins') || ':' || (s ->> 'days_in_a_row') || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'claimed:2:7:2:Pacific/Kiritimati'),
      ('coin_accounts', 'owner', 'the new zone is stored, with the time of the change, and two check-ins', $q$select a.reward_timezone || ':' || (a.last_timezone_change_at = now())::text || ':' || (select count(*) from public.daily_checkins d where d.user_id = a.user_id) from public.coin_accounts a where a.user_id = {T}$q$, 'Pacific/Kiritimati:true:2'),
      ('daily_checkins', 'owner', 'T''s claims are made 20 hours older', $q$update public.daily_checkins set created_at = created_at - interval '20 hours' where user_id = {T}$q$, 'rows=2'),
      ('claim_daily_reward', 'T', 'back to Pago Pago, whose date is behind the newest check-in''s: already claimed', $q$select (s ->> 'status') || ':' || (s ->> 'claimed_today') || ':' || (s ->> 'streak_day') || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Pago_Pago') as s) x$q$, 'already_claimed:true:2:Pacific/Pago_Pago'),
      ('coin_accounts', 'owner', 'the zone moved back, and no check-in was added', $q$select a.reward_timezone || ':' || (select count(*) from public.daily_checkins d where d.user_id = a.user_id) from public.coin_accounts a where a.user_id = {T}$q$, 'Pacific/Pago_Pago:2'),

      ('coin_accounts', 'owner', 'R''s zone is Pago Pago', $q$insert into public.coin_accounts (user_id, reward_timezone) values ({R}, 'Pacific/Pago_Pago')$q$, 'rows=1'),
      ('daily_checkins', 'owner', 'and R claimed yesterday there, 10 hours ago', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, created_at) values ({R}, {GDATE} - 1, 1, 5, now() - interval '10 hours')$q$, 'rows=1'),
      ('claim_daily_reward', 'R', 'a refused change doesn''t refuse the claim: R claims day 2, judged in Pago Pago', $q$select {SIX} || ':' || (s ->> 'timezone') from (select public.claim_daily_reward('Pacific/Kiritimati') as s) x$q$, 'claimed:true:2:7:2:1:Pacific/Pago_Pago'),
      ('daily_checkins', 'owner', 'on Pago Pago''s date, its zone kept', $q$select max(d.local_date - {GDATE}) || ':' || count(*) || ':' || min(a.reward_timezone) || ':' || coalesce(min(a.last_timezone_change_at)::text, 'never') from public.daily_checkins d join public.coin_accounts a on a.user_id = d.user_id where d.user_id = {R}$q$, '0:2:Pacific/Pago_Pago:never')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. The streak
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('claim_daily_reward', 'D', 'day 1', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:1:1:false'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '1'),
      ('daily_reward_status', 'D', 'before day 2: one day in a row so far', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:2:7:1:1'),
      ('claim_daily_reward', 'D', 'day 2', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:2:7:2:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '2'),
      ('claim_daily_reward', 'D', 'day 3', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:3:9:3:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '3'),
      ('claim_daily_reward', 'D', 'day 4', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:4:12:4:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '4'),
      ('claim_daily_reward', 'D', 'day 5', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:5:15:5:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '5'),
      ('claim_daily_reward', 'D', 'day 6', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:6:19:6:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '6'),
      ('claim_daily_reward', 'D', 'day 7, the largest', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:7:28:7:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({D}, 1)$q$, '7'),
      ('daily_reward_status', 'D', 'after day 7 the ladder starts again, and the run doesn''t', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:1:5:7:1'),
      ('claim_daily_reward', 'D', 'day 1 again: eight days in a row', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:8:1'),
      ('daily_checkins', 'owner', 'eight check-ins, a day apart', $q$select string_agg(streak_day || '@' || (local_date - {UDATE}), ',' order by local_date) from public.daily_checkins where user_id = {D}$q$, '1@-7,2@-6,3@-5,4@-4,5@-3,6@-2,7@-1,1@0'),
      ('coin_lots', 'owner', 'eight earned lots, 100 coins, none bought', $q$select count(*) || ':' || sum(original_amount) || ':' || count(*) filter (where bucket <> 'earned') from public.coin_lots where user_id = {D}$q$, '8:100:0'),
      ('coin_transactions', 'owner', 'eight credits, each with the balance after it', $q$select string_agg(amount || '>' || balance_after, ',' order by created_at) from public.coin_transactions where user_id = {D} and kind = 'credit' and note = 'daily_reward'$q$, '5>5,7>12,9>21,12>33,15>48,19>67,28>95,5>100'),
      ('coin_summary', 'D', 'D''s available balance', $q$select (s -> 'balance' ->> 'available') || ':' || (s -> 'balance' ->> 'purchased') from (select public.coin_summary() as s) x$q$, '100:0'),

      ('claim_daily_reward', 'M', 'M claims day 1', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:1:1'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({M}, 1)$q$, '1'),
      ('claim_daily_reward', 'M', 'and day 2', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:2:7:2:1'),
      ('days', 'owner', 'two days pass: one is missed', $q$select pg_temp.rlstest_days_pass({M}, 2)$q$, '2'),
      ('daily_reward_status', 'M', 'the saver can bridge it: day 3 waits, the run stands', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:3:9:2:1'),
      ('claim_daily_reward', 'M', 'the claim uses it: day 3, three days in a row, none left', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:3:9:3:0:true'),
      ('daily_checkins', 'owner', 'and the check-in says so', $q$select string_agg(streak_day || ':' || used_streak_saver, ',' order by local_date) from public.daily_checkins where user_id = {M}$q$, '1:false,2:false,3:true'),
      ('days', 'owner', 'a day passes', $q$select pg_temp.rlstest_days_pass({M}, 1)$q$, '3'),
      ('claim_daily_reward', 'M', 'day 4: the run counts across the bridged day', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:4:12:4:0:false'),
      ('days', 'owner', 'two days pass: a second is missed in the same week', $q$select pg_temp.rlstest_days_pass({M}, 2)$q$, '4'),
      ('daily_reward_status', 'M', 'no saver left: day 1 waits, the run is over', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:1:5:0:0'),
      ('claim_daily_reward', 'M', 'day 1, one day in a row', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:1:0:false'),

      ('daily_checkins', 'owner', 'N''s saver was used 6 days ago, and yesterday is missed', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, used_streak_saver, created_at) select {N}, {UDATE} - d.ago, d.streak_day, 5, d.saver, now() - make_interval(days => d.ago) from (values (8, 7, false), (6, 1, true), (5, 2, false), (4, 3, false), (3, 4, false), (2, 5, false)) as d(ago, streak_day, saver)$q$, 'rows=6'),
      ('daily_reward_status', 'N', 'inside the 7 days ending today: no saver left, day 1', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:1:5:0:0'),
      ('daily_checkins', 'owner', 'O''s was used 7 days ago, and yesterday is missed', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, used_streak_saver, created_at) select {O}, {UDATE} - d.ago, d.streak_day, 5, d.saver, now() - make_interval(days => d.ago) from (values (9, 7, false), (7, 1, true), (6, 2, false), (5, 3, false), (4, 4, false), (3, 5, false), (2, 6, false)) as d(ago, streak_day, saver)$q$, 'rows=7'),
      ('daily_reward_status', 'O', 'outside them: one left, day 7 waits, seven in a row', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:7:28:7:1'),
      ('claim_daily_reward', 'O', 'the claim uses it', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:7:28:8:0:true'),

      ('daily_checkins', 'owner', 'H missed two days', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, created_at) values ({H}, {UDATE} - 4, 1, 5, now() - interval '4 days'), ({H}, {UDATE} - 3, 2, 7, now() - interval '3 days')$q$, 'rows=2'),
      ('daily_reward_status', 'H', 'the run can''t go on', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:1:5:0:1'),
      ('claim_daily_reward', 'H', 'day 1, and the saver isn''t spent', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:1:1:false'),
      ('daily_checkins', 'owner', 'I missed three', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, created_at) values ({I}, {UDATE} - 5, 1, 5, now() - interval '5 days'), ({I}, {UDATE} - 4, 2, 7, now() - interval '4 days')$q$, 'rows=2'),
      ('claim_daily_reward', 'I', 'day 1, and the saver isn''t spent', $q$select {SIX} || ':' || (s ->> 'saver_used') from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:5:1:1:false'),

      ('daily_checkins', 'owner', 'L missed one day', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins, created_at) values ({L}, {UDATE} - 3, 1, 5, now() - interval '3 days'), ({L}, {UDATE} - 2, 2, 7, now() - interval '2 days')$q$, 'rows=2'),
      ('daily_reward_status', 'L', 'with one saver a week: day 3', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:3:9:2:1'),
      ('app_config', 'owner', 'with none', $q$update public.app_config set streak_saver_per_week = 0 where id = 1$q$, 'rows=1'),
      ('daily_reward_status', 'L', 'day 1', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:1:5:0:0'),
      ('app_config', 'owner', 'with two', $q$update public.app_config set streak_saver_per_week = 2 where id = 1$q$, 'rows=1'),
      ('daily_reward_status', 'L', 'day 3, with two left', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:3:9:2:2'),
      ('daily_reward_status', 'N', 'and N, who used one, has one left: day 6', $q$select {SIX} from (select public.daily_reward_status('UTC') as s) x$q$, 'ok:false:6:19:6:1'),
      ('app_config', 'owner', 'and back to one', $q$update public.app_config set streak_saver_per_week = 1 where id = 1$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. A ladder day worth 0
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('app_config', 'owner', 'day 1 is worth 0 for C''s turn', $q$update public.app_config set daily_reward_ladder = '{0,7,9,12,15,19,28}' where id = 1$q$, 'rows=1'),
      ('claim_daily_reward', 'C', 'C claims it', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'claimed:true:1:0:1:1'),
      ('daily_checkins', 'owner', 'which writes the check-in and the zone, and no coins', $q$select d.coins || ':' || a.reward_timezone || ':' || (select count(*) from public.coin_lots l where l.user_id = d.user_id) || ':' || (select count(*) from public.coin_transactions t where t.user_id = d.user_id) from public.daily_checkins d join public.coin_accounts a on a.user_id = d.user_id where d.user_id = {C}$q$, '0:UTC:0:0'),
      ('claim_daily_reward', 'C', 'and is claimed', $q$select {SIX} from (select public.claim_daily_reward('UTC') as s) x$q$, 'already_claimed:true:1:0:1:1'),
      ('app_config', 'owner', 'and back to the run''s', $q$update public.app_config set daily_reward_ladder = '{5,7,9,12,15,19,28}' where id = 1$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. The tasks
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('task_status', 'F', 'the active tasks by sort; a watching task pays at most 6 (95 / 14, rounded down)', $q$select string_agg(s.slug || ':' || s.coins || ':' || s.cadence || ':' || s.target || ':' || s.progress || ':' || s.claimed, ',' order by s.o) from public.task_status() with ordinality as s(slug, label, description, coins, cadence, target, progress, claimed, o) where s.slug like 'rlstest%'$q$,
        'rlstest_follow_two:40:once:2:0:false,rlstest_watch_two:6:daily:2:0:false,rlstest_watch_once:4:once:1:0:false,rlstest_follow_daily:8:daily:1:0:false'),
      ('task_status', 'F', 'with its words', $q$select label || ' | ' || description from public.task_status() where slug = 'rlstest_follow_two'$q$, 'Save 2 series | Add two series to My List.'),
      ('task_status', 'owner', 'exactly its eight columns', $q$select array_to_string(proargnames, ',') from pg_proc where oid = 'public.task_status()'::regprocedure$q$, 'slug,label,description,coins,cadence,target,progress,claimed'),
      ('task_status', 'service', 'no caller: no rows', $q$select count(*) from public.task_status()$q$, '0'),
      ('task_status', 'anon', 'the guest can''t call it', $q$select count(*) from public.task_status()$q$, 'error 42501'),

      ('claim_task', 'owner', 'Y''s key isn''t held yet', $q${HELD}{Y}, 0)$q$, '0'),
      ('claim_task', 'Y', 'a task not begun: 0 of 2', $q$select r ->> 'status' || ':' || (r ->> 'progress') || ':' || (r ->> 'target') from (select public.claim_task('rlstest_follow_two') as r) x$q$, 'not_done:0:2'),
      ('claim_task', 'owner', 'and it took Y''s lock', $q${HELD}{Y}, 0)$q$, '1'),
      ('claim_task', 'F', 'a task that is off: unavailable', $q$select public.claim_task('rlstest_off')::text$q$, '{"status": "unavailable"}'),
      ('claim_task', 'F', 'one that doesn''t exist', $q$select public.claim_task('rlstest_none')::text$q$, '{"status": "unavailable"}'),
      ('claim_task', 'F', 'none at all', $q$select public.claim_task(null)::text$q$, '{"status": "unavailable"}'),
      ('claim_task', 'service', 'no caller: unavailable', $q$select public.claim_task('rlstest_follow_two')::text$q$, '{"status": "unavailable"}'),
      ('claim_task', 'anon', 'the guest can''t call it', $q$select public.claim_task('rlstest_follow_two')$q$, 'error 42501'),

      ('follows', 'F', 'F saves P', $q$insert into public.follows (series_id) values ({P})$q$, 'rows=1'),
      ('follows', 'F', 'and X, a draft', $q$insert into public.follows (series_id) values ({X})$q$, 'rows=1'),
      ('claim_task', 'F', 'a draft series doesn''t count: 1 of 2', $q$select r ->> 'status' || ':' || (r ->> 'progress') || ':' || (r ->> 'target') from (select public.claim_task('rlstest_follow_two') as r) x$q$, 'not_done:1:2'),
      ('follows', 'F', 'F saves Q', $q$insert into public.follows (series_id) values ({Q})$q$, 'rows=1'),
      ('task_status', 'F', '2 of 2, not claimed', $q$select progress || ':' || claimed from public.task_status() where slug = 'rlstest_follow_two'$q$, '2:false'),
      ('claim_task', 'F', 'claimed: 40', $q$select public.claim_task('rlstest_follow_two')::text$q$, '{"coins": 40, "status": "claimed"}'),
      ('task_claims', 'owner', 'one claim, once, 40', $q$select string_agg(task_slug || ':' || period_key || ':' || coins || ':' || (created_at = now())::text, ',') from public.task_claims where user_id = {F}$q$, 'rlstest_follow_two:once:40:true'),
      ('coin_lots', 'owner', 'one earned lot of 40, for 30 days, by the viewer, the task and the period', $q$select string_agg(bucket || ':' || original_amount || ':' || remaining || ':' || (expires_at = now() + interval '30 days')::text || ':' || source || ':' || (source_ref = {F} || ':rlstest_follow_two:once')::text, ',') from public.coin_lots where user_id = {F}$q$, 'earned:40:40:true:task:true'),
      ('coin_transactions', 'owner', 'one credit of 40, balance 40, naming the lot, noted with the task', $q$select string_agg(t.kind || ':' || t.amount || ':' || t.balance_after || ':' || t.note || ':' || (t.lot_id = l.id)::text, ',') from public.coin_transactions t join public.coin_lots l on l.user_id = t.user_id where t.user_id = {F}$q$, 'credit:40:40:rlstest_follow_two:true'),
      ('coin_summary', 'F', 'which is F''s available balance', $q$select public.coin_summary() -> 'balance' ->> 'available'$q$, '40'),
      ('claim_task', 'F', 'again: already claimed', $q$select public.claim_task('rlstest_follow_two')::text$q$, '{"status": "already_claimed"}'),
      ('claim_task', 'owner', 'and nothing new: one claim, one lot, one transaction', $q$select (select count(*) from public.task_claims where user_id = {F}) || ':' || (select count(*) from public.coin_lots where user_id = {F}) || ':' || (select count(*) from public.coin_transactions where user_id = {F})$q$, '1:1:1'),
      ('task_status', 'F', 'the status says so', $q$select progress || ':' || claimed from public.task_status() where slug = 'rlstest_follow_two'$q$, '2:true'),

      ('watch_progress', 'F', 'F finishes P1 (free) and, through the API, P2 (locked)', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({P1}, {P}, 88, true), ({P2}, {P}, 88, true)$q$, 'rows=2'),
      ('watch_progress', 'F', 'and X1, a draft''s, and starts P3', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({X1}, {X}, 88, true), ({P3}, {P}, 30, false)$q$, 'rows=2'),
      ('can_watch_episode', 'F', 'P2 is locked for F, X1 unavailable', $q$select public.can_watch_episode({P2}) || ':' || public.can_watch_episode({X1})$q$, 'locked:unavailable'),
      ('claim_task', 'F', 'only P1 counts: an episode F can''t open doesn''t, nor one not finished', $q$select r ->> 'status' || ':' || (r ->> 'progress') || ':' || (r ->> 'target') from (select public.claim_task('rlstest_watch_two') as r) x$q$, 'not_done:1:2'),
      ('episode_unlocks', 'owner', 'F is given P2', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({F}, {P2}, {P}, 'gift')$q$, 'rows=1'),
      ('claim_task', 'F', 'P2 counts now; the task pays 6, whatever the 50 an admin typed', $q$select public.claim_task('rlstest_watch_two')::text$q$, '{"coins": 6, "status": "claimed"}'),
      ('task_claims', 'owner', 'a claim of 6 for today, by UTC''s date (F has no zone yet)', $q$select string_agg((period_key = to_char({UDATE}, 'YYYY-MM-DD'))::text || ':' || coins, ',') from public.task_claims where user_id = {F} and task_slug = 'rlstest_watch_two'$q$, 'true:6'),
      ('coin_lots', 'owner', 'and an earned lot of 6, by the viewer, the task and the date', $q$select string_agg(bucket || ':' || original_amount, ',') from public.coin_lots where user_id = {F} and source = 'task' and source_ref = {F} || ':rlstest_watch_two:' || to_char({UDATE}, 'YYYY-MM-DD')$q$, 'earned:6'),
      ('claim_task', 'F', 'again the same day: already claimed', $q$select public.claim_task('rlstest_watch_two') ->> 'status'$q$, 'already_claimed'),
      ('claim_task', 'F', 'a task below the cap pays its own coins', $q$select public.claim_task('rlstest_watch_once')::text$q$, '{"coins": 4, "status": "claimed"}'),
      ('coin_summary', 'F', 'F holds 40 + 6 + 4', $q$select public.coin_summary() -> 'balance' ->> 'available'$q$, '50'),
      ('episode_unlocks', 'owner', 'F is given P3', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({F}, {P3}, {P}, 'gift')$q$, 'rows=1'),
      ('watch_progress', 'F', 'and finishes it: a third', $q$update public.watch_progress set position_seconds = 88, completed = true where episode_id = {P3}$q$, 'rows=1'),
      ('task_status', 'F', 'the count stops at the target', $q$select progress || ':' || target from public.task_status() where slug = 'rlstest_watch_two'$q$, '2:2'),

      ('days', 'owner', 'a day passes: yesterday''s daily claim moves back', $q$select pg_temp.rlstest_days_pass({F}, 1)$q$, '1'),
      ('task_status', 'F', 'the daily task is open again, the once ones aren''t', $q$select string_agg(slug || ':' || claimed, ',' order by slug) from public.task_status() where slug in ('rlstest_follow_two', 'rlstest_watch_two', 'rlstest_watch_once')$q$, 'rlstest_follow_two:true,rlstest_watch_once:true,rlstest_watch_two:false'),
      ('claim_task', 'F', 'claimed again the next local day', $q$select public.claim_task('rlstest_watch_two')::text$q$, '{"coins": 6, "status": "claimed"}'),
      ('task_claims', 'owner', 'two claims, a day apart', $q$select string_agg((period_key::date - {UDATE})::text, ',' order by period_key) from public.task_claims where user_id = {F} and task_slug = 'rlstest_watch_two'$q$, '-1,0'),
      ('days', 'owner', 'another day passes', $q$select pg_temp.rlstest_days_pass({F}, 1)$q$, '2'),
      ('days', 'owner', 'and F''s progress was last written yesterday', $q$select pg_temp.rlstest_age_progress({F}, 1)$q$, '4'),
      ('watch_progress', 'owner', 'the progress clock is back', $q$select (prosrc like '%clock_timestamp()%')::text from pg_proc where oid = 'public.set_progress_clock()'::regprocedure$q$, 'true'),
      ('claim_task', 'F', 'episodes finished yesterday don''t count today', $q$select r ->> 'status' || ':' || (r ->> 'progress') || ':' || (r ->> 'target') from (select public.claim_task('rlstest_watch_two') as r) x$q$, 'not_done:0:2'),
      ('watch_progress', 'F', 'P1 finished again today', $q$update public.watch_progress set position_seconds = 89 where episode_id = {P1}$q$, 'rows=1'),
      ('task_status', 'F', 'counts again', $q$select progress from public.task_status() where slug = 'rlstest_watch_two'$q$, '1'),

      ('watch_progress', 'S', 'S, a subscriber, finishes P2', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({P2}, {P}, 88, true)$q$, 'rows=1'),
      ('task_status', 'S', 'which a plan opens, so it counts', $q$select progress from public.task_status() where slug = 'rlstest_watch_two'$q$, '1'),
      ('watch_progress', 'E', 'E, whose plan ended, finishes it too', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({P2}, {P}, 88, true)$q$, 'rows=1'),
      ('task_status', 'E', 'which doesn''t count', $q$select progress from public.task_status() where slug = 'rlstest_watch_two'$q$, '0'),

      ('coin_accounts', 'owner', 'J''s zone is Kiritimati', $q$insert into public.coin_accounts (user_id, reward_timezone) values ({J}, 'Pacific/Kiritimati')$q$, 'rows=1'),
      ('daily_reward_status', 'J', 'with no check-in yet, a new zone is accepted', $q$select (s ->> 'status') || ':' || (s ->> 'timezone') from (select public.daily_reward_status('Pacific/Pago_Pago') as s) x$q$, 'ok:Pacific/Pago_Pago'),
      ('follows', 'J', 'J saves P', $q$insert into public.follows (series_id) values ({P})$q$, 'rows=1'),
      ('claim_task', 'J', 'and claims the daily task', $q$select public.claim_task('rlstest_follow_daily')::text$q$, '{"coins": 8, "status": "claimed"}'),
      ('task_claims', 'owner', 'on Kiritimati''s date', $q$select (period_key = to_char({KDATE}, 'YYYY-MM-DD'))::text || ':' || coins from public.task_claims where user_id = {J}$q$, 'true:8'),
      ('claim_task', 'J', 'once that day', $q$select public.claim_task('rlstest_follow_daily') ->> 'status'$q$, 'already_claimed'),
      ('watch_progress', 'J', 'J finishes P1', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({P1}, {P}, 88, true)$q$, 'rows=1'),
      ('task_status', 'J', 'today, in Kiritimati', $q$select progress from public.task_status() where slug = 'rlstest_watch_two'$q$, '1'),
      ('days', 'owner', 'J''s progress was last written two days ago', $q$select pg_temp.rlstest_age_progress({J}, 2)$q$, '1'),
      ('task_status', 'J', 'a daily task counts today''s only, a once task all of them', $q$select string_agg(slug || ':' || progress, ',' order by slug) from public.task_status() where slug in ('rlstest_watch_two', 'rlstest_watch_once')$q$, 'rlstest_watch_once:1,rlstest_watch_two:0'),
      ('claim_task', 'J', 'so the once task is claimed', $q$select public.claim_task('rlstest_watch_once')::text$q$, '{"coins": 4, "status": "claimed"}'),

      ('app_config', 'owner', 'a ladder whose sum is below 14', $q$update public.app_config set daily_reward_ladder = '{1,1,1,1,1,1,1}' where id = 1$q$, 'rows=1'),
      ('watch_progress', 'I', 'I finishes P1', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, completed) values ({P1}, {P}, 88, true)$q$, 'rows=1'),
      ('claim_task', 'I', 'a watching task then pays 0', $q$select public.claim_task('rlstest_watch_once')::text$q$, '{"coins": 0, "status": "claimed"}'),
      ('task_claims', 'owner', 'a claim of 0, and no lot', $q$select (select coins from public.task_claims where user_id = {I}) || ':' || (select count(*) from public.coin_lots where user_id = {I} and source = 'task')$q$, '0:0'),
      ('app_config', 'owner', 'and back to the run''s', $q$update public.app_config set daily_reward_ladder = '{5,7,9,12,15,19,28}' where id = 1$q$, 'rows=1'),

      ('reward_tasks', 'admin', 'a claimed task can''t be deleted', $q$delete from public.reward_tasks where slug = 'rlstest_follow_two'$q$, 'error 23503'),
      ('reward_tasks', 'admin', 'or renamed', $q$update public.reward_tasks set slug = 'rlstest_renamed' where slug = 'rlstest_follow_two'$q$, 'error 23503'),
      ('reward_tasks', 'admin', 'it is turned off', $q$update public.reward_tasks set is_active = false where slug = 'rlstest_follow_daily'$q$, 'rows=1'),
      ('claim_task', 'F', 'and then is unavailable, even when done', $q$select public.claim_task('rlstest_follow_daily')::text$q$, '{"status": "unavailable"}'),
      ('task_status', 'F', 'and not listed', $q$select count(*) from public.task_status() where slug = 'rlstest_follow_daily'$q$, '0'),
      ('task_claims', 'owner', 'J''s claim of it stays', $q$select count(*) from public.task_claims where user_id = {J} and task_slug = 'rlstest_follow_daily'$q$, '1'),
      ('coin_lots', 'owner', 'no reward ever made a bought coin', $q$select count(*) from public.coin_lots where user_id like '{PREFIX}%' and bucket <> 'earned'$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 10. Free after a wait (the archived design's checks, on episodes)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episode_unlocks', 'owner', 'Z holds an unlock of every other source', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({Z}, {P2}, {P}, 'coins'), ({Z}, {P3}, {P}, 'rest_of_series'), ({Z}, {P4}, {P}, 'ad'), ({Z}, {P5}, {P}, 'gift'), ({Z}, {Q1}, {Q}, 'admin')$q$, 'rows=5'),
      ('wait_unlock_status', 'Z', 'none of them starts the wait, in either series', $q$select public.wait_unlock_status({P}) || ':' || public.wait_unlock_status({Q})$q$, '0:0'),
      ('episode_unlocks', 'owner', 'an unlock of any other word is refused', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({Z}, {P6}, {P}, 'stolen')$q$, 'error 23514'),
      ('episode_unlocks', 'owner', 'wait is accepted', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({Z}, {P6}, {P}, 'wait')$q$, 'rows=1'),
      ('wait_unlock_status', 'Z', 'and starts it, in that series only', $q$select public.wait_unlock_status({P}) || ':' || public.wait_unlock_status({Q})$q$, '86400:0'),
      ('episode_unlocks', 'owner', 'clears the probe rows', $q$delete from public.episode_unlocks where user_id = {Z}$q$, 'rows=6'),

      ('episode_unlocks', 'A', 'a viewer can''t write a wait unlock itself', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({A}, {P2}, {P}, 'wait')$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'or change one', $q$update public.episode_unlocks set source = 'wait'$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'or delete one', $q$delete from public.episode_unlocks$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'or truncate', $q$truncate public.episode_unlocks$q$, 'error 42501'),
      ('episode_unlocks', 'anon', 'the guest can''t read unlocks', $q$select count(*) from public.episode_unlocks$q$, 'error 42501'),

      ('wait_unlock_status', 'A', 'A has no wait before any claim', $q$select public.wait_unlock_status({P})$q$, '0'),
      ('unlock_quote', 'A', 'the quote''s wait: 0 seconds, "Watch free now"', $q$select (public.unlock_quote({P2}) -> 'wait')::text$q$, '{"hours": 24, "seconds_left": 0}'),
      ('claim_wait_unlock', 'owner', 'W''s key isn''t held yet', $q${HELD}{W}, 0)$q$, '0'),
      ('claim_wait_unlock', 'W', 'W claims a free episode: not locked', $q$select public.claim_wait_unlock({P1})::text$q$, '{"status": "not_locked"}'),
      ('claim_wait_unlock', 'owner', 'under W''s lock, the viewer''s one key', $q${HELD}{W}, 0)$q$, '1'),
      ('claim_wait_unlock', 'A', 'A claims P2: claimed, the next in 24 hours', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "claimed", "seconds_left": 86400}'),
      ('episode_unlocks', 'owner', 'exactly one wait row, for no coins, with P''s series_id', $q$select string_agg(source || ':' || coins_spent || ':' || (series_id = {P})::text || ':' || (episode_id = {P2})::text, ',') from public.episode_unlocks where user_id = {A}$q$, 'wait:0:true:true'),
      ('can_watch_episode', 'A', 'A may watch P2, and not P3', $q$select public.can_watch_episode({P2}) || ':' || public.can_watch_episode({P3})$q$, 'unlocked:locked'),
      ('episode_unlocks', 'A', 'and sees the row through its own policy', $q$select count(*) from public.episode_unlocks where episode_id = {P2}$q$, '1'),
      ('wait_unlock_status', 'A', 'exactly 24 hours to wait in that series', $q$select public.wait_unlock_status({P})$q$, '86400'),
      ('claim_wait_unlock', 'A', 'a second episode of the series: cooldown', $q$select public.claim_wait_unlock({P3})::text$q$, '{"status": "cooldown", "seconds_left": 86400}'),
      ('unlock_quote', 'A', 'the quote counts the same seconds', $q$select (public.unlock_quote({P3}) -> 'wait')::text$q$, '{"hours": 24, "seconds_left": 86400}'),
      ('episode_unlocks', 'owner', 'the cooldown wrote no row', $q$select count(*) from public.episode_unlocks where user_id = {A}$q$, '1'),
      ('unlock_episode', 'A', 'P2 is never charged now: already open', $q$select r ->> 'status' || ':' || (r ->> 'access') from (select public.unlock_episode({P2}, 20) as r) x$q$, 'already_open:unlocked'),
      ('claim_wait_unlock', 'A', 'an episode of another series is claimed', $q$select public.claim_wait_unlock({Q1}) ->> 'status'$q$, 'claimed'),
      ('wait_unlock_status', 'A', 'and that series has its own 24 hours', $q$select public.wait_unlock_status({Q})$q$, '86400'),
      ('claim_wait_unlock', 'A', 'the same episode again is not locked', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "not_locked"}'),
      ('wait_unlock_status', 'A', 'and spends nothing', $q$select public.wait_unlock_status({P})$q$, '86400'),
      ('episode_unlocks', 'owner', 'two rows so far, one per series', $q$select count(*) from public.episode_unlocks where user_id = {A}$q$, '2'),

      ('episode_unlocks', 'owner', 'A''s first claim is made 23 h 59 min 59.5 s old', $q$update public.episode_unlocks set created_at = created_at - interval '23 hours 59 minutes 59.5 seconds' where user_id = {A} and episode_id = {P2}$q$, 'rows=1'),
      ('wait_unlock_status', 'A', 'half a second left rounds up to 1', $q$select public.wait_unlock_status({P})$q$, '1'),
      ('claim_wait_unlock', 'A', 'and a claim then is a cooldown of 1 second', $q$select public.claim_wait_unlock({P3})::text$q$, '{"status": "cooldown", "seconds_left": 1}'),
      ('unlock_quote', 'A', 'as the quote says', $q$select (public.unlock_quote({P3}) -> 'wait')::text$q$, '{"hours": 24, "seconds_left": 1}'),
      ('episode_unlocks', 'owner', 'and the last half second: exactly 24 hours', $q$update public.episode_unlocks set created_at = created_at - interval '0.5 seconds' where user_id = {A} and episode_id = {P2}$q$, 'rows=1'),
      ('wait_unlock_status', 'A', 'is over', $q$select public.wait_unlock_status({P})$q$, '0'),
      ('unlock_quote', 'A', '"Watch free now"', $q$select (public.unlock_quote({P3}) -> 'wait')::text$q$, '{"hours": 24, "seconds_left": 0}'),
      ('claim_wait_unlock', 'A', 'and the next episode is claimed', $q$select public.claim_wait_unlock({P3}) ->> 'status'$q$, 'claimed'),
      ('wait_unlock_status', 'A', 'the newest claim governs', $q$select public.wait_unlock_status({P})$q$, '86400'),
      ('episode_unlocks', 'A', 'A sees only its own three', $q$select count(*) from public.episode_unlocks$q$, '3'),
      ('episode_unlocks', 'owner', 'fingerprints A''s rows', $q$select count(*) from (select set_config('rlstest.rewards_a', md5(string_agg(episode_id::text || created_at::text || source, ',' order by episode_id)), true) from public.episode_unlocks where user_id = {A}) s$q$, '1'),

      ('claim_wait_unlock', 'B', 'B: a free episode is not locked', $q$select public.claim_wait_unlock({P1})::text$q$, '{"status": "not_locked"}'),
      ('wait_unlock_status', 'B', 'and spends no wait', $q$select public.wait_unlock_status({P})$q$, '0'),
      ('claim_wait_unlock', 'B', 'so a locked one is claimed', $q$select public.claim_wait_unlock({P2}) ->> 'status'$q$, 'claimed'),
      ('episode_unlocks', 'B', 'B sees only its own', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.episode_unlocks$q$, 'user_rlstestRewardsB:1'),
      ('episode_unlocks', 'A', 'and A none of B''s', $q$select count(*) from public.episode_unlocks where user_id = {B}$q$, '0'),

      ('admin_adjust_coins', 'admin', 'U is given 40 earned coins', $q$select public.admin_adjust_coins({U}, 40, 'earned', 'rlstest') ->> 'status'$q$, 'adjusted'),
      ('unlock_episode', 'U', 'and unlocks P2 for 20', $q$select public.unlock_episode({P2}, 20) ->> 'status'$q$, 'unlocked'),
      ('claim_wait_unlock', 'U', 'an episode opened with coins is not locked', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "not_locked"}'),
      ('wait_unlock_status', 'U', 'a coin unlock never starts the wait', $q$select public.wait_unlock_status({P})$q$, '0'),
      ('claim_wait_unlock', 'U', 'so U claims another', $q$select public.claim_wait_unlock({P3}) ->> 'status'$q$, 'claimed'),
      ('unlock_episode', 'U', 'and unlocks P4 for coins meanwhile', $q$select public.unlock_episode({P4}, 20) ->> 'status'$q$, 'unlocked'),
      ('wait_unlock_status', 'U', 'which doesn''t stop the wait', $q$select public.wait_unlock_status({P})$q$, '86400'),

      ('claim_wait_unlock', 'S', 'a subscriber is subscribed, and spends nothing', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "subscribed"}'),
      ('episode_unlocks', 'owner', 'no row for the subscriber', $q$select count(*) from public.episode_unlocks where user_id = {S}$q$, '0'),
      ('wait_unlock_status', 'S', 'who has no wait', $q$select public.wait_unlock_status({P})$q$, '0'),
      ('unlock_quote', 'S', 'and no quote', $q$select public.unlock_quote({P2})::text$q$, '{"status": "member"}'),
      ('claim_wait_unlock', 'E', 'a viewer whose plan ended claims', $q$select public.claim_wait_unlock({P2}) ->> 'status'$q$, 'claimed'),
      ('claim_wait_unlock', 'admin', 'an admin is a viewer here', $q$select public.claim_wait_unlock({P2}) ->> 'status'$q$, 'claimed'),

      ('claim_wait_unlock', 'A', 'an episode that doesn''t exist is unavailable', $q$select public.claim_wait_unlock({NOPE})::text$q$, '{"status": "unavailable"}'),
      ('claim_wait_unlock', 'A', 'none at all', $q$select public.claim_wait_unlock(null)::text$q$, '{"status": "unavailable"}'),
      ('claim_wait_unlock', 'A', 'a scheduled one', $q$select public.claim_wait_unlock({P7})::text$q$, '{"status": "unavailable"}'),
      ('claim_wait_unlock', 'A', 'one without a ready video', $q$select public.claim_wait_unlock({P8})::text$q$, '{"status": "unavailable"}'),
      ('claim_wait_unlock', 'A', 'a draft series''', $q$select public.claim_wait_unlock({X1})::text$q$, '{"status": "unavailable"}'),
      ('wait_unlock_status', 'A', 'a series that doesn''t exist has no wait', $q$select public.wait_unlock_status({NOPE}) || ':' || public.wait_unlock_status(null)$q$, '0:0'),
      ('claim_wait_unlock', 'service', 'no caller: unavailable', $q$select public.claim_wait_unlock({P4})::text$q$, '{"status": "unavailable"}'),
      ('wait_unlock_status', 'service', 'no caller: null', $q$select public.wait_unlock_status({P})$q$, 'null'),
      ('claim_wait_unlock', 'anon', 'the guest can''t call it', $q$select public.claim_wait_unlock({P4})$q$, 'error 42501'),
      ('wait_unlock_status', 'anon', 'or this', $q$select public.wait_unlock_status({P})$q$, 'error 42501'),

      ('app_config', 'owner', 'the wait is turned off', $q$update public.app_config set wait_unlock_enabled = false where id = 1$q$, 'rows=1'),
      ('claim_wait_unlock', 'H', 'a claim is disabled', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "disabled"}'),
      ('wait_unlock_status', 'A', 'the status is null, with a wait running', $q$select public.wait_unlock_status({P})$q$, 'null'),
      ('unlock_quote', 'A', 'and the quote''s wait is null', $q$select q ->> 'status' || ':' || jsonb_typeof(q -> 'wait') from (select public.unlock_quote({P4}) as q) x$q$, 'locked:null'),
      ('claim_wait_unlock', 'service', 'no caller is still unavailable', $q$select public.claim_wait_unlock({P4})::text$q$, '{"status": "unavailable"}'),
      ('episode_unlocks', 'owner', 'nothing was written', $q$select count(*) from public.episode_unlocks where user_id = {H}$q$, '0'),
      ('app_config', 'owner', 'on again, every 2 hours', $q$update public.app_config set wait_unlock_enabled = true, wait_unlock_hours = 2 where id = 1$q$, 'rows=1'),
      ('claim_wait_unlock', 'C', 'C claims: the next in 2 hours', $q$select public.claim_wait_unlock({P2})::text$q$, '{"status": "claimed", "seconds_left": 7200}'),
      ('unlock_quote', 'C', 'as the quote says, with the wait''s length', $q$select (public.unlock_quote({P3}) -> 'wait')::text$q$, '{"hours": 2, "seconds_left": 7200}'),
      ('app_config', 'owner', 'every 24 hours', $q$update public.app_config set wait_unlock_hours = 24 where id = 1$q$, 'rows=1'),
      ('wait_unlock_status', 'C', 'reaches the wait already running', $q$select public.wait_unlock_status({P})$q$, '86400'),
      ('unlock_quote', 'A', 'the quote''s keys are D05''s', $q$select string_agg(k, ',' order by k) from (select public.unlock_quote({P4}) as q) x, jsonb_object_keys(x.q) k$q$, 'auto_unlock,balance,episode_id,episode_number,first_top_up_eligible,packs,price,rest,series_id,status,wait'),

      ('episode_unlocks', 'owner', 'through all of it A''s rows are exactly as they were', $q$select (md5(string_agg(episode_id::text || created_at::text || source, ',' order by episode_id)) = current_setting('rlstest.rewards_a'))::text from public.episode_unlocks where user_id = {A}$q$, 'true'),
      ('episode_unlocks', 'A', 'and A still sees three', $q$select count(*) from public.episode_unlocks$q$, '3')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 11. Who reads and writes the claims
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('daily_checkins', 'D', 'a viewer reads only its own check-ins', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.daily_checkins$q$, 'user_rlstestRewardsD:8'),
      ('task_claims', 'F', 'and only its own claims', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.task_claims$q$, 'user_rlstestRewardsF:4'),
      ('daily_checkins', 'V', 'V, who has none, reads none', $q$select (select count(*) from public.daily_checkins) || ':' || (select count(*) from public.task_claims)$q$, '0:0'),
      ('daily_checkins', 'D', 'can''t write a check-in', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ({D}, '2000-01-01', 7, 1000)$q$, 'error 42501'),
      ('daily_checkins', 'D', 'can''t change one', $q$update public.daily_checkins set coins = 1000$q$, 'error 42501'),
      ('daily_checkins', 'D', 'can''t delete one', $q$delete from public.daily_checkins$q$, 'error 42501'),
      ('daily_checkins', 'D', 'can''t truncate', $q$truncate public.daily_checkins$q$, 'error 42501'),
      ('task_claims', 'F', 'can''t write a claim', $q$insert into public.task_claims (user_id, task_slug, period_key, coins) values ({F}, 'rlstest_follow_two', '2000-01-01', 1000)$q$, 'error 42501'),
      ('task_claims', 'F', 'can''t change one', $q$update public.task_claims set coins = 1000$q$, 'error 42501'),
      ('task_claims', 'F', 'can''t delete one', $q$delete from public.task_claims$q$, 'error 42501'),
      ('task_claims', 'F', 'can''t truncate', $q$truncate public.task_claims$q$, 'error 42501'),
      ('coin_accounts', 'T', 'nor set its own timezone', $q$update public.coin_accounts set reward_timezone = 'Pacific/Kiritimati'$q$, 'error 42501'),
      ('daily_checkins', 'anon', 'the guest is refused daily_checkins', $q$select count(*) from public.daily_checkins$q$, 'error 42501'),
      ('task_claims', 'anon', 'and task_claims', $q$select count(*) from public.task_claims$q$, 'error 42501'),
      ('rewards', 'admin', 'the admin reads no viewer''s check-in or claim', $q$select (select count(*) from public.daily_checkins) || ':' || (select count(*) from public.task_claims)$q$, '0:0'),
      ('daily_checkins', 'admin', 'and can''t change one', $q$update public.daily_checkins set coins = 0 where user_id = {D}$q$, 'error 42501'),
      ('rewards', 'service', 'service_role reads both (D08''s account deletion)', $q$select (select count(*) from public.daily_checkins where user_id = {D}) || ':' || (select count(*) from public.task_claims where user_id = {F})$q$, '8:4'),
      ('rewards', 'service', 'and deletes a viewer''s', $q$delete from public.daily_checkins where user_id = {G}$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 12. The functions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'all six are security definer with an empty search_path', $q$select count(*) from pg_proc where oid in ({CLAIMS}, {READERS}) and prosecdef and proconfig @> array['search_path=""']$q$, '6'),
      ('functions', 'owner', 'the readers are stable; the claims volatile', $q$select string_agg(proname::text || ':' || provolatile::text, ',' order by proname::text collate "C") from pg_proc where oid in ({CLAIMS}, {READERS})$q$,
        'claim_daily_reward:v,claim_task:v,claim_wait_unlock:v,daily_reward_status:s,task_status:s,wait_unlock_status:s'),
      ('functions', 'owner', 'anon and PUBLIC execute none of them', $q$select count(*) from pg_proc pr, (values ('anon'), ('public')) as r(role_name) where pr.oid in ({CLAIMS}, {READERS}) and has_function_privilege(r.role_name, pr.oid, 'execute')$q$, '0'),
      ('functions', 'owner', 'PUBLIC holds no grant on them', $q$select count(*) from pg_proc pr, aclexplode(pr.proacl) a where pr.oid in ({CLAIMS}, {READERS}) and a.grantee = 0$q$, '0'),
      ('functions', 'owner', 'authenticated executes all six', $q$select count(*) from pg_proc where oid in ({CLAIMS}, {READERS}) and has_function_privilege('authenticated', oid, 'execute')$q$, '6'),
      ('functions', 'owner', 'the three claims take the viewer''s lock', $q$select count(*) from pg_proc where oid in ({CLAIMS}) and prosrc like '%pg_advisory_xact_lock(hashtextextended(''viewer:'' ||%'$q$, '3'),
      ('functions', 'owner', 'the three readers take none', $q$select count(*) from pg_proc where oid in ({READERS}) and prosrc like '%advisory%'$q$, '0'),
      ('functions', 'owner', 'none of them mentions push tokens', $q$select count(*) from pg_proc where oid in ({CLAIMS}, {READERS}, 'public.unlock_quote(uuid)'::regprocedure) and prosrc ilike '%push_token%'$q$, '0'),
      ('functions', 'owner', 'credit_coins() is still executed by nobody', $q$select count(*) from (values ('anon'), ('authenticated'), ('service_role'), ('public')) as r(role_name) where has_function_privilege(r.role_name, 'public.credit_coins(text,text,integer,text,text,timestamptz)', 'execute')$q$, '0'),
      ('functions', 'F', 'a viewer can''t call it', $q$select public.credit_coins({F}, 'earned', 1000, 'task', 'rlstest-direct', now() + interval '1 day')$q$, 'error 42501'),
      ('functions', 'service', 'nor can service_role', $q$select public.credit_coins({F}, 'earned', 1000, 'task', 'rlstest-direct', now() + interval '1 day')$q$, 'error 42501'),
      ('functions', 'owner', 'unlock_quote() keeps its signature, volatility and grants', $q$select pg_get_function_identity_arguments(oid) || ':' || provolatile::text || ':' || prosecdef::text || ':' || (proconfig @> array['search_path=""'])::text || ':' || has_function_privilege('anon', oid, 'execute')::text || ':' || has_function_privilege('authenticated', oid, 'execute')::text || ':' || has_function_privilege('service_role', oid, 'execute')::text from pg_proc where oid = 'public.unlock_quote(uuid)'::regprocedure$q$, 'p_episode_id uuid:s:true:true:false:true:true'),
      ('functions', 'owner', 'and its marker is gone', $q$select (prosrc not like '%TODO(wait)%')::text from pg_proc where oid = 'public.unlock_quote(uuid)'::regprocedure$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- Run every check in order
    -- -----------------------------------------------------------------------
    for t in
      select c.value ->> 'tbl' as tbl,
             c.value ->> 'caller' as caller,
             c.value ->> 'check_name' as check_name,
             c.value ->> 'sql' as sql,
             c.value ->> 'expected' as expected
      from jsonb_array_elements(checks) with ordinality as c(value, ord)
      order by c.ord
    loop
      stmt := t.sql;
      for sub_key, sub_value in select * from jsonb_each_text(subs) loop
        stmt := replace(stmt, sub_key, sub_value);
      end loop;

      perform set_config('request.jwt.claims', case t.caller
        when 'admin' then json_build_object('sub', prefix || 'Admin', 'role', 'authenticated', 'metadata', json_build_object('role', 'admin'))::text
        when 'service' then '{"role":"service_role"}'
        when 'owner' then '{}'
        when 'anon' then '{"role":"anon"}'
        else json_build_object('sub', prefix || t.caller, 'role', 'authenticated')::text
      end, true);
      if t.caller = 'anon' then
        set local role anon;
      elsif t.caller = 'service' then
        set local role service_role;
      elsif t.caller = 'owner' then
        set local role postgres;
      else
        set local role authenticated;
      end if;

      begin
        if stmt ~* '^\s*select' then
          execute stmt into actual;
          actual := coalesce(actual, 'null');
        else
          execute stmt;
          get diagnostics n = row_count;
          actual := 'rows=' || n;
        end if;
      exception when others then
        actual := 'error ' || sqlstate;
      end;

      set local role postgres;

      i := i + 1;
      results := results || jsonb_build_object(
        'n', i, 'tbl', t.tbl, 'caller', t.caller, 'check_name', t.check_name,
        'expected', t.expected, 'actual', actual, 'pass', actual = t.expected);
    end loop;

    raise exception using errcode = 'P0001', message = 'roll back all test data';
  exception when sqlstate 'P0001' then
    null; -- every seeded row is gone; the results live on in `results`
  end;

  insert into drama_rewards_results
    select * from jsonb_to_recordset(results)
      as x(n int, tbl text, caller text, check_name text, expected text, actual text, pass boolean);
end
$test$;

select
  n,
  tbl,
  caller,
  check_name,
  expected,
  actual,
  case when pass then 'PASS' else 'FAIL' end as result
from drama_rewards_results
order by n;
