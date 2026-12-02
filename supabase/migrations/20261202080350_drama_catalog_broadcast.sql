-- The micro-drama catalogue, part 4 of 4: live catalogue changes for the app
-- (the mobile app's prompt D03; architecture § 8.9, § 9.9, § 9.12). The design
-- of 20260923000002's broadcast_catalog_change(), on a new topic.
--
-- ADDITIVE: one function, ten triggers on this group's own tables, and one
-- policy on realtime.messages. The legacy function, its six triggers on books
-- and chapters, its `catalog` topic and its policy are untouched: the
-- read-and-listen app keeps them until D35.
--
-- THE CONTRACT THE APP SUBSCRIBES TO (D17):
--   topic    drama_catalog: private, so signed-in viewers receive and nobody
--            sends (a new topic, so the old app's handler never sees this
--            shape during the transition)
--   event    catalog_changed
--   payload  {"series_ids": ["<uuid>", ...], "episode_ids": ["<uuid>", ...]}
--            series_ids is never empty in a message. episode_ids is [] when
--            only a series or its tags changed, and null past 100 ids: the
--            app then refetches those series whole. Ids only, never row
--            contents. realtime.send() also adds the message's own "id" to an
--            object payload: a reader ignores the keys it doesn't use.
-- The app treats a message as "these are stale" and refetches through the
-- views. Guests don't join Realtime: they refresh when the app comes back.
--
-- WHAT SENDS: one message per statement, when it found an id, from
--   * series rows, new or old, that are published (old rows catch a series
--     taken down or deleted);
--   * episodes rows, new or old, with a publish_at, in a published series (a
--     draft episode stays silent);
--   * series_tags rows of a published series;
--   * video_assets updates that change what episodes_catalog shows of a
--     video: a row that is ready before or after, whose status,
--     caption_languages, duration_seconds or thumbnail_seconds changed. It
--     names the episodes whose current video it is, that have a publish_at,
--     in a published series. Captions arrive after "ready" (architecture
--     § 6.5 step 5), and D09 repairs a video the vendor no longer has by
--     taking it out of ready, so both directions count.
-- A video made current by an episodes update is announced by that update, so
-- the order of D09's two writes doesn't matter.
--
-- WHAT DOESN'T: a scheduled episode going live writes nothing to the
-- database. D07's job sends that message, on this topic, with this event and
-- this payload (architecture § 10.6).
--
-- WHY STATEMENT-LEVEL: a bulk upload or a bulk update costs one message, not
-- one per row. Transition tables allow one event per trigger, hence ten.
--
-- IT CAN NEVER FAIL A SAVE: the whole body sits in an exception block that
-- downgrades any error to a WARNING. The worst case is a missed signal, which
-- the app's catch-up refresh on every join covers.
--
-- realtime.messages is partitioned by day, and Realtime makes a day's
-- partition only while a client is connected. A send with no partition for
-- today fails inside realtime.send(), which turns it into a warning: the
-- message is lost, harmlessly, since nobody is listening.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

create function public.broadcast_series_change()
returns trigger
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  series_ids uuid[] := '{}';
  episode_ids uuid[] := '{}';
begin
  -- Transition tables exist only for the operations that have them:
  -- `new_rows` on INSERT/UPDATE, `old_rows` on UPDATE/DELETE. PL/pgSQL plans a
  -- statement only when it first runs, so the skipped branches never fail.
  if tg_table_name = 'series' then
    if tg_op <> 'DELETE' then
      select coalesce(array_agg(n.id), '{}') into series_ids
      from new_rows n
      where n.status = 'published';
    end if;
    if tg_op <> 'INSERT' then
      -- Old rows catch published -> draft and deletes of published series.
      select series_ids || coalesce(array_agg(o.id), '{}') into series_ids
      from old_rows o
      where o.status = 'published';
    end if;

  elsif tg_table_name = 'episodes' then
    if tg_op <> 'DELETE' then
      select coalesce(array_agg(n.id), '{}'), coalesce(array_agg(n.series_id), '{}')
        into episode_ids, series_ids
      from new_rows n
      join public.series s on s.id = n.series_id
      where s.status = 'published'
        and n.publish_at is not null;
    end if;
    if tg_op <> 'INSERT' then
      -- Old rows catch an episode unscheduled, moved to a draft or deleted.
      select episode_ids || coalesce(array_agg(o.id), '{}'),
             series_ids || coalesce(array_agg(o.series_id), '{}')
        into episode_ids, series_ids
      from old_rows o
      join public.series s on s.id = o.series_id
      where s.status = 'published'
        and o.publish_at is not null;
    end if;

  elsif tg_table_name = 'series_tags' then
    if tg_op <> 'DELETE' then
      select coalesce(array_agg(n.series_id), '{}') into series_ids
      from new_rows n
      join public.series s on s.id = n.series_id
      where s.status = 'published';
    end if;
    if tg_op <> 'INSERT' then
      select series_ids || coalesce(array_agg(o.series_id), '{}') into series_ids
      from old_rows o
      join public.series s on s.id = o.series_id
      where s.status = 'published';
    end if;

  elsif tg_table_name = 'video_assets' then
    -- Updates only (video_assets_broadcast_update): a video that is ready
    -- before or after, whose shown fields changed, mapped to the episodes it
    -- is the current video of.
    select coalesce(array_agg(e.id), '{}'), coalesce(array_agg(e.series_id), '{}')
      into episode_ids, series_ids
    from new_rows n
    join old_rows o on o.id = n.id
    join public.episodes e on e.video_asset_id = n.id
    join public.series s on s.id = e.series_id
    where (n.status = 'ready' or o.status = 'ready')
      and (n.status is distinct from o.status
        or n.caption_languages is distinct from o.caption_languages
        or n.duration_seconds is distinct from o.duration_seconds
        or n.thumbnail_seconds is distinct from o.thumbnail_seconds)
      and e.publish_at is not null
      and s.status = 'published';
  end if;

  series_ids := array(select distinct unnest(series_ids));
  episode_ids := array(select distinct unnest(episode_ids));

  if cardinality(series_ids) > 0 then
    perform realtime.send(
      jsonb_build_object(
        'series_ids', to_jsonb(series_ids),
        -- Past 100 ids the message stops being small; null means "every
        -- episode of these series", which the app handles as a wider refetch.
        'episode_ids', case when cardinality(episode_ids) > 100 then null else to_jsonb(episode_ids) end
      ),
      'catalog_changed',
      'drama_catalog',
      true
    );
  end if;

  return null;
exception when others then
  raise warning 'broadcast_series_change on %.% skipped: %', tg_table_name, tg_op, sqlerrm;
  return null;
end;
$$;

comment on function public.broadcast_series_change() is
  'Trigger only: after a write that changes what a viewer can see of the '
  'catalogue, sends {series_ids, episode_ids} (ids only; episode_ids [] for a '
  'series or tag change, null past 100) as catalog_changed on the private '
  'Realtime topic drama_catalog. Never fails the write.';

-- Triggers only. Nothing should call it directly, and trigger firing does not
-- check EXECUTE, so no client role needs it. The project's default privileges
-- grant EXECUTE on a new public function to anon and authenticated by name,
-- so both are revoked explicitly.
revoke execute on function public.broadcast_series_change() from public, anon, authenticated;

-- One trigger per table and event: a trigger with transition tables may name
-- only one event.
create trigger series_broadcast_insert
  after insert on public.series
  referencing new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger series_broadcast_update
  after update on public.series
  referencing old table as old_rows new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger series_broadcast_delete
  after delete on public.series
  referencing old table as old_rows
  for each statement execute function public.broadcast_series_change();

create trigger episodes_broadcast_insert
  after insert on public.episodes
  referencing new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger episodes_broadcast_update
  after update on public.episodes
  referencing old table as old_rows new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger episodes_broadcast_delete
  after delete on public.episodes
  referencing old table as old_rows
  for each statement execute function public.broadcast_series_change();

create trigger series_tags_broadcast_insert
  after insert on public.series_tags
  referencing new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger series_tags_broadcast_update
  after update on public.series_tags
  referencing old table as old_rows new table as new_rows
  for each statement execute function public.broadcast_series_change();

create trigger series_tags_broadcast_delete
  after delete on public.series_tags
  referencing old table as old_rows
  for each statement execute function public.broadcast_series_change();

-- Updates only: a video row is created before it is ready and never shown
-- before an episode points at it, and an episodes update announces that.
create trigger video_assets_broadcast_update
  after update on public.video_assets
  referencing old table as old_rows new table as new_rows
  for each statement execute function public.broadcast_series_change();

-- Signed-in viewers may RECEIVE on the private `drama_catalog` topic. There is
-- deliberately no insert policy, so no client can send on it: only the
-- function above, which runs as its owner, and D07's job.
create policy "viewers receive drama catalogue broadcasts"
  on realtime.messages
  for select
  to authenticated
  using (
    (select realtime.topic()) = 'drama_catalog'
    and realtime.messages.extension = 'broadcast'
  );

-- Teardown (local resets only - never against the shared database), before
-- the other three files' teardowns:
-- drop policy if exists "viewers receive drama catalogue broadcasts" on realtime.messages;
-- drop trigger if exists video_assets_broadcast_update on public.video_assets;
-- drop trigger if exists series_tags_broadcast_delete on public.series_tags;
-- drop trigger if exists series_tags_broadcast_update on public.series_tags;
-- drop trigger if exists series_tags_broadcast_insert on public.series_tags;
-- drop trigger if exists episodes_broadcast_delete on public.episodes;
-- drop trigger if exists episodes_broadcast_update on public.episodes;
-- drop trigger if exists episodes_broadcast_insert on public.episodes;
-- drop trigger if exists series_broadcast_delete on public.series;
-- drop trigger if exists series_broadcast_update on public.series;
-- drop trigger if exists series_broadcast_insert on public.series;
-- drop function if exists public.broadcast_series_change();
