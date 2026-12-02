-- The micro-drama money, part 1 of 3: the coin ledger, the unlocks and the
-- coin packs (the mobile app's prompt D05; architecture § 9.2, § 9.4, § 9.10,
-- § 11.3, § 11.4, in the app repository's docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: six new tables (coin_packs, coin_accounts, coin_lots,
-- coin_transactions, episode_unlocks, coin_pending_refunds), two new
-- app_config columns (rest_of_series_discount_pct, earned_coin_expiry_days),
-- two updated_at triggers, row level security and grants. The functions are
-- the next file (20261202120332), the expiry job's schedule the one after
-- (20261202120338).
--
-- WHY: the lock rule (can_watch_episode(), playback_grants()) needs
-- episode_unlocks, and this ledger is the only coin balance there is: the
-- rewards (D06) credit through it, account deletion (D08) clears it, playback
-- (D09) signs only what it allows, the app's unlock sheet and wallet (D26)
-- read it.
--
-- ADDITIVE, WITH TWO NEW COLUMNS ON app_config (D03's table, which later
-- groups extend with their own keys, each with a default). Nothing else that
-- exists is altered: the legacy unlocks table, entitlements, has_active_plan()
-- and reader_config() are untouched, and set_updated_at() is reused as it is.
--
-- THE APP NEVER WRITES MONEY: viewers read their own rows here and change
-- coins and unlocks only through the functions of the next file, which take
-- the viewer's lock. No price, currency or store product id of a real pack is
-- in any table (the stores own prices); coin_packs starts empty, and the
-- dashboard (D13) and the store setup (D33) fill it.
--
-- A VIEWER IS user_id text, the Clerk id from auth.jwt() ->> 'sub', never a
-- uuid.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
-- app_config is the one existing table locked here, for an instant.
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- coin_packs
-- ---------------------------------------------------------------------------

-- The coin packs the stores sell (architecture § 11.3): how many coins each
-- product id gives. NO PRICE: the store sets it and the app shows the store's
-- own price string in the viewer's currency.
create table public.coin_packs (
  -- One id for both stores (§ 11.3). D13's form narrows it further.
  product_id text primary key,
  coins integer not null,
  bonus_coins integer not null default 0,
  -- The first top-up offer: shown only to a viewer who never bought coins.
  is_first_top_up boolean not null default false,
  badge text,
  sort integer not null default 0,
  -- A pack turned off leaves the sheet; a sale made just before still
  -- credits (credit_coin_purchase()).
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint coin_packs_product_id_format check (product_id ~ '^[a-z0-9][a-z0-9_.]{0,99}$'),
  constraint coin_packs_coins_positive check (coins > 0),
  constraint coin_packs_bonus_coins_non_negative check (bonus_coins >= 0),
  constraint coin_packs_badge_check check (badge is null or badge in ('best_value'))
);

comment on table public.coin_packs is
  'Coin packs sold by the stores: coins and bonus coins per store product id, '
  'never a price (the stores own prices). Viewers read the active ones; admins '
  'write them (D13). At most one active first top-up pack.';

-- One active first top-up pack at a time.
create unique index coin_packs_one_active_first_top_up_idx
  on public.coin_packs ((true))
  where is_first_top_up and is_active;

-- ---------------------------------------------------------------------------
-- coin_accounts
-- ---------------------------------------------------------------------------

-- One row per viewer who ever held coins or set a coin preference. Made by the
-- functions when first needed; a viewer without one has a balance of 0.
create table public.coin_accounts (
  user_id text primary key,
  -- Unlock the next episode automatically at the countdown's end (§ 11.7).
  auto_unlock boolean not null default false,
  -- Coins a refunded purchase took back after they were spent (§ 11.4). The
  -- next bought coins repay it first; the balance never shows below 0.
  debt integer not null default 0,
  -- The first coin purchase. None: the first top-up offer is still open.
  first_top_up_at timestamptz,
  -- The daily reward's timezone and when it last changed (D06's).
  reward_timezone text,
  last_timezone_change_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint coin_accounts_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$'),
  constraint coin_accounts_debt_non_negative check (debt >= 0)
);

comment on table public.coin_accounts is
  'One row per viewer with coins or coin settings: auto_unlock, debt (coins '
  'a refund took back after they were spent), first_top_up_at, and D06''s '
  'reward timezone. Written only by the money functions.';

-- ---------------------------------------------------------------------------
-- coin_lots
-- ---------------------------------------------------------------------------

-- Every credit is a lot, spent down by spend_coins() (§ 11.3): earned coins
-- first by soonest expiry, then bought coins oldest first.
create table public.coin_lots (
  id uuid primary key default gen_random_uuid(),
  user_id text not null references public.coin_accounts (user_id) on delete cascade,
  -- purchased: bought from a store (or given as bought by an admin); never
  -- expires (Apple 3.1.1). earned: rewards; always carries its expiry.
  bucket text not null,
  original_amount integer not null,
  remaining integer not null,
  expires_at timestamptz,
  source text not null,
  -- What made it, unique per source across every viewer (§ 11.4): the store
  -- transaction id for a purchase, D06's keys (which include the viewer's
  -- id) for rewards, a new uuid for an admin's adjustment.
  source_ref text not null,
  -- clock_timestamp(), not now(): lots made in one transaction keep their
  -- order, which spend_coins() follows.
  created_at timestamptz not null default clock_timestamp(),

  constraint coin_lots_bucket_check check (bucket in ('purchased', 'earned')),
  constraint coin_lots_original_amount_positive check (original_amount > 0),
  constraint coin_lots_remaining_range check (remaining >= 0 and remaining <= original_amount),
  -- Bought coins never expire.
  constraint coin_lots_purchased_never_expire check (bucket = 'earned' or expires_at is null),
  -- Earned coins always carry their date.
  constraint coin_lots_earned_expire check (bucket = 'purchased' or expires_at is not null),
  constraint coin_lots_source_check
    check (source in ('purchase', 'daily_reward', 'task', 'ad', 'referral', 'admin')),
  constraint coin_lots_source_bucket check (
    (bucket = 'purchased' and source in ('purchase', 'admin'))
    or (bucket = 'earned' and source in ('daily_reward', 'task', 'ad', 'referral', 'admin'))
  ),
  -- The idempotency key: a webhook and sync-purchases (D26), or two taps on a
  -- reward (D06), credit once between them.
  constraint coin_lots_source_source_ref_key unique (source, source_ref)
);

comment on table public.coin_lots is
  'Coin lots: each credit, by bucket (purchased never expires; earned always '
  'carries expires_at), with what is left of it. Unique by (source, '
  'source_ref) so a credit is written once. Written only by the money '
  'functions.';

-- Spending and the balance: a viewer's lots with coins left.
create index coin_lots_user_id_bucket_expires_at_idx
  on public.coin_lots (user_id, bucket, expires_at)
  where remaining > 0;

-- The expiry job: earned coins left, by date.
create index coin_lots_expires_at_idx
  on public.coin_lots (expires_at)
  where bucket = 'earned' and remaining > 0;

-- Every lot of a viewer, newest first: the admin summary, and the cascade when
-- an account is deleted (D08). The two indexes above hold only lots with
-- coins left.
create index coin_lots_user_id_created_at_idx
  on public.coin_lots (user_id, created_at desc);

-- ---------------------------------------------------------------------------
-- coin_transactions
-- ---------------------------------------------------------------------------

-- The history the viewer reads (Wallet, D26): one row per change of coins.
create table public.coin_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id text not null references public.coin_accounts (user_id) on delete cascade,
  kind text not null,
  -- Signed: a credit adds; a spend, an expiry and a refund take away; an
  -- admin's adjustment does either.
  amount integer not null,
  -- The available balance after this change, never below 0.
  balance_after integer not null,
  -- What it concerned. No foreign keys: the history outlives what it names.
  episode_id uuid,
  series_id uuid,
  lot_id uuid,
  -- A credit: the product id. A rest-of-series spend: how many episodes. An
  -- admin's adjustment: the admin's reason, which the viewer reads.
  note text,
  -- clock_timestamp(), not now(): rows written in one transaction keep
  -- distinct, ordered times, so coin_history()'s cursor skips none.
  created_at timestamptz not null default clock_timestamp(),

  constraint coin_transactions_kind_check
    check (kind in ('credit', 'spend', 'expire', 'refund', 'adjust')),
  constraint coin_transactions_amount_sign check (
    (kind = 'credit' and amount > 0)
    or (kind in ('spend', 'expire', 'refund') and amount < 0)
    or (kind = 'adjust' and amount <> 0)
  ),
  constraint coin_transactions_balance_after_non_negative check (balance_after >= 0)
);

comment on table public.coin_transactions is
  'Each viewer''s coin history: credit, spend, expire, refund or adjust, '
  'signed by kind, with the available balance after it. Written only by the '
  'money functions. Its ids name episodes, series and lots without foreign '
  'keys, so it outlives them.';

-- The viewer's history, newest first (coin_history()).
create index coin_transactions_user_id_created_at_idx
  on public.coin_transactions (user_id, created_at desc);

-- ---------------------------------------------------------------------------
-- episode_unlocks
-- ---------------------------------------------------------------------------

-- Who may watch which locked episode, for good (§ 9.4). Written by the unlock
-- functions here, by the wait (D06) and by the server's other functions.
create table public.episode_unlocks (
  user_id text not null,
  episode_id uuid not null,
  -- Copied beside episode_id, and checked against it by the pair key below.
  series_id uuid not null,
  source text not null,
  coins_spent integer not null default 0,
  created_at timestamptz not null default now(),

  primary key (user_id, episode_id),
  -- RESTRICT: an episode, or a series, someone unlocked can't be deleted
  -- (§ 9.4's delete rule); the dashboard takes it down instead. CASCADE on
  -- update: an episode moved to another series takes its unlocks along.
  constraint episode_unlocks_episode_id_series_id_fkey
    foreign key (episode_id, series_id)
    references public.episodes (id, series_id)
    on delete restrict
    on update cascade,
  constraint episode_unlocks_source_check
    check (source in ('coins', 'rest_of_series', 'wait', 'ad', 'gift', 'admin')),
  constraint episode_unlocks_coins_spent_non_negative check (coins_spent >= 0)
);

comment on table public.episode_unlocks is
  'Locked episodes each viewer may watch, for good: by coins, the rest of the '
  'series, the wait (D06), an ad (v2), a gift or an admin. Written only by '
  'server functions. An unlocked episode can''t be deleted (on delete '
  'restrict).';

-- D06's wait rule: a viewer's unlocks in a series by source and time.
create index episode_unlocks_user_id_series_id_source_created_at_idx
  on public.episode_unlocks (user_id, series_id, source, created_at);

-- The pair key's lookups from episodes (the delete rule, an episode's move).
create index episode_unlocks_episode_id_series_id_idx
  on public.episode_unlocks (episode_id, series_id);

-- ---------------------------------------------------------------------------
-- coin_pending_refunds
-- ---------------------------------------------------------------------------

-- A refund that arrived before its purchase was credited (a webhook can beat
-- sync-purchases): credit_coin_purchase() applies it the moment the purchase
-- lands, and deletes the row.
create table public.coin_pending_refunds (
  -- The store transaction id: a purchase lot's source_ref.
  source_ref text primary key,
  user_id text not null,
  received_at timestamptz not null default now()
);

comment on table public.coin_pending_refunds is
  'Refunds received before their purchase was credited, by store transaction '
  'id; applied and deleted by credit_coin_purchase(). Server only.';

-- ---------------------------------------------------------------------------
-- app_config: the money settings
-- ---------------------------------------------------------------------------

-- The owner's values (D05, 2026-12-02): 15% off the rest of a series, and
-- earned coins that last 30 days. Admins change both in D13's Money section. A
-- change reaches new credits and quotes only: a lot keeps the date it was
-- given. Adding a column with a constant default rewrites no row.
alter table public.app_config
  add column rest_of_series_discount_pct integer not null default 15,
  add column earned_coin_expiry_days integer not null default 30,
  add constraint app_config_rest_of_series_discount_pct_range
    check (rest_of_series_discount_pct between 0 and 50),
  add constraint app_config_earned_coin_expiry_days_positive
    check (earned_coin_expiry_days > 0);

comment on column public.app_config.rest_of_series_discount_pct is
  'Percent off "the rest of the series" (unlock_rest_of_series()), 0 to 50.';
comment on column public.app_config.earned_coin_expiry_days is
  'Days an earned coin lasts from its credit. Bought coins never expire.';

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------

-- updated_at, with the existing set_updated_at(), unchanged.
create trigger coin_packs_set_updated_at
  before update on public.coin_packs
  for each row
  execute function public.set_updated_at();

create trigger coin_accounts_set_updated_at
  before update on public.coin_accounts
  for each row
  execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.coin_packs enable row level security;
alter table public.coin_accounts enable row level security;
alter table public.coin_lots enable row level security;
alter table public.coin_transactions enable row level security;
alter table public.episode_unlocks enable row level security;
alter table public.coin_pending_refunds enable row level security;

-- This project's default privileges hand every new public table ALL rights
-- for anon and authenticated, TRUNCATE included, which RLS does not govern.
-- anon (a guest) gets nothing: guests hold no coins and see no pack.
-- authenticated gets exactly what the policies below decide. service_role
-- keeps the default ALL and bypasses RLS (the server functions, D26's
-- purchases, D08's account deletion).
revoke all on table
  public.coin_packs,
  public.coin_accounts,
  public.coin_lots,
  public.coin_transactions,
  public.episode_unlocks,
  public.coin_pending_refunds
from anon, authenticated;

-- Admins write packs (D13); viewers read the active ones.
grant select, insert, update, delete on table public.coin_packs to authenticated;

-- Viewers read their own money; the functions write it.
grant select on table
  public.coin_accounts,
  public.coin_lots,
  public.coin_transactions,
  public.episode_unlocks
to authenticated;

-- coin_pending_refunds: no grant and no policy. Server only.

-- (select ...) makes Postgres check is_admin() and read the claim once per
-- statement, not once per row.
create policy coin_packs_select on public.coin_packs
  for select
  to authenticated
  using (is_active or (select public.is_admin()));

create policy coin_packs_insert on public.coin_packs
  for insert
  to authenticated
  with check ((select public.is_admin()));

create policy coin_packs_update on public.coin_packs
  for update
  to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

create policy coin_packs_delete on public.coin_packs
  for delete
  to authenticated
  using ((select public.is_admin()));

-- Own rows only, with no is_admin() branch: admins see a viewer's money only
-- through admin_viewer_summary() (architecture § 9.10).
create policy coin_accounts_select on public.coin_accounts
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy coin_lots_select on public.coin_lots
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy coin_transactions_select on public.coin_transactions
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

create policy episode_unlocks_select on public.episode_unlocks
  for select
  to authenticated
  using (user_id = (select auth.jwt() ->> 'sub'));

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), after
-- the schedule's and the functions' files':
-- ---------------------------------------------------------------------------
-- alter table public.app_config
--   drop column if exists earned_coin_expiry_days,
--   drop column if exists rest_of_series_discount_pct;
-- drop table if exists public.coin_pending_refunds;
-- drop table if exists public.episode_unlocks;
-- drop table if exists public.coin_transactions;
-- drop table if exists public.coin_lots;
-- drop table if exists public.coin_accounts;
-- drop table if exists public.coin_packs;
