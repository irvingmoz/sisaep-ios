# Inventario de portabilidad Android → iOS

La app Android sigue siendo la referencia funcional. La migración se hará por módulos y compartirá el mismo backend Supabase. No se duplican tablas ni se relajan las políticas del servidor.

## Incluido en esta primera base

- [x] Inicio de sesión y restauración de sesión.
- [x] Solicitud de recuperación por correo y cambio usando código de recuperación.
- [x] Navegación iPhone/iPad.
- [x] Consulta de grupos vigentes para alta de alumno.
- [x] Alta voluntaria validada por el servidor; conserva el resultado `REQUIERE_CONSTANCIA`.
- [ ] Alta de alumno desde prerregistro con Turnstile.
- [ ] Activación de cuenta y flujo completo de perfil.

## Pendiente de portar

- [ ] Inicio, noticias, avisos y calendario escolar.
- [ ] Agenda académica, calendario de eventos y cola sin conexión.
- [ ] Clases, catálogo, horarios y alta docente desde oferta.
- [ ] QR de asistencia: generar fijo o dinámico, escanear, revocar y reportar.
- [ ] Validación de asistencia con horario vigente y conciliación de capturas pendientes.
- [ ] Constancias: importar PDF/QR, OCR, revisión de borrador, envío, historial y bajas/reversiones.
- [ ] Campus: cursos, tablón, anuncios, tareas, entregas, calificaciones y archivos privados.
- [ ] Campus: chats directos/grupales, recibos de lectura, notificaciones y auditoría autorizada.
- [ ] Perfil, idiomas, tema, sesiones, privacidad y cierre de sesión.
- [ ] Persistencia local segura y sincronización por cuenta en segundo plano.
- [ ] APNs y enlaces profundos de autenticación.

## Paridad del alta libre

Los alumnos mantienen la opción de dar de alta sus propias materias. iOS consulta los grupos vigentes con `sisaep_grupos_para_alta` y solicita la inscripción con `sisaep_alta_materia_alumno(p_grupo, p_version)`. No se usa una inserción directa en tablas. Así se respetan las 35 ofertas vigentes configuradas por la escuela y la validación de padrón/alta libre del servidor.

