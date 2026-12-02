-- The micro-drama money, part 2 of 3: the lock rule and the money functions
-- (the mobile app's prompt D05; architecture § 1.3, § 9.8, § 10.1, § 10.9,
-- § 11.3-§ 11.7, § 14.2, in the app repository's
-- docs/MICRO-DRAMA-ARCHITECTURE.md). The tables are the previous file
-- (20261202120324), the expiry job's schedule the next (20261202120338).
--
-- WHAT: seventeen functions.
--   The lock rule: episode_watch_state() (internal), can_watch_episode()
--     (viewers), playback_grants() (the server: D09's playback).
--   The ledger, internal: coin_balance(), credit_coins(), spend_coins().
--   For viewers: unlock_quote(), unlock_episode(), unlock_rest_of_series(),
--     set_auto_unlock(), coin_summary(), coin_history().
--   For the server (service_role): credit_coin_purchase(),
--     refund_coin_purchase() (D26's sync-purchases and webhook),
--     expire_earned_coins() (the hourly job).
--   For admins (D13): admin_viewer_summary(), admin_adjust_coins().
--
-- ADDITIVE. Nothing that exists is altered: has_active_plan() and the
-- 'ad_free' entitlement stay exactly as they are (D27 renames them), and
-- reader_config() is unchanged (no screen reads the money settings from it).
--
-- EVERY FUNCTION is security definer with an empty search_path and
-- schema-qualified names. The caller is auth.jwt() ->> 'sub': only the server
-- and admin functions take a viewer's id as an argument. Answers are data, a
-- jsonb object with a "status" word (the lock rule answers its five words as
-- text); an exception is only for a call that can't be valid (22023) or a
-- caller who may not (42501). "balance", wherever an answer carries it, is
-- coin_balance()'s object: {"available", "purchased", "earned", "debt"}.
-- Called without a caller (service_role keeps its default EXECUTE), a viewer
-- function answers {"status": "unavailable"}, and coin_history() no rows.
--
-- THE VIEWER'S LOCK: every function that writes money or an unlock first runs
--   pg_advisory_xact_lock(hashtextextended('viewer:' || <the viewer's id>, 0))
-- and then reads again everything it decides on, so two calls for one viewer
-- never both spend the same coins. D06 and D08 take the same lock. Held to the
-- end of the transaction. The readers (unlock_quote(), coin_summary(),
-- coin_history(), admin_viewer_summary()) take none: every writer checks again
-- under the lock. The expiry job tries it and skips a busy viewer.
--
-- A FUNCTION THAT RETURNS ROWS is language sql where it can be: in plpgsql its
-- output columns are variables that clash with the tables' columns.
-- playback_grants() must raise for too many ids, so it is plpgsql, with every
-- column qualified.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- episode_watch_state(): the lock rule, for a named viewer (internal)
-- ---------------------------------------------------------------------------

-- The one lock rule (architecture § 9.8, § 1.3), in this order:
--   unavailable  not live (no row in episodes_catalog: D03's one rule)
--   free         the episode's access is free
--   unlocked     the viewer holds an episode_unlocks row for it
--   member       the viewer holds Talebrim Unlimited: has_active_plan()'s
--                rule, for a viewer named by an argument
--   locked       everything else
-- A null or empty id (a guest) gets only free, locked or unavailable. It takes
-- the id as an argument because playback_grants() answers for the viewer
-- playback names, while has_active_plan() reads the token.
create function public.episode_watch_state(p_episode_id uuid, p_user_id text)
returns text
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select coalesce((
    select case
      when ec.access = 'free' then 'free'
      when coalesce(p_user_id, '') = '' then 'locked'
      when exists (
        select 1
        from public.episode_unlocks u
        where u.user_id = p_user_id
          and u.episode_id = ec.id
      ) then 'unlocked'
      -- 'ad_free' is written here and in has_active_plan(): D27 renames both.
      when exists (
        select 1
        from public.entitlements e
        where e.user_id = p_user_id
          and e.entitlement = 'ad_free'
          and (e.expires_at is null or e.expires_at > now())
      ) then 'member'
      else 'locked'
    end
    from public.episodes_catalog ec
    where ec.id = p_episode_id
  ), 'unavailable');
$$;

comment on function public.episode_watch_state(uuid, text) is
  'Internal: the lock rule for a named viewer: unavailable (not live), free, '
  'unlocked (an episode_unlocks row), member (an active ad_free entitlement) '
  'or locked. A null or empty id is a guest. Called only by the money '
  'functions; nobody else may execute it.';

-- Internal: granted to nobody. The functions below run as its owner.
revoke all on function public.episode_watch_state(uuid, text)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- can_watch_episode(): the lock rule, for the caller
-- ---------------------------------------------------------------------------

-- The app's question before it plays or offers to unlock (§ 9.8): one of
-- unavailable, free, unlocked, member or locked. Signed-in viewers only: a
-- guest's locks come from episodes_catalog.access.
create function public.can_watch_episode(p_episode_id uuid)
returns text
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select public.episode_watch_state(p_episode_id, (select auth.jwt() ->> 'sub'));
$$;

comment on function public.can_watch_episode(uuid) is
  'Whether the caller may watch an episode: unavailable (not live), free, '
  'unlocked, member (Talebrim Unlimited) or locked. The server''s one lock '
  'rule, episode_watch_state(), for the caller.';

-- Postgres grants EXECUTE to PUBLIC, and this project's default privileges to
-- anon and authenticated by name as well. Signed-in viewers only.
revoke all on function public.can_watch_episode(uuid) from public, anon, authenticated;
grant execute on function public.can_watch_episode(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- playback_grants(): what playback may sign (the server)
-- ---------------------------------------------------------------------------

-- For D09's playback function, with the project's secret key (§ 9.8, § 10.1):
-- one row per distinct episode id asked for, in the order first asked, with
-- the lock rule's answer for the viewer playback names (a guest when the id is
-- null or empty), and the current video's ids only when that answer is free,
-- unlocked or member. Nothing to sign otherwise. provider tells playback how
-- to sign. Vendor ids leave the database only through playback.
create function public.playback_grants(p_user_id text, p_episode_ids uuid[])
returns table (
  episode_id uuid,
  access text,
  video_asset_id uuid,
  provider text,
  provider_asset_id text,
  thumbnail_seconds numeric,
  caption_languages text[]
)
language plpgsql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
begin
  -- playback asks for at most 10 episodes a call (§ 6.6).
  if (
    select count(distinct x.id)
    from unnest(p_episode_ids) as x(id)
    where x.id is not null
  ) > 10 then
    raise exception using
      errcode = '22023',
      message = 'playback_grants() takes at most 10 distinct episode ids';
  end if;

  -- Every column below is qualified: the output columns are variables here.
  return query
  select
    g.id,
    g.state,
    v.id,
    v.provider,
    v.provider_asset_id,
    v.thumbnail_seconds,
    v.caption_languages
  from (
    select
      i.id,
      min(i.ord) as first_asked,
      public.episode_watch_state(i.id, p_user_id) as state
    from unnest(p_episode_ids) with ordinality as i(id, ord)
    where i.id is not null
    group by i.id
  ) g
  -- The current video, never a replacement still pending.
  left join public.episodes e
    on e.id = g.id
    and g.state in ('free', 'unlocked', 'member')
  left join public.video_assets v
    on v.id = e.video_asset_id
  order by g.first_asked;
end;
$$;

comment on function public.playback_grants(text, uuid[]) is
  'For the playback function only (service_role): one row per distinct '
  'episode id (at most 10, else 22023): episode_id, access (the lock rule for '
  'p_user_id; a guest when null or empty), and the current video''s '
  'video_asset_id, provider, provider_asset_id, thumbnail_seconds and '
  'caption_languages only when access is free, unlocked or member.';

revoke all on function public.playback_grants(text, uuid[]) from public, anon, authenticated;
grant execute on function public.playback_grants(text, uuid[]) to service_role;

-- ---------------------------------------------------------------------------
-- The ledger (internal): coin_balance(), credit_coins(), spend_coins()
-- ---------------------------------------------------------------------------

-- A viewer's coins (§ 11.3): coins left in bought lots; coins left in earned
-- lots ending after now() (the server's clock ends earned coins on their date,
-- whether or not the expiry job has run); the account's debt; and what they
-- can spend, available = greatest(0, purchased + earned - debt). No account:
-- all 0.
create function public.coin_balance(p_user_id text)
returns jsonb
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select jsonb_build_object(
    'available', greatest(0, b.purchased + b.earned - b.debt),
    'purchased', b.purchased,
    'earned', b.earned,
    'debt', b.debt
  )
  from (
    select
      coalesce((
        select sum(l.remaining)
        from public.coin_lots l
        where l.user_id = p_user_id
          and l.bucket = 'purchased'
          and l.remaining > 0
      ), 0)::integer as purchased,
      coalesce((
        select sum(l.remaining)
        from public.coin_lots l
        where l.user_id = p_user_id
          and l.bucket = 'earned'
          and l.remaining > 0
          and l.expires_at > now()
      ), 0)::integer as earned,
      coalesce((
        select a.debt
        from public.coin_accounts a
        where a.user_id = p_user_id
      ), 0) as debt
  ) b;
$$;

comment on function public.coin_balance(text) is
  'Internal: a viewer''s balance as {"available", "purchased", "earned", '
  '"debt"}; earned counts only lots ending after now(); available is never '
  'below 0. All 0 without an account.';

revoke all on function public.coin_balance(text)
  from public, anon, authenticated, service_role;

-- Adds a lot (§ 11.4): makes the account if missing, then inserts the lot,
-- once per (source, source_ref): returns its id, or null when that credit
-- already exists. A bought lot repays the account's debt first (§ 11.4, step
-- 3), so its remaining starts lower; an earned lot never does. It writes no
-- transaction: each caller writes its own, with balance_after from
-- coin_balance(). Call it inside the viewer's lock.
create function public.credit_coins(
  p_user_id text,
  p_bucket text,
  p_amount integer,
  p_source text,
  p_source_ref text,
  p_expires_at timestamptz
)
returns uuid
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_repay integer := 0;
  v_lot_id uuid;
begin
  insert into public.coin_accounts (user_id)
  values (p_user_id)
  on conflict (user_id) do nothing;

  if p_bucket = 'purchased' then
    select least(a.debt, p_amount)
      into v_repay
    from public.coin_accounts a
    where a.user_id = p_user_id
    for update;
  end if;

  insert into public.coin_lots (
    user_id, bucket, original_amount, remaining, expires_at, source, source_ref
  ) values (
    p_user_id, p_bucket, p_amount, p_amount - v_repay, p_expires_at, p_source, p_source_ref
  )
  on conflict (source, source_ref) do nothing
  returning id into v_lot_id;

  if v_lot_id is not null and v_repay > 0 then
    update public.coin_accounts
    set debt = debt - v_repay
    where user_id = p_user_id;
  end if;

  return v_lot_id;
end;
$$;

comment on function public.credit_coins(text, text, integer, text, text, timestamptz) is
  'Internal: adds a coin lot once per (source, source_ref) and returns its id '
  '(null when it already exists), making the account if missing. A purchased '
  'lot repays debt first. Writes no transaction. Call inside the viewer''s '
  'lock.';

revoke all on function public.credit_coins(text, text, integer, text, text, timestamptz)
  from public, anon, authenticated, service_role;

-- Takes coins (§ 11.3): earned first, soonest expiry first, then bought,
-- oldest first (ties by created_at, then id), from unexpired lots with coins
-- left, each row locked; with p_bucket, that bucket only. The callers check
-- the balance first under the viewer's lock, so a shortfall here is a
-- caller's bug, and raises.
create function public.spend_coins(p_user_id text, p_amount integer, p_bucket text default null)
returns void
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_left integer := p_amount;
  v_take integer;
  v_lot record;
begin
  for v_lot in
    select l.id, l.remaining
    from public.coin_lots l
    where l.user_id = p_user_id
      and l.remaining > 0
      and (l.bucket = 'purchased' or l.expires_at > now())
      and (p_bucket is null or l.bucket = p_bucket)
    order by
      case l.bucket when 'earned' then 0 else 1 end,
      l.expires_at,
      l.created_at,
      l.id
    for update
  loop
    v_take := least(v_left, v_lot.remaining);
    update public.coin_lots
    set remaining = remaining - v_take
    where id = v_lot.id;
    v_left := v_left - v_take;
    exit when v_left = 0;
  end loop;

  if v_left > 0 then
    raise exception 'spend_coins(): the lots can''t cover the amount';
  end if;
end;
$$;

comment on function public.spend_coins(text, integer, text) is
  'Internal: takes coins from a viewer''s lots, earned first by soonest '
  'expiry, then bought oldest first; with p_bucket, that bucket only. Raises '
  'when the lots can''t cover it (a caller''s bug). Call inside the viewer''s '
  'lock.';

revoke all on function public.spend_coins(text, integer, text)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- unlock_quote(): what the unlock sheet shows
-- ---------------------------------------------------------------------------

-- Writes nothing (§ 11.5). {"status": <the lock rule>}, and when locked:
--   episode_id, series_id, episode_number,
--   price                   the series' coins per episode,
--   balance,
--   rest                    {"episodes", "full_price", "price"} for the rest
--                           of the series, by unlock_rest_of_series()'s rule;
--                           null when it would answer anything but a price
--                           (one episode left),
--   wait                    null until D06,
--   first_top_up_eligible   never bought coins, and a first top-up pack is on,
--   auto_unlock,
--   packs                   the active packs' coins (never a price): the first
--                           top-up first and only when eligible, then by sort.
create function public.unlock_quote(p_episode_id uuid)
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
    -- TODO(wait): D06 puts § 11.9's wait status and seconds here.
    'wait', null,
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
  'null), wait (null until D06), first_top_up_eligible, auto_unlock and packs '
  '(coins only; prices come from the stores).';

revoke all on function public.unlock_quote(uuid) from public, anon, authenticated;
grant execute on function public.unlock_quote(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- unlock_episode(): one episode for coins
-- ---------------------------------------------------------------------------

-- § 11.4. The app sends the price it showed; the server decides. Answers:
--   {"status": "unavailable"}                        no caller, or not live
--   {"status": "already_open", "access": ...}        free, unlocked or member:
--                                                    a subscriber is never
--                                                    charged
--   {"status": "price_changed", "price": n}          not the price shown (§ 14.5)
--   {"status": "insufficient", "balance", "price"}   too few coins
--   {"status": "unlocked", "balance"}                coins spent, unlocked
-- Auto-unlock (§ 11.7) is this call at the countdown's end, made by the app
-- only when the viewer's switch is on.
create function public.unlock_episode(p_episode_id uuid, p_expected_price integer)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_state text;
  v_series_id uuid;
  v_price integer;
  v_balance jsonb;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  -- The viewer's lock: a second tap waits here, then finds the unlock.
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  v_state := public.episode_watch_state(p_episode_id, v_caller);
  if v_state = 'unavailable' then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if v_state <> 'locked' then
    return jsonb_build_object('status', 'already_open', 'access', v_state);
  end if;

  select ec.series_id, s.coins_per_episode
    into v_series_id, v_price
  from public.episodes_catalog ec
  join public.series s on s.id = ec.series_id
  where ec.id = p_episode_id;

  if not found then
    return jsonb_build_object('status', 'unavailable');
  end if;

  if p_expected_price is distinct from v_price then
    return jsonb_build_object('status', 'price_changed', 'price', v_price);
  end if;

  v_balance := public.coin_balance(v_caller);
  if (v_balance ->> 'available')::integer < v_price then
    return jsonb_build_object('status', 'insufficient', 'balance', v_balance, 'price', v_price);
  end if;

  perform public.spend_coins(v_caller, v_price);

  insert into public.episode_unlocks (user_id, episode_id, series_id, source, coins_spent)
  values (v_caller, p_episode_id, v_series_id, 'coins', v_price);

  insert into public.coin_transactions (
    user_id, kind, amount, balance_after, episode_id, series_id
  ) values (
    v_caller, 'spend', -v_price,
    (public.coin_balance(v_caller) ->> 'available')::integer,
    p_episode_id, v_series_id
  );

  return jsonb_build_object('status', 'unlocked', 'balance', public.coin_balance(v_caller));
end;
$$;

comment on function public.unlock_episode(uuid, integer) is
  'Unlocks one episode for the caller with coins, under the viewer''s lock: '
  'unavailable, already_open (with access), price_changed (with price), '
  'insufficient (with balance and price) or unlocked (with balance). A '
  'subscriber is never charged.';

revoke all on function public.unlock_episode(uuid, integer) from public, anon, authenticated;
grant execute on function public.unlock_episode(uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- unlock_rest_of_series(): every locked episode left, at a discount
-- ---------------------------------------------------------------------------

-- § 11.6. The series' live episodes whose access is locked and the caller
-- hasn't unlocked, at
--   ceil(n x coins_per_episode x (100 - rest_of_series_discount_pct) / 100).
-- Offered only for two or more: with one, the discount would undercut a
-- single unlock. Episodes released later aren't included. Answers:
--   unavailable                    no caller, a series that isn't published,
--                                  or one episode left
--   already_open                   a subscriber, or none left
--   price_changed (price, episodes), insufficient (balance, price, episodes),
--   unlocked (episodes, balance)
-- The total is split across the unlock rows to sum exactly: floor(total / n)
-- each, one more on the lowest-numbered (total mod n).
create function public.unlock_rest_of_series(p_series_id uuid, p_expected_price integer)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_coins_per_episode integer;
  v_discount_pct integer;
  v_episode_ids uuid[];
  v_count integer;
  v_total integer;
  v_balance jsonb;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  select s.coins_per_episode
    into v_coins_per_episode
  from public.series s
  where s.id = p_series_id
    and s.status = 'published';

  if not found then
    return jsonb_build_object('status', 'unavailable');
  end if;

  -- A subscriber is never charged. The caller is the token's, so
  -- has_active_plan() answers for them.
  if public.has_active_plan() then
    return jsonb_build_object('status', 'already_open');
  end if;

  -- Read once: the count, the price and the rows written all come from this
  -- list, even if the catalogue changes meanwhile.
  select coalesce(array_agg(ec.id order by ec.number), '{}')
    into v_episode_ids
  from public.episodes_catalog ec
  where ec.series_id = p_series_id
    and ec.access = 'locked'
    and not exists (
      select 1
      from public.episode_unlocks u
      where u.user_id = v_caller
        and u.episode_id = ec.id
    );

  v_count := cardinality(v_episode_ids);
  if v_count = 0 then
    return jsonb_build_object('status', 'already_open');
  end if;
  if v_count = 1 then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select c.rest_of_series_discount_pct
    into v_discount_pct
  from public.app_config c
  where c.id = 1;

  v_total := ceil(v_count * v_coins_per_episode * (100 - v_discount_pct) / 100.0)::integer;

  if p_expected_price is distinct from v_total then
    return jsonb_build_object('status', 'price_changed', 'price', v_total, 'episodes', v_count);
  end if;

  v_balance := public.coin_balance(v_caller);
  if (v_balance ->> 'available')::integer < v_total then
    return jsonb_build_object(
      'status', 'insufficient', 'balance', v_balance, 'price', v_total, 'episodes', v_count
    );
  end if;

  perform public.spend_coins(v_caller, v_total);

  insert into public.episode_unlocks (user_id, episode_id, series_id, source, coins_spent)
  select
    v_caller,
    x.id,
    p_series_id,
    'rest_of_series',
    v_total / v_count + case when x.ord <= v_total % v_count then 1 else 0 end
  from unnest(v_episode_ids) with ordinality as x(id, ord);

  insert into public.coin_transactions (
    user_id, kind, amount, balance_after, series_id, note
  ) values (
    v_caller, 'spend', -v_total,
    (public.coin_balance(v_caller) ->> 'available')::integer,
    p_series_id, v_count::text
  );

  return jsonb_build_object(
    'status', 'unlocked', 'episodes', v_count, 'balance', public.coin_balance(v_caller)
  );
end;
$$;

comment on function public.unlock_rest_of_series(uuid, integer) is
  'Unlocks every live locked episode of a series the caller hasn''t unlocked '
  '(two or more), at rest_of_series_discount_pct off, under the viewer''s '
  'lock: unavailable, already_open, price_changed (price, episodes), '
  'insufficient (balance, price, episodes) or unlocked (episodes, balance).';

revoke all on function public.unlock_rest_of_series(uuid, integer) from public, anon, authenticated;
grant execute on function public.unlock_rest_of_series(uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- set_auto_unlock()
-- ---------------------------------------------------------------------------

-- The Wallet's switch (§ 11.7). {"status": "saved", "auto_unlock": ...}. A
-- null is a call that can't be valid (22023).
create function public.set_auto_unlock(p_on boolean)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
begin
  if p_on is null then
    raise exception using
      errcode = '22023',
      message = 'set_auto_unlock() takes true or false';
  end if;

  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_caller, 0));

  insert into public.coin_accounts (user_id, auto_unlock)
  values (v_caller, p_on)
  on conflict (user_id) do update
    set auto_unlock = excluded.auto_unlock;

  return jsonb_build_object('status', 'saved', 'auto_unlock', p_on);
end;
$$;

comment on function public.set_auto_unlock(boolean) is
  'Turns the caller''s auto-unlock on or off, making the account if missing: '
  'saved (with auto_unlock). A null raises 22023.';

revoke all on function public.set_auto_unlock(boolean) from public, anon, authenticated;
grant execute on function public.set_auto_unlock(boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- coin_summary(): the Wallet and Get coins
-- ---------------------------------------------------------------------------

-- {"status": "ok", "balance", "expiring": the next 5 earned lots with coins
-- left ({"coins", "expires_at"}, soonest first), "auto_unlock",
-- "first_top_up_eligible"}. Writes nothing.
create function public.coin_summary()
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
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'balance', public.coin_balance(v_caller),
    'expiring', coalesce((
      select jsonb_agg(
        jsonb_build_object('coins', x.remaining, 'expires_at', x.expires_at)
        order by x.expires_at, x.created_at, x.id
      )
      from (
        select l.remaining, l.expires_at, l.created_at, l.id
        from public.coin_lots l
        where l.user_id = v_caller
          and l.bucket = 'earned'
          and l.remaining > 0
          and l.expires_at > now()
        order by l.expires_at, l.created_at, l.id
        limit 5
      ) x
    ), '[]'::jsonb),
    'auto_unlock', coalesce((
      select a.auto_unlock
      from public.coin_accounts a
      where a.user_id = v_caller
    ), false),
    'first_top_up_eligible',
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
      )
  );
end;
$$;

comment on function public.coin_summary() is
  'The caller''s coins: status ok, balance, expiring (the next 5 earned lots: '
  'coins and expires_at), auto_unlock and first_top_up_eligible. unavailable '
  'without a caller.';

revoke all on function public.coin_summary() from public, anon, authenticated;
grant execute on function public.coin_summary() to authenticated;

-- ---------------------------------------------------------------------------
-- coin_history(): the Wallet's history
-- ---------------------------------------------------------------------------

-- The caller's transactions, newest first, older than p_before (the last
-- row's created_at: created_at is distinct per viewer), p_limit clamped to
-- 1-100 (null means 30). No caller, no rows.
create function public.coin_history(p_before timestamptz default null, p_limit integer default 30)
returns table (
  id uuid,
  kind text,
  amount integer,
  balance_after integer,
  episode_id uuid,
  series_id uuid,
  note text,
  created_at timestamptz
)
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select t.id, t.kind, t.amount, t.balance_after, t.episode_id, t.series_id, t.note, t.created_at
  from public.coin_transactions t
  where t.user_id = (select auth.jwt() ->> 'sub')
    and (p_before is null or t.created_at < p_before)
  order by t.created_at desc, t.id desc
  limit greatest(1, least(100, coalesce(p_limit, 30)));
$$;

comment on function public.coin_history(timestamptz, integer) is
  'The caller''s coin transactions, newest first, older than p_before, 1-100 '
  'rows (30 by default): id, kind, amount, balance_after, episode_id, '
  'series_id, note, created_at. No caller, no rows.';

revoke all on function public.coin_history(timestamptz, integer) from public, anon, authenticated;
grant execute on function public.coin_history(timestamptz, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- credit_coin_purchase(): a store purchase (the server)
-- ---------------------------------------------------------------------------

-- For D26's sync-purchases and webhook, with the project's secret key. A
-- purchase is credited once, by its store transaction id, whichever arrives
-- first. Answers, each with "balance" except invalid:
--   invalid            not a Clerk id, or a blank product or transaction id
--   unknown_product    no coin_packs row (a pack turned off after the sale
--                      still credits)
--   already_credited   this transaction is in the ledger already
--   credited           a bought lot (coins + bonus coins, repaying any debt
--                      first) and a credit noted with the product id
--   refunded           credited, then a refund that had arrived first
--                      (coin_pending_refunds) applied at once
create function public.credit_coin_purchase(
  p_user_id text,
  p_product_id text,
  p_transaction_id text
)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_coins integer;
  v_lot_id uuid;
  v_lot record;
begin
  if coalesce(p_user_id, '') !~ '^user_[A-Za-z0-9]+$'
    or coalesce(btrim(p_product_id), '') = ''
    or coalesce(btrim(p_transaction_id), '') = '' then
    return jsonb_build_object('status', 'invalid');
  end if;

  select p.coins + p.bonus_coins
    into v_coins
  from public.coin_packs p
  where p.product_id = p_product_id;

  if not found then
    return jsonb_build_object('status', 'unknown_product', 'balance', public.coin_balance(p_user_id));
  end if;

  perform pg_advisory_xact_lock(hashtextextended('viewer:' || p_user_id, 0));

  v_lot_id := public.credit_coins(p_user_id, 'purchased', v_coins, 'purchase', p_transaction_id, null);

  if v_lot_id is null then
    return jsonb_build_object('status', 'already_credited', 'balance', public.coin_balance(p_user_id));
  end if;

  update public.coin_accounts
  set first_top_up_at = now()
  where user_id = p_user_id
    and first_top_up_at is null;

  insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id, note)
  values (
    p_user_id, 'credit', v_coins,
    (public.coin_balance(p_user_id) ->> 'available')::integer,
    v_lot_id, p_product_id
  );

  -- A refund that arrived before the purchase: apply it now, as
  -- refund_coin_purchase() would have.
  delete from public.coin_pending_refunds r
  where r.source_ref = p_transaction_id;

  if found then
    select l.original_amount, l.remaining
      into v_lot
    from public.coin_lots l
    where l.id = v_lot_id
    for update;

    update public.coin_lots
    set remaining = 0
    where id = v_lot_id;

    update public.coin_accounts
    set debt = debt + (v_lot.original_amount - v_lot.remaining)
    where user_id = p_user_id;

    insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id)
    values (
      p_user_id, 'refund', -v_lot.original_amount,
      (public.coin_balance(p_user_id) ->> 'available')::integer,
      v_lot_id
    );

    return jsonb_build_object('status', 'refunded', 'balance', public.coin_balance(p_user_id));
  end if;

  return jsonb_build_object('status', 'credited', 'balance', public.coin_balance(p_user_id));
end;
$$;

comment on function public.credit_coin_purchase(text, text, text) is
  'For the server only (service_role): credits a store purchase once by its '
  'transaction id, under the viewer''s lock: invalid, unknown_product, '
  'already_credited, credited or refunded (a refund that arrived first), each '
  'but invalid with balance. A pack turned off still credits.';

revoke all on function public.credit_coin_purchase(text, text, text) from public, anon, authenticated;
grant execute on function public.credit_coin_purchase(text, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- refund_coin_purchase(): a store refund (the server)
-- ---------------------------------------------------------------------------

-- § 11.4. Finds the bought lot by its store transaction id and takes its
-- owner's lock (the lot's owner counts, whatever p_user_id says). Answers:
--   invalid            a blank argument
--   pending            no such purchase yet: kept in coin_pending_refunds,
--                      under p_user_id's lock, for credit_coin_purchase()
--   already_refunded   a refund already names the lot (with balance)
--   refunded           the lot's coins left go to 0, and the coins already
--                      spent from it become debt; a refund of the whole lot
--                      in the history (with balance)
-- Unlocks stay. The balance never shows below 0.
create function public.refund_coin_purchase(p_user_id text, p_transaction_id text)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_locked text;
  v_lot record;
begin
  if coalesce(btrim(p_user_id), '') = '' or coalesce(btrim(p_transaction_id), '') = '' then
    return jsonb_build_object('status', 'invalid');
  end if;

  select l.user_id
    into v_locked
  from public.coin_lots l
  where l.source = 'purchase'
    and l.source_ref = p_transaction_id;

  v_locked := coalesce(v_locked, p_user_id);
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_locked, 0));

  -- Again inside the lock: the purchase may have been credited meanwhile.
  select l.id, l.user_id, l.original_amount, l.remaining
    into v_lot
  from public.coin_lots l
  where l.source = 'purchase'
    and l.source_ref = p_transaction_id
  for update;

  if not found then
    insert into public.coin_pending_refunds (source_ref, user_id)
    values (p_transaction_id, p_user_id)
    on conflict (source_ref) do nothing;
    return jsonb_build_object('status', 'pending');
  end if;

  -- Credited meanwhile, to another viewer: money moves only under its owner's
  -- lock.
  if v_lot.user_id <> v_locked then
    perform pg_advisory_xact_lock(hashtextextended('viewer:' || v_lot.user_id, 0));
  end if;

  if exists (
    select 1
    from public.coin_transactions t
    where t.user_id = v_lot.user_id
      and t.kind = 'refund'
      and t.lot_id = v_lot.id
  ) then
    return jsonb_build_object('status', 'already_refunded', 'balance', public.coin_balance(v_lot.user_id));
  end if;

  update public.coin_lots
  set remaining = 0
  where id = v_lot.id;

  update public.coin_accounts
  set debt = debt + (v_lot.original_amount - v_lot.remaining)
  where user_id = v_lot.user_id;

  insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id)
  values (
    v_lot.user_id, 'refund', -v_lot.original_amount,
    (public.coin_balance(v_lot.user_id) ->> 'available')::integer,
    v_lot.id
  );

  return jsonb_build_object('status', 'refunded', 'balance', public.coin_balance(v_lot.user_id));
end;
$$;

comment on function public.refund_coin_purchase(text, text) is
  'For the server only (service_role): refunds a store purchase by its '
  'transaction id, under the lot owner''s lock: invalid, pending (kept until '
  'the purchase is credited), already_refunded or refunded (coins spent from '
  'the lot become debt), the last two with balance. Unlocks stay.';

revoke all on function public.refund_coin_purchase(text, text) from public, anon, authenticated;
grant execute on function public.refund_coin_purchase(text, text) to service_role;

-- ---------------------------------------------------------------------------
-- expire_earned_coins(): the expiry job (the server)
-- ---------------------------------------------------------------------------

-- § 10.9, run every hour by pg_cron (the next file). Viewers with earned coins
-- left in a lot past its date, the oldest such lot first, AT MOST 500 A RUN:
-- each viewer's lock is held until the run ends, and the shared lock table
-- holds about 64 locks per server connection, so an uncapped run would fail
-- whole, every time, once that many viewers' coins expire together. A viewer
-- whose lock is busy is skipped and taken next run. Each lot goes to 0, with
-- an 'expire' of its coins left. The balance already left them out
-- (coin_balance()), so a backlog only delays the history's rows. Answers
-- {"viewers", "lots", "coins", "skipped"}.
create function public.expire_earned_coins()
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_viewer record;
  v_lot record;
  v_viewers integer := 0;
  v_lots integer := 0;
  v_coins integer := 0;
  v_skipped integer := 0;
begin
  for v_viewer in
    select l.user_id
    from public.coin_lots l
    where l.bucket = 'earned'
      and l.remaining > 0
      and l.expires_at <= now()
    group by l.user_id
    order by min(l.expires_at), l.user_id
    limit 500
  loop
    if not pg_try_advisory_xact_lock(hashtextextended('viewer:' || v_viewer.user_id, 0)) then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    v_viewers := v_viewers + 1;

    for v_lot in
      select l.id, l.remaining
      from public.coin_lots l
      where l.user_id = v_viewer.user_id
        and l.bucket = 'earned'
        and l.remaining > 0
        and l.expires_at <= now()
      order by l.expires_at, l.created_at, l.id
      for update
    loop
      update public.coin_lots
      set remaining = 0
      where id = v_lot.id;

      insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id)
      values (
        v_viewer.user_id, 'expire', -v_lot.remaining,
        (public.coin_balance(v_viewer.user_id) ->> 'available')::integer,
        v_lot.id
      );

      v_lots := v_lots + 1;
      v_coins := v_coins + v_lot.remaining;
    end loop;
  end loop;

  return jsonb_build_object(
    'viewers', v_viewers, 'lots', v_lots, 'coins', v_coins, 'skipped', v_skipped
  );
end;
$$;

comment on function public.expire_earned_coins() is
  'The hourly expiry job (pg_cron, expire-earned-coins): zeroes earned lots '
  'past their date for at most 500 viewers a run, oldest first, with an '
  'expire transaction each; skips a viewer whose lock is busy. Answers '
  '{viewers, lots, coins, skipped}. service_role and the job only.';

revoke all on function public.expire_earned_coins() from public, anon, authenticated;
grant execute on function public.expire_earned_coins() to service_role;

-- ---------------------------------------------------------------------------
-- admin_viewer_summary(): Viewer support, read (admins)
-- ---------------------------------------------------------------------------

-- § 14.2. One viewer's money, by Clerk id: account (auto_unlock, debt,
-- first_top_up_at; null without one), balance, lots (newest 200),
-- transactions (newest 100), unlocks (newest 200), plan (their entitlements
-- row, or null). Never a name or an email: the dashboard reads those from
-- Clerk. 42501 for anyone but an admin.
create function public.admin_viewer_summary(p_user_id text)
returns jsonb
language plpgsql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_viewer_summary() is for admins';
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'user_id', p_user_id,
    'account', (
      select jsonb_build_object(
        'auto_unlock', a.auto_unlock,
        'debt', a.debt,
        'first_top_up_at', a.first_top_up_at
      )
      from public.coin_accounts a
      where a.user_id = p_user_id
    ),
    'balance', public.coin_balance(p_user_id),
    'lots', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', x.id,
          'bucket', x.bucket,
          'original_amount', x.original_amount,
          'remaining', x.remaining,
          'expires_at', x.expires_at,
          'source', x.source,
          'source_ref', x.source_ref,
          'created_at', x.created_at
        )
        order by x.created_at desc, x.id desc
      )
      from (
        select l.id, l.bucket, l.original_amount, l.remaining, l.expires_at,
          l.source, l.source_ref, l.created_at
        from public.coin_lots l
        where l.user_id = p_user_id
        order by l.created_at desc, l.id desc
        limit 200
      ) x
    ), '[]'::jsonb),
    'transactions', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', x.id,
          'kind', x.kind,
          'amount', x.amount,
          'balance_after', x.balance_after,
          'episode_id', x.episode_id,
          'series_id', x.series_id,
          'lot_id', x.lot_id,
          'note', x.note,
          'created_at', x.created_at
        )
        order by x.created_at desc, x.id desc
      )
      from (
        select t.id, t.kind, t.amount, t.balance_after, t.episode_id, t.series_id,
          t.lot_id, t.note, t.created_at
        from public.coin_transactions t
        where t.user_id = p_user_id
        order by t.created_at desc, t.id desc
        limit 100
      ) x
    ), '[]'::jsonb),
    'unlocks', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'series_id', x.series_id,
          'episode_id', x.episode_id,
          'source', x.source,
          'coins_spent', x.coins_spent,
          'created_at', x.created_at
        )
        order by x.created_at desc, x.episode_id
      )
      from (
        select u.series_id, u.episode_id, u.source, u.coins_spent, u.created_at
        from public.episode_unlocks u
        where u.user_id = p_user_id
        order by u.created_at desc, u.episode_id
        limit 200
      ) x
    ), '[]'::jsonb),
    'plan', (
      select to_jsonb(e) - 'user_id'
      from public.entitlements e
      where e.user_id = p_user_id
      order by e.expires_at desc nulls first
      limit 1
    )
  );
end;
$$;

comment on function public.admin_viewer_summary(text) is
  'Admins only (42501 otherwise): one viewer''s money by Clerk id: account, '
  'balance, lots (newest 200), transactions (newest 100), unlocks (newest '
  '200) and plan (the entitlements row, or null). Never a name or an email.';

revoke all on function public.admin_viewer_summary(text) from public, anon, authenticated;
grant execute on function public.admin_viewer_summary(text) to authenticated;

-- ---------------------------------------------------------------------------
-- admin_adjust_coins(): Viewer support, write (admins)
-- ---------------------------------------------------------------------------

-- § 14.2. Adds or removes coins in one bucket, with a reason the viewer reads
-- in their history (the transaction's note). Answers:
--   invalid        not a Clerk id; an amount of 0; a bucket other than
--                  purchased or earned; a reason blank or over 500 characters
--   insufficient   a removal the bucket can't cover (with its coins)
--   adjusted       done (with balance)
-- Added earned coins last app_config.earned_coin_expiry_days. Each adjustment
-- writes one activity_log row by the admin, naming the viewer by Clerk id
-- only. 42501 for anyone but an admin.
create function public.admin_adjust_coins(
  p_user_id text,
  p_amount integer,
  p_bucket text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_admin text := auth.jwt() ->> 'sub';
  v_reason text := btrim(coalesce(p_reason, ''));
  v_expiry_days integer;
  v_lot_id uuid;
  v_coins integer;
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_adjust_coins() is for admins';
  end if;

  if coalesce(p_user_id, '') !~ '^user_[A-Za-z0-9]+$'
    or coalesce(p_amount, 0) = 0
    or coalesce(p_bucket, '') not in ('purchased', 'earned')
    or v_reason = ''
    or char_length(v_reason) > 500 then
    return jsonb_build_object('status', 'invalid');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('viewer:' || p_user_id, 0));

  if p_amount > 0 then
    select c.earned_coin_expiry_days
      into v_expiry_days
    from public.app_config c
    where c.id = 1;

    v_lot_id := public.credit_coins(
      p_user_id, p_bucket, p_amount, 'admin', gen_random_uuid()::text,
      case when p_bucket = 'earned' then now() + make_interval(days => v_expiry_days) end
    );
  else
    v_coins := (public.coin_balance(p_user_id) ->> p_bucket)::integer;
    if v_coins < -p_amount then
      return jsonb_build_object('status', 'insufficient', 'coins', v_coins);
    end if;
    perform public.spend_coins(p_user_id, -p_amount, p_bucket);
  end if;

  insert into public.coin_transactions (user_id, kind, amount, balance_after, lot_id, note)
  values (
    p_user_id, 'adjust', p_amount,
    (public.coin_balance(p_user_id) ->> 'available')::integer,
    v_lot_id, v_reason
  );

  insert into public.activity_log (actor_id, message)
  values (
    v_admin,
    format(
      '%s — coins adjusted: %s %s. Reason: %s',
      p_user_id,
      case when p_amount > 0 then '+' || p_amount else p_amount::text end,
      p_bucket,
      v_reason
    )
  );

  return jsonb_build_object('status', 'adjusted', 'balance', public.coin_balance(p_user_id));
end;
$$;

comment on function public.admin_adjust_coins(text, integer, text, text) is
  'Admins only (42501 otherwise): adds or removes coins in one bucket for a '
  'viewer, under the viewer''s lock, with a reason the viewer reads: invalid, '
  'insufficient (with the bucket''s coins) or adjusted (with balance). Writes '
  'one activity_log row naming the viewer by Clerk id.';

revoke all on function public.admin_adjust_coins(text, integer, text, text) from public, anon, authenticated;
grant execute on function public.admin_adjust_coins(text, integer, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), after
-- the schedule's file's:
-- ---------------------------------------------------------------------------
-- drop function if exists public.admin_adjust_coins(text, integer, text, text);
-- drop function if exists public.admin_viewer_summary(text);
-- drop function if exists public.expire_earned_coins();
-- drop function if exists public.refund_coin_purchase(text, text);
-- drop function if exists public.credit_coin_purchase(text, text, text);
-- drop function if exists public.coin_history(timestamptz, integer);
-- drop function if exists public.coin_summary();
-- drop function if exists public.set_auto_unlock(boolean);
-- drop function if exists public.unlock_rest_of_series(uuid, integer);
-- drop function if exists public.unlock_episode(uuid, integer);
-- drop function if exists public.unlock_quote(uuid);
-- drop function if exists public.spend_coins(text, integer, text);
-- drop function if exists public.credit_coins(text, text, integer, text, text, timestamptz);
-- drop function if exists public.coin_balance(text);
-- drop function if exists public.playback_grants(text, uuid[]);
-- drop function if exists public.can_watch_episode(uuid);
-- drop function if exists public.episode_watch_state(uuid, text);
