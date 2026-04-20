-- Ejecutar en Supabase SQL Editor

create table if not exists public.worker_locations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  latitude double precision not null,
  longitude double precision not null,
  is_tracking boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.worker_locations enable row level security;
alter table public.worker_locations replica identity full;

-- Realtime en updates/inserts
alter publication supabase_realtime add table public.worker_locations;

-- Solo admin puede leer ubicaciones
drop policy if exists "admin_select_worker_locations" on public.worker_locations;
create policy "admin_select_worker_locations"
on public.worker_locations
for select
to authenticated
using ((auth.jwt() -> 'user_metadata' ->> 'role') = 'admin');

-- El trabajador solo puede insertar su propia fila
drop policy if exists "worker_insert_own_location" on public.worker_locations;
create policy "worker_insert_own_location"
on public.worker_locations
for insert
to authenticated
with check (auth.uid() = user_id);

-- El trabajador solo puede actualizar su propia fila
drop policy if exists "worker_update_own_location" on public.worker_locations;
create policy "worker_update_own_location"
on public.worker_locations
for update
to authenticated
using (auth.uid() = user_id)
with check (auth.uid() = user_id);
