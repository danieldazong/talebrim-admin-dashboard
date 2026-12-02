-- The micro-drama comments: "1 day" in the activity log (the mobile app's prompt
-- D08, found after its push; the owner's yes, 2026-12-02).
--
-- WHAT: admin_resolve_report() again, 20261202194354's definition with one
-- wording fixed: a one-day suspension is logged "for 1 day", not "for 1 days".
--
-- ADDITIVE IN EFFECT: the same signature, rules, answers, grants and comment.
-- Nothing else changes, and no activity_log row is touched (none carries the old
-- wording, and the log is append-only).

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

create or replace function public.admin_resolve_report(
  p_report_id uuid,
  p_action text,
  p_suspend_days integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin text := auth.jwt() ->> 'sub';
  v_comment_id uuid;
  v_status text;
  v_comment public.comments;
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_resolve_report() is for admins';
  end if;

  if coalesce(p_action, '') not in ('keep', 'remove', 'remove_and_suspend') then
    raise exception using
      errcode = '22023',
      message = 'p_action is keep, remove or remove_and_suspend';
  end if;
  if p_action = 'remove_and_suspend' and coalesce(p_suspend_days, 0) not between 1 and 365 then
    raise exception using errcode = '22023', message = 'p_suspend_days is 1 to 365';
  end if;

  select r.comment_id
    into v_comment_id
  from public.comment_reports r
  where r.id = p_report_id;

  perform public.lock_comment(v_comment_id);

  -- Read under the lock: a second decision finds the first.
  select r.status
    into v_status
  from public.comment_reports r
  where r.id = p_report_id;

  if v_status is null then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if v_status <> 'open' then
    return jsonb_build_object('status', 'already_resolved');
  end if;

  update public.comments c
  set status = case p_action when 'keep' then 'visible' else 'removed' end
  where c.id = v_comment_id
  returning c.* into v_comment;

  update public.comment_reports r
  set status = case p_action when 'keep' then 'kept' else 'removed' end,
      handled_by = v_admin,
      handled_at = now()
  where r.comment_id = v_comment_id
    and r.status = 'open';

  if p_action = 'remove_and_suspend' then
    -- greatest() skips a null: no suspension before.
    update public.commenters n
    set suspended_until = greatest(n.suspended_until, now() + make_interval(days => p_suspend_days))
    where n.user_id = v_comment.user_id;
  end if;

  insert into public.activity_log (actor_id, message, series_id, episode_id)
  select
    v_admin,
    format(
      '%s, episode %s — comment %s',
      s.title,
      e.number,
      case p_action
        when 'keep' then 'kept'
        when 'remove' then 'removed'
        else format(
          'removed, its author suspended from commenting for %s %s',
          p_suspend_days,
          case p_suspend_days when 1 then 'day' else 'days' end
        )
      end
    ),
    s.id,
    e.id
  from public.episodes e
    join public.series s on s.id = e.series_id
  where e.id = v_comment.episode_id;

  return jsonb_build_object('status', 'resolved');
end;
$$;

comment on function public.admin_resolve_report(uuid, text, integer) is
  'Admins only (42501 otherwise): keep, remove, or remove_and_suspend (1 to 365 '
  'days), settling every open report of the comment: resolved, already_resolved '
  'or unavailable. Writes one activity_log row, with no viewer''s id and no text.';

revoke all on function public.admin_resolve_report(uuid, text, integer)
  from public, anon, authenticated;
grant execute on function public.admin_resolve_report(uuid, text, integer) to authenticated;

-- Teardown (local resets only - never against the shared database):
--   admin_resolve_report() from 20261202194354 again, as create or replace.
