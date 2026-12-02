-- Verification for the micro-drama lock rule (migration 20261202120332; the
-- mobile app's prompt D05; architecture § 9.8, § 9.13): can_watch_episode()
-- for viewers, and playback_grants(), which the playback function (D09)
-- calls with the project's secret key to learn what it may sign. The money
-- itself is drama_coins.sql.
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_playback_grants.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, entitlements,
-- unlocks, and the broadcast messages its catalogue writes send. Only the
-- pass/fail report survives, in a temp table that disappears with the
-- session. It reads no real series or viewer.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. The fake Clerk ids
-- (user_rlstestGrants*) no real account can have:
--   anon     the guest: no token
--   A, B     two viewers: signed in, no role
--   S        a Talebrim Unlimited subscriber (an active ad_free entitlement)
--   E        a viewer whose plan ended an hour ago
--   admin    metadata.role = admin
--   service  service_role (the playback function)
--   owner    the migration owner: seeds, changes things mid-run
--
-- What it seeds, every slug and vendor id starting "rlstest":
--   series P, published, 1 free episode:
--     1  live, free, a ready video with English and Spanish captions
--     2  live, locked
--     3  live, locked, unlocked by A (given by the owner)
--     4  locked, scheduled for tomorrow
--     5  locked, its video still processing
--   series D, a draft: one locked episode on a ready video, published in the
--     past;
--   a ready video no episode plays yet (P1's replacement, later).
--
-- Run order: the checks that change what is live (a replacement, a plan
-- ending, a video leaving ready) come last.
--
-- A missing precondition (the migration) raises VF001 and the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement
-- that runs, or "error NNNNN" for one that must be refused: 42501
-- (insufficient privilege), 22023 (an invalid argument).

create temp table drama_playback_grants_results (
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
  viewer_a constant text := 'user_rlstestGrantsA';
  viewer_b constant text := 'user_rlstestGrantsB';
  subscriber constant text := 'user_rlstestGrantsS';
  ended constant text := 'user_rlstestGrantsE';
  admin_id constant text := 'user_rlstestGrantsAdmin';
  p uuid := gen_random_uuid();
  d uuid := gen_random_uuid();
  vp1 uuid := gen_random_uuid();
  vp2 uuid := gen_random_uuid();
  vp3 uuid := gen_random_uuid();
  vp4 uuid := gen_random_uuid();
  vp5 uuid := gen_random_uuid();
  vd1 uuid := gen_random_uuid();
  vr uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid();
  p2 uuid := gen_random_uuid();
  p3 uuid := gen_random_uuid();
  p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid();
  d1 uuid := gen_random_uuid();
  -- An episode id that exists nowhere.
  nope uuid := gen_random_uuid();
  -- One playback_grants() row as text: the episode's label, its access, and
  -- "video" when all five video columns are there, "-" when none is.
  grant_fmt text;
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

    if to_regprocedure('public.can_watch_episode(uuid)') is null
      or to_regprocedure('public.playback_grants(text,uuid[])') is null
      or to_regclass('public.episode_unlocks') is null then
      raise exception using errcode = 'VF001', message = 'the money migrations (20261202120324 and 20261202120332) are not applied';
    end if;

    -- Seeded as the owner, which RLS does not restrict.
    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (p, 'rlstest-grants-p', 'rlstest P', 'published', 20, 1),
      (d, 'rlstest-grants-d', 'rlstest D', 'draft', 20, 0);

    insert into public.video_assets (id, provider, provider_asset_id, status, duration_seconds, caption_languages, thumbnail_seconds) values
      (vp1, 'cloudflare_stream', 'rlstest-grants-p1', 'ready', 90, '{en,es}', 2.5),
      (vp2, 'cloudflare_stream', 'rlstest-grants-p2', 'ready', 90, '{}', 1),
      (vp3, 'cloudflare_stream', 'rlstest-grants-p3', 'ready', 90, '{}', 1),
      (vp4, 'cloudflare_stream', 'rlstest-grants-p4', 'ready', 90, '{}', 1),
      (vp5, 'cloudflare_stream', 'rlstest-grants-p5', 'processing', null, '{}', 1),
      (vd1, 'cloudflare_stream', 'rlstest-grants-d1', 'ready', 90, '{}', 1),
      (vr, 'cloudflare_stream', 'rlstest-grants-p1-new', 'ready', 90, '{en}', 3);

    insert into public.episodes (id, series_id, number, access, publish_at, video_asset_id) values
      (p1, p, 1, 'free', now() - interval '1 day', vp1),
      (p2, p, 2, 'locked', now() - interval '1 day', vp2),
      (p3, p, 3, 'locked', now() - interval '1 day', vp3),
      (p4, p, 4, 'locked', now() + interval '1 day', vp4),
      (p5, p, 5, 'locked', now() - interval '1 day', vp5),
      (d1, d, 1, 'locked', now() - interval '1 day', vd1);

    insert into public.episode_unlocks (user_id, episode_id, series_id, source) values
      (viewer_a, p3, p, 'gift');

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment) values
      (subscriber, 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox'),
      (ended, 'ad_free', now() - interval '1 hour', 'test_store', 'sandbox');

    grant_fmt := format(
      $f$(case g.episode_id when %L::uuid then '1' when %L::uuid then '2' when %L::uuid then '3' when %L::uuid then '4' when %L::uuid then '5' when %L::uuid then 'D' else 'X' end) || ':' || g.access || ':' || (case when g.video_asset_id is null and g.provider is null and g.provider_asset_id is null and g.thumbnail_seconds is null and g.caption_languages is null then '-' when g.video_asset_id is not null and g.provider is not null and g.provider_asset_id is not null and g.thumbnail_seconds is not null and g.caption_languages is not null then 'video' else 'partial' end)$f$,
      p1, p2, p3, p4, p5, d1);

    subs := jsonb_build_object(
      '{A}', quote_literal(viewer_a),
      '{B}', quote_literal(viewer_b),
      '{S}', quote_literal(subscriber),
      '{E}', quote_literal(ended),
      '{ADMIN}', quote_literal(admin_id),
      '{P}', quote_literal(p::text),
      '{P1}', quote_literal(p1::text),
      '{P2}', quote_literal(p2::text),
      '{P3}', quote_literal(p3::text),
      '{P4}', quote_literal(p4::text),
      '{P5}', quote_literal(p5::text),
      '{D1}', quote_literal(d1::text),
      '{VP1}', quote_literal(vp1::text),
      '{VP3}', quote_literal(vp3::text),
      '{VR}', quote_literal(vr::text),
      '{NOPE}', quote_literal(nope::text),
      '{G}', grant_fmt,
      '{COLS}', 'g(episode_id, access, video_asset_id, provider, provider_asset_id, thumbnail_seconds, caption_languages, o)'
    );

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'P''s live episodes are 1 to 3 (4 is scheduled, 5''s video is processing)', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1:free,2:locked,3:locked'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true'),
      ('entitlements', 'E', 'E''s plan has really ended (has_active_plan() false)', $q$select public.has_active_plan()$q$, 'false'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. can_watch_episode()
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('can_watch_episode', 'anon', 'the guest can''t call it', $q$select public.can_watch_episode({P1})$q$, 'error 42501'),
      ('can_watch_episode', 'A', 'A: P1 is free', $q$select public.can_watch_episode({P1})$q$, 'free'),
      ('can_watch_episode', 'A', 'P2 is locked', $q$select public.can_watch_episode({P2})$q$, 'locked'),
      ('can_watch_episode', 'A', 'P3 is unlocked', $q$select public.can_watch_episode({P3})$q$, 'unlocked'),
      ('can_watch_episode', 'A', 'P4 (scheduled) is unavailable', $q$select public.can_watch_episode({P4})$q$, 'unavailable'),
      ('can_watch_episode', 'A', 'P5 (processing) is unavailable', $q$select public.can_watch_episode({P5})$q$, 'unavailable'),
      ('can_watch_episode', 'A', 'D''s episode (a draft series) is unavailable', $q$select public.can_watch_episode({D1})$q$, 'unavailable'),
      ('can_watch_episode', 'A', 'an episode that doesn''t exist is unavailable', $q$select public.can_watch_episode({NOPE})$q$, 'unavailable'),
      ('can_watch_episode', 'A', 'no episode at all is unavailable', $q$select public.can_watch_episode(null)$q$, 'unavailable'),
      ('can_watch_episode', 'B', 'B: P3 is locked (A''s unlock is A''s)', $q$select public.can_watch_episode({P3})$q$, 'locked'),
      ('can_watch_episode', 'B', 'P1 is free', $q$select public.can_watch_episode({P1})$q$, 'free'),
      ('can_watch_episode', 'S', 'S: P1 is free (free comes first)', $q$select public.can_watch_episode({P1})$q$, 'free'),
      ('can_watch_episode', 'S', 'P2 is member', $q$select public.can_watch_episode({P2})$q$, 'member'),
      ('can_watch_episode', 'S', 'P3 is member', $q$select public.can_watch_episode({P3})$q$, 'member'),
      ('can_watch_episode', 'S', 'P4 (scheduled) is unavailable, even to a member', $q$select public.can_watch_episode({P4})$q$, 'unavailable'),
      ('can_watch_episode', 'E', 'E (an ended plan): P2 is locked', $q$select public.can_watch_episode({P2})$q$, 'locked'),
      ('can_watch_episode', 'admin', 'the admin: P2 is locked (admins watch like viewers)', $q$select public.can_watch_episode({P2})$q$, 'locked'),
      ('can_watch_episode', 'service', 'service_role, with no caller: P2 is locked', $q$select public.can_watch_episode({P2})$q$, 'locked')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. playback_grants()
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('playback_grants', 'service', 'a guest (null): the free episode with its video; nothing to sign for the rest', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants(null, array[{P1}, {P2}, {P3}, {P4}, {P5}, {D1}, {NOPE}]::uuid[]) with ordinality as {COLS}$q$,
        '1:free:video,2:locked:-,3:locked:-,4:unavailable:-,5:unavailable:-,D:unavailable:-,X:unavailable:-'),
      ('playback_grants', 'service', 'the free episode''s five video columns', $q$select (g.video_asset_id = {VP1})::text || ':' || g.provider || ':' || g.provider_asset_id || ':' || g.thumbnail_seconds || ':' || array_to_string(g.caption_languages, '+') from public.playback_grants(null, array[{P1}]::uuid[]) g$q$, 'true:cloudflare_stream:rlstest-grants-p1:2.5:en+es'),
      ('playback_grants', 'service', 'a guest (an empty id) the same', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants('', array[{P1}, {P2}, {P3}]::uuid[]) with ordinality as {COLS}$q$, '1:free:video,2:locked:-,3:locked:-'),
      ('playback_grants', 'service', 'A: its unlocked episode with its video', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({A}, array[{P1}, {P2}, {P3}]::uuid[]) with ordinality as {COLS}$q$, '1:free:video,2:locked:-,3:unlocked:video'),
      ('playback_grants', 'service', 'and that is P3''s own video', $q$select (g.video_asset_id = {VP3})::text || ':' || g.provider_asset_id from public.playback_grants({A}, array[{P3}]::uuid[]) g$q$, 'true:rlstest-grants-p3'),
      ('playback_grants', 'service', 'S: every live episode, as a member', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({S}, array[{P1}, {P2}, {P3}, {P4}]::uuid[]) with ordinality as {COLS}$q$, '1:free:video,2:member:video,3:member:video,4:unavailable:-'),
      ('playback_grants', 'service', 'E (an ended plan): locked, nothing to sign', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({E}, array[{P2}, {P3}]::uuid[]) with ordinality as {COLS}$q$, '2:locked:-,3:locked:-'),
      ('playback_grants', 'service', 'the admin''s id: locked', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({ADMIN}, array[{P2}]::uuid[]) with ordinality as {COLS}$q$, '2:locked:-'),
      ('playback_grants', 'service', 'B: A''s unlock is A''s', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({B}, array[{P3}]::uuid[]) with ordinality as {COLS}$q$, '3:locked:-'),
      ('playback_grants', 'service', 'a repeated id comes once, in the order first asked', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({A}, array[{P2}, {P1}, {P2}, {P1}]::uuid[]) with ordinality as {COLS}$q$, '2:locked:-,1:free:video'),
      ('playback_grants', 'service', 'a null element is skipped', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({A}, array[{P1}, null]::uuid[]) with ordinality as {COLS}$q$, '1:free:video'),
      ('playback_grants', 'service', 'an empty array: no rows', $q$select count(*) from public.playback_grants({A}, '{}'::uuid[])$q$, '0'),
      ('playback_grants', 'service', 'no array: no rows', $q$select count(*) from public.playback_grants({A}, null)$q$, '0'),
      ('playback_grants', 'service', '10 distinct ids: 10 rows', $q$select count(*) from public.playback_grants(null, array[{P1}, {P2}, {P3}, {P4}, {P5}, {D1}, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()])$q$, '10'),
      ('playback_grants', 'service', '11 distinct ids are refused', $q$select count(*) from public.playback_grants(null, array[{P1}, {P2}, {P3}, {P4}, {P5}, {D1}, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()])$q$, 'error 22023'),
      ('playback_grants', 'service', '12 ids of which 10 are distinct are fine', $q$select count(*) from public.playback_grants(null, array[{P1}, {P2}, {P3}, {P4}, {P5}, {D1}, {P1}, {P2}, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()])$q$, '10'),
      ('playback_grants', 'owner', 'exactly seven columns, provider after video_asset_id', $q$select pg_get_function_result('public.playback_grants(text,uuid[])'::regprocedure)$q$,
        'TABLE(episode_id uuid, access text, video_asset_id uuid, provider text, provider_asset_id text, thumbnail_seconds numeric, caption_languages text[])'),
      ('playback_grants', 'anon', 'the guest can''t call it', $q$select count(*) from public.playback_grants(null, array[{P1}]::uuid[])$q$, 'error 42501'),
      ('playback_grants', 'A', 'nor can a viewer', $q$select count(*) from public.playback_grants({A}, array[{P3}]::uuid[])$q$, 'error 42501'),
      ('playback_grants', 'S', 'nor the subscriber', $q$select count(*) from public.playback_grants({S}, array[{P2}]::uuid[])$q$, 'error 42501'),
      ('playback_grants', 'admin', 'nor the admin', $q$select count(*) from public.playback_grants({A}, array[{P3}]::uuid[])$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. The functions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'both are security definer with an empty search_path, and stable', $q$select string_agg(proname::text || ':' || prosecdef || ':' || (proconfig @> array['search_path=""'])::text || ':' || provolatile::text, ',' order by proname::text collate "C") from pg_proc where oid in ('public.can_watch_episode(uuid)'::regprocedure, 'public.playback_grants(text,uuid[])'::regprocedure)$q$,
        'can_watch_episode:true:true:s,playback_grants:true:true:s'),
      ('functions', 'owner', 'authenticated executes can_watch_episode, not playback_grants', $q$select has_function_privilege('authenticated', 'public.can_watch_episode(uuid)', 'execute') || ':' || has_function_privilege('authenticated', 'public.playback_grants(text,uuid[])', 'execute')$q$, 'true:false'),
      ('functions', 'owner', 'anon and PUBLIC execute neither', $q$select count(*) from (values ('anon'), ('public')) as r(role_name), (values ('public.can_watch_episode(uuid)'), ('public.playback_grants(text,uuid[])')) as f(fn) where has_function_privilege(r.role_name, f.fn, 'execute')$q$, '0'),
      ('functions', 'owner', 'service_role executes playback_grants', $q$select has_function_privilege('service_role', 'public.playback_grants(text,uuid[])', 'execute')::text$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. Changes mid-run (last: they change what is live)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes', 'owner', 'a ready replacement is put on P1, pending', $q$update public.episodes set pending_video_asset_id = {VR} where id = {P1}$q$, 'rows=1'),
      ('playback_grants', 'service', 'P1 still plays its current video, never the pending one', $q$select (g.video_asset_id = {VP1})::text || ':' || g.provider_asset_id || ':' || array_to_string(g.caption_languages, '+') from public.playback_grants(null, array[{P1}]::uuid[]) g$q$, 'true:rlstest-grants-p1:en+es'),
      ('episode_unlocks', 'owner', 'B is given P2', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({B}, {P2}, {P}, 'gift')$q$, 'rows=1'),
      ('playback_grants', 'service', 'B''s P2 is unlocked now, with its video', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({B}, array[{P2}]::uuid[]) with ordinality as {COLS}$q$, '2:unlocked:video'),
      ('can_watch_episode', 'B', 'and can_watch_episode agrees', $q$select public.can_watch_episode({P2})$q$, 'unlocked'),
      ('entitlements', 'owner', 'S''s plan ends a minute ago', $q$update public.entitlements set expires_at = now() - interval '1 minute' where user_id = {S}$q$, 'rows=1'),
      ('playback_grants', 'service', 'S''s P2 is locked: nothing to sign', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({S}, array[{P2}]::uuid[]) with ordinality as {COLS}$q$, '2:locked:-'),
      ('can_watch_episode', 'S', 'and can_watch_episode agrees', $q$select public.can_watch_episode({P2})$q$, 'locked'),
      ('entitlements', 'owner', 'E''s plan gets no end date', $q$update public.entitlements set expires_at = null where user_id = {E}$q$, 'rows=1'),
      ('playback_grants', 'service', 'E is a member: no end date never ends', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants({E}, array[{P2}]::uuid[]) with ordinality as {COLS}$q$, '2:member:video'),
      ('video_assets', 'owner', 'P1''s video leaves ready', $q$update public.video_assets set status = 'error' where id = {VP1}$q$, 'rows=1'),
      ('playback_grants', 'service', 'P1 is unavailable: nothing to sign', $q$select string_agg({G}, ',' order by g.o) from public.playback_grants(null, array[{P1}]::uuid[]) with ordinality as {COLS}$q$, '1:unavailable:-'),
      ('can_watch_episode', 'A', 'and can_watch_episode agrees', $q$select public.can_watch_episode({P1})$q$, 'unavailable')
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
        when 'A' then json_build_object('sub', viewer_a, 'role', 'authenticated')::text
        when 'B' then json_build_object('sub', viewer_b, 'role', 'authenticated')::text
        when 'S' then json_build_object('sub', subscriber, 'role', 'authenticated')::text
        when 'E' then json_build_object('sub', ended, 'role', 'authenticated')::text
        when 'admin' then json_build_object('sub', admin_id, 'role', 'authenticated', 'metadata', json_build_object('role', 'admin'))::text
        when 'service' then '{"role":"service_role"}'
        when 'owner' then '{}'
        else '{"role":"anon"}'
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

  insert into drama_playback_grants_results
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
from drama_playback_grants_results
order by n;
