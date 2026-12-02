-- Verification for books.published_at (migration 20261006190100): the column,
-- the trigger that fills it, and books_catalog's new last column.
--
-- Run against the linked project:
--   npx supabase db query --linked -f supabase/verify/books_published_at.sql
--
-- LEAVES NOTHING BEHIND, as reader_tables_rls.sql: everything runs inside a
-- subtransaction that ends by raising on purpose, and only the report
-- survives, in a temp table that goes with the session. The test books are
-- inserted and changed inside it, and are gone with the rollback; no real
-- book is read or written. The broadcast triggers fire as they do for any
-- save, and their messages go with the rollback too.
--
-- Callers are impersonated the way PostgREST does it: SET ROLE plus
-- request.jwt.claims. "A" is a reader (user_rlstest_a); "owner" runs as the
-- migration owner, which is how the test books are made and changed.
--
-- Expected outcomes: "rows=N" for a statement that runs, or "error <sqlstate>"
-- for one that must be refused: 42501 (insufficient privilege or RLS).

create temp table published_at_results (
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
  reader_a constant text := 'user_rlstest_a';
  -- A draft that is published later, a story published at once, and a draft
  -- that stays one.
  draft uuid := gen_random_uuid();
  pub uuid := gen_random_uuid();
  draft2 uuid := gen_random_uuid();
  t record;
  stmt text;
  n bigint;
  actual text;
  results jsonb := '[]';
  i int := 0;
begin
  begin
    for t in
      select * from (values
        -- A draft has no publish time
        ('books', 'owner', 'a draft is made', 'insert into public.books (id, title, author) values ({draft}, ''rlstest draft'', ''rlstest'')', 'rows=1'),
        ('books', 'owner', 'a draft has no published_at', 'select count(*) from public.books where id = {draft} and published_at is null', 'rows=1'),
        ('books', 'owner', 'a second draft is made, and stays one', 'insert into public.books (id, title, author) values ({draft2}, ''rlstest draft two'', ''rlstest'')', 'rows=1'),

        -- Inserted as published, it is stamped
        ('books', 'owner', 'a story inserted as published is made', 'insert into public.books (id, title, author, status) values ({pub}, ''rlstest published'', ''rlstest'', ''published'')', 'rows=1'),
        ('books', 'owner', 'it is stamped when it went live', 'select count(*) from public.books where id = {pub} and published_at = now()', 'rows=1'),

        -- Publishing a draft stamps it
        ('books', 'owner', 'a draft is published', 'update public.books set status = ''published'' where id = {draft}', 'rows=1'),
        ('books', 'owner', 'publishing stamped it', 'select count(*) from public.books where id = {draft} and published_at = now()', 'rows=1'),

        -- The first time stays: a value written explicitly is kept, and
        -- unpublishing then publishing again does not move it
        ('books', 'owner', 'a past time is written explicitly', 'update public.books set published_at = timestamptz ''2020-01-01 00:00:00+00'' where id = {draft}', 'rows=1'),
        ('books', 'owner', 'the explicit time is kept', 'select count(*) from public.books where id = {draft} and published_at = timestamptz ''2020-01-01 00:00:00+00''', 'rows=1'),
        ('books', 'owner', 'the story is taken down', 'update public.books set status = ''draft'' where id = {draft}', 'rows=1'),
        ('books', 'owner', 'taking it down keeps the time', 'select count(*) from public.books where id = {draft} and published_at = timestamptz ''2020-01-01 00:00:00+00''', 'rows=1'),
        ('books', 'owner', 'the story is published again', 'update public.books set status = ''published'' where id = {draft}', 'rows=1'),
        ('books', 'owner', 'publishing again keeps the first time', 'select count(*) from public.books where id = {draft} and published_at = timestamptz ''2020-01-01 00:00:00+00''', 'rows=1'),

        -- A story published before the column existed has none, and a save
        -- that leaves it published doesn't give it one
        ('books', 'owner', 'a story live before the column is made (its time nulled)', 'update public.books set published_at = null where id = {pub}', 'rows=1'),
        ('books', 'owner', 'it has none', 'select count(*) from public.books where id = {pub} and published_at is null', 'rows=1'),
        ('books', 'owner', 'a save with the status unchanged, as the editor does on every save', 'update public.books set title = ''rlstest edited'', status = ''published'' where id = {pub}', 'rows=1'),
        ('books', 'owner', 'the save did not stamp it', 'select count(*) from public.books where id = {pub} and published_at is null', 'rows=1'),

        -- What a reader sees: books_catalog's published_at is never null
        ('books_catalog', 'A', 'reads a stamped story''s time', 'select count(*) from public.books_catalog where id = {draft} and published_at = timestamptz ''2020-01-01 00:00:00+00''', 'rows=1'),
        ('books_catalog', 'A', 'reads created_at for a story with none', 'select count(*) from public.books_catalog where id = {pub} and published_at = created_at', 'rows=1'),
        ('books_catalog', 'A', 'never reads a null', 'select count(*) from public.books_catalog where published_at is null', 'rows=0'),
        ('books_catalog', 'A', 'never sees a draft', 'select count(*) from public.books_catalog where id = {draft2}', 'rows=0'),
        ('books_catalog', 'anon', 'reads nothing', 'select count(*) from public.books_catalog', 'error 42501'),

        -- A reader writes none of it
        ('books', 'A', 'cannot change a story''s time', 'update public.books set published_at = now() where id = {pub}', 'rows=0'),
        ('books', 'A', 'cannot publish a story', 'update public.books set status = ''published'' where id = {draft2}', 'rows=0'),
        ('books', 'A', 'cannot insert a story with a time', 'insert into public.books (title, author, published_at) values (''rlstest'', ''rlstest'', now())', 'error 42501'),
        ('books', 'A', 'cannot call the trigger function', 'select count(*) from (select public.set_published_at()) s', 'error 42501'),
        ('books', 'anon', 'cannot call the trigger function', 'select count(*) from (select public.set_published_at()) s', 'error 42501'),

        -- The view kept what 20261002130000 gave it
        ('books_catalog', 'owner', 'still runs as its owner, behind a barrier', 'select count(*) from pg_class where oid = ''public.books_catalog''::regclass and reloptions @> array[''security_invoker=off'', ''security_barrier=on'']', 'rows=1'),
        ('books_catalog', 'owner', 'is still selectable by readers', 'select count(*) from information_schema.role_table_grants where table_schema = ''public'' and table_name = ''books_catalog'' and grantee = ''authenticated'' and privilege_type = ''SELECT''', 'rows=1'),
        ('books_catalog', 'owner', 'is still closed to anon', 'select count(*) from information_schema.role_table_grants where table_schema = ''public'' and table_name = ''books_catalog'' and grantee = ''anon''', 'rows=0'),
        ('books_catalog', 'owner', 'ends with published_at, the one column added', 'select count(*) from information_schema.columns where table_schema = ''public'' and table_name = ''books_catalog'' and column_name = ''published_at'' and ordinal_position = (select max(ordinal_position) from information_schema.columns where table_schema = ''public'' and table_name = ''books_catalog'')', 'rows=1')
      ) as v(tbl, caller, check_name, sql, expected)
    loop
      -- Braces, so no placeholder is a prefix of another.
      stmt := t.sql;
      stmt := replace(stmt, '{draft2}', quote_literal(draft2));
      stmt := replace(stmt, '{draft}', quote_literal(draft));
      stmt := replace(stmt, '{pub}', quote_literal(pub));

      perform set_config('request.jwt.claims', case t.caller
        when 'A' then json_build_object('sub', reader_a, 'role', 'authenticated')::text
        when 'owner' then '{}'
        else '{"role":"anon"}'
      end, true);
      if t.caller = 'anon' then
        set local role anon;
      elsif t.caller = 'owner' then
        set local role postgres;
      else
        set local role authenticated;
      end if;

      begin
        if stmt ~* '^\s*select' then
          execute stmt into n;
        else
          execute stmt;
          get diagnostics n = row_count;
        end if;
        actual := 'rows=' || n;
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
    null; -- every test book is gone; the results live on in `results`
  end;

  insert into published_at_results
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
from published_at_results
order by n;
