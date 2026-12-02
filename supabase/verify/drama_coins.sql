-- Verification for the micro-drama money (migrations 20261202120324,
-- 20261202120332 and 20261202120338; the mobile app's prompt D05;
-- architecture § 9.13): coin_packs, the ledger (coin_accounts, coin_lots,
-- coin_transactions), episode_unlocks, coin_pending_refunds, app_config's two
-- money columns, the unlock and wallet functions, the server's credit, refund
-- and expiry, the admin functions and the expiry job. The lock rule's own
-- script is drama_playback_grants.sql.
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/drama_coins.sql
--
-- LEAVES NOTHING BEHIND. Every row it seeds or writes is created inside a
-- subtransaction that ends by raising on purpose, which rolls all of it back
-- whatever client runs the file: the series, episodes, videos, packs,
-- entitlements, accounts, lots, transactions, unlocks, pending refunds, an
-- activity_log entry, app_config's values for the run, and the broadcast
-- messages its catalogue writes send. Only the pass/fail report survives, in
-- a temp table that disappears with the session.
--
-- REAL ROWS MAY EXIST (it runs for years): every check counts only its own
-- ids, "rlstest" packs and "rlstest-" source refs, never a table's total. A
-- real active first top-up pack is turned off for the run, so this script's
-- is the one the quote offers. The expiry checks allow for real expired lots
-- (the job is called for real, inside the rollback): they look only at this
-- script's viewers, whose lots are dated long before any real one.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims, which is what auth.jwt() reads. The fake Clerk ids
-- (user_rlstestCoins*, letters and digits as coin_accounts.user_id requires)
-- no real account can have:
--   anon     the guest: no token
--   A, B     two viewers: signed in, no role
--   S        a Talebrim Unlimited subscriber (an active ad_free entitlement)
--   E        a viewer whose plan ended an hour ago
--   Z        a probe viewer (a turned-off pack's credit, the odd split)
--   C        a viewer who only sets auto-unlock (a key no call took yet)
--   admin    metadata.role = admin
--   service  service_role (sync-purchases, the webhook, the expiry job)
--   owner    the migration owner: seeds, inspects, deletes
--
-- What it seeds, every slug, title, pack and vendor id starting "rlstest":
--   app_config for the run: 15% off the rest of a series, earned coins for 30
--     days, free after a wait off (drama_rewards.sql proves it on);
--   series P, published, 20 coins an episode: 1 free; 2 to 7 locked; all
--     live; 8 locked and scheduled for tomorrow; 9 locked, its video still
--     processing;
--   series D, a draft: one locked episode on a ready video, published in the
--     past;
--   packs rlstest_coins_100 (100 + 10 bonus, "best value"), rlstest_first
--     (the first top-up, 50 + 50) and rlstest_off (30, turned off);
--   S's active plan and E's ended one.
-- A's coins, given as the checks go: 110 bought (rlstest-txn-1), then earned
-- lots of 30 (ending in 2 days), 20 (in 10) and 15 (ended on 2000-01-01, its
-- coins left, as if the job hadn't run).
--
-- The clock: everything runs in ONE transaction, where now() stands still and
-- clock_timestamp() doesn't. Lots and transactions take clock_timestamp(), so
-- the order they are written in is their order.
--
-- THE VIEWER'S LOCK is a transaction-level advisory lock, so once a function
-- takes a viewer's key the run holds it to the end. The lock checks look at a
-- viewer before and after the first call that takes their key (an unlock
-- takes it before it answers anything, even already_open).
--
-- Run order: the checks that take something away (deleting episodes) come
-- last. B's unlocks given by the owner come after the checks that need B
-- without them.
--
-- A missing precondition (the migrations, app_config's row) raises VF001 and
-- the run stops.
--
-- Expected outcomes: a plain value for a select, "rows=N" for a statement
-- that runs, or "error NNNNN" for one that must be refused: 42501
-- (insufficient privilege, or a row level security violation), 23503 (foreign
-- key), 23505 (unique), 23514 (check), 22023 (an invalid argument).

create temp table drama_coins_results (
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
  viewer_a constant text := 'user_rlstestCoinsA';
  viewer_b constant text := 'user_rlstestCoinsB';
  subscriber constant text := 'user_rlstestCoinsS';
  ended constant text := 'user_rlstestCoinsE';
  probe constant text := 'user_rlstestCoinsZ';
  switcher constant text := 'user_rlstestCoinsC';
  admin_id constant text := 'user_rlstestCoinsAdmin';
  p uuid := gen_random_uuid();
  d uuid := gen_random_uuid();
  vp1 uuid := gen_random_uuid();
  vp2 uuid := gen_random_uuid();
  vp3 uuid := gen_random_uuid();
  vp4 uuid := gen_random_uuid();
  vp5 uuid := gen_random_uuid();
  vp6 uuid := gen_random_uuid();
  vp7 uuid := gen_random_uuid();
  vp8 uuid := gen_random_uuid();
  vp9 uuid := gen_random_uuid();
  vd1 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid();
  p2 uuid := gen_random_uuid();
  p3 uuid := gen_random_uuid();
  p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid();
  p6 uuid := gen_random_uuid();
  p7 uuid := gen_random_uuid();
  p8 uuid := gen_random_uuid();
  p9 uuid := gen_random_uuid();
  d1 uuid := gen_random_uuid();
  -- An episode and a series id that exist nowhere.
  nope uuid := gen_random_uuid();
  -- The seventeen functions, as regprocedure text.
  fns constant text := $f$'public.episode_watch_state(uuid,text)'::regprocedure, 'public.can_watch_episode(uuid)'::regprocedure, 'public.playback_grants(text,uuid[])'::regprocedure, 'public.coin_balance(text)'::regprocedure, 'public.credit_coins(text,text,integer,text,text,timestamptz)'::regprocedure, 'public.spend_coins(text,integer,text)'::regprocedure, 'public.unlock_quote(uuid)'::regprocedure, 'public.unlock_episode(uuid,integer)'::regprocedure, 'public.unlock_rest_of_series(uuid,integer)'::regprocedure, 'public.set_auto_unlock(boolean)'::regprocedure, 'public.coin_summary()'::regprocedure, 'public.coin_history(timestamptz,integer)'::regprocedure, 'public.credit_coin_purchase(text,text,text)'::regprocedure, 'public.refund_coin_purchase(text,text)'::regprocedure, 'public.expire_earned_coins()'::regprocedure, 'public.admin_viewer_summary(text)'::regprocedure, 'public.admin_adjust_coins(text,integer,text,text)'::regprocedure$f$;
  -- The six tables, as regclass text.
  tbls constant text := $f$'public.coin_packs'::regclass, 'public.coin_accounts'::regclass, 'public.coin_lots'::regclass, 'public.coin_transactions'::regclass, 'public.episode_unlocks'::regclass, 'public.coin_pending_refunds'::regclass$f$;
  -- A viewer's key in pg_locks, held by this session: a bigint advisory key
  -- shows its high half in classid and its low half in objid.
  held constant text := $f$select count(*) from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() and granted and objsubid = 1 and ((classid::bigint << 32) | objid::bigint) = hashtextextended('viewer:' || $f$;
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

    if to_regclass('public.coin_packs') is null
      or to_regclass('public.coin_accounts') is null
      or to_regclass('public.coin_lots') is null
      or to_regclass('public.coin_transactions') is null
      or to_regclass('public.episode_unlocks') is null
      or to_regclass('public.coin_pending_refunds') is null
      or to_regprocedure('public.unlock_episode(uuid,integer)') is null
      or to_regprocedure('public.expire_earned_coins()') is null
      or to_regprocedure('public.admin_adjust_coins(text,integer,text,text)') is null then
      raise exception using errcode = 'VF001', message = 'the money migrations (20261202120324 and 20261202120332) are not applied';
    end if;

    if not exists (select 1 from public.app_config where id = 1) then
      raise exception using errcode = 'VF001', message = 'app_config has no row';
    end if;

    -- Seeded as the owner, which RLS does not restrict. A real active first
    -- top-up pack is turned off for the run, so rlstest_first is the one.
    update public.coin_packs
    set is_active = false
    where is_first_top_up
      and is_active
      and product_id not like 'rlstest%';

    update public.app_config
    set rest_of_series_discount_pct = 15,
        earned_coin_expiry_days = 30,
        wait_unlock_enabled = false
    where id = 1;

    insert into public.series (id, slug, title, status, coins_per_episode, free_episode_count) values
      (p, 'rlstest-coins-p', 'rlstest P', 'published', 20, 1),
      (d, 'rlstest-coins-d', 'rlstest D', 'draft', 20, 0);

    insert into public.video_assets (id, provider, provider_asset_id, status, duration_seconds) values
      (vp1, 'cloudflare_stream', 'rlstest-coins-p1', 'ready', 90),
      (vp2, 'cloudflare_stream', 'rlstest-coins-p2', 'ready', 90),
      (vp3, 'cloudflare_stream', 'rlstest-coins-p3', 'ready', 90),
      (vp4, 'cloudflare_stream', 'rlstest-coins-p4', 'ready', 90),
      (vp5, 'cloudflare_stream', 'rlstest-coins-p5', 'ready', 90),
      (vp6, 'cloudflare_stream', 'rlstest-coins-p6', 'ready', 90),
      (vp7, 'cloudflare_stream', 'rlstest-coins-p7', 'ready', 90),
      (vp8, 'cloudflare_stream', 'rlstest-coins-p8', 'ready', 90),
      (vp9, 'cloudflare_stream', 'rlstest-coins-p9', 'processing', null),
      (vd1, 'cloudflare_stream', 'rlstest-coins-d1', 'ready', 90);

    insert into public.episodes (id, series_id, number, access, publish_at, video_asset_id) values
      (p1, p, 1, 'free', now() - interval '1 day', vp1),
      (p2, p, 2, 'locked', now() - interval '1 day', vp2),
      (p3, p, 3, 'locked', now() - interval '1 day', vp3),
      (p4, p, 4, 'locked', now() - interval '1 day', vp4),
      (p5, p, 5, 'locked', now() - interval '1 day', vp5),
      (p6, p, 6, 'locked', now() - interval '1 day', vp6),
      (p7, p, 7, 'locked', now() - interval '1 day', vp7),
      (p8, p, 8, 'locked', now() + interval '1 day', vp8),
      (p9, p, 9, 'locked', now() - interval '1 day', vp9),
      (d1, d, 1, 'locked', now() - interval '1 day', vd1);

    insert into public.coin_packs (product_id, coins, bonus_coins, is_first_top_up, badge, sort, is_active) values
      ('rlstest_coins_100', 100, 10, false, 'best_value', 20, true),
      ('rlstest_first', 50, 50, true, null, 10, true),
      ('rlstest_off', 30, 0, false, null, 30, false);

    insert into public.entitlements (user_id, entitlement, expires_at, store, environment) values
      (subscriber, 'ad_free', now() + interval '1 hour', 'test_store', 'sandbox'),
      (ended, 'ad_free', now() - interval '1 hour', 'test_store', 'sandbox');

    subs := jsonb_build_object(
      '{A}', quote_literal(viewer_a),
      '{B}', quote_literal(viewer_b),
      '{S}', quote_literal(subscriber),
      '{E}', quote_literal(ended),
      '{Z}', quote_literal(probe),
      '{C}', quote_literal(switcher),
      '{ADMIN}', quote_literal(admin_id),
      '{P}', quote_literal(p::text),
      '{D}', quote_literal(d::text),
      '{P1}', quote_literal(p1::text),
      '{P2}', quote_literal(p2::text),
      '{P3}', quote_literal(p3::text),
      '{P4}', quote_literal(p4::text),
      '{P5}', quote_literal(p5::text),
      '{P6}', quote_literal(p6::text),
      '{P7}', quote_literal(p7::text),
      '{P8}', quote_literal(p8::text),
      '{P9}', quote_literal(p9::text),
      '{D1}', quote_literal(d1::text),
      '{NOPE}', quote_literal(nope::text),
      '{FNS}', fns,
      '{TBLS}', tbls,
      '{HELD}', held
    );

    -- -----------------------------------------------------------------------
    -- 1. The seeds
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes_catalog', 'anon', 'P''s live episodes are 1 to 7 (8 is scheduled, 9''s video is processing)', $q$select string_agg(number || ':' || access, ',' order by number) from public.episodes_catalog where series_id = {P}$q$, '1:free,2:locked,3:locked,4:locked,5:locked,6:locked,7:locked'),
      ('episodes_catalog', 'anon', 'D, a draft, has no live episode', $q$select count(*) from public.episodes_catalog where series_id = {D}$q$, '0'),
      ('entitlements', 'S', 'S is really a subscriber (has_active_plan() true)', $q$select public.has_active_plan()$q$, 'true'),
      ('entitlements', 'E', 'E''s plan has really ended (has_active_plan() false)', $q$select public.has_active_plan()$q$, 'false'),
      ('admin', 'admin', 'is really an admin (is_admin() true)', $q$select public.is_admin()$q$, 'true'),
      ('app_config', 'owner', 'the run''s money settings: 15% off, 30 days', $q$select rest_of_series_discount_pct || ':' || earned_coin_expiry_days from public.app_config where id = 1$q$, '15:30'),
      ('coin_packs', 'owner', 'no other active first top-up pack', $q$select count(*) from public.coin_packs where is_first_top_up and is_active and product_id <> 'rlstest_first'$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 2. The six tables: grants, policies, keys, indexes, triggers, checks
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('tables', 'owner', 'row level security is on for all six', $q$select count(*) from pg_class where oid in ({TBLS}) and relrowsecurity$q$, '6'),
      ('tables', 'owner', 'authenticated holds exactly the planned privileges', $q$select string_agg(table_name::text || ':' || privilege_type::text, ',' order by table_name::text collate "C", privilege_type::text collate "C") from information_schema.role_table_grants where table_schema = 'public' and table_name in ('coin_packs', 'coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks', 'coin_pending_refunds') and grantee = 'authenticated'$q$,
        'coin_accounts:SELECT,coin_lots:SELECT,coin_packs:DELETE,coin_packs:INSERT,coin_packs:SELECT,coin_packs:UPDATE,coin_transactions:SELECT,episode_unlocks:SELECT'),
      ('tables', 'owner', 'anon and PUBLIC hold nothing on them', $q$select count(*) from pg_class c, aclexplode(c.relacl) a where c.oid in ({TBLS}) and (a.grantee = 0 or a.grantee = 'anon'::regrole)$q$, '0'),
      ('tables', 'owner', 'service_role keeps select, insert, update and delete on all six', $q$select count(*) from pg_class c where c.oid in ({TBLS}) and has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete')$q$, '6'),

      ('policies', 'owner', 'one policy per planned command, each for authenticated only; none on coin_pending_refunds', $q$select string_agg(tablename::text || '.' || policyname::text || ':' || cmd || ':' || array_to_string(roles, '+'), ',' order by tablename::text collate "C", policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename in ('coin_packs', 'coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks', 'coin_pending_refunds')$q$,
        'coin_accounts.coin_accounts_select:SELECT:authenticated,coin_lots.coin_lots_select:SELECT:authenticated,coin_packs.coin_packs_delete:DELETE:authenticated,coin_packs.coin_packs_insert:INSERT:authenticated,coin_packs.coin_packs_select:SELECT:authenticated,coin_packs.coin_packs_update:UPDATE:authenticated,coin_transactions.coin_transactions_select:SELECT:authenticated,episode_unlocks.episode_unlocks_select:SELECT:authenticated'),
      ('policies', 'owner', 'the four viewer tables'' policies test the caller''s own sub', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks') and qual like '%user_id = ( SELECT (auth.jwt() ->> ''sub''::text)%'$q$, '4'),
      ('policies', 'owner', 'no viewer table has an is_admin() branch', $q$select count(*) from pg_policies where schemaname = 'public' and tablename in ('coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks') and (coalesce(qual, '') || ' ' || coalesce(with_check, '')) like '%is_admin%'$q$, '0'),
      ('policies', 'owner', 'packs: viewers read the active ones, admins all; admins write', $q$select string_agg(policyname::text || ':' || (coalesce(qual, '') like '%is_active%')::text || ':' || ((coalesce(qual, '') || coalesce(with_check, '')) like '%is_admin()%')::text, ',' order by policyname::text collate "C") from pg_policies where schemaname = 'public' and tablename = 'coin_packs'$q$,
        'coin_packs_delete:false:true,coin_packs_insert:false:true,coin_packs_select:true:true,coin_packs_update:false:true'),

      ('keys', 'owner', 'each foreign key, its target, and what deleting or updating the target does', $q$select string_agg(cl.relname::text || '.' || co.conname::text || ':' || fr.relname::text || ':' || co.confdeltype::text || co.confupdtype::text, ',' order by cl.relname::text collate "C", co.conname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_class fr on fr.oid = co.confrelid where co.contype = 'f' and co.conrelid in ({TBLS})$q$,
        'coin_lots.coin_lots_user_id_fkey:coin_accounts:ca,coin_transactions.coin_transactions_user_id_fkey:coin_accounts:ca,episode_unlocks.episode_unlocks_episode_id_series_id_fkey:episodes:rc'),
      ('keys', 'owner', 'the unlocks'' pair key is (episode_id, series_id) against episodes (id, series_id)', $q$select (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum) || '>' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.confkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.confrelid and a.attnum = k.attnum) from pg_constraint co where co.conname = 'episode_unlocks_episode_id_series_id_fkey'$q$,
        'episode_id+series_id>id+series_id'),
      ('keys', 'owner', 'the primary keys', $q$select string_agg(cl.relname::text || ':' || (select string_agg(a.attname::text, '+' order by k.i) from unnest(co.conkey) with ordinality as k(attnum, i) join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum), ',' order by cl.relname::text collate "C") from pg_constraint co join pg_class cl on cl.oid = co.conrelid where co.contype = 'p' and co.conrelid in ({TBLS})$q$,
        'coin_accounts:user_id,coin_lots:id,coin_packs:product_id,coin_pending_refunds:source_ref,coin_transactions:id,episode_unlocks:user_id+episode_id'),
      ('keys', 'owner', 'a lot is unique by (source, source_ref)', $q$select pg_get_constraintdef(oid) from pg_constraint where conname = 'coin_lots_source_source_ref_key'$q$, 'UNIQUE (source, source_ref)'),

      ('indexes', 'owner', 'the six tables'' indexes', $q$select string_agg(indexname::text, ',' order by indexname::text collate "C") from pg_indexes where schemaname = 'public' and tablename in ('coin_packs', 'coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks', 'coin_pending_refunds')$q$,
        'coin_accounts_pkey,coin_lots_expires_at_idx,coin_lots_pkey,coin_lots_source_source_ref_key,coin_lots_user_id_bucket_expires_at_idx,coin_lots_user_id_created_at_idx,coin_packs_one_active_first_top_up_idx,coin_packs_pkey,coin_pending_refunds_pkey,coin_transactions_pkey,coin_transactions_user_id_created_at_idx,episode_unlocks_episode_id_series_id_idx,episode_unlocks_pkey,episode_unlocks_user_id_series_id_source_created_at_idx'),
      ('indexes', 'owner', 'one active first top-up pack: a partial unique index', $q$select (pg_get_indexdef('public.coin_packs_one_active_first_top_up_idx'::regclass) like 'CREATE UNIQUE INDEX%WHERE (is_first_top_up AND is_active)')::text$q$, 'true'),
      ('indexes', 'owner', 'the spending index holds lots with coins left', $q$select (pg_get_indexdef('public.coin_lots_user_id_bucket_expires_at_idx'::regclass) like '%(user_id, bucket, expires_at) WHERE (remaining > 0)')::text$q$, 'true'),
      ('indexes', 'owner', 'the expiry index holds earned lots with coins left', $q$select (pg_get_indexdef('public.coin_lots_expires_at_idx'::regclass) like '%(expires_at) WHERE ((bucket = ''earned''::text) AND (remaining > 0))')::text$q$, 'true'),
      ('indexes', 'owner', 'the history index runs newest first', $q$select (pg_get_indexdef('public.coin_transactions_user_id_created_at_idx'::regclass) like '%(user_id, created_at DESC)')::text$q$, 'true'),

      -- tgtype bits: 1 row, 2 before, 4 insert, 8 delete, 16 update.
      ('triggers', 'owner', 'the two updated_at triggers, and no other', $q$select string_agg(t.tgname::text || ':' || pr.proname::text || ':' || t.tgtype::text, ',' order by t.tgname::text collate "C") from pg_trigger t join pg_proc pr on pr.oid = t.tgfoid where t.tgrelid in ({TBLS}) and not t.tgisinternal$q$,
        'coin_accounts_set_updated_at:set_updated_at:19,coin_packs_set_updated_at:set_updated_at:19'),
      ('checks', 'owner', 'the six tables'' check constraints', $q$select string_agg(conname::text, ',' order by conname::text collate "C") from pg_constraint where contype = 'c' and conrelid in ({TBLS})$q$,
        'coin_accounts_debt_non_negative,coin_accounts_user_id_format,coin_lots_bucket_check,coin_lots_earned_expire,coin_lots_original_amount_positive,coin_lots_purchased_never_expire,coin_lots_remaining_range,coin_lots_source_bucket,coin_lots_source_check,coin_packs_badge_check,coin_packs_bonus_coins_non_negative,coin_packs_coins_positive,coin_packs_product_id_format,coin_transactions_amount_sign,coin_transactions_balance_after_non_negative,coin_transactions_kind_check,episode_unlocks_coins_spent_non_negative,episode_unlocks_source_check'),
      ('columns', 'owner', 'lots and transactions take clock_timestamp(), unlocks now()', $q$select string_agg(table_name::text || ':' || column_default, ',' order by table_name::text collate "C") from information_schema.columns where table_schema = 'public' and column_name = 'created_at' and table_name in ('coin_lots', 'coin_transactions', 'episode_unlocks')$q$,
        'coin_lots:clock_timestamp(),coin_transactions:clock_timestamp(),episode_unlocks:now()'),
      ('columns', 'owner', 'no price or currency column anywhere in the six', $q$select count(*) from information_schema.columns where table_schema = 'public' and table_name in ('coin_packs', 'coin_accounts', 'coin_lots', 'coin_transactions', 'episode_unlocks', 'coin_pending_refunds') and (column_name like '%price%' or column_name like '%currency%')$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 3. app_config's money settings, and what D05 leaves alone
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('app_config', 'owner', 'two new integer columns, not null, defaulting to the owner''s 30 and 15', $q$select string_agg(column_name::text || ':' || data_type::text || ':' || is_nullable::text || ':' || column_default, ',' order by column_name::text collate "C") from information_schema.columns where table_schema = 'public' and table_name = 'app_config' and column_name in ('rest_of_series_discount_pct', 'earned_coin_expiry_days')$q$,
        'earned_coin_expiry_days:integer:NO:30,rest_of_series_discount_pct:integer:NO:15'),
      ('app_config', 'owner', 'a discount of 51 is refused', $q$update public.app_config set rest_of_series_discount_pct = 51 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'a discount of -1 is refused', $q$update public.app_config set rest_of_series_discount_pct = -1 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'an expiry of 0 days is refused', $q$update public.app_config set earned_coin_expiry_days = 0 where id = 1$q$, 'error 23514'),
      ('app_config', 'owner', 'a discount of 50 is accepted', $q$update public.app_config set rest_of_series_discount_pct = 50 where id = 1$q$, 'rows=1'),
      ('app_config', 'owner', 'and back to the run''s 15', $q$update public.app_config set rest_of_series_discount_pct = 15 where id = 1$q$, 'rows=1'),
      ('app_config', 'admin', 'the admin reads both (D13''s Money section)', $q$select rest_of_series_discount_pct || ':' || earned_coin_expiry_days from public.app_config where id = 1$q$, '15:30'),
      ('app_config', 'A', 'a viewer reads neither', $q$select count(*) from public.app_config$q$, '0'),
      ('reader_config', 'anon', 'reader_config() keeps D03''s four keys (step 13), with D08''s comments_enabled', $q$select string_agg(k, ',' order by k) from jsonb_object_keys(public.reader_config()) as k$q$, 'comments_enabled,default_coins_per_episode,min_supported_app_version,poster_cdn_domain,social_proof'),
      ('has_active_plan', 'owner', 'has_active_plan() is byte for byte as 20261002120000 made it', $q$select md5(pg_get_functiondef('public.has_active_plan()'::regprocedure))$q$, 'cf1d2c41fa360b1b6e0a86f4517d9dfd')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 4. coin_packs
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('coin_packs', 'A', 'a viewer sees only the active packs', $q$select string_agg(product_id, ',' order by product_id) from public.coin_packs where product_id like 'rlstest%'$q$, 'rlstest_coins_100,rlstest_first'),
      ('coin_packs', 'admin', 'the admin sees all three', $q$select string_agg(product_id, ',' order by product_id) from public.coin_packs where product_id like 'rlstest%'$q$, 'rlstest_coins_100,rlstest_first,rlstest_off'),
      ('coin_packs', 'A', 'a viewer can''t add a pack', $q$insert into public.coin_packs (product_id, coins) values ('rlstest_by_a', 10)$q$, 'error 42501'),
      ('coin_packs', 'A', 'or change one', $q$update public.coin_packs set coins = 1 where product_id like 'rlstest%'$q$, 'rows=0'),
      ('coin_packs', 'A', 'or delete one', $q$delete from public.coin_packs where product_id like 'rlstest%'$q$, 'rows=0'),
      ('coin_packs', 'A', 'or truncate', $q$truncate public.coin_packs$q$, 'error 42501'),
      ('coin_packs', 'owner', 'the packs are unchanged', $q$select string_agg(product_id || ':' || coins, ',' order by product_id) from public.coin_packs where product_id like 'rlstest%'$q$, 'rlstest_coins_100:100,rlstest_first:50,rlstest_off:30'),
      ('coin_packs', 'anon', 'the guest can''t read packs (refused)', $q$select count(*) from public.coin_packs$q$, 'error 42501'),
      ('coin_packs', 'admin', 'the admin adds a pack', $q$insert into public.coin_packs (product_id, coins) values ('rlstest_admin', 10)$q$, 'rows=1'),
      ('coin_packs', 'admin', 'changes it', $q$update public.coin_packs set bonus_coins = 5, badge = 'best_value' where product_id = 'rlstest_admin'$q$, 'rows=1'),
      ('coin_packs', 'admin', 'and deletes it', $q$delete from public.coin_packs where product_id = 'rlstest_admin'$q$, 'rows=1'),
      ('coin_packs', 'admin', 'a second active first top-up pack is refused', $q$insert into public.coin_packs (product_id, coins, is_first_top_up) values ('rlstest_first_2', 10, true)$q$, 'error 23505'),
      ('coin_packs', 'admin', 'a second, turned off, is accepted', $q$insert into public.coin_packs (product_id, coins, is_first_top_up, is_active) values ('rlstest_first_2', 10, true, false)$q$, 'rows=1'),
      ('coin_packs', 'admin', 'and turning it on is refused', $q$update public.coin_packs set is_active = true where product_id = 'rlstest_first_2'$q$, 'error 23505'),
      ('coin_packs', 'admin', 'it is deleted again', $q$delete from public.coin_packs where product_id = 'rlstest_first_2'$q$, 'rows=1'),
      ('coin_packs', 'owner', '0 coins are refused', $q$insert into public.coin_packs (product_id, coins) values ('rlstest_zero', 0)$q$, 'error 23514'),
      ('coin_packs', 'owner', 'a bonus of -1 is refused', $q$insert into public.coin_packs (product_id, coins, bonus_coins) values ('rlstest_neg', 10, -1)$q$, 'error 23514'),
      ('coin_packs', 'owner', 'a badge other than best_value is refused', $q$insert into public.coin_packs (product_id, coins, badge) values ('rlstest_hot', 10, 'hot')$q$, 'error 23514'),
      ('coin_packs', 'owner', 'a product id with capitals or spaces is refused', $q$insert into public.coin_packs (product_id, coins) values ('Rlstest Pack', 10)$q$, 'error 23514'),
      ('coin_packs', 'owner', 'an update carrying updated_at of 2000-01-01 succeeds', $q$update public.coin_packs set updated_at = '2000-01-01' where product_id = 'rlstest_off'$q$, 'rows=1'),
      ('coin_packs', 'owner', 'and ends with the server''s now()', $q$select (updated_at = now())::text from public.coin_packs where product_id = 'rlstest_off'$q$, 'true')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 5. A purchase's credit
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('credit_coin_purchase', 'owner', 'A holds no coins yet', $q$select (select count(*) from public.coin_accounts where user_id = {A}) || ':' || (select count(*) from public.coin_lots where user_id = {A})$q$, '0:0'),
      ('credit_coin_purchase', 'service', 'A''s purchase of rlstest_coins_100 is credited: 110', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-1') as r) x$q$, 'credited:110'),
      ('coin_lots', 'owner', 'one bought lot of 110, no expiry, by the transaction id', $q$select string_agg(bucket || ':' || original_amount || ':' || remaining || ':' || coalesce(expires_at::text, 'never') || ':' || source || ':' || source_ref, ',') from public.coin_lots where user_id = {A}$q$, 'purchased:110:110:never:purchase:rlstest-txn-1'),
      ('coin_transactions', 'owner', 'one credit of 110, balance 110, naming the lot and noted with the product', $q$select string_agg(t.kind || ':' || t.amount || ':' || t.balance_after || ':' || coalesce(t.note, '-') || ':' || (t.lot_id = l.id)::text, ',') from public.coin_transactions t join public.coin_lots l on l.user_id = t.user_id and l.source_ref = 'rlstest-txn-1' where t.user_id = {A}$q$, 'credit:110:110:rlstest_coins_100:true'),
      ('coin_accounts', 'owner', 'A''s account: first top-up set, no debt, auto-unlock off', $q$select (first_top_up_at = now())::text || ':' || debt || ':' || auto_unlock from public.coin_accounts where user_id = {A}$q$, 'true:0:false'),
      ('credit_coin_purchase', 'service', 'the same transaction again: already credited', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-1') as r) x$q$, 'already_credited:110'),
      ('credit_coin_purchase', 'owner', 'and nothing new: one lot, one transaction', $q$select (select count(*) from public.coin_lots where user_id = {A}) || ':' || (select count(*) from public.coin_transactions where user_id = {A})$q$, '1:1'),
      ('credit_coin_purchase', 'owner', 'Z''s key isn''t held yet', $q${HELD}{Z}, 0)$q$, '0'),
      ('credit_coin_purchase', 'service', 'a pack turned off still credits (Z, rlstest_off: 30)', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({Z}, 'rlstest_off', 'rlstest-txn-z') as r) x$q$, 'credited:30'),
      ('credit_coin_purchase', 'owner', 'and took Z''s lock', $q${HELD}{Z}, 0)$q$, '1'),
      ('credit_coin_purchase', 'service', 'a product no pack has: unknown_product, with the balance', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({A}, 'rlstest_nope', 'rlstest-txn-x') as r) x$q$, 'unknown_product:110'),
      ('credit_coin_purchase', 'service', 'an id that isn''t a Clerk id: invalid', $q$select public.credit_coin_purchase('not-a-clerk-id', 'rlstest_coins_100', 'rlstest-txn-y')::text$q$, '{"status": "invalid"}'),
      ('credit_coin_purchase', 'service', 'no id: invalid', $q$select public.credit_coin_purchase(null, 'rlstest_coins_100', 'rlstest-txn-y')::text$q$, '{"status": "invalid"}'),
      ('credit_coin_purchase', 'service', 'a blank product: invalid', $q$select public.credit_coin_purchase({A}, ' ', 'rlstest-txn-y')::text$q$, '{"status": "invalid"}'),
      ('credit_coin_purchase', 'service', 'a blank transaction id: invalid', $q$select public.credit_coin_purchase({A}, 'rlstest_coins_100', '  ')::text$q$, '{"status": "invalid"}'),
      ('credit_coin_purchase', 'service', 'no transaction id: invalid', $q$select public.credit_coin_purchase({A}, 'rlstest_coins_100', null)::text$q$, '{"status": "invalid"}'),
      ('credit_coin_purchase', 'owner', 'none of those wrote a lot', $q$select count(*) from public.coin_lots where source_ref in ('rlstest-txn-x', 'rlstest-txn-y')$q$, '0'),
      ('credit_coin_purchase', 'A', 'a viewer can''t credit a purchase', $q$select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-a')$q$, 'error 42501'),
      ('credit_coin_purchase', 'admin', 'nor can the admin', $q$select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-a')$q$, 'error 42501'),
      ('credit_coin_purchase', 'anon', 'nor the guest', $q$select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-a')$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 6. The checks refuse what can't be true
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('coin_lots', 'owner', 'a bought lot with an expiry is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 10, 10, now() + interval '1 day', 'purchase', 'rlstest-chk-1')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'an earned lot without one is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'earned', 10, 10, null, 'daily_reward', 'rlstest-chk-2')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'remaining above the original amount is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 10, 11, null, 'purchase', 'rlstest-chk-3')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'remaining below 0 is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 10, -1, null, 'purchase', 'rlstest-chk-4')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'a lot of 0 is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 0, 0, null, 'purchase', 'rlstest-chk-5')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'a bought lot from a daily reward is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 10, 10, null, 'daily_reward', 'rlstest-chk-6')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'an earned lot from a purchase is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'earned', 10, 10, now() + interval '1 day', 'purchase', 'rlstest-chk-7')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'a bucket other than purchased or earned is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'gold', 10, 10, null, 'admin', 'rlstest-chk-8')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'an unknown source is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'earned', 10, 10, now() + interval '1 day', 'gift', 'rlstest-chk-9')$q$, 'error 23514'),
      ('coin_lots', 'owner', 'a repeated (source, source_ref) is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'purchased', 10, 10, null, 'purchase', 'rlstest-txn-1')$q$, 'error 23505'),
      ('coin_lots', 'owner', 'the same ref under another source is another credit', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({Z}, 'earned', 5, 5, now() + interval '1 day', 'task', 'rlstest-txn-1')$q$, 'rows=1'),
      ('coin_lots', 'owner', 'and is taken away again', $q$delete from public.coin_lots where source = 'task' and source_ref = 'rlstest-txn-1'$q$, 'rows=1'),
      ('coin_lots', 'owner', 'a lot for a viewer with no account is refused', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ('user_rlstestCoinsNoAccount', 'purchased', 10, 10, null, 'purchase', 'rlstest-chk-10')$q$, 'error 23503'),
      ('coin_transactions', 'owner', 'a spend above 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'spend', 5, 0)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'a credit below 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'credit', -5, 0)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'an expiry above 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'expire', 5, 0)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'a refund above 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'refund', 5, 0)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'an adjustment of 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'adjust', 0, 0)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'a balance below 0 is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'credit', 5, -1)$q$, 'error 23514'),
      ('coin_transactions', 'owner', 'an unknown kind is refused', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'gift', 5, 0)$q$, 'error 23514'),
      ('coin_accounts', 'owner', 'an account whose id isn''t a Clerk id is refused', $q$insert into public.coin_accounts (user_id) values ('not-a-clerk-id')$q$, 'error 23514'),
      ('coin_accounts', 'owner', 'a debt below 0 is refused', $q$update public.coin_accounts set debt = -1 where user_id = {A}$q$, 'error 23514'),
      ('episode_unlocks', 'owner', 'an unknown unlock source is refused', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({A}, {P2}, {P}, 'stolen')$q$, 'error 23514'),
      ('episode_unlocks', 'owner', 'coins spent below 0 are refused', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source, coins_spent) values ({A}, {P2}, {P}, 'coins', -1)$q$, 'error 23514'),
      ('episode_unlocks', 'owner', 'an unlock naming P''s episode with D''s series_id is refused', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({A}, {P2}, {D}, 'gift')$q$, 'error 23503'),
      ('episode_unlocks', 'owner', 'an unlock of an episode that doesn''t exist is refused', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({A}, {NOPE}, {P}, 'gift')$q$, 'error 23503')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 7. The balance
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('coin_lots', 'owner', 'A earns 30 (2 days left), 20 (10 days) and 15 (ended 2000-01-01, not zeroed yet)', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) values ({A}, 'earned', 30, 30, now() + interval '2 days', 'daily_reward', 'rlstest-a-2d'), ({A}, 'earned', 20, 20, now() + interval '10 days', 'daily_reward', 'rlstest-a-10d'), ({A}, 'earned', 15, 15, '2000-01-01', 'daily_reward', 'rlstest-a-old')$q$, 'rows=3'),
      ('coin_summary', 'A', 'available 160: 110 bought, 50 earned (the ended 15 never counts), no debt', $q$select s ->> 'status' || ':' || (s -> 'balance' ->> 'available') || ':' || (s -> 'balance' ->> 'purchased') || ':' || (s -> 'balance' ->> 'earned') || ':' || (s -> 'balance' ->> 'debt') from (select public.coin_summary() as s) x$q$, 'ok:160:110:50:0'),
      ('coin_summary', 'A', 'expiring lists 30, then 20', $q$select string_agg(e ->> 'coins', ',' order by o) from (select public.coin_summary() as s) x, jsonb_array_elements(x.s -> 'expiring') with ordinality as t(e, o)$q$, '30,20'),
      ('coin_summary', 'A', 'with each lot''s date', $q$select ((s -> 'expiring' -> 0 ->> 'expires_at')::timestamptz = now() + interval '2 days' and (s -> 'expiring' -> 1 ->> 'expires_at')::timestamptz = now() + interval '10 days')::text from (select public.coin_summary() as s) x$q$, 'true'),
      ('coin_summary', 'A', 'auto-unlock off; the first top-up no longer offered', $q$select (s ->> 'auto_unlock') || ':' || (s ->> 'first_top_up_eligible') from (select public.coin_summary() as s) x$q$, 'false:false'),
      ('coin_summary', 'A', 'its keys', $q$select string_agg(k, ',' order by k) from (select public.coin_summary() as s) x, jsonb_object_keys(x.s) k$q$, 'auto_unlock,balance,expiring,first_top_up_eligible,status'),
      ('coin_summary', 'B', 'B, with no account: all 0, the first top-up offered', $q$select s ->> 'status' || ':' || (s -> 'balance' ->> 'available') || ':' || (s -> 'balance' ->> 'purchased') || ':' || (s -> 'balance' ->> 'earned') || ':' || (s -> 'balance' ->> 'debt') || ':' || jsonb_array_length(s -> 'expiring') || ':' || (s ->> 'first_top_up_eligible') from (select public.coin_summary() as s) x$q$, 'ok:0:0:0:0:0:true'),
      ('coin_summary', 'owner', 'and asking made B no account', $q$select count(*) from public.coin_accounts where user_id = {B}$q$, '0'),
      ('coin_summary', 'service', 'no caller: unavailable', $q$select public.coin_summary()::text$q$, '{"status": "unavailable"}'),
      ('coin_summary', 'anon', 'the guest can''t call it', $q$select public.coin_summary()$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 8. The quote
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('unlock_quote', 'A', 'P2 is locked: 20 coins, episode 2 of P, 160 available', $q$select q ->> 'status' || ':' || (q ->> 'price') || ':' || (q ->> 'episode_number') || ':' || ((q ->> 'series_id') = {P})::text || ':' || ((q ->> 'episode_id') = {P2})::text || ':' || (q -> 'balance' ->> 'available') from (select public.unlock_quote({P2}) as q) x$q$, 'locked:20:2:true:true:160'),
      ('unlock_quote', 'A', 'the rest of the series: 6 episodes, 120 coins, 102 with 15% off', $q$select (q -> 'rest' ->> 'episodes') || ':' || (q -> 'rest' ->> 'full_price') || ':' || (q -> 'rest' ->> 'price') from (select public.unlock_quote({P2}) as q) x$q$, '6:120:102'),
      ('unlock_quote', 'A', 'wait is null while the wait is off', $q$select jsonb_typeof(q -> 'wait') from (select public.unlock_quote({P2}) as q) x$q$, 'null'),
      ('unlock_quote', 'A', 'A bought before: not eligible, and no first top-up pack offered', $q$select (q ->> 'first_top_up_eligible') || ':' || (select count(*) from jsonb_array_elements(q -> 'packs') pk where (pk ->> 'is_first_top_up')::boolean) from (select public.unlock_quote({P2}) as q) x$q$, 'false:0'),
      ('unlock_quote', 'A', 'the active packs only', $q$select string_agg(pk ->> 'product_id', ',' order by pk ->> 'product_id') from (select public.unlock_quote({P2}) as q) x, jsonb_array_elements(x.q -> 'packs') pk where pk ->> 'product_id' like 'rlstest%'$q$, 'rlstest_coins_100'),
      ('unlock_quote', 'A', 'a pack carries coins, never a price', $q$select pk::text from (select public.unlock_quote({P2}) as q) x, jsonb_array_elements(x.q -> 'packs') pk where pk ->> 'product_id' = 'rlstest_coins_100'$q$,
        '{"sort": 20, "badge": "best_value", "coins": 100, "product_id": "rlstest_coins_100", "bonus_coins": 10, "is_first_top_up": false}'),
      ('unlock_quote', 'A', 'its keys', $q$select string_agg(k, ',' order by k) from (select public.unlock_quote({P2}) as q) x, jsonb_object_keys(x.q) k$q$, 'auto_unlock,balance,episode_id,episode_number,first_top_up_eligible,packs,price,rest,series_id,status,wait'),
      ('unlock_quote', 'B', 'B never bought: eligible, the first top-up first', $q$select q ->> 'status' || ':' || (q ->> 'first_top_up_eligible') || ':' || (q -> 'packs' -> 0 ->> 'product_id') || ':' || (q -> 'balance' ->> 'available') from (select public.unlock_quote({P2}) as q) x$q$, 'locked:true:rlstest_first:0'),
      ('unlock_quote', 'B', 'and the other active pack after it', $q$select string_agg(pk ->> 'product_id', ',' order by o) from (select public.unlock_quote({P2}) as q) x, jsonb_array_elements(x.q -> 'packs') with ordinality as t(pk, o) where pk ->> 'product_id' like 'rlstest%'$q$, 'rlstest_first,rlstest_coins_100'),
      ('unlock_quote', 'S', 'the subscriber: member, nothing else', $q$select public.unlock_quote({P2})::text$q$, '{"status": "member"}'),
      ('unlock_quote', 'E', 'an ended plan: locked', $q$select public.unlock_quote({P2}) ->> 'status'$q$, 'locked'),
      ('unlock_quote', 'A', 'P1 is free', $q$select public.unlock_quote({P1})::text$q$, '{"status": "free"}'),
      ('unlock_quote', 'A', 'P8 (scheduled) is unavailable', $q$select public.unlock_quote({P8})::text$q$, '{"status": "unavailable"}'),
      ('unlock_quote', 'A', 'P9 (processing) is unavailable', $q$select public.unlock_quote({P9})::text$q$, '{"status": "unavailable"}'),
      ('unlock_quote', 'A', 'D''s episode (a draft series) is unavailable', $q$select public.unlock_quote({D1})::text$q$, '{"status": "unavailable"}'),
      ('unlock_quote', 'service', 'no caller: unavailable', $q$select public.unlock_quote({P2})::text$q$, '{"status": "unavailable"}'),
      ('unlock_quote', 'anon', 'the guest can''t call it', $q$select public.unlock_quote({P2})$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 9. Unlocking, and the order coins are spent in
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('unlock_episode', 'A', 'P2 at 19 coins: price_changed, 20', $q$select r ->> 'status' || ':' || (r ->> 'price') from (select public.unlock_episode({P2}, 19) as r) x$q$, 'price_changed:20'),
      ('unlock_episode', 'A', 'P2 at no price: price_changed, 20', $q$select r ->> 'status' || ':' || (r ->> 'price') from (select public.unlock_episode({P2}, null) as r) x$q$, 'price_changed:20'),
      ('unlock_episode', 'owner', 'nothing spent, nothing unlocked', $q$select (select count(*) from public.coin_transactions where user_id = {A} and kind = 'spend') || ':' || (select count(*) from public.episode_unlocks where user_id = {A})$q$, '0:0'),
      ('unlock_episode', 'A', 'P2 at 20: unlocked, 140 left', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_episode({P2}, 20) as r) x$q$, 'unlocked:140'),
      ('coin_lots', 'owner', 'earned coins went first, soonest expiry first: the 2-day lot is at 10, the rest untouched', $q$select (select remaining from public.coin_lots where source_ref = 'rlstest-a-2d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-a-10d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-1')$q$, '10:20:110'),
      ('episode_unlocks', 'owner', 'one unlock of P2: coins, 20 spent, P''s series_id', $q$select string_agg(source || ':' || coins_spent || ':' || (series_id = {P})::text, ',') from public.episode_unlocks where user_id = {A} and episode_id = {P2}$q$, 'coins:20:true'),
      ('coin_transactions', 'owner', 'one spend of -20, balance 140, naming the episode and series', $q$select string_agg(amount || ':' || balance_after || ':' || (episode_id = {P2})::text || ':' || (series_id = {P})::text, ',') from public.coin_transactions where user_id = {A} and kind = 'spend'$q$, '-20:140:true:true'),
      ('unlock_episode', 'A', 'P2 again: already open, unlocked', $q$select r ->> 'status' || ':' || (r ->> 'access') from (select public.unlock_episode({P2}, 20) as r) x$q$, 'already_open:unlocked'),
      ('unlock_episode', 'owner', 'and nothing new: one spend, one unlock', $q$select (select count(*) from public.coin_transactions where user_id = {A} and kind = 'spend') || ':' || (select count(*) from public.episode_unlocks where user_id = {A})$q$, '1:1'),
      ('unlock_episode', 'A', 'P3 at 20: unlocked, 120 left', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_episode({P3}, 20) as r) x$q$, 'unlocked:120'),
      ('coin_lots', 'owner', 'the 2-day lot is empty, then 10 came from the 10-day lot', $q$select (select remaining from public.coin_lots where source_ref = 'rlstest-a-2d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-a-10d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-1')$q$, '0:10:110'),
      ('unlock_episode', 'owner', 'the run holds A''s key (the viewer''s lock)', $q${HELD}{A}, 0)$q$, '1'),
      ('unlock_episode', 'A', 'P4 at 20: unlocked, 100 left', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_episode({P4}, 20) as r) x$q$, 'unlocked:100'),
      ('coin_lots', 'owner', 'the last 10 earned coins went before the bought lot fell by 10', $q$select (select remaining from public.coin_lots where source_ref = 'rlstest-a-2d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-a-10d') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-1')$q$, '0:0:100'),
      ('unlock_episode', 'A', 'P5 at 20: unlocked, 80 left', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_episode({P5}, 20) as r) x$q$, 'unlocked:80'),
      ('coin_lots', 'owner', 'all from the bought lot now; the ended lot is never spent', $q$select (select remaining from public.coin_lots where source_ref = 'rlstest-txn-1') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-a-old')$q$, '80:15'),
      ('coin_transactions', 'owner', 'four spends, each with the balance after it', $q$select string_agg(balance_after::text, ',' order by created_at) from public.coin_transactions where user_id = {A} and kind = 'spend'$q$, '140,120,100,80'),
      ('coin_summary', 'A', 'A''s summary agrees: 80, all bought', $q$select (s -> 'balance' ->> 'available') || ':' || (s -> 'balance' ->> 'purchased') || ':' || (s -> 'balance' ->> 'earned') || ':' || jsonb_array_length(s -> 'expiring') from (select public.coin_summary() as s) x$q$, '80:80:0:0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 10. Who pays
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('unlock_episode', 'owner', 'B''s key isn''t held yet', $q${HELD}{B}, 0)$q$, '0'),
      ('unlock_episode', 'B', 'B, with no coins: insufficient, 0 of 20', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r ->> 'price') from (select public.unlock_episode({P4}, 20) as r) x$q$, 'insufficient:0:20'),
      ('unlock_episode', 'owner', 'and unlock_episode took B''s lock before it answered', $q${HELD}{B}, 0)$q$, '1'),
      ('unlock_episode', 'owner', 'B has no account, lot, transaction or unlock', $q$select (select count(*) from public.coin_accounts where user_id = {B}) || ':' || (select count(*) from public.coin_lots where user_id = {B}) || ':' || (select count(*) from public.coin_transactions where user_id = {B}) || ':' || (select count(*) from public.episode_unlocks where user_id = {B})$q$, '0:0:0:0'),
      ('unlock_episode', 'S', 'the subscriber: already open, member', $q$select r ->> 'status' || ':' || (r ->> 'access') from (select public.unlock_episode({P4}, 20) as r) x$q$, 'already_open:member'),
      ('unlock_episode', 'owner', 'and was never charged: no unlock row', $q$select count(*) from public.episode_unlocks where user_id = {S}$q$, '0'),
      ('unlock_episode', 'E', 'an ended plan pays: insufficient', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r ->> 'price') from (select public.unlock_episode({P4}, 20) as r) x$q$, 'insufficient:0:20'),
      ('unlock_episode', 'admin', 'admins watch like viewers: insufficient', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r ->> 'price') from (select public.unlock_episode({P4}, 20) as r) x$q$, 'insufficient:0:20'),
      ('unlock_episode', 'A', 'P1 is free: already open', $q$select r ->> 'status' || ':' || (r ->> 'access') from (select public.unlock_episode({P1}, 20) as r) x$q$, 'already_open:free'),
      ('unlock_episode', 'A', 'P8 (scheduled): unavailable', $q$select public.unlock_episode({P8}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_episode', 'A', 'P9 (processing): unavailable', $q$select public.unlock_episode({P9}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_episode', 'A', 'D''s episode (a draft series): unavailable', $q$select public.unlock_episode({D1}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_episode', 'A', 'an episode that doesn''t exist: unavailable', $q$select public.unlock_episode({NOPE}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_episode', 'service', 'no caller: unavailable', $q$select public.unlock_episode({P4}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_episode', 'anon', 'the guest can''t call it', $q$select public.unlock_episode({P4}, 20)$q$, 'error 42501'),
      ('unlock_episode', 'owner', 'A''s balance and unlocks are as they were', $q$select (select count(*) from public.episode_unlocks where user_id = {A}) || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-1')$q$, '4:80'),
      ('can_watch_episode', 'A', 'can_watch_episode agrees: A, P2 unlocked', $q$select public.can_watch_episode({P2})$q$, 'unlocked'),
      ('can_watch_episode', 'B', 'B, P2 locked', $q$select public.can_watch_episode({P2})$q$, 'locked'),
      ('can_watch_episode', 'S', 'S, P2 member', $q$select public.can_watch_episode({P2})$q$, 'member')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 11. Auto-unlock
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('set_auto_unlock', 'A', 'A turns it on: saved', $q$select public.set_auto_unlock(true)::text$q$, '{"status": "saved", "auto_unlock": true}'),
      ('unlock_quote', 'A', 'A''s quote shows it', $q$select public.unlock_quote({P6}) ->> 'auto_unlock'$q$, 'true'),
      ('coin_summary', 'A', 'and A''s summary', $q$select public.coin_summary() ->> 'auto_unlock'$q$, 'true'),
      ('unlock_quote', 'B', 'B''s is untouched', $q$select public.unlock_quote({P6}) ->> 'auto_unlock'$q$, 'false'),
      ('coin_accounts', 'owner', 'B still has no account', $q$select count(*) from public.coin_accounts where user_id = {B}$q$, '0'),
      ('set_auto_unlock', 'owner', 'C''s key isn''t held yet', $q${HELD}{C}, 0)$q$, '0'),
      ('set_auto_unlock', 'C', 'C, with no account, turns it on: saved', $q$select public.set_auto_unlock(true)::text$q$, '{"status": "saved", "auto_unlock": true}'),
      ('set_auto_unlock', 'owner', 'which made C''s account, under C''s lock', $q$select (select auto_unlock::text from public.coin_accounts where user_id = {C}) || ':' || ({HELD}{C}, 0))$q$, 'true:1'),
      ('set_auto_unlock', 'C', 'and off again', $q$select public.set_auto_unlock(false)::text$q$, '{"status": "saved", "auto_unlock": false}'),
      ('coin_accounts', 'owner', 'an update carrying updated_at of 2000-01-01 succeeds', $q$update public.coin_accounts set updated_at = '2000-01-01' where user_id = {C}$q$, 'rows=1'),
      ('coin_accounts', 'owner', 'and ends with the server''s now()', $q$select (updated_at = now())::text from public.coin_accounts where user_id = {C}$q$, 'true'),
      ('set_auto_unlock', 'A', 'a null is refused', $q$select public.set_auto_unlock(null)$q$, 'error 22023'),
      ('set_auto_unlock', 'service', 'no caller: unavailable', $q$select public.set_auto_unlock(true)::text$q$, '{"status": "unavailable"}'),
      ('set_auto_unlock', 'anon', 'the guest can''t call it', $q$select public.set_auto_unlock(true)$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 12. The rest of the series
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('unlock_quote', 'A', 'A''s rest is now 2 episodes, 40 coins, 34 with 15% off', $q$select (q -> 'rest' ->> 'episodes') || ':' || (q -> 'rest' ->> 'full_price') || ':' || (q -> 'rest' ->> 'price') from (select public.unlock_quote({P6}) as q) x$q$, '2:40:34'),
      ('unlock_rest_of_series', 'E', 'E, with no coins: insufficient, 102 for 6', $q$select r ->> 'status' || ':' || (r ->> 'price') || ':' || (r ->> 'episodes') || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_rest_of_series({P}, 102) as r) x$q$, 'insufficient:102:6:0'),
      ('unlock_rest_of_series', 'A', 'A at 33: price_changed, 34 for 2', $q$select r ->> 'status' || ':' || (r ->> 'price') || ':' || (r ->> 'episodes') from (select public.unlock_rest_of_series({P}, 33) as r) x$q$, 'price_changed:34:2'),
      ('unlock_rest_of_series', 'A', 'A at no price: price_changed', $q$select r ->> 'status' from (select public.unlock_rest_of_series({P}, null) as r) x$q$, 'price_changed'),
      ('unlock_rest_of_series', 'A', 'A at 34: unlocked, 2 episodes, 46 left', $q$select r ->> 'status' || ':' || (r ->> 'episodes') || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_rest_of_series({P}, 34) as r) x$q$, 'unlocked:2:46'),
      ('episode_unlocks', 'owner', 'two rest_of_series unlocks of 17, beside the four of 20', $q$select string_agg(e.number || ':' || u.source || ':' || u.coins_spent, ',' order by e.number) from public.episode_unlocks u join public.episodes e on e.id = u.episode_id where u.user_id = {A}$q$, '2:coins:20,3:coins:20,4:coins:20,5:coins:20,6:rest_of_series:17,7:rest_of_series:17'),
      ('coin_transactions', 'owner', 'one spend of -34 for the series, noted 2, balance 46', $q$select string_agg(amount || ':' || coalesce(note, '-') || ':' || (series_id = {P})::text || ':' || coalesce(episode_id::text, 'none') || ':' || balance_after, ',') from public.coin_transactions where user_id = {A} and kind = 'spend' and episode_id is null$q$, '-34:2:true:none:46'),
      ('coin_lots', 'owner', 'taken from the bought lot', $q$select remaining from public.coin_lots where source_ref = 'rlstest-txn-1'$q$, '46'),
      ('unlock_rest_of_series', 'A', 'again: already open (none left)', $q$select public.unlock_rest_of_series({P}, 34)::text$q$, '{"status": "already_open"}'),
      ('episode_unlocks', 'owner', 'B is given P2 to P6 by the owner', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({B}, {P2}, {P}, 'gift'), ({B}, {P3}, {P}, 'gift'), ({B}, {P4}, {P}, 'gift'), ({B}, {P5}, {P}, 'gift'), ({B}, {P6}, {P}, 'gift')$q$, 'rows=5'),
      ('unlock_quote', 'B', 'one left: B''s quote offers no rest', $q$select q ->> 'status' || ':' || jsonb_typeof(q -> 'rest') from (select public.unlock_quote({P7}) as q) x$q$, 'locked:null'),
      ('unlock_rest_of_series', 'B', 'and the rest is unavailable', $q$select public.unlock_rest_of_series({P}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_rest_of_series', 'S', 'the subscriber: already open', $q$select public.unlock_rest_of_series({P}, 102)::text$q$, '{"status": "already_open"}'),
      ('unlock_rest_of_series', 'A', 'a draft series: unavailable', $q$select public.unlock_rest_of_series({D}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_rest_of_series', 'A', 'a series that doesn''t exist: unavailable', $q$select public.unlock_rest_of_series({NOPE}, 20)::text$q$, '{"status": "unavailable"}'),
      ('unlock_rest_of_series', 'service', 'no caller: unavailable', $q$select public.unlock_rest_of_series({P}, 102)::text$q$, '{"status": "unavailable"}'),
      ('unlock_rest_of_series', 'anon', 'the guest can''t call it', $q$select public.unlock_rest_of_series({P}, 102)$q$, 'error 42501'),
      -- An odd total: 6 x 20 at 13% off is 104.4, rounded up to 105, split
      -- 18, 18, 18, 17, 17, 17.
      ('app_config', 'owner', 'the discount is set to 13 for Z''s turn', $q$update public.app_config set rest_of_series_discount_pct = 13 where id = 1$q$, 'rows=1'),
      ('credit_coin_purchase', 'service', 'Z buys 110 more: 140', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({Z}, 'rlstest_coins_100', 'rlstest-txn-z2') as r) x$q$, 'credited:140'),
      ('unlock_rest_of_series', 'Z', 'Z''s price is 105 for 6 (104.4 rounded up)', $q$select r ->> 'status' || ':' || (r ->> 'price') || ':' || (r ->> 'episodes') from (select public.unlock_rest_of_series({P}, 0) as r) x$q$, 'price_changed:105:6'),
      ('unlock_rest_of_series', 'Z', 'Z at 105: unlocked, 35 left', $q$select r ->> 'status' || ':' || (r ->> 'episodes') || ':' || (r -> 'balance' ->> 'available') from (select public.unlock_rest_of_series({P}, 105) as r) x$q$, 'unlocked:6:35'),
      ('episode_unlocks', 'owner', 'split to sum exactly: one more on the lowest-numbered three', $q$select string_agg(e.number || ':' || u.coins_spent, ',' order by e.number) from public.episode_unlocks u join public.episodes e on e.id = u.episode_id where u.user_id = {Z}$q$, '2:18,3:18,4:18,5:17,6:17,7:17'),
      ('coin_lots', 'owner', 'bought coins, oldest first: Z''s 30 went first, then 75 of the 110', $q$select (select remaining from public.coin_lots where source_ref = 'rlstest-txn-z') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-z2')$q$, '0:35'),
      ('app_config', 'owner', 'and the discount back to 15', $q$update public.app_config set rest_of_series_discount_pct = 15 where id = 1$q$, 'rows=1')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 13. The expiry
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('expire_earned_coins', 'service', 'a run expires at least A''s lot: 1 lot, 15 coins (real lots may join them)', $q$select ((r ->> 'viewers')::int >= 1 and (r ->> 'lots')::int >= 1 and (r ->> 'coins')::int >= 15)::text from (select public.expire_earned_coins() as r) x$q$, 'true'),
      ('coin_lots', 'owner', 'A''s 2000-01-01 lot is at 0', $q$select remaining from public.coin_lots where source_ref = 'rlstest-a-old'$q$, '0'),
      ('coin_transactions', 'owner', 'with one expire of -15 naming it, balance 46', $q$select string_agg(t.amount || ':' || t.balance_after || ':' || (t.lot_id = l.id)::text, ',') from public.coin_transactions t join public.coin_lots l on l.source_ref = 'rlstest-a-old' where t.user_id = {A} and t.kind = 'expire'$q$, '-15:46:true'),
      ('coin_summary', 'A', 'A''s available is unchanged: 46', $q$select public.coin_summary() -> 'balance' ->> 'available'$q$, '46'),
      ('expire_earned_coins', 'service', 'a second run', $q$select (public.expire_earned_coins() is not null)::text$q$, 'true'),
      ('coin_transactions', 'owner', 'writes A nothing', $q$select count(*) from public.coin_transactions where user_id = {A} and kind = 'expire'$q$, '1'),
      ('expire_earned_coins', 'A', 'a viewer can''t run it', $q$select public.expire_earned_coins()$q$, 'error 42501'),
      ('expire_earned_coins', 'admin', 'nor can the admin', $q$select public.expire_earned_coins()$q$, 'error 42501'),
      ('expire_earned_coins', 'anon', 'nor the guest', $q$select public.expire_earned_coins()$q$, 'error 42501'),
      ('cron.job', 'owner', 'the job runs it every hour at :15, as postgres', $q$select string_agg(schedule || ' | ' || command || ' | ' || username || ' | ' || active, ',') from cron.job where jobname = 'expire-earned-coins'$q$, '15 * * * * | select public.expire_earned_coins() | postgres | true'),
      -- At most 500 viewers a run: 501 viewers with an ended lot, dated
      -- before any real one, the 501st last.
      ('coin_accounts', 'owner', '501 viewers with an ended lot each', $q$insert into public.coin_accounts (user_id) select 'user_rlstestCoinsX' || g from generate_series(1, 501) g$q$, 'rows=501'),
      ('coin_lots', 'owner', 'dated 2000-01-02, the 501st 2000-01-03', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, expires_at, source, source_ref) select 'user_rlstestCoinsX' || g, 'earned', 1, 1, case when g = 501 then timestamptz '2000-01-03' else timestamptz '2000-01-02' end, 'task', 'rlstest-x-' || g from generate_series(1, 501) g$q$, 'rows=501'),
      ('expire_earned_coins', 'service', 'one run takes 500 viewers', $q$select ((r ->> 'viewers')::int + (r ->> 'skipped')::int)::text from (select public.expire_earned_coins() as r) x$q$, '500'),
      ('coin_lots', 'owner', 'the oldest 500; the 501st waits', $q$select (select count(*) from public.coin_lots where source_ref like 'rlstest-x-%' and remaining = 0) || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-x-501')$q$, '500:1'),
      ('expire_earned_coins', 'service', 'the next run', $q$select (public.expire_earned_coins() is not null)::text$q$, 'true'),
      ('coin_lots', 'owner', 'takes it', $q$select remaining from public.coin_lots where source_ref = 'rlstest-x-501'$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 14. A refund after the coins were spent
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('refund_coin_purchase', 'service', 'rlstest-txn-1 is refunded: 64 of its 110 were spent, so 64 is debt, and 0 available', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r -> 'balance' ->> 'debt') from (select public.refund_coin_purchase({A}, 'rlstest-txn-1') as r) x$q$, 'refunded:0:64'),
      ('coin_lots', 'owner', 'the lot is at 0', $q$select remaining from public.coin_lots where source_ref = 'rlstest-txn-1'$q$, '0'),
      ('coin_transactions', 'owner', 'one refund of the whole lot, -110, balance 0, naming it', $q$select string_agg(t.amount || ':' || t.balance_after || ':' || (t.lot_id = l.id)::text, ',') from public.coin_transactions t join public.coin_lots l on l.source_ref = 'rlstest-txn-1' and l.source = 'purchase' where t.user_id = {A} and t.kind = 'refund'$q$, '-110:0:true'),
      ('episode_unlocks', 'owner', 'A''s six unlocks stay', $q$select count(*) from public.episode_unlocks where user_id = {A}$q$, '6'),
      ('can_watch_episode', 'A', 'and A still watches P2', $q$select public.can_watch_episode({P2})$q$, 'unlocked'),
      ('refund_coin_purchase', 'service', 'again: already refunded', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r -> 'balance' ->> 'debt') from (select public.refund_coin_purchase({A}, 'rlstest-txn-1') as r) x$q$, 'already_refunded:0:64'),
      ('refund_coin_purchase', 'service', 'named with another viewer''s id, the lot''s owner still counts', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'debt') from (select public.refund_coin_purchase({B}, 'rlstest-txn-1') as r) x$q$, 'already_refunded:64'),
      ('coin_transactions', 'owner', 'still one refund', $q$select count(*) from public.coin_transactions where user_id = {A} and kind = 'refund'$q$, '1'),
      ('credit_coin_purchase', 'service', 'A buys again (rlstest-txn-2): the debt is repaid first, 46 available', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r -> 'balance' ->> 'debt') from (select public.credit_coin_purchase({A}, 'rlstest_coins_100', 'rlstest-txn-2') as r) x$q$, 'credited:46:0'),
      ('coin_lots', 'owner', 'its lot: 110, 46 left after the debt', $q$select original_amount || ':' || remaining from public.coin_lots where source_ref = 'rlstest-txn-2'$q$, '110:46'),
      ('coin_transactions', 'owner', 'its credit: 110, balance 46', $q$select amount || ':' || balance_after from public.coin_transactions where user_id = {A} and kind = 'credit' order by created_at desc limit 1$q$, '110:46'),
      ('refund_coin_purchase', 'service', 'a blank transaction id: invalid', $q$select public.refund_coin_purchase({A}, ' ')::text$q$, '{"status": "invalid"}'),
      ('refund_coin_purchase', 'service', 'no viewer id: invalid', $q$select public.refund_coin_purchase(null, 'rlstest-txn-1')::text$q$, '{"status": "invalid"}'),
      ('refund_coin_purchase', 'A', 'a viewer can''t refund', $q$select public.refund_coin_purchase({A}, 'rlstest-txn-2')$q$, 'error 42501'),
      ('refund_coin_purchase', 'admin', 'nor can the admin', $q$select public.refund_coin_purchase({A}, 'rlstest-txn-2')$q$, 'error 42501'),
      ('refund_coin_purchase', 'anon', 'nor the guest', $q$select public.refund_coin_purchase({A}, 'rlstest-txn-2')$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 15. A refund that arrives before its purchase
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('refund_coin_purchase', 'service', 'B''s refund of rlstest-txn-9, not yet credited: pending', $q$select public.refund_coin_purchase({B}, 'rlstest-txn-9')::text$q$, '{"status": "pending"}'),
      ('coin_pending_refunds', 'owner', 'one row, for B', $q$select string_agg(user_id, ',') from public.coin_pending_refunds where source_ref = 'rlstest-txn-9'$q$, 'user_rlstestCoinsB'),
      ('refund_coin_purchase', 'service', 'again: still pending', $q$select public.refund_coin_purchase({B}, 'rlstest-txn-9')::text$q$, '{"status": "pending"}'),
      ('coin_pending_refunds', 'owner', 'still one row', $q$select count(*) from public.coin_pending_refunds where source_ref = 'rlstest-txn-9'$q$, '1'),
      ('credit_coin_purchase', 'service', 'the purchase lands: refunded, 0 available, no debt', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') || ':' || (r -> 'balance' ->> 'debt') from (select public.credit_coin_purchase({B}, 'rlstest_coins_100', 'rlstest-txn-9') as r) x$q$, 'refunded:0:0'),
      ('coin_pending_refunds', 'owner', 'the row is gone', $q$select count(*) from public.coin_pending_refunds where source_ref = 'rlstest-txn-9'$q$, '0'),
      ('coin_lots', 'owner', 'B''s lot: 110, none left', $q$select string_agg(bucket || ':' || original_amount || ':' || remaining, ',') from public.coin_lots where user_id = {B}$q$, 'purchased:110:0'),
      ('coin_transactions', 'owner', 'B''s history: the credit, then the refund', $q$select string_agg(kind || ':' || amount || ':' || balance_after, ',' order by created_at) from public.coin_transactions where user_id = {B}$q$, 'credit:110:110,refund:-110:0'),
      ('credit_coin_purchase', 'service', 'the same purchase again: already credited, nothing back', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.credit_coin_purchase({B}, 'rlstest_coins_100', 'rlstest-txn-9') as r) x$q$, 'already_credited:0'),
      ('refund_coin_purchase', 'service', 'and the refund again: already refunded', $q$select public.refund_coin_purchase({B}, 'rlstest-txn-9') ->> 'status'$q$, 'already_refunded')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 16. The admin's tools
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('admin_viewer_summary', 'admin', 'A''s summary: 5 lots, 9 transactions, 6 unlocks, no plan, 46 available', $q$select s ->> 'status' || ':' || jsonb_array_length(s -> 'lots') || ':' || jsonb_array_length(s -> 'transactions') || ':' || jsonb_array_length(s -> 'unlocks') || ':' || jsonb_typeof(s -> 'plan') || ':' || (s -> 'balance' ->> 'available') from (select public.admin_viewer_summary({A}) as s) x$q$, 'ok:5:9:6:null:46'),
      ('admin_viewer_summary', 'admin', 'A''s account: no debt, auto-unlock on, a first top-up', $q$select (s -> 'account' ->> 'debt') || ':' || (s -> 'account' ->> 'auto_unlock') || ':' || ((s -> 'account' ->> 'first_top_up_at') is not null)::text from (select public.admin_viewer_summary({A}) as s) x$q$, '0:true:true'),
      ('admin_viewer_summary', 'admin', 'newest first: the last credit, then the refund', $q$select (s -> 'transactions' -> 0 ->> 'kind') || ':' || (s -> 'transactions' -> 1 ->> 'kind') || ':' || (s -> 'lots' -> 0 ->> 'source_ref') from (select public.admin_viewer_summary({A}) as s) x$q$, 'credit:refund:rlstest-txn-2'),
      ('admin_viewer_summary', 'admin', 'its keys: no name, no email', $q$select string_agg(k, ',' order by k) from (select public.admin_viewer_summary({A}) as s) x, jsonb_object_keys(x.s) k$q$, 'account,balance,lots,plan,status,transactions,unlocks,user_id'),
      ('admin_viewer_summary', 'admin', 'S''s plan is its entitlements row', $q$select (s -> 'plan' ->> 'entitlement') || ':' || (s -> 'plan' ? 'user_id')::text || ':' || ((s -> 'plan' ->> 'expires_at')::timestamptz = now() + interval '1 hour')::text from (select public.admin_viewer_summary({S}) as s) x$q$, 'ad_free:false:true'),
      ('admin_viewer_summary', 'admin', 'a viewer with nothing: no account, all 0, empty lists', $q$select jsonb_typeof(s -> 'account') || ':' || (s -> 'balance' ->> 'available') || ':' || jsonb_array_length(s -> 'lots') || ':' || jsonb_array_length(s -> 'transactions') || ':' || jsonb_array_length(s -> 'unlocks') from (select public.admin_viewer_summary('user_rlstestCoinsNobody') as s) x$q$, 'null:0:0:0:0'),
      ('admin_viewer_summary', 'A', 'a viewer can''t read it', $q$select public.admin_viewer_summary({A})$q$, 'error 42501'),
      ('admin_viewer_summary', 'service', 'nor can service_role (no admin role)', $q$select public.admin_viewer_summary({A})$q$, 'error 42501'),
      ('admin_viewer_summary', 'anon', 'nor the guest', $q$select public.admin_viewer_summary({A})$q$, 'error 42501'),
      ('admin_adjust_coins', 'admin', 'the admin gives A 50 earned coins: adjusted, 96', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.admin_adjust_coins({A}, 50, 'earned', 'Sorry for the playback problem.') as r) x$q$, 'adjusted:96'),
      ('coin_lots', 'owner', 'an admin lot of earned coins, ending in 30 days', $q$select string_agg(bucket || ':' || original_amount || ':' || remaining || ':' || (expires_at = now() + interval '30 days')::text, ',') from public.coin_lots where user_id = {A} and source = 'admin'$q$, 'earned:50:50:true'),
      ('coin_transactions', 'owner', 'an adjust noted with the reason, naming the lot', $q$select string_agg(amount || ':' || coalesce(note, '-') || ':' || balance_after || ':' || (lot_id is not null)::text, ',') from public.coin_transactions where user_id = {A} and kind = 'adjust'$q$, '50:Sorry for the playback problem.:96:true'),
      ('activity_log', 'owner', 'one activity_log row by the admin, naming A by Clerk id only', $q$select count(*) || ':' || min(message) || ':' || coalesce(min(series_id::text), '-') from public.activity_log where actor_id = {ADMIN}$q$, '1:user_rlstestCoinsA — coins adjusted: +50 earned. Reason: Sorry for the playback problem.:-'),
      ('admin_adjust_coins', 'admin', 'taking 1000 bought coins: insufficient, A has 46', $q$select r ->> 'status' || ':' || (r ->> 'coins') from (select public.admin_adjust_coins({A}, -1000, 'purchased', 'Correction.') as r) x$q$, 'insufficient:46'),
      ('admin_adjust_coins', 'admin', 'taking 10 earned coins: adjusted, 86', $q$select r ->> 'status' || ':' || (r -> 'balance' ->> 'available') from (select public.admin_adjust_coins({A}, -10, 'earned', 'Correction.') as r) x$q$, 'adjusted:86'),
      ('coin_lots', 'owner', 'from the earned bucket only: the admin lot at 40, the bought one at 46', $q$select (select remaining from public.coin_lots where user_id = {A} and source = 'admin') || ':' || (select remaining from public.coin_lots where source_ref = 'rlstest-txn-2')$q$, '40:46'),
      ('activity_log', 'owner', 'and a second row, with the signed amount', $q$select string_agg(message, ' / ' order by created_at, message) from public.activity_log where actor_id = {ADMIN} and message like '%-10 earned%'$q$, 'user_rlstestCoinsA — coins adjusted: -10 earned. Reason: Correction.'),
      ('admin_adjust_coins', 'admin', 'an amount of 0: invalid', $q$select public.admin_adjust_coins({A}, 0, 'earned', 'Correction.')::text$q$, '{"status": "invalid"}'),
      ('admin_adjust_coins', 'admin', 'no amount: invalid', $q$select public.admin_adjust_coins({A}, null, 'earned', 'Correction.')::text$q$, '{"status": "invalid"}'),
      ('admin_adjust_coins', 'admin', 'a bucket called gold: invalid', $q$select public.admin_adjust_coins({A}, 5, 'gold', 'Correction.')::text$q$, '{"status": "invalid"}'),
      ('admin_adjust_coins', 'admin', 'a blank reason: invalid', $q$select public.admin_adjust_coins({A}, 5, 'earned', '   ')::text$q$, '{"status": "invalid"}'),
      ('admin_adjust_coins', 'admin', 'a reason of 501 characters: invalid', $q$select public.admin_adjust_coins({A}, 5, 'earned', repeat('x', 501))::text$q$, '{"status": "invalid"}'),
      ('admin_adjust_coins', 'admin', 'an id that isn''t a Clerk id: invalid', $q$select public.admin_adjust_coins('not-a-clerk-id', 5, 'earned', 'Correction.')::text$q$, '{"status": "invalid"}'),
      ('activity_log', 'owner', 'the refused calls logged nothing: still two rows', $q$select count(*) from public.activity_log where actor_id = {ADMIN}$q$, '2'),
      ('admin_adjust_coins', 'A', 'a viewer can''t adjust coins', $q$select public.admin_adjust_coins({A}, 1000, 'purchased', 'Mine.')$q$, 'error 42501'),
      ('admin_adjust_coins', 'service', 'nor can service_role (no admin role)', $q$select public.admin_adjust_coins({A}, 1000, 'purchased', 'Mine.')$q$, 'error 42501'),
      ('admin_adjust_coins', 'anon', 'nor the guest', $q$select public.admin_adjust_coins({A}, 1000, 'purchased', 'Mine.')$q$, 'error 42501')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 17. The history
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('coin_history', 'A', 'A''s eleven rows, newest first', $q$select string_agg(h.kind || ':' || h.amount, ',' order by h.o) from public.coin_history() with ordinality as h(id, kind, amount, balance_after, episode_id, series_id, note, created_at, o)$q$,
        'adjust:-10,adjust:50,credit:110,refund:-110,expire:-15,spend:-34,spend:-20,spend:-20,spend:-20,spend:-20,credit:110'),
      ('coin_history', 'A', 'two at a time', $q$select string_agg(h.kind || ':' || h.amount, ',' order by h.o) from public.coin_history(null, 2) with ordinality as h(id, kind, amount, balance_after, episode_id, series_id, note, created_at, o)$q$, 'adjust:-10,adjust:50'),
      ('coin_history', 'A', 'and the next three, older than the second', $q$select string_agg(h.kind || ':' || h.amount, ',' order by h.o) from public.coin_history((select c.created_at from public.coin_history(null, 2) c order by c.created_at limit 1), 3) with ordinality as h(id, kind, amount, balance_after, episode_id, series_id, note, created_at, o)$q$, 'credit:110,refund:-110,expire:-15'),
      ('coin_history', 'A', 'a limit of 0 gives one row; 1000 gives every row (at most 100)', $q$select (select count(*) from public.coin_history(null, 0)) || ':' || (select count(*) from public.coin_history(null, 1000)) || ':' || (select count(*) from public.coin_history(null, null))$q$, '1:11:11'),
      ('coin_history', 'A', 'the admin''s reason is the viewer''s note', $q$select note from public.coin_history(null, 2) where amount = 50$q$, 'Sorry for the playback problem.'),
      ('coin_history', 'B', 'B reads only B''s', $q$select string_agg(h.kind || ':' || h.amount, ',' order by h.o) from public.coin_history() with ordinality as h(id, kind, amount, balance_after, episode_id, series_id, note, created_at, o)$q$, 'refund:-110,credit:110'),
      ('coin_history', 'service', 'no caller: no rows', $q$select count(*) from public.coin_history()$q$, '0'),
      ('coin_history', 'anon', 'the guest can''t call it', $q$select count(*) from public.coin_history()$q$, 'error 42501'),
      ('coin_history', 'owner', 'exactly its eight columns', $q$select array_to_string(proargnames, ',') from pg_proc where oid = 'public.coin_history(timestamptz,integer)'::regprocedure$q$, 'p_before,p_limit,id,kind,amount,balance_after,episode_id,series_id,note,created_at')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 18. Who reads and writes the money tables
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('coin_accounts', 'A', 'A reads only its own account', $q$select string_agg(distinct user_id, ',') from public.coin_accounts$q$, 'user_rlstestCoinsA'),
      ('coin_lots', 'A', 'its own lots', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.coin_lots$q$, 'user_rlstestCoinsA:6'),
      ('coin_transactions', 'A', 'its own transactions', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.coin_transactions$q$, 'user_rlstestCoinsA:11'),
      ('episode_unlocks', 'A', 'its own unlocks', $q$select string_agg(distinct user_id, ',') || ':' || count(*) from public.episode_unlocks$q$, 'user_rlstestCoinsA:6'),
      ('coin_accounts', 'A', 'can''t make an account', $q$insert into public.coin_accounts (user_id) values ('user_rlstestCoinsA2')$q$, 'error 42501'),
      ('coin_accounts', 'A', 'can''t change its own', $q$update public.coin_accounts set debt = 0, auto_unlock = false$q$, 'error 42501'),
      ('coin_accounts', 'A', 'can''t delete its own', $q$delete from public.coin_accounts$q$, 'error 42501'),
      ('coin_accounts', 'A', 'can''t truncate', $q$truncate public.coin_accounts$q$, 'error 42501'),
      ('coin_lots', 'A', 'can''t give itself coins', $q$insert into public.coin_lots (user_id, bucket, original_amount, remaining, source, source_ref) values ({A}, 'purchased', 1000, 1000, 'purchase', 'rlstest-a-free')$q$, 'error 42501'),
      ('coin_lots', 'A', 'can''t change a lot', $q$update public.coin_lots set remaining = original_amount$q$, 'error 42501'),
      ('coin_lots', 'A', 'can''t delete one', $q$delete from public.coin_lots$q$, 'error 42501'),
      ('coin_lots', 'A', 'can''t truncate', $q$truncate public.coin_lots$q$, 'error 42501'),
      ('coin_transactions', 'A', 'can''t write history', $q$insert into public.coin_transactions (user_id, kind, amount, balance_after) values ({A}, 'credit', 1000, 1000)$q$, 'error 42501'),
      ('coin_transactions', 'A', 'can''t change it', $q$update public.coin_transactions set amount = 1$q$, 'error 42501'),
      ('coin_transactions', 'A', 'can''t delete it', $q$delete from public.coin_transactions$q$, 'error 42501'),
      ('coin_transactions', 'A', 'can''t truncate', $q$truncate public.coin_transactions$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'can''t unlock an episode itself', $q$insert into public.episode_unlocks (user_id, episode_id, series_id, source) values ({A}, {P8}, {P}, 'gift')$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'can''t change an unlock', $q$update public.episode_unlocks set coins_spent = 0$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'can''t delete one', $q$delete from public.episode_unlocks$q$, 'error 42501'),
      ('episode_unlocks', 'A', 'can''t truncate', $q$truncate public.episode_unlocks$q$, 'error 42501'),
      ('coin_pending_refunds', 'A', 'can''t read pending refunds', $q$select count(*) from public.coin_pending_refunds$q$, 'error 42501'),
      ('coin_pending_refunds', 'A', 'or write one', $q$insert into public.coin_pending_refunds (source_ref, user_id) values ('rlstest-a-pending', {A})$q$, 'error 42501'),
      ('money', 'B', 'B''s rows survive: an account, a lot, two transactions, five unlocks', $q$select (select count(*) from public.coin_accounts) || ':' || (select count(*) from public.coin_lots) || ':' || (select count(*) from public.coin_transactions) || ':' || (select count(*) from public.episode_unlocks)$q$, '1:1:2:5'),
      ('coin_packs', 'anon', 'the guest is refused coin_packs', $q$select count(*) from public.coin_packs$q$, 'error 42501'),
      ('coin_accounts', 'anon', 'coin_accounts', $q$select count(*) from public.coin_accounts$q$, 'error 42501'),
      ('coin_lots', 'anon', 'coin_lots', $q$select count(*) from public.coin_lots$q$, 'error 42501'),
      ('coin_transactions', 'anon', 'coin_transactions', $q$select count(*) from public.coin_transactions$q$, 'error 42501'),
      ('episode_unlocks', 'anon', 'episode_unlocks', $q$select count(*) from public.episode_unlocks$q$, 'error 42501'),
      ('coin_pending_refunds', 'anon', 'and coin_pending_refunds', $q$select count(*) from public.coin_pending_refunds$q$, 'error 42501'),
      ('money', 'admin', 'the admin reads no viewer''s account, lot, transaction or unlock', $q$select (select count(*) from public.coin_accounts) || ':' || (select count(*) from public.coin_lots) || ':' || (select count(*) from public.coin_transactions) || ':' || (select count(*) from public.episode_unlocks)$q$, '0:0:0:0'),
      ('coin_pending_refunds', 'admin', 'and is refused pending refunds', $q$select count(*) from public.coin_pending_refunds$q$, 'error 42501'),
      ('coin_accounts', 'admin', 'and can''t change A''s account', $q$update public.coin_accounts set debt = 0 where user_id = {A}$q$, 'error 42501'),
      ('money', 'service', 'service_role reads every row of A and B', $q$select (select count(*) from public.coin_accounts where user_id in ({A}, {B})) || ':' || (select count(*) from public.coin_lots where user_id in ({A}, {B})) || ':' || (select count(*) from public.coin_transactions where user_id in ({A}, {B})) || ':' || (select count(*) from public.episode_unlocks where user_id in ({A}, {B})) || ':' || (select count(*) from public.coin_pending_refunds where source_ref like 'rlstest-%')$q$, '2:7:13:11:0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 19. The functions
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('functions', 'owner', 'all seventeen are security definer with an empty search_path', $q$select count(*) from pg_proc pr where pr.oid in ({FNS}) and pr.prosecdef and pr.proconfig @> array['search_path=""']$q$, '17'),
      ('functions', 'owner', 'the readers are stable; the writers volatile', $q$select string_agg(proname::text || ':' || provolatile::text, ',' order by proname::text collate "C") from pg_proc where oid in ({FNS})$q$,
        'admin_adjust_coins:v,admin_viewer_summary:s,can_watch_episode:s,coin_balance:s,coin_history:s,coin_summary:s,credit_coin_purchase:v,credit_coins:v,episode_watch_state:s,expire_earned_coins:v,playback_grants:s,refund_coin_purchase:v,set_auto_unlock:v,spend_coins:v,unlock_episode:v,unlock_quote:s,unlock_rest_of_series:v'),
      ('functions', 'owner', 'anon and PUBLIC execute none of them', $q$select count(*) from pg_proc pr, (values ('anon'), ('public')) as r(role_name) where pr.oid in ({FNS}) and has_function_privilege(r.role_name, pr.oid, 'execute')$q$, '0'),
      ('functions', 'owner', 'authenticated executes the six viewer functions, can_watch_episode and the two admin ones', $q$select string_agg(proname::text, ',' order by proname::text collate "C") from pg_proc where oid in ({FNS}) and has_function_privilege('authenticated', oid, 'execute')$q$,
        'admin_adjust_coins,admin_viewer_summary,can_watch_episode,coin_history,coin_summary,set_auto_unlock,unlock_episode,unlock_quote,unlock_rest_of_series'),
      ('functions', 'owner', 'service_role executes all but the four internal ones', $q$select string_agg(proname::text, ',' order by proname::text collate "C") from pg_proc where oid in ({FNS}) and not has_function_privilege('service_role', oid, 'execute')$q$,
        'coin_balance,credit_coins,episode_watch_state,spend_coins'),
      ('functions', 'owner', 'service_role executes the four server functions', $q$select count(*) from pg_proc where oid in ('public.playback_grants(text,uuid[])'::regprocedure, 'public.credit_coin_purchase(text,text,text)'::regprocedure, 'public.refund_coin_purchase(text,text)'::regprocedure, 'public.expire_earned_coins()'::regprocedure) and has_function_privilege('service_role', oid, 'execute')$q$, '4'),
      ('functions', 'owner', 'the six that write take the viewer''s lock', $q$select string_agg(proname::text, ',' order by proname::text collate "C") from pg_proc where oid in ({FNS}) and prosrc like '%pg_advisory_xact_lock(hashtextextended(''viewer:'' ||%'$q$,
        'admin_adjust_coins,credit_coin_purchase,refund_coin_purchase,set_auto_unlock,unlock_episode,unlock_rest_of_series'),
      ('functions', 'owner', 'the expiry tries it', $q$select (prosrc like '%pg_try_advisory_xact_lock(hashtextextended(''viewer:'' ||%')::text from pg_proc where oid = 'public.expire_earned_coins()'::regprocedure$q$, 'true'),
      ('functions', 'owner', 'the readers take no lock', $q$select count(*) from pg_proc where oid in ('public.unlock_quote(uuid)'::regprocedure, 'public.coin_summary()'::regprocedure, 'public.coin_history(timestamptz,integer)'::regprocedure, 'public.admin_viewer_summary(text)'::regprocedure, 'public.can_watch_episode(uuid)'::regprocedure, 'public.playback_grants(text,uuid[])'::regprocedure) and prosrc like '%advisory%'$q$, '0'),
      ('functions', 'A', 'a viewer can''t call coin_balance', $q$select public.coin_balance({B})$q$, 'error 42501'),
      ('functions', 'A', 'or credit_coins', $q$select public.credit_coins({A}, 'purchased', 1000, 'purchase', 'rlstest-a-direct', null)$q$, 'error 42501'),
      ('functions', 'A', 'or spend_coins', $q$select public.spend_coins({B}, 1)$q$, 'error 42501'),
      ('functions', 'A', 'or episode_watch_state', $q$select public.episode_watch_state({P8}, {S})$q$, 'error 42501'),
      ('functions', 'service', 'nor can service_role call credit_coins', $q$select public.credit_coins({A}, 'purchased', 1000, 'purchase', 'rlstest-a-direct', null)$q$, 'error 42501'),
      ('functions', 'service', 'or episode_watch_state', $q$select public.episode_watch_state({P8}, {S})$q$, 'error 42501'),
      ('functions', 'owner', 'and nothing was credited', $q$select count(*) from public.coin_lots where source_ref in ('rlstest-a-direct', 'rlstest-a-free')$q$, '0')
    ) as v(tbl, caller, check_name, sql, expected)) x;

    -- -----------------------------------------------------------------------
    -- 20. The delete rule (last: it takes an episode away)
    -- -----------------------------------------------------------------------
    select checks || jsonb_agg(to_jsonb(x) - 'ord' order by x.ord) into checks
    from (select row_number() over () as ord, v.* from (values
      ('episodes', 'owner', 'deleting P2, which viewers unlocked, is refused', $q$delete from public.episodes where id = {P2}$q$, 'error 23503'),
      ('series', 'owner', 'deleting series P is refused', $q$delete from public.series where id = {P}$q$, 'error 23503'),
      ('episodes', 'admin', 'the admin can''t delete P2 either', $q$delete from public.episodes where id = {P2}$q$, 'error 23503'),
      ('episodes', 'owner', 'P2 and P are still there', $q$select (select count(*) from public.episodes where id = {P2}) || ':' || (select count(*) from public.series where id = {P})$q$, '1:1'),
      ('episodes', 'owner', 'deleting P9, which nobody unlocked, works', $q$delete from public.episodes where id = {P9}$q$, 'rows=1')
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
        when 'Z' then json_build_object('sub', probe, 'role', 'authenticated')::text
        when 'C' then json_build_object('sub', switcher, 'role', 'authenticated')::text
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

  insert into drama_coins_results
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
from drama_coins_results
order by n;
