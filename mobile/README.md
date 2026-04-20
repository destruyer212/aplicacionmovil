# App movil (Flutter)

Base inicial para control de personal en tiempo real con roles:
- `admin`: visualiza ubicaciones del personal.
- `worker`: comparte su ubicacion.

## Estructura base Supabase

- `lib/core/config/supabase_config.dart`: lee variables de entorno.
- `lib/core/services/supabase_service.dart`: inicializa cliente Supabase.
- `lib/features/auth/data/auth_repository.dart`: login con Supabase Auth.
- `lib/features/auth/domain/user_role.dart`: enum de roles.
- `lib/features/auth/presentation/login_screen.dart`: pantalla de inicio.
- `lib/features/location/data/location_repository.dart`: stream y upsert de ubicaciones.
- `lib/features/location/domain/worker_location.dart`: modelo de ubicacion.
- `supabase/schema.sql`: tabla y politicas RLS para tiempo real.

## Ejecutar en modo base (sin Supabase)

```bash
flutter run
```

## Ejecutar con Supabase

```bash
flutter run --dart-define=SUPABASE_URL=TU_URL --dart-define=SUPABASE_PUBLISHABLE_KEY=TU_SB_PUBLISHABLE_KEY
```

Tambien soporta la variable antigua:

```bash
flutter run --dart-define=SUPABASE_URL=TU_URL --dart-define=SUPABASE_ANON_KEY=TU_ANON_KEY
```

## Configurar tabla en Supabase

1. Abrir `SQL Editor` en Supabase.
2. Copiar contenido de `supabase/schema.sql`.
3. Ejecutar script.

Esto crea:
- tabla `public.worker_locations`
- politicas para que solo `admin` lea
- politicas para que cada trabajador escriba solo su propia ubicacion
- realtime para stream en el panel administrador

## Recomendacion para roles

Guardar el rol en `user_metadata.role` con valores:
- `admin`
- `worker`

Si el usuario no tiene rol en metadata, la app usa el rol seleccionado en el login como fallback.

## Seguimiento GPS (trabajador)

- El trabajador activa el switch de seguimiento.
- La app pide permiso de ubicacion.
- Se envia ubicacion inmediatamente y luego cada 20 segundos.
- El administrador ve el listado en vivo por `stream`.
