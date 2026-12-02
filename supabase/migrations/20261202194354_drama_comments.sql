-- The micro-drama comments, and account deletion for every viewer table (the
-- mobile app's prompt D08; architecture § 9.7, § 9.8, § 9.10, § 10.7, § 12.6,
-- § 14.2, in the app repository's docs/MICRO-DRAMA-ARCHITECTURE.md).
--
-- WHAT: six new tables (episode_comment_counts, comments, comment_likes,
-- comment_reports, viewer_blocks, commenters) with their count triggers; the
-- viewers' eleven comment functions and the admins' five; five app_config
-- columns; comments_enabled in reader_config(); comment_count in
-- episodes_catalog; and delete_viewer_rows(), which delete-account calls.
--
-- WHY: every episode has a comments sheet (the app's D23), so both stores'
-- rules on user-generated content apply from the first comment: a filter
-- before anything is stored, Report and Block on every comment, and a
-- moderation queue (D14). And the app may write rows for real accounts only
-- once deleting an account removes them all.
--
-- ADDITIVE, WITH THREE CHANGES TO D03'S AND D04'S OBJECTS: app_config gains
-- five columns, each with a default; reader_config() gains one key (the same
-- signature, so no caller breaks); episodes_catalog gains one column at its
-- end. Nothing else that exists is altered, and no legacy object is touched.
--
-- COMMENTS START OFF (the owner, 2026-12-02): app_config.comments_enabled is
-- false, and the word list is empty. Its words are data the owner types in the
-- dashboard (D14), never in a migration: this repository is public.
--
-- NO CLIENT ROLE HOLDS ANY RIGHT ON THE SIX TABLES. Everything goes through
-- the functions: security definer, an empty search_path, the caller always
-- auth.jwt() ->> 'sub'. No viewer function returns a viewer's id: a block names
-- a comment, and the server finds its author. The admin functions do return an
-- author's Clerk id, so a moderator can open their other comments.
--
-- ANSWERS are data, a jsonb object with a "status" word, as D05's; the lists
-- return rows; an exception is only for a call that can't be valid (22023) or a
-- caller who may not (42501). Without a caller a viewer function answers
-- {"status": "unavailable"}, or no rows; a guest reads the two lists.
--
-- LOCKS. Row locks are FOR NO KEY UPDATE, never FOR UPDATE: a like, a report or
-- a reply already holds KEY SHARE on its comment through its foreign key, and
-- FOR UPDATE waits for that, so two at once would deadlock. They are taken in
-- one order: a parent before its reply, and both before the episode's count
-- row. A viewer's own comments also have an advisory lock ('commenter:'), apart
-- from the money one ('viewer:'): a comment never waits on a coin.
-- delete_viewer_rows() takes both.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- app_config: the comment settings
-- ---------------------------------------------------------------------------

-- The owner's switch and § 12.6's suggested numbers; admins change them in
-- D14's Comments card. Adding a column with a constant default rewrites no row.
alter table public.app_config
  add column comments_enabled boolean not null default false,
  add column comment_auto_hide_reports integer not null default 3,
  add column comment_limit_per_minute integer not null default 5,
  add column comment_limit_per_day integer not null default 60,
  add column comment_blocked_words text[] not null default '{}',
  add constraint app_config_comment_auto_hide_reports_positive
    check (comment_auto_hide_reports > 0),
  add constraint app_config_comment_limit_per_minute_positive
    check (comment_limit_per_minute > 0),
  add constraint app_config_comment_limit_per_day_positive
    check (comment_limit_per_day > 0),
  add constraint app_config_comment_blocked_words_no_blank check (
    array_position(comment_blocked_words, null) is null
    and '' <> all (comment_blocked_words)
  );

comment on column public.app_config.comments_enabled is
  'The comments switch, off until the owner turns it on. Off, the app shows no '
  'Comments control and the comment functions refuse. In reader_config().';
comment on column public.app_config.comment_auto_hide_reports is
  'A comment hides itself when this many viewers'' open reports name it.';
comment on column public.app_config.comment_limit_per_minute is
  'Comments one account may post in any minute.';
comment on column public.app_config.comment_limit_per_day is
  'Comments one account may post in any 24 hours.';
comment on column public.app_config.comment_blocked_words is
  'The filter''s words and phrases, the owner''s (D14). Matched whole, in any '
  'case. Admins only: never in reader_config(), a log or a migration.';

-- ---------------------------------------------------------------------------
-- reader_config() gains comments_enabled
-- ---------------------------------------------------------------------------

-- D03's body with one key more, as its comment foresaw; the same signature, so
-- the generated type stays Json. Never the words or the limits.
create or replace function public.reader_config()
returns jsonb
language sql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select jsonb_build_object(
    'poster_cdn_domain', c.poster_cdn_domain,
    'default_coins_per_episode', c.default_coins_per_episode,
    'min_supported_app_version', c.min_supported_app_version,
    'social_proof', c.social_proof,
    'comments_enabled', c.comments_enabled
  )
  from public.app_config c
  where c.id = 1;
$$;

comment on function public.reader_config() is
  'The app-facing keys of app_config, as one JSON object: poster_cdn_domain, '
  'default_coins_per_episode, min_supported_app_version, social_proof, '
  'comments_enabled. Runs with definer rights so viewers and guests can call '
  'it; app_config itself stays admin-only. Null when the row is missing - '
  'callers must treat that as an error, not invent defaults. Later migrations '
  'replace the body to add keys, keeping this signature. Never the comment '
  'word list or the limits.';

revoke all on function public.reader_config() from public;
grant execute on function public.reader_config() to anon, authenticated;

-- ---------------------------------------------------------------------------
-- episode_comment_counts
-- ---------------------------------------------------------------------------

-- How many comments each episode shows. Written only by count_comment(), below;
-- viewers read it only through episodes_catalog.comment_count. It never touches
-- episodes, so a comment never looks like a catalogue change.
-- Made BEFORE comments, as D04's counts before its likes: when an episode is
-- deleted, this row goes first, and the count trigger must not bring it back.
create table public.episode_comment_counts (
  episode_id uuid primary key references public.episodes (id) on delete cascade,
  visible_count integer not null default 0,

  constraint episode_comment_counts_visible_count_non_negative check (visible_count >= 0)
);

comment on table public.episode_comment_counts is
  'Each commented episode''s visible comments, kept by the comments_count '
  'trigger. Server only; viewers read episodes_catalog.comment_count.';

-- ---------------------------------------------------------------------------
-- comments
-- ---------------------------------------------------------------------------

-- One comment under an episode, or a reply to one (one level deep: post_comment()
-- refuses a reply to a reply). A hidden comment waits for a moderator; a removed
-- one was decided. Neither reaches any viewer, its author included.
create table public.comments (
  id uuid primary key default gen_random_uuid(),
  episode_id uuid not null,
  -- Copied for moderation, and checked against episode_id by the pair key.
  series_id uuid not null references public.series (id) on delete cascade,
  -- The author's Clerk id: never leaves through a viewer function.
  user_id text not null,
  -- Empty for a top-level comment. A reply goes with its parent.
  parent_id uuid references public.comments (id) on delete cascade,
  -- As the viewer typed it, trimmed. Plain text.
  body text not null,
  status text not null default 'visible',
  -- Kept by triggers, never by a function.
  like_count integer not null default 0,
  reply_count integer not null default 0,
  report_count integer not null default 0,
  -- clock_timestamp(), not now(), as D05's ledger: rows of one transaction keep
  -- their order.
  created_at timestamptz not null default clock_timestamp(),

  -- The pair must be a real episode of that series (the house rule since D04);
  -- an episode moved to another series takes its comments along.
  constraint comments_episode_id_series_id_fkey
    foreign key (episode_id, series_id)
    references public.episodes (id, series_id)
    on delete cascade
    on update cascade,
  constraint comments_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$'),
  constraint comments_body_length check (char_length(body) between 1 and 500),
  constraint comments_status_check check (status in ('visible', 'hidden', 'removed')),
  constraint comments_counts_non_negative check (
    like_count >= 0 and reply_count >= 0 and report_count >= 0
  )
);

comment on table public.comments is
  'Comments under episodes, replies one level deep. Written and read only '
  'through the comment functions; no client role holds any right on it. '
  'status: visible, hidden (by reports, until a moderator decides) or removed.';

-- comments_feed(), Newest and Top. Each ends with id, so a cursor never skips
-- or repeats a tie.
create index comments_feed_newest_idx
  on public.comments (episode_id, created_at desc, id desc)
  where parent_id is null and status = 'visible';
create index comments_feed_top_idx
  on public.comments (episode_id, like_count desc, created_at desc, id desc)
  where parent_id is null and status = 'visible';
-- comment_replies(), the reply count, and the cascade from a parent.
create index comments_parent_id_created_at_idx
  on public.comments (parent_id, created_at, id);
-- The limits, the repeats, the admin's list and account deletion.
create index comments_user_id_created_at_idx
  on public.comments (user_id, created_at desc, id desc);
-- The cascades look rows up by these.
create index comments_episode_id_series_id_idx
  on public.comments (episode_id, series_id);
create index comments_series_id_idx
  on public.comments (series_id);

-- ---------------------------------------------------------------------------
-- comment_likes
-- ---------------------------------------------------------------------------

create table public.comment_likes (
  user_id text not null,
  comment_id uuid not null references public.comments (id) on delete cascade,
  created_at timestamptz not null default now(),

  primary key (user_id, comment_id),
  constraint comment_likes_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$')
);

comment on table public.comment_likes is
  'One like for each viewer on each comment (set_comment_like()). Server only.';

-- The like count, and the cascade from a comment.
create index comment_likes_comment_id_idx on public.comment_likes (comment_id);

-- ---------------------------------------------------------------------------
-- comment_reports
-- ---------------------------------------------------------------------------

-- One report for each viewer on each comment, settled together by one decision.
create table public.comment_reports (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null references public.comments (id) on delete cascade,
  reporter_id text not null,
  reason text not null,
  status text not null default 'open',
  -- The admin who decided, and when.
  handled_by text,
  handled_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),

  constraint comment_reports_comment_id_reporter_id_key unique (comment_id, reporter_id),
  constraint comment_reports_reporter_id_format check (reporter_id ~ '^user_[A-Za-z0-9]+$'),
  constraint comment_reports_handled_by_format
    check (handled_by is null or handled_by ~ '^user_[A-Za-z0-9]+$'),
  constraint comment_reports_reason_check
    check (reason in ('spam', 'harassment', 'sexual', 'spoiler', 'other')),
  constraint comment_reports_status_check check (status in ('open', 'removed', 'kept'))
);

comment on table public.comment_reports is
  'Viewers'' reports of comments: one each (report_comment()), open until a '
  'moderator keeps or removes the comment. Server only.';

-- The moderation queue, oldest first.
create index comment_reports_status_created_at_idx
  on public.comment_reports (status, created_at);
-- The lists drop what the caller reported; account deletion.
create index comment_reports_reporter_id_idx on public.comment_reports (reporter_id);

-- ---------------------------------------------------------------------------
-- viewer_blocks
-- ---------------------------------------------------------------------------

create table public.viewer_blocks (
  -- What unblock_viewer() names, so the app never holds the other viewer's id.
  id uuid primary key default gen_random_uuid(),
  blocker_id text not null,
  blocked_id text not null,
  created_at timestamptz not null default clock_timestamp(),

  constraint viewer_blocks_blocker_id_blocked_id_key unique (blocker_id, blocked_id),
  constraint viewer_blocks_blocker_id_format check (blocker_id ~ '^user_[A-Za-z0-9]+$'),
  constraint viewer_blocks_blocked_id_format check (blocked_id ~ '^user_[A-Za-z0-9]+$'),
  constraint viewer_blocks_not_oneself check (blocker_id <> blocked_id)
);

comment on table public.viewer_blocks is
  'Who blocked whom: the blocked viewer''s comments never reach the blocker, on '
  'any episode. Server only.';

create index viewer_blocks_blocked_id_idx on public.viewer_blocks (blocked_id);

-- ---------------------------------------------------------------------------
-- commenters
-- ---------------------------------------------------------------------------

-- Apart from viewer_profiles, which viewers write themselves: a viewer must not
-- be able to lift their own suspension, or set a name that skipped the filter.
create table public.commenters (
  user_id text primary key,
  display_name text not null,
  -- No comments until then. Only the admin functions write it.
  suspended_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint commenters_user_id_format check (user_id ~ '^user_[A-Za-z0-9]+$'),
  constraint commenters_display_name_length check (char_length(display_name) between 2 and 24)
);

comment on table public.commenters is
  'The name shown with each viewer''s comments (set_display_name()), and any '
  'suspension from commenting (the admin functions). Server only.';

create trigger commenters_set_updated_at
  before update on public.commenters
  for each row
  execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- The count triggers
-- ---------------------------------------------------------------------------

-- They RECOUNT, never add, so cascades, moderation and deletions can't make a
-- count drift. Each LOCKS the row that holds the count, then counts IN A LATER
-- STATEMENT: in Read Committed one statement that waits for a row still reads
-- the other rows as they stood when it began, so two comments posted at once
-- would count as one.

-- A comment inserted, deleted, or changing status: its parent's reply_count,
-- then its episode's visible_count (a visible comment whose parent, if any, is
-- visible: a reply nobody can reach doesn't count). Only an insert may make the
-- count row: an episode being deleted takes its row first, and bringing it back
-- would fail the delete (D04).
create function public.count_comment()
returns trigger
language plpgsql
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_comment public.comments;
begin
  if tg_op = 'DELETE' then
    v_comment := old;
  else
    v_comment := new;
  end if;

  if v_comment.parent_id is not null then
    perform 1
    from public.comments p
    where p.id = v_comment.parent_id
    for no key update;

    update public.comments p
    set reply_count = (
      select count(*)
      from public.comments r
      where r.parent_id = p.id
        and r.status = 'visible'
    )
    where p.id = v_comment.parent_id;
  end if;

  if tg_op = 'INSERT' then
    insert into public.episode_comment_counts (episode_id)
    values (v_comment.episode_id)
    on conflict (episode_id) do nothing;
  end if;

  perform 1
  from public.episode_comment_counts n
  where n.episode_id = v_comment.episode_id
  for no key update;

  update public.episode_comment_counts n
  set visible_count = (
    select count(*)
    from public.comments c
      left join public.comments p on p.id = c.parent_id
    where c.episode_id = n.episode_id
      and c.status = 'visible'
      and (c.parent_id is null or p.status = 'visible')
  )
  where n.episode_id = v_comment.episode_id;

  return null;
end;
$$;

comment on function public.count_comment() is
  'Trigger only (comments_count): recounts the parent''s reply_count and the '
  'episode''s visible_count, each under its row''s lock. Only an insert makes a '
  'count row.';

create function public.count_comment_likes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_comment_id uuid;
begin
  if tg_op = 'DELETE' then
    v_comment_id := old.comment_id;
  else
    v_comment_id := new.comment_id;
  end if;

  perform 1
  from public.comments c
  where c.id = v_comment_id
  for no key update;

  update public.comments c
  set like_count = (
    select count(*)
    from public.comment_likes l
    where l.comment_id = c.id
  )
  where c.id = v_comment_id;

  return null;
end;
$$;

comment on function public.count_comment_likes() is
  'Trigger only (comment_likes_count): recounts the comment''s like_count under '
  'its row''s lock.';

create function public.count_comment_reports()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_comment_id uuid;
begin
  if tg_op = 'DELETE' then
    v_comment_id := old.comment_id;
  else
    v_comment_id := new.comment_id;
  end if;

  perform 1
  from public.comments c
  where c.id = v_comment_id
  for no key update;

  update public.comments c
  set report_count = (
    select count(*)
    from public.comment_reports r
    where r.comment_id = c.id
  )
  where c.id = v_comment_id;

  return null;
end;
$$;

comment on function public.count_comment_reports() is
  'Trigger only (comment_reports_count): recounts the comment''s report_count, '
  'all its reports, under its row''s lock.';

-- Triggers only: trigger firing does not check EXECUTE, so nobody needs it.
revoke all on function
  public.count_comment(),
  public.count_comment_likes(),
  public.count_comment_reports()
from public, anon, authenticated, service_role;

-- "update of status": the triggers' own count updates never fire it again.
create trigger comments_count
  after insert or delete or update of status on public.comments
  for each row
  execute function public.count_comment();

comment on trigger comments_count on public.comments is
  'Keeps reply_count and episode_comment_counts (count_comment()).';

create trigger comment_likes_count
  after insert or delete on public.comment_likes
  for each row
  execute function public.count_comment_likes();

comment on trigger comment_likes_count on public.comment_likes is
  'Keeps comments.like_count (count_comment_likes()).';

create trigger comment_reports_count
  after insert or delete on public.comment_reports
  for each row
  execute function public.count_comment_reports();

comment on trigger comment_reports_count on public.comment_reports is
  'Keeps comments.report_count (count_comment_reports()).';

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

alter table public.episode_comment_counts enable row level security;
alter table public.comments enable row level security;
alter table public.comment_likes enable row level security;
alter table public.comment_reports enable row level security;
alter table public.viewer_blocks enable row level security;
alter table public.commenters enable row level security;

-- This project's default privileges hand every new public table ALL rights for
-- anon and authenticated, TRUNCATE included, which RLS does not govern. They
-- get none, and there is no policy: everything goes through the functions.
-- service_role keeps the default ALL and bypasses RLS. Supabase's advisor notes
-- "RLS enabled, no policy": expected.
revoke all on table
  public.episode_comment_counts,
  public.comments,
  public.comment_likes,
  public.comment_reports,
  public.viewer_blocks,
  public.commenters
from anon, authenticated;

-- ---------------------------------------------------------------------------
-- The internal pieces (executable by nobody: the functions below run as their
-- owner)
-- ---------------------------------------------------------------------------

-- A text as the filter reads it: without the zero-width characters that could
-- split a word, its runs of spaces as one, its ends trimmed. What is stored
-- keeps U+200C and U+200D in a comment (they hold emoji and some scripts
-- together); the check never sees them.
create function public.comment_checked_text(p_text text)
returns text
language sql
immutable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
  select regexp_replace(
    regexp_replace(
      regexp_replace(coalesce(p_text, ''), '[\u200B-\u200D\u2060\uFEFF]', '', 'g'),
      '\s+', ' ', 'g'
    ),
    '^\s+|\s+$', '', 'g'
  );
$$;

comment on function public.comment_checked_text(text) is
  'Internal: a text as the comment filter reads it: no zero-width characters, '
  'runs of spaces as one, trimmed.';

-- The filter (§ 12.6), for a comment or a name. True refuses:
--   nothing left to read;
--   a blocked word or phrase, whole, in any case. Each entry is escaped, so the
--     list can never inject a pattern. Bounded by the text's ends or a character
--     that isn't a letter or digit, never by \m and \M, which miss an entry that
--     ends in a symbol;
--   a link: http://, https://, www. and something after it ("Awww. He knew" is
--     no link), or a dotted name ending in one of the domains below. Domains
--     that are English words (no, so, it, me, in, is, to) are left out: "wait.no"
--     is a missing space; t.me and wa.me are named;
--   a name only: an @, or posing as Talebrim or its staff (the owner,
--     2026-12-02). talebrim is looked for among the letters and digits alone, so
--     spaces and dots don't hide it;
--   a comment only: a repeat of one of the author's in the last hour.
create function public.comment_text_refused(p_text text, p_is_name boolean, p_user_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  with t as (
    select public.comment_checked_text(p_text) as checked
  )
  select
    t.checked = ''
    or exists (
      select 1
      from public.app_config c
        cross join lateral unnest(c.comment_blocked_words) as w(word)
        cross join lateral (select public.comment_checked_text(w.word) as entry) e
      where c.id = 1
        and e.entry <> ''
        and t.checked ~* (
          '(^|[^[:alnum:]])'
          || regexp_replace(e.entry, '([^[:alnum:][:space:]])', '\\\1', 'g')
          || '([^[:alnum:]]|$)'
        )
    )
    or t.checked ~* 'https?://'
    or t.checked ~* '(^|[^[:alnum:]])www\.[[:alnum:]]'
    or t.checked ~* '[[:alnum:]]\.(com|net|org|info|biz|co|io|xyz|dev|tv|gg|ly|cc|tk|ru|cn|uk|ng)([^[:alnum:]]|$)'
    or t.checked ~* '(^|[^[:alnum:]])(t|wa)\.me([^[:alnum:]]|$)'
    or case
      when p_is_name then
        t.checked like '%@%'
        or lower(regexp_replace(t.checked, '[^[:alnum:]]', '', 'g')) like '%talebrim%'
        or t.checked ~* '(^|[^[:alnum:]])(admin|moderator|official|staff|support)([^[:alnum:]]|$)'
      else
        exists (
          select 1
          from public.comments c
          where c.user_id = p_user_id
            and c.created_at > clock_timestamp() - interval '1 hour'
            and lower(public.comment_checked_text(c.body)) = lower(t.checked)
        )
    end
  from t;
$$;

comment on function public.comment_text_refused(text, boolean, text) is
  'Internal: the comment filter. True when a comment (or, with p_is_name, a '
  'name) must be refused: blank, a blocked word, a link, a name that poses as '
  'Talebrim or its staff or holds an @, or a comment repeated within an hour.';

-- May this viewer act on this comment? It is visible, so is its parent if it is
-- a reply, and the lock rule opens its episode to them (a null id is a guest).
-- The viewer's own reports and blocks are left out on purpose, so a repeat can
-- still be answered; the lists apply those themselves.
create function public.comment_open_to(p_comment_id uuid, p_user_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.comments c
      left join public.comments p on p.id = c.parent_id
    where c.id = p_comment_id
      and c.status = 'visible'
      and (c.parent_id is null or p.status = 'visible')
      and public.episode_watch_state(c.episode_id, p_user_id) in ('free', 'unlocked', 'member')
  );
$$;

comment on function public.comment_open_to(uuid, text) is
  'Internal: whether a viewer (or a guest, with a null id) may act on a comment: '
  'visible, under a visible parent if a reply, on an episode open to them.';

-- Locks a comment, its parent first (the file's lock order).
create function public.lock_comment(p_comment_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform 1
  from public.comments p
  where p.id = (
    select c.parent_id
    from public.comments c
    where c.id = p_comment_id
  )
  for no key update;

  perform 1
  from public.comments c
  where c.id = p_comment_id
  for no key update;
end;
$$;

comment on function public.lock_comment(uuid) is
  'Internal: locks a comment for the transaction, its parent first.';

-- The first letters of a name's first two words, upper-case.
create function public.comment_initials(p_name text)
returns text
language sql
immutable
security definer
set search_path = ''
as $$
  select upper(string_agg(left(x.word, 1), '' order by x.ord))
  from regexp_split_to_table(btrim(p_name), '\s+') with ordinality as x(word, ord)
  where x.ord <= 2;
$$;

comment on function public.comment_initials(text) is
  'Internal: the initials shown beside a comment: the first letters of the '
  'name''s first two words, upper-case.';

-- A page's cursor: the row's likes, time and id, as text. One form for every
-- list; each reads the parts it orders by.
create function public.comment_cursor(p_like_count integer, p_created_at timestamptz, p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select p_like_count
    || '|' || to_char(p_created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    || '|' || p_id;
$$;

comment on function public.comment_cursor(integer, timestamptz, uuid) is
  'Internal: a comment list''s cursor: likes, time and id.';

-- And back. 22023 for anything comment_cursor() didn't write; nulls for null.
create function public.comment_cursor_parts(
  p_cursor text,
  out after_likes integer,
  out after_at timestamptz,
  out after_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_cursor is null then
    return;
  end if;
  begin
    if p_cursor !~ '^\d{1,9}\|\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z\|[0-9a-f-]{36}$' then
      raise exception 'malformed';
    end if;
    after_likes := split_part(p_cursor, '|', 1)::integer;
    after_at := split_part(p_cursor, '|', 2)::timestamptz;
    after_id := split_part(p_cursor, '|', 3)::uuid;
  exception when others then
    raise exception using errcode = '22023', message = 'p_cursor is not a cursor';
  end;
end;
$$;

comment on function public.comment_cursor_parts(text) is
  'Internal: reads a cursor back. 22023 when it isn''t one.';

-- The rows a viewer sees, for these comments, in this order. The one place their
-- columns are written: never a viewer's id.
create function public.comment_rows(p_ids uuid[], p_user_id text)
returns table (
  id uuid,
  display_name text,
  initials text,
  body text,
  like_count integer,
  reply_count integer,
  created_at timestamptz,
  liked_by_me boolean,
  is_mine boolean,
  cursor text
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    c.id,
    n.display_name,
    public.comment_initials(n.display_name),
    c.body,
    c.like_count,
    c.reply_count,
    c.created_at,
    exists (
      select 1
      from public.comment_likes l
      where l.user_id = p_user_id
        and l.comment_id = c.id
    ),
    coalesce(c.user_id = p_user_id, false),
    public.comment_cursor(c.like_count, c.created_at, c.id)
  from unnest(p_ids) with ordinality as i(id, ord)
    join public.comments c on c.id = i.id
    join public.commenters n on n.user_id = c.user_id
  order by i.ord;
$$;

comment on function public.comment_rows(uuid[], text) is
  'Internal: comments as a viewer (or a guest, with a null id) sees them, in the '
  'order of p_ids. Never a viewer''s id.';

revoke all on function
  public.comment_checked_text(text),
  public.comment_text_refused(text, boolean, text),
  public.comment_open_to(uuid, text),
  public.lock_comment(uuid),
  public.comment_initials(text),
  public.comment_cursor(integer, timestamptz, uuid),
  public.comment_cursor_parts(text),
  public.comment_rows(uuid[], text)
from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- comments_feed() and comment_replies(): reading, guests included
-- ---------------------------------------------------------------------------

-- An episode's visible top-level comments, without the authors the caller
-- blocked and the comments the caller reported. p_sort: top (most likes, then
-- newest) or newest. p_limit is clamped to 1-50 (null means 20); p_cursor is the
-- last row's cursor. No rows when comments are off or the episode isn't open to
-- the caller. In top, a comment whose likes change between pages can come twice.
create function public.comments_feed(
  p_episode_id uuid,
  p_sort text default 'top',
  p_cursor text default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  display_name text,
  initials text,
  body text,
  like_count integer,
  reply_count integer,
  created_at timestamptz,
  liked_by_me boolean,
  is_mine boolean,
  cursor text
)
language plpgsql
stable
security definer
-- Empty search_path so a definer-rights function cannot be steered to an
-- object planted earlier on the path. Every name below is schema-qualified.
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_after record;
  v_ids uuid[];
begin
  if coalesce(p_sort, 'top') not in ('top', 'newest') then
    raise exception using errcode = '22023', message = 'p_sort is top or newest';
  end if;

  select * into v_after from public.comment_cursor_parts(p_cursor);

  if not coalesce((select a.comments_enabled from public.app_config a where a.id = 1), false)
    or public.episode_watch_state(p_episode_id, v_caller) not in ('free', 'unlocked', 'member') then
    return;
  end if;

  -- Every column below is qualified: the output columns are variables here.
  if coalesce(p_sort, 'top') = 'top' then
    v_ids := array(
      select c.id
      from public.comments c
      where c.episode_id = p_episode_id
        and c.parent_id is null
        and c.status = 'visible'
        and (
          p_cursor is null
          or (c.like_count, c.created_at, c.id)
            < (v_after.after_likes, v_after.after_at, v_after.after_id)
        )
        and not exists (
          select 1
          from public.viewer_blocks b
          where b.blocker_id = v_caller
            and b.blocked_id = c.user_id
        )
        and not exists (
          select 1
          from public.comment_reports r
          where r.comment_id = c.id
            and r.reporter_id = v_caller
        )
      order by c.like_count desc, c.created_at desc, c.id desc
      limit v_limit
    );
  else
    v_ids := array(
      select c.id
      from public.comments c
      where c.episode_id = p_episode_id
        and c.parent_id is null
        and c.status = 'visible'
        and (
          p_cursor is null
          or (c.created_at, c.id) < (v_after.after_at, v_after.after_id)
        )
        and not exists (
          select 1
          from public.viewer_blocks b
          where b.blocker_id = v_caller
            and b.blocked_id = c.user_id
        )
        and not exists (
          select 1
          from public.comment_reports r
          where r.comment_id = c.id
            and r.reporter_id = v_caller
        )
      order by c.created_at desc, c.id desc
      limit v_limit
    );
  end if;

  return query
  select r.*
  from public.comment_rows(v_ids, v_caller) r;
end;
$$;

comment on function public.comments_feed(uuid, text, text, integer) is
  'An episode''s visible top-level comments for the caller or a guest, 20 at a '
  'time (1-50), by top (likes, then newest) or newest, without authors the '
  'caller blocked and comments they reported. Rows hold no viewer''s id; each '
  'row''s cursor continues the list. No rows when comments are off or the '
  'episode isn''t open to the caller. 22023 for an unknown sort or cursor.';

revoke all on function public.comments_feed(uuid, text, text, integer)
  from public, anon, authenticated;
grant execute on function public.comments_feed(uuid, text, text, integer)
  to anon, authenticated;

-- The visible replies of a top-level comment, oldest first, by the same rules;
-- the comment itself must pass them.
create function public.comment_replies(
  p_comment_id uuid,
  p_cursor text default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  display_name text,
  initials text,
  body text,
  like_count integer,
  reply_count integer,
  created_at timestamptz,
  liked_by_me boolean,
  is_mine boolean,
  cursor text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_after record;
  v_ids uuid[];
begin
  select * into v_after from public.comment_cursor_parts(p_cursor);

  if not coalesce((select a.comments_enabled from public.app_config a where a.id = 1), false)
    or not public.comment_open_to(p_comment_id, v_caller)
    or not exists (
      select 1
      from public.comments c
      where c.id = p_comment_id
        and c.parent_id is null
        and not exists (
          select 1
          from public.viewer_blocks b
          where b.blocker_id = v_caller
            and b.blocked_id = c.user_id
        )
        and not exists (
          select 1
          from public.comment_reports r
          where r.comment_id = c.id
            and r.reporter_id = v_caller
        )
    ) then
    return;
  end if;

  v_ids := array(
    select c.id
    from public.comments c
    where c.parent_id = p_comment_id
      and c.status = 'visible'
      and (
        p_cursor is null
        or (c.created_at, c.id) > (v_after.after_at, v_after.after_id)
      )
      and not exists (
        select 1
        from public.viewer_blocks b
        where b.blocker_id = v_caller
          and b.blocked_id = c.user_id
      )
      and not exists (
        select 1
        from public.comment_reports r
        where r.comment_id = c.id
          and r.reporter_id = v_caller
      )
    order by c.created_at, c.id
    limit v_limit
  );

  return query
  select r.*
  from public.comment_rows(v_ids, v_caller) r;
end;
$$;

comment on function public.comment_replies(uuid, text, integer) is
  'The visible replies of a top-level comment for the caller or a guest, oldest '
  'first, 20 at a time (1-50), by comments_feed()''s rules and with its columns.';

revoke all on function public.comment_replies(uuid, text, integer)
  from public, anon, authenticated;
grant execute on function public.comment_replies(uuid, text, integer)
  to anon, authenticated;

-- ---------------------------------------------------------------------------
-- post_comment()
-- ---------------------------------------------------------------------------

-- In this order (§ 12.6): the switch, the lock rule, the parent, then under the
-- caller's comment lock a suspension, a name, the limits and the filter. Answers:
--   unavailable   no caller; the episode isn't live; the parent isn't a visible
--                 top-level comment of it
--   comments_off, locked
--   suspended     (suspended_until)
--   name_needed   no comment name yet: the app asks for one first
--   rate_limited  (retry_after, whole seconds): the limits count what is stored,
--                 and a refused comment never is
--   filtered      blank, over 500 characters, or the filter
--   posted        (comment: the row comments_feed() would give)
create function public.post_comment(p_episode_id uuid, p_parent_id uuid, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_enabled boolean;
  v_per_minute integer;
  v_per_day integer;
  v_state text;
  v_name text;
  v_suspended_until timestamptz;
  v_now timestamptz;
  v_wait numeric;
  v_body text;
  v_id uuid;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select a.comments_enabled, a.comment_limit_per_minute, a.comment_limit_per_day
    into v_enabled, v_per_minute, v_per_day
  from public.app_config a
  where a.id = 1;

  if not coalesce(v_enabled, false) then
    return jsonb_build_object('status', 'comments_off');
  end if;

  v_state := public.episode_watch_state(p_episode_id, v_caller);
  if v_state in ('unavailable', 'locked') then
    return jsonb_build_object('status', v_state);
  end if;

  if p_parent_id is not null and not exists (
    select 1
    from public.comments c
    where c.id = p_parent_id
      and c.episode_id = p_episode_id
      and c.parent_id is null
      and c.status = 'visible'
  ) then
    return jsonb_build_object('status', 'unavailable');
  end if;

  -- The caller's comment lock: the limits and the repeats see a second tap's
  -- comment, and a comment waiting behind an account's deletion finds no name.
  perform pg_advisory_xact_lock(hashtextextended('commenter:' || v_caller, 0));
  v_now := clock_timestamp();

  select n.display_name, n.suspended_until
    into v_name, v_suspended_until
  from public.commenters n
  where n.user_id = v_caller;

  if v_suspended_until > v_now then
    return jsonb_build_object('status', 'suspended', 'suspended_until', v_suspended_until);
  end if;

  if v_name is null then
    return jsonb_build_object('status', 'name_needed');
  end if;

  -- The comment that fills each limit, if any: the wait is until it is old
  -- enough.
  select greatest(
    (
      select extract(epoch from c.created_at + interval '1 minute' - v_now)
      from public.comments c
      where c.user_id = v_caller
        and c.created_at > v_now - interval '1 minute'
      order by c.created_at desc
      offset v_per_minute - 1
      limit 1
    ),
    (
      select extract(epoch from c.created_at + interval '24 hours' - v_now)
      from public.comments c
      where c.user_id = v_caller
        and c.created_at > v_now - interval '24 hours'
      order by c.created_at desc
      offset v_per_day - 1
      limit 1
    )
  ) into v_wait;

  if v_wait is not null then
    return jsonb_build_object(
      'status', 'rate_limited',
      'retry_after', greatest(1, ceil(v_wait)::integer)
    );
  end if;

  -- What is stored: trimmed, and without the invisible characters that mean
  -- nothing. U+200C and U+200D stay: they hold emoji and some scripts together.
  v_body := regexp_replace(
    regexp_replace(coalesce(p_body, ''), '[\u200B\u2060\uFEFF]', '', 'g'),
    '^\s+|\s+$', '', 'g'
  );

  if char_length(v_body) not between 1 and 500
    or public.comment_text_refused(v_body, false, v_caller) then
    return jsonb_build_object('status', 'filtered');
  end if;

  begin
    insert into public.comments (episode_id, series_id, user_id, parent_id, body)
    select e.id, e.series_id, v_caller, p_parent_id, v_body
    from public.episodes e
    where e.id = p_episode_id
    returning id into v_id;
  exception when foreign_key_violation then
    -- Its parent, or its episode, was deleted this instant.
    v_id := null;
  end;

  if v_id is null then
    return jsonb_build_object('status', 'unavailable');
  end if;

  return jsonb_build_object(
    'status', 'posted',
    'comment', (
      select to_jsonb(r)
      from public.comment_rows(array[v_id], v_caller) r
    )
  );
end;
$$;

comment on function public.post_comment(uuid, uuid, text) is
  'Posts a comment, or a reply when p_parent_id names a top-level comment: '
  'posted (with comment, comments_feed()''s row), filtered, rate_limited (with '
  'retry_after seconds), suspended (with suspended_until), locked, unavailable, '
  'name_needed or comments_off. A refused comment is never stored.';

revoke all on function public.post_comment(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.post_comment(uuid, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- set_comment_like() and delete_comment()
-- ---------------------------------------------------------------------------

create function public.set_comment_like(p_comment_id uuid, p_on boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
begin
  if p_on is null then
    raise exception using errcode = '22023', message = 'p_on is true or false';
  end if;

  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  if not coalesce((select a.comments_enabled from public.app_config a where a.id = 1), false) then
    return jsonb_build_object('status', 'comments_off');
  end if;

  if not public.comment_open_to(p_comment_id, v_caller) then
    return jsonb_build_object('status', 'unavailable');
  end if;

  if p_on then
    begin
      insert into public.comment_likes (user_id, comment_id)
      values (v_caller, p_comment_id)
      on conflict (user_id, comment_id) do nothing;
    exception when foreign_key_violation then
      -- Deleted this instant.
      return jsonb_build_object('status', 'unavailable');
    end;
  else
    delete from public.comment_likes l
    where l.user_id = v_caller
      and l.comment_id = p_comment_id;
  end if;

  return jsonb_build_object(
    'status', 'ok',
    'liked', p_on,
    'like_count', coalesce((
      select c.like_count
      from public.comments c
      where c.id = p_comment_id
    ), 0)
  );
end;
$$;

comment on function public.set_comment_like(uuid, boolean) is
  'Likes a comment, or takes the like back: ok (with liked and like_count), '
  'unavailable or comments_off. A repeat changes nothing.';

revoke all on function public.set_comment_like(uuid, boolean) from public, anon, authenticated;
grant execute on function public.set_comment_like(uuid, boolean) to authenticated;

-- The caller's own, while it is visible, with the replies under it. A hidden or
-- removed comment stays until the account is deleted: the moderator's evidence,
-- and the author's record (the owner, 2026-12-02). The parent is locked first
-- (the file's lock order); the comment itself is not, because a like in progress
-- would then wait on this, and this on it.
create function public.delete_comment(p_comment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  perform 1
  from public.comments p
  where p.id = (
    select c.parent_id
    from public.comments c
    where c.id = p_comment_id
      and c.user_id = v_caller
  )
  for no key update;

  delete from public.comments c
  where c.id = p_comment_id
    and c.user_id = v_caller
    and c.status = 'visible';

  return jsonb_build_object('status', case when found then 'deleted' else 'unavailable' end);
end;
$$;

comment on function public.delete_comment(uuid) is
  'Deletes the caller''s own visible comment, with the replies under it: deleted '
  'or unavailable. A hidden or removed comment stays, as evidence. Works while '
  'comments are off.';

revoke all on function public.delete_comment(uuid) from public, anon, authenticated;
grant execute on function public.delete_comment(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- report_comment(), block_viewer(), unblock_viewer(), blocked_viewers()
-- ---------------------------------------------------------------------------

-- One report for each viewer on each comment, never one's own. The comment is
-- locked first, so two reports at once are counted one after the other; it hides
-- itself when its open reports reach comment_auto_hide_reports.
create function public.report_comment(p_comment_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_enabled boolean;
  v_hide_at integer;
begin
  if coalesce(p_reason, '') not in ('spam', 'harassment', 'sexual', 'spoiler', 'other') then
    raise exception using
      errcode = '22023',
      message = 'p_reason is spam, harassment, sexual, spoiler or other';
  end if;

  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select a.comments_enabled, a.comment_auto_hide_reports
    into v_enabled, v_hide_at
  from public.app_config a
  where a.id = 1;

  if not coalesce(v_enabled, false) then
    return jsonb_build_object('status', 'comments_off');
  end if;

  perform public.lock_comment(p_comment_id);

  if not public.comment_open_to(p_comment_id, v_caller)
    or exists (
      select 1
      from public.comments c
      where c.id = p_comment_id
        and c.user_id = v_caller
    ) then
    return jsonb_build_object('status', 'unavailable');
  end if;

  insert into public.comment_reports (comment_id, reporter_id, reason)
  values (p_comment_id, v_caller, p_reason)
  on conflict (comment_id, reporter_id) do nothing;

  if not found then
    return jsonb_build_object('status', 'already_reported');
  end if;

  if (
    select count(*)
    from public.comment_reports r
    where r.comment_id = p_comment_id
      and r.status = 'open'
  ) >= v_hide_at then
    update public.comments c
    set status = 'hidden'
    where c.id = p_comment_id;
  end if;

  return jsonb_build_object('status', 'reported');
end;
$$;

comment on function public.report_comment(uuid, text) is
  'Reports someone else''s comment, once: reported, already_reported, '
  'unavailable or comments_off. The comment leaves the reporter''s lists, and '
  'hides itself from everyone at comment_auto_hide_reports open reports. 22023 '
  'for an unknown reason.';

revoke all on function public.report_comment(uuid, text) from public, anon, authenticated;
grant execute on function public.report_comment(uuid, text) to authenticated;

create function public.block_viewer(p_comment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_author text;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  if not coalesce((select a.comments_enabled from public.app_config a where a.id = 1), false) then
    return jsonb_build_object('status', 'comments_off');
  end if;

  select c.user_id
    into v_author
  from public.comments c
  where c.id = p_comment_id;

  if v_author is null
    or v_author = v_caller
    or not public.comment_open_to(p_comment_id, v_caller) then
    return jsonb_build_object('status', 'unavailable');
  end if;

  insert into public.viewer_blocks (blocker_id, blocked_id)
  values (v_caller, v_author)
  on conflict (blocker_id, blocked_id) do nothing;

  return jsonb_build_object(
    'status', 'blocked',
    'block_id', (
      select b.id
      from public.viewer_blocks b
      where b.blocker_id = v_caller
        and b.blocked_id = v_author
    )
  );
end;
$$;

comment on function public.block_viewer(uuid) is
  'Blocks a comment''s author, whose comments then never reach the caller: '
  'blocked (with block_id, the same one for a repeat), unavailable or '
  'comments_off. The app never learns the author''s id.';

revoke all on function public.block_viewer(uuid) from public, anon, authenticated;
grant execute on function public.block_viewer(uuid) to authenticated;

create function public.unblock_viewer(p_block_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
begin
  delete from public.viewer_blocks b
  where b.id = p_block_id
    and b.blocker_id = v_caller;

  return jsonb_build_object('status', case when found then 'unblocked' else 'unavailable' end);
end;
$$;

comment on function public.unblock_viewer(uuid) is
  'Takes back the caller''s own block: unblocked or unavailable. Works while '
  'comments are off.';

revoke all on function public.unblock_viewer(uuid) from public, anon, authenticated;
grant execute on function public.unblock_viewer(uuid) to authenticated;

create function public.blocked_viewers()
returns table (
  block_id uuid,
  display_name text,
  initials text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select b.id, n.display_name, public.comment_initials(n.display_name), b.created_at
  from public.viewer_blocks b
    join public.commenters n on n.user_id = b.blocked_id
  where b.blocker_id = (select auth.jwt() ->> 'sub')
  order by b.created_at desc, b.id desc;
$$;

comment on function public.blocked_viewers() is
  'The accounts the caller blocked, newest first: block_id, display_name, '
  'initials, created_at. Works while comments are off.';

revoke all on function public.blocked_viewers() from public, anon, authenticated;
grant execute on function public.blocked_viewers() to authenticated;

-- ---------------------------------------------------------------------------
-- set_display_name() and commenter_status()
-- ---------------------------------------------------------------------------

-- The name others see: 2 to 24 characters as the filter reads them, through the
-- filter. A suspension stays as it is.
create function public.set_display_name(p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_name text := public.comment_checked_text(p_name);
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  if char_length(v_name) not between 2 and 24
    or public.comment_text_refused(v_name, true, v_caller) then
    return jsonb_build_object('status', 'filtered');
  end if;

  insert into public.commenters (user_id, display_name)
  values (v_caller, v_name)
  on conflict (user_id) do update
    set display_name = excluded.display_name;

  return jsonb_build_object(
    'status', 'saved',
    'display_name', v_name,
    'initials', public.comment_initials(v_name)
  );
end;
$$;

comment on function public.set_display_name(text) is
  'Sets the caller''s comment name, 2 to 24 characters through the filter: saved '
  '(with display_name and initials), filtered or unavailable. Never changes a '
  'suspension. Works while comments are off.';

revoke all on function public.set_display_name(text) from public, anon, authenticated;
grant execute on function public.set_display_name(text) to authenticated;

create function public.commenter_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_caller text := auth.jwt() ->> 'sub';
  v_name text;
  v_suspended_until timestamptz;
begin
  if coalesce(v_caller, '') = '' then
    return jsonb_build_object('status', 'unavailable');
  end if;

  select n.display_name, n.suspended_until
    into v_name, v_suspended_until
  from public.commenters n
  where n.user_id = v_caller;

  return jsonb_build_object(
    'status', 'ok',
    'display_name', v_name,
    'initials', case when v_name is not null then public.comment_initials(v_name) end,
    -- One that has ended is none.
    'suspended_until', case when v_suspended_until > now() then v_suspended_until end
  );
end;
$$;

comment on function public.commenter_status() is
  'The caller''s comment name and any suspension: ok with display_name (null '
  'before one is set), initials and suspended_until (null when none, or ended); '
  'unavailable without a caller. Works while comments are off.';

revoke all on function public.commenter_status() from public, anon, authenticated;
grant execute on function public.commenter_status() to authenticated;

-- ---------------------------------------------------------------------------
-- The admin functions (D14's Moderation). 42501 for anyone but an admin
-- (is_admin(): the nested metadata.role). A decision, a restore and a lift each
-- write one activity_log row by the admin, naming no viewer and holding no text.
-- ---------------------------------------------------------------------------

-- One row per comment. p_status:
--   open             comments with open reports, the oldest report first
--   hidden, removed  that status, the newest decision first, at most 200
-- reports and reasons count the open reports; report_id and reported_at are the
-- oldest of them. decided_at: a removed comment's last decision, or the newest
-- report of a hidden one. Base tables, so a series taken down still shows.
create function public.admin_moderation_queue(p_status text default 'open')
returns table (
  comment_id uuid,
  body text,
  status text,
  created_at timestamptz,
  episode_id uuid,
  episode_number integer,
  series_id uuid,
  series_title text,
  reports integer,
  reasons jsonb,
  report_id uuid,
  reported_at timestamptz,
  decided_at timestamptz,
  author_name text,
  author_id text,
  suspended_until timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_moderation_queue() is for admins';
  end if;

  if coalesce(p_status, '') not in ('open', 'hidden', 'removed') then
    raise exception using errcode = '22023', message = 'p_status is open, hidden or removed';
  end if;

  -- Every column below is qualified: the output columns are variables here.
  return query
  with picked as (
    select distinct r.comment_id as id
    from public.comment_reports r
    where p_status = 'open'
      and r.status = 'open'
    union all
    select c.id
    from public.comments c
    where p_status <> 'open'
      and c.status = p_status
  )
  select
    c.id,
    c.body,
    c.status,
    c.created_at,
    c.episode_id,
    e.number,
    c.series_id,
    s.title,
    coalesce(o.reports, 0),
    coalesce(o.reasons, '{}'::jsonb),
    f.id,
    f.created_at,
    d.decided_at,
    n.display_name,
    c.user_id,
    n.suspended_until
  from picked
    join public.comments c on c.id = picked.id
    join public.episodes e on e.id = c.episode_id
    join public.series s on s.id = c.series_id
    left join public.commenters n on n.user_id = c.user_id
    left join lateral (
      select sum(x.n)::integer as reports, jsonb_object_agg(x.reason, x.n) as reasons
      from (
        select r.reason, count(*) as n
        from public.comment_reports r
        where r.comment_id = c.id
          and r.status = 'open'
        group by r.reason
      ) x
    ) o on true
    left join lateral (
      select r.id, r.created_at
      from public.comment_reports r
      where r.comment_id = c.id
        and r.status = 'open'
      order by r.created_at, r.id
      limit 1
    ) f on true
    left join lateral (
      select case c.status
        when 'removed' then max(r.handled_at)
        when 'hidden' then max(r.created_at)
      end as decided_at
      from public.comment_reports r
      where r.comment_id = c.id
    ) d on true
  order by
    case when p_status = 'open' then f.created_at end,
    case when p_status <> 'open' then d.decided_at end desc nulls last,
    c.id
  limit case when p_status <> 'open' then 200 end;
end;
$$;

comment on function public.admin_moderation_queue(text) is
  'Admins only (42501 otherwise): open (comments with open reports, oldest '
  'report first), hidden or removed (newest decision first, 200): the comment, '
  'its episode and series, its open reports and reasons, its author''s name, '
  'Clerk id and suspension. 22023 for another status.';

revoke all on function public.admin_moderation_queue(text) from public, anon, authenticated;
grant execute on function public.admin_moderation_queue(text) to authenticated;

-- § 14.2's search by Clerk id.
create function public.admin_viewer_comments(
  p_user_id text,
  p_cursor text default null,
  p_limit integer default 20
)
returns table (
  comment_id uuid,
  body text,
  status text,
  created_at timestamptz,
  episode_id uuid,
  episode_number integer,
  series_id uuid,
  series_title text,
  like_count integer,
  report_count integer,
  display_name text,
  suspended_until timestamptz,
  cursor text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_after record;
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_viewer_comments() is for admins';
  end if;

  if coalesce(p_user_id, '') !~ '^user_[A-Za-z0-9]+$' then
    raise exception using errcode = '22023', message = 'p_user_id is not a Clerk user id';
  end if;

  select * into v_after from public.comment_cursor_parts(p_cursor);

  -- Every column below is qualified: the output columns are variables here.
  return query
  select
    c.id,
    c.body,
    c.status,
    c.created_at,
    c.episode_id,
    e.number,
    c.series_id,
    s.title,
    c.like_count,
    c.report_count,
    n.display_name,
    n.suspended_until,
    public.comment_cursor(c.like_count, c.created_at, c.id)
  from public.comments c
    join public.episodes e on e.id = c.episode_id
    join public.series s on s.id = c.series_id
    left join public.commenters n on n.user_id = c.user_id
  where c.user_id = p_user_id
    and (
      p_cursor is null
      or (c.created_at, c.id) < (v_after.after_at, v_after.after_id)
    )
  order by c.created_at desc, c.id desc
  limit v_limit;
end;
$$;

comment on function public.admin_viewer_comments(text, text, integer) is
  'Admins only (42501 otherwise): one viewer''s comments, newest first, in every '
  'status, with their name and suspension, 20 at a time (1-50). 22023 for an id '
  'that isn''t a Clerk user id, or an unknown cursor.';

revoke all on function public.admin_viewer_comments(text, text, integer)
  from public, anon, authenticated;
grant execute on function public.admin_viewer_comments(text, text, integer) to authenticated;

-- One decision settles every open report of the comment:
--   keep                 the comment is visible
--   remove               it is removed
--   remove_and_suspend   removed, and its author can't comment for
--                        p_suspend_days (1 to 365), never less than before
create function public.admin_resolve_report(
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
        else format('removed, its author suspended from commenting for %s days', p_suspend_days)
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

-- The undo of a removal (the owner, 2026-12-02). It names a comment, not a
-- report, so it also reaches a hidden comment whose reporters have all deleted
-- their accounts. Settled reports keep their record, and the author's suspension
-- doesn't change.
create function public.admin_restore_comment(p_comment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin text := auth.jwt() ->> 'sub';
  v_comment public.comments;
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_restore_comment() is for admins';
  end if;

  perform public.lock_comment(p_comment_id);

  select c.*
    into v_comment
  from public.comments c
  where c.id = p_comment_id;

  if v_comment.id is null then
    return jsonb_build_object('status', 'unavailable');
  end if;
  if v_comment.status = 'visible' then
    return jsonb_build_object('status', 'already_visible');
  end if;

  update public.comments c
  set status = 'visible'
  where c.id = p_comment_id;

  update public.comment_reports r
  set status = 'kept',
      handled_by = v_admin,
      handled_at = now()
  where r.comment_id = p_comment_id
    and r.status = 'open';

  insert into public.activity_log (actor_id, message, series_id, episode_id)
  select v_admin, format('%s, episode %s — comment restored', s.title, e.number), s.id, e.id
  from public.episodes e
    join public.series s on s.id = e.series_id
  where e.id = v_comment.episode_id;

  return jsonb_build_object('status', 'restored');
end;
$$;

comment on function public.admin_restore_comment(uuid) is
  'Admins only (42501 otherwise): makes a hidden or removed comment visible, and '
  'keeps its open reports: restored, already_visible or unavailable. Never ends a '
  'suspension. Writes one activity_log row, with no viewer''s id and no text.';

revoke all on function public.admin_restore_comment(uuid) from public, anon, authenticated;
grant execute on function public.admin_restore_comment(uuid) to authenticated;

-- The undo of a suspension (the owner, 2026-12-02). Touches no comment.
create function public.admin_lift_suspension(p_user_id text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin text := auth.jwt() ->> 'sub';
begin
  if not public.is_admin() then
    raise exception using
      errcode = '42501',
      message = 'admin_lift_suspension() is for admins';
  end if;

  if coalesce(p_user_id, '') !~ '^user_[A-Za-z0-9]+$' then
    raise exception using errcode = '22023', message = 'p_user_id is not a Clerk user id';
  end if;

  update public.commenters n
  set suspended_until = null
  where n.user_id = p_user_id
    and n.suspended_until > now();

  if not found then
    return jsonb_build_object('status', 'not_suspended');
  end if;

  -- No viewer's id: the log is append-only, and outlives the account.
  insert into public.activity_log (actor_id, message)
  values (v_admin, 'A viewer''s suspension from commenting was lifted');

  return jsonb_build_object('status', 'lifted');
end;
$$;

comment on function public.admin_lift_suspension(text) is
  'Admins only (42501 otherwise): ends a viewer''s suspension from commenting, and '
  'touches no comment: lifted or not_suspended. Writes one activity_log row '
  'without the viewer''s id. 22023 for an id that isn''t a Clerk user id.';

revoke all on function public.admin_lift_suspension(text) from public, anon, authenticated;
grant execute on function public.admin_lift_suspension(text) to authenticated;

-- ---------------------------------------------------------------------------
-- episodes_catalog gains comment_count
-- ---------------------------------------------------------------------------

-- 20261202092047's definition, unchanged, with comment_count appended: the only
-- way `create or replace view` may add a column. 0 for an episode nobody
-- commented on. The options are RESTATED: a `create or replace view` resets any
-- it leaves out, and without security_invoker = off the view would run with the
-- caller's RLS, under which a viewer reads no episode at all. series_catalog
-- reads this view and is unchanged.
create or replace view public.episodes_catalog
  with (security_invoker = off, security_barrier = on)
as
select
  e.id,
  e.series_id,
  e.number,
  e.title,
  e.access,
  v.duration_seconds,
  e.publish_at as published_at,
  cardinality(v.caption_languages) > 0 as has_captions,
  v.thumbnail_seconds,
  coalesce(lc.like_count, 0) as like_count,
  coalesce(cc.visible_count, 0) as comment_count
from public.episodes e
  join public.series s on s.id = e.series_id
  join public.video_assets v on v.id = e.video_asset_id
  left join public.episode_like_counts lc on lc.episode_id = e.id
  left join public.episode_comment_counts cc on cc.episode_id = e.id
where s.status = 'published'
  and e.publish_at <= now()
  and v.status = 'ready';

comment on view public.episodes_catalog is
  'Live episodes, for viewers and guests: the series is published, publish_at '
  'has passed and the current video is ready. THE one definition of a live '
  'episode: later rules test "live" by a row here. No vendor ids. like_count '
  'is the episode''s likes (episode_like_counts) and comment_count its visible '
  'comments (episode_comment_counts), 0 when none. Runs as its owner '
  '(security_invoker off, security_barrier on); SELECT for anon and '
  'authenticated only.';

-- A replaced view keeps its grants; restated anyway, so this file alone says
-- who reads it: anon and authenticated SELECT, PUBLIC nothing.
revoke all on table public.episodes_catalog from public, anon, authenticated;
grant select on table public.episodes_catalog to anon, authenticated;

-- ---------------------------------------------------------------------------
-- delete_viewer_rows(): account deletion (delete-account)
-- ---------------------------------------------------------------------------

-- Deletes every micro-drama row a viewer holds (§ 10.7), in one transaction
-- under both of their locks, and answers one count per table, the key the
-- table's name. The read-and-listen tables, push tokens and the entitlements
-- row stay delete-account's own step. A second call answers zeros.
--   EVERY LATER TABLE THAT HOLDS A VIEWER'S ID JOINS THIS FUNCTION, in the
-- migration that creates it: supabase/verify/drama_comments.sql compares the
-- keys with the live schema.
-- The viewer's comments take the replies under them, and the likes and reports
-- on them. Counted before their cascades: transactions and lots before accounts.
create function public.delete_viewer_rows(p_user_id text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_counts jsonb := '{}'::jsonb;
  v_rows bigint;
begin
  if coalesce(p_user_id, '') !~ '^user_[A-Za-z0-9]+$' then
    raise exception using errcode = '22023', message = 'p_user_id is not a Clerk user id';
  end if;

  -- The money lock, then the comment lock: no unlock, claim or comment of this
  -- viewer runs half-way through. A comment waiting here then finds no name.
  perform pg_advisory_xact_lock(hashtextextended('viewer:' || p_user_id, 0));
  perform pg_advisory_xact_lock(hashtextextended('commenter:' || p_user_id, 0));

  delete from public.comment_likes x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('comment_likes', v_rows);

  delete from public.comment_reports x where x.reporter_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('comment_reports', v_rows);

  -- The blocks they made, and the blocks that name them.
  delete from public.viewer_blocks x
  where x.blocker_id = p_user_id or x.blocked_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('viewer_blocks', v_rows);

  -- Parents before replies, the file's lock order: other viewers' comments this
  -- viewer replied to. Their own parents are about to be deleted, and a like in
  -- progress on one would wait on this, and this on it.
  perform 1
  from public.comments p
  where p.id in (
    select c.parent_id
    from public.comments c
    where c.user_id = p_user_id
      and c.parent_id is not null
  )
    and p.user_id <> p_user_id
  order by p.id
  for no key update;

  delete from public.comments x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('comments', v_rows);

  delete from public.commenters x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('commenters', v_rows);

  delete from public.episode_likes x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('episode_likes', v_rows);

  delete from public.follows x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('follows', v_rows);

  delete from public.watch_progress x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('watch_progress', v_rows);

  delete from public.viewer_profiles x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('viewer_profiles', v_rows);

  delete from public.episode_unlocks x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('episode_unlocks', v_rows);

  delete from public.coin_transactions x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('coin_transactions', v_rows);

  delete from public.coin_lots x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('coin_lots', v_rows);

  delete from public.coin_accounts x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('coin_accounts', v_rows);

  delete from public.coin_pending_refunds x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('coin_pending_refunds', v_rows);

  delete from public.daily_checkins x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('daily_checkins', v_rows);

  delete from public.task_claims x where x.user_id = p_user_id;
  get diagnostics v_rows = row_count;
  v_counts := v_counts || jsonb_build_object('task_claims', v_rows);

  return v_counts;
end;
$$;

comment on function public.delete_viewer_rows(text) is
  'For delete-account only (service_role): deletes every micro-drama row a viewer '
  'holds, under their money and comment locks, and answers one count per table. '
  'Every later table with a viewer''s id joins it. 22023 for an id that isn''t a '
  'Clerk user id.';

revoke all on function public.delete_viewer_rows(text) from public, anon, authenticated;
grant execute on function public.delete_viewer_rows(text) to service_role;

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database). A view
-- can't lose a column in place, so both views are dropped and made again:
-- ---------------------------------------------------------------------------
-- drop function if exists public.delete_viewer_rows(text);
-- drop function if exists public.admin_lift_suspension(text);
-- drop function if exists public.admin_restore_comment(uuid);
-- drop function if exists public.admin_resolve_report(uuid, text, integer);
-- drop function if exists public.admin_viewer_comments(text, text, integer);
-- drop function if exists public.admin_moderation_queue(text);
-- drop function if exists public.commenter_status();
-- drop function if exists public.set_display_name(text);
-- drop function if exists public.blocked_viewers();
-- drop function if exists public.unblock_viewer(uuid);
-- drop function if exists public.block_viewer(uuid);
-- drop function if exists public.report_comment(uuid, text);
-- drop function if exists public.delete_comment(uuid);
-- drop function if exists public.set_comment_like(uuid, boolean);
-- drop function if exists public.post_comment(uuid, uuid, text);
-- drop function if exists public.comment_replies(uuid, text, integer);
-- drop function if exists public.comments_feed(uuid, text, text, integer);
--   then drop what reads episodes_catalog (episode_likes_insert,
--   series_stats_select, series_catalog), drop episodes_catalog, and make them
--   again as their own files made them;
-- drop function if exists public.comment_rows(uuid[], text);
-- drop function if exists public.comment_cursor_parts(text);
-- drop function if exists public.comment_cursor(integer, timestamptz, uuid);
-- drop function if exists public.comment_initials(text);
-- drop function if exists public.lock_comment(uuid);
-- drop function if exists public.comment_open_to(uuid, text);
-- drop function if exists public.comment_text_refused(text, boolean, text);
-- drop function if exists public.comment_checked_text(text);
-- drop table if exists public.commenters;
-- drop table if exists public.viewer_blocks;
-- drop table if exists public.comment_reports;
-- drop table if exists public.comment_likes;
-- drop table if exists public.comments;
-- drop table if exists public.episode_comment_counts;
-- drop function if exists public.count_comment_reports();
-- drop function if exists public.count_comment_likes();
-- drop function if exists public.count_comment();
--   then reader_config() from 20261202080331 again, as create or replace;
-- alter table public.app_config
--   drop column if exists comment_blocked_words,
--   drop column if exists comment_limit_per_day,
--   drop column if exists comment_limit_per_minute,
--   drop column if exists comment_auto_hide_reports,
--   drop column if exists comments_enabled;
