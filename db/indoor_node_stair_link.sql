-- ===========================================================================
-- Stairs links between floors (admin app floor plan editor, node dialog).
-- Run in the Supabase SQL editor. Safe to re-run.
--
-- README step 35: after db/indoor_nodes_stair_group.sql (step 6), and before
-- db/admin_lockdown.sql, which always runs last. This file adds columns
-- only: no policies, so it does not undo the lockdown and needs no re-run
-- of it.
--
--   stair_direction     'up' or 'down': which way a stairs node goes from
--                       its floor. Null for every other node.
--   stair_link_node_id  the stairs node it leads to on the next floor. An
--                       'up' node links to a 'down' node on the floor above,
--                       and each points at the other. The editor also gives
--                       both the same stair_group, which is what the user
--                       app's routing matches floors by.
--
-- Deleting a node clears the link on the node that pointed at it. The
-- foreign key needs indoor_nodes.id to be a primary key: if this fails with
-- "no unique constraint matching given keys", that table's id isn't one.
--
-- Until this has run, saving a stairs link fails with a message naming this
-- file; the editor's other saves work without it.
-- ===========================================================================

alter table public.indoor_nodes
  add column if not exists stair_direction text;

alter table public.indoor_nodes
  add column if not exists stair_link_node_id text;

-- Constraints are dropped first so a re-run does not fail on them.
alter table public.indoor_nodes
  drop constraint if exists indoor_nodes_stair_direction_check;
alter table public.indoor_nodes
  add constraint indoor_nodes_stair_direction_check
  check (stair_direction is null or stair_direction in ('up', 'down'));

alter table public.indoor_nodes
  drop constraint if exists indoor_nodes_stair_link_not_self;
alter table public.indoor_nodes
  add constraint indoor_nodes_stair_link_not_self
  check (stair_link_node_id is null or stair_link_node_id <> id);

alter table public.indoor_nodes
  drop constraint if exists indoor_nodes_stair_link_node_id_fkey;
alter table public.indoor_nodes
  add constraint indoor_nodes_stair_link_node_id_fkey
  foreign key (stair_link_node_id) references public.indoor_nodes (id)
  on delete set null;

create index if not exists indoor_nodes_stair_link_node_id_idx
  on public.indoor_nodes (stair_link_node_id)
  where stair_link_node_id is not null;
