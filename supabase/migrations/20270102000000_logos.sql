-- Logos for the live stream: club, team, tournament and sponsor logos.
--
-- The app keeps every picture on the phone. Logos also come here, because
-- the stream is drawn away from the phone (the camera page and the relay)
-- and needs an address to load them from. Photos of people never come
-- here: they stay on the phone.
--
-- One folder per club: <club id>/<kind>/<name>.jpg|png. Public to read (the
-- camera page loads them without signing in), written only by the people
-- who run that club.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('logos', 'logos', true, 1048576, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists "club staff add logos" on storage.objects;
create policy "club staff add logos" on storage.objects for insert to authenticated
  with check (bucket_id = 'logos'
              and has_club_role(((storage.foldername(name))[1])::uuid,
                                array['owner', 'admin', 'treasurer', 'scorer']));

-- Replacing a logo (the app uploads with upsert).
drop policy if exists "club staff replace logos" on storage.objects;
create policy "club staff replace logos" on storage.objects for update to authenticated
  using (bucket_id = 'logos'
         and has_club_role(((storage.foldername(name))[1])::uuid,
                           array['owner', 'admin', 'treasurer', 'scorer']))
  with check (bucket_id = 'logos'
              and has_club_role(((storage.foldername(name))[1])::uuid,
                                array['owner', 'admin', 'treasurer', 'scorer']));

drop policy if exists "club staff remove logos" on storage.objects;
create policy "club staff remove logos" on storage.objects for delete to authenticated
  using (bucket_id = 'logos'
         and has_club_role(((storage.foldername(name))[1])::uuid,
                           array['owner', 'admin', 'treasurer', 'scorer']));

-- Upsert reads the object first.
drop policy if exists "club staff see logos" on storage.objects;
create policy "club staff see logos" on storage.objects for select to authenticated
  using (bucket_id = 'logos'
         and has_club_role(((storage.foldername(name))[1])::uuid,
                           array['owner', 'admin', 'treasurer', 'scorer']));
