-- The micro-drama catalogue, part 3 of 4: two storage buckets, posters and
-- captions, and their policies (the mobile app's prompt D03; architecture
-- § 6.7, § 6.8, § 9.11). Shaped like 20260916000004.
--
-- ADDITIVE: two new buckets and five new policies on storage.objects. The
-- legacy buckets (covers, audio, scripts) and their twelve policies are
-- untouched.
--
-- posters: public read, admin write. The dashboard (D11) compresses a poster
-- to WebP in the browser, sets a one-year Cache-Control and writes a NEW path
-- every time, <seriesId>/<uuid>.webp, so the CDN never serves a stale one:
-- x-upsert is never used, as for covers.
--
-- captions: private. Only service_role writes them (the video functions, D09,
-- at <video_asset_id>/<language>.vtt) and signs them (playback). Admins read
-- them through the one policy below. Viewers read a copy only through a signed
-- URL that playback returns, never through a policy. Cloudflare serves caption
-- files only through its API, with the API token, so the app reads these
-- copies instead (architecture § 9.11).
--
-- NO `on conflict`: neither bucket exists (checked 2026-12-02), and one that
-- did would have unknown settings, so the migration fails rather than keep it.
-- The buckets' lifecycle columns stay null: Storage's own trigger
-- (protect_bucket_control_insert) allows such a row from any role.

-- Best effort, as in every file of this group: give up on a lock after 5
-- seconds (a local setting, gone at the end of this migration's transaction).
select set_config('lock_timeout', '5s', true);

-- ---------------------------------------------------------------------------
-- Buckets
-- ---------------------------------------------------------------------------

insert into storage.buckets
  (id, name, public, file_size_limit, allowed_mime_types)
values
  (
    'posters',
    'posters',
    true,                       -- public read: posters are served to every viewer and guest
    2097152,                    -- 2 MB
    array['image/webp']         -- the dashboard compresses every poster to WebP
  ),
  (
    'captions',
    'captions',
    false,                      -- private: admins read (policy below); viewers only through signed URLs
    10485760,                   -- 10 MB, Cloudflare's WebVTT limit (architecture § 6.2)
    array['text/vtt']
  );

-- ---------------------------------------------------------------------------
-- posters - public read, admin write
-- ---------------------------------------------------------------------------

create policy posters_read on storage.objects
  for select
  to public
  using (bucket_id = 'posters');

create policy posters_insert on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'posters' and public.is_admin());

create policy posters_update on storage.objects
  for update
  to authenticated
  using (bucket_id = 'posters' and public.is_admin())
  with check (bucket_id = 'posters' and public.is_admin());

create policy posters_delete on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'posters' and public.is_admin());

-- ---------------------------------------------------------------------------
-- captions - admin read; only service_role writes and signs
-- ---------------------------------------------------------------------------

-- The one policy: admins read, e.g. to check a caption in the dashboard. No
-- insert, update or delete policy, for anyone: the video functions write with
-- the service role, which bypasses RLS. A viewer's signed URL comes from
-- playback, signed with the service role too.
create policy captions_read on storage.objects
  for select
  to authenticated
  using (bucket_id = 'captions' and public.is_admin());

-- ---------------------------------------------------------------------------
-- Teardown (local resets only - never against the shared database), after the
-- broadcast's. Empty both buckets through the Storage API first. Storage's
-- protect_delete trigger refuses a direct delete from its tables unless the
-- transaction sets storage.allow_delete_query (found 2026-12-02):
-- ---------------------------------------------------------------------------
-- drop policy if exists captions_read on storage.objects;
-- drop policy if exists posters_delete on storage.objects;
-- drop policy if exists posters_update on storage.objects;
-- drop policy if exists posters_insert on storage.objects;
-- drop policy if exists posters_read on storage.objects;
-- select set_config('storage.allow_delete_query', 'true', true);
-- delete from storage.buckets where id in ('posters', 'captions');
