-- Verification for the micro-drama viewer rows (migrations 20261202092039 and
-- 20261202092047; the mobile app's prompt D04; architecture § 9.13):
-- watch_progress with its progress clock, follows, viewer_profiles,
-- episode_likes and episode_like_counts, like_count in episodes_catalog,
-- merge_guest_progress() and continue_watching().
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_viewer_rows_rls.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, an
-- entitlement, every progress row, follow, profile, like and count, and the
-- broadcast messages its catalogue writes send. Only the pass/fail report
-- survives, in a temp table that disappears with the session. It reads no
-- real viewer's row: every count is of its own fake ids.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. The fake Clerk ids
-- (user_rlstestView*, letters and digits as entitlements.user_id requires) no
-- real account can have:
--   anon     the guest: no token
--   A, B     two viewers: signed in, no role
--   S        a Talebrim Unlimited subscriber (an active ad_free entitlement)
--   admin    metadata.role = admin
--   service  service_role (the server functions)
--   owner    the migration owner: seeds, writes rows in a chosen order,
--            deletes, inspects
--
-- What it seeds, every slug and vendor id starting "rlstest":
--   series P, published: episodes 1 to 3 live, 4 scheduled for tomorrow, 5
--     live but its video still processing;
--   series Q, published: episodes 1 and 2 live;
--   series D, a draft: one episode with a ready video and a past publish_at.
-- Each live episode plays a ready video_assets row.
--
-- The clock: everything runs in ONE transaction, where now() stands still and
-- clock_timestamp() doesn't. The progress clock writes clock_timestamp() even
-- for the owner, so the script orders rows by the order it writes them, never
-- by setting times.
--
-- Run order: the checks that take something away (a count set to 0, P1's
-- video out of ready, deleting P3 and Q) come last, after every check that
-- needs them.
--
-- A missing precondition (the migrations) raises VF001 and the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement
-- that runs, or "error NNNNN" for one that must be refused: 42501
-- (insufficient privilege, or a row level security violation), 23503 (foreign
-- key), 23505 (unique), 23514 (check), 22023 (an invalid argument).

create temp table drama_viewer_rows_results (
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
  viewer_a constant text := 'user_rlstestViewA';
  viewer_b constant text := 'user_rlstestViewB';
  subscriber constant text := 'user_rlstestViewS';
  admin_id constant text := 'user_rlstestViewAdmin';
  p uuid := gen_random_uuid();
  q uuid := gen_random_uuid();
  d uuid := gen_random_uuid();
  vp1 uuid := gen_random_uuid();
  vp2 uuid := gen_random_uuid();
  vp3 uuid := gen_random_uuid();
  vp4 uuid := gen_random_uuid();
  vp5 uuid := gen_random_uuid();
  vq1 uuid := gen_random_uuid();
  vq2 uuid := gen_random_uuid();
  vd1 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid();
  p2 uuid := gen_random_uuid();
  p3 uuid := gen_random_uuid();
  p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid();
  q1 uuid := gen_random_uuid();
  q2 uuid := gen_random_uuid();
  d1 uuid := gen_random_uuid();
  -- An episode id that exists nowhere, and two taste tag ids.
  nope uuid := gen_random_uuid();
  g1 uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid();
  -- One continue_watching() row as text: the series' letter, the episode to
  -- resume and its position ("-" when caught up), then the last episode.
  cw_fmt text;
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

    if to_regclass('public.watch_progress') is null
      or to_regclass('public.follows') is null
      or to_regclass('public.viewer_profiles') is null
      or to_regclass('public.episode_likes') is null
      or to_regclass('public.episode_like_counts') is null
      or to_regprocedure('public.merge_guest_progress(jsonb)') is null
      or to_regprocedure('public.continue_watching(integer)') is null
      or to_regprocedure('public.set_progress_clock()') is null
      or to_regprocedure('public.count_episode_like()') is null then
      raise exception using errcode = 'VF001', message = 'the viewer rows migrations (20261202092039 and 20261202092047) are not applied';
    end if;

    -- Seeded as the owner, which RLS does not restrict.
    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (p, 'rlstest-viewrows-p', 'rlstest P', 'published', 20, 2),
      (q, 'rlstest-viewrows-q', 'rlstest Q', 'published', 20, 0),
      (d, 'rlstest-viewrows-d', 'rlstest D', 'draft', 20, 1);

    insert into public.video_assets (id, provider, provider_asset_id, status, duration_seconds) values
      (vp1, 'cloudflare_stream', 'rlstest-viewrows-p1', 'ready', 90),
      (vp2, 'cloudflare_stream', 'rlstest-viewrows-p2', 'ready', 90),
      (vp3, 'cloudflare_stream', 'rlstest-viewrows-p3', 'ready', 90),
      (vp4, 'cloudflare_stream', 'rlstest-viewrows-p4', 'ready', 90),
      (vp5, 'cloudflare_stream', 'rlstest-viewrows-p5', 'processing', null),
      (vq1, 'cloudflare_stream', 'rlstest-viewrows-q1', 'ready', 90),
      (vq2, 'cloudflare_stream', 'rlstest-viewrows-q2', 'ready', 90),
      (vd1, 'cloudflare_stream', 'rlstest-viewrows-d1', 'ready', 90);

    insert into public.episodes (id, series_id, number, access, publish_at, video_asset_id) values
      (p1, p, 1, 'free', now() - interval '1 day', vp1),
      (p2, p, 2, 'free', now() - interval '1 day', vp2),
      (p3, p, 3, 'locked', now() - interval '1 day', vp3),
      (p4, p, 4, 'locked', now() + interval '1 day', vp4),
      (p5, p, 5, 'locked', now() - interval '1 day', vp5),
      (q1, q, 1, 'locked', now() - interval '1 day', vq1),
      (q2, q, 2, 'locked', now() - interval '1 day', vq2),
      (d1, d, 1, 'free', now() - interval '1 day', vd1);

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment)
      values (subscriber, 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox');

    cw_fmt := format(
      $f$case c.series_id when %L::uuid then 'P' when %L::uuid then 'Q' when %L::uuid then 'D' else '?' end || ':' || coalesce(c.episode_number::text, '-') || ':' || coalesce(c.position_seconds::text, '-') || ':' || coalesce(c.last_episode_number::text, '-')$f$,
      p, q, d);

    subs := jsonb_build_object(
      '{A}', quote_literal(viewer_a),
      '{B}', quote_literal(viewer_b),
      '{S}', quote_literal(subscriber),
      '{P}', quote_literal(p::text),
      '{Q}', quote_literal(q::text),
      '{D}', quote_literal(d::text),
      '{P1}', quote_literal(p1::text),
      '{P2}', quote_literal(p2::text),
      '{P3}', quote_literal(p3::text),
      '{P4}', quote_literal(p4::text),
      '{P5}', quote_literal(p5::text),
      '{Q1}', quote_literal(q1::text),
      '{Q2}', quote_literal(q2::text),
      '{D1}', quote_literal(d1::text),
      '{VP1}', quote_literal(vp1::text),
      '{NOPE}', quote_literal(nope::text),
      '{G1}', quote_literal(g1::text),
      '{G2}', quote_literal(g2::text),
      '{CW}', cw_fmt
    );

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'P''s live episodes are 1 to 3 (4 is scheduled, 5''s video is processing)', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1,2,3'),
      ('episodes_catalog', 'anon', 'Q''s live episodes are 1 and 2', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {Q}$q$, '1,2'),
      ('episodes_catalog', 'anon', 'D, a draft, has no live episode', $q$select count(*) from public.episodes_catalog where series_id = {D}$q$, '0'),
      ('episodes_catalog', 'anon', 'every live episode starts with like_count 0', $q$select string_agg(like_count::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '0,0,0'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The five tables: grants, policies, keys, indexes, triggers
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all five', $q$select count(*) from pg_class where oid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass) and relrowsecurity$q$, '5'),
      ('tables', 'owner', 'authenticated holds exactly the planned privileges', $q$select string_agg(table_name::text || ':' || privilege_type::text, ',' order by table_name::text collate "C", privilege_type::text collate "C") from information_schema.role_table_grants where table_schema = 'public' and table_name in ('watch_progress', 'follows', 'viewer_profiles', 'episode_likes', 'episode_like_counts') and grantee = 'authenticated'$q$,
        'episode_like_counts:SELECT,episode_likes:DELETE,episode_likes:INSERT,episode_likes:SELECT,follows:DELETE,follows:INSERT,follows:SELECT,follows:UPDATE,viewer_profiles:INSERT,viewer_profiles:SELECT,viewer_profiles:UPDATE,watch_progress:DELETE,watch_progress:INSERT,watch_progress:SELECT,watch_progress:UPDATE'),
      ('tables', 'owner', 'anon and PUBLIC hold nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass) and (a.grantee = 0 or a.grantee = 'anon'::regrole)$q$, '0'),
      ('tables', 'owner', 'service_role keeps select, insert, update and delete on all five', $q$select count(*) from pg_class c where c.oid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass) and has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete')$q$, '5'),

      ('policies', 'owner', 'one policy per planned command, each for authenticated only', $q$select string_agg(tablename::text || '.' || policyname::text || ':' || cmd || ':' || array_to_string(roles, '+'), ',' order by tablename::text collate "C", policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename in ('watch_progress', 'follows', 'viewer_profiles', 'episode_likes', 'episode_like_counts')$q$,
        'episode_like_counts.episode_like_counts_select:SELECT:authenticated,episode_likes.episode_likes_delete:DELETE:authenticated,episode_likes.episode_likes_insert:INSERT:authenticated,episode_likes.episode_likes_select:SELECT:authenticated,follows.follows_delete:DELETE:authenticated,follows.follows_insert:INSERT:authenticated,follows.follows_select:SELECT:authenticated,follows.follows_update:UPDATE:authenticated,viewer_profiles.viewer_profiles_insert:INSERT:authenticated,viewer_profiles.viewer_profiles_select:SELECT:authenticated,viewer_profiles.viewer_profiles_update:UPDATE:authenticated,watch_progress.watch_progress_delete:DELETE:authenticated,watch_progress.watch_progress_insert:INSERT:authenticated,watch_progress.watch_progress_select:SELECT:authenticated,watch_progress.watch_progress_update:UPDATE:authenticated'),
      ('policies', 'owner', 'all 14 policies on the four viewer tables test the caller''s own sub', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('watch_progress', 'follows', 'viewer_profiles', 'episode_likes') and (coalesce(qual, '') || ' ' || coalesce(with_check, '')) like '%auth.jwt()%'$q$, '14'),
      ('policies', 'owner', 'no viewer table has an is_admin() branch', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('watch_progress', 'follows', 'viewer_profiles', 'episode_likes') and (coalesce(qual, '') || ' ' || coalesce(with_check, '')) like '%is_admin%'$q$, '0'),
      ('policies', 'owner', 'a like''s insert tests episodes_catalog', $q$select (with_check like '%episodes_catalog%')::text from pg_policies where schemaname = 'public' and tablename = 'episode_likes' and policyname = 'episode_likes_insert'$q$, 'true'),

      ('keys', 'owner', 'each foreign key, its target, and what deleting or updating the target does', $q$select string_agg(cl.relname::text || '.' || co.conname::text || ':' || fr.relname::text || ':' || co.confdeltype::text || co.confupdtype::text, ',' order by cl.relname::text collate "C", co.conname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_class fr on fr.oid = co.confrelid where co.contype = 'f' and co.conrelid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass)$q$,
        'episode_like_counts.episode_like_counts_episode_id_fkey:episodes:ca,episode_likes.episode_likes_episode_id_series_id_fkey:episodes:cc,episode_likes.episode_likes_series_id_fkey:series:ca,follows.follows_series_id_fkey:series:ca,watch_progress.watch_progress_episode_id_series_id_fkey:episodes:cc,watch_progress.watch_progress_series_id_fkey:series:ca'),
      ('keys', 'owner', 'both pair keys are (episode_id, series_id) against episodes (id, series_id)', $q$select string_agg(co.conname::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum) || '>' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.confkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.confrelid and a.attnum = k.attnum), ',' order by co.conname::text collate "C") from pg_constraint co where co.conname in ('watch_progress_episode_id_series_id_fkey', 'episode_likes_episode_id_series_id_fkey')$q$,
        'episode_likes_episode_id_series_id_fkey:episode_id+series_id>id+series_id,watch_progress_episode_id_series_id_fkey:episode_id+series_id>id+series_id'),
      ('keys', 'owner', 'the primary keys', $q$select string_agg(cl.relname::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum), ',' order by cl.relname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid where co.contype = 'p' and co.conrelid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass)$q$,
        'episode_like_counts:episode_id,episode_likes:user_id+episode_id,follows:user_id+series_id,viewer_profiles:user_id,watch_progress:user_id+episode_id'),

      ('indexes', 'owner', 'watch_progress has its key and four indexes', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename = 'watch_progress'$q$,
        'watch_progress_episode_id_series_id_idx,watch_progress_pkey,watch_progress_series_id_idx,watch_progress_user_id_series_id_idx,watch_progress_user_id_updated_at_idx'),
      ('indexes', 'owner', 'its history index runs newest first', $q$select (pg_get_indexdef('public.watch_progress_user_id_updated_at_idx'::regclass) like '%(user_id, updated_at DESC)%')::text$q$, 'true'),
      ('indexes', 'owner', 'follows has its key and a series index', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename = 'follows'$q$, 'follows_pkey,follows_series_id_idx'),
      ('indexes', 'owner', 'episode_likes has its key and three indexes', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename = 'episode_likes'$q$,
        'episode_likes_episode_id_series_id_idx,episode_likes_pkey,episode_likes_series_id_idx,episode_likes_user_id_series_id_idx'),

      -- tgtype bits: 1 row, 2 before, 4 insert, 8 delete, 16 update.
      ('triggers', 'owner', 'the three triggers, their functions and when they fire', $q$select string_agg(t.tgname::text || ':' || pr.proname::text || ':' || t.tgtype::text, ',' order by t.tgname::text collate "C") from pg_trigger t join pg_proc pr on pr.oid = t.tgfoid where t.tgrelid in ('public.watch_progress'::regclass, 'public.follows'::regclass, 'public.viewer_profiles'::regclass, 'public.episode_likes'::regclass, 'public.episode_like_counts'::regclass) and not t.tgisinternal$q$,
        'episode_likes_count:count_episode_like:13,viewer_profiles_set_updated_at:set_updated_at:19,watch_progress_set_clock:set_progress_clock:23')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. watch_progress: own rows only
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'B', 'B inserts its own row, without a user_id', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 15)$q$, 'rows=1'),
      ('watch_progress', 'A', 'A inserts its own row, without a user_id', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 12)$q$, 'rows=1'),
      ('watch_progress', 'A', 'reads exactly its own row', $q$select string_agg(user_id || ':' || position_seconds, ',') from public.watch_progress$q$, 'user_rlstestViewA:12'),
      ('watch_progress', 'A', 'can''t insert a row as B', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds) values ({B}, {P2}, {P}, 1)$q$, 'error 42501'),
      ('watch_progress', 'A', 'can''t update B''s row', $q$update public.watch_progress set position_seconds = 99 where user_id = {B}$q$, 'rows=0'),
      ('watch_progress', 'A', 'can''t delete B''s row', $q$delete from public.watch_progress where user_id = {B}$q$, 'rows=0'),
      ('watch_progress', 'A', 'can''t hand its row to B', $q$update public.watch_progress set user_id = {B} where user_id = {A}$q$, 'error 42501'),
      ('watch_progress', 'A', 'can''t truncate', $q$truncate public.watch_progress$q$, 'error 42501'),
      ('watch_progress', 'A', 'updates its own row', $q$update public.watch_progress set position_seconds = 14 where episode_id = {P1}$q$, 'rows=1'),
      ('watch_progress', 'B', 'B''s row survives, unchanged', $q$select string_agg(user_id || ':' || position_seconds, ',') from public.watch_progress$q$, 'user_rlstestViewB:15'),
      ('watch_progress', 'S', 'S inserts its own row', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 8)$q$, 'rows=1'),
      ('watch_progress', 'S', 'reads exactly its own row', $q$select string_agg(user_id || ':' || position_seconds, ',') from public.watch_progress$q$, 'user_rlstestViewS:8'),
      ('watch_progress', 'S', 'can''t insert a row as A', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds) values ({A}, {P2}, {P}, 1)$q$, 'error 42501'),
      ('watch_progress', 'S', 'can''t update B''s row', $q$update public.watch_progress set position_seconds = 99 where user_id = {B}$q$, 'rows=0'),
      ('watch_progress', 'anon', 'the guest can''t read (refused)', $q$select count(*) from public.watch_progress$q$, 'error 42501'),
      ('watch_progress', 'anon', 'can''t insert', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 1)$q$, 'error 42501'),
      ('watch_progress', 'anon', 'can''t update', $q$update public.watch_progress set position_seconds = 1$q$, 'error 42501'),
      ('watch_progress', 'anon', 'can''t delete', $q$delete from public.watch_progress$q$, 'error 42501'),
      ('watch_progress', 'admin', 'the admin reads no viewer''s row', $q$select count(*) from public.watch_progress$q$, '0'),
      ('watch_progress', 'admin', 'can''t change A''s row', $q$update public.watch_progress set position_seconds = 1 where user_id = {A}$q$, 'rows=0'),
      ('watch_progress', 'admin', 'can''t delete A''s row', $q$delete from public.watch_progress where user_id = {A}$q$, 'rows=0'),
      ('watch_progress', 'service', 'service_role reads all three', $q$select count(*) from public.watch_progress where user_id in ({A}, {B}, {S})$q$, '3'),
      ('watch_progress', 'S', 'S deletes its own row', $q$delete from public.watch_progress where episode_id = {P1}$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. follows: own rows only
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('follows', 'B', 'B saves P, without a user_id', $q$insert into public.follows (series_id) values ({P})$q$, 'rows=1'),
      ('follows', 'A', 'A saves P, without a user_id', $q$insert into public.follows (series_id) values ({P})$q$, 'rows=1'),
      ('follows', 'A', 'reads exactly its own row', $q$select string_agg(user_id, ',') from public.follows$q$, 'user_rlstestViewA'),
      ('follows', 'A', 'can''t insert a row as B', $q$insert into public.follows (user_id, series_id) values ({B}, {Q})$q$, 'error 42501'),
      ('follows', 'A', 'can''t update B''s row', $q$update public.follows set created_at = now() where user_id = {B}$q$, 'rows=0'),
      ('follows', 'A', 'can''t delete B''s row', $q$delete from public.follows where user_id = {B}$q$, 'rows=0'),
      ('follows', 'A', 'can''t hand its row to B', $q$update public.follows set user_id = {B} where user_id = {A}$q$, 'error 42501'),
      ('follows', 'A', 'can''t truncate', $q$truncate public.follows$q$, 'error 42501'),
      ('follows', 'B', 'B''s row survives', $q$select string_agg(user_id, ',') from public.follows$q$, 'user_rlstestViewB'),
      ('follows', 'S', 'S saves P', $q$insert into public.follows (series_id) values ({P})$q$, 'rows=1'),
      ('follows', 'S', 'reads exactly its own row', $q$select string_agg(user_id, ',') from public.follows$q$, 'user_rlstestViewS'),
      ('follows', 'S', 'can''t delete B''s row', $q$delete from public.follows where user_id = {B}$q$, 'rows=0'),
      ('follows', 'anon', 'the guest can''t read (refused)', $q$select count(*) from public.follows$q$, 'error 42501'),
      ('follows', 'anon', 'can''t insert', $q$insert into public.follows (series_id) values ({P})$q$, 'error 42501'),
      ('follows', 'anon', 'can''t update', $q$update public.follows set created_at = now()$q$, 'error 42501'),
      ('follows', 'anon', 'can''t delete', $q$delete from public.follows$q$, 'error 42501'),
      ('follows', 'admin', 'the admin reads no viewer''s row', $q$select count(*) from public.follows$q$, '0'),
      ('follows', 'admin', 'can''t delete A''s row', $q$delete from public.follows where user_id = {A}$q$, 'rows=0'),
      ('follows', 'service', 'service_role reads all three', $q$select count(*) from public.follows where user_id in ({A}, {B}, {S})$q$, '3'),
      ('follows', 'A', 'saves a draft series: a follow needs no published series', $q$insert into public.follows (series_id) values ({D})$q$, 'rows=1'),
      ('follows', 'A', 'and takes it off again', $q$delete from public.follows where series_id = {D}$q$, 'rows=1'),
      ('follows', 'A', 'saves Q', $q$insert into public.follows (series_id) values ({Q})$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. viewer_profiles: own row only
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('viewer_profiles', 'B', 'B makes its own profile, without a user_id', $q$insert into public.viewer_profiles (taste_tag_ids) values (array[{G1}]::uuid[])$q$, 'rows=1'),
      ('viewer_profiles', 'A', 'A makes its own profile, without a user_id', $q$insert into public.viewer_profiles default values$q$, 'rows=1'),
      ('viewer_profiles', 'A', 'reads exactly its own row', $q$select string_agg(user_id || ':' || cardinality(taste_tag_ids), ',') from public.viewer_profiles$q$, 'user_rlstestViewA:0'),
      ('viewer_profiles', 'A', 'can''t insert a row as B', $q$insert into public.viewer_profiles (user_id) values ({B})$q$, 'error 42501'),
      ('viewer_profiles', 'A', 'can''t update B''s row', $q$update public.viewer_profiles set taste_tag_ids = '{}' where user_id = {B}$q$, 'rows=0'),
      ('viewer_profiles', 'A', 'can''t delete B''s row (no grant)', $q$delete from public.viewer_profiles where user_id = {B}$q$, 'error 42501'),
      ('viewer_profiles', 'A', 'can''t hand its row to B', $q$update public.viewer_profiles set user_id = {B}$q$, 'error 42501'),
      ('viewer_profiles', 'A', 'can''t truncate', $q$truncate public.viewer_profiles$q$, 'error 42501'),
      ('viewer_profiles', 'A', 'can''t delete its own profile', $q$delete from public.viewer_profiles$q$, 'error 42501'),
      ('viewer_profiles', 'A', '51 taste ids are refused', $q$update public.viewer_profiles set taste_tag_ids = array(select gen_random_uuid() from generate_series(1, 51))$q$, 'error 23514'),
      ('viewer_profiles', 'A', '50 are accepted', $q$update public.viewer_profiles set taste_tag_ids = array(select gen_random_uuid() from generate_series(1, 50))$q$, 'rows=1'),
      ('viewer_profiles', 'A', 'an update carrying updated_at succeeds', $q$update public.viewer_profiles set updated_at = '2000-01-01'$q$, 'rows=1'),
      ('viewer_profiles', 'A', 'and ends with the server''s now()', $q$select (updated_at = now())::text || ':' || cardinality(taste_tag_ids) from public.viewer_profiles$q$, 'true:50'),
      ('viewer_profiles', 'B', 'B''s row survives, unchanged', $q$select string_agg(user_id || ':' || cardinality(taste_tag_ids), ',') from public.viewer_profiles$q$, 'user_rlstestViewB:1'),
      ('viewer_profiles', 'anon', 'the guest can''t read (refused)', $q$select count(*) from public.viewer_profiles$q$, 'error 42501'),
      ('viewer_profiles', 'anon', 'can''t insert', $q$insert into public.viewer_profiles default values$q$, 'error 42501'),
      ('viewer_profiles', 'anon', 'can''t update', $q$update public.viewer_profiles set taste_tag_ids = '{}'$q$, 'error 42501'),
      ('viewer_profiles', 'admin', 'the admin reads no viewer''s row', $q$select count(*) from public.viewer_profiles$q$, '0'),
      ('viewer_profiles', 'admin', 'can''t change A''s row', $q$update public.viewer_profiles set taste_tag_ids = '{}' where user_id = {A}$q$, 'rows=0'),
      ('viewer_profiles', 'service', 'service_role reads both', $q$select count(*) from public.viewer_profiles where user_id in ({A}, {B}, {S})$q$, '2')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. The writes the app will send (D21, D22, D25)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'A', 'D21''s progress upsert succeeds', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, duration_seconds, completed) values ({P1}, {P}, 40, 120, false) on conflict (user_id, episode_id) do update set position_seconds = excluded.position_seconds, duration_seconds = excluded.duration_seconds, completed = excluded.completed$q$, 'rows=1'),
      ('watch_progress', 'A', 'and updated A''s row in place', $q$select count(*) || ':' || min(position_seconds) || ':' || min(duration_seconds) || ':' || bool_and(completed) from public.watch_progress where episode_id = {P1}$q$, '1:40:120:false'),
      ('follows', 'A', 'D22''s save, sent again, changes nothing', $q$insert into public.follows (series_id) values ({P}) on conflict (user_id, series_id) do nothing$q$, 'rows=0'),
      ('follows', 'A', 'A still saves P once', $q$select count(*) from public.follows where series_id = {P}$q$, '1'),
      ('viewer_profiles', 'S', 'D25''s profile upsert makes S''s row the first time', $q$insert into public.viewer_profiles (taste_tag_ids) values (array[{G1}]::uuid[]) on conflict (user_id) do update set taste_tag_ids = excluded.taste_tag_ids$q$, 'rows=1'),
      ('viewer_profiles', 'S', 'and changes it the second time', $q$insert into public.viewer_profiles (taste_tag_ids) values (array[{G1}, {G2}]::uuid[]) on conflict (user_id) do update set taste_tag_ids = excluded.taste_tag_ids$q$, 'rows=1'),
      ('viewer_profiles', 'S', 'S holds one row, with both tastes', $q$select string_agg(user_id || ':' || cardinality(taste_tag_ids), ',') from public.viewer_profiles$q$, 'user_rlstestViewS:2')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. The progress clock
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'A', 'an insert carrying updated_at and created_at of 2000-01-01 succeeds', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, updated_at, created_at) values ({P2}, {P}, 5, '2000-01-01', '2000-01-01')$q$, 'rows=1'),
      ('watch_progress', 'A', 'and holds the server''s time in both', $q$select (updated_at >= now() and updated_at <= clock_timestamp() and created_at = updated_at)::text from public.watch_progress where episode_id = {P2}$q$, 'true'),
      ('watch_progress', 'owner', 'remembers its two times', $q$select set_config('viewer_test.created', created_at::text, true) is not null and set_config('viewer_test.updated', updated_at::text, true) is not null from public.watch_progress where user_id = {A} and episode_id = {P2}$q$, 'true'),
      ('watch_progress', 'A', 'an update setting both to 2000-01-01 succeeds', $q$update public.watch_progress set position_seconds = 6, updated_at = '2000-01-01', created_at = '2000-01-01' where episode_id = {P2}$q$, 'rows=1'),
      ('watch_progress', 'A', 'and ends with a later updated_at and the first, server''s, created_at', $q$select (updated_at > current_setting('viewer_test.updated')::timestamptz and created_at = current_setting('viewer_test.created')::timestamptz and created_at >= now())::text from public.watch_progress where episode_id = {P2}$q$, 'true'),
      ('watch_progress', 'owner', 'remembers the new updated_at', $q$select set_config('viewer_test.updated', updated_at::text, true) is not null from public.watch_progress where user_id = {A} and episode_id = {P2}$q$, 'true'),
      ('watch_progress', 'A', 'an upsert setting both from the values succeeds', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, updated_at, created_at) values ({P2}, {P}, 7, '2000-01-01', '2000-01-01') on conflict (user_id, episode_id) do update set position_seconds = excluded.position_seconds, updated_at = excluded.updated_at, created_at = excluded.created_at$q$, 'rows=1'),
      ('watch_progress', 'A', 'and ends with a later updated_at and the first, server''s, created_at', $q$select position_seconds || ':' || (updated_at > current_setting('viewer_test.updated')::timestamptz) || ':' || (created_at = current_setting('viewer_test.created')::timestamptz and created_at >= now()) from public.watch_progress where episode_id = {P2}$q$, '7:true:true'),
      ('watch_progress', 'owner', 'the owner sets both to 2000-01-01', $q$update public.watch_progress set updated_at = '2000-01-01', created_at = '2000-01-01' where user_id = {A} and episode_id = {P2}$q$, 'rows=1'),
      ('watch_progress', 'owner', 'and the clock overwrites the owner too', $q$select (updated_at >= now() and created_at = current_setting('viewer_test.created')::timestamptz and created_at >= now())::text from public.watch_progress where user_id = {A} and episode_id = {P2}$q$, 'true'),
      ('watch_progress', 'A', 'two rows written in one statement', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P3}, {P}, 1), ({Q1}, {Q}, 1)$q$, 'rows=2'),
      ('watch_progress', 'A', 'get distinct times, in the order written', $q$select ((select updated_at from public.watch_progress where episode_id = {P3}) < (select updated_at from public.watch_progress where episode_id = {Q1}))::text$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. Checks and keys
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'A', 'a position of -1 is refused', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({Q2}, {Q}, -1)$q$, 'error 23514'),
      ('watch_progress', 'A', 'a duration of -1 is refused', $q$insert into public.watch_progress (episode_id, series_id, position_seconds, duration_seconds) values ({Q2}, {Q}, 1, -1)$q$, 'error 23514'),
      ('watch_progress', 'A', 'an update to a position of -1 is refused', $q$update public.watch_progress set position_seconds = -1 where episode_id = {P1}$q$, 'error 23514'),
      ('watch_progress', 'A', 'a row naming P''s episode with Q''s series_id is refused', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P4}, {Q}, 1)$q$, 'error 23503'),
      ('watch_progress', 'A', 'a row naming an episode that doesn''t exist is refused', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({NOPE}, {P}, 1)$q$, 'error 23503'),
      ('watch_progress', 'A', 'moving a row to another series is refused', $q$update public.watch_progress set series_id = {Q} where episode_id = {P1}$q$, 'error 23503'),
      ('episode_likes', 'A', 'a like naming P''s episode with Q''s series_id is refused', $q$insert into public.episode_likes (episode_id, series_id) values ({P2}, {Q})$q$, 'error 23503'),
      ('watch_progress', 'A', 'a progress row needs no live episode: a scheduled one lands', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P4}, {P}, 3)$q$, 'rows=1'),
      ('watch_progress', 'A', 'nor a published series: D''s episode lands', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({D1}, {D}, 3)$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. Likes and the count
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episode_likes', 'A', 'A likes P1', $q$insert into public.episode_likes (episode_id, series_id) values ({P1}, {P})$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'P1''s count is 1', $q$select like_count from public.episode_like_counts where episode_id = {P1}$q$, '1'),
      ('episode_likes', 'A', 'a second like of P1 is refused', $q$insert into public.episode_likes (episode_id, series_id) values ({P1}, {P})$q$, 'error 23505'),
      ('episode_likes', 'A', 'D19''s like, sent again, changes nothing', $q$insert into public.episode_likes (episode_id, series_id) values ({P1}, {P}) on conflict (user_id, episode_id) do nothing$q$, 'rows=0'),
      ('episode_like_counts', 'owner', 'and leaves the count at 1', $q$select like_count from public.episode_like_counts where episode_id = {P1}$q$, '1'),
      ('episode_likes', 'A', 'can''t like P4 (scheduled)', $q$insert into public.episode_likes (episode_id, series_id) values ({P4}, {P})$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t like P5 (its video is processing)', $q$insert into public.episode_likes (episode_id, series_id) values ({P5}, {P})$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t like D''s episode (a draft series)', $q$insert into public.episode_likes (episode_id, series_id) values ({D1}, {D})$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t like an episode that doesn''t exist', $q$insert into public.episode_likes (episode_id, series_id) values ({NOPE}, {P})$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t like as B', $q$insert into public.episode_likes (user_id, episode_id, series_id) values ({B}, {P2}, {P})$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t update a like (no grant)', $q$update public.episode_likes set created_at = now()$q$, 'error 42501'),
      ('episode_likes', 'A', 'can''t truncate', $q$truncate public.episode_likes$q$, 'error 42501'),
      ('episode_likes', 'A', 'reads exactly its own like', $q$select string_agg(user_id, ',') from public.episode_likes$q$, 'user_rlstestViewA'),
      ('episode_likes', 'B', 'B likes P1', $q$insert into public.episode_likes (episode_id, series_id) values ({P1}, {P})$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'P1''s count is 2', $q$select like_count from public.episode_like_counts where episode_id = {P1}$q$, '2')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- Every caller reads the same count through the view.
    select checks || jsonb_agg(jsonb_build_object(
             'tbl', 'episodes_catalog',
             'caller', c.caller,
             'check_name', 'reads like_count 2 for P1',
             'sql', $q$select like_count from public.episodes_catalog where id = {P1}$q$,
             'expected', '2')
           order by c.ord)
      into checks
    from (values (1, 'anon'), (2, 'A'), (3, 'B'), (4, 'S'), (5, 'admin'), (6, 'service')) as c(ord, caller);

    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'and 0 for an episode nobody likes', $q$select like_count from public.episodes_catalog where id = {P2}$q$, '0'),
      ('episode_likes', 'A', 'A takes its like back', $q$delete from public.episode_likes where episode_id = {P1}$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'P1''s count is 1', $q$select like_count from public.episode_like_counts where episode_id = {P1}$q$, '1'),
      ('episodes_catalog', 'anon', 'and the view follows', $q$select like_count from public.episodes_catalog where id = {P1}$q$, '1'),
      ('episode_likes', 'A', 'can''t delete B''s like', $q$delete from public.episode_likes where user_id = {B}$q$, 'rows=0'),
      ('episode_likes', 'B', 'B''s like survives', $q$select string_agg(user_id, ',') from public.episode_likes$q$, 'user_rlstestViewB'),
      ('episode_likes', 'anon', 'the guest can''t like', $q$insert into public.episode_likes (episode_id, series_id) values ({P2}, {P})$q$, 'error 42501'),
      ('episode_likes', 'anon', 'can''t read likes', $q$select count(*) from public.episode_likes$q$, 'error 42501'),
      ('episode_likes', 'anon', 'can''t delete', $q$delete from public.episode_likes$q$, 'error 42501'),
      ('episode_likes', 'admin', 'the admin reads no viewer''s like', $q$select count(*) from public.episode_likes$q$, '0'),
      ('episode_likes', 'admin', 'can''t delete B''s like', $q$delete from public.episode_likes where user_id = {B}$q$, 'rows=0'),
      ('episode_likes', 'service', 'service_role reads every like', $q$select count(*) from public.episode_likes where user_id in ({A}, {B}, {S})$q$, '1'),
      ('episode_likes', 'S', 'S likes P2', $q$insert into public.episode_likes (episode_id, series_id) values ({P2}, {P})$q$, 'rows=1'),
      ('episode_likes', 'B', 'B likes P2', $q$insert into public.episode_likes (episode_id, series_id) values ({P2}, {P})$q$, 'rows=1'),
      ('episode_likes', 'A', 'A likes P3', $q$insert into public.episode_likes (episode_id, series_id) values ({P3}, {P})$q$, 'rows=1'),
      ('episode_likes', 'A', 'A likes Q1', $q$insert into public.episode_likes (episode_id, series_id) values ({Q1}, {Q})$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'every count follows its likes; an episode never liked has no row', $q$select string_agg(x.label || ':' || x.n, ',' order by x.label) from (select (case e.series_id when {P} then 'P' else 'Q' end) || e.number as label, coalesce(c.like_count::text, 'none') as n from public.episodes e left join public.episode_like_counts c on c.episode_id = e.id where e.series_id in ({P}, {Q})) x$q$, 'P1:1,P2:2,P3:1,P4:none,P5:none,Q1:1,Q2:none'),
      ('episodes_catalog', 'S', 'and a viewer reads the same through the view', $q$select string_agg(x.label || ':' || x.n, ',' order by x.label) from (select (case series_id when {P} then 'P' else 'Q' end) || number as label, like_count as n from public.episodes_catalog where series_id in ({P}, {Q})) x$q$, 'P1:1,P2:2,P3:1,Q1:1,Q2:0'),

      ('episode_like_counts', 'A', 'a viewer reads no count row directly', $q$select count(*) from public.episode_like_counts$q$, '0'),
      ('episode_like_counts', 'S', 'nor does the subscriber', $q$select count(*) from public.episode_like_counts$q$, '0'),
      ('episode_like_counts', 'anon', 'the guest can''t read the counts (refused)', $q$select count(*) from public.episode_like_counts$q$, 'error 42501'),
      ('episode_like_counts', 'admin', 'the admin reads them', $q$select like_count from public.episode_like_counts where episode_id = {P2}$q$, '2'),
      ('episode_like_counts', 'service', 'service_role reads them', $q$select like_count from public.episode_like_counts where episode_id = {P2}$q$, '2'),
      ('episode_like_counts', 'A', 'a viewer can''t write a count', $q$insert into public.episode_like_counts (episode_id, like_count) values ({P4}, 100)$q$, 'error 42501'),
      ('episode_like_counts', 'A', 'or change one', $q$update public.episode_like_counts set like_count = 100$q$, 'error 42501'),
      ('episode_like_counts', 'admin', 'nor can the admin change one', $q$update public.episode_like_counts set like_count = 100 where episode_id = {P2}$q$, 'error 42501'),
      ('episode_like_counts', 'admin', 'or delete one', $q$delete from public.episode_like_counts where episode_id = {P2}$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 10. The view
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'owner', 'its first nine columns are D03''s, in order', $q$select string_agg(attname::text, ',' order by attnum) from pg_attribute where attrelid = 'public.episodes_catalog'::regclass and attnum between 1 and 9 and not attisdropped$q$, 'id,series_id,number,title,access,duration_seconds,published_at,has_captions,thumbnail_seconds'),
      ('episodes_catalog', 'owner', 'like_count is the tenth, an integer', $q$select attname::text || ':' || format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'public.episodes_catalog'::regclass and attnum = 10 and not attisdropped$q$, 'like_count:integer'),
      ('episodes_catalog', 'owner', 'it still runs as its owner, behind a barrier', $q$select (reloptions @> array['security_invoker=off', 'security_barrier=on'])::text from pg_class where oid = 'public.episodes_catalog'::regclass$q$, 'true'),
      ('episodes_catalog', 'owner', 'anon and authenticated hold SELECT and nothing else; PUBLIC nothing', $q$select string_agg(g, ',' order by g) from (select case when a.grantee = 0 then 'PUBLIC' else a.grantee::regrole::text end || ':' || a.privilege_type as g from pg_class c, aclexplode(c.relacl) a where c.oid = 'public.episodes_catalog'::regclass and (a.grantee = 0 or a.grantee in ('anon'::regrole, 'authenticated'::regrole))) x$q$, 'anon:SELECT,authenticated:SELECT'),
      ('episodes_catalog', 'owner', 'its comment names like_count', $q$select (obj_description('public.episodes_catalog'::regclass, 'pg_class') like '%like_count%')::text$q$, 'true'),
      ('series_catalog', 'owner', 'series_catalog, which reads it, keeps its 22 columns', $q$select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'series_catalog'$q$, '22'),
      ('series_catalog', 'anon', 'and still counts P''s three live episodes', $q$select episode_count from public.series_catalog where id = {P}$q$, '3')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 11. merge_guest_progress()
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'owner', 'A''s rows so far are cleared', $q$delete from public.watch_progress where user_id = {A}$q$, 'rows=6'),
      ('watch_progress', 'A', 'A holds P1 at 50 s', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 50)$q$, 'rows=1'),
      ('watch_progress', 'owner', 'remembers B''s rows', $q$select set_config('viewer_test.b_rows', coalesce((select string_agg(episode_id::text || ':' || position_seconds || ':' || completed || ':' || updated_at::text, ',' order by episode_id) from public.watch_progress where user_id = {B}), 'none'), true) is not null$q$, 'true'),
      ('merge_guest_progress', 'A', 'P2 at 20 s carrying B''s user_id, P1 at 10 s, an unknown episode and a position of "x"', $q$select public.merge_guest_progress(jsonb_build_array(jsonb_build_object('episode_id', {P2}, 'position_seconds', 20, 'duration_seconds', 90, 'completed', false, 'user_id', {B}), jsonb_build_object('episode_id', {P1}, 'position_seconds', 10, 'duration_seconds', 90, 'completed', false), jsonb_build_object('episode_id', {NOPE}, 'position_seconds', 5, 'duration_seconds', null, 'completed', false), jsonb_build_object('episode_id', {P3}, 'position_seconds', 'x', 'duration_seconds', 90, 'completed', false)))::text$q$, '{"skipped": 3, "inserted": 1}'),
      ('merge_guest_progress', 'A', 'P1 stays at 50 s: the server''s row wins', $q$select position_seconds from public.watch_progress where episode_id = {P1}$q$, '50'),
      ('merge_guest_progress', 'A', 'P2 is A''s, at 20 s, with P''s series_id', $q$select (series_id = {P})::text || ':' || position_seconds from public.watch_progress where episode_id = {P2}$q$, 'true:20'),
      ('merge_guest_progress', 'owner', 'the user_id in the row never counted: B has no P2 row', $q$select count(*) from public.watch_progress where user_id = {B} and episode_id = {P2}$q$, '0'),
      ('merge_guest_progress', 'owner', 'B''s rows are untouched', $q$select (coalesce((select string_agg(episode_id::text || ':' || position_seconds || ':' || completed || ':' || updated_at::text, ',' order by episode_id) from public.watch_progress where user_id = {B}), 'none') = current_setting('viewer_test.b_rows'))::text$q$, 'true'),
      ('merge_guest_progress', 'owner', 'nothing landed for the unknown episode or the malformed row', $q$select count(*) from public.watch_progress where user_id = {A} and episode_id in ({NOPE}, {P3})$q$, '0'),
      ('merge_guest_progress', 'A', 'a position of -1 is skipped, not an error', $q$select public.merge_guest_progress(jsonb_build_array(jsonb_build_object('episode_id', {P3}, 'position_seconds', -1, 'duration_seconds', null, 'completed', false)))::text$q$, '{"skipped": 1, "inserted": 0}'),
      ('merge_guest_progress', 'A', 'every other malformed element is skipped too', $q$select public.merge_guest_progress(jsonb_build_array(5, 'x', jsonb_build_array(1), jsonb_build_object('episode_id', 'not-a-uuid', 'position_seconds', 1, 'completed', false), jsonb_build_object('episode_id', {P3}, 'position_seconds', 1, 'duration_seconds', -1, 'completed', false), jsonb_build_object('episode_id', {P3}, 'position_seconds', 1, 'duration_seconds', 'long', 'completed', false), jsonb_build_object('episode_id', {P3}, 'position_seconds', 1, 'completed', 'yes'), jsonb_build_object('episode_id', {P3}, 'position_seconds', 1), jsonb_build_object('position_seconds', 1, 'completed', false), jsonb_build_object('episode_id', 7, 'position_seconds', 1, 'completed', false)))::text$q$, '{"skipped": 10, "inserted": 0}'),
      ('merge_guest_progress', 'A', 'and none of them landed', $q$select count(*) from public.watch_progress where episode_id = {P3}$q$, '0'),
      ('merge_guest_progress', 'A', 'the same episode twice counts once', $q$select public.merge_guest_progress(jsonb_build_array(jsonb_build_object('episode_id', {P3}, 'position_seconds', 7, 'completed', false), jsonb_build_object('episode_id', {P3}, 'position_seconds', 9, 'completed', true)))::text$q$, '{"skipped": 1, "inserted": 1}'),
      ('merge_guest_progress', 'A', 'as its first (newest) element', $q$select position_seconds || ':' || completed from public.watch_progress where episode_id = {P3}$q$, '7:false'),
      ('merge_guest_progress', 'A', 'two rows merged in one call', $q$select public.merge_guest_progress(jsonb_build_array(jsonb_build_object('episode_id', {Q1}, 'position_seconds', 5, 'duration_seconds', 90, 'completed', false), jsonb_build_object('episode_id', {Q2}, 'position_seconds', 90, 'duration_seconds', 90, 'completed', true)))::text$q$, '{"skipped": 0, "inserted": 2}'),
      ('merge_guest_progress', 'A', 'the first in the array has the later updated_at', $q$select ((select updated_at from public.watch_progress where episode_id = {Q1}) > (select updated_at from public.watch_progress where episode_id = {Q2}))::text$q$, 'true'),
      ('merge_guest_progress', 'A', 'episodes that aren''t live still land, as a progress row may', $q$select public.merge_guest_progress(jsonb_build_array(jsonb_build_object('episode_id', {P4}, 'position_seconds', 3, 'completed', false), jsonb_build_object('episode_id', {D1}, 'position_seconds', 3, 'completed', false)))::text$q$, '{"skipped": 0, "inserted": 2}'),
      ('merge_guest_progress', 'A', 'an empty array merges nothing', $q$select public.merge_guest_progress('[]'::jsonb)::text$q$, '{"skipped": 0, "inserted": 0}'),
      ('merge_guest_progress', 'A', 'an object instead of an array raises 22023', $q$select public.merge_guest_progress('{"episode_id": "x"}'::jsonb)::text$q$, 'error 22023'),
      ('merge_guest_progress', 'A', 'null raises 22023', $q$select public.merge_guest_progress(null)::text$q$, 'error 22023'),
      ('merge_guest_progress', 'A', '201 rows raise 22023', $q$select public.merge_guest_progress((select jsonb_agg(jsonb_build_object('episode_id', gen_random_uuid(), 'position_seconds', 1, 'completed', false)) from generate_series(1, 201)))::text$q$, 'error 22023'),
      ('merge_guest_progress', 'A', '200 rows are accepted', $q$select public.merge_guest_progress((select jsonb_agg(jsonb_build_object('episode_id', gen_random_uuid(), 'position_seconds', 1, 'completed', false)) from generate_series(1, 200)))::text$q$, '{"skipped": 200, "inserted": 0}'),
      ('merge_guest_progress', 'anon', 'the guest can''t call it', $q$select public.merge_guest_progress('[]'::jsonb)::text$q$, 'error 42501'),
      ('merge_guest_progress', 'service', 'service_role, with no caller, gets 42501', $q$select public.merge_guest_progress('[]'::jsonb)::text$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 12. continue_watching()
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('watch_progress', 'owner', 'A''s rows so far are cleared', $q$delete from public.watch_progress where user_id = {A}$q$, 'rows=7'),
      ('watch_progress', 'owner', 'A''s rows are written: Q2 completed (Q''s last)', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, duration_seconds, completed) values ({A}, {Q2}, {Q}, 90, 90, true)$q$, 'rows=1'),
      ('watch_progress', 'owner', 'then P2 at 30 s, unfinished', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, duration_seconds, completed) values ({A}, {P2}, {P}, 30, 90, false)$q$, 'rows=1'),
      ('continue_watching', 'A', 'P resumes at episode 2, 30 s; Q comes back caught up (last episode 2); newest first', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:2:30:2,Q:-:-:2'),
      ('continue_watching', 'A', 'its ids and times are the rows''', $q$select bool_and((c.episode_id is null or c.episode_id = (select ec.id from public.episodes_catalog ec where ec.series_id = c.series_id and ec.number = c.episode_number)) and c.last_episode_id = (select ec.id from public.episodes_catalog ec where ec.series_id = c.series_id and ec.number = c.last_episode_number) and c.updated_at = (select w.updated_at from public.watch_progress w where w.episode_id = c.last_episode_id))::text from public.continue_watching() c$q$, 'true'),
      ('watch_progress', 'owner', 'A finishes P2', $q$update public.watch_progress set completed = true where user_id = {A} and episode_id = {P2}$q$, 'rows=1'),
      ('continue_watching', 'A', 'P resumes at episode 3, at 0', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:3:0:2,Q:-:-:2'),
      ('watch_progress', 'owner', 'A finishes P3', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, duration_seconds, completed) values ({A}, {P3}, {P}, 90, 90, true)$q$, 'rows=1'),
      ('continue_watching', 'A', 'P comes back caught up, though 4 (scheduled) and 5 (not ready) exist', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:-:-:3,Q:-:-:2'),
      ('watch_progress', 'owner', 'A has a newer row on D''s episode', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, duration_seconds, completed) values ({A}, {D1}, {D}, 10, 90, false)$q$, 'rows=1'),
      ('continue_watching', 'A', 'which adds no D row', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:-:-:3,Q:-:-:2'),
      ('watch_progress', 'owner', 'and a newer row on P4, which isn''t live', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds, duration_seconds, completed) values ({A}, {P4}, {P}, 10, 90, false)$q$, 'rows=1'),
      ('continue_watching', 'A', 'P''s last episode is still 3', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:-:-:3,Q:-:-:2'),
      ('continue_watching', 'A', 'its ids and times are still the live rows''', $q$select bool_and((c.episode_id is null or c.episode_id = (select ec.id from public.episodes_catalog ec where ec.series_id = c.series_id and ec.number = c.episode_number)) and c.last_episode_id = (select ec.id from public.episodes_catalog ec where ec.series_id = c.series_id and ec.number = c.last_episode_number) and c.updated_at = (select w.updated_at from public.watch_progress w where w.episode_id = c.last_episode_id))::text from public.continue_watching() c$q$, 'true'),
      ('watch_progress', 'owner', 'A watches Q2 again', $q$update public.watch_progress set position_seconds = 85 where user_id = {A} and episode_id = {Q2}$q$, 'rows=1'),
      ('continue_watching', 'A', 'Q is first now: newest first', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'Q:-:-:2,P:-:-:3'),
      ('continue_watching', 'A', 'p_limit 1 gives one row, the newest', $q$select string_agg({CW}, ',') from public.continue_watching(1) c$q$, 'Q:-:-:2'),
      ('continue_watching', 'A', 'p_limit 0 is raised to 1', $q$select count(*) from public.continue_watching(0)$q$, '1'),
      ('continue_watching', 'A', 'a null p_limit means 20', $q$select count(*) from public.continue_watching(null)$q$, '2'),
      ('continue_watching', 'B', 'B sees its own series and none of A''s', $q$select string_agg({CW}, ',' order by c.ordinality) from public.continue_watching() with ordinality as c$q$, 'P:1:15:1'),
      ('continue_watching', 'anon', 'the guest can''t call it', $q$select count(*) from public.continue_watching()$q$, 'error 42501'),
      ('continue_watching', 'service', 'service_role, with no caller, gets no row', $q$select count(*) from public.continue_watching()$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 13. The functions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'merge_guest_progress, continue_watching and count_episode_like are security definer with an empty search_path', $q$select bool_and(pr.prosecdef and pr.proconfig @> array['search_path=""'])::text from pg_proc pr where pr.oid in ('public.merge_guest_progress(jsonb)'::regprocedure, 'public.continue_watching(integer)'::regprocedure, 'public.count_episode_like()'::regprocedure)$q$, 'true'),
      ('functions', 'owner', 'set_progress_clock has an empty search_path and runs as its caller', $q$select (pr.proconfig @> array['search_path=""'] and not pr.prosecdef)::text from pg_proc pr where pr.oid = 'public.set_progress_clock()'::regprocedure$q$, 'true'),
      ('functions', 'owner', 'continue_watching is stable; merge_guest_progress writes', $q$select string_agg(pr.proname::text || ':' || pr.provolatile::text, ',' order by pr.proname::text collate "C") from pg_proc pr where pr.oid in ('public.merge_guest_progress(jsonb)'::regprocedure, 'public.continue_watching(integer)'::regprocedure)$q$, 'continue_watching:s,merge_guest_progress:v'),
      ('functions', 'owner', 'authenticated executes merge_guest_progress and continue_watching', $q$select (has_function_privilege('authenticated', 'public.merge_guest_progress(jsonb)', 'execute') and has_function_privilege('authenticated', 'public.continue_watching(integer)', 'execute'))::text$q$, 'true'),
      ('functions', 'owner', 'anon and PUBLIC execute none of the four', $q$select not bool_or(has_function_privilege(r.role_name, f.fn, 'execute')) from (values ('anon'), ('public')) as r(role_name) cross join (values ('public.merge_guest_progress(jsonb)'), ('public.continue_watching(integer)'), ('public.set_progress_clock()'), ('public.count_episode_like()')) as f(fn)$q$, 'true'),
      ('functions', 'owner', 'authenticated executes neither trigger function', $q$select not (has_function_privilege('authenticated', 'public.set_progress_clock()', 'execute') or has_function_privilege('authenticated', 'public.count_episode_like()', 'execute'))$q$, 'true'),
      ('functions', 'A', 'a viewer can''t call set_progress_clock', $q$select count(*) from (select public.set_progress_clock()) s$q$, 'error 42501'),
      ('functions', 'A', 'or count_episode_like', $q$select count(*) from (select public.count_episode_like()) s$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 14. Taking things away (last: the checks above need everything here)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episode_like_counts', 'owner', 'P2''s count (2) is set to 0', $q$update public.episode_like_counts set like_count = 0 where episode_id = {P2}$q$, 'rows=1'),
      ('episode_likes', 'S', 'S takes its P2 like back', $q$delete from public.episode_likes where episode_id = {P2}$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'the count stays 0, never below', $q$select like_count from public.episode_like_counts where episode_id = {P2}$q$, '0'),

      ('video_assets', 'owner', 'P1''s video is taken out of ready', $q$update public.video_assets set status = 'error' where id = {VP1}$q$, 'rows=1'),
      ('episodes_catalog', 'anon', 'P1 is no longer live', $q$select count(*) from public.episodes_catalog where id = {P1}$q$, '0'),
      ('episode_likes', 'A', 'a like of P1 is refused now', $q$insert into public.episode_likes (episode_id, series_id) values ({P1}, {P})$q$, 'error 42501'),
      ('episode_likes', 'B', 'B can still take its like back', $q$delete from public.episode_likes where episode_id = {P1}$q$, 'rows=1'),
      ('episode_like_counts', 'owner', 'P1''s count is 0', $q$select like_count from public.episode_like_counts where episode_id = {P1}$q$, '0'),
      ('watch_progress', 'A', 'a late progress write for P1 still lands', $q$insert into public.watch_progress (episode_id, series_id, position_seconds) values ({P1}, {P}, 60) on conflict (user_id, episode_id) do update set position_seconds = excluded.position_seconds$q$, 'rows=1'),

      ('episodes', 'owner', 'P3 has a progress row, a like and a count', $q$select (select count(*) from public.watch_progress where episode_id = {P3}) || ':' || (select count(*) from public.episode_likes where episode_id = {P3}) || ':' || (select count(*) from public.episode_like_counts where episode_id = {P3})$q$, '1:1:1'),
      ('episodes', 'owner', 'deleting P3 succeeds', $q$delete from public.episodes where id = {P3}$q$, 'rows=1'),
      ('episodes', 'owner', 'and took its progress, likes and count row with it', $q$select (select count(*) from public.watch_progress where episode_id = {P3}) || ':' || (select count(*) from public.episode_likes where episode_id = {P3}) || ':' || (select count(*) from public.episode_like_counts where episode_id = {P3})$q$, '0:0:0'),

      ('series', 'owner', 'Q has a progress row, a like, a count and a follow', $q$select (select count(*) from public.watch_progress where series_id = {Q}) || ':' || (select count(*) from public.episode_likes where series_id = {Q}) || ':' || (select count(*) from public.episode_like_counts where episode_id in ({Q1}, {Q2})) || ':' || (select count(*) from public.follows where series_id = {Q})$q$, '1:1:1:1'),
      ('series', 'owner', 'deleting series Q succeeds', $q$delete from public.series where id = {Q}$q$, 'rows=1'),
      ('series', 'owner', 'and took them all with its episodes', $q$select (select count(*) from public.watch_progress where series_id = {Q}) || ':' || (select count(*) from public.episode_likes where series_id = {Q}) || ':' || (select count(*) from public.episode_like_counts where episode_id in ({Q1}, {Q2})) || ':' || (select count(*) from public.follows where series_id = {Q})$q$, '0:0:0:0'),
      ('series', 'owner', 'P''s rows are untouched: 4 progress rows, 3 follows', $q$select (select count(*) from public.watch_progress where series_id = {P}) || ':' || (select count(*) from public.follows where series_id = {P})$q$, '4:3')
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

  insert into drama_viewer_rows_results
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
from drama_viewer_rows_results
order by n;
