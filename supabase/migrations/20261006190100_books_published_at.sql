-- books.published_at: when a story first went live. The mobile app dates "new
-- story" by it (Decisions — 2026-10-06, "The bell announces new stories" and
-- "A story is new from when it went live", in the mobile app's AGENTS.md).
--
-- WHY: books holds created_at and updated_at only. A story is created as a
-- draft, filled with chapters, and published minutes or days later, so
-- created_at is when the owner started it, not when readers could see it, and
-- updated_at moves with every edit. A story created before another reader's
-- last look at Updates could read as already seen the day it went live.
--
-- A SANCTIONED CHANGE TO A DASHBOARD-OWNED TABLE, approved by the owner on
-- 2026-10-06, after the broadcast triggers (20260923000002) and the audio and
-- text policies. ADDITIVE and small:
--   * one nullable column on books;
--   * one BEFORE trigger that fills it, and nothing else;
--   * books_catalog, the reader's view, gains one column at its end.
-- No existing row is written, no existing column or policy changes.
--
-- THE COLUMN IS NULL FOR EVERY STORY PUBLISHED BEFORE THIS MIGRATION, ON
-- PURPOSE. Backfilling would be an UPDATE of every published book: it would
-- bump updated_at (and so reorder the app's "New Audio Releases", which sorts
-- by it) and broadcast a catalog change. Instead books_catalog reads a null as
-- created_at, which is what the app used until now, so nothing about the
-- stories already live moves.
--
-- WHEN THE TRIGGER SETS IT: when a row is inserted as published, or updated
-- from anything else to published, and it has no value yet. So it is the first
-- time the story went live:
--   * publishing a draft sets it;
--   * saving an already published story (status unchanged), which the
--     dashboard's editor does on every save, does not;
--   * unpublishing and publishing again keeps the first value, so a story
--     taken down for a fix is not announced as new twice;
--   * a value written explicitly is kept.

-- Best effort: give up on the table lock after 5 seconds rather than queue
-- every reader's query behind a long one (a local setting, gone at the end of
-- this migration's transaction).
select set_config('lock_timeout', '5s', true);

alter table public.books add column published_at timestamptz;

comment on column public.books.published_at is
  'When the story first went live, set by books_set_published_at when its '
  'status becomes published. Null for a story published before this column '
  'existed: books_catalog reads that as created_at.';

create function public.set_published_at()
returns trigger
language plpgsql
-- Empty search_path so the function cannot be steered to an object planted
-- earlier on the path.
set search_path = ''
as $$
begin
  if new.status = 'published'
    and new.published_at is null
    and (tg_op = 'INSERT' or old.status is distinct from 'published') then
    new.published_at := now();
  end if;
  return new;
end;
$$;

-- Triggers only. Nothing should call this directly, and trigger firing does
-- not check EXECUTE, so no client role needs it.
revoke execute on function public.set_published_at() from public, anon, authenticated;

create trigger books_set_published_at
  before insert or update on public.books
  for each row
  execute function public.set_published_at();

-- books_catalog, with published_at appended: the only way `create or replace
-- view` may add a column. Everything else is the live definition as of
-- 2026-10-06, unchanged. The options are RESTATED: a `create or replace view`
-- replaces them, and without security_invoker = off the view would run with
-- the caller's RLS again, which hides a locked chapter from every count
-- (20261002130000). Its grants (select for authenticated only) are kept.
create or replace view public.books_catalog
  with (security_invoker = off, security_barrier = on)
as
select
  b.id,
  b.title,
  b.author,
  b.short_description,
  b.synopsis,
  b.genres,
  b.maturity,
  b.cover_path,
  b.cover_width,
  b.cover_height,
  b.default_chapter_access,
  b.created_at,
  b.updated_at,
  coalesce(c.chapter_count, 0::bigint) as chapter_count,
  coalesce(c.audio_count, 0::bigint) as audio_count,
  coalesce(c.free_chapter_count, 0::bigint) as free_chapter_count,
  c.total_duration_seconds,
  coalesce(b.published_at, b.created_at) as published_at
from public.books b
  left join (
    select
      chapters.book_id,
      count(*) as chapter_count,
      count(*) filter (where chapters.audio_path is not null) as audio_count,
      count(*) filter (where chapters.access = 'free'::public.chapter_access) as free_chapter_count,
      sum(chapters.audio_duration_seconds) as total_duration_seconds
    from public.chapters
    group by chapters.book_id
  ) c on c.book_id = b.id
where b.status = 'published'::public.book_status;

-- The comment of 20261002130000, with one sentence added for the new column.
comment on view public.books_catalog is
  'Published books with computed chapter/audio/free counts, for the mobile '
  'reader. Excludes drafts by construction. Runs as its owner since '
  '20261002130000 (security_invoker off, security_barrier on), so its counts '
  'include the chapters a reader may not open; SELECT for authenticated '
  'only. published_at is when the story went live: books.published_at, or '
  'created_at for a story published before that column existed. The admin '
  'dashboard does NOT use this view - it needs drafts and uses books '
  'directly.';

-- Teardown (local resets only): recreate books_catalog without its last
-- column (drop view, then the 20261002130000 definition and its options and
-- grants), drop trigger books_set_published_at, drop function
-- public.set_published_at(), alter table public.books drop column
-- published_at.
