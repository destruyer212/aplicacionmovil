# Aplicacion movil + backend (Flutter + Node)

Este proyecto queda preparado para:
- App movil en Flutter (Android APK primero, luego Play Store / App Store).
- Backend API en Node.js con Express.

## Estructura

- `backend/`: API Node.
- `mobile/`: app Flutter (pendiente de generar con `flutter create` cuando Flutter este instalado).

## Backend Node (ya listo)

### Requisitos
- Node.js 20+

### Ejecutar backend

```bash
cd backend
copy .env.example .env
npm run dev
```

Endpoints de prueba:
- `GET /`
- `GET /api/health`

## Flutter (siguiente paso)

En este equipo no se encontro el comando `flutter`, por eso no se pudo generar automaticamente el proyecto Flutter todavia.

Cuando instales Flutter, ejecuta:

```bash
cd c:\SpringProjectsnew\aplicacionmovil
flutter create mobile --overwrite
cd mobile
flutter run
```

## Generar APK release

```bash
cd mobile
flutter build apk --release
```

Salida:
- `mobile/build/app/outputs/flutter-apk/app-release.apk`

## Publicar a Play Store / App Store (resumen)

1. Configurar nombre, icono, paquete, version.
2. Firmar app Android (`keystore`) y generar `AAB`:
   - `flutter build appbundle --release`
3. Subir `AAB` a Google Play Console.
4. Para iOS, abrir proyecto en Xcode, configurar certificados y subir a App Store Connect.
