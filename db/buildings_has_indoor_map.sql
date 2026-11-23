-- ===========================================================================
-- buildings.has_indoor_map: false for buildings that will never have a floor
-- plan (gates, fields, courts, small outbuildings). Run in the Supabase SQL
-- editor. Safe to re-run: it only adds the column if it is missing and never
-- changes existing rows.
--
-- What it creates:
--   * column public.buildings.has_indoor_map, boolean, not null, default
--     true. Every existing building gets true, so nothing changes until an
--     admin turns it off in the building form ("Has an indoor map").
--
-- Who uses it:
--   admin app  building form (the switch); the Outdoor AR Check tab leaves
--              out entrances of buildings set to false; the Campus Map
--              entrance form needs no indoor node for them. Before this file
--              has run, the admin app treats every building as true and
--              still saves buildings.
--   user app,  not read. They select buildings.* and ignore columns they
--   kiosk      don't know.
--
-- Undo (any value set to false is lost):
--   alter table public.buildings drop column if exists has_indoor_map;
--   notify pgrst, 'reload schema';
-- ===========================================================================

alter table public.buildings
  add column if not exists has_indoor_map boolean not null default true;

-- Make the column visible to PostgREST immediately.
notify pgrst, 'reload schema';
