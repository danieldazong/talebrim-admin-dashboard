-- The micro-drama statistics and new-episode alerts, part 2 of 2: the alert
-- job's schedule (the mobile app's prompt D07; architecture § 10.6, § 10.9).
--
-- Every minute, pg_cron calls the Edge Function notify-new-episodes through
-- pg_net. Applied after the function is deployed, with the two copies of the
-- shared secret the legacy job uses already in place: Vault's
-- `notify_new_chapters_secret`, read at each run, and the functions'
-- NOTIFY_CRON_SECRET. The secret is never in this file. D35 keeps the Vault
-- entry when it removes the legacy job.
--
-- The schedule only fires an HTTP call, so runs can overlap if one is slow: a
-- run takes about a second, so a minute leaves room. To stop it:
--   select cron.unschedule('notify-new-episodes');
--
-- PURELY ADDITIVE. Creates one cron job. Alters nothing.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

select cron.schedule(
  'notify-new-episodes',
  '* * * * *',
  $$
  select net.http_post(
    url := 'https://fwjrdzzdtshbqrfkgivd.supabase.co/functions/v1/notify-new-episodes',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-notify-secret', (
        select decrypted_secret
        from vault.decrypted_secrets
        where name = 'notify_new_chapters_secret'
      )
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 60000
  );
  $$
);

-- Teardown (local resets only)
-- select cron.unschedule('notify-new-episodes');
