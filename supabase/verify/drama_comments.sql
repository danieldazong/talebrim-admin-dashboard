-- Verification for the micro-drama comments and account deletion (migrations
-- 20261202194354, and 20261202204141, which fixed a wording in its log; the
-- mobile app's prompt D08; architecture § 9.7, § 9.10,
-- § 10.7, § 12.6): the six comment tables, the viewers' and the admins'
-- functions, the filter, the counts, app_config's five comment columns,
-- comments_enabled in reader_config(), comment_count in episodes_catalog, and
-- delete_viewer_rows().
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_comments.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds or writes is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, entitlement,
-- unlocks, comments, likes, reports, blocks, names, a viewer's row in every
-- viewer table, the activity_log entries, app_config's values for the run, and
-- the broadcast messages its catalogue writes send. Only the pass/fail report
-- survives, in a temp table that disappears with the session.
--
-- REAL ROWS MAY EXIST (it runs for years): every check counts only its own ids,
-- never a table's total. The blocked "words" are neutral tokens (rlsblockedword
-- and so on): no real word of the owner's list is here or anywhere in this
-- public repository.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. A one-letter caller is
-- the viewer user_rlstestComments<letter>, an id no real account can have:
--   A, B      two viewers; C, D, E reporters and others
--   F, G      the filter; L  the limits; K  a comment's lock
--   H         suspended; N  without a name at first
--   M         moderated
--   S         a Talebrim Unlimited subscriber; U  unlocks the locked episode
--   X, Y      account deletion; Z  a constraint probe
-- and
--   anon       the guest: no token
--   admin      metadata.role = admin
--   fakeadmin  a top-level role of admin and no metadata (rule 4's trap)
--   service    service_role: no caller at all
--   owner      the migration owner: seeds, moves rows back, inspects
--
-- What it seeds, every slug, title and vendor id starting "rlstest":
--   app_config for the run: comments on, 3 reports, 5 a minute, 60 a day, three
--     blocked tokens (a word, a phrase, one that ends in symbols);
--   series P, published: 1 free; 2 locked; 3 scheduled; 4 whose video is
--     processing; 5 to 12 free;
--   series Q, published: one free episode, deleted with its series;
--   series X, a draft: one free episode on a ready video.
--
-- THE CLOCK: everything runs in ONE transaction, where now() stands still, and
-- comments are stamped with clock_timestamp(), which doesn't. Minutes, hours and
-- days pass by moving created_at back.
--
-- AN ADVISORY LOCK lasts to the end of the transaction, so each lock check uses a
-- viewer whose keys no earlier call took (K and X).
--
-- What one session can't show: two comments posted at the same instant both
-- counted (the proofs over HTTP do). The triggers' locks are read instead.
--
-- A missing precondition (the migration, app_config's row) raises VF001 and the
-- run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement that
-- runs, or "error NNNNN" for one that must be refused: 42501 (insufficient
-- privilege), 22023 (a call that can't be valid), 23503 (foreign key), 23514
-- (check).

create temp table drama_comments_results (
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
  prefix constant text := 'user_rlstestComments';
  viewers constant text[] := array['A','B','C','D','E','F','G','H','K','L','M','N','S','U','X','Y','Z'];
  named constant text[] := array['A:Ada O.','B:Bola','C:Chidi','D:Dayo','E:Ego','F:Femi','G:Gozie','H:Hauwa','K:Kemi','L:Lara','M:Mo','S:Sade','U:Uche','Y:Yemi'];
  -- Comments with ids known beforehand.
  comment_keys constant text[] := array['a1','aoff','b1','ba','bb','l1','d1','d2','d3','d4','dr','m1','m2','m3','m4','m5','p1','p2','p3','p4','p5','p6','p7','k1','kr1','kr2','z1','z2','q1','x1','x2','x3','y1','y2','s1','s2','s3'];
  series_p uuid := gen_random_uuid();
  series_q uuid := gen_random_uuid();
  series_x uuid := gen_random_uuid();
  -- An id that exists nowhere.
  nope uuid := gen_random_uuid();
  v_video uuid;
  v_episode uuid;
  v_letter text;
  v_key text;
  -- The six tables, as regclass text.
  tbls constant text := $f$'public.episode_comment_counts'::regclass, 'public.comments'::regclass, 'public.comment_likes'::regclass, 'public.comment_reports'::regclass, 'public.viewer_blocks'::regclass, 'public.commenters'::regclass$f$;
  -- The functions, as regprocedure text.
  viewer_fns constant text := $f$'public.comments_feed(uuid,text,text,integer)'::regprocedure, 'public.comment_replies(uuid,text,integer)'::regprocedure, 'public.post_comment(uuid,uuid,text)'::regprocedure, 'public.set_comment_like(uuid,boolean)'::regprocedure, 'public.delete_comment(uuid)'::regprocedure, 'public.report_comment(uuid,text)'::regprocedure, 'public.block_viewer(uuid)'::regprocedure, 'public.unblock_viewer(uuid)'::regprocedure, 'public.blocked_viewers()'::regprocedure, 'public.set_display_name(text)'::regprocedure, 'public.commenter_status()'::regprocedure$f$;
  admin_fns constant text := $f$'public.admin_moderation_queue(text)'::regprocedure, 'public.admin_viewer_comments(text,text,integer)'::regprocedure, 'public.admin_resolve_report(uuid,text,integer)'::regprocedure, 'public.admin_restore_comment(uuid)'::regprocedure, 'public.admin_lift_suspension(text)'::regprocedure$f$;
  internal_fns constant text := $f$'public.comment_checked_text(text)'::regprocedure, 'public.comment_text_refused(text,boolean,text)'::regprocedure, 'public.comment_open_to(uuid,text)'::regprocedure, 'public.lock_comment(uuid)'::regprocedure, 'public.comment_initials(text)'::regprocedure, 'public.comment_cursor(integer,timestamptz,uuid)'::regprocedure, 'public.comment_cursor_parts(text)'::regprocedure, 'public.comment_rows(uuid[],text)'::regprocedure, 'public.count_comment()'::regprocedure, 'public.count_comment_likes()'::regprocedure, 'public.count_comment_reports()'::regprocedure$f$;
  -- A key in pg_locks, held by this session: a bigint advisory key shows its high
  -- half in classid and its low half in objid. Use: {HELD}<text>, 0)).
  held constant text := $f$select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and granted and objsubid = 1 and ((classid::bigint << 32) | objid::bigint) = hashtextextended($f$;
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

    if to_regclass('public.comments') is null
      or to_regprocedure('public.post_comment(uuid,uuid,text)') is null
      or to_regprocedure('public.delete_viewer_rows(text)') is null then
      raise exception using errcode = 'VF001', message = 'the comments migration (20261202194354) is not applied';
    end if;

    if not exists (select 1 from public.app_config where id = 1) then
      raise exception using errcode = 'VF001', message = 'app_config has no row';
    end if;

    -- Seeded as the owner, which RLS does not restrict.
    update public.app_config
    set comments_enabled = true,
        comment_auto_hide_reports = 3,
        comment_limit_per_minute = 5,
        comment_limit_per_day = 60,
        comment_blocked_words = array['rlsblockedword', 'rls two words', 'rls**']
    where id = 1;

    subs := jsonb_build_object(
      '{SP}', quote_literal(series_p::text),
      '{SQ}', quote_literal(series_q::text),
      '{SX}', quote_literal(series_x::text),
      '{NOPE}', quote_literal(nope::text),
      '{ADMIN}', quote_literal(prefix || 'Admin'),
      '{PREFIX}', prefix,
      '{TBLS}', tbls,
      '{INTERNAL}', internal_fns,
      '{ALLFNS}', viewer_fns || ', ' || admin_fns || ', ' || internal_fns || $f$, 'public.delete_viewer_rows(text)'::regprocedure, 'public.reader_config()'::regprocedure$f$,
      '{HELD}', held
    );

    foreach v_letter in array viewers loop
      subs := subs || jsonb_build_object('{' || v_letter || '}', quote_literal(prefix || v_letter));
    end loop;

    foreach v_key in array comment_keys loop
      subs := subs || jsonb_build_object('{' || v_key || '}', quote_literal(gen_random_uuid()::text));
    end loop;

    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (series_p, 'rlstest-comments-p', 'rlstest P', 'published', 20, 1),
      (series_q, 'rlstest-comments-q', 'rlstest Q', 'published', 20, 1),
      (series_x, 'rlstest-comments-x', 'rlstest X', 'draft', 20, 1);

    for t in
      select * from (values
        ('P1', series_p, 1, 'free', interval '-1 day', 'ready'),
        ('P2', series_p, 2, 'locked', interval '-1 day', 'ready'),
        ('P3', series_p, 3, 'free', interval '1 day', 'ready'),
        ('P4', series_p, 4, 'free', interval '-1 day', 'processing'),
        ('P5', series_p, 5, 'free', interval '-1 day', 'ready'),
        ('P6', series_p, 6, 'free', interval '-1 day', 'ready'),
        ('P7', series_p, 7, 'free', interval '-1 day', 'ready'),
        ('P8', series_p, 8, 'free', interval '-1 day', 'ready'),
        ('P9', series_p, 9, 'free', interval '-1 day', 'ready'),
        ('P10', series_p, 10, 'free', interval '-1 day', 'ready'),
        ('P11', series_p, 11, 'free', interval '-1 day', 'ready'),
        ('P12', series_p, 12, 'free', interval '-1 day', 'ready'),
        ('Q1', series_q, 1, 'free', interval '-1 day', 'ready'),
        ('X1', series_x, 1, 'free', interval '-1 day', 'ready')
      ) as v(key, series_id, number, access, publish_in, video_status)
    loop
      insert into public.video_assets (provider, provider_asset_id, status, duration_seconds)
      values (
        'cloudflare_stream', 'rlstest-comments-' || lower(t.key), t.video_status,
        case when t.video_status = 'ready' then 90 end
      )
      returning id into v_video;

      insert into public.episodes (series_id, number, access, publish_at, video_asset_id)
      values (t.series_id, t.number, t.access, now() + t.publish_in, v_video)
      returning id into v_episode;

      subs := subs || jsonb_build_object('{' || t.key || '}', quote_literal(v_episode::text));
    end loop;

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment) values
      (prefix || 'S', 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox');

    insert into public.commenters (user_id, display_name)
    select prefix || split_part(x, ':', 1), split_part(x, ':', 2)
    from unnest(named) as x;

    update public.commenters
    set suspended_until = now() + interval '1 day'
    where user_id = prefix || 'H';

    -- The comments, by key: episode, author, parent, text. Their times are hours
    -- ago, in this order, so none counts towards a limit.
    for t in
      select v.*, row_number() over () as ord from (values
        ('a1', '{P1}', 'A', null, 'first from A'),
        ('b1', '{P1}', 'B', null, 'second from B'),
        ('ba', '{P1}', 'A', 'b1', 'reply from A'),
        ('bb', '{P1}', 'B', 'b1', 'reply from B'),
        ('aoff', '{P10}', 'A', null, 'deleted while comments are off'),
        ('l1', '{P2}', 'S', null, 'under a lock'),
        ('s1', '{P3}', 'A', null, 'scheduled'),
        ('s2', '{P4}', 'A', null, 'not ready'),
        ('s3', '{X1}', 'A', null, 'draft'),
        ('d1', '{P5}', 'A', null, 'd1'),
        ('d2', '{P5}', 'A', null, 'd2'),
        ('d3', '{P5}', 'A', null, 'd3'),
        ('dr', '{P5}', 'A', 'd3', 'dr'),
        ('m1', '{P6}', 'M', null, 'm1'),
        ('m2', '{P6}', 'M', null, 'm2'),
        ('m3', '{P6}', 'M', null, 'm3'),
        ('m4', '{P6}', 'M', null, 'm4'),
        ('m5', '{P6}', 'M', null, 'm5'),
        ('p1', '{P9}', 'A', null, 'p1'),
        ('p2', '{P9}', 'A', null, 'p2'),
        ('p3', '{P9}', 'A', null, 'p3'),
        ('p4', '{P9}', 'A', null, 'p4'),
        ('p5', '{P9}', 'A', null, 'p5'),
        ('p6', '{P9}', 'A', null, 'p6'),
        ('p7', '{P9}', 'A', null, 'p7'),
        ('d4', '{P11}', 'E', null, 'd4')
      ) as v(key, episode, author, parent, body)
    loop
      v_episode := btrim(subs ->> t.episode, '''')::uuid;
      insert into public.comments (id, episode_id, series_id, user_id, parent_id, body, created_at)
      select
        btrim(subs ->> ('{' || t.key || '}'), '''')::uuid,
        e.id,
        e.series_id,
        prefix || t.author,
        btrim(subs ->> ('{' || t.parent || '}'), '''')::uuid,
        t.body,
        now() - interval '5 hours' + make_interval(secs => t.ord)
      from public.episodes e
      where e.id = v_episode;
    end loop;

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'P''s live episodes: 1 free, 2 locked, 5 to 12 free (3 is scheduled, 4''s video processes)', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {SP}$q$, '1:free,2:locked,5:free,6:free,7:free,8:free,9:free,10:free,11:free,12:free'),
      ('episodes_catalog', 'anon', 'Q''s one episode is free', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {SQ}$q$, '1:free'),
      ('episodes_catalog', 'anon', 'X, a draft, has no live episode', $q$select count(*) from public.episodes_catalog where series_id = {SX}$q$, '0'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true'),
      ('admin', 'fakeadmin', 'a top-level role of admin is not one (is_admin() false: rule 4)', $q$select public.is_admin()$q$, 'false'),
      ('app_config', 'owner', 'the run''s settings', $q$select comments_enabled || ':' || comment_auto_hide_reports || ':' || comment_limit_per_minute || ':' || comment_limit_per_day || ':' || cardinality(comment_blocked_words) from public.app_config where id = 1$q$, 'true:3:5:60:3'),
      ('comments', 'owner', 'the seeded comments'' counts were kept as they went in', $q$select string_agg(number || ':' || coalesce((select c.visible_count from public.episode_comment_counts c where c.episode_id = e.id)::text, 'none'), ',' order by number) from public.episodes e where e.series_id = {SP} and e.number in (1, 2, 5)$q$, '1:4,2:1,5:4')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The six tables: rights, columns, keys, indexes, checks, triggers
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all six', $q$select count(*) from pg_class where oid in ({TBLS}) and relrowsecurity$q$, '6'),
      ('tables', 'owner', 'with no policy', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('episode_comment_counts', 'comments', 'comment_likes', 'comment_reports', 'viewer_blocks', 'commenters')$q$, '0'),
      ('tables', 'owner', 'anon, authenticated and PUBLIC hold nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ({TBLS}) and (a.grantee = 0 or a.grantee in ('anon'::regrole, 'authenticated'::regrole))$q$, '0'),
      ('tables', 'owner', 'service_role keeps select, insert, update and delete on all six', $q$select count(*) from pg_class c where c.oid in ({TBLS}) and has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete')$q$, '6'),
      ('columns', 'owner', 'the six tables'' columns', $q$select string_agg(table_name::text || '.' || column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || coalesce(column_default, '-'), ',' order by table_name::text collate "C", ordinal_position) from information_schema.columns where table_schema = 'public' and table_name in ('episode_comment_counts', 'comments', 'comment_likes', 'comment_reports', 'viewer_blocks', 'commenters')$q$, 'comment_likes.user_id:text:NO:-,comment_likes.comment_id:uuid:NO:-,comment_likes.created_at:timestamp with time zone:NO:now(),comment_reports.id:uuid:NO:gen_random_uuid(),comment_reports.comment_id:uuid:NO:-,comment_reports.reporter_id:text:NO:-,comment_reports.reason:text:NO:-,comment_reports.status:text:NO:''open''::text,comment_reports.handled_by:text:YES:-,comment_reports.handled_at:timestamp with time zone:YES:-,comment_reports.created_at:timestamp with time zone:NO:clock_timestamp(),commenters.user_id:text:NO:-,commenters.display_name:text:NO:-,commenters.suspended_until:timestamp with time zone:YES:-,commenters.created_at:timestamp with time zone:NO:now(),commenters.updated_at:timestamp with time zone:NO:now(),comments.id:uuid:NO:gen_random_uuid(),comments.episode_id:uuid:NO:-,comments.series_id:uuid:NO:-,comments.user_id:text:NO:-,comments.parent_id:uuid:YES:-,comments.body:text:NO:-,comments.status:text:NO:''visible''::text,comments.like_count:integer:NO:0,comments.reply_count:integer:NO:0,comments.report_count:integer:NO:0,comments.created_at:timestamp with time zone:NO:clock_timestamp(),episode_comment_counts.episode_id:uuid:NO:-,episode_comment_counts.visible_count:integer:NO:0,viewer_blocks.id:uuid:NO:gen_random_uuid(),viewer_blocks.blocker_id:text:NO:-,viewer_blocks.blocked_id:text:NO:-,viewer_blocks.created_at:timestamp with time zone:NO:clock_timestamp()'),
      ('keys', 'owner', 'each foreign key, its target, and what deleting or updating the target does', $q$select string_agg(cl.relname::text || '.' || co.conname::text || ':' || fr.relname::text || ':' || co.confdeltype::text || co.confupdtype::text, ',' order by cl.relname::text collate "C", co.conname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_class fr on fr.oid = co.confrelid where co.contype = 'f' and co.conrelid in ({TBLS})$q$, 'comment_likes.comment_likes_comment_id_fkey:comments:ca,comment_reports.comment_reports_comment_id_fkey:comments:ca,comments.comments_episode_id_series_id_fkey:episodes:cc,comments.comments_parent_id_fkey:comments:ca,comments.comments_series_id_fkey:series:ca,episode_comment_counts.episode_comment_counts_episode_id_fkey:episodes:ca'),
      ('keys', 'owner', 'the primary and unique keys', $q$select string_agg(cl.relname::text || ':' || co.contype::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum), ',' order by cl.relname::text collate "C", co.contype::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid where co.contype in ('p', 'u') and co.conrelid in ({TBLS})$q$, 'comment_likes:p:user_id+comment_id,comment_reports:p:id,comment_reports:u:comment_id+reporter_id,commenters:p:user_id,comments:p:id,episode_comment_counts:p:episode_id,viewer_blocks:p:id,viewer_blocks:u:blocker_id+blocked_id'),
      ('checks', 'owner', 'the check constraints', $q$select string_agg(conname::text, ',' order by conname::text collate "C") from pg_constraint where contype = 'c' and conrelid in ({TBLS})$q$, 'comment_likes_user_id_format,comment_reports_handled_by_format,comment_reports_reason_check,comment_reports_reporter_id_format,comment_reports_status_check,commenters_display_name_length,commenters_user_id_format,comments_body_length,comments_counts_non_negative,comments_status_check,comments_user_id_format,episode_comment_counts_visible_count_non_negative,viewer_blocks_blocked_id_format,viewer_blocks_blocker_id_format,viewer_blocks_not_oneself'),
      ('indexes', 'owner', 'the indexes', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename in ('episode_comment_counts', 'comments', 'comment_likes', 'comment_reports', 'viewer_blocks', 'commenters')$q$, 'comment_likes_comment_id_idx,comment_likes_pkey,comment_reports_comment_id_reporter_id_key,comment_reports_pkey,comment_reports_reporter_id_idx,comment_reports_status_created_at_idx,commenters_pkey,comments_episode_id_series_id_idx,comments_feed_newest_idx,comments_feed_top_idx,comments_parent_id_created_at_idx,comments_pkey,comments_series_id_idx,comments_user_id_created_at_idx,episode_comment_counts_pkey,viewer_blocks_blocked_id_idx,viewer_blocks_blocker_id_blocked_id_key,viewer_blocks_pkey'),
      ('indexes', 'owner', 'the two feed indexes hold visible top-level comments only', $q$select count(*) from pg_indexes where schemaname = 'public' and indexname in ('comments_feed_newest_idx', 'comments_feed_top_idx') and indexdef like '%WHERE ((parent_id IS NULL) AND (status = ''visible''::text))'$q$, '2'),
      ('triggers', 'owner', 'the triggers, their functions and when they fire', $q$select string_agg(t.tgname::text || ':' || pr.proname::text || ':' || t.tgtype::text || ':' || coalesce((select string_agg(a.attname::text, '+') from unnest(t.tgattr::int2[]) as u(n) join pg_attribute a on a.attrelid = t.tgrelid and a.attnum = u.n), ''), ',' order by t.tgname::text collate "C") from pg_trigger t join pg_proc pr on pr.oid = t.tgfoid where t.tgrelid in ({TBLS}) and not t.tgisinternal$q$, 'comment_likes_count:count_comment_likes:13:,comment_reports_count:count_comment_reports:13:,commenters_set_updated_at:set_updated_at:19:,comments_count:count_comment:29:status'),
      ('triggers', 'owner', 'no trigger on episodes or series but D03''s: a comment is no catalogue change', $q$select count(*) from pg_trigger t join pg_proc pr on pr.oid = t.tgfoid where t.tgrelid in ('public.episodes'::regclass, 'public.series'::regclass) and not t.tgisinternal and pr.proname like '%comment%'$q$, '0'),
      ('comments', 'owner', 'a user id that isn''t a Clerk id is refused', $q$insert into public.comments (episode_id, series_id, user_id, body) values ({P1}, {SP}, 'not-a-clerk-id', 'x')$q$, 'error 23514'),
      ('comments', 'owner', 'an empty body is refused', $q$insert into public.comments (episode_id, series_id, user_id, body) values ({P1}, {SP}, {Z}, '')$q$, 'error 23514'),
      ('comments', 'owner', 'a body of 501 is refused', $q$insert into public.comments (episode_id, series_id, user_id, body) values ({P1}, {SP}, {Z}, repeat('a', 501))$q$, 'error 23514'),
      ('comments', 'owner', 'another status is refused', $q$insert into public.comments (episode_id, series_id, user_id, body, status) values ({P1}, {SP}, {Z}, 'x', 'deleted')$q$, 'error 23514'),
      ('comments', 'owner', 'a count below 0 is refused', $q$update public.comments set like_count = -1 where id = {a1}$q$, 'error 23514'),
      ('comments', 'owner', 'an episode of another series is refused', $q$insert into public.comments (episode_id, series_id, user_id, body) values ({P1}, {SQ}, {Z}, 'x')$q$, 'error 23503'),
      ('comment_reports', 'owner', 'another reason is refused', $q$insert into public.comment_reports (comment_id, reporter_id, reason) values ({a1}, {Z}, 'rude')$q$, 'error 23514'),
      ('comment_reports', 'owner', 'a reporter that isn''t a Clerk id is refused', $q$insert into public.comment_reports (comment_id, reporter_id, reason) values ({a1}, 'nobody', 'spam')$q$, 'error 23514'),
      ('comment_likes', 'owner', 'a like by what isn''t a Clerk id is refused', $q$insert into public.comment_likes (user_id, comment_id) values ('nobody', {a1})$q$, 'error 23514'),
      ('viewer_blocks', 'owner', 'blocking oneself is refused', $q$insert into public.viewer_blocks (blocker_id, blocked_id) values ({Z}, {Z})$q$, 'error 23514'),
      ('commenters', 'owner', 'a name of 1 is refused', $q$insert into public.commenters (user_id, display_name) values ({Z}, 'x')$q$, 'error 23514'),
      ('commenters', 'owner', 'a name of 25 is refused', $q$insert into public.commenters (user_id, display_name) values ({Z}, repeat('a', 25))$q$, 'error 23514'),
      ('episode_comment_counts', 'owner', 'a count below 0 is refused', $q$update public.episode_comment_counts set visible_count = -1 where episode_id = {P1}$q$, 'error 23514')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. No client role touches the tables
    -- -----------------------------------------------------------------------
    -- The same five attempts on each table, by the guest, a viewer and an admin:
    -- every one refused.
    select checks || jsonb_agg(
      jsonb_build_object(
        'tbl', x.tbl, 'caller', x.caller,
        'check_name', x.who || ' can''t ' || x.op || ' it',
        'sql', x.sql, 'expected', 'error 42501'
      ) order by x.tbl, x.caller, x.op
    ) into checks
    from (
      select tb.tbl, cl.caller, cl.who, att.op, replace(replace(att.sql, '<t>', 'public.' || tb.tbl), '<c>', tb.col) as sql
      from (values
        ('episode_comment_counts', 'visible_count'), ('comments', 'body'), ('comment_likes', 'user_id'),
        ('comment_reports', 'reason'), ('viewer_blocks', 'blocked_id'), ('commenters', 'display_name')
      ) as tb(tbl, col)
        cross join (values ('anon', 'the guest'), ('A', 'a viewer'), ('admin', 'an admin')) as cl(caller, who)
        cross join (values
          ('read', 'select count(*) from <t>'),
          ('insert into', 'insert into <t> default values'),
          ('update', 'update <t> set <c> = <c> where true'),
          ('delete from', 'delete from <t> where true'),
          ('truncate', 'truncate <t> cascade')
        ) as att(op, sql)
    ) x;

    -- -----------------------------------------------------------------------
    -- 4. The functions: who may execute them
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'the group is 29 functions: 11 for viewers, 5 for admins, 1 for the server, 8 internal, 3 for triggers, and reader_config()', $q$select count(*) from pg_proc p where p.oid in ({ALLFNS})$q$, '29'),
      ('functions', 'owner', 'all are security definer with an empty search_path', $q$select count(*) from pg_proc p where p.oid in ({ALLFNS}) and not (p.prosecdef and p.proconfig @> array['search_path=""'])$q$, '0'),
      ('functions', 'owner', 'PUBLIC executes none', $q$select count(*) from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where p.oid in ({ALLFNS}) and a.grantee = 0$q$, '0'),
      ('functions', 'owner', 'anon executes the two lists and reader_config(), and nothing else', $q$select string_agg(p.proname::text, ',' order by p.proname::text collate "C") from pg_proc p where p.oid in ({ALLFNS}) and has_function_privilege('anon', p.oid, 'execute')$q$, 'comment_replies,comments_feed,reader_config'),
      ('functions', 'owner', 'authenticated executes the viewers'', the admins'' and reader_config()', $q$select string_agg(p.proname::text, ',' order by p.proname::text collate "C") from pg_proc p where p.oid in ({ALLFNS}) and has_function_privilege('authenticated', p.oid, 'execute')$q$, 'admin_lift_suspension,admin_moderation_queue,admin_resolve_report,admin_restore_comment,admin_viewer_comments,block_viewer,blocked_viewers,comment_replies,commenter_status,comments_feed,delete_comment,post_comment,reader_config,report_comment,set_comment_like,set_display_name,unblock_viewer'),
      ('functions', 'owner', 'nobody executes the internal or trigger functions', $q$select count(*) from pg_proc p, unnest(array['anon', 'authenticated', 'service_role']) as r(name) where p.oid in ({INTERNAL}) and has_function_privilege(r.name, p.oid, 'execute')$q$, '0'),
      ('functions', 'owner', 'service_role executes delete_viewer_rows(); no viewer, guest or admin does', $q$select has_function_privilege('service_role', 'public.delete_viewer_rows(text)', 'execute') || ':' || has_function_privilege('authenticated', 'public.delete_viewer_rows(text)', 'execute') || ':' || has_function_privilege('anon', 'public.delete_viewer_rows(text)', 'execute')$q$, 'true:false:false'),
      ('functions', 'owner', 'the readers are stable, the writers volatile', $q$select string_agg(p.proname::text, ',' order by p.proname::text collate "C") from pg_proc p where p.oid in ({ALLFNS}) and p.provolatile = 'v'$q$, 'admin_lift_suspension,admin_resolve_report,admin_restore_comment,block_viewer,count_comment,count_comment_likes,count_comment_reports,delete_comment,delete_viewer_rows,lock_comment,post_comment,report_comment,set_comment_like,set_display_name,unblock_viewer'),
      ('locks', 'owner', 'the count triggers and lock_comment() lock for no key update', $q$select count(*) from pg_proc p where p.oid in ('public.count_comment()'::regprocedure, 'public.count_comment_likes()'::regprocedure, 'public.count_comment_reports()'::regprocedure, 'public.lock_comment(uuid)'::regprocedure) and p.prosrc like '%for no key update%'$q$, '4'),
      ('locks', 'owner', 'and nothing here locks for update', $q$select count(*) from pg_proc p where p.oid in ({ALLFNS}) and p.prosrc ~* 'for\s+update'$q$, '0'),
      ('locks', 'owner', 'only an insert makes the episode''s count row', $q$select (p.prosrc ~ 'if tg_op = ''INSERT'' then\s+insert into public.episode_comment_counts')::text || ':' || ((length(p.prosrc) - length(replace(p.prosrc, 'insert into', ''))) / length('insert into')) from pg_proc p where p.oid = 'public.count_comment()'::regprocedure$q$, 'true:1'),
      ('functions', 'owner', 'no function writes episodes or series', $q$select count(*) from pg_proc p where p.oid in ({ALLFNS}) and p.prosrc ~* '(update|insert into|delete from)\s+public\.(episodes|series)\M'$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. Callers
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'anon', 'the guest is refused post_comment()', $q$select public.post_comment({P1}, null, 'hello')$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused set_comment_like()', $q$select public.set_comment_like({a1}, true)$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused delete_comment()', $q$select public.delete_comment({a1})$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused report_comment()', $q$select public.report_comment({a1}, 'spam')$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused block_viewer()', $q$select public.block_viewer({a1})$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused unblock_viewer()', $q$select public.unblock_viewer({NOPE})$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused set_display_name()', $q$select public.set_display_name('Somebody')$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused commenter_status()', $q$select public.commenter_status()$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused blocked_viewers()', $q$select count(*) from public.blocked_viewers()$q$, 'error 42501'),
      ('functions', 'service', 'without a caller, post_comment() answers unavailable', $q$select s.x ->> 'status' from (select public.post_comment({P1}, null, 'hello') as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, set_comment_like() answers unavailable', $q$select s.x ->> 'status' from (select public.set_comment_like({a1}, true) as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, delete_comment() answers unavailable', $q$select s.x ->> 'status' from (select public.delete_comment({a1}) as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, report_comment() answers unavailable', $q$select s.x ->> 'status' from (select public.report_comment({a1}, 'spam') as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, block_viewer() answers unavailable', $q$select s.x ->> 'status' from (select public.block_viewer({a1}) as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, unblock_viewer() answers unavailable', $q$select s.x ->> 'status' from (select public.unblock_viewer({NOPE}) as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, set_display_name() answers unavailable', $q$select s.x ->> 'status' from (select public.set_display_name('Somebody') as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'without a caller, commenter_status() answers unavailable', $q$select s.x ->> 'status' from (select public.commenter_status() as x offset 0) s$q$, 'unavailable'),
      ('functions', 'service', 'and blocked_viewers() has no rows', $q$select count(*) from public.blocked_viewers()$q$, '0'),
      ('functions', 'A', 'a viewer is refused admin_moderation_queue()', $q$select count(*) from (select public.admin_moderation_queue('open')) s$q$, 'error 42501'),
      ('functions', 'A', 'a viewer is refused admin_viewer_comments()', $q$select count(*) from (select public.admin_viewer_comments({A})) s$q$, 'error 42501'),
      ('functions', 'A', 'a viewer is refused admin_resolve_report()', $q$select count(*) from (select public.admin_resolve_report({NOPE}, 'keep')) s$q$, 'error 42501'),
      ('functions', 'A', 'a viewer is refused admin_restore_comment()', $q$select count(*) from (select public.admin_restore_comment({a1})) s$q$, 'error 42501'),
      ('functions', 'A', 'a viewer is refused admin_lift_suspension()', $q$select count(*) from (select public.admin_lift_suspension({A})) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused admin_moderation_queue()', $q$select count(*) from (select public.admin_moderation_queue('open')) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused admin_viewer_comments()', $q$select count(*) from (select public.admin_viewer_comments({A})) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused admin_resolve_report()', $q$select count(*) from (select public.admin_resolve_report({NOPE}, 'keep')) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused admin_restore_comment()', $q$select count(*) from (select public.admin_restore_comment({a1})) s$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused admin_lift_suspension()', $q$select count(*) from (select public.admin_lift_suspension({A})) s$q$, 'error 42501'),
      ('functions', 'fakeadmin', 'a top-level role alone is refused admin_moderation_queue()', $q$select count(*) from (select public.admin_moderation_queue('open')) s$q$, 'error 42501'),
      ('functions', 'fakeadmin', 'a top-level role alone is refused admin_viewer_comments()', $q$select count(*) from (select public.admin_viewer_comments({A})) s$q$, 'error 42501'),
      ('functions', 'fakeadmin', 'a top-level role alone is refused admin_resolve_report()', $q$select count(*) from (select public.admin_resolve_report({NOPE}, 'keep')) s$q$, 'error 42501'),
      ('functions', 'fakeadmin', 'a top-level role alone is refused admin_restore_comment()', $q$select count(*) from (select public.admin_restore_comment({a1})) s$q$, 'error 42501'),
      ('functions', 'fakeadmin', 'a top-level role alone is refused admin_lift_suspension()', $q$select count(*) from (select public.admin_lift_suspension({A})) s$q$, 'error 42501'),
      ('functions', 'A', 'a viewer is refused delete_viewer_rows()', $q$select public.delete_viewer_rows({Z})$q$, 'error 42501'),
      ('functions', 'anon', 'the guest is refused delete_viewer_rows()', $q$select public.delete_viewer_rows({Z})$q$, 'error 42501'),
      ('functions', 'admin', 'an admin is refused delete_viewer_rows()', $q$select public.delete_viewer_rows({Z})$q$, 'error 42501'),
      ('functions', 'A', 'a viewer can''t call the filter', $q$select public.comment_text_refused('x', false, {A})$q$, 'error 42501'),
      ('functions', 'A', 'or comment_rows()', $q$select count(*) from public.comment_rows(array[{a1}]::uuid[], {B})$q$, 'error 42501'),
      ('functions', 'A', 'or a count trigger', $q$select public.count_comment()$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. The settings
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('app_config', 'owner', 'five new columns, not null, with their defaults', $q$select string_agg(column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || column_default, ' ' order by column_name::text collate "C") from information_schema.columns where table_schema = 'public' and table_name = 'app_config' and column_name like 'comment%'$q$, 'comment_auto_hide_reports:integer:NO:3 comment_blocked_words:ARRAY:NO:''{}''::text[] comment_limit_per_day:integer:NO:60 comment_limit_per_minute:integer:NO:5 comments_enabled:boolean:NO:false'),
      ('app_config', 'owner', 'a threshold of 0 is refused', $q$update public.app_config set comment_auto_hide_reports = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', '0 a minute is refused', $q$update public.app_config set comment_limit_per_minute = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', '0 a day is refused', $q$update public.app_config set comment_limit_per_day = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'an empty word is refused', $q$update public.app_config set comment_blocked_words = array['a', ''] where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'a null word is refused', $q$update public.app_config set comment_blocked_words = array['a', null] where id = 1$q$, 'error 23514'),
      ('app_config', 'admin', 'the admin reads the list and the limits (D14)', $q$select cardinality(comment_blocked_words) || ':' || comment_limit_per_day from public.app_config where id = 1$q$, '3:60'),
      ('app_config', 'A', 'a viewer reads none of it', $q$select count(*) from public.app_config$q$, '0'),
      ('reader_config', 'anon', 'the guest gets exactly five keys', $q$select string_agg(k, ',' order by k) from jsonb_object_keys(public.reader_config()) as k$q$, 'comments_enabled,default_coins_per_episode,min_supported_app_version,poster_cdn_domain,social_proof'),
      ('reader_config', 'A', 'a viewer reads the switch', $q$select public.reader_config() ->> 'comments_enabled'$q$, 'true'),
      ('reader_config', 'anon', 'never the words or the limits', $q$select (public.reader_config()::text ~ 'rlsblockedword|limit|blocked')::text$q$, 'false')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. Reading
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('comments_feed', 'anon', 'the guest reads the free episode''s comments, newest first', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P1}, 'newest') f) r$q$, 'second from B,first from A'),
      ('comment_replies', 'anon', 'and a comment''s replies, oldest first', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comment_replies({b1}) f) r$q$, 'reply from A,reply from B'),
      ('comments_feed', 'anon', 'with the counts', $q$select string_agg(r.body || ':' || r.like_count || ':' || r.reply_count, ',' order by r.created_at) from public.comments_feed({P1}) r$q$, 'first from A:0:0,second from B:0:2'),
      ('comments_feed', 'anon', 'with the name, the initials, and nothing of the guest''s own', $q$select string_agg(r.display_name || ':' || r.initials || ':' || r.liked_by_me || ':' || r.is_mine, ',' order by r.created_at) from public.comments_feed({P1}) r$q$, 'Ada O.:AO:false:false,Bola:B:false:false'),
      ('comments_feed', 'A', 'A''s own are marked', $q$select string_agg(r.body || ':' || r.is_mine, ',' order by r.created_at) from public.comments_feed({P1}) r$q$, 'first from A:true,second from B:false'),
      ('comments_feed', 'anon', 'the guest reads nothing under a locked episode', $q$select count(*) from public.comments_feed({P2})$q$, '0'),
      ('comment_replies', 'anon', 'nor its replies', $q$select count(*) from public.comment_replies({l1})$q$, '0'),
      ('comments_feed', 'U', 'nor does a viewer without it', $q$select count(*) from public.comments_feed({P2})$q$, '0'),
      ('episode_unlocks', 'owner', 'U unlocks it, as the server would', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({U}, {P2}, {SP}, 'coins')$q$, 'rows=1'),
      ('comments_feed', 'U', 'then U reads it', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P2}, 'newest') f) r$q$, 'under a lock'),
      ('comments_feed', 'S', 'a member reads it', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P2}, 'newest') f) r$q$, 'under a lock'),
      ('comments_feed', 'S', 'nobody reads a scheduled episode''s', $q$select count(*) from public.comments_feed({P3})$q$, '0'),
      ('comments_feed', 'S', 'one whose video isn''t ready', $q$select count(*) from public.comments_feed({P4})$q$, '0'),
      ('comments_feed', 'S', 'or a draft''s', $q$select count(*) from public.comments_feed({X1})$q$, '0'),
      ('comments_feed', 'A', 'or one that doesn''t exist', $q$select count(*) from public.comments_feed({NOPE})$q$, '0'),
      ('comment_replies', 'A', 'a reply has no replies', $q$select count(*) from public.comment_replies({ba})$q$, '0'),
      ('comments_feed', 'A', 'another sort is refused', $q$select count(*) from public.comments_feed({P1}, 'oldest')$q$, 'error 22023'),
      ('comments_feed', 'A', 'and a cursor that isn''t one', $q$select count(*) from public.comments_feed({P1}, 'top', 'abc')$q$, 'error 22023'),
      ('comments_feed', 'A', 'or one that is almost one', $q$select count(*) from public.comments_feed({P1}, 'top', '1|2026-99-02T18:00:00.123456Z|00000000-0000-0000-0000-000000000000')$q$, 'error 22023'),
      ('comment_replies', 'A', 'replies refuse it too', $q$select count(*) from public.comment_replies({b1}, 'abc')$q$, 'error 22023'),
      ('app_config', 'owner', 'comments are switched off', $q$update public.app_config set comments_enabled = false where id = 1$q$, 'rows=1'),
      ('reader_config', 'anon', 'the app is told', $q$select public.reader_config() ->> 'comments_enabled'$q$, 'false'),
      ('comments_feed', 'A', 'off: no comments', $q$select count(*) from public.comments_feed({P1})$q$, '0'),
      ('comment_replies', 'A', 'off: no replies', $q$select count(*) from public.comment_replies({b1})$q$, '0'),
      ('post_comment', 'A', 'off: posting answers comments_off', $q$select s.x ->> 'status' from (select public.post_comment({P1}, null, 'x y z') as x offset 0) s$q$, 'comments_off'),
      ('set_comment_like', 'A', 'off: liking answers comments_off', $q$select s.x ->> 'status' from (select public.set_comment_like({b1}, true) as x offset 0) s$q$, 'comments_off'),
      ('report_comment', 'A', 'off: reporting answers comments_off', $q$select s.x ->> 'status' from (select public.report_comment({b1}, 'spam') as x offset 0) s$q$, 'comments_off'),
      ('block_viewer', 'A', 'off: blocking answers comments_off', $q$select s.x ->> 'status' from (select public.block_viewer({b1}) as x offset 0) s$q$, 'comments_off'),
      ('set_display_name', 'A', 'off: a name is still saved', $q$select s.x ->> 'status' from (select public.set_display_name('Ada O.') as x offset 0) s$q$, 'saved'),
      ('commenter_status', 'A', 'off: and read', $q$select s.x ->> 'status' from (select public.commenter_status() as x offset 0) s$q$, 'ok'),
      ('blocked_viewers', 'A', 'off: and the blocked accounts', $q$select count(*) from public.blocked_viewers()$q$, '0'),
      ('unblock_viewer', 'A', 'off: and unblocking answers', $q$select s.x ->> 'status' from (select public.unblock_viewer({NOPE}) as x offset 0) s$q$, 'unavailable'),
      ('delete_comment', 'A', 'off: and a comment of one''s own is deleted', $q$select s.x ->> 'status' from (select public.delete_comment({aoff}) as x offset 0) s$q$, 'deleted'),
      ('app_config', 'owner', 'comments are switched back on', $q$update public.app_config set comments_enabled = true where id = 1$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. The order, and the pages
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('comments', 'owner', 'seven comments on episode 9: equal likes and equal times among them', $q$update public.comments c set like_count = v.likes, created_at = now() - v.ago from (values ({p1}::uuid, 0, interval '1 hour'), ({p2}::uuid, 0, interval '1 hour'), ({p3}::uuid, 0, interval '1 hour'), ({p4}::uuid, 2, interval '3 hours'), ({p5}::uuid, 2, interval '3 hours'), ({p6}::uuid, 5, interval '9 hours'), ({p7}::uuid, 2, interval '2 hours')) as v(id, likes, ago) where c.id = v.id$q$, 'rows=7'),
      ('comments', 'owner', 'remembers Top: likes, then newest, then id', $q$select set_config('rlstest.order_top', (select string_agg(id::text, ',' order by like_count desc, created_at desc, id desc) from public.comments where episode_id = {P9}), true) is not null$q$, 'true'),
      ('comments', 'owner', 'remembers Newest', $q$select set_config('rlstest.order_newest', (select string_agg(id::text, ',' order by created_at desc, id desc) from public.comments where episode_id = {P9}), true) is not null$q$, 'true'),
      ('comments_feed', 'anon', 'Top''s three pages of three meet, no row missed or repeated', $q$select (z.ids = current_setting('rlstest.order_top'))::text || ':' || z.n from (with f1 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'top', null, 3) r), f2 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'top', (select f1.cursor from f1 where f1.rn = 3), 3) r), f3 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'top', (select f2.cursor from f2 where f2.rn = 3), 3) r) select string_agg(x.id::text, ',' order by x.o) as ids, count(*) as n from (select f1.id, f1.rn as o from f1 union all select f2.id, 10 + f2.rn from f2 union all select f3.id, 20 + f3.rn from f3) x) z$q$, 'true:7'),
      ('comments_feed', 'anon', 'and Newest''s', $q$select (z.ids = current_setting('rlstest.order_newest'))::text || ':' || z.n from (with f1 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'newest', null, 3) r), f2 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'newest', (select f1.cursor from f1 where f1.rn = 3), 3) r), f3 as materialized (select r.*, row_number() over () as rn from public.comments_feed({P9}, 'newest', (select f2.cursor from f2 where f2.rn = 3), 3) r) select string_agg(x.id::text, ',' order by x.o) as ids, count(*) as n from (select f1.id, f1.rn as o from f1 union all select f2.id, 10 + f2.rn from f2 union all select f3.id, 20 + f3.rn from f3) x) z$q$, 'true:7'),
      ('comments_feed', 'anon', 'without a sort, Top', $q$select (string_agg(r.id::text, ',' order by r.ord) = current_setting('rlstest.order_top'))::text from (select f.*, row_number() over () as ord from public.comments_feed({P9}) f) r$q$, 'true'),
      ('comment_replies', 'anon', 'replies page the same way, oldest first', $q$select z.n || ':' || z.bodies from (with f1 as materialized (select r.*, row_number() over () as rn from public.comment_replies({b1}, null, 1) r), f2 as materialized (select r.* from public.comment_replies({b1}, (select f1.cursor from f1), 5) r) select (select count(*) from f2) as n, (select f1.body from f1) || '+' || (select string_agg(f2.body, '+') from f2) as bodies) z$q$, '1:reply from A+reply from B'),
      ('comments', 'owner', 'sixty comments on episode 10', $q$insert into public.comments (episode_id, series_id, user_id, body, created_at) select {P10}, {SP}, {L}, 'page ' || n, now() - interval '3 hours' - make_interval(secs => n) from generate_series(1, 60) n$q$, 'rows=60'),
      ('comments_feed', 'anon', 'a page is 20', $q$select count(*) from public.comments_feed({P10})$q$, '20'),
      ('comments_feed', 'anon', 'a null limit too', $q$select count(*) from public.comments_feed({P10}, 'newest', null, null)$q$, '20'),
      ('comments_feed', 'anon', 'at most 50', $q$select count(*) from public.comments_feed({P10}, 'newest', null, 1000)$q$, '50'),
      ('comments_feed', 'anon', 'and at least 1', $q$select count(*) from public.comments_feed({P10}, 'newest', null, 0)$q$, '1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. Posting
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('post_comment', 'A', 'A posts under the free episode', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'A says hello') as x offset 0) s where set_config('rlstest.post1', coalesce(s.x -> 'comment' ->> 'id', ''), true) is not null$q$, 'posted'),
      ('post_comment', 'B', 'the answer holds the row the feed gives', $q$select (s.x ->> 'status') || ':' || (select string_agg(k, ',' order by k) from jsonb_object_keys(s.x -> 'comment') k) from (select public.post_comment({P11}, null, 'B says hello') as x offset 0) s$q$, 'posted:body,created_at,cursor,display_name,id,initials,is_mine,like_count,liked_by_me,reply_count'),
      ('comments_feed', 'B', 'and is the feed''s own row', $q$select (select to_jsonb(f) from public.comments_feed({P11}, 'newest', null, 1) f) ->> 'body' || ':' || ((select to_jsonb(f) from public.comments_feed({P11}, 'newest', null, 1) f) ->> 'is_mine')$q$, 'B says hello:true'),
      ('post_comment', 'B', 'B replies to A', $q$select s.x ->> 'status' from (select public.post_comment({P11}, current_setting('rlstest.post1')::uuid, 'B replies') as x offset 0) s where set_config('rlstest.reply1', coalesce(s.x -> 'comment' ->> 'id', ''), true) is not null$q$, 'posted'),
      ('post_comment', 'A', 'a reply to a reply is refused', $q$select s.x ->> 'status' from (select public.post_comment({P11}, current_setting('rlstest.reply1')::uuid, 'too deep') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'A', 'and a parent of another episode', $q$select s.x ->> 'status' from (select public.post_comment({P5}, current_setting('rlstest.post1')::uuid, 'elsewhere') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'A', 'and one that doesn''t exist', $q$select s.x ->> 'status' from (select public.post_comment({P11}, {NOPE}, 'nowhere') as x offset 0) s$q$, 'unavailable'),
      ('comments', 'owner', 'A''s comment is hidden', $q$update public.comments set status = 'hidden' where id = current_setting('rlstest.post1')::uuid$q$, 'rows=1'),
      ('post_comment', 'B', 'a hidden comment takes no reply', $q$select s.x ->> 'status' from (select public.post_comment({P11}, current_setting('rlstest.post1')::uuid, 'late') as x offset 0) s$q$, 'unavailable'),
      ('comments', 'owner', 'and is shown again', $q$update public.comments set status = 'visible' where id = current_setting('rlstest.post1')::uuid$q$, 'rows=1'),
      ('comments', 'owner', 'the row copies its series, and stores the author', $q$select count(*) from public.comments where episode_id = {P11} and series_id = {SP} and user_id in ({A}, {B})$q$, '3'),
      ('post_comment', 'C', 'a locked episode answers locked', $q$select s.x ->> 'status' from (select public.post_comment({P2}, null, 'let me in') as x offset 0) s$q$, 'locked'),
      ('post_comment', 'U', 'open to the viewer who unlocked it', $q$select s.x ->> 'status' from (select public.post_comment({P2}, null, 'mine now') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'S', 'and to a member', $q$select s.x ->> 'status' from (select public.post_comment({P2}, null, 'members too') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'S', 'a scheduled episode is unavailable', $q$select s.x ->> 'status' from (select public.post_comment({P3}, null, 'x y') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'S', 'one whose video isn''t ready', $q$select s.x ->> 'status' from (select public.post_comment({P4}, null, 'x y') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'S', 'a draft''s', $q$select s.x ->> 'status' from (select public.post_comment({X1}, null, 'x y') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'S', 'one that doesn''t exist', $q$select s.x ->> 'status' from (select public.post_comment({NOPE}, null, 'x y') as x offset 0) s$q$, 'unavailable'),
      ('post_comment', 'N', 'a first comment needs a name', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'who am I') as x offset 0) s$q$, 'name_needed'),
      ('comments', 'owner', 'and nothing is stored', $q$select count(*) from public.comments where user_id = {N}$q$, '0'),
      ('post_comment', 'H', 'a suspended author is refused, with the end', $q$select (s.x ->> 'status') || ':' || ((s.x ->> 'suspended_until')::timestamptz > now()) from (select public.post_comment({P11}, null, 'let me') as x offset 0) s$q$, 'suspended:true'),
      ('commenters', 'owner', 'once it has ended', $q$update public.commenters set suspended_until = now() - interval '1 second' where user_id = {H}$q$, 'rows=1'),
      ('post_comment', 'H', 'they post again', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'I am back') as x offset 0) s$q$, 'posted'),
      ('commenter_status', 'H', 'and an ended suspension is none', $q$select coalesce(public.commenter_status() ->> 'suspended_until', 'none')$q$, 'none'),
      ('locks', 'owner', 'K holds neither lock', $q$select ({HELD}'commenter:' || {K}, 0)) || ':' || ({HELD}'viewer:' || {K}, 0))$q$, '0:0'),
      ('post_comment', 'K', 'K posts', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'K says hello') as x offset 0) s$q$, 'posted'),
      ('locks', 'owner', 'K''s comment lock was taken, and not the money one', $q$select ({HELD}'commenter:' || {K}, 0)) || ':' || ({HELD}'viewer:' || {K}, 0))$q$, '1:0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 10. The filter
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('post_comment', 'F', 'refused: a blocked word', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'that is rlsblockedword ok') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: the word alone, in capitals', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'RLSBLOCKEDWORD') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+200B', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'rlsblo\u200Bckedword') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+200C', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'rlsblo\u200Cckedword') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+200D', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'rlsblo\u200Dckedword') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+2060', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'rlsblo\u2060ckedword') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+FEFF', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'rlsblo\uFEFFckedword') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: a blocked phrase over two lines', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'well rls  two\nwords then') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: a word that ends in symbols', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'so rls** there') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: http', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'see http://x') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: https in capitals', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'HTTPS://x') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: www', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'go to www.example now') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: a dotted name', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'find it at example.com') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: one with a path', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'example.net/path') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: in capitals, ending the sentence', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'EXAMPLE.ORG.') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: split by U+200B', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'exam\u200Bple.com') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: t.me', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 't.me/x') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: wa.me', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'write wa.me/1 to me') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: nothing', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, '') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: a null', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, null) as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: spaces', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'  \n ') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: zero-width characters', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'\u200B\u200D\u2060') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'F', 'refused: 501 characters', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, repeat('a', 501)) as x offset 0) s$q$, 'filtered'),
      ('comments', 'owner', 'nothing refused is stored', $q$select count(*) from public.comments where user_id = {F}$q$, '0'),
      ('post_comment', 'F', 'a longer word is another word', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'rlsblockedwords are fine') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'F', 'a missing space is no link', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'wait.no way') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'F', 'Awww. is no link', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'Awww. He knew') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'F', 'a comment may name Talebrim and its staff', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'Talebrim support is official') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'F', 'a joined emoji is accepted', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'\u2764\uFE0F\u200D\U0001F525 wow') as x offset 0) s where set_config('rlstest.emoji', coalesce(s.x -> 'comment' ->> 'id', ''), true) is not null$q$, 'posted'),
      ('comments', 'owner', 'and stored whole', $q$select (body = E'\u2764\uFE0F\u200D\U0001F525 wow')::text from public.comments where id = current_setting('rlstest.emoji')::uuid$q$, 'true'),
      ('post_comment', 'G', 'a comment is stored trimmed, without the invisible characters that mean nothing', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, E'  \uFEFFhi there\u200B \n') as x offset 0) s where set_config('rlstest.trim', coalesce(s.x -> 'comment' ->> 'id', ''), true) is not null$q$, 'posted'),
      ('comments', 'owner', 'exactly', $q$select body from public.comments where id = current_setting('rlstest.trim')::uuid$q$, 'hi there'),
      ('post_comment', 'G', '500 characters are accepted', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, repeat('b', 500)) as x offset 0) s$q$, 'posted'),
      ('post_comment', 'G', 'a repeat is refused, whatever its case and spaces', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'HI    there') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'G', 'on another episode too', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'hi there') as x offset 0) s$q$, 'filtered'),
      ('post_comment', 'B', 'another viewer may say the same', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'hi there') as x offset 0) s$q$, 'posted'),
      ('comments', 'owner', 'an hour passes', $q$update public.comments set created_at = created_at - interval '1 hour' where user_id = {G}$q$, 'rows=2'),
      ('post_comment', 'G', 'and it may be said again', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'hi there') as x offset 0) s$q$, 'posted'),
      ('app_config', 'owner', 'with an empty list', $q$update public.app_config set comment_blocked_words = '{}' where id = 1$q$, 'rows=1'),
      ('post_comment', 'G', 'the word is only a word', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'that is rlsblockedword ok') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'G', 'and a link is still refused', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'example.com') as x offset 0) s$q$, 'filtered'),
      ('app_config', 'owner', 'the list is back, with a blank entry the filter skips', $q$update public.app_config set comment_blocked_words = array['rlsblockedword', 'rls two words', 'rls**', ' '] where id = 1$q$, 'rows=1'),
      ('post_comment', 'G', 'nothing else is refused by it', $q$select s.x ->> 'status' from (select public.post_comment({P12}, null, 'plain words') as x offset 0) s$q$, 'posted')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 11. The limits
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('comments', 'owner', 'L has posted four times this minute', $q$insert into public.comments (episode_id, series_id, user_id, body) select {P11}, {SP}, {L}, 'quick ' || n from generate_series(1, 4) n$q$, 'rows=4'),
      ('comments', 'owner', 'and sixty hours-old comments leave the day''s count', $q$update public.comments set created_at = created_at - interval '24 hours' where user_id = {L} and body like 'page %'$q$, 'rows=60'),
      ('post_comment', 'L', 'the fifth in a minute is posted', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'quick 5') as x offset 0) s$q$, 'posted'),
      ('post_comment', 'L', 'the sixth answers rate_limited, with the seconds to wait', $q$select (s.x ->> 'status') || ':' || ((s.x ->> 'retry_after')::int between 1 and 60) from (select public.post_comment({P11}, null, 'quick 6') as x offset 0) s$q$, 'rate_limited:true'),
      ('comments', 'owner', 'and stores nothing', $q$select count(*) from public.comments where user_id = {L} and body = 'quick 6'$q$, '0'),
      ('comments', 'owner', 'a minute passes', $q$update public.comments set created_at = created_at - interval '1 minute' where user_id = {L} and body like 'quick %'$q$, 'rows=5'),
      ('post_comment', 'L', 'and the sixth is posted', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'quick 6') as x offset 0) s$q$, 'posted'),
      ('comments', 'owner', '54 of the sixty come back into the day: 60 in all', $q$update public.comments set created_at = created_at + interval '24 hours' where user_id = {L} and body like 'page %' and split_part(body, ' ', 2)::int <= 54$q$, 'rows=54'),
      ('comments', 'owner', 'and the minute passes', $q$update public.comments set created_at = created_at - interval '2 minutes' where user_id = {L} and body like 'quick %'$q$, 'rows=6'),
      ('post_comment', 'L', 'the sixty-first in a day answers rate_limited, with hours to wait', $q$select (s.x ->> 'status') || ':' || ((s.x ->> 'retry_after')::int between 70000 and 76000) from (select public.post_comment({P11}, null, 'one more') as x offset 0) s$q$, 'rate_limited:true'),
      ('comments', 'owner', 'one leaves the day', $q$update public.comments set created_at = created_at - interval '24 hours' where user_id = {L} and body = 'page 54'$q$, 'rows=1'),
      ('post_comment', 'L', 'and the next is posted', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'one more') as x offset 0) s$q$, 'posted')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 12. Likes
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('set_comment_like', 'B', 'B likes A''s comment', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({d2}, true) as x offset 0) s$q$, 'ok:true:1'),
      ('set_comment_like', 'B', 'again: nothing changes', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({d2}, true) as x offset 0) s$q$, 'ok:true:1'),
      ('set_comment_like', 'C', 'C likes it too', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({d2}, true) as x offset 0) s$q$, 'ok:true:2'),
      ('comments_feed', 'B', 'B sees their like', $q$select string_agg(r.like_count || ':' || r.liked_by_me, ',') from public.comments_feed({P5}) r where r.id = {d2}$q$, '2:true'),
      ('comments_feed', 'D', 'D sees none of their own', $q$select string_agg(r.like_count || ':' || r.liked_by_me, ',') from public.comments_feed({P5}) r where r.id = {d2}$q$, '2:false'),
      ('comments_feed', 'anon', 'nor does the guest', $q$select string_agg(r.like_count || ':' || r.liked_by_me, ',') from public.comments_feed({P5}) r where r.id = {d2}$q$, '2:false'),
      ('set_comment_like', 'B', 'B takes it back', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({d2}, false) as x offset 0) s$q$, 'ok:false:1'),
      ('set_comment_like', 'B', 'again: nothing changes', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({d2}, false) as x offset 0) s$q$, 'ok:false:1'),
      ('set_comment_like', 'B', 'a reply can be liked', $q$select (s.x ->> 'status') || ':' || (s.x ->> 'liked') || ':' || (s.x ->> 'like_count') from (select public.set_comment_like({ba}, true) as x offset 0) s$q$, 'ok:true:1'),
      ('set_comment_like', 'C', 'not under a locked episode', $q$select s.x ->> 'status' from (select public.set_comment_like({l1}, true) as x offset 0) s$q$, 'unavailable'),
      ('set_comment_like', 'S', 'a member may', $q$select s.x ->> 'status' from (select public.set_comment_like({l1}, true) as x offset 0) s$q$, 'ok'),
      ('set_comment_like', 'C', 'not a comment that doesn''t exist', $q$select s.x ->> 'status' from (select public.set_comment_like({NOPE}, true) as x offset 0) s$q$, 'unavailable'),
      ('set_comment_like', 'C', 'a null is refused', $q$select s.x ->> 'status' from (select public.set_comment_like({d2}, null) as x offset 0) s$q$, 'error 22023'),
      ('comments', 'owner', 'B''s second comment on episode 1 is hidden', $q$update public.comments set status = 'hidden' where id = {b1}$q$, 'rows=1'),
      ('set_comment_like', 'C', 'a hidden one can''t be liked', $q$select s.x ->> 'status' from (select public.set_comment_like({b1}, true) as x offset 0) s$q$, 'unavailable'),
      ('set_comment_like', 'C', 'nor a reply under it', $q$select s.x ->> 'status' from (select public.set_comment_like({ba}, true) as x offset 0) s$q$, 'unavailable'),
      ('comment_replies', 'C', 'which nobody reads', $q$select count(*) from public.comment_replies({b1})$q$, '0'),
      ('comments', 'owner', 'and it is shown again', $q$update public.comments set status = 'visible' where id = {b1}$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 13. Reports
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('report_comment', 'B', 'B reports A''s comment', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'spam') as x offset 0) s$q$, 'reported'),
      ('comments_feed', 'B', 'which leaves B''s list at once', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '0'),
      ('comments_feed', 'C', 'and nobody else''s', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '1'),
      ('comments_feed', 'A', 'its author''s included', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '1'),
      ('report_comment', 'B', 'a second report answers already_reported', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'harassment') as x offset 0) s$q$, 'already_reported'),
      ('comment_reports', 'owner', 'and stores nothing', $q$select string_agg(reason || ':' || status, ',') from public.comment_reports where comment_id = {d1}$q$, 'spam:open'),
      ('report_comment', 'A', 'nobody reports their own', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'spam') as x offset 0) s$q$, 'unavailable'),
      ('report_comment', 'C', 'another reason is refused', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'rude') as x offset 0) s$q$, 'error 22023'),
      ('report_comment', 'C', 'a null one too', $q$select s.x ->> 'status' from (select public.report_comment({d1}, null) as x offset 0) s$q$, 'error 22023'),
      ('report_comment', 'C', 'a comment under a lock can''t be reported', $q$select s.x ->> 'status' from (select public.report_comment({l1}, 'spam') as x offset 0) s$q$, 'unavailable'),
      ('report_comment', 'C', 'nor one that doesn''t exist', $q$select s.x ->> 'status' from (select public.report_comment({NOPE}, 'spam') as x offset 0) s$q$, 'unavailable'),
      ('report_comment', 'C', 'C reports it', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'harassment') as x offset 0) s$q$, 'reported'),
      ('comments_feed', 'S', 'two reports: S still reads it', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '1'),
      ('report_comment', 'D', 'the third viewer''s report', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'sexual') as x offset 0) s$q$, 'reported'),
      ('comments', 'owner', 'hides it: three reports, status hidden', $q$select status || ':' || report_count from public.comments where id = {d1}$q$, 'hidden:3'),
      ('comments_feed', 'S', 'S no longer reads it', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '0'),
      ('comments_feed', 'A', 'nor does its author', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '0'),
      ('comments_feed', 'anon', 'nor the guest', $q$select count(*) from public.comments_feed({P5}) r where r.id = {d1}$q$, '0'),
      ('report_comment', 'E', 'and it takes no more reports', $q$select s.x ->> 'status' from (select public.report_comment({d1}, 'spam') as x offset 0) s$q$, 'unavailable'),
      ('delete_comment', 'A', 'its author can''t delete it: it is evidence', $q$select s.x ->> 'status' from (select public.delete_comment({d1}) as x offset 0) s$q$, 'unavailable'),
      ('episodes_catalog', 'anon', 'the episode''s count follows', $q$select comment_count from public.episodes_catalog where id = {P5}$q$, '3'),
      ('report_comment', 'B', 'a reply is reported the same way', $q$select s.x ->> 'status' from (select public.report_comment({dr}, 'other') as x offset 0) s$q$, 'reported'),
      ('comment_replies', 'B', 'and leaves the reporter''s replies', $q$select count(*) from public.comment_replies({d3}) r where r.id = {dr}$q$, '0'),
      ('comment_replies', 'C', 'and nobody else''s', $q$select count(*) from public.comment_replies({d3}) r where r.id = {dr}$q$, '1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 14. Blocks
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('block_viewer', 'B', 'B blocks A through a comment', $q$select s.x ->> 'status' from (select public.block_viewer({d2}) as x offset 0) s where set_config('rlstest.block', coalesce(s.x ->> 'block_id', ''), true) is not null$q$, 'blocked'),
      ('block_viewer', 'B', 'again, through another: the same block', $q$select (s.x ->> 'status') || ':' || ((s.x ->> 'block_id') = current_setting('rlstest.block')) from (select public.block_viewer({a1}) as x offset 0) s$q$, 'blocked:true'),
      ('viewer_blocks', 'owner', 'one row', $q$select count(*) from public.viewer_blocks where blocker_id = {B} and blocked_id = {A}$q$, '1'),
      ('comments_feed', 'B', 'A''s comments never reach B, on this episode', $q$select count(*) from public.comments_feed({P5}) r where r.display_name = 'Ada O.'$q$, '0'),
      ('comments_feed', 'B', 'or any other', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P1}, 'newest') f) r$q$, 'second from B'),
      ('comment_replies', 'B', 'and A''s replies don''t either', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comment_replies({b1}) f) r$q$, 'reply from B'),
      ('comments_feed', 'A', 'A still reads B''s', $q$select count(*) from public.comments_feed({P1}) r where r.body = 'second from B'$q$, '1'),
      ('comment_replies', 'A', 'and B''s replies', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comment_replies({b1}) f) r$q$, 'reply from A,reply from B'),
      ('comments_feed', 'C', 'and nobody else''s list changes', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P1}, 'newest') f) r$q$, 'second from B,first from A'),
      ('comment_replies', 'B', 'a blocked author''s comment shows B no replies', $q$select count(*) from public.comment_replies({d3})$q$, '0'),
      ('comments_feed', 'B', 'B''s block hides nothing of B''s own', $q$select count(*) from public.comments_feed({P11}) r where r.is_mine$q$, '1'),
      ('block_viewer', 'A', 'nobody blocks themselves', $q$select s.x ->> 'status' from (select public.block_viewer({d2}) as x offset 0) s$q$, 'unavailable'),
      ('block_viewer', 'C', 'nor through a comment under a lock', $q$select s.x ->> 'status' from (select public.block_viewer({l1}) as x offset 0) s$q$, 'unavailable'),
      ('block_viewer', 'C', 'nor one that doesn''t exist', $q$select s.x ->> 'status' from (select public.block_viewer({NOPE}) as x offset 0) s$q$, 'unavailable'),
      ('blocked_viewers', 'B', 'B''s blocked accounts name A', $q$select string_agg(r.display_name || ':' || r.initials || ':' || (r.block_id::text = current_setting('rlstest.block')), ',') from public.blocked_viewers() r$q$, 'Ada O.:AO:true'),
      ('blocked_viewers', 'A', 'A''s are empty', $q$select count(*) from public.blocked_viewers()$q$, '0'),
      ('unblock_viewer', 'A', 'A can''t undo B''s block', $q$select s.x ->> 'status' from (select public.unblock_viewer(current_setting('rlstest.block')::uuid) as x offset 0) s$q$, 'unavailable'),
      ('unblock_viewer', 'B', 'B can', $q$select s.x ->> 'status' from (select public.unblock_viewer(current_setting('rlstest.block')::uuid) as x offset 0) s$q$, 'unblocked'),
      ('unblock_viewer', 'B', 'once', $q$select s.x ->> 'status' from (select public.unblock_viewer(current_setting('rlstest.block')::uuid) as x offset 0) s$q$, 'unavailable'),
      ('comments_feed', 'B', 'and A''s comments are back', $q$select string_agg(r.body::text, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.comments_feed({P1}, 'newest') f) r$q$, 'second from B,first from A')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 15. Never a viewer's id
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'the lists'' columns are the planned ones', $q$select string_agg(distinct p.proname::text || ':' || (select string_agg(a.n, ',' order by a.o) from unnest(p.proargnames, p.proargmodes) with ordinality as a(n, m, o) where a.m = 't'), ' ' order by p.proname::text || ':' || (select string_agg(a.n, ',' order by a.o) from unnest(p.proargnames, p.proargmodes) with ordinality as a(n, m, o) where a.m = 't')) from pg_proc p where p.oid in ('public.comments_feed(uuid,text,text,integer)'::regprocedure, 'public.comment_replies(uuid,text,integer)'::regprocedure, 'public.blocked_viewers()'::regprocedure)$q$, 'blocked_viewers:block_id,display_name,initials,created_at comment_replies:id,display_name,initials,body,like_count,reply_count,created_at,liked_by_me,is_mine,cursor comments_feed:id,display_name,initials,body,like_count,reply_count,created_at,liked_by_me,is_mine,cursor'),
      ('comments_feed', 'anon', 'the guest: no viewer''s id in comments_feed''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comments_feed({P5}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comment_replies', 'anon', 'the guest: no viewer''s id in comment_replies''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comment_replies({b1}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comments_feed', 'A', 'A: no viewer''s id in comments_feed''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comments_feed({P5}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comment_replies', 'A', 'A: no viewer''s id in comment_replies''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comment_replies({b1}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comments_feed', 'B', 'B: no viewer''s id in comments_feed''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comments_feed({P5}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comment_replies', 'B', 'B: no viewer''s id in comment_replies''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comment_replies({b1}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comments_feed', 'S', 'the member: no viewer''s id in comments_feed''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comments_feed({P5}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('comment_replies', 'S', 'the member: no viewer''s id in comment_replies''s answer', $q$select (coalesce((select jsonb_agg(to_jsonb(f)) from public.comment_replies({b1}) f)::text, 'none') ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('post_comment', 'C', 'no viewer''s id in post_comment''s answer', $q$select ((select public.post_comment({P1}, null, 'C was here'))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('set_comment_like', 'C', 'no viewer''s id in set_comment_like''s answer', $q$select ((select public.set_comment_like({d2}, true))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('report_comment', 'C', 'no viewer''s id in report_comment''s answer', $q$select ((select public.report_comment({d4}, 'other'))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('block_viewer', 'C', 'no viewer''s id in block_viewer''s answer', $q$select ((select public.block_viewer({d4}))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('set_display_name', 'C', 'no viewer''s id in set_display_name''s answer', $q$select ((select public.set_display_name('Chidi'))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('commenter_status', 'C', 'no viewer''s id in commenter_status''s answer', $q$select ((select public.commenter_status())::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('delete_comment', 'C', 'no viewer''s id in delete_comment''s answer', $q$select ((select public.delete_comment({a1}))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('unblock_viewer', 'C', 'no viewer''s id in unblock_viewer''s answer', $q$select ((select public.unblock_viewer({NOPE}))::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false'),
      ('blocked_viewers', 'C', 'no viewer''s id in blocked_viewers()''s answer', $q$select ((select jsonb_agg(to_jsonb(f)) from public.blocked_viewers() f)::text ~ 'user_rlstest|user_id|author_id|reporter_id|blocker_id|blocked_id')::text$q$, 'false')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 16. Moderation: the queue and the three decisions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('comment_reports', 'owner', 'reports on M''s four comments, at their own times', $q$insert into public.comment_reports (comment_id, reporter_id, reason, created_at) values ({m1}, {B}, 'spam', now() - interval '3 hours'), ({m1}, {C}, 'harassment', now() - interval '1 hour'), ({m1}, {D}, 'spam', now() - interval '30 minutes'), ({m2}, {D}, 'spoiler', now() - interval '5 hours'), ({m4}, {B}, 'other', now() - interval '2 hours')$q$, 'rows=5'),
      ('comment_reports', 'owner', 'and three on m3', $q$insert into public.comment_reports (comment_id, reporter_id, reason, created_at) values ({m3}, {B}, 'spam', now() - interval '9 hours'), ({m3}, {C}, 'spam', now() - interval '8 hours'), ({m3}, {D}, 'spam', now() - interval '7 hours')$q$, 'rows=3'),
      ('comments', 'owner', 'which hid it', $q$update public.comments set status = 'hidden' where id = {m3}$q$, 'rows=1'),
      ('comment_reports', 'owner', 'remembers each comment''s oldest report', $q$select count(set_config('rlstest.' || v.k, (select r.id::text from public.comment_reports r where r.comment_id = v.id order by r.created_at limit 1), true)) from (values ('m1first', {m1}::uuid), ('m2first', {m2}::uuid), ('m3first', {m3}::uuid), ('m4first', {m4}::uuid)) as v(k, id)$q$, '4'),
      ('admin_moderation_queue', 'admin', 'open: one row per comment, the oldest report first', $q$select string_agg(r.body, ',' order by r.ord) from (select q.*, row_number() over () as ord from public.admin_moderation_queue('open') q) r where r.author_id like '{PREFIX}%' and r.episode_id = {P6}$q$, 'm3,m2,m1,m4'),
      ('admin_moderation_queue', 'admin', 'with the reasons and how many viewers', $q$select r.reports || ':' || r.reasons::text || ':' || r.status from public.admin_moderation_queue('open') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6} and r.body = 'm1'$q$, '3:{"spam": 2, "harassment": 1}:visible'),
      ('admin_moderation_queue', 'admin', 'the oldest open report''s id and time', $q$select (r.report_id = current_setting('rlstest.m1first')::uuid)::text || ':' || (r.reported_at = now() - interval '3 hours') from public.admin_moderation_queue('open') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6} and r.body = 'm1'$q$, 'true:true'),
      ('admin_moderation_queue', 'admin', 'its episode, series, author and any suspension', $q$select r.episode_number || ':' || r.series_title || ':' || r.author_name || ':' || (r.author_id = {M}) || ':' || coalesce(r.suspended_until::text, 'none') || ':' || coalesce(r.decided_at::text, 'none') from public.admin_moderation_queue('open') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6} and r.body = 'm1'$q$, '6:rlstest P:Mo:true:none:none'),
      ('admin_moderation_queue', 'admin', 'a hidden one shows as hidden', $q$select r.status || ':' || (r.decided_at = now() - interval '7 hours') from public.admin_moderation_queue('open') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6} and r.body = 'm3'$q$, 'hidden:true'),
      ('admin_moderation_queue', 'admin', 'another status is refused', $q$select count(*) from public.admin_moderation_queue('kept')$q$, 'error 22023'),
      ('admin_resolve_report', 'admin', 'another action is refused', $q$select s.x ->> 'status' from (select public.admin_resolve_report({NOPE}, 'restore') as x offset 0) s$q$, 'error 22023'),
      ('admin_resolve_report', 'admin', 'a suspension without days is refused', $q$select s.x ->> 'status' from (select public.admin_resolve_report({NOPE}, 'remove_and_suspend') as x offset 0) s$q$, 'error 22023'),
      ('admin_resolve_report', 'admin', 'or of 0', $q$select s.x ->> 'status' from (select public.admin_resolve_report({NOPE}, 'remove_and_suspend', 0) as x offset 0) s$q$, 'error 22023'),
      ('admin_resolve_report', 'admin', 'or of 366', $q$select s.x ->> 'status' from (select public.admin_resolve_report({NOPE}, 'remove_and_suspend', 366) as x offset 0) s$q$, 'error 22023'),
      ('admin_resolve_report', 'admin', 'a report that doesn''t exist', $q$select s.x ->> 'status' from (select public.admin_resolve_report({NOPE}, 'keep') as x offset 0) s$q$, 'unavailable'),
      ('admin_resolve_report', 'admin', 'keep: m3', $q$select s.x ->> 'status' from (select public.admin_resolve_report(current_setting('rlstest.m3first')::uuid, 'keep', 400) as x offset 0) s$q$, 'resolved'),
      ('comments', 'owner', 'm3 is visible, its three reports kept by the admin', $q$select c.status || ':' || (select string_agg(distinct r.status || ':' || (r.handled_by = {ADMIN}) || ':' || (r.handled_at = now()), ',') from public.comment_reports r where r.comment_id = c.id) || ':' || (select count(*) from public.comment_reports r where r.comment_id = c.id) || ':' || c.report_count from public.comments c where c.id = {m3}$q$, 'visible:kept:true:true:3:3'),
      ('admin_resolve_report', 'admin', 'a settled report', $q$select s.x ->> 'status' from (select public.admin_resolve_report(current_setting('rlstest.m3first')::uuid, 'remove') as x offset 0) s$q$, 'already_resolved'),
      ('report_comment', 'B', 'who reported it once can''t again', $q$select s.x ->> 'status' from (select public.report_comment({m3}, 'spam') as x offset 0) s$q$, 'already_reported'),
      ('report_comment', 'E', 'a kept comment takes new reports', $q$select s.x ->> 'status' from (select public.report_comment({m3}, 'spam') as x offset 0) s$q$, 'reported'),
      ('report_comment', 'F', 'a second', $q$select s.x ->> 'status' from (select public.report_comment({m3}, 'spam') as x offset 0) s$q$, 'reported'),
      ('comments', 'owner', 'and stays visible', $q$select status from public.comments where id = {m3}$q$, 'visible'),
      ('report_comment', 'G', 'until the third', $q$select s.x ->> 'status' from (select public.report_comment({m3}, 'spoiler') as x offset 0) s$q$, 'reported'),
      ('comments', 'owner', 'hides it again', $q$select status || ':' || report_count from public.comments where id = {m3}$q$, 'hidden:6'),
      ('admin_resolve_report', 'admin', 'remove: m2', $q$select s.x ->> 'status' from (select public.admin_resolve_report(current_setting('rlstest.m2first')::uuid, 'remove') as x offset 0) s$q$, 'resolved'),
      ('comments', 'owner', 'm2 and its report are removed; M isn''t suspended', $q$select c.status || ':' || (select string_agg(r.status, ',') from public.comment_reports r where r.comment_id = c.id) || ':' || coalesce((select n.suspended_until::text from public.commenters n where n.user_id = {M}), 'none') from public.comments c where c.id = {m2}$q$, 'removed:removed:none'),
      ('comments_feed', 'M', 'a removed comment reaches nobody, its author included', $q$select count(*) from public.comments_feed({P6}) r where r.id = {m2}$q$, '0'),
      ('delete_comment', 'M', 'nor can its author delete it', $q$select s.x ->> 'status' from (select public.delete_comment({m2}) as x offset 0) s$q$, 'unavailable'),
      ('admin_resolve_report', 'admin', 'remove and suspend for 7 days: m1', $q$select s.x ->> 'status' from (select public.admin_resolve_report(current_setting('rlstest.m1first')::uuid, 'remove_and_suspend', 7) as x offset 0) s$q$, 'resolved'),
      ('comments', 'owner', 'm1 is removed, its three reports settled, M suspended for 7 days', $q$select c.status || ':' || (select string_agg(distinct r.status, ',') from public.comment_reports r where r.comment_id = c.id) || ':' || ((select n.suspended_until from public.commenters n where n.user_id = {M}) = now() + interval '7 days') from public.comments c where c.id = {m1}$q$, 'removed:removed:true'),
      ('post_comment', 'M', 'M can''t comment', $q$select s.x ->> 'status' from (select public.post_comment({P6}, null, 'still here') as x offset 0) s$q$, 'suspended'),
      ('commenter_status', 'M', 'and is told until when', $q$select ((public.commenter_status() ->> 'suspended_until')::timestamptz = now() + interval '7 days')::text$q$, 'true'),
      ('set_comment_like', 'M', 'but still likes', $q$select s.x ->> 'status' from (select public.set_comment_like({m4}, true) as x offset 0) s$q$, 'ok'),
      ('admin_resolve_report', 'admin', 'a shorter suspension later: m4, 1 day', $q$select s.x ->> 'status' from (select public.admin_resolve_report(current_setting('rlstest.m4first')::uuid, 'remove_and_suspend', 1) as x offset 0) s$q$, 'resolved'),
      ('commenters', 'owner', 'never shortens it', $q$select (suspended_until = now() + interval '7 days')::text from public.commenters where user_id = {M}$q$, 'true'),
      ('admin_moderation_queue', 'admin', 'open: only m3 waits', $q$select string_agg(r.body || ':' || r.reports, ',') from public.admin_moderation_queue('open') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6}$q$, 'm3:3'),
      ('admin_moderation_queue', 'admin', 'removed: the three, with when', $q$select count(*) || ':' || bool_and(r.decided_at = now()) || ':' || bool_and(r.report_id is null) || ':' || bool_and(r.suspended_until > now()) from public.admin_moderation_queue('removed') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6}$q$, '3:true:true:true'),
      ('admin_moderation_queue', 'admin', 'hidden: m3', $q$select string_agg(r.body, ',') from public.admin_moderation_queue('hidden') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6}$q$, 'm3')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 17. Moderation: the undo, the search and the log
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('admin_restore_comment', 'admin', 'm2, removed, is restored', $q$select s.x ->> 'status' from (select public.admin_restore_comment({m2}) as x offset 0) s$q$, 'restored'),
      ('comments', 'owner', 'visible, its settled report unchanged, its author still suspended', $q$select c.status || ':' || (select string_agg(r.status, ',') from public.comment_reports r where r.comment_id = c.id) || ':' || ((select n.suspended_until from public.commenters n where n.user_id = {M}) = now() + interval '7 days') from public.comments c where c.id = {m2}$q$, 'visible:removed:true'),
      ('comments_feed', 'anon', 'and everyone reads it', $q$select count(*) from public.comments_feed({P6}) r where r.id = {m2}$q$, '1'),
      ('admin_restore_comment', 'admin', 'again', $q$select s.x ->> 'status' from (select public.admin_restore_comment({m2}) as x offset 0) s$q$, 'already_visible'),
      ('admin_restore_comment', 'admin', 'one that doesn''t exist', $q$select s.x ->> 'status' from (select public.admin_restore_comment({NOPE}) as x offset 0) s$q$, 'unavailable'),
      ('admin_restore_comment', 'admin', 'm3, hidden, is restored', $q$select s.x ->> 'status' from (select public.admin_restore_comment({m3}) as x offset 0) s$q$, 'restored'),
      ('comments', 'owner', 'and its open reports are kept', $q$select c.status || ':' || (select count(*) from public.comment_reports r where r.comment_id = c.id and r.status = 'kept') || ':' || (select count(*) from public.comment_reports r where r.comment_id = c.id and r.status = 'open') from public.comments c where c.id = {m3}$q$, 'visible:6:0'),
      ('comments', 'owner', 'm5 is hidden with no report left (its reporters deleted their accounts)', $q$update public.comments set status = 'hidden' where id = {m5}$q$, 'rows=1'),
      ('admin_moderation_queue', 'admin', 'hidden lists it, with no date', $q$select string_agg(r.body || ':' || coalesce(r.decided_at::text, 'none') || ':' || r.reports, ',') from public.admin_moderation_queue('hidden') r where r.author_id like '{PREFIX}%' and r.episode_id = {P6}$q$, 'm5:none:0'),
      ('admin_restore_comment', 'admin', 'and it can be restored', $q$select s.x ->> 'status' from (select public.admin_restore_comment({m5}) as x offset 0) s$q$, 'restored'),
      ('episodes_catalog', 'anon', 'the counts followed: m2, m3 and m5 show', $q$select comment_count from public.episodes_catalog where id = {P6}$q$, '3'),
      ('admin_lift_suspension', 'admin', 'an id that isn''t a Clerk id is refused', $q$select s.x ->> 'status' from (select public.admin_lift_suspension('nobody') as x offset 0) s$q$, 'error 22023'),
      ('admin_lift_suspension', 'admin', 'M''s suspension is lifted', $q$select s.x ->> 'status' from (select public.admin_lift_suspension({M}) as x offset 0) s$q$, 'lifted'),
      ('comments', 'owner', 'no comment changed', $q$select string_agg(body || ':' || status, ',' order by body) from public.comments where user_id = {M}$q$, 'm1:removed,m2:visible,m3:visible,m4:removed,m5:visible'),
      ('post_comment', 'M', 'M comments again', $q$select s.x ->> 'status' from (select public.post_comment({P6}, null, 'm6') as x offset 0) s$q$, 'posted'),
      ('admin_lift_suspension', 'admin', 'again', $q$select s.x ->> 'status' from (select public.admin_lift_suspension({M}) as x offset 0) s$q$, 'not_suspended'),
      ('admin_lift_suspension', 'admin', 'someone never suspended', $q$select s.x ->> 'status' from (select public.admin_lift_suspension({A}) as x offset 0) s$q$, 'not_suspended'),
      ('admin_viewer_comments', 'admin', 'one viewer''s comments, newest first, in every status', $q$select string_agg(r.body || ':' || r.status, ',' order by r.ord) from (select f.*, row_number() over () as ord from public.admin_viewer_comments({M}) f) r$q$, 'm6:visible,m5:visible,m4:removed,m3:visible,m2:visible,m1:removed'),
      ('admin_viewer_comments', 'admin', 'with the likes, the reports and the name', $q$select string_agg(r.body || ':' || r.like_count || ':' || r.report_count || ':' || r.display_name || ':' || r.episode_number || ':' || r.series_title, ',') from public.admin_viewer_comments({M}) r where r.body = 'm4'$q$, 'm4:1:1:Mo:6:rlstest P'),
      ('admin_viewer_comments', 'admin', 'and no one else''s', $q$select count(distinct r.body) from public.admin_viewer_comments({M}) r$q$, '6'),
      ('admin_viewer_comments', 'admin', 'in pages', $q$select z.b from (with f1 as materialized (select r.*, row_number() over () as rn from public.admin_viewer_comments({M}, null, 4) r) select string_agg(g.body, ',' order by g.created_at desc) as b from public.admin_viewer_comments({M}, (select f1.cursor from f1 where f1.rn = 4), 4) g) z$q$, 'm2,m1'),
      ('admin_viewer_comments', 'admin', 'an id that isn''t a Clerk id is refused', $q$select count(*) from public.admin_viewer_comments('nobody')$q$, 'error 22023'),
      ('admin_viewer_comments', 'admin', 'and a cursor that isn''t one', $q$select count(*) from public.admin_viewer_comments({M}, 'x')$q$, 'error 22023'),
      ('activity_log', 'owner', 'one row per decision (4), restore (3) and lift (1), by the admin', $q$select count(*) from public.activity_log where actor_id = {ADMIN}$q$, '8'),
      ('activity_log', 'owner', 'what they say', $q$select string_agg(message, ' | ' order by message collate "C") from public.activity_log where actor_id = {ADMIN}$q$, 'A viewer''s suspension from commenting was lifted | rlstest P, episode 6 — comment kept | rlstest P, episode 6 — comment removed | rlstest P, episode 6 — comment removed, its author suspended from commenting for 1 day | rlstest P, episode 6 — comment removed, its author suspended from commenting for 7 days | rlstest P, episode 6 — comment restored | rlstest P, episode 6 — comment restored | rlstest P, episode 6 — comment restored'),
      ('activity_log', 'owner', 'no viewer''s id and no comment''s text', $q$select count(*) from public.activity_log where actor_id = {ADMIN} and message ~ 'user_|m[1-6]'$q$, '0'),
      ('activity_log', 'owner', 'each names its series and episode, the lift neither', $q$select count(*) filter (where series_id = {SP} and episode_id = {P6}) || ':' || count(*) filter (where series_id is null and episode_id is null) from public.activity_log where actor_id = {ADMIN}$q$, '7:1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 18. Names
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('set_display_name', 'N', 'refused: one character', $q$select s.x ->> 'status' from (select public.set_display_name('a') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: 25 characters', $q$select s.x ->> 'status' from (select public.set_display_name(repeat('a', 25)) as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: nothing', $q$select s.x ->> 'status' from (select public.set_display_name('') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: a null', $q$select s.x ->> 'status' from (select public.set_display_name(null) as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: zero-width characters', $q$select s.x ->> 'status' from (select public.set_display_name(E'\u200B\u200C\u200D\u2060\uFEFF') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: a blocked word', $q$select s.x ->> 'status' from (select public.set_display_name('rlsblockedword') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: a blocked word split', $q$select s.x ->> 'status' from (select public.set_display_name(E'rlsblo\u200Dckedword') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: a link', $q$select s.x ->> 'status' from (select public.set_display_name('ada.com') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: an @', $q$select s.x ->> 'status' from (select public.set_display_name('ada@home') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: Talebrim', $q$select s.x ->> 'status' from (select public.set_display_name('Talebrim Support') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: Talebrim, spaced and dotted', $q$select s.x ->> 'status' from (select public.set_display_name('T.a.l e b r i m') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: Talebrim inside a word', $q$select s.x ->> 'status' from (select public.set_display_name('xXtalebrimXx') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: Official', $q$select s.x ->> 'status' from (select public.set_display_name('Official') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: the ADMIN', $q$select s.x ->> 'status' from (select public.set_display_name('the ADMIN') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: staff, hyphenated', $q$select s.x ->> 'status' from (select public.set_display_name('ada-staff') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: moderator', $q$select s.x ->> 'status' from (select public.set_display_name('Moderator 2') as x offset 0) s$q$, 'filtered'),
      ('set_display_name', 'N', 'refused: support', $q$select s.x ->> 'status' from (select public.set_display_name('Support.') as x offset 0) s$q$, 'filtered'),
      ('commenters', 'owner', 'nothing refused is stored', $q$select count(*) from public.commenters where user_id = {N}$q$, '0'),
      ('commenter_status', 'N', 'before a name', $q$select (public.commenter_status() ->> 'status') || ':' || coalesce(public.commenter_status() ->> 'display_name', 'none') || ':' || coalesce(public.commenter_status() ->> 'initials', 'none')$q$, 'ok:none:none'),
      ('set_display_name', 'N', 'two characters', $q$select (s.x ->> 'status') || ':' || coalesce(s.x ->> 'display_name', '-') || ':' || coalesce(s.x ->> 'initials', '-') from (select public.set_display_name('Al') as x offset 0) s$q$, 'saved:Al:A'),
      ('set_display_name', 'N', '24 characters', $q$select s.x ->> 'status' from (select public.set_display_name(repeat('b', 24)) as x offset 0) s$q$, 'saved'),
      ('set_display_name', 'N', 'Officially Ada is nobody''s staff', $q$select (s.x ->> 'status') || ':' || coalesce(s.x ->> 'display_name', '-') || ':' || coalesce(s.x ->> 'initials', '-') from (select public.set_display_name('Officially Ada') as x offset 0) s$q$, 'saved:Officially Ada:OA'),
      ('set_display_name', 'N', 'stored trimmed, its spaces as one, without invisible characters', $q$select (s.x ->> 'status') || ':' || coalesce(s.x ->> 'display_name', '-') || ':' || coalesce(s.x ->> 'initials', '-') from (select public.set_display_name(E'  ng\u200Bozi   obi  eze ') as x offset 0) s$q$, 'saved:ngozi obi eze:NO'),
      ('commenter_status', 'N', 'and read back', $q$select (public.commenter_status() ->> 'display_name') || ':' || (public.commenter_status() ->> 'initials')$q$, 'ngozi obi eze:NO'),
      ('post_comment', 'N', 'then N posts', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'now I can') as x offset 0) s$q$, 'posted'),
      ('commenters', 'owner', 'N is suspended', $q$update public.commenters set suspended_until = now() + interval '1 day' where user_id = {N}$q$, 'rows=1'),
      ('set_display_name', 'N', 'a new name', $q$select s.x ->> 'status' from (select public.set_display_name('New Name') as x offset 0) s$q$, 'saved'),
      ('post_comment', 'N', 'never lifts it', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'and now') as x offset 0) s$q$, 'suspended'),
      ('comments_feed', 'anon', 'the name follows to every comment of theirs', $q$select string_agg(r.display_name, ',') from public.comments_feed({P11}) r where r.body = 'now I can'$q$, 'New Name')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 19. The counts, and what a delete takes
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('counts', 'owner', 'an episode nobody commented on', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, 'none:0:gone'),
      ('comments', 'owner', 'a comment', $q$insert into public.comments (id, episode_id, series_id, user_id, body) values ({k1}, {P7}, {SP}, {A}, 'k1')$q$, 'rows=1'),
      ('counts', 'owner', 'counts', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '1:1:0'),
      ('comments', 'owner', 'two replies', $q$insert into public.comments (id, episode_id, series_id, user_id, parent_id, body) values ({kr1}, {P7}, {SP}, {B}, {k1}, 'kr1'), ({kr2}, {P7}, {SP}, {C}, {k1}, 'kr2')$q$, 'rows=2'),
      ('counts', 'owner', 'count', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '3:3:2'),
      ('comments', 'owner', 'a reply is hidden', $q$update public.comments set status = 'hidden' where id = {kr1}$q$, 'rows=1'),
      ('counts', 'owner', 'and leaves both counts', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '2:2:1'),
      ('comments', 'owner', 'the parent is hidden', $q$update public.comments set status = 'hidden' where id = {k1}$q$, 'rows=1'),
      ('counts', 'owner', 'and its replies stop counting', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '0:0:1'),
      ('comments', 'owner', 'the parent is shown', $q$update public.comments set status = 'visible' where id = {k1}$q$, 'rows=1'),
      ('counts', 'owner', 'and they count again', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '2:2:1'),
      ('comments', 'owner', 'the other reply is removed', $q$update public.comments set status = 'removed' where id = {kr2}$q$, 'rows=1'),
      ('counts', 'owner', 'the count follows a removal', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '1:1:0'),
      ('comments', 'owner', 'and is shown again', $q$update public.comments set status = 'visible' where id = {kr2}$q$, 'rows=1'),
      ('counts', 'owner', 'and back', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '2:2:1'),
      ('delete_comment', 'B', 'nobody deletes another''s', $q$select s.x ->> 'status' from (select public.delete_comment({k1}) as x offset 0) s$q$, 'unavailable'),
      ('delete_comment', 'C', 'C deletes their reply', $q$select s.x ->> 'status' from (select public.delete_comment({kr2}) as x offset 0) s$q$, 'deleted'),
      ('counts', 'owner', 'the counts follow', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '1:1:0'),
      ('comment_likes', 'owner', 'a like and a report on A''s comment, and a reply', $q$insert into public.comment_likes (user_id, comment_id) values ({D}, {k1})$q$, 'rows=1'),
      ('comment_reports', 'owner', 'the report', $q$insert into public.comment_reports (comment_id, reporter_id, reason) values ({k1}, {D}, 'spam')$q$, 'rows=1'),
      ('comments', 'owner', 'are counted on it', $q$select like_count || ':' || report_count from public.comments where id = {k1}$q$, '1:1'),
      ('comment_likes', 'owner', 'a like removed another way', $q$delete from public.comment_likes where user_id = {D} and comment_id = {k1}$q$, 'rows=1'),
      ('comments', 'owner', 'is counted too', $q$select like_count || ':' || report_count from public.comments where id = {k1}$q$, '0:1'),
      ('delete_comment', 'A', 'A deletes their comment', $q$select s.x ->> 'status' from (select public.delete_comment({k1}) as x offset 0) s$q$, 'deleted'),
      ('comments', 'owner', 'its replies, hidden ones too, and its report went with it', $q$select (select count(*) from public.comments where episode_id = {P7}) || ':' || (select count(*) from public.comment_reports where comment_id = {k1})$q$, '0:0'),
      ('counts', 'owner', 'and the count is 0, never below', $q$select coalesce((select visible_count::text from public.episode_comment_counts where episode_id = {P7}), 'none') || ':' || (select comment_count from public.episodes_catalog where id = {P7}) || ':' || coalesce((select reply_count::text from public.comments where id = {k1}), 'gone')$q$, '0:0:gone'),
      ('comments', 'owner', 'comments under an episode about to be deleted, a reply and a like', $q$insert into public.comments (id, episode_id, series_id, user_id, body) values ({z1}, {P8}, {SP}, {A}, 'z1')$q$, 'rows=1'),
      ('comments', 'owner', 'the reply', $q$insert into public.comments (id, episode_id, series_id, user_id, parent_id, body) values ({z2}, {P8}, {SP}, {B}, {z1}, 'z2')$q$, 'rows=1'),
      ('comment_likes', 'owner', 'the like', $q$insert into public.comment_likes (user_id, comment_id) values ({C}, {z1})$q$, 'rows=1'),
      ('episodes', 'owner', 'deleting the episode still works', $q$delete from public.episodes where id = {P8}$q$, 'rows=1'),
      ('comments', 'owner', 'and takes its comments, their likes and its count', $q$select (select count(*) from public.comments where episode_id = {P8}) || ':' || (select count(*) from public.comment_likes where comment_id = {z1}) || ':' || (select count(*) from public.episode_comment_counts where episode_id = {P8})$q$, '0:0:0'),
      ('comments', 'owner', 'a comment under Q''s episode, and a reply', $q$insert into public.comments (id, episode_id, series_id, user_id, body) values ({q1}, {Q1}, {SQ}, {A}, 'q1')$q$, 'rows=1'),
      ('comments', 'owner', 'the reply', $q$insert into public.comments (episode_id, series_id, user_id, parent_id, body) values ({Q1}, {SQ}, {B}, {q1}, 'q2')$q$, 'rows=1'),
      ('series', 'owner', 'deleting the series still works', $q$delete from public.series where id = {SQ}$q$, 'rows=1'),
      ('comments', 'owner', 'and takes them', $q$select (select count(*) from public.comments where series_id = {SQ}) || ':' || (select count(*) from public.episode_comment_counts where episode_id = {Q1})$q$, '0:0'),
      ('comments', 'owner', 'a comment under the draft''s episode', $q$update public.comments set body = 'moves' where episode_id = {X1}$q$, 'rows=1'),
      ('episodes', 'owner', 'which moves to series P', $q$update public.episodes set series_id = {SP}, number = 40 where id = {X1}$q$, 'rows=1'),
      ('comments', 'owner', 'and takes it along', $q$select (series_id = {SP})::text from public.comments where episode_id = {X1}$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 20. episodes_catalog
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'owner', 'eleven columns, comment_count the last', $q$select string_agg(attname::text, ',' order by attnum) from pg_attribute where attrelid = 'public.episodes_catalog'::regclass and attnum > 0 and not attisdropped$q$, 'id,series_id,number,title,access,duration_seconds,published_at,has_captions,thumbnail_seconds,like_count,comment_count'),
      ('episodes_catalog', 'owner', 'an integer', $q$select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'public.episodes_catalog'::regclass and attname = 'comment_count'$q$, 'integer'),
      ('episodes_catalog', 'owner', 'it still runs as its owner, behind a barrier', $q$select (reloptions @> array['security_invoker=off', 'security_barrier=on'])::text from pg_class where oid = 'public.episodes_catalog'::regclass$q$, 'true'),
      ('episodes_catalog', 'owner', 'anon and authenticated hold SELECT and nothing else; PUBLIC nothing', $q$select string_agg(g, ',' order by g) from (select case when a.grantee = 0 then 'PUBLIC' else a.grantee::regrole::text end || ':' || a.privilege_type as g from pg_class c, aclexplode(c.relacl) a where c.oid = 'public.episodes_catalog'::regclass and (a.grantee = 0 or a.grantee in ('anon'::regrole, 'authenticated'::regrole))) x$q$, 'anon:SELECT,authenticated:SELECT'),
      ('episodes_catalog', 'owner', 'its comment names both counts', $q$select (obj_description('public.episodes_catalog'::regclass, 'pg_class') like '%like_count%comment_count%')::text$q$, 'true'),
      ('episodes_catalog', 'owner', 'its rows and counts are the live rule''s, from the tables themselves', $q$select count(*) from ((select ec.id, ec.like_count, ec.comment_count from public.episodes_catalog ec except all select e.id, (select count(*)::integer from public.episode_likes l where l.episode_id = e.id), (select count(*)::integer from public.comments c left join public.comments p on p.id = c.parent_id where c.episode_id = e.id and c.status = 'visible' and (c.parent_id is null or p.status = 'visible')) from public.episodes e join public.series s on s.id = e.series_id join public.video_assets v on v.id = e.video_asset_id where s.status = 'published' and e.publish_at <= now() and v.status = 'ready') union all (select e.id, (select count(*)::integer from public.episode_likes l where l.episode_id = e.id), (select count(*)::integer from public.comments c left join public.comments p on p.id = c.parent_id where c.episode_id = e.id and c.status = 'visible' and (c.parent_id is null or p.status = 'visible')) from public.episodes e join public.series s on s.id = e.series_id join public.video_assets v on v.id = e.video_asset_id where s.status = 'published' and e.publish_at <= now() and v.status = 'ready' except all select ec.id, ec.like_count, ec.comment_count from public.episodes_catalog ec)) d$q$, '0'),
      ('comments', 'owner', 'every comment''s own counts are right', $q$select count(*) from public.comments c where c.user_id like '{PREFIX}%' and (c.reply_count <> (select count(*) from public.comments r where r.parent_id = c.id and r.status = 'visible') or c.report_count <> (select count(*) from public.comment_reports r where r.comment_id = c.id))$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 21. delete_viewer_rows()
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('comments', 'owner', 'Y comments on episode 12', $q$insert into public.comments (id, episode_id, series_id, user_id, body) values ({y1}, {P12}, {SP}, {Y}, 'y1')$q$, 'rows=1'),
      ('comments', 'owner', 'X comments there twice, replies to itself and to Y', $q$insert into public.comments (id, episode_id, series_id, user_id, parent_id, body) values ({x1}, {P12}, {SP}, {X}, null, 'x1'), ({x2}, {P12}, {SP}, {X}, {y1}, 'x2'), ({x3}, {P12}, {SP}, {X}, {x1}, 'x3')$q$, 'rows=3'),
      ('comments', 'owner', 'Y replies to X', $q$insert into public.comments (id, episode_id, series_id, user_id, parent_id, body) values ({y2}, {P12}, {SP}, {Y}, {x1}, 'y2')$q$, 'rows=1'),
      ('comment_likes', 'owner', 'Y likes it', $q$insert into public.comment_likes (user_id, comment_id) values ({Y}, {x1})$q$, 'rows=1'),
      ('comment_reports', 'owner', 'and reports it', $q$insert into public.comment_reports (comment_id, reporter_id, reason) values ({x1}, {Y}, 'other')$q$, 'rows=1'),
      ('viewer_blocks', 'owner', 'X blocks Y, and Y blocks X', $q$insert into public.viewer_blocks (blocker_id, blocked_id) values ({X}, {Y}), ({Y}, {X})$q$, 'rows=2'),
      ('episode_likes', 'owner', 'X and Y like episode 5', $q$insert into public.episode_likes (user_id, episode_id, series_id) values ({X}, {P5}, {SP}), ({Y}, {P5}, {SP})$q$, 'rows=2'),
      ('watch_progress', 'owner', 'X''s row in watch_progress', $q$insert into public.watch_progress (user_id, episode_id, series_id, position_seconds) values ({X}, {P5}, {SP}, 5)$q$, 'rows=1'),
      ('follows', 'owner', 'X''s row in follows', $q$insert into public.follows (user_id, series_id) values ({X}, {SP})$q$, 'rows=1'),
      ('viewer_profiles', 'owner', 'X''s row in viewer_profiles', $q$insert into public.viewer_profiles (user_id) values ({X})$q$, 'rows=1'),
      ('episode_unlocks', 'owner', 'X''s row in episode_unlocks', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({X}, {P2}, {SP}, 'coins')$q$, 'rows=1'),
      ('coin_accounts', 'owner', 'X''s row in coin_accounts', $q$insert into public.coin_accounts (user_id) values ({X})$q$, 'rows=1'),
      ('coin_lots', 'owner', 'X''s row in coin_lots', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, source, source_ref) values ({X}, 'purchased', 5, 5, 'purchase', 'rlstest-comments-x')$q$, 'rows=1'),
      ('coin_transactions', 'owner', 'X''s row in coin_transactions', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({X}, 'credit', 5, 5)$q$, 'rows=1'),
      ('coin_pending_refunds', 'owner', 'X''s row in coin_pending_refunds', $q$insert into public.coin_pending_refunds (source_ref, user_id) values ('rlstest-comments-refund', {X})$q$, 'rows=1'),
      ('daily_checkins', 'owner', 'X''s row in daily_checkins', $q$insert into public.daily_checkins (user_id, local_date, streak_day, coins) values ({X}, '2000-01-01', 1, 5)$q$, 'rows=1'),
      ('reward_tasks', 'owner', 'X''s row in reward_tasks', $q$insert into public.reward_tasks (slug, label, coins, cadence, rule) values ('rlstest_comments', 'rlstest', 5, 'once', '{"type": "follows", "count": 1}')$q$, 'rows=1'),
      ('task_claims', 'owner', 'X''s row in task_claims', $q$insert into public.task_claims (user_id, task_slug, period_key, coins) values ({X}, 'rlstest_comments', 'once', 5)$q$, 'rows=1'),
      ('commenters', 'owner', 'X''s row in commenters', $q$insert into public.commenters (user_id, display_name) values ({X}, 'Xena')$q$, 'rows=1'),
      ('comment_likes', 'owner', 'X''s row in comment_likes', $q$insert into public.comment_likes (user_id, comment_id) values ({X}, {y1})$q$, 'rows=1'),
      ('comment_reports', 'owner', 'X''s row in comment_reports', $q$insert into public.comment_reports (comment_id, reporter_id, reason) values ({y1}, {X}, 'spam')$q$, 'rows=1'),
      ('comments', 'owner', 'before: Y''s comment has X''s reply, like and report; the episode''s likes are 2', $q$select c.reply_count || ':' || c.like_count || ':' || c.report_count || ':' || (select like_count from public.episode_like_counts where episode_id = {P5}) from public.comments c where c.id = {y1}$q$, '1:1:1:2'),
      ('comments', 'owner', 'remembers the episode''s count', $q$select set_config('rlstest.p12', (select visible_count::text from public.episode_comment_counts where episode_id = {P12}), true) is not null$q$, 'true'),
      ('locks', 'owner', 'X holds neither lock', $q$select ({HELD}'commenter:' || {X}, 0)) || ':' || ({HELD}'viewer:' || {X}, 0))$q$, '0:0'),
      ('delete_viewer_rows', 'service', 'an id that isn''t a Clerk id is refused', $q$select public.delete_viewer_rows('nobody')$q$, 'error 22023'),
      ('delete_viewer_rows', 'service', 'a null too', $q$select public.delete_viewer_rows(null)$q$, 'error 22023'),
      ('delete_viewer_rows', 'service', 'a count for each table', $q$select (public.delete_viewer_rows({X}) = '{"follows": 1, "comments": 3, "coin_lots": 1, "commenters": 1, "task_claims": 1, "comment_likes": 1, "coin_accounts": 1, "episode_likes": 1, "viewer_blocks": 2, "daily_checkins": 1, "watch_progress": 1, "comment_reports": 1, "episode_unlocks": 1, "viewer_profiles": 1, "coin_transactions": 1, "coin_pending_refunds": 1}'::jsonb)::text$q$, 'true'),
      ('locks', 'owner', 'both of X''s locks were taken', $q$select ({HELD}'commenter:' || {X}, 0)) || ':' || ({HELD}'viewer:' || {X}, 0))$q$, '1:1'),
      ('delete_viewer_rows', 'owner', 'nothing of X''s is left anywhere, the blocks both ways included', $q$select (select count(*) from public.watch_progress where user_id = {X}) + (select count(*) from public.follows where user_id = {X}) + (select count(*) from public.episode_likes where user_id = {X}) + (select count(*) from public.viewer_profiles where user_id = {X}) + (select count(*) from public.comments where user_id = {X}) + (select count(*) from public.comment_likes where user_id = {X}) + (select count(*) from public.comment_reports where reporter_id = {X}) + (select count(*) from public.commenters where user_id = {X}) + (select count(*) from public.viewer_blocks where blocker_id = {X}) + (select count(*) from public.viewer_blocks where blocked_id = {X}) + (select count(*) from public.episode_unlocks where user_id = {X}) + (select count(*) from public.coin_accounts where user_id = {X}) + (select count(*) from public.coin_lots where user_id = {X}) + (select count(*) from public.coin_transactions where user_id = {X}) + (select count(*) from public.coin_pending_refunds where user_id = {X}) + (select count(*) from public.daily_checkins where user_id = {X}) + (select count(*) from public.task_claims where user_id = {X})$q$, '0'),
      ('comments', 'owner', 'Y''s reply, like and report under X''s comment went with it, by design', $q$select (select count(*) from public.comments where id in ({x1}, {x2}, {x3}, {y2})) || ':' || (select count(*) from public.comment_likes where comment_id = {x1}) || ':' || (select count(*) from public.comment_reports where comment_id = {x1})$q$, '0:0:0'),
      ('comments', 'owner', 'Y''s own comment is kept, its counts down', $q$select c.body || ':' || c.reply_count || ':' || c.like_count || ':' || c.report_count from public.comments c where c.id = {y1}$q$, 'y1:0:0:0'),
      ('episode_comment_counts', 'owner', 'the episode''s count is down by four', $q$select current_setting('rlstest.p12')::int - visible_count from public.episode_comment_counts where episode_id = {P12}$q$, '4'),
      ('episode_like_counts', 'owner', 'and episode 5''s likes by one', $q$select like_count from public.episode_like_counts where episode_id = {P5}$q$, '1'),
      ('commenters', 'owner', 'Y''s other rows are kept', $q$select (select count(*) from public.commenters where user_id = {Y}) || ':' || (select count(*) from public.episode_likes where user_id = {Y}) || ':' || (select count(*) from public.viewer_blocks where blocker_id = {Y} or blocked_id = {Y})$q$, '1:1:0'),
      ('delete_viewer_rows', 'service', 'a second call answers zeros', $q$select (public.delete_viewer_rows({X}) = '{"follows": 0, "comments": 0, "coin_lots": 0, "commenters": 0, "task_claims": 0, "comment_likes": 0, "coin_accounts": 0, "episode_likes": 0, "viewer_blocks": 0, "daily_checkins": 0, "watch_progress": 0, "comment_reports": 0, "episode_unlocks": 0, "viewer_profiles": 0, "coin_transactions": 0, "coin_pending_refunds": 0}'::jsonb)::text$q$, 'true'),
      ('post_comment', 'X', 'and X''s next comment finds no name', $q$select s.x ->> 'status' from (select public.post_comment({P11}, null, 'ghost') as x offset 0) s$q$, 'name_needed'),
      ('delete_viewer_rows', 'owner', 'its tables are exactly the live schema''s that hold a viewer''s id (a new one joins it in its own migration)', $q$select coalesce((select string_agg(x.t, ',' order by x.t) from ((select distinct c.relname::text as t from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not a.attisdropped and a.attname in ('user_id', 'reporter_id', 'blocker_id', 'blocked_id', 'viewer_id', 'author_id') and c.relname not in ('push_tokens', 'reading_positions', 'library_items', 'unlocks', 'entitlements') except select k from jsonb_object_keys(public.delete_viewer_rows({Z})) k) union all (select k from jsonb_object_keys(public.delete_viewer_rows({Z})) k except select c.relname::text from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and not a.attisdropped and a.attname in ('user_id', 'reporter_id', 'blocker_id', 'blocked_id', 'viewer_id', 'author_id'))) x), 'the same')$q$, 'the same')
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
        when 'fakeadmin' then json_build_object('sub', prefix || 'C', 'role', 'admin')::text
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

  insert into drama_comments_results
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
from drama_comments_results
order by n;
