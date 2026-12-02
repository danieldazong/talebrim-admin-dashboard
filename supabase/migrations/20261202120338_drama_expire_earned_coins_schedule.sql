-- The micro-drama money, part 3 of 3: the expiry job's schedule (the mobile
-- app's prompt D05; architecture § 10.9).
--
-- Every hour at :15, pg_cron runs public.expire_earned_coins() (the previous
-- file, 20261202120332) as the migration's owner, inside the database: no Edge
-- Function, no secret, no network. Each run takes at most 500 viewers, oldest
-- expiry first, so a backlog clears over the next runs. Meanwhile the balance
-- never counts a lot past its date (coin_balance()), so the job only writes
-- the history's 'expire' rows on time. A run takes seconds, so two never
-- overlap.
--
-- PURELY ADDITIVE. Creates one cron job. Alters nothing.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

select cron.schedule(
  'expire-earned-coins',
  '15 * * * *',
  $$select public.expire_earned_coins()$$
);

-- Teardown (local resets only)
-- select cron.unschedule('expire-earned-coins');
