# Decisiones tomadas sin el propietario

Cada entrada: qué se decidió, alternativas y por qué. Si contradice `docs/ARCHITECTURE.md`, manda la arquitectura y se anota aquí.

## D-A1 — Windows en una ventana del escritorio, no arranque directo (2026-12-05)

- **Decidido:** en el Ubuntu del disco interno, Windows se abre en una ventana (`escritorio.sh`), no en tty1 a pantalla completa (`arranque-directo.sh`).
- **Alternativas:** arranque directo a Windows con cage (lo que hace el SSD externo).
- **Motivo:** el arranque directo quita el escritorio de Ubuntu, que es desde donde se desarrolla y se recupera el equipo. Es reversible: `arranque-directo.sh` sigue en el repo.

## D-A2 — Segunda escritura de los límites a 3 s, constante en el código (2026-12-05)

- **Decidido:** `LIMITS_SETTLE_MS = 3000` en `services/genesis-hwmgr/src/service.rs`.
- **Alternativas:** campo en el perfil de hardware (`configs/hardware/*.json`); esperar dentro de la petición; vigilar `platform_profile`.
- **Motivo:** medido en un solo modelo (2 s bastan, 1 s no). Un campo del perfil obliga a cambiar el esquema y la validación; se hará cuando haya un segundo modelo. Esperar dentro de la petición bloquearía el servidor.

## D-A3 — Identidad de los commits (2026-12-05)

- **Decidido:** `user.name` y `user.email` del repositorio local con el correo oculto de GitHub del propietario, el mismo de los commits anteriores.
- **Motivo:** el repositorio es público; el encargo lo exige.

## D-A4 — Principio rector: todo dentro de Windows, como una Xbox (2026-12-05)
- **Petición del propietario (literal en esencia):** que todo esté conectado con Windows, como el sistema de una Xbox, sin que parezca nunca que se cambia de sistema operativo.
- **Qué implica:** el usuario solo ve su Windows. El navegador aislado y los juegos en el Windows con la RTX aparecen como ventanas/apps de ese Windows (lanzador en Inicio, ventana testigo), con el borde de color como única señal de dominio. Ubuntu es solo el compositor y el gestor; ni GNOME ni sway se ven en el producto.
- **Consecuencia ahora:** el marco con sway anidado de la Fase 1 y la ventana de QEMU en GNOME son andamios de prueba. La Fase 2 (compositor) y la Fase 3 (agente de Windows) son las que cumplen el principio, y se priorizan sobre extras.

## D-A5 — Google Chrome del repositorio oficial de Google en la plantilla (2026-12-05)
El propietario vio Chromium y esperaba Chrome. El acceso de Inicio se llama «Chrome (aislado)».
- Se instala `google-chrome-stable` desde `dl.google.com`, la fuente oficial.
- La clave de firma se comprueba contra la huella publicada por Google.
- Chrome no se redistribuye: la plantilla se genera en cada equipo y no entra en el repositorio.
- Alternativa descartada: llamarlo «Navegador (aislado)» y seguir con Chromium. Contradice lo que pide el propietario.

## D-A6 — La barra de título es la de Windows (2026-12-05)
Chrome dentro del marco no podía minimizarse ni maximizarse.
- En vez de inventar controles en el anfitrión, la ventana testigo pasa a ser una ventana normal de Windows con su barra.
- El anfitrión pone el dominio sobre su área de cliente (`window_moved`).
- Mover, maximizar, Snap, minimizar y cerrar son los de Windows. Es el principio D-A4: nunca parece que cambias de sistema.
- El agente solo manda rectángulos. El anfitrión los recorta a la pantalla y aplica un mínimo de 64×64.

## D-A7 — Sesión de reserva (2026-12-05)
Arrancar la VM al pulsar tardaba demasiado.
- `genesis-lanzador` mantiene una VM ya arrancada, con Chrome abierto y el marco oculto.
- Al pulsar la muestra (0,2 s medidos) y prepara la siguiente 20 s después.
- Coste: 2 GiB de RAM mientras Windows está abierto. Se quita con `--sin-reserva`.
- Cada sesión sigue siendo desechable: la reserva no se reutiliza después de mostrarse.

## D-A8 — vsock síncrono en Windows (2026-12-05)
`viosocklib` no admite E/S solapada [MEDIDO].
- Se conecta con `Socket.Connect` y se lee y escribe con `SocketSyncStream`, que hace llamadas síncronas en hilos del grupo.
- Vale también para G-Helper, que usa el mismo transporte.
- El agente solo recurre al TCP de laboratorio si vsock falla, y lo deja anotado en su registro.

## D-A9 — Fases 2 y 3 en la rama fase-3-windows (2026-12-05)
El compositor (`genesis-shell`, Fase 2) y el agente (Fase 3) se han hecho y probado juntos: el uno sin el otro no se puede probar de extremo a extremo. Van en la rama `fase-3-windows` en vez de en una `fase-2-shell` aparte.

## D-A10 — Descargas: cuarentena en el anfitrión y nada a Windows (2026-12-05)
- Las descargas se recogen por el agente de QEMU. No hay carpeta compartida: una carpeta compartida daría a la VM una vía de escritura en el anfitrión.
- La copia la lee el anfitrión con límites. Va a una carpeta 0700 del usuario, sin permiso de ejecución.
- Entregar a Windows queda para un canal con aprobación del usuario (PENDIENTE). Así no hay ningún camino automático de Internet a Windows.
- El cliente del agente conecta y suelta en cada revisión, porque el agente de QEMU solo atiende a uno a la vez.

## D-A11 — Las descargas entran en Windows por el canal de sesión y con los permisos del usuario (2026-12-05)
- **Opción descartada: copiar con el agente de QEMU de Windows.** Escribe como SYSTEM. Un programa del usuario podría cambiar `Descargas` por una unión de directorios hacia `C:\Windows\System32`, y SYSTEM escribiría allí un fichero con un nombre que eligió una web. Sería una escalada de privilegios.
- **Elegida.** Tras el «Guardar» del usuario, el lanzador manda el fichero en trozos de 45 KiB por `genesis.sesion/v1`, con el canal acotado a 32 mensajes. El agente lo escribe como el usuario.
  - Antes de dejarlo comprueba el orden, el tamaño y el SHA-256 anunciados por el anfitrión.
  - Le pone la marca de la Web (`ZoneId=3`).
- **Antivirus.** ClamAV si está instalado. Lo infectado no se ofrece. Lo que no se ha podido analizar se ofrece, pero marcado como «no analizada», y decide el usuario: es la opción reversible, porque el fichero sigue en la cuarentena.
- El aviso no quita el foco (`ShowWithoutActivation`): no interrumpe lo que hace el usuario.

## D-A12 — Orden de apilado: el testigo dice si está tapado y el anfitrión esconde el marco (2026-12-05)
- **Problema.** El marco del dominio está siempre por encima de la ventana de QEMU. Una ventana de Windows que pasa al frente (el Bloc de notas, el menú Inicio) quedaba debajo de Chrome.
- **Solución.**
  - El testigo mira cada 250 ms las ventanas que tiene encima en el orden de Windows. Cuenta como tapado si lo pisa la ventana de delante, o si cualquier ventana visible le tapa al menos un 10 %.
  - No cuentan las ventanas encubiertas (DWM), los otros testigos ni los solapes pequeños: descripciones emergentes o el aviso de descargas en una esquina.
  - Cuando cambia, manda `covered` o `uncovered`. El anfitrión lleva el marco al scratchpad o lo saca, sin quitar el foco a Windows.
- **Por qué no recortar.** sway no puede recortar una ventana. Esconderla entera es lo seguro: nunca tapa a Windows. Mientras tanto se ve el testigo (nombre y color del dominio).
- `scratchpad show` alterna (si el marco ya se ve, lo esconde) y el criterio `workspace=__i3_scratch` no encuentra las ventanas escondidas. Por eso el lanzador consulta `visible` en el árbol de sway antes de cada orden.
- **Detalle de la prueba.** Una ventana abierta por un proceso en segundo plano (tarea programada) no pasa al frente: Windows la deja detrás de la activa, y no tapar a Chrome es lo correcto. La prueba abre el Bloc de notas desde Inicio con el teclado, como un usuario.
