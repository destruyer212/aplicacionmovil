-- Ejecutar en Supabase SQL Editor

create table if not exists public.admin_device_tokens (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  fcm_token text not null unique,
  platform text,
  updated_at timestamptz not null default now()
);

create index if not exists idx_admin_device_tokens_user_id
  on public.admin_device_tokens(user_id);

alter table public.admin_device_tokens enable row level security;

-- Solo administradores autenticados pueden gestionar sus tokens.
drop policy if exists "admin_manage_own_tokens" on public.admin_device_tokens;
create policy "admin_manage_own_tokens"
on public.admin_device_tokens
for all
to authenticated
using (
  auth.uid() = user_id
  and (auth.jwt() -> 'user_metadata' ->> 'role') = 'admin'
)
with check (
  auth.uid() = user_id
  and (auth.jwt() -> 'user_metadata' ->> 'role') = 'admin'
);
