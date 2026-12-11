# SISAEP para iPhone y iPad

Port nativo de SISAEP a SwiftUI. Este repositorio contiene solo el proyecto iOS y su documentación pública; no copia el proyecto Android, SQL, cuentas de prueba, secretos ni archivos internos.

## Abrir

1. Abre `SISAEP.xcodeproj` con Xcode en macOS.
2. Ejecuta el esquema `SISAEP` en un simulador o iPhone.

Las compilaciones Debug y Release usan el mismo proyecto de Supabase que Android y el panel administrativo. Puedes iniciar sesión con tu cuenta existente de SISAEP. La configuración compartida está en `Config/Supabase.xcconfig` y usa una clave publicable para la app.

La app usa el SDK oficial `supabase-swift` 2.x. Las sesiones se guardan mediante el almacenamiento seguro del SDK. El backend de producción no se cambia desde este proyecto.

Para usar un proyecto de pruebas, puedes sobrescribir estos valores en `Config/Development.local.xcconfig` o `Config/Release.local.xcconfig`. Git ignora ambos archivos. Usa la clave publicable del proyecto de pruebas.

```xcconfig
SISAEP_SUPABASE_HOST = TU-PROYECTO.supabase.co
SISAEP_SUPABASE_PUBLISHABLE_KEY = sb_publishable_...
```

## Funciones de iOS

El proyecto usa el mismo acceso, calendario y datos académicos que Android. Incluye prerregistro, agenda, alta de materias, asistencia por QR, importación de constancias, Campus, perfil y operaciones pendientes por cuenta.

Consulta [PORTABILIDAD.md](PORTABILIDAD.md) para ver las funciones disponibles, las diferencias con Android 1.25.2 y cómo probarlas en Xcode.

## Requisitos de compilación

Xcode y macOS son necesarios para compilar, usar el simulador y firmar. Antes de distribuir por TestFlight también se requieren los identificadores, certificados y configuración de Apple Developer.

GitHub Actions está configurado para compilar en macOS al subir cambios. En un repositorio público, el runner macOS estándar de GitHub Actions es gratuito. El flujo compila la app sin firmarla; no publica builds a TestFlight.

