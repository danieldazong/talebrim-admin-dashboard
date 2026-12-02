-- Push tokens know their platform: the mobile app's alerts on the iPhone
-- (Decisions — 2026-10-06, "iOS alerts as built" and "Alerts in Expo Go on
-- the iPhone", in the mobile app's AGENTS.md; approved by the owner on
-- 2026-10-06).
--
-- Until now push_tokens.platform could only be 'android', by a check and by
-- its default, and set_push_token() never wrote it. An iPhone's token was
-- stored labelled 'android'. Nothing reads the label (the notify-new-chapters
-- function sends to every token alike), so delivery was never affected. The
-- label is for support, analytics and any per-platform sending later, and it
-- can't be corrected afterwards: nothing else tells an iPhone's Expo token from
-- an Android's.
--
-- ADDITIVE, AND BACKWARD COMPATIBLE:
--   * the check allows 'ios' beside 'android'; the default stays 'android';
--   * set_push_token() takes the platform as a third argument that defaults to
--     'android', so every Android build already in the field, which sends two
--     named arguments, keeps working and keeps labelling its phone 'android'.
--
-- Touches only the mobile app's own objects (push_tokens and its function).
-- Nothing on books, chapters, app_settings or activity_log.

-- Best effort: give up on the table lock after 5 seconds rather than queue
-- every reader's query behind a long one (a local setting, gone at the end of
-- this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- One ALTER with both subcommands, so there is no moment without a check.
alter table public.push_tokens
  drop constraint push_tokens_platform_check,
  add constraint push_tokens_platform_check
    check (platform in ('android', 'ios'));

comment on column public.push_tokens.platform is
  'The system the phone runs: android or ios. Written by set_push_token(); '
  'informational, nothing sends differently by it yet.';

-- Dropped and created again, not replaced: `create or replace` with another
-- parameter list would leave the two-argument function beside the new one, and
-- PostgREST can't choose between two functions that both fit a call made with
-- two named arguments. The new one fits that call alone, through its default.
drop function public.set_push_token(text, boolean);

create function public.set_push_token(
  p_token text,
  p_enabled boolean,
  p_platform text default 'android'
)
returns void
language plpgsql
volatile
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  caller text := (select auth.jwt() ->> 'sub');
begin
  if caller is null or caller = '' then
    raise exception 'set_push_token: not signed in' using errcode = '42501';
  end if;
  if p_enabled is null
    or p_token is null
    or p_token !~ '^Expo(nent)?PushToken\[[A-Za-z0-9_-]{1,200}\]$' then
    raise exception 'set_push_token: not an Expo push token' using errcode = '22023';
  end if;
  if p_platform is null or p_platform not in ('android', 'ios') then
    raise exception 'set_push_token: not a known platform' using errcode = '22023';
  end if;

  if p_enabled then
    -- The phone's token is the caller's, taken from any other account that
    -- held it, and its platform label is made true if it was wrong (an iPhone
    -- registered before this migration is labelled 'android' until it
    -- registers again).
    insert into public.push_tokens (user_id, token, platform)
      values (caller, p_token, p_platform)
      on conflict (token) do update
        set user_id = excluded.user_id,
            platform = excluded.platform
        where public.push_tokens.user_id is distinct from excluded.user_id
           or public.push_tokens.platform is distinct from excluded.platform;
  else
    delete from public.push_tokens where token = p_token;
  end if;
end;
$$;

comment on function public.set_push_token(text, boolean, text) is
  'Mobile new-chapter alerts: true gives the phone''s token to the caller '
  '(taking it from any other account) and records its platform, false '
  'releases it whoever holds it.';

-- As 20260928120000 granted the two-argument function: signed-in readers only.
-- Postgres grants EXECUTE to PUBLIC, and this project's default privileges to
-- anon as well.
revoke all on function public.set_push_token(text, boolean, text) from public, anon;
grant execute on function public.set_push_token(text, boolean, text) to authenticated;

-- Teardown (local resets only): drop the three-argument function, create
-- 20260928120000's two-argument one again, and put the check back to
-- (platform = 'android') once no 'ios' row remains.
