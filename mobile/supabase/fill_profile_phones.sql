-- Ejecutar en Supabase SQL Editor
-- Completa el campo phone en public.profiles.

-- 1) Asignaciones manuales para usuarios conocidos
update public.profiles
set phone = case
  when lower(email) = 'admin@empresa.com' then '+51911111001'
  when lower(email) = 'trabajador1@empresa.com' then '+51911111002'
  when lower(email) = 'trabajador2@empresa.com' then '+51911111003'
  when lower(email) = 'trabajador@empresa.com' then '+51911111004'
  else phone
end
where coalesce(trim(phone), '') = '';

-- 2) Para cualquier otro perfil sin phone:
-- genera un telefono base de 9 digitos y lo formatea con +51.
with pending as (
  select
    id,
    row_number() over (order by email, id) as rn
  from public.profiles
  where coalesce(trim(phone), '') = ''
)
update public.profiles p
set phone = '+519' || lpad((10000000 + pending.rn)::text, 8, '0')
from pending
where p.id = pending.id;

-- 3) Verificacion rapida
select id, email, full_name, phone
from public.profiles
order by email;
