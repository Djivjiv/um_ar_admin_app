-- Optional measured length of an indoor edge, in metres.
-- Null means "not measured": the app falls back to the pixel length times the
-- floor's meters_per_pixel. Safe to re-run.
-- Run in the Supabase SQL editor.
alter table public.indoor_edges
  add column if not exists real_length_m numeric
  check (real_length_m is null or real_length_m > 0);
