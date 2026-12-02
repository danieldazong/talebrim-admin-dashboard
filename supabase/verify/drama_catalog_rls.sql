-- Verification for the micro-drama catalogue (migrations 20261202080331,
-- 20261202080338, 20261202080344 and 20261202080350; the mobile app's prompt
-- D03; architecture § 9.13): the six tables, their triggers and access,
-- activity_log's two new columns, the two views, reader_config(), the two
-- buckets and the broadcast.
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_catalog_rls.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, tags, an
-- entitlement, an activity_log entry, storage object rows and the broadcast
-- messages its writes send (Realtime relays only committed messages, so no
-- phone ever receives one). Only the pass/fail report survives, in a temp
-- table that disappears with the session. It reads no real series.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. The fake Clerk ids
-- (user_rlstestCatalog*, letters and digits as entitlements.user_id requires)
-- no real account can have:
--   anon     the guest: no token
--   A, B     two viewers: signed in, no role
--   S        a Talebrim Unlimited subscriber (an active ad_free entitlement)
--   admin    metadata.role = admin
--   service  service_role (the video functions)
--   owner    the migration owner: seeds, ages rows, deletes, inspects
--
-- What it seeds, every slug, title and vendor id starting "rlstest":
--   series P, published, 2 free episodes, carrying tags T1 (a genre), T2 (a
--     trope) and T3 (turned off) at positions 0, 1 and 2, whose own sort runs
--     the other way, so an order by sort would show. Its episodes:
--       1  live; a ready video with English captions, and a replacement
--          still processing; inserted with no access (the trigger decides)
--       2  live; a ready video with no captions; given locked
--       3  a ready video, scheduled for tomorrow; access given as null
--       4  a ready video, a draft (no publish_at)
--       5  live, its video still processing
--       6  live, no video at all
--   series D, a draft, with one live episode on a ready video;
--   series Q, published, with no episode (later, 101 at once);
--   tag T4, joined to P later at T2's position.
--
-- The clock: everything runs in ONE transaction, where now() stands still,
-- so "updated_at moves" is proven by an update that tries to keep its own
-- value and finds the trigger's now() instead.
--
-- The broadcast checks need today's partition of realtime.messages, which
-- Realtime makes only while a client is connected (it runs about three days
-- ahead of the last connection). Without it a check says "none live" and
-- passes, so the report says what it could not test.
--
-- A missing precondition (the migrations, app_config's row, the buckets)
-- raises VF001 and the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement
-- that runs, or "error NNNNN" for one that must be refused: 42501
-- (insufficient privilege, or a row level security violation), 23502 (not
-- null), 23503 (foreign key), 23505 (unique), 23514 (check), 22P02 (a value
-- outside an enum).

create temp table drama_catalog_results (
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
  viewer_a constant text := 'user_rlstestCatalogA';
  viewer_b constant text := 'user_rlstestCatalogB';
  subscriber constant text := 'user_rlstestCatalogS';
  admin_id constant text := 'user_rlstestCatalogAdmin';
  p uuid := gen_random_uuid();
  d uuid := gen_random_uuid();
  q uuid := gen_random_uuid();
  xs uuid := gen_random_uuid();
  ax uuid := gen_random_uuid();
  axe uuid := gen_random_uuid();
  axt uuid := gen_random_uuid();
  sx uuid := gen_random_uuid();
  sxe uuid := gen_random_uuid();
  sxt uuid := gen_random_uuid();
  sv uuid := gen_random_uuid();
  t1 uuid := gen_random_uuid();
  t2 uuid := gen_random_uuid();
  t3 uuid := gen_random_uuid();
  t4 uuid := gen_random_uuid();
  v1 uuid := gen_random_uuid();
  v1b uuid := gen_random_uuid();
  v2 uuid := gen_random_uuid();
  v3 uuid := gen_random_uuid();
  v4 uuid := gen_random_uuid();
  v5 uuid := gen_random_uuid();
  vd uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid();
  e2 uuid := gen_random_uuid();
  e3 uuid := gen_random_uuid();
  e4 uuid := gen_random_uuid();
  e5 uuid := gen_random_uuid();
  e6 uuid := gen_random_uuid();
  ed uuid := gen_random_uuid();
  xe1 uuid := gen_random_uuid();
  xe3 uuid := gen_random_uuid();
  xe4 uuid := gen_random_uuid();
  live boolean;
  tags12 jsonb;
  -- Records which drama_catalog messages exist, so the next check counts only
  -- the ones a write sent after it.
  mark_sql constant text := $q$select set_config('drama_test.seen', coalesce((select string_agg(m.id::text, ',') from realtime.messages m where m.topic = 'drama_catalog'), ''), true) is not null$q$;
  -- The messages sent since the mark that name any of %1$s: how many, and
  -- whether every one is a catalog_changed broadcast on the private topic
  -- whose payload, less the id realtime.send() adds, is exactly %2$s.
  sent_tpl constant text := $q$select count(*) || ':' || coalesce(bool_and((m.payload - 'id') = %2$s and m.event = 'catalog_changed' and m.private and m.extension = 'broadcast')::text, 'none') from realtime.messages m where m.topic = 'drama_catalog' and not (m.id::text = any (string_to_array(current_setting('drama_test.seen'), ','))) and (m.payload -> 'series_ids') ?| %1$s $q$;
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

    if to_regclass('public.series') is null
      or to_regclass('public.episodes') is null
      or to_regclass('public.video_assets') is null
      or to_regclass('public.tags') is null
      or to_regclass('public.series_tags') is null
      or to_regclass('public.app_config') is null
      or to_regclass('public.episodes_catalog') is null
      or to_regclass('public.series_catalog') is null
      or to_regprocedure('public.reader_config()') is null
      or to_regprocedure('public.broadcast_series_change()') is null then
      raise exception using errcode = 'VF001', message = 'the catalogue migrations (20261202080331 to 20261202080350) are not applied';
    end if;

    if not exists (select 1 from public.app_config where id = 1) then
      raise exception using errcode = 'VF001', message = 'needs app_config''s row (id 1)';
    end if;

    if (select count(*) from storage.buckets where id in ('posters', 'captions')) <> 2 then
      raise exception using errcode = 'VF001', message = 'needs the posters and captions buckets';
    end if;

    -- realtime.messages' rows are dated by the UTC wall clock (inserted_at),
    -- and a day's partition exists only once a client connected near that day.
    live := to_regclass(format('realtime.messages_%s', to_char(timezone('utc', clock_timestamp()), 'YYYY_MM_DD'))) is not null;

    -- Seeded as the owner, which RLS does not restrict.
    insert into public.tags (id, slug, label, kind, sort, is_active) values
      (t1, 'rlstest_genre', 'rlstest genre', 'genre', 20, true),
      (t2, 'rlstest_trope', 'rlstest trope', 'trope', 10, true),
      (t3, 'rlstest_off', 'rlstest off', 'genre', 0, false),
      (t4, 'rlstest_four', 'rlstest four', 'trope', 5, true);

    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (p, 'rlstest-p', 'rlstest P', 'published', 20, 2),
      (d, 'rlstest-d', 'rlstest D', 'draft', 20, 2),
      (q, 'rlstest-q', 'rlstest Q', 'published', 20, 0);

    insert into public.series_tags (series_id, tag_id, position) values
      (p, t1, 0),
      (p, t2, 1),
      (p, t3, 2);

    insert into public.video_assets (id, provider, provider_asset_id, status, duration_seconds, caption_languages) values
      (v1, 'cloudflare_stream', 'rlstest-v1', 'ready', 95.5, '{en}'),
      (v1b, 'cloudflare_stream', 'rlstest-v1b', 'processing', null, '{}'),
      (v2, 'cloudflare_stream', 'rlstest-v2', 'ready', 120, '{}'),
      (v3, 'cloudflare_stream', 'rlstest-v3', 'ready', 60, '{}'),
      (v4, 'cloudflare_stream', 'rlstest-v4', 'ready', 60, '{}'),
      (v5, 'cloudflare_stream', 'rlstest-v5', 'processing', null, '{}'),
      (vd, 'cloudflare_stream', 'rlstest-vd', 'ready', 60, '{}');

    -- Episode 1 names no access at all: episodes_set_access decides it.
    insert into public.episodes (id, series_id, number, publish_at, video_asset_id, pending_video_asset_id)
      values (e1, p, 1, now() - interval '1 day', v1, v1b);
    -- Episode 3 names its access as null: the trigger fills that too.
    insert into public.episodes (id, series_id, number, access, publish_at, video_asset_id) values
      (e2, p, 2, 'locked', now() - interval '2 hours', v2),
      (e3, p, 3, null, now() + interval '1 day', v3),
      (e4, p, 4, 'locked', null, v4),
      (e5, p, 5, 'locked', now() - interval '1 hour', v5),
      (e6, p, 6, 'locked', now() - interval '1 hour', null),
      (ed, d, 1, 'free', now() - interval '1 day', vd);

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment)
      values (subscriber, 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox');

    tags12 := jsonb_build_array(
      jsonb_build_object('id', t1, 'slug', 'rlstest_genre', 'label', 'rlstest genre', 'kind', 'genre', 'sort', 20),
      jsonb_build_object('id', t2, 'slug', 'rlstest_trope', 'label', 'rlstest trope', 'kind', 'trope', 'sort', 10)
    );

    subs := jsonb_build_object(
      '{A}', quote_literal(viewer_a),
      '{ADMIN}', quote_literal(admin_id),
      '{P}', quote_literal(p::text),
      '{D}', quote_literal(d::text),
      '{Q}', quote_literal(q::text),
      '{X}', quote_literal(xs::text),
      '{AX}', quote_literal(ax::text),
      '{AXE}', quote_literal(axe::text),
      '{AXT}', quote_literal(axt::text),
      '{SX}', quote_literal(sx::text),
      '{SXE}', quote_literal(sxe::text),
      '{SXT}', quote_literal(sxt::text),
      '{SV}', quote_literal(sv::text),
      '{T1}', quote_literal(t1::text),
      '{T2}', quote_literal(t2::text),
      '{T3}', quote_literal(t3::text),
      '{T4}', quote_literal(t4::text),
      '{V1}', quote_literal(v1::text),
      '{V1B}', quote_literal(v1b::text),
      '{V2}', quote_literal(v2::text),
      '{V3}', quote_literal(v3::text),
      '{V5}', quote_literal(v5::text),
      '{E1}', quote_literal(e1::text),
      '{E2}', quote_literal(e2::text),
      '{E3}', quote_literal(e3::text),
      '{E4}', quote_literal(e4::text),
      '{E6}', quote_literal(e6::text),
      '{XE1}', quote_literal(xe1::text),
      '{XE3}', quote_literal(xe3::text),
      '{XE4}', quote_literal(xe4::text),
      '{TAGS12}', quote_literal(tags12::text),
      '{POSTER}', quote_literal(p::text || '/rlstest.webp'),
      '{CAPTION}', quote_literal(v1::text || '/en.vtt')
    );

    -- -----------------------------------------------------------------------
    -- 1. The seeds, and what the triggers made of them
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes', 'owner', 'episode 1, inserted with no access, is free (free count 2)', $q$select access from public.episodes where id = {E1}$q$, 'free'),
      ('episodes', 'owner', 'episode 3, inserted with an explicit null, is locked', $q$select access from public.episodes where id = {E3}$q$, 'locked'),
      ('episodes', 'owner', 'episode 2, given locked inside the free count, stays locked', $q$select access from public.episodes where id = {E2}$q$, 'locked'),
      ('series', 'owner', 'P, inserted as published, is stamped published_at', $q$select count(*) from public.series where id = {P} and published_at = now()$q$, '1'),
      ('series', 'owner', 'D, a draft, has no published_at', $q$select count(*) from public.series where id = {D} and published_at is null$q$, '1'),
      ('storage', 'owner', 'an object row is seeded in each bucket', $q$insert into storage.objects (bucket_id, name) values ('posters', {POSTER}), ('captions', {CAPTION})$q$, 'rows=2')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The six tables: viewers read and write none of it, guests touch none
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(jsonb_build_object(
             'tbl', m.tbl,
             'caller', c.caller,
             'check_name', m.check_name,
             'sql', m.sql,
             'expected', case when c.caller = 'anon' then 'error 42501' else m.viewer_expected end)
           order by c.ord, m.ord)
      into checks
    from (values (1, 'A'), (2, 'B'), (3, 'S'), (4, 'anon')) as c(ord, caller)
    cross join (select row_number() over () as ord, v.* from (values
      ('series', 'select (reads nothing)', $q$select count(*) from public.series$q$, '0'),
      ('series', 'insert (refused)', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('rlstest-viewer', 'rlstest viewer', 20, 2)$q$, 'error 42501'),
      ('series', 'update (changes nothing)', $q$update public.series set title = 'rlstest changed' where id = {P}$q$, 'rows=0'),
      ('series', 'delete (removes nothing)', $q$delete from public.series where id = {P}$q$, 'rows=0'),
      ('series', 'truncate (refused)', $q$truncate public.series$q$, 'error 42501'),
      ('episodes', 'select (reads nothing)', $q$select count(*) from public.episodes$q$, '0'),
      ('episodes', 'insert (refused)', $q$insert into public.episodes (series_id, number) values ({P}, 99)$q$, 'error 42501'),
      ('episodes', 'update (changes nothing)', $q$update public.episodes set title = 'rlstest changed' where series_id = {P}$q$, 'rows=0'),
      ('episodes', 'delete (removes nothing)', $q$delete from public.episodes where series_id = {P}$q$, 'rows=0'),
      ('episodes', 'truncate (refused)', $q$truncate public.episodes$q$, 'error 42501'),
      ('video_assets', 'select (reads nothing)', $q$select count(*) from public.video_assets$q$, '0'),
      ('video_assets', 'insert (refused)', $q$insert into public.video_assets (provider, provider_asset_id) values ('cloudflare_stream', 'rlstest-viewer')$q$, 'error 42501'),
      ('video_assets', 'update (refused: no grant)', $q$update public.video_assets set status = 'error' where id = {V1}$q$, 'error 42501'),
      ('video_assets', 'delete (refused: no grant)', $q$delete from public.video_assets where id = {V5}$q$, 'error 42501'),
      ('video_assets', 'truncate (refused)', $q$truncate public.video_assets$q$, 'error 42501'),
      ('tags', 'select (reads nothing)', $q$select count(*) from public.tags$q$, '0'),
      ('tags', 'insert (refused)', $q$insert into public.tags (slug, label, kind) values ('rlstest_viewer', 'rlstest viewer', 'genre')$q$, 'error 42501'),
      ('tags', 'update (changes nothing)', $q$update public.tags set label = 'rlstest changed' where id = {T1}$q$, 'rows=0'),
      ('tags', 'delete (removes nothing)', $q$delete from public.tags where id = {T3}$q$, 'rows=0'),
      ('tags', 'truncate (refused)', $q$truncate public.tags$q$, 'error 42501'),
      ('series_tags', 'select (reads nothing)', $q$select count(*) from public.series_tags$q$, '0'),
      ('series_tags', 'insert (refused)', $q$insert into public.series_tags (series_id, tag_id, position) values ({D}, {T1}, 0)$q$, 'error 42501'),
      ('series_tags', 'update (changes nothing)', $q$update public.series_tags set position = 9 where series_id = {P}$q$, 'rows=0'),
      ('series_tags', 'delete (removes nothing)', $q$delete from public.series_tags where series_id = {P}$q$, 'rows=0'),
      ('series_tags', 'truncate (refused)', $q$truncate public.series_tags$q$, 'error 42501'),
      ('app_config', 'select (reads nothing)', $q$select count(*) from public.app_config$q$, '0'),
      ('app_config', 'insert (refused: no grant)', $q$insert into public.app_config (id, default_free_episodes, default_coins_per_episode, poster_cdn_domain, social_proof) values (1, 0, 1, 'rlstest', '{}')$q$, 'error 42501'),
      ('app_config', 'update (changes nothing)', $q$update public.app_config set default_coins_per_episode = 1$q$, 'rows=0'),
      ('app_config', 'delete (refused: no grant)', $q$delete from public.app_config$q$, 'error 42501'),
      ('app_config', 'truncate (refused)', $q$truncate public.app_config$q$, 'error 42501')
    ) as v(tbl, check_name, sql, viewer_expected)) m;

    -- -----------------------------------------------------------------------
    -- 3. Grants, the admin, and service_role
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all six', $q$select count(*) from pg_class where oid in ('public.series'::regclass, 'public.episodes'::regclass, 'public.video_assets'::regclass, 'public.tags'::regclass, 'public.series_tags'::regclass, 'public.app_config'::regclass) and relrowsecurity$q$, '6'),
      ('tables', 'owner', 'authenticated holds exactly the planned privileges', $q$select string_agg(table_name::text || ':' || privilege_type, ',' order by table_name::text, privilege_type) from information_schema.role_table_grants where table_schema = 'public' and table_name in ('series', 'episodes', 'video_assets', 'tags', 'series_tags', 'app_config') and grantee = 'authenticated'$q$,
        'app_config:SELECT,app_config:UPDATE,episodes:DELETE,episodes:INSERT,episodes:SELECT,episodes:UPDATE,series:DELETE,series:INSERT,series:SELECT,series:UPDATE,series_tags:DELETE,series_tags:INSERT,series_tags:SELECT,series_tags:UPDATE,tags:DELETE,tags:INSERT,tags:SELECT,tags:UPDATE,video_assets:SELECT'),
      ('tables', 'owner', 'anon and PUBLIC hold nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ('public.series'::regclass, 'public.episodes'::regclass, 'public.video_assets'::regclass, 'public.tags'::regclass, 'public.series_tags'::regclass, 'public.app_config'::regclass) and (a.grantee = 0 or a.grantee = 'anon'::regrole)$q$, '0'),

      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true'),
      ('series', 'admin', 'reads both seeded series, the draft included', $q$select count(*) from public.series where id in ({P}, {D})$q$, '2'),
      ('episodes', 'admin', 'reads all seven seeded episodes, draft and scheduled ones included', $q$select count(*) from public.episodes where series_id in ({P}, {D})$q$, '7'),
      ('video_assets', 'admin', 'reads all seven seeded videos', $q$select count(*) from public.video_assets where provider_asset_id like 'rlstest-%'$q$, '7'),
      ('tags', 'admin', 'reads the seeded tags, the turned-off one included', $q$select count(*) from public.tags where id in ({T1}, {T2}, {T3}, {T4})$q$, '4'),
      ('series_tags', 'admin', 'reads P''s three tag rows', $q$select count(*) from public.series_tags where series_id = {P}$q$, '3'),
      ('app_config', 'admin', 'reads the one row', $q$select count(*) from public.app_config$q$, '1'),
      ('series', 'admin', 'inserts a series', $q$insert into public.series (id, slug, title, coins_per_episode, free_episode_count) values ({AX}, 'rlstest-admin', 'rlstest admin', 20, 10)$q$, 'rows=1'),
      ('series', 'admin', 'updates it', $q$update public.series set logline = 'rlstest' where id = {AX}$q$, 'rows=1'),
      ('episodes', 'admin', 'inserts an episode in it', $q$insert into public.episodes (id, series_id, number) values ({AXE}, {AX}, 1)$q$, 'rows=1'),
      ('episodes', 'admin', 'updates the episode', $q$update public.episodes set title = 'rlstest' where id = {AXE}$q$, 'rows=1'),
      ('tags', 'admin', 'inserts a tag', $q$insert into public.tags (id, slug, label, kind) values ({AXT}, 'rlstest_admin', 'rlstest admin', 'trope')$q$, 'rows=1'),
      ('tags', 'admin', 'updates the tag', $q$update public.tags set sort = 3 where id = {AXT}$q$, 'rows=1'),
      ('series_tags', 'admin', 'inserts a series_tags row', $q$insert into public.series_tags (series_id, tag_id, position) values ({AX}, {AXT}, 0)$q$, 'rows=1'),
      ('series_tags', 'admin', 'updates the series_tags row', $q$update public.series_tags set position = 1 where series_id = {AX}$q$, 'rows=1'),
      ('series_tags', 'admin', 'deletes the series_tags row', $q$delete from public.series_tags where series_id = {AX}$q$, 'rows=1'),
      ('tags', 'admin', 'deletes the tag', $q$delete from public.tags where id = {AXT}$q$, 'rows=1'),
      ('episodes', 'admin', 'deletes the episode', $q$delete from public.episodes where id = {AXE}$q$, 'rows=1'),
      ('series', 'admin', 'deletes the series', $q$delete from public.series where id = {AX}$q$, 'rows=1'),
      ('video_assets', 'admin', 'cannot insert a video', $q$insert into public.video_assets (provider, provider_asset_id) values ('cloudflare_stream', 'rlstest-admin')$q$, 'error 42501'),
      ('video_assets', 'admin', 'cannot update a video', $q$update public.video_assets set thumbnail_seconds = 2 where id = {V1}$q$, 'error 42501'),
      ('video_assets', 'admin', 'cannot delete a video', $q$delete from public.video_assets where id = {V5}$q$, 'error 42501'),
      ('app_config', 'admin', 'updates the one row', $q$update public.app_config set min_supported_app_version = min_supported_app_version where id = 1$q$, 'rows=1'),
      ('app_config', 'admin', 'cannot insert a row', $q$insert into public.app_config (id, default_free_episodes, default_coins_per_episode, poster_cdn_domain, social_proof) values (2, 10, 20, 'rlstest', '{}')$q$, 'error 42501'),
      ('app_config', 'admin', 'cannot delete the row', $q$delete from public.app_config$q$, 'error 42501'),
      ('series', 'admin', 'cannot truncate', $q$truncate public.series$q$, 'error 42501'),

      ('video_assets', 'service', 'service_role inserts a video', $q$insert into public.video_assets (id, provider, provider_asset_id) values ({SV}, 'cloudflare_stream', 'rlstest-service')$q$, 'rows=1'),
      ('video_assets', 'service', 'updates it', $q$update public.video_assets set status = 'processing' where id = {SV}$q$, 'rows=1'),
      ('series', 'service', 'inserts a series', $q$insert into public.series (id, slug, title, coins_per_episode, free_episode_count) values ({SX}, 'rlstest-service', 'rlstest service', 20, 10)$q$, 'rows=1'),
      ('episodes', 'service', 'inserts an episode waiting on that video', $q$insert into public.episodes (id, series_id, number, pending_video_asset_id) values ({SXE}, {SX}, 1, {SV})$q$, 'rows=1'),
      ('tags', 'service', 'inserts a tag', $q$insert into public.tags (id, slug, label, kind) values ({SXT}, 'rlstest_service', 'rlstest service', 'genre')$q$, 'rows=1'),
      ('series_tags', 'service', 'inserts a series_tags row', $q$insert into public.series_tags (series_id, tag_id, position) values ({SX}, {SXT}, 0)$q$, 'rows=1'),
      ('app_config', 'service', 'updates the one row', $q$update public.app_config set min_supported_app_version = min_supported_app_version where id = 1$q$, 'rows=1'),
      ('series', 'service', 'deletes the series', $q$delete from public.series where id = {SX}$q$, 'rows=1'),
      ('episodes', 'service', 'its episode went with it', $q$select count(*) from public.episodes where id = {SXE}$q$, '0'),
      ('tags', 'service', 'deletes the tag (its series_tags row went with the series)', $q$delete from public.tags where id = {SXT}$q$, 'rows=1'),
      ('video_assets', 'service', 'deletes the video', $q$delete from public.video_assets where id = {SV}$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. activity_log's two new columns (deleting P, in section 11, empties them)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('activity_log', 'owner', 'gained series_id and episode_id, nullable uuids', $q$select string_agg(column_name::text || ':' || data_type || ':' || is_nullable, ',' order by column_name::text) from information_schema.columns where table_schema = 'public' and table_name = 'activity_log' and column_name in ('series_id', 'episode_id')$q$, 'episode_id:uuid:YES,series_id:uuid:YES'),
      ('activity_log', 'owner', 'whose foreign keys set null on delete', $q$select string_agg(conname || ':' || confrelid::regclass::text || ':' || confdeltype::text, ',' order by conname) from pg_constraint where conrelid = 'public.activity_log'::regclass and conname in ('activity_log_series_id_fkey', 'activity_log_episode_id_fkey')$q$, 'activity_log_episode_id_fkey:episodes:n,activity_log_series_id_fkey:series:n'),
      ('activity_log', 'owner', 'both are indexed', $q$select count(*) from pg_indexes where schemaname = 'public' and tablename = 'activity_log' and indexname in ('activity_log_series_id_idx', 'activity_log_episode_id_idx')$q$, '2'),
      ('activity_log', 'owner', 'book_id and chapter_id are as they were', $q$select string_agg(conname || ':' || confrelid::regclass::text || ':' || confdeltype::text, ',' order by conname) from pg_constraint where conrelid = 'public.activity_log'::regclass and conname in ('activity_log_book_id_fkey', 'activity_log_chapter_id_fkey')$q$, 'activity_log_book_id_fkey:books:n,activity_log_chapter_id_fkey:chapters:n'),
      ('activity_log', 'owner', 'its policies are as they were: admins read and insert, nothing else', $q$select string_agg(policyname || ':' || cmd || ':' || coalesce(qual, with_check), ',' order by policyname) from pg_policies where schemaname = 'public' and tablename = 'activity_log'$q$, 'activity_log_insert:INSERT:is_admin(),activity_log_select:SELECT:is_admin()'),
      ('activity_log', 'admin', 'inserts an entry naming P and its episode 1', $q$insert into public.activity_log (actor_id, message, series_id, episode_id) values ({ADMIN}, 'rlstest entry', {P}, {E1})$q$, 'rows=1'),
      ('activity_log', 'admin', 'reads it back', $q$select count(*) from public.activity_log where message = 'rlstest entry' and series_id = {P} and episode_id = {E1}$q$, '1'),
      ('activity_log', 'A', 'a viewer reads no entry', $q$select count(*) from public.activity_log where message = 'rlstest entry'$q$, '0'),
      ('activity_log', 'A', 'and cannot insert one', $q$insert into public.activity_log (actor_id, message, series_id) values ({A}, 'rlstest viewer', {P})$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. The views, the same for the guest, a viewer, the subscriber and the admin
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(jsonb_build_object(
             'tbl', m.tbl, 'caller', c.caller, 'check_name', m.check_name, 'sql', m.sql, 'expected', m.expected)
           order by m.ord, c.ord)
      into checks
    from (values (1, 'anon'), (2, 'A'), (3, 'S'), (4, 'admin')) as c(ord, caller)
    cross join (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'lists P''s live episodes, 1 and 2 only (1 while its replacement processes)', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1,2'),
      ('episodes_catalog', 'never lists the draft series'' episode', $q$select count(*) from public.episodes_catalog where series_id = {D}$q$, '0'),
      ('episodes_catalog', 'has_captions is true for 1, false for 2', $q$select string_agg(number || ':' || has_captions, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1:true,2:false'),
      ('episodes_catalog', 'published_at is the episode''s publish_at', $q$select count(*) from public.episodes_catalog where series_id = {P} and ((number = 1 and published_at = now() - interval '1 day') or (number = 2 and published_at = now() - interval '2 hours'))$q$, '2'),
      ('episodes_catalog', 'shows access, duration and the thumbnail second', $q$select string_agg(number || ':' || access || ':' || duration_seconds || ':' || thumbnail_seconds, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1:free:95.5:1,2:locked:120:1'),
      ('series_catalog', 'lists P', $q$select count(*) from public.series_catalog where id = {P}$q$, '1'),
      ('series_catalog', 'never lists the draft D', $q$select count(*) from public.series_catalog where id = {D}$q$, '0'),
      ('series_catalog', 'counts P''s live episodes (2), the free ones (1) and the latest (episode 2)', $q$select episode_count || '/' || free_episode_count || '/' || (latest_episode_at = now() - interval '2 hours') from public.series_catalog where id = {P}$q$, '2/1/true'),
      ('series_catalog', 'tags holds T1 then T2, with id, slug, label, kind and sort, never T3', $q$select tags = {TAGS12}::jsonb from public.series_catalog where id = {P}$q$, 'true'),
      ('series_catalog', 'carries P''s first publish time', $q$select count(*) from public.series_catalog where id = {P} and published_at = now()$q$, '1')
    ) as v(tbl, check_name, sql, expected)) m;

    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('series_catalog', 'A', 'a published series with no live episode shows, with 0 episodes and no tags', $q$select episode_count || '/' || free_episode_count || '/' || coalesce(latest_episode_at::text, 'null') || '/' || tags from public.series_catalog where id = {Q}$q$, '0/0/null/[]'),

      ('episodes_catalog', 'owner', 'its first nine columns are D03''s, in order', $q$select string_agg(column_name::text, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'episodes_catalog' and ordinal_position <= 9$q$, 'id,series_id,number,title,access,duration_seconds,published_at,has_captions,thumbnail_seconds'),
      ('series_catalog', 'owner', 'its 22 columns are D03''s, in order', $q$select string_agg(column_name::text, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'series_catalog'$q$, 'id,slug,title,logline,synopsis,maturity,poster_path,poster_width,poster_height,coins_per_episode,release_status,original_language,is_dubbed,audio_language,feature_rank,published_at,created_at,updated_at,tags,episode_count,free_episode_count,latest_episode_at'),
      ('series_catalog', 'owner', 'has no status or production_type', $q$select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'series_catalog' and column_name in ('status', 'production_type')$q$, '0'),
      ('views', 'owner', 'no column of either view names a vendor id', $q$select count(*) from information_schema.columns where table_schema = 'public' and table_name in ('series_catalog', 'episodes_catalog') and (column_name like 'provider%' or column_name like '%video_asset%' or column_name like 'download%')$q$, '0'),
      ('views', 'owner', 'both run as their owner, behind a barrier', $q$select count(*) from pg_class where oid in ('public.series_catalog'::regclass, 'public.episodes_catalog'::regclass) and reloptions @> array['security_invoker=off', 'security_barrier=on']$q$, '2'),
      ('views', 'owner', 'anon and authenticated hold SELECT and nothing else; PUBLIC nothing', $q$select string_agg(g, ',' order by g) from (select c.relname || ':' || case when a.grantee = 0 then 'PUBLIC' else a.grantee::regrole::text end || ':' || a.privilege_type as g from pg_class c, aclexplode(c.relacl) a where c.oid in ('public.series_catalog'::regclass, 'public.episodes_catalog'::regclass) and (a.grantee = 0 or a.grantee in ('anon'::regrole, 'authenticated'::regrole))) s$q$, 'episodes_catalog:anon:SELECT,episodes_catalog:authenticated:SELECT,series_catalog:anon:SELECT,series_catalog:authenticated:SELECT'),

      -- A plan changes nothing
      ('views', 'S', 'remembers what the subscriber sees', $q$select set_config('drama_test.s_counts', (select count(*) from public.episodes_catalog)::text || '/' || (select count(*) from public.series_catalog)::text, true) is not null$q$, 'true'),
      ('views', 'A', 'a viewer sees exactly as many episodes and series as the subscriber', $q$select ((select count(*) from public.episodes_catalog)::text || '/' || (select count(*) from public.series_catalog)::text) = current_setting('drama_test.s_counts')$q$, 'true'),

      -- A scheduled episode goes live when its time passes
      ('episodes', 'owner', 'episode 3''s publish_at moves to a second ago', $q$update public.episodes set publish_at = now() - interval '1 second' where id = {E3}$q$, 'rows=1'),
      ('episodes_catalog', 'anon', 'now lists it', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1,2,3'),
      ('episodes_catalog', 'A', 'now lists it', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1,2,3'),
      ('series_catalog', 'A', 'counts it, the latest time now episode 3''s', $q$select episode_count || '/' || free_episode_count || '/' || (latest_episode_at = now() - interval '1 second') from public.series_catalog where id = {P}$q$, '3/1/true'),

      -- The tags' order, and a tag turned off
      ('series_tags', 'owner', 'T4 joins P at T2''s position, with a lower sort', $q$insert into public.series_tags (series_id, tag_id, position) values ({P}, {T4}, 1)$q$, 'rows=1'),
      ('series_catalog', 'A', 'equal positions order by the tag''s sort: T1, T4, T2', $q$select string_agg(tg ->> 'slug', ',' order by o) from public.series_catalog, jsonb_array_elements(tags) with ordinality as e(tg, o) where id = {P}$q$, 'rlstest_genre,rlstest_four,rlstest_trope'),
      ('tags', 'owner', 'T2 is turned off', $q$update public.tags set is_active = false where id = {T2}$q$, 'rows=1'),
      ('series_catalog', 'anon', 'a tag turned off leaves the series'' tags at once', $q$select string_agg(tg ->> 'slug', ',' order by o) from public.series_catalog, jsonb_array_elements(tags) with ordinality as e(tg, o) where id = {P}$q$, 'rlstest_genre,rlstest_four')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. reader_config() and the functions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('reader_config', 'owner', 'remembers app_config''s row as the app should read it', $q$select set_config('drama_test.config', (select jsonb_build_object('poster_cdn_domain', poster_cdn_domain, 'default_coins_per_episode', default_coins_per_episode, 'min_supported_app_version', min_supported_app_version, 'social_proof', social_proof, 'comments_enabled', comments_enabled)::text from public.app_config where id = 1), true) is not null$q$, 'true'),
      ('reader_config', 'anon', 'the guest gets exactly the five app-facing keys', $q$select string_agg(k, ',' order by k) from jsonb_object_keys(public.reader_config()) as k$q$, 'comments_enabled,default_coins_per_episode,min_supported_app_version,poster_cdn_domain,social_proof'),
      ('reader_config', 'anon', 'with the row''s values', $q$select public.reader_config() = current_setting('drama_test.config')::jsonb$q$, 'true'),
      ('reader_config', 'A', 'a viewer gets exactly the five app-facing keys', $q$select string_agg(k, ',' order by k) from jsonb_object_keys(public.reader_config()) as k$q$, 'comments_enabled,default_coins_per_episode,min_supported_app_version,poster_cdn_domain,social_proof'),
      ('reader_config', 'A', 'with the row''s values', $q$select public.reader_config() = current_setting('drama_test.config')::jsonb$q$, 'true'),
      ('reader_config', 'owner', 'anon and authenticated hold EXECUTE', $q$select has_function_privilege('anon', 'public.reader_config()', 'execute') and has_function_privilege('authenticated', 'public.reader_config()', 'execute')$q$, 'true'),
      ('reader_config', 'owner', 'PUBLIC holds none', $q$select not exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = 'public.reader_config()'::regprocedure and a.grantee = 0)$q$, 'true'),

      ('functions', 'owner', 'reader_config and broadcast_series_change are security definer with an empty search_path', $q$select bool_and(p.prosecdef and p.proconfig @> array['search_path=""']) from pg_proc p where p.oid in ('public.reader_config()'::regprocedure, 'public.broadcast_series_change()'::regprocedure)$q$, 'true'),
      ('functions', 'owner', 'set_episode_access has an empty search_path and runs as its caller', $q$select p.proconfig @> array['search_path=""'] and not p.prosecdef from pg_proc p where p.oid = 'public.set_episode_access()'::regprocedure$q$, 'true'),
      ('functions', 'owner', 'no client role executes either trigger function', $q$select not (has_function_privilege('anon', 'public.set_episode_access()', 'execute') or has_function_privilege('authenticated', 'public.set_episode_access()', 'execute') or has_function_privilege('anon', 'public.broadcast_series_change()', 'execute') or has_function_privilege('authenticated', 'public.broadcast_series_change()', 'execute') or exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid in ('public.set_episode_access()'::regprocedure, 'public.broadcast_series_change()'::regprocedure) and a.grantee = 0))$q$, 'true'),
      ('functions', 'A', 'a viewer cannot call set_episode_access', $q$select count(*) from (select public.set_episode_access()) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest cannot call broadcast_series_change', $q$select count(*) from (select public.broadcast_series_change()) s$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. The triggers
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      -- First publish
      ('series', 'owner', 'a draft series X is made', $q$insert into public.series (id, slug, title, coins_per_episode, free_episode_count) values ({X}, 'rlstest-x', 'rlstest X', 20, 2)$q$, 'rows=1'),
      ('series', 'owner', 'as a draft it has no published_at', $q$select count(*) from public.series where id = {X} and published_at is null$q$, '1'),
      ('series', 'owner', 'X is published', $q$update public.series set status = 'published' where id = {X}$q$, 'rows=1'),
      ('series', 'owner', 'publishing stamped it', $q$select count(*) from public.series where id = {X} and published_at = now()$q$, '1'),
      ('series', 'owner', 'a past first-publish time is written', $q$update public.series set published_at = timestamptz '2026-01-01 00:00:00+00' where id = {X}$q$, 'rows=1'),
      ('series', 'owner', 'X is taken down', $q$update public.series set status = 'draft' where id = {X}$q$, 'rows=1'),
      ('series', 'owner', 'taking it down keeps the time', $q$select count(*) from public.series where id = {X} and published_at = timestamptz '2026-01-01 00:00:00+00'$q$, '1'),
      ('series', 'owner', 'X is published again', $q$update public.series set status = 'published' where id = {X}$q$, 'rows=1'),
      ('series', 'owner', 'publishing again keeps the first time', $q$select count(*) from public.series where id = {X} and published_at = timestamptz '2026-01-01 00:00:00+00'$q$, '1'),

      -- Default access
      ('episodes', 'owner', 'X''s episode 1 is inserted with an explicit null access', $q$insert into public.episodes (id, series_id, number, access) values ({XE1}, {X}, 1, null)$q$, 'rows=1'),
      ('episodes', 'owner', 'and is free (free count 2)', $q$select access from public.episodes where id = {XE1}$q$, 'free'),
      ('episodes', 'owner', 'X''s episode 3 is inserted with no access', $q$insert into public.episodes (id, series_id, number) values ({XE3}, {X}, 3)$q$, 'rows=1'),
      ('episodes', 'owner', 'and is locked', $q$select access from public.episodes where id = {XE3}$q$, 'locked'),
      ('episodes', 'owner', 'X''s episode 4 is given free, beyond the free count', $q$insert into public.episodes (id, series_id, number, access) values ({XE4}, {X}, 4, 'free')$q$, 'rows=1'),
      ('episodes', 'owner', 'and a given value is kept', $q$select access from public.episodes where id = {XE4}$q$, 'free'),
      ('series', 'owner', 'X''s free count is lowered to 0', $q$update public.series set free_episode_count = 0 where id = {X}$q$, 'rows=1'),
      ('episodes', 'owner', 'which changes no episode: X''s 1 is still free', $q$select access from public.episodes where id = {XE1}$q$, 'free'),
      ('episodes', 'owner', 'an episode of a series that doesn''t exist is refused by its foreign key', $q$insert into public.episodes (series_id, number) values (gen_random_uuid(), 1)$q$, 'error 23503'),

      -- updated_at moves on each of the five tables
      ('series', 'owner', 'an update can''t keep its own updated_at', $q$update public.series set updated_at = '2000-01-01' where id = {X}$q$, 'rows=1'),
      ('series', 'owner', 'set_updated_at set it', $q$select count(*) from public.series where id = {X} and updated_at = now()$q$, '1'),
      ('episodes', 'owner', 'an update can''t keep its own updated_at', $q$update public.episodes set updated_at = '2000-01-01' where id = {XE1}$q$, 'rows=1'),
      ('episodes', 'owner', 'set_updated_at set it', $q$select count(*) from public.episodes where id = {XE1} and updated_at = now()$q$, '1'),
      ('video_assets', 'owner', 'an update can''t keep its own updated_at', $q$update public.video_assets set updated_at = '2000-01-01' where id = {V3}$q$, 'rows=1'),
      ('video_assets', 'owner', 'set_updated_at set it', $q$select count(*) from public.video_assets where id = {V3} and updated_at = now()$q$, '1'),
      ('tags', 'owner', 'an update can''t keep its own updated_at', $q$update public.tags set updated_at = '2000-01-01' where id = {T3}$q$, 'rows=1'),
      ('tags', 'owner', 'set_updated_at set it', $q$select count(*) from public.tags where id = {T3} and updated_at = now()$q$, '1'),
      ('app_config', 'owner', 'an update can''t keep its own updated_at', $q$update public.app_config set updated_at = '2000-01-01' where id = 1$q$, 'rows=1'),
      ('app_config', 'owner', 'set_updated_at set it', $q$select count(*) from public.app_config where id = 1 and updated_at = now()$q$, '1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. The checks refuse: every constraint at least once
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('series', 'owner', 'refuses a slug with capitals and a space', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('Rlstest Bad', 'rlstest', 20, 2)$q$, 'error 23514'),
      ('series', 'owner', 'refuses a slug ending in a hyphen', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('rlstest-', 'rlstest', 20, 2)$q$, 'error 23514'),
      ('series', 'owner', 'refuses a second series with the same slug', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('rlstest-p', 'rlstest', 20, 2)$q$, 'error 23505'),
      ('series', 'owner', 'accepts a 120-character logline', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, logline) values ('rlstest-c1', 'rlstest', 20, 2, repeat('x', 120))$q$, 'rows=1'),
      ('series', 'owner', 'refuses a 121-character logline', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, logline) values ('rlstest-c2', 'rlstest', 20, 2, repeat('x', 121))$q$, 'error 23514'),
      ('series', 'owner', 'refuses coins_per_episode 0', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('rlstest-c3', 'rlstest', 0, 2)$q$, 'error 23514'),
      ('series', 'owner', 'refuses a series without coins_per_episode (no column default)', $q$insert into public.series (slug, title, free_episode_count) values ('rlstest-c4', 'rlstest', 2)$q$, 'error 23502'),
      ('series', 'owner', 'refuses a negative free_episode_count', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count) values ('rlstest-c5', 'rlstest', 20, -1)$q$, 'error 23514'),
      ('series', 'owner', 'refuses a series without free_episode_count (no column default)', $q$insert into public.series (slug, title, coins_per_episode) values ('rlstest-c6', 'rlstest', 20)$q$, 'error 23502'),
      ('series', 'owner', 'refuses a series without a title', $q$insert into public.series (slug, coins_per_episode, free_episode_count) values ('rlstest-c7', 20, 2)$q$, 'error 23502'),
      ('series', 'owner', 'refuses release_status paused', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, release_status) values ('rlstest-c8', 'rlstest', 20, 2, 'paused')$q$, 'error 23514'),
      ('series', 'owner', 'accepts BCP 47 languages (pt-BR, yue)', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, original_language, is_dubbed, audio_language) values ('rlstest-c9', 'rlstest', 20, 2, 'pt-BR', true, 'yue')$q$, 'rows=1'),
      ('series', 'owner', 'refuses an original_language of en_US', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, original_language) values ('rlstest-c10', 'rlstest', 20, 2, 'en_US')$q$, 'error 23514'),
      ('series', 'owner', 'refuses an audio_language of English', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, audio_language) values ('rlstest-c11', 'rlstest', 20, 2, 'English')$q$, 'error 23514'),
      ('series', 'owner', 'refuses production_type cgi', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, production_type) values ('rlstest-c12', 'rlstest', 20, 2, 'cgi')$q$, 'error 23514'),
      ('series', 'owner', 'refuses a maturity outside its enum', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, maturity) values ('rlstest-c13', 'rlstest', 20, 2, 'adult')$q$, 'error 22P02'),
      ('series', 'owner', 'refuses a status outside its enum', $q$insert into public.series (slug, title, coins_per_episode, free_episode_count, status) values ('rlstest-c14', 'rlstest', 20, 2, 'live')$q$, 'error 22P02'),

      ('video_assets', 'owner', 'refuses provider vimeo', $q$insert into public.video_assets (provider, provider_asset_id) values ('vimeo', 'rlstest-c1')$q$, 'error 23514'),
      ('video_assets', 'owner', 'refuses a repeated provider and provider_asset_id', $q$insert into public.video_assets (provider, provider_asset_id) values ('cloudflare_stream', 'rlstest-v1')$q$, 'error 23505'),
      ('video_assets', 'owner', 'accepts the same vendor id at the other provider', $q$insert into public.video_assets (provider, provider_asset_id) values ('mux', 'rlstest-v1')$q$, 'rows=1'),
      ('video_assets', 'owner', 'refuses status done', $q$insert into public.video_assets (provider, provider_asset_id, status) values ('cloudflare_stream', 'rlstest-c2', 'done')$q$, 'error 23514'),
      ('video_assets', 'owner', 'refuses a negative duration', $q$insert into public.video_assets (provider, provider_asset_id, duration_seconds) values ('cloudflare_stream', 'rlstest-c3', -1)$q$, 'error 23514'),
      ('video_assets', 'owner', 'refuses a negative size_bytes', $q$insert into public.video_assets (provider, provider_asset_id, size_bytes) values ('cloudflare_stream', 'rlstest-c4', -1)$q$, 'error 23514'),
      ('video_assets', 'owner', 'refuses download_status done', $q$insert into public.video_assets (provider, provider_asset_id, download_status) values ('cloudflare_stream', 'rlstest-c5', 'done')$q$, 'error 23514'),
      ('video_assets', 'owner', 'refuses a negative thumbnail second', $q$insert into public.video_assets (provider, provider_asset_id, thumbnail_seconds) values ('cloudflare_stream', 'rlstest-c6', -1)$q$, 'error 23514'),

      ('episodes', 'owner', 'refuses number 0', $q$insert into public.episodes (series_id, number, access) values ({D}, 0, 'free')$q$, 'error 23514'),
      ('episodes', 'owner', 'refuses a second episode 1 in a series', $q$insert into public.episodes (series_id, number, access) values ({P}, 1, 'free')$q$, 'error 23505'),
      ('episodes', 'owner', 'refuses access maybe', $q$insert into public.episodes (series_id, number, access) values ({D}, 7, 'maybe')$q$, 'error 23514'),
      ('episodes', 'owner', 'refuses a video that doesn''t exist', $q$insert into public.episodes (series_id, number, access, video_asset_id) values ({D}, 8, 'free', gen_random_uuid())$q$, 'error 23503'),

      ('tags', 'owner', 'accepts an underscore slug, as today''s dark_romance', $q$insert into public.tags (slug, label, kind) values ('rlstest_dark_romance', 'rlstest', 'genre')$q$, 'rows=1'),
      ('tags', 'owner', 'refuses a slug with capitals and a space', $q$insert into public.tags (slug, label, kind) values ('Rlstest Tag', 'rlstest', 'genre')$q$, 'error 23514'),
      ('tags', 'owner', 'refuses a second tag with the same slug', $q$insert into public.tags (slug, label, kind) values ('rlstest_genre', 'rlstest', 'genre')$q$, 'error 23505'),
      ('tags', 'owner', 'refuses kind mood', $q$insert into public.tags (slug, label, kind) values ('rlstest_mood', 'rlstest', 'mood')$q$, 'error 23514'),

      ('series_tags', 'owner', 'refuses a negative position', $q$insert into public.series_tags (series_id, tag_id, position) values ({D}, {T1}, -1)$q$, 'error 23514'),
      ('series_tags', 'owner', 'refuses the same tag twice on a series', $q$insert into public.series_tags (series_id, tag_id, position) values ({P}, {T1}, 5)$q$, 'error 23505'),
      ('series_tags', 'owner', 'refuses a tag that doesn''t exist', $q$insert into public.series_tags (series_id, tag_id, position) values ({D}, gen_random_uuid(), 0)$q$, 'error 23503'),

      ('app_config', 'owner', 'refuses a second row (id 2)', $q$insert into public.app_config (id, default_free_episodes, default_coins_per_episode, poster_cdn_domain, social_proof) values (2, 10, 20, 'rlstest', '{}')$q$, 'error 23514'),
      ('app_config', 'owner', 'refuses a min_supported_app_version of 1.2', $q$update public.app_config set min_supported_app_version = '1.2' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'accepts 1.2.3', $q$update public.app_config set min_supported_app_version = '1.2.3' where id = 1$q$, 'rows=1'),
      ('app_config', 'owner', 'and empties it again', $q$update public.app_config set min_supported_app_version = null where id = 1$q$, 'rows=1'),
      ('app_config', 'owner', 'refuses a negative default_free_episodes', $q$update public.app_config set default_free_episodes = -1 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'refuses default_coins_per_episode 0', $q$update public.app_config set default_coins_per_episode = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'refuses a social_proof that isn''t an object', $q$update public.app_config set social_proof = '[]' where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'refuses an empty poster_cdn_domain', $q$update public.app_config set poster_cdn_domain = null where id = 1$q$, 'error 23502')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. Storage
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('storage', 'owner', 'both buckets as D03 step 8', $q$select string_agg(id || ':' || public || ':' || file_size_limit || ':' || array_to_string(allowed_mime_types, '|'), ',' order by id) from storage.buckets where id in ('posters', 'captions')$q$, 'captions:false:10485760:text/vtt,posters:true:2097152:image/webp'),
      ('storage', 'owner', 'the five policies, with their commands, roles and is_admin()', $q$select string_agg(policyname || ':' || cmd || ':' || array_to_string(roles, '|') || ':' || ((coalesce(qual, '') || coalesce(with_check, '')) like '%is_admin()%'), ',' order by policyname) from pg_policies where schemaname = 'storage' and tablename = 'objects' and (policyname like 'posters\_%' or policyname like 'captions\_%')$q$, 'captions_read:SELECT:authenticated:true,posters_delete:DELETE:authenticated:true,posters_insert:INSERT:authenticated:true,posters_read:SELECT:public:false,posters_update:UPDATE:authenticated:true'),
      ('storage', 'owner', 'the twelve legacy policies are untouched', $q$select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and (policyname like 'covers\_%' or policyname like 'audio\_%' or policyname like 'scripts\_%')$q$, '12'),
      ('storage', 'anon', 'the guest sees the poster', $q$select count(*) from storage.objects where bucket_id = 'posters' and name = {POSTER}$q$, '1'),
      ('storage', 'anon', 'never the caption', $q$select count(*) from storage.objects where bucket_id = 'captions' and name = {CAPTION}$q$, '0'),
      ('storage', 'A', 'a viewer sees the poster', $q$select count(*) from storage.objects where bucket_id = 'posters' and name = {POSTER}$q$, '1'),
      ('storage', 'A', 'never the caption', $q$select count(*) from storage.objects where bucket_id = 'captions' and name = {CAPTION}$q$, '0'),
      ('storage', 'admin', 'the admin sees both', $q$select count(*) from storage.objects where (bucket_id = 'posters' and name = {POSTER}) or (bucket_id = 'captions' and name = {CAPTION})$q$, '2'),
      ('storage', 'A', 'a viewer cannot insert a poster', $q$insert into storage.objects (bucket_id, name) values ('posters', 'rlstest/viewer.webp')$q$, 'error 42501'),
      ('storage', 'A', 'or a caption', $q$insert into storage.objects (bucket_id, name) values ('captions', 'rlstest/viewer.vtt')$q$, 'error 42501'),
      ('storage', 'anon', 'the guest cannot insert a poster', $q$insert into storage.objects (bucket_id, name) values ('posters', 'rlstest/guest.webp')$q$, 'error 42501'),
      ('storage', 'admin', 'the admin can insert a poster', $q$insert into storage.objects (bucket_id, name) values ('posters', 'rlstest/admin.webp')$q$, 'rows=1'),
      ('storage', 'admin', 'but not a caption: only service_role writes them', $q$insert into storage.objects (bucket_id, name) values ('captions', 'rlstest/admin.vtt')$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 10. Realtime: the policy, the triggers, and what each kind of write sends
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('realtime', 'owner', 'one select policy for signed-in viewers names drama_catalog', $q$select count(*) from pg_policies where schemaname = 'realtime' and tablename = 'messages' and cmd = 'SELECT' and roles = '{authenticated}' and qual like '%drama_catalog%'$q$, '1'),
      ('realtime', 'owner', 'no other policy names it (nobody can send)', $q$select count(*) from pg_policies where schemaname = 'realtime' and tablename = 'messages' and cmd <> 'SELECT' and (coalesce(qual, '') || coalesce(with_check, '')) like '%drama_catalog%'$q$, '0'),
      ('realtime', 'owner', 'the legacy catalog policy is untouched', $q$select count(*) from pg_policies where schemaname = 'realtime' and tablename = 'messages' and policyname = 'readers receive catalog broadcasts'$q$, '1'),
      ('realtime', 'owner', 'the ten triggers exist, after and statement-level', $q$select string_agg(tgname, ',' order by tgname) from pg_trigger where tgfoid = 'public.broadcast_series_change()'::regprocedure and not tgisinternal and tgtype & 1 = 0 and tgtype & 2 = 0 and tgtype & 64 = 0$q$, 'episodes_broadcast_delete,episodes_broadcast_insert,episodes_broadcast_update,series_broadcast_delete,series_broadcast_insert,series_broadcast_update,series_tags_broadcast_delete,series_tags_broadcast_insert,series_tags_broadcast_update,video_assets_broadcast_update'),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a published series'' update succeeds', $q$update public.series set title = 'rlstest P edited' where id = {P}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P, with episode_ids []', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', '[]'::jsonb)$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a draft series'' update succeeds', $q$update public.series set title = 'rlstest D edited' where id = {D}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent nothing', case when live then format(sent_tpl, 'array[{D}]', $p$'{}'::jsonb$p$) else 'none live' end, case when live then '0:none' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a published series is taken down', $q$update public.series set status = 'draft' where id = {X}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming it (its old row was published)', case when live then format(sent_tpl, 'array[{X}]', $p$jsonb_build_object('series_ids', jsonb_build_array({X}), 'episode_ids', '[]'::jsonb)$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a live episode is retitled', $q$update public.episodes set title = 'rlstest two' where id = {E2}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P and episode 2', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', jsonb_build_array({E2}))$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a draft episode (no publish_at) is retitled', $q$update public.episodes set title = 'rlstest four' where id = {E4}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent nothing', case when live then format(sent_tpl, 'array[{P}]', $p$'{}'::jsonb$p$) else 'none live' end, case when live then '0:none' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'a live episode is deleted', $q$delete from public.episodes where id = {E6}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P and it (its old row)', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', jsonb_build_array({E6}))$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'admin', 'P''s tags change', $q$update public.series_tags set position = 0 where series_id = {P} and tag_id = {T1}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P, with episode_ids []', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', '[]'::jsonb)$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'service', 'captions arrive for episode 2''s ready video', $q$update public.video_assets set caption_languages = '{en}' where id = {V2}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P and episode 2', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', jsonb_build_array({E2}))$p$) else 'none live' end, case when live then '1:true' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'service', 'a pending replacement, still processing, changes', $q$update public.video_assets set duration_seconds = 30 where id = {V1B}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent nothing', case when live then format(sent_tpl, 'array[{P}]', $p$'{}'::jsonb$p$) else 'none live' end, case when live then '0:none' else 'none live' end),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'service', 'episode 1''s video stops being ready (D09''s repair)', $q$update public.video_assets set status = 'error' where id = {V1}$q$, 'rows=1'),
      ('broadcast', 'owner', 'and sent one message naming P and episode 1', case when live then format(sent_tpl, 'array[{P}]', $p$jsonb_build_object('series_ids', jsonb_build_array({P}), 'episode_ids', jsonb_build_array({E1}))$p$) else 'none live' end, case when live then '1:true' else 'none live' end),
      ('episodes_catalog', 'anon', 'which took episode 1 out of the catalogue', $q$select string_agg(number::text, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '2,3'),

      ('broadcast', 'owner', 'marks the messages so far', case when live then mark_sql else 'none live' end, case when live then 'true' else 'none live' end),
      ('broadcast', 'service', '101 live episodes are inserted at once into Q', $q$insert into public.episodes (series_id, number, access, publish_at) select {Q}, g, 'locked', now() - interval '1 minute' from generate_series(1, 101) as g$q$, 'rows=101'),
      ('broadcast', 'owner', 'and sent one message naming Q, with episode_ids null', case when live then format(sent_tpl, 'array[{Q}]', $p$jsonb_build_object('series_ids', jsonb_build_array({Q}), 'episode_ids', null)$p$) else 'none live' end, case when live then '1:true' else 'none live' end)
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 11. Foreign keys, and reader_config() without the row
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('video_assets', 'owner', 'deleting an episode''s current video is refused', $q$delete from public.video_assets where id = {V2}$q$, 'error 23503'),
      ('video_assets', 'owner', 'deleting a pending one is allowed', $q$delete from public.video_assets where id = {V1B}$q$, 'rows=1'),
      ('episodes', 'owner', 'and empties the episode''s pending column', $q$select count(*) from public.episodes where id = {E1} and pending_video_asset_id is null$q$, '1'),
      ('tags', 'owner', 'deleting a tag in use is refused', $q$delete from public.tags where id = {T1}$q$, 'error 23503'),
      ('series', 'owner', 'P is deleted', $q$delete from public.series where id = {P}$q$, 'rows=1'),
      ('episodes', 'owner', 'its episodes went with it', $q$select count(*) from public.episodes where series_id = {P}$q$, '0'),
      ('series_tags', 'owner', 'and its series_tags rows', $q$select count(*) from public.series_tags where series_id = {P}$q$, '0'),
      ('tags', 'owner', 'and no tag', $q$select count(*) from public.tags where id in ({T1}, {T2}, {T3}, {T4})$q$, '4'),
      ('video_assets', 'owner', 'its videos stay, for the cleanup job', $q$select count(*) from public.video_assets where id in ({V1}, {V2})$q$, '2'),
      ('activity_log', 'owner', 'the entry naming P and episode 1 stays, with both emptied', $q$select count(*) from public.activity_log where message = 'rlstest entry' and series_id is null and episode_id is null$q$, '1'),
      ('app_config', 'owner', 'the row is deleted (as the owner only)', $q$delete from public.app_config$q$, 'rows=1'),
      ('reader_config', 'anon', 'without the row, reader_config() answers null', $q$select public.reader_config() is null$q$, 'true')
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

  insert into drama_catalog_results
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
from drama_catalog_results
order by n;
