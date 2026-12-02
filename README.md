# SISAEP para iPhone y iPad

Port nativo de SISAEP a SwiftUI. Este repositorio contiene solo el proyecto iOS y su documentación pública; no copia el proyecto Android, SQL, cuentas de prueba, secretos ni archivos internos.

## Abrir

1. Abre `SISAEP.xcodeproj` con Xcode en macOS.
2. Crea `Config/Development.local.xcconfig` a partir del ejemplo incluido abajo y pon ahí `SISAEP_SUPABASE_URL` y `SISAEP_SUPABASE_PUBLISHABLE_KEY`. No uses una `service_role` key.
3. Ejecuta el esquema `SISAEP` en un simulador o iPhone.

La app usa el SDK oficial `supabase-swift` 2.x. Las sesiones se guardan mediante el almacenamiento seguro del SDK. El backend de producción no se cambia desde este proyecto.

Ejemplo local (este archivo no se sube a Git):

```xcconfig
SISAEP_SUPABASE_URL = https://TU-PROYECTO.supabase.co
SISAEP_SUPABASE_PUBLISHABLE_KEY = TU_LLAVE_PUBLICA
```

## Estado de portabilidad

Esta es la base inicial de la versión iOS, no una declaración de paridad completa. Ya incluye acceso con Supabase, recuperación por código, navegación nativa y el flujo de alta voluntaria de materias que conserva las reglas del servidor (`sisaep_grupos_para_alta` y `sisaep_alta_materia_alumno`). La función RPC decide si el alumno puede inscribirse por padrón o por alta libre habilitada.

El inventario de funciones a portar está en [`PORTABILIDAD.md`](PORTABILIDAD.md). Los módulos que aún no se han adaptado aparecen identificados dentro de la app.

## Requisitos de compilación

Xcode y macOS son necesarios para compilar, usar el simulador y firmar. Este entorno Windows no puede validar el binario iOS. Antes de distribuir por TestFlight también se requieren los identificadores, certificados y configuración de Apple Developer.

GitHub Actions está configurado para compilar en macOS al subir cambios. En un repositorio público, el runner macOS estándar de GitHub Actions es gratuito. El flujo compila la app sin firmarla; no publica builds a TestFlight.

