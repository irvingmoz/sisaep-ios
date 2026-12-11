# Funciones de SISAEP en iOS

Referencia de esta adaptación. Android 1.25.2 (compilación 41). Las aplicaciones comparten Supabase y los permisos del servidor.

| Módulo | Disponible en iOS |
| --- | --- |
| Acceso | Inicio de sesión, prerregistro con Turnstile, consulta y corrección de solicitudes, activación y reenvío, recuperación por código. |
| Inicio y agenda | Noticias recientes, avisos, calendario escolar, horario por fecha, eventos personales y actividad de clase. |
| Materias | Alta libre de alumno, alta docente por oferta o captura manual, lista de alumnos, cambio de nombre, archivo y eliminación. |
| Asistencia | QR fijo y dinámico, sustitución del QR fijo docente, lectura por cámara, capturas pendientes por cuenta y reporte CSV. |
| Constancias | Importación de PDF, JPG y PNG, lectura de texto local, revisión del borrador, carga privada del original, historial del dispositivo, confirmación y solicitudes de baja o reversión. |
| Campus | Cursos y tablón, chats directos y grupales, administración de participantes, cierre de conversaciones y recibos de lectura, avisos de clase, tareas, entregas, revisiones, calificaciones, adjuntos privados y notificaciones dentro de la app. |
| Cuenta | Perfil, tema, cambio de contraseña, consulta y cierre de otras sesiones. |
| Administración | Publicación de avisos de plantel y consulta de auditoría, mensajes y sesiones según el rol del servidor. |
| Sin conexión | Los mensajes y eventos personales se guardan por cuenta y se reintentan al recuperar conexión con la app abierta. Las capturas de asistencia quedan disponibles para reenvío. |

## Pendiente de equivalencia completa

- Notificaciones push en iPhone. El servidor actual envía mediante FCM para Android. Hace falta habilitar APNs para el identificador de iOS, registrar los dispositivos y validar el envío con un iPhone firmado.
- Sincronización en segundo plano y caché de lectura de Android para horarios, cursos, adjuntos y borradores de constancia.
- Edición de bloques de horarios existentes, exportaciones de calificaciones y auditoría, y revisión administrativa de conversaciones restringidas.
- Lectura estructurada de materias y horarios desde constancias. iOS extrae el texto, permite revisarlo y envía el borrador capturado para el cotejo del servidor.
- Cambios de idioma dentro de la app, recursos multimedia de la portada de Android y enlaces externos de notificaciones.

## Pruebas en Xcode

Compila el esquema `SISAEP` para iOS 17 o posterior. Usa cuentas autorizadas de alumno y docente para probar la inscripción, una asistencia válida y rechazada, una entrega y su revisión. Para la cámara, usa un iPhone compatible con el lector de códigos. Para la cola, guarda un evento o un mensaje sin conexión y vuelve a conectar el dispositivo con la app abierta.
