-- ===========================================================================
-- announcements: the notices the admin app writes (Announcements screen) and
-- the kiosk shows on its Welcome screen. Run in the Supabase SQL editor.
-- Safe to re-run: it only creates what is missing and never changes or
-- deletes existing rows.
--
-- RUN db/user_roles.sql FIRST: the write policy needs public.is_admin().
-- RUN THIS BEFORE the kiosk app's kiosk_announcements_read.sql, which adds a
-- read policy to this table and fails if the table doesn't exist.
--
-- What it creates:
--   * table public.announcements, if missing, and any missing column
--   * trigger announcements_touch, which keeps updated_at right
--   * Row Level Security, with two policies:
--       "announcements public read active"  anon and authenticated may read
--                                           rows that are active and not
--                                           expired (the kiosk reads with the
--                                           anon key)
--       "announcements admin all"           active admins may read every row
--                                           and insert, update and delete
--   * grants: anon may only select; authenticated may select, insert, update
--     and delete, still limited by the policies above
--
-- Columns, and who uses them:
--   id          uuid         admin app (update and delete by id), kiosk
--   title       text         admin app (required), kiosk (no title = hidden)
--   body        text         admin app, kiosk. Null when left empty
--   type        text         admin app: general, event, maintenance or
--                            emergency (an unknown stored value is kept).
--                            Kiosk: 'emergency' shows the banner in red
--   is_active   boolean      admin app (toggle, "Expire old"), kiosk filter
--   expires_at  timestamptz  admin app, kiosk (hidden after this time). Null
--                            = never expires
--   created_at  timestamptz  admin app and kiosk: newest first
--   updated_at  timestamptz  admin app writes it on every update
--
-- Undo:
--   Policies, trigger and grants only (keeps the rows):
--     drop policy if exists "announcements public read active"
--       on public.announcements;
--     drop policy if exists "announcements admin all" on public.announcements;
--     drop trigger if exists announcements_touch on public.announcements;
--     drop function if exists public.touch_announcement();
--     alter table public.announcements disable row level security;
--   Everything, rows included (cannot be undone):
--     drop table if exists public.announcements cascade;
--     drop function if exists public.touch_announcement();
-- ===========================================================================

create table if not exists public.announcements (
  id         uuid primary key default gen_random_uuid(),
  title      text not null,
  body       text,
  type       text default 'general',
  is_active  boolean not null default true,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- The table may already exist without some of these columns.
alter table public.announcements add column if not exists title      text;
alter table public.announcements add column if not exists body       text;
alter table public.announcements add column if not exists type       text default 'general';
alter table public.announcements add column if not exists is_active  boolean default true;
alter table public.announcements add column if not exists expires_at timestamptz;
alter table public.announcements add column if not exists created_at timestamptz default now();
alter table public.announcements add column if not exists updated_at timestamptz default now();

-- Both apps list newest first.
create index if not exists announcements_created_at_idx
  on public.announcements (created_at desc);

-- Keeps updated_at right whichever client writes.
create or replace function public.touch_announcement()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists announcements_touch on public.announcements;
create trigger announcements_touch
  before update on public.announcements
  for each row execute function public.touch_announcement();

-- Row Level Security. Policies add up: the kiosk's
-- kiosk_announcements_read.sql adds the same "active, not expired" read for
-- anon, and admins see every row through the admin policy.
alter table public.announcements enable row level security;

revoke insert, update, delete, truncate on public.announcements from anon;
grant select on public.announcements to anon;
grant select, insert, update, delete on public.announcements to authenticated;

drop policy if exists "announcements public read active"
  on public.announcements;
create policy "announcements public read active"
  on public.announcements
  for select
  to anon, authenticated
  using (
    is_active = true
    and (expires_at is null or expires_at > now())
  );

drop policy if exists "announcements admin all" on public.announcements;
create policy "announcements admin all"
  on public.announcements
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Make the table visible to PostgREST immediately.
notify pgrst, 'reload schema';
