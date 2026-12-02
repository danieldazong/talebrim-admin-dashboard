-- Verification for the micro-drama statistics and new-episode alerts
-- (migration 20261202172153 and the schedule after it; the mobile app's prompt
-- D07; architecture § 9.6, § 10.6): series_stats and compute_series_stats(),
-- episode_alerts and series_alerts, the alert job's three steps, and the two
-- cron jobs. The Edge Function itself is proven over HTTP, not here.
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_stats_and_alerts.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds or writes is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, tags, follows,
-- phones, progress, alerts, statistics (the hourly function is called for
-- real), and the broadcast messages. Only the pass/fail report survives, in a
-- temp table that disappears with the session.
--
-- REAL ROWS MAY EXIST (it runs for years): every check counts only its own
-- ids, never a table's total, a returned total, "nothing unsent" or a rank_24h
-- by number. Its own series' ranks are compared with each other; the rank
-- within a tag is exact, because the tags are its own.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. A one-letter caller is
-- the viewer user_rlstestAlerts<letter>, an id no real account can have:
--   anon      the guest: no token
--   A         follows P, with two phones; B follows Q, with one; S, a
--             subscriber, follows nothing, with one
--   admin     metadata.role = admin
--   service   service_role: the Edge Function and the hourly job's API twin
--   owner     the migration owner: seeds, ages rows, inspects
-- V1 to V6 are viewers who only have progress, or follow.
--
-- What it seeds, every slug, title and vendor id starting "rlstest":
--   tags one and two, and off (turned off);
--   series P and Q, in tag one; R, in tag two; U, whose first tag is off and
--     whose second is two; N, with no tag; M, in tag one, that nobody watched;
--     X, a draft in tag one; L, a draft with 101 ready episodes;
--   P's episodes: 1 and 2 live; 3 scheduled for tomorrow; 4, its video still
--     processing. One live episode in each of Q, R, U and N. X's on a ready
--     video.
--
-- THE CLOCK: everything runs in ONE transaction, where now() stands still.
-- watch_progress keeps its own clock on every write, for every role, so the
-- progress rows are seeded with set_progress_clock() standing still (replaced
-- inside this rollback, where no other session sees it) and then put back.
--
-- THE BROADCAST: the seeds' own catalogue writes send too (D03's triggers), so
-- each check marks the messages so far and counts only the new ones. They need
-- today's partition of realtime.messages, which exists only once a client
-- connected near today: without it a check says "none live" and passes.
--
-- A missing precondition (the migration) raises VF001 and the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement that
-- runs, or "error NNNNN" for one that must be refused: 42501 (insufficient
-- privilege, or a row level security violation), 23503 (foreign key), 23514
-- (check).

create temp table drama_stats_and_alerts_results (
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
  prefix constant text := 'user_rlstestAlerts';
  viewers constant text[] := array['A','B','S','V1','V2','V3','V4','V5','V6'];
  series_p uuid := gen_random_uuid();
  series_q uuid := gen_random_uuid();
  -- R and U tie on everything but their id, so R's is the smaller.
  series_r uuid := gen_random_uuid();
  series_u uuid := gen_random_uuid();
  series_n uuid := gen_random_uuid();
  series_m uuid := gen_random_uuid();
  series_x uuid := gen_random_uuid();
  series_l uuid := gen_random_uuid();
  v_swap uuid;
  tag_one uuid := gen_random_uuid();
  tag_two uuid := gen_random_uuid();
  tag_off uuid := gen_random_uuid();
  v_video uuid;
  v_episode uuid;
  v_letter text;
  v_clock text;
  live boolean;
  -- The four functions, as regprocedure text; the three tables, as regclass
  -- text.
  fns constant text := $f$'public.compute_series_stats()'::regprocedure, 'public.notify_find_new_episodes()'::regprocedure, 'public.notify_due_series()'::regprocedure, 'public.notify_mark_episodes_sent(uuid,uuid[],boolean)'::regprocedure$f$;
  tbls constant text := $f$'public.series_stats'::regclass, 'public.episode_alerts'::regclass, 'public.series_alerts'::regclass$f$;
  -- Records which drama_catalog messages exist, so the next check counts only
  -- the ones sent after it.
  mark_sql constant text := $q$select set_config('rlstest.seen', coalesce((select string_agg(m.id::text, ',') from realtime.messages m where m.topic = 'drama_catalog'), ''), true) is not null$q$;
  -- The messages sent since the mark that name any of %1$s: how many, and
  -- whether every one is a catalog_changed broadcast on the private topic that
  -- also satisfies %2$s.
  sent_tpl constant text := $q$select count(*) || ':' || coalesce(bool_and(m.event = 'catalog_changed' and m.private and m.extension = 'broadcast' and (%2$s))::text, 'none') from realtime.messages m where m.topic = 'drama_catalog' and not (m.id::text = any (string_to_array(current_setting('rlstest.seen'), ','))) and (m.payload -> 'series_ids') ?| %1$s$q$;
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

    if to_regclass('public.series_stats') is null
      or to_regclass('public.episode_alerts') is null
      or to_regclass('public.series_alerts') is null
      or to_regprocedure('public.compute_series_stats()') is null
      or to_regprocedure('public.notify_find_new_episodes()') is null
      or to_regprocedure('public.notify_due_series()') is null
      or to_regprocedure('public.notify_mark_episodes_sent(uuid,uuid[],boolean)') is null then
      raise exception using errcode = 'VF001', message = 'the statistics and alerts migration (20261202172153) is not applied';
    end if;

    if series_r > series_u then
      v_swap := series_r;
      series_r := series_u;
      series_u := v_swap;
    end if;

    -- realtime.messages' rows are dated by the UTC wall clock (inserted_at),
    -- and a day's partition exists only once a client connected near that day.
    live := to_regclass(format('realtime.messages_%s', to_char(timezone('utc', clock_timestamp()), 'YYYY_MM_DD'))) is not null;

    subs := jsonb_build_object(
      '{P}', quote_literal(series_p::text),
      '{Q}', quote_literal(series_q::text),
      '{R}', quote_literal(series_r::text),
      '{U}', quote_literal(series_u::text),
      '{N}', quote_literal(series_n::text),
      '{M}', quote_literal(series_m::text),
      '{X}', quote_literal(series_x::text),
      '{L}', quote_literal(series_l::text),
      '{OWN}', format('%L, %L, %L, %L, %L, %L, %L, %L', series_p, series_q, series_r, series_u, series_n, series_m, series_x, series_l),
      '{ADMIN}', quote_literal(prefix || 'Admin'),
      '{FNS}', fns,
      '{TBLS}', tbls,
      '{PHONE_A1}', quote_literal('ExponentPushToken[rlstest-alerts-a1]'),
      '{PHONE_A2}', quote_literal('ExponentPushToken[rlstest-alerts-a2]'),
      '{PHONE_B}', quote_literal('ExponentPushToken[rlstest-alerts-b]'),
      '{PHONE_S}', quote_literal('ExponentPushToken[rlstest-alerts-s]')
    );

    foreach v_letter in array viewers loop
      subs := subs || jsonb_build_object('{' || v_letter || '}', quote_literal(prefix || v_letter));
    end loop;

    -- Seeded as the owner, which RLS does not restrict.
    insert into public.tags (id, slug, label, kind, sort, is_active) values
      (tag_one, 'rlstest_alerts_one', 'rlstest one', 'genre', 0, true),
      (tag_two, 'rlstest_alerts_two', 'rlstest two', 'genre', 0, true),
      (tag_off, 'rlstest_alerts_off', 'rlstest off', 'genre', 0, false);

    -- P is the oldest; R and U are newer than Q, and tie with each other.
    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count, published_at) values
      (series_p, 'rlstest-alerts-p', 'rlstest P', 'published', 20, 1, now() - interval '9 days'),
      (series_q, 'rlstest-alerts-q', 'rlstest Q', 'published', 20, 1, now() - interval '8 days'),
      (series_r, 'rlstest-alerts-r', 'rlstest R', 'published', 20, 1, now() - interval '7 days'),
      (series_u, 'rlstest-alerts-u', 'rlstest U', 'published', 20, 1, now() - interval '7 days'),
      (series_n, 'rlstest-alerts-n', 'rlstest N', 'published', 20, 1, now() - interval '6 days'),
      (series_m, 'rlstest-alerts-m', 'rlstest M', 'published', 20, 1, now() - interval '5 days'),
      (series_x, 'rlstest-alerts-x', 'rlstest X', 'draft', 20, 1, null),
      (series_l, 'rlstest-alerts-l', 'rlstest L', 'draft', 20, 1, null);

    insert into public.series_tags (series_id, tag_id, position) values
      (series_p, tag_one, 0),
      (series_q, tag_one, 0),
      (series_r, tag_two, 0),
      (series_u, tag_off, 0),
      (series_u, tag_two, 1),
      (series_m, tag_one, 0),
      (series_x, tag_one, 0);

    for t in
      select * from (values
        ('P1', series_p, 1, 'Opening', interval '-2 hours', 'ready'),
        ('P2', series_p, 2, null, interval '-1 hour', 'ready'),
        ('P3', series_p, 3, null, interval '1 day', 'ready'),
        ('P4', series_p, 4, null, interval '-1 hour', 'processing'),
        ('Q1', series_q, 1, null, interval '-1 hour', 'ready'),
        ('R1', series_r, 1, null, interval '-1 hour', 'ready'),
        ('U1', series_u, 1, null, interval '-1 hour', 'ready'),
        ('N1', series_n, 1, null, interval '-1 hour', 'ready'),
        ('X1', series_x, 1, null, interval '-1 hour', 'ready')
      ) as v(key, series_id, number, title, publish_in, video_status)
    loop
      insert into public.video_assets (provider, provider_asset_id, status, duration_seconds)
      values (
        'cloudflare_stream', 'rlstest-alerts-' || lower(t.key), t.video_status,
        case when t.video_status = 'ready' then 90 end
      )
      returning id into v_video;

      insert into public.episodes (series_id, number, title, access, publish_at, video_asset_id)
      values (t.series_id, t.number, t.title, 'free', now() + t.publish_in, v_video)
      returning id into v_episode;

      subs := subs || jsonb_build_object('{' || t.key || '}', quote_literal(v_episode::text));
    end loop;

    -- L: 101 live episodes the day it is published.
    insert into public.video_assets (provider, provider_asset_id, status, duration_seconds)
    select 'cloudflare_stream', 'rlstest-alerts-l' || g, 'ready', 90
    from generate_series(1, 101) g;

    insert into public.episodes (series_id, number, access, publish_at, video_asset_id)
    select series_l, g, 'free', now() - interval '1 hour', va.id
    from generate_series(1, 101) g
    join public.video_assets va on va.provider_asset_id = 'rlstest-alerts-l' || g;

    insert into public.follows (user_id, series_id) values
      (prefix || 'A', series_p),
      (prefix || 'V6', series_p),
      (prefix || 'B', series_q),
      (prefix || 'V6', series_r),
      (prefix || 'V6', series_u);

    insert into public.push_tokens (user_id, token, platform) values
      (prefix || 'A', 'ExponentPushToken[rlstest-alerts-a1]', 'ios'),
      (prefix || 'A', 'ExponentPushToken[rlstest-alerts-a2]', 'android'),
      (prefix || 'B', 'ExponentPushToken[rlstest-alerts-b]', 'ios'),
      (prefix || 'S', 'ExponentPushToken[rlstest-alerts-s]', 'ios');

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment) values
      (prefix || 'S', 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox');

    -- Progress, with the clock standing still.
    v_clock := pg_get_functiondef('public.set_progress_clock()'::regprocedure);
    execute 'create or replace function public.set_progress_clock() returns trigger language plpgsql set search_path = '''' as ''begin return new; end''';

    for t in
      select * from (values
        -- viewer, episode, series, finished, started ago, last written ago
        ('V1', 'P1', series_p, true, interval '1 hour', interval '1 hour'),
        ('V1', 'P2', series_p, true, interval '2 hours', interval '1 hour'),
        ('V2', 'P1', series_p, false, interval '23 hours 59 minutes 59 seconds', interval '1 hour'),
        ('V3', 'P1', series_p, true, interval '24 hours', interval '7 days'),
        ('V4', 'P1', series_p, true, interval '7 days', interval '6 days 23 hours 59 minutes 59 seconds'),
        ('V5', 'P1', series_p, false, interval '6 days 23 hours 59 minutes 59 seconds', interval '1 hour'),
        ('V1', 'Q1', series_q, false, interval '1 hour', interval '1 hour'),
        ('V2', 'Q1', series_q, false, interval '1 hour', interval '1 hour'),
        ('V1', 'R1', series_r, false, interval '1 hour', interval '1 hour'),
        ('V2', 'R1', series_r, false, interval '1 hour', interval '1 hour'),
        ('V1', 'U1', series_u, false, interval '1 hour', interval '1 hour'),
        ('V2', 'U1', series_u, false, interval '1 hour', interval '1 hour'),
        ('V1', 'N1', series_n, false, interval '1 hour', interval '1 hour'),
        ('V1', 'X1', series_x, true, interval '1 hour', interval '1 hour')
      ) as v(viewer, episode, series_id, finished, started_ago, written_ago)
    loop
      execute format(
        'insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, completed, created_at, updated_at) values (%L, %s, %L, 10, %L, now() - %L::interval, now() - %L::interval)',
        prefix || t.viewer, subs ->> ('{' || t.episode || '}'), t.series_id, t.finished, t.started_ago, t.written_ago
      );
    end loop;

    execute v_clock;

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'the live episodes: P''s 1 and 2, and one each in Q, R, U and N', $q$select string_agg(s.slug || ':' || ec.number, ',' order by s.slug, ec.number) from public.episodes_catalog ec join public.series_catalog s on s.id = ec.series_id where ec.series_id in ({OWN})$q$, 'rlstest-alerts-n:1,rlstest-alerts-p:1,rlstest-alerts-p:2,rlstest-alerts-q:1,rlstest-alerts-r:1,rlstest-alerts-u:1'),
      ('series_catalog', 'anon', 'U''s main tag is two: its first is off', $q$select tags -> 0 ->> 'slug' from public.series_catalog where id = {U}$q$, 'rlstest_alerts_two'),
      ('watch_progress', 'owner', 'the seeded times are kept, and the progress clock is back', $q$select (select count(*) from public.watch_progress where user_id = {V3} and created_at = now() - interval '24 hours') || ':' || (select (prosrc like '%clock_timestamp()%')::text from pg_proc where oid = 'public.set_progress_clock()'::regprocedure)$q$, '1:true'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The three tables: grants, policies, keys, indexes, checks
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all three', $q$select count(*) from pg_class where oid in ({TBLS}) and relrowsecurity$q$, '3'),
      ('tables', 'owner', 'anon and authenticated hold select on series_stats, and nothing else on any', $q$select string_agg(table_name::text || ':' || grantee::text || ':' || privilege_type::text, ',' order by table_name::text collate "C", grantee::text collate "C", privilege_type::text collate "C") from information_schema.role_table_grants where table_schema = 'public' and table_name in ('series_stats', 'episode_alerts', 'series_alerts') and grantee in ('anon', 'authenticated')$q$,
        'series_stats:anon:SELECT,series_stats:authenticated:SELECT'),
      ('tables', 'owner', 'PUBLIC holds nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ({TBLS}) and a.grantee = 0$q$, '0'),
      ('tables', 'owner', 'service_role keeps select, insert, update and delete on all three', $q$select count(*) from pg_class c where c.oid in ({TBLS}) and has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete')$q$, '3'),
      ('policies', 'owner', 'one policy, on series_stats, for guests and viewers', $q$select string_agg(tablename::text || '.' || policyname::text || ':' || cmd || ':' || array_to_string(roles, '+'), ',' order by tablename::text collate "C", policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename in ('series_stats', 'episode_alerts', 'series_alerts')$q$,
        'series_stats.series_stats_select:SELECT:anon+authenticated'),
      ('policies', 'owner', 'which asks series_catalog', $q$select (qual like '%series_catalog%')::text from pg_policies where schemaname = 'public' and tablename = 'series_stats'$q$, 'true'),
      ('keys', 'owner', 'each foreign key, its target, and what deleting or updating the target does', $q$select string_agg(cl.relname::text || '.' || co.conname::text || ':' || fr.relname::text || ':' || co.confdeltype::text || co.confupdtype::text, ',' order by cl.relname::text collate "C", co.conname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_class fr on fr.oid = co.confrelid where co.contype = 'f' and co.conrelid in ({TBLS})$q$,
        'episode_alerts.episode_alerts_episode_id_series_id_fkey:episodes:cc,series_alerts.series_alerts_series_id_fkey:series:ca,series_stats.series_stats_series_id_fkey:series:ca'),
      ('keys', 'owner', 'the alerts'' pair key is (episode_id, series_id) against episodes (id, series_id)', $q$select (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum) || '>' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.confkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.confrelid and a.attnum = k.attnum) from pg_constraint co where co.conname = 'episode_alerts_episode_id_series_id_fkey'$q$,
        'episode_id+series_id>id+series_id'),
      ('keys', 'owner', 'the primary keys', $q$select string_agg(cl.relname::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum), ',' order by cl.relname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid where co.contype = 'p' and co.conrelid in ({TBLS})$q$,
        'episode_alerts:episode_id,series_alerts:series_id,series_stats:series_id'),
      ('indexes', 'owner', 'the three tables'' indexes', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename in ('series_stats', 'episode_alerts', 'series_alerts')$q$,
        'episode_alerts_pkey,episode_alerts_series_id_idx,series_alerts_pkey,series_stats_pkey'),
      ('columns', 'owner', 'series_stats holds exactly § 9.6''s columns: aggregates, never a viewer''s id', $q$select string_agg(column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || coalesce(column_default, '-'), ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'series_stats'$q$,
        'series_id:uuid:NO:-,viewers_24h:integer:NO:0,viewers_7d:integer:NO:0,completions_7d:integer:NO:0,follows_total:integer:NO:0,rank_24h:integer:YES:-,rank_in_main_tag_24h:integer:YES:-,updated_at:timestamp with time zone:NO:now()'),
      ('columns', 'owner', 'the job''s two tables'' columns', $q$select string_agg(table_name::text || '.' || column_name::text || ':' || is_nullable::text || ':' || coalesce(column_default, '-'), ',' order by table_name::text collate "C", ordinal_position) from information_schema.columns where table_schema = 'public' and table_name in ('episode_alerts', 'series_alerts')$q$,
        'episode_alerts.episode_id:NO:-,episode_alerts.series_id:NO:-,episode_alerts.found_at:NO:now(),episode_alerts.sent_at:YES:-,series_alerts.series_id:NO:-,series_alerts.last_sent_at:NO:-'),
      ('triggers', 'owner', 'no trigger on them', $q$select count(*) from pg_trigger where tgrelid in ({TBLS}) and not tgisinternal$q$, '0'),
      ('triggers', 'owner', 'and none on series or episodes but D03''s', $q$select string_agg(tgname::text, ',' order by tgname::text collate "C") from pg_trigger where tgrelid in ('public.series'::regclass, 'public.episodes'::regclass) and not tgisinternal$q$,
        'episodes_broadcast_delete,episodes_broadcast_insert,episodes_broadcast_update,episodes_set_access,episodes_set_updated_at,series_broadcast_delete,series_broadcast_insert,series_broadcast_update,series_set_published_at,series_set_updated_at'),
      ('series_stats', 'owner', 'a count below 0 is refused', $q$insert into public.series_stats (series_id, viewers_24h) values ({M}, -1)$q$, 'error 23514'),
      ('series_stats', 'owner', 'a rank of 0 is refused', $q$insert into public.series_stats (series_id, rank_24h) values ({M}, 0)$q$, 'error 23514'),
      ('series_stats', 'owner', 'and one within a tag', $q$insert into public.series_stats (series_id, rank_in_main_tag_24h) values ({M}, 0)$q$, 'error 23514'),
      ('episode_alerts', 'owner', 'an alert naming P''s episode with Q''s series_id is refused', $q$insert into public.episode_alerts (episode_id, series_id) values ({P3}, {Q})$q$, 'error 23503')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. The statistics
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('compute_series_stats', 'service', 'runs, writing at least its six published series', $q$select (public.compute_series_stats() >= 6)::text$q$, 'true'),
      ('series_stats', 'owner', 'one row per published series of its own, none for a draft', $q$select string_agg(s.slug, ',' order by s.slug) from public.series_stats st join public.series s on s.id = st.series_id where st.series_id in ({OWN})$q$, 'rlstest-alerts-m,rlstest-alerts-n,rlstest-alerts-p,rlstest-alerts-q,rlstest-alerts-r,rlstest-alerts-u'),
      ('series_stats', 'owner', 'P: 2 viewers in 24 hours (one of two episodes counts once, 23:59:59 in, 24:00:00 out), 4 in 7 days, 3 finished, 2 follows', $q$select viewers_24h || ':' || viewers_7d || ':' || completions_7d || ':' || follows_total || ':' || (updated_at = now())::text from public.series_stats where series_id = {P}$q$, '2:4:3:2:true'),
      ('series_stats', 'owner', 'Q: 2, 2, none finished, 1', $q$select viewers_24h || ':' || viewers_7d || ':' || completions_7d || ':' || follows_total from public.series_stats where series_id = {Q}$q$, '2:2:0:1'),
      ('series_stats', 'owner', 'N: 1 viewer, nobody follows', $q$select viewers_24h || ':' || viewers_7d || ':' || completions_7d || ':' || follows_total from public.series_stats where series_id = {N}$q$, '1:1:0:0'),
      ('series_stats', 'owner', 'M: nothing, and no rank', $q$select viewers_24h || ':' || viewers_7d || ':' || completions_7d || ':' || follows_total || ':' || coalesce(rank_24h::text, '-') || ':' || coalesce(rank_in_main_tag_24h::text, '-') from public.series_stats where series_id = {M}$q$, '0:0:0:0:-:-'),
      ('series_stats', 'owner', 'ranks: by viewers, then follows (P), the newest published (R and U before Q), then id (R before U)', $q$select string_agg(upper(right(s.slug, 1)), ',' order by st.rank_24h) || ':' || count(distinct st.rank_24h) from public.series_stats st join public.series s on s.id = st.series_id where st.series_id in ({OWN}) and st.rank_24h is not null$q$, 'P,R,U,Q,N:5'),
      ('series_stats', 'owner', 'and within its main tag: P 1 and Q 2 in one; R 1 and U 2 in two; N, with none, has none', $q$select string_agg(upper(right(s.slug, 1)) || coalesce(st.rank_in_main_tag_24h::text, '-'), ',' order by s.slug) from public.series_stats st join public.series s on s.id = st.series_id where st.series_id in ({OWN})$q$, 'M-,N-,P1,Q2,R1,U2'),

      ('series_stats', 'anon', 'the guest reads its six', $q$select count(*) from public.series_stats where series_id in ({OWN})$q$, '6'),
      ('series_stats', 'A', 'so does a viewer', $q$select count(*) from public.series_stats where series_id in ({OWN})$q$, '6'),
      ('series_stats', 'S', 'and a subscriber', $q$select count(*) from public.series_stats where series_id in ({OWN})$q$, '6'),
      ('series_stats', 'admin', 'and the admin', $q$select count(*) from public.series_stats where series_id in ({OWN})$q$, '6'),
      ('series_stats', 'anon', 'the guest can''t write a row', $q$insert into public.series_stats (series_id, viewers_24h) values ({X}, 999)$q$, 'error 42501'),
      ('series_stats', 'A', 'nor can a viewer', $q$insert into public.series_stats (series_id, viewers_24h) values ({X}, 999)$q$, 'error 42501'),
      ('series_stats', 'A', 'change one', $q$update public.series_stats set viewers_24h = 999$q$, 'error 42501'),
      ('series_stats', 'A', 'delete one', $q$delete from public.series_stats$q$, 'error 42501'),
      ('series_stats', 'A', 'or truncate', $q$truncate public.series_stats$q$, 'error 42501'),
      ('series_stats', 'admin', 'nor can the admin', $q$update public.series_stats set viewers_24h = 999$q$, 'error 42501'),
      ('series_stats', 'service', 'service_role may', $q$update public.series_stats set viewers_24h = 999 where series_id = {P}$q$, 'rows=1'),
      ('compute_series_stats', 'service', 'the next run puts it right', $q$select (public.compute_series_stats() >= 6)::text$q$, 'true'),
      ('series_stats', 'owner', 'P is back to 2', $q$select viewers_24h from public.series_stats where series_id = {P}$q$, '2'),

      ('series', 'owner', 'P is taken back to draft', $q$update public.series set status = 'draft' where id = {P}$q$, 'rows=1'),
      ('series_stats', 'anon', 'its row is hidden at once', $q$select count(*) from public.series_stats where series_id = {P}$q$, '0'),
      ('series_stats', 'A', 'from viewers too', $q$select count(*) from public.series_stats where series_id = {P}$q$, '0'),
      ('series_stats', 'owner', 'though it is still there', $q$select count(*) from public.series_stats where series_id = {P}$q$, '1'),
      ('compute_series_stats', 'service', 'the next run', $q$select (public.compute_series_stats() >= 5)::text$q$, 'true'),
      ('series_stats', 'owner', 'deletes it, and Q leads its tag', $q$select (select count(*) from public.series_stats where series_id = {P}) || ':' || (select rank_in_main_tag_24h from public.series_stats where series_id = {Q})$q$, '0:1'),
      ('series', 'owner', 'P is published again', $q$update public.series set status = 'published' where id = {P}$q$, 'rows=1'),
      ('compute_series_stats', 'service', 'the next run', $q$select (public.compute_series_stats() >= 6)::text$q$, 'true'),
      ('series_stats', 'owner', 'brings it back', $q$select viewers_24h || ':' || rank_in_main_tag_24h from public.series_stats where series_id = {P}$q$, '2:1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. The job's tables are the server's alone
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episode_alerts', 'anon', 'the guest reads nothing', $q$select count(*) from public.episode_alerts$q$, 'error 42501'),
      ('episode_alerts', 'A', 'nor a viewer', $q$select count(*) from public.episode_alerts$q$, 'error 42501'),
      ('episode_alerts', 'S', 'nor a subscriber', $q$select count(*) from public.episode_alerts$q$, 'error 42501'),
      ('episode_alerts', 'admin', 'nor the admin', $q$select count(*) from public.episode_alerts$q$, 'error 42501'),
      ('episode_alerts', 'anon', 'the guest writes nothing', $q$insert into public.episode_alerts (episode_id, series_id) values ({P1}, {P})$q$, 'error 42501'),
      ('episode_alerts', 'A', 'nor a viewer', $q$insert into public.episode_alerts (episode_id, series_id) values ({P1}, {P})$q$, 'error 42501'),
      ('episode_alerts', 'A', 'change', $q$update public.episode_alerts set sent_at = null$q$, 'error 42501'),
      ('episode_alerts', 'A', 'delete', $q$delete from public.episode_alerts$q$, 'error 42501'),
      ('episode_alerts', 'admin', 'nor the admin', $q$update public.episode_alerts set sent_at = null$q$, 'error 42501'),
      ('series_alerts', 'anon', 'the guest reads nothing', $q$select count(*) from public.series_alerts$q$, 'error 42501'),
      ('series_alerts', 'A', 'nor a viewer', $q$select count(*) from public.series_alerts$q$, 'error 42501'),
      ('series_alerts', 'admin', 'nor the admin', $q$select count(*) from public.series_alerts$q$, 'error 42501'),
      ('series_alerts', 'A', 'a viewer writes nothing', $q$insert into public.series_alerts (series_id, last_sent_at) values ({P}, now())$q$, 'error 42501'),
      ('series_alerts', 'admin', 'nor the admin', $q$insert into public.series_alerts (series_id, last_sent_at) values ({P}, now())$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. Step 1: finding
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('notify_find_new_episodes', 'owner', 'none of its episodes is known yet', $q$select count(*) from public.episode_alerts where series_id in ({OWN})$q$, '0'),
      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('notify_find_new_episodes', 'service', 'finds at least its six live episodes', $q$select (public.notify_find_new_episodes() >= 6)::text$q$, 'true'),
      ('broadcast', 'owner', 'and sent one message, naming them and their series, and no episode that isn''t live', case when live then format(sent_tpl, 'array[{P}, {Q}, {R}, {U}, {N}]', $p$m.payload -> 'series_ids' ?& array[{P}, {Q}, {R}, {U}, {N}] and not (m.payload -> 'series_ids' ?| array[{X}, {L}]) and m.payload -> 'episode_ids' ?& array[{P1}, {P2}, {Q1}, {R1}, {U1}, {N1}] and not (m.payload -> 'episode_ids' ?| array[{P3}, {P4}, {X1}])$p$) else 'none live' end, case when live then '1:true' else 'none live' end),
      ('episode_alerts', 'owner', 'they are recorded, unsent, with their series', $q$select count(*) || ':' || count(*) filter (where a.sent_at is null and a.found_at = now()) || ':' || count(*) filter (where a.series_id = e.series_id) from public.episode_alerts a join public.episodes e on e.id = a.episode_id where a.series_id in ({OWN})$q$, '6:6:6'),
      ('episode_alerts', 'owner', 'a scheduled episode, one without a ready video and a draft''s aren''t', $q$select count(*) from public.episode_alerts where episode_id in ({P3}, {P4}, {X1})$q$, '0'),
      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('notify_find_new_episodes', 'service', 'called again', $q$select (public.notify_find_new_episodes() >= 0)::text$q$, 'true'),
      ('episode_alerts', 'owner', 'records none of them twice', $q$select count(*) from public.episode_alerts where series_id in ({OWN})$q$, '6'),
      ('broadcast', 'owner', 'and sends nothing about them', case when live then format(sent_tpl, 'array[{P}, {Q}, {R}, {U}, {N}]', 'true') else 'none live' end, case when live then '0:none' else 'none live' end),

      ('series', 'owner', 'L is published, with 101 episodes', $q$update public.series set status = 'published' where id = {L}$q$, 'rows=1'),
      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('notify_find_new_episodes', 'service', 'finds at least those', $q$select (public.notify_find_new_episodes() >= 101)::text$q$, 'true'),
      ('broadcast', 'owner', 'and sent one message naming L, with episode_ids null past 100', case when live then format(sent_tpl, 'array[{L}]', $p$m.payload -> 'series_ids' ? {L} and jsonb_typeof(m.payload -> 'episode_ids') = 'null'$p$) else 'none live' end, case when live then '1:true' else 'none live' end),
      ('episode_alerts', 'owner', 'all 101 are recorded', $q$select count(*) from public.episode_alerts where series_id = {L}$q$, '101'),
      ('notify_find_new_episodes', 'owner', 'its body sends catalog_changed on drama_catalog, in a block of its own', $q$select (prosrc like '%realtime.send(%' and prosrc like '%''catalog_changed''%' and prosrc like '%''drama_catalog''%' and prosrc like '%exception when others then%')::text from pg_proc where oid = 'public.notify_find_new_episodes()'::regprocedure$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. Steps 2 and 3: due, and marking sent
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('notify_due_series', 'service', 'P, never alerted, is due at once: its two episodes by number', $q$select title || ':' || (select string_agg(e ->> 'number', ',' order by o) from jsonb_array_elements(episodes) with ordinality as j(e, o)) from public.notify_due_series() where series_id = {P}$q$, 'rlstest P:1,2'),
      ('notify_due_series', 'service', 'each with its id, number and title', $q$select (episodes -> 0)::text = jsonb_build_object('id', {P1}, 'number', 1, 'title', 'Opening')::text and jsonb_typeof(episodes -> 1 -> 'title') = 'null' from public.notify_due_series() where series_id = {P}$q$, 'true'),
      ('notify_due_series', 'service', 'to A''s two phones, and nobody else''s', $q$select array_to_string(tokens, ',') from public.notify_due_series() where series_id = {P}$q$, 'ExponentPushToken[rlstest-alerts-a1],ExponentPushToken[rlstest-alerts-a2]'),
      ('notify_due_series', 'service', 'Q to B''s', $q$select array_to_string(tokens, ',') from public.notify_due_series() where series_id = {Q}$q$, 'ExponentPushToken[rlstest-alerts-b]'),
      ('notify_due_series', 'service', 'R''s follower has no phone: due, to none', $q$select cardinality(tokens) || ':' || jsonb_array_length(episodes) from public.notify_due_series() where series_id = {R}$q$, '0:1'),
      ('notify_due_series', 'service', 'S, who follows nothing, is never named', $q$select count(*) from public.notify_due_series() where {PHONE_S} = any (tokens)$q$, '0'),
      ('notify_due_series', 'service', 'a draft''s series is never due', $q$select count(*) from public.notify_due_series() where series_id = {X}$q$, '0'),
      ('push_tokens', 'owner', 'A''s second phone is now V6''s, who follows P too', $q$update public.push_tokens set user_id = {V6} where token = {PHONE_A2}$q$, 'rows=1'),
      ('notify_due_series', 'service', 'two followers, two phones, each once', $q$select array_to_string(tokens, ',') from public.notify_due_series() where series_id = {P}$q$, 'ExponentPushToken[rlstest-alerts-a1],ExponentPushToken[rlstest-alerts-a2]'),

      ('notify_mark_episodes_sent', 'service', 'marks P''s first episode', $q$select count(*) from (select public.notify_mark_episodes_sent({P}, array[{P1}]::uuid[], true)) s$q$, '1'),
      ('episode_alerts', 'owner', 'it alone is sent', $q$select (select (sent_at = now())::text from public.episode_alerts where episode_id = {P1}) || ':' || (select (sent_at is null)::text from public.episode_alerts where episode_id = {P2})$q$, 'true:true'),
      ('series_alerts', 'owner', 'and P alerted now', $q$select (last_sent_at = now())::text from public.series_alerts where series_id = {P}$q$, 'true'),
      ('series_alerts', 'owner', 'a minute ago', $q$update public.series_alerts set last_sent_at = now() - interval '1 minute' where series_id = {P}$q$, 'rows=1'),
      ('notify_due_series', 'service', 'P is still due, with its second: nothing waits', $q$select (select string_agg(e ->> 'number', ',') from jsonb_array_elements(episodes) e) from public.notify_due_series() where series_id = {P}$q$, '2'),
      ('notify_mark_episodes_sent', 'service', 'Q''s step never marks P''s episode', $q$select count(*) from (select public.notify_mark_episodes_sent({Q}, array[{P2}]::uuid[], false)) s$q$, '1'),
      ('episode_alerts', 'owner', 'P''s second is still unsent', $q$select (sent_at is null)::text from public.episode_alerts where episode_id = {P2}$q$, 'true'),
      ('notify_mark_episodes_sent', 'service', 'marks it', $q$select count(*) from (select public.notify_mark_episodes_sent({P}, array[{P2}]::uuid[], true)) s$q$, '1'),
      ('notify_due_series', 'service', 'P is not due once sent', $q$select count(*) from public.notify_due_series() where series_id = {P}$q$, '0'),
      ('series_alerts', 'owner', 'and alerted again now, in its one row', $q$select count(*) || ':' || bool_and(last_sent_at = now())::text from public.series_alerts where series_id = {P}$q$, '1:true'),
      ('notify_mark_episodes_sent', 'service', 'R, with no phone to send to: marked, with no alert', $q$select count(*) from (select public.notify_mark_episodes_sent({R}, array[{R1}]::uuid[], false)) s$q$, '1'),
      ('episode_alerts', 'owner', 'sent, and no alert recorded', $q$select (select (sent_at = now())::text from public.episode_alerts where episode_id = {R1}) || ':' || (select count(*) from public.series_alerts where series_id = {R})$q$, 'true:0'),
      ('notify_mark_episodes_sent', 'service', 'a repeat keeps the first time', $q$select count(*) from (select public.notify_mark_episodes_sent({P}, array[{P1}, {P2}]::uuid[], false)) s$q$, '1'),

      ('episodes', 'owner', 'Q''s episode is taken down before it is announced', $q$update public.episodes set publish_at = null where id = {Q1}$q$, 'rows=1'),
      ('notify_due_series', 'service', 'Q is not due', $q$select count(*) from public.notify_due_series() where series_id = {Q}$q$, '0'),
      ('episodes', 'owner', 'it returns', $q$update public.episodes set publish_at = now() - interval '1 minute' where id = {Q1}$q$, 'rows=1'),
      ('notify_find_new_episodes', 'service', 'is not found twice', $q$select (public.notify_find_new_episodes() >= 0)::text$q$, 'true'),
      ('notify_due_series', 'service', 'and is due again', $q$select (select string_agg(e ->> 'id', ',') from jsonb_array_elements(episodes) e) = {Q1} from public.notify_due_series() where series_id = {Q}$q$, 'true'),
      ('series', 'owner', 'the whole series is taken down', $q$update public.series set status = 'draft' where id = {Q}$q$, 'rows=1'),
      ('notify_due_series', 'service', 'and isn''t due', $q$select count(*) from public.notify_due_series() where series_id = {Q}$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. What deleting or moving takes along
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes', 'owner', 'U''s episode moves to N, as its second', $q$update public.episodes set series_id = {N}, number = 2 where id = {U1}$q$, 'rows=1'),
      ('episode_alerts', 'owner', 'and its alert row with it', $q$select (series_id = {N})::text from public.episode_alerts where episode_id = {U1}$q$, 'true'),
      ('notify_due_series', 'service', 'N is due with both', $q$select (select string_agg(e ->> 'number', ',' order by (e ->> 'number')::int) from jsonb_array_elements(episodes) e) from public.notify_due_series() where series_id = {N}$q$, '1,2'),
      ('episodes', 'owner', 'P''s first episode is deleted', $q$delete from public.episodes where id = {P1}$q$, 'rows=1'),
      ('episode_alerts', 'owner', 'its alert row goes', $q$select count(*) from public.episode_alerts where episode_id = {P1}$q$, '0'),
      ('series', 'owner', 'P is deleted', $q$delete from public.series where id = {P}$q$, 'rows=1'),
      ('rows', 'owner', 'with its alerts, its record and its statistics', $q$select (select count(*) from public.episode_alerts where series_id = {P}) || ':' || (select count(*) from public.series_alerts where series_id = {P}) || ':' || (select count(*) from public.series_stats where series_id = {P})$q$, '0:0:0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. The functions, and who may run them
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'all four are security definer with an empty search_path', $q$select count(*) from pg_proc where oid in ({FNS}) and prosecdef and proconfig @> array['search_path=""']$q$, '4'),
      ('functions', 'owner', 'the due step is stable; the others volatile', $q$select string_agg(proname::text || ':' || provolatile::text, ',' order by proname::text collate "C") from pg_proc where oid in ({FNS})$q$,
        'compute_series_stats:v,notify_due_series:s,notify_find_new_episodes:v,notify_mark_episodes_sent:v'),
      ('functions', 'owner', 'anon, authenticated and PUBLIC execute none of them', $q$select count(*) from pg_proc pr, (values ('anon'), ('authenticated'), ('public')) as r(role_name) where pr.oid in ({FNS}) and has_function_privilege(r.role_name, pr.oid, 'execute')$q$, '0'),
      ('functions', 'owner', 'PUBLIC holds no grant on them', $q$select count(*) from pg_proc pr, aclexplode(pr.proacl) a where pr.oid in ({FNS}) and a.grantee = 0$q$, '0'),
      ('functions', 'owner', 'service_role executes all four', $q$select count(*) from pg_proc where oid in ({FNS}) and has_function_privilege('service_role', oid, 'execute')$q$, '4'),
      ('functions', 'anon', 'the guest can''t compute the statistics', $q$select public.compute_series_stats()$q$, 'error 42501'),
      ('functions', 'A', 'nor a viewer', $q$select public.compute_series_stats()$q$, 'error 42501'),
      ('functions', 'admin', 'nor the admin', $q$select public.compute_series_stats()$q$, 'error 42501'),
      ('functions', 'A', 'a viewer can''t find', $q$select public.notify_find_new_episodes()$q$, 'error 42501'),
      ('functions', 'A', 'or list phones', $q$select count(*) from public.notify_due_series()$q$, 'error 42501'),
      ('functions', 'anon', 'nor can the guest', $q$select count(*) from public.notify_due_series()$q$, 'error 42501'),
      ('functions', 'admin', 'nor the admin', $q$select count(*) from public.notify_due_series()$q$, 'error 42501'),
      ('functions', 'A', 'or mark sent', $q$select public.notify_mark_episodes_sent({N}, array[{N1}]::uuid[], true)$q$, 'error 42501'),
      ('functions', 'owner', 'the legacy step still marks chapters, and is another function', $q$select (prosrc like '%chapter_alerts%' and prosrc not like '%episode_alerts%')::text from pg_proc where oid = 'public.notify_mark_sent(uuid,uuid[],boolean)'::regprocedure$q$, 'true'),
      ('functions', 'owner', 'and set_push_token() is unchanged', $q$select pg_get_function_identity_arguments('public.set_push_token(text,boolean,text)'::regprocedure)$q$, 'p_token text, p_enabled boolean, p_platform text')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. The jobs
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('cron.job', 'owner', 'compute-series-stats: every hour, as postgres', $q$select string_agg(schedule || ' | ' || command || ' | ' || username || ' | ' || active, ',') from cron.job where jobname = 'compute-series-stats'$q$, '0 * * * * | select public.compute_series_stats() | postgres | true'),
      ('cron.job', 'owner', 'notify-new-episodes: every minute, as postgres', $q$select string_agg(schedule || ' | ' || username || ' | ' || active, ',') from cron.job where jobname = 'notify-new-episodes'$q$, '* * * * * | postgres | true'),
      ('cron.job', 'owner', 'posting to the function, with the secret read from Vault, 60 seconds', $q$select (command like '%net.http_post(%/functions/v1/notify-new-episodes''%' and command like '%x-notify-secret%vault.decrypted_secrets%notify_new_chapters_secret%' and command like '%timeout_milliseconds := 60000%')::text from cron.job where jobname = 'notify-new-episodes'$q$, 'true'),
      ('cron.job', 'owner', 'notify-new-chapters: still every minute', $q$select string_agg(schedule || ' | ' || active, ',') from cron.job where jobname = 'notify-new-chapters'$q$, '* * * * * | true')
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
      if t.sql = 'none live' then
        actual := 'none live';
      else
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
      end if;

      i := i + 1;
      results := results || jsonb_build_object(
        'n', i, 'tbl', t.tbl, 'caller', t.caller, 'check_name', t.check_name,
        'expected', t.expected, 'actual', actual, 'pass', actual = t.expected);
    end loop;

    raise exception using errcode = 'P0001', message = 'roll back all test data';
  exception when sqlstate 'P0001' then
    null; -- every seeded row is gone; the results live on in `results`
  end;

  insert into drama_stats_and_alerts_results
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
from drama_stats_and_alerts_results
order by n;
