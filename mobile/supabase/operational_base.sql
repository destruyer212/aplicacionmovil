-- Geocerca "base operativa": un solo registro (id = 1).
-- Ejecutar en Supabase SQL Editor.
-- El admin define centro y radio desde la app; los trabajadores leen para notificar entradas/salidas.

create table if not exists public.operational_base (
  id int primary key check (id = 1),
  name text not null default 'Base operativa',
  enabled boolean not null default false,
  latitude double precision,
  longitude double precision,
  radius_meters double precision not null default 150,
  updated_at timestamptz not null default now(),
  constraint operational_base_radius_positive check (radius_meters > 0),
  constraint operational_base_coords_when_enabled check (
    not enabled or (latitude is not null and longitude is not null)
  )
);

insert into public.operational_base (id, enabled, radius_meters, name)
values (1, false, 150, 'Base operativa')
on conflict (id) do nothing;

alter table public.operational_base enable row level security;

drop policy if exists "operational_base_select_authenticated" on public.operational_base;
create policy "operational_base_select_authenticated"
on public.operational_base
for select
to authenticated
using (true);

drop policy if exists "operational_base_admin_insert" on public.operational_base;
create policy "operational_base_admin_insert"
on public.operational_base
for insert
to authenticated
with check ((auth.jwt() -> 'user_metadata' ->> 'role') = 'admin');

drop policy if exists "operational_base_admin_update" on public.operational_base;
create policy "operational_base_admin_update"
on public.operational_base
for update
to authenticated
using ((auth.jwt() -> 'user_metadata' ->> 'role') = 'admin')
with check ((auth.jwt() -> 'user_metadata' ->> 'role') = 'admin');

drop policy if exists "operational_base_admin_delete" on public.operational_base;
create policy "operational_base_admin_delete"
on public.operational_base
for delete
to authenticated
using ((auth.jwt() -> 'user_metadata' ->> 'role') = 'admin');
