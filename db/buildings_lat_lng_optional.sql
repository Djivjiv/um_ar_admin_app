-- ===========================================================================
-- buildings.lat and buildings.lng become optional, so a building can be
-- saved with only a name and placed on the map later (Campus Map editor >
-- Buildings > Place on map). Run in the Supabase SQL editor. Safe to re-run:
-- dropping a not-null rule that is already gone does nothing, and no row is
-- changed.
--
-- Who is affected:
--   admin app  saves an empty Latitude / Longitude as null. Until this has
--              run, that save fails with the database's "null value in
--              column" message.
--   user app,  read buildings.lat / lng and may not expect null. Check them
--   kiosk      before giving any building an empty position.
--
-- Undo (fails while any building has an empty lat or lng; set those first):
--   alter table public.buildings alter column lat set not null;
--   alter table public.buildings alter column lng set not null;
--   notify pgrst, 'reload schema';
-- ===========================================================================

alter table public.buildings alter column lat drop not null;
alter table public.buildings alter column lng drop not null;

-- Make the change visible to PostgREST immediately.
notify pgrst, 'reload schema';
