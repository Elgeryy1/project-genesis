# WINDOWS_INTEGRATION — agente de Windows, ventanas, lanzador y G-Helper

Documento de diseño de la integración con Windows 11 (encargo §5 capa 5, §7, §8.1). Especifica el agente de Windows (lado invitado de **C1**), la tubería con nombre hacia el fork de G-Helper (**C8**) y lo que debe hacer el invitado al suspender, apagar y entrar en modo juego. El lado del anfitrión de C1 está en `SECURE_BROKER.md`; la experiencia completa, en `USER_EXPERIENCE.md`; el fork de G-Helper en detalle, en `GHELPER_INTEGRATION.md`.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito

Que el usuario vea Windows 11 real y que las aplicaciones de otros dominios se comporten como si fueran de Windows (barra de tareas, Alt+Tab, minimizar, cerrar), **sin convertir Windows en autoridad de seguridad** (encargo §5 capa 5). Windows es la cara; el anfitrión decide (ARCHITECTURE §1).

## 2. Componentes en el invitado

| Componente | Proceso | Cuenta | Responsabilidad |
|---|---|---|---|
| Servicio del agente | Servicio de Windows (.NET, ADR-0003) | Cuenta de servicio sin derechos de administrador en uso normal (ARCHITECTURE §7) | Única conexión vsock con el broker (C1); latido; servidor de la tubería de G-Helper (C8); reenvío de eventos del anfitrión |
| Aplicación de sesión | Proceso en la sesión del usuario | Usuario | Ventanas testigo, lanzador, icono de notificación, arrastrar y soltar, seguimiento del primer plano |
| Fork de G-Helper | Aplicación de G-Helper con el transporte virtualizado | Usuario | Misma interfaz; habla con el servicio del agente por C8 |

El servicio y la aplicación de sesión se comunican por otra tubería con nombre local con la misma protección que C8 (§9). Una sola conexión vsock por arranque simplifica la identidad (`SECURE_BROKER.md` §4) **[INF]**.

### 2.1 Lo que el agente NO hace

- No decide nada que cruce una frontera: pide y el broker decide.
- No muestra confirmaciones de seguridad: las dibuja el anfitrión (ARCHITECTURE §6). Si una ventana de Windows pide confirmar algo «de Genesis», es falsa (`USER_EXPERIENCE.md` §5).
- No guarda secretos ni credenciales de otros dominios.
- No recibe los píxeles ni el teclado de Work ni de Vault (ARCHITECTURE §6).
- No es necesario para que el anfitrión funcione: si el agente cae o Windows está comprometido, el anfitrión, los otros dominios y la SAK siguen funcionando.

## 3. Conexión con el broker (lado invitado de C1)

| Aspecto | Valor |
|---|---|
| Transporte | vsock con el controlador `viosock` de virtio-win, en vista previa **[DOC, vía investigación A]** (ADR-0005). Respaldo: puerto serie virtio |
| Destino | CID 2 (anfitrión), puerto del broker |
| Token | Cadena OEM de SMBIOS del arranque, leída con `GetSystemFirmwareTable` **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-getsystemfirmwaretable |
| Primera trama | `Hello{token, agent_version}` |
| Trama | Igual que `genesis-common`: longitud `u32` big-endian + JSON ≤ 64 KiB. El analizador de C# debe aplicar los mismos límites que `read_frame` |
| Reconexión | Con espera creciente; nuevo `Hello` |

Operaciones que usa el agente: las de `SECURE_BROKER.md` §5 permitidas a Personal.

## 4. Ventanas testigo (EXP-4)

### 4.1 Idea

Las ventanas de Work (y de los demás dominios Linux) las dibuja el compositor del anfitrión **encima** de la imagen de Windows. Windows nunca recibe sus píxeles. Para que aparezcan en la barra de tareas y en Alt+Tab, el agente crea en Windows una **ventana testigo** por cada ventana externa: una ventana real de Windows, sin el contenido real, que el anfitrión cubre con la ventana verdadera.

```
  Pantalla (la compone el anfitrión)
  ┌───────────────────────────────────────────┐
  │ Imagen de Windows (Personal)              │
  │   ┌─────────────────────┐                 │
  │   │ ventana testigo     │◄── existe en Windows: barra de tareas,
  │   │ (sin contenido real)│    Alt+Tab, destino de soltar
  │   └─────────────────────┘                 │
  │   ┌═════════════════════┐                 │
  │   ║ VS Code (Work)      ║◄── la dibuja el anfitrión encima, con
  │   ║ borde de Work       ║    el borde del dominio; recibe el teclado
  │   └═════════════════════┘    directamente del anfitrión
  └───────────────────────────────────────────┘
```

### 4.2 Sincronización

| Evento | Dirección | Cómo |
|---|---|---|
| Ventana nueva en Work | Anfitrión → agente | `genesisd` → broker → agente: crear testigo con id, nombre de aplicación, icono y geometría |
| El usuario pulsa el testigo en la barra de tareas o en Alt+Tab | Agente → anfitrión | Seguimiento del primer plano con `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)` **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwineventhook → `WindowEvent{raise, id}` |
| Minimizar o restaurar el testigo | Agente → anfitrión | `WindowEvent{minimize\|restore, id}` |
| Cerrar el testigo (por ejemplo, «Cerrar ventana» en la barra de tareas) | Agente → anfitrión | `WindowEvent{close, id}`; el anfitrión pide a la aplicación de Work que cierre (puede preguntar si guardar) |
| Mover o redimensionar la ventana real | Anfitrión → agente | El testigo copia la geometría para que el soltar y el orden de ventanas coincidan |
| Ventana cerrada en Work | Anfitrión → agente | Destruir testigo |
| Escritorio virtual de Windows | Agente → anfitrión | El agente consulta si el testigo está en el escritorio actual (`IVirtualDesktopManager`) **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nn-shobjidl_core-ivirtualdesktopmanager y el anfitrión muestra u oculta la ventana real |

Regla de seguridad: **el anfitrión enruta teclado y ratón según su propio orden de ventanas**, no según lo que diga Windows. Un Windows comprometido puede mandar eventos falsos para ocultar o mostrar ventanas de Work (molestia), pero no puede recibir lo que el usuario teclea en una ventana de Work visible, ni dibujar dentro del borde de Work **[INF]**.

### 4.3 Qué se pierde y qué fuga

- **Títulos.** El título de una ventana de Work («contrato_cliente.pdf — Visor») sería información de Work entregada a Windows. Por defecto el testigo muestra solo el nombre de la aplicación y el dominio («VS Code — Work») **[INF]**. Mostrar el título completo es una opción por aplicación.
- **Miniaturas.** Las vistas previas de la barra de tareas y de Alt+Tab del testigo no tienen el contenido real: se ve un icono. Es el precio de que Windows no reciba los píxeles.
- **Accesibilidad.** Un lector de pantalla de Windows no puede leer el contenido de Work (EXP-11). El dominio Linux necesitaría su propia accesibilidad.
- **Escalado.** El anfitrión escala las ventanas de Work al DPI de Windows para que el tamaño sea coherente (EXP-11) **[INF]**.

## 5. Tecnologías de ventanas remotas: revisión

El encargo §7 pide revisar estas vías. Veredictos para la arquitectura de ARCHITECTURE §5 (Windows es el escritorio; el anfitrión compone):

| Tecnología | Qué es | Evidencia clave | Veredicto | Uso en Genesis |
|---|---|---|---|---|
| **Looking Glass** | Copia de la imagen de una GPU asignada a memoria compartida con el anfitrión | B7 estable; con B7 hace falta un monitor o un dummy en la GPU del invitado **[DOC]** https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/requirements.rst. B8-rc1 (2026-11-06) añade IDD, entrada directa y HDR; B8 final no publicada **[DOC]** https://forum.level1techs.com/t/looking-glass-b8-rc1-released/260162. Sin VRR en ninguna versión **[DOC, por ausencia]**. Precedente con una RTX 5070 Laptop en un Framework 16 **[COM]** https://community.frame.work/t/framework-16-gen-2-nvidia-passthrough/79526 | **Adoptado** para el perfil «Juego» en el panel interno, condicionado a GPU-5 | El cliente corre en el anfitrión como proceso sin privilegios dentro de la sesión de `genesis-shell`; analiza datos que escribe el invitado, así que va confinado **[INF]**. Su portapapeles se desactiva (§6) |
| **RDP / RAIL (RemoteApp)** | Escritorio remoto; RAIL integra ventanas sueltas de aplicaciones remotas | Especificación MS-RDPERP **[DOC]** https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdperp/. 30 fps por defecto; 60 con `DWMFRAMEINTERVAL` **[DOC]** https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/frame-rate-limited-to-30-fps. No sirve para 120 Hz **[INF]** | **No adoptado** para el escritorio ni para juegos | Candidato futuro para mostrar aplicaciones de un Disposable con Windows, con el cliente FreeRDP en el anfitrión, confinado y sin redirección de portapapeles ni de unidades **[INF]** |
| **WinApps** | Aplicaciones de Windows en un escritorio Linux por RemoteApp | Proyecto comunitario; licencia AGPL-3.0 **[PREV]** https://github.com/winapps-org/winapps | **Descartado** como mecanismo: resuelve la dirección contraria (nuestro escritorio es Windows) | Referencia de configuración de RAIL |
| **waypipe** | Proxy del protocolo Wayland entre máquinas | Admite vsock con `--vsock` **[DOC]** https://man.archlinux.org/man/waypipe.1.en. Ghaf lo usa sobre vsock, marcado «for test and demo purpose only» **[DOC]** https://ghaf.tii.ae/ghaf/overview/features/ | **Candidato principal** para las ventanas de Work, AI (si tiene interfaz) y Disposable Linux | Una instancia por dominio en el anfitrión, sin privilegios y confinada, porque analiza mensajes del invitado **[INF]**. Sin aceleración 3D en el invitado: las aplicaciones dibujan por software; hay que medir el coste (PWR-5) |
| **SPICE** | Protocolo de pantalla, entrada, portapapeles, USB y ficheros de QEMU | Manual oficial **[DOC]** https://www.spice-space.org/spice-user-manual.html | **Uso limitado** | Posible vía para la pantalla del Windows «Personal» (sin GPU física) hacia `genesis-shell`, junto con la pantalla D-Bus de QEMU **[DOC]** https://www.qemu.org/docs/master/interop/dbus-display.html. Portapapeles, transferencia de ficheros y arrastrar de su agente, **desactivados**: saltarían el broker |

La elección de cómo llega la imagen del Windows «Personal» al compositor (SPICE, pantalla D-Bus de QEMU o la IDD de Looking Glass B8 con su modo por software **[DOC, B8-rc1]**) es del Display Manager y depende de PWR-3. Queda como cuestión abierta (§12).

Compositores Wayland: `genesis-shell` es un compositor wlroots adaptado en modo quiosco (ARCHITECTURE §7). Su diseño no es parte de este documento.

## 6. Portapapeles, ficheros y canales paralelos

- Dentro de Windows, el portapapeles es el de Windows.
- Entre dominios, todo pasa por el broker (`SECURE_BROKER.md` §9 y §11). El agente participa así: en origen, cuando el usuario pulsa el atajo de copia global del anfitrión, el anfitrión pide al agente el texto seleccionado (`ClipboardOffer`); en destino, el agente coloca el texto recibido en el portapapeles de Windows.
- Cualquier canal que mueva datos entre invitado y anfitrión **fuera** del broker se desactiva: portapapeles de Looking Glass, agente de SPICE (portapapeles, ficheros, arrastrar), carpetas compartidas, redirección de unidades de RDP **[INF]**.

## 7. Lanzador y asignación de aplicaciones

| Elemento | Diseño |
|---|---|
| Catálogo | Vive en el anfitrión (Application Manager en `genesisd`): `app_id` → dominio → orden de arranque dentro del dominio. Windows no puede ampliarlo |
| Accesos directos | El agente crea en el menú Inicio un acceso por aplicación del catálogo («VS Code (Work)») que ejecuta `genesis-launch.exe <app_id>` |
| Lanzar | `LaunchApp{app_id}` por C1 → broker → `genesisd`: arranca el dominio si hace falta (`DOMAIN_MANAGER.md`) y la aplicación; aparece su ventana y su testigo |
| Abrir un fichero de Windows con una aplicación de otro dominio | Primero `FileOffer` (Personal → Work es hacia arriba: saneado y confirmación), después `LaunchApp` con la referencia del fichero entregado |
| Ficheros dudosos → Disposable | El agente registra «Abrir en Disposable» en el menú contextual del Explorador. Además, por defecto, los ficheros con marca de Internet (`Zone.Identifier`, zona 3) **[DOC]** https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fscc/6e3f7352-d11c-4d76-8c39-2516a9df36e8 se abren en Disposable |
| Juegos | Accesos que llevan al modo juego (`RequestGameMode{enter}`) y después lanzan el juego en el perfil «Juego» (§8.1) |

Sobre la regla de la marca de Internet: es la única decisión que toma Windows, y es correcta porque protege **al propio Windows**. Si Windows está comprometido no la aplicará, pero entonces ya no queda nada en Windows que proteger; los demás dominios siguen protegidos por el broker **[INF]**.

## 8. Energía: apagar, reiniciar, suspender y modo juego

### 8.1 Entrar en modo juego (fase 1)

En la fase 1 **entrar en modo juego reinicia Windows** (ADR-0011). Secuencia propuesta para que el reinicio cueste lo mínimo **[INF, sin medir]**:

1. El usuario abre un juego. El agente envía `RequestGameMode{enter}`.
2. `genesisd` cambia en caliente la acción de reinicio de la VM a `destroy` (`virDomainSetLifecycleAction`) **[DOC]** https://libvirt.org/html/libvirt-libvirt-domain.html#virDomainSetLifecycleAction y, en paralelo, enciende la RTX.
3. El agente ejecuta `shutdown /g /t 0`: reinicio completo que, al volver, reabre las aplicaciones registradas para ello **[DOC]** https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/shutdown.
4. Windows cierra limpio y pide «reiniciar»; libvirt detiene la VM en lugar de reiniciarla.
5. `genesisd` arranca el perfil «Juego» con la RTX (`DOMAIN_MANAGER.md` §6.1). Windows reabre las aplicaciones registradas y el agente lanza el juego pedido.

Solo se reabren las aplicaciones que se registran para reiniciarse; el resto se cierra **[DOC]** misma URL. Lo que no esté guardado en esas aplicaciones puede perderse: por eso el anfitrión muestra un aviso antes del paso 3 con opción de cancelar (`USER_EXPERIENCE.md` §3.3).

Salir del modo juego es lo mismo en sentido inverso.

### 8.2 Ajustes del invitado

| Ajuste | Valor | Motivo |
|---|---|---|
| Inicio rápido (*Fast Startup*) | Desactivado | Con inicio rápido, «apagar» deja el núcleo hibernado; al arrancar con otro perfil de hardware (con o sin RTX) Windows reanudaría ese estado sobre un hardware distinto **[INF]** |
| Suspensión e hibernación por inactividad | Desactivadas | Las decide el anfitrión |
| S3 en el perfil «Personal» | Habilitado en la plantilla (`<pm><suspend-to-mem enabled='yes'/>`) **[DOC]** https://libvirt.org/formatdomain.html#power-management | Para que «Suspender» del menú Inicio funcione (§8.3) |
| S3 en el perfil «Juego» | Deshabilitado | Una VM con un dispositivo asignado no puede suspenderse **[DOC]** https://bugzilla.redhat.com/show_bug.cgi?id=1373805 |
| Hora | Resincronizar al volver de una suspensión del anfitrión | El reloj del invitado salta (§8.4) |

### 8.3 Suspender desde Windows

Encargo §7 y §19: suspender desde Windows y cerrando la tapa.

- **Perfil «Personal»:** «Suspender» en el menú Inicio pone la VM en S3. libvirt emite el evento de suspensión del invitado **[DOC]** API de eventos de libvirt; `genesisd` lo recibe y suspende el anfitrión. Al volver, `genesisd` despierta la VM (`virsh dompmwakeup`) **[DOC]** https://libvirt.org/manpages/virsh.html. Que Windows 11 entre y salga bien de S3 en esta VM no está probado **[INF]**.
- **Perfil «Juego»:** sin S3, «Suspender» no aparece. El agente añade una acción «Suspender» que envía `RequestHostPower{suspend}`. El anfitrión aplica I2: apagar Windows, apagar la RTX y suspender. Es un apagado, y el aviso lo dice.
- **Cerrar la tapa:** lo gestiona el anfitrión, no Windows (§8.4).

### 8.4 Qué hace el invitado cuando el anfitrión suspende

| Perfil | Qué pasa | Qué hace el agente |
|---|---|---|
| «Personal» | La VM sigue «en marcha» y QEMU se congela con el anfitrión **[COM/INF]** (`../research/findings/gpu-virtualization.md` §11) | Al volver, pedir la resincronización de la hora (o el anfitrión la fija con `guest-set-time` del agente de QEMU **[DOC]** https://www.qemu.org/docs/master/interop/qemu-ga-ref.html); avisar a la aplicación de sesión para refrescar testigos |
| «Juego», con cargador | Propuesta: cerrar la tapa solo apaga la pantalla; no se suspende mientras haya un juego en marcha **[INF]** | Nada |
| «Juego», con batería | I2: `genesisd` pide al agente un apagado limpio (`PrepareShutdown{deadline}`), espera, apaga la RTX y suspende | Cerrar Windows. Lo no guardado en el juego se pierde |

No se suspende nunca con la RTX encendida en vfio-pci (`gpu_lease.rs`, `suspend_check`; investigación §11, práctica 4).

### 8.5 Apagar y reiniciar desde Windows

- **Reiniciar** en «Personal»: reinicio de la VM; el anfitrión sigue (STAB-5).
- **Reiniciar** en «Juego»: pasa por la máquina de arrendamiento (`RECOVERY.md` §5.3).
- **Apagar**: la VM se apaga; si no hay otros dominios con trabajo, `genesisd` apaga el equipo (EXP-8). Si los hay (por ejemplo, una tarea de AI en marcha), el anfitrión pregunta.

## 9. Tubería con nombre hacia el fork de G-Helper (C8)

| Aspecto | Diseño | Evidencia |
|---|---|---|
| Nombre | `\\.\pipe\genesis-ghelper` (propuesto) | — |
| Servidor | Servicio del agente | — |
| Cliente | El fork de G-Helper, a través de su transporte virtualizado (`GenesisTransport`), que traduce los identificadores de ASUS a operaciones semánticas con una tabla cerrada | **[DOC/INF]** `../research/findings/ghelper-asus-linux.md` §4.3 |
| ACL | Solo el usuario interactivo y SYSTEM; sin acceso para otros usuarios ni anónimo | **[DOC]** https://learn.microsoft.com/en-us/windows/win32/ipc/named-pipe-security-and-access-rights |
| Remotos | `PIPE_REJECT_REMOTE_CLIENTS` | **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-createnamedpipea |
| Comprobación del cliente | `GetNamedPipeClientProcessId` y ruta firmada del ejecutable, como defensa en profundidad | **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getnamedpipeclientprocessid |
| Trama | Igual que C1: longitud + JSON; operaciones de `genesis.hw/v1` | `api/hardware/genesis.hw.v1.schema.json`; `HARDWARE_API.md` |
| Reenvío | El agente envuelve cada operación en `Hw{op, params}` hacia el broker; el broker adjunta el dominio verificado y la pasa a `genesis-hwmgr` (C2), que vuelve a validarlo todo | ARCHITECTURE §7 |
| Eventos | Teclas de función y cambios de estado del hardware: anfitrión → broker → agente → fork (GH-21, API v1.1 diseñada) | `PRODUCT_REQUIREMENTS.md` GH-21 |

**La tubería no es una frontera de seguridad.** Cualquier proceso del Windows puede hablar con el broker por vsock y pedir las mismas operaciones, porque el principal es el dominio (`SECURE_BROKER.md` §4.2). La autoridad es `genesis-hwmgr`, que limita valores, frecuencia y permisos por dominio (`genesis-hwmgr/src/policy.rs`, `allowed`). La ACL solo evita que otro usuario del mismo Windows use el canal por accidente.

La investigación de G-Helper proponía que el fork hablara vsock directamente (`ghelper-asus-linux.md` §4.3, capa 2). ARCHITECTURE eligió pasar por el agente (C8): una sola conexión vsock por arranque y un único sitio que mantener. No cambia la seguridad, porque la autoridad sigue en el anfitrión.

Qué ve G-Helper según el perfil:

- «Personal» sin RTX: las funciones de la dGPU (desfases de reloj por NVAPI) no tienen dispositivo y la interfaz las oculta (`IsSupported`) **[DOC]** `ghelper-asus-linux.md` §1.2.
- «Juego»: el invitado posee la RTX y las funciones de NVIDIA que dependen del controlador se ejecutan localmente (ADR-0006).
- Si el perfil «Juego» se identificara como `Gaming`, `genesis-hwmgr` solo le dejaría leer telemetría y elegir perfil (`policy.rs`). Por eso se propone identificarlo como Personal en la fase 1 (`DOMAIN_MANAGER.md` §4.4).

## 10. Modelo de fallos

| Fallo | Respuesta |
|---|---|
| El servicio del agente cae | Recuperación del administrador de servicios de Windows; nueva conexión y `Hello`. Las ventanas de Work siguen en el anfitrión; los testigos se recrean |
| Sin `viosock` o controlador defectuoso | Puerto serie virtio (ADR-0005); si tampoco, Windows funciona sin integración y el Centro de seguridad lo dice |
| El broker no responde | El agente muestra el estado en su icono; el lanzador indica que las aplicaciones de otros dominios no están disponibles |
| G-Helper no conecta con la tubería | G-Helper muestra «no conectado» en lugar de cerrarse (hoy cierra si no hay ACPI **[DOC]** `ghelper-asus-linux.md` §1.1, `Program.cs`) |
| Windows comprometido envía eventos falsos | El anfitrión enruta la entrada por su propio orden de ventanas (§4.2); límites de frecuencia del broker |
| Windows no se apaga al entrar en modo juego | Escalada de `RECOVERY.md` §5.2 |

## 11. Qué está implementado y qué es diseño

### 11.1 Implementado y probado en el G14 (2026-12-05, Fase 3) `[MEDIDO]`

`tools/shell/prueba-e2e.py`: 16 de 16 comprobaciones, con Windows 11 25H2 dentro de `genesis-shell` en el monitor externo.

| Pieza | Dónde | Qué hace |
|---|---|---|
| Agente de sesión | `clients/genesis-agente` (C#, WinForms) | Residente sin ventana propia (tarea al iniciar sesión, sin administrador). Conecta por vsock con el token del SMBIOS, crea los accesos de Inicio del catálogo (`Chrome (aislado).lnk`) y abre las ventanas testigo |
| Ventana testigo | `GenesisAgente/Testigo.cs` | Ventana normal de Windows con **su barra de título real**: minimizar, maximizar, cerrar, mover, redimensionar y Snap son los de Windows. El anfitrión dibuja el dominio exactamente sobre su área de cliente (`window_moved`) |
| Protocolo | `api/sesion/genesis.sesion-v1.md` | Tramas `genesis-common` por vsock 47810, token por arranque, catálogo en el anfitrión |
| Lanzador | `services/genesis-lanzador` | Valida, abre el dominio dentro de `genesis-shell`, traduce coordenadas y mueve, minimiza o cierra el marco. Tiene una **sesión de reserva** ya arrancada: Chrome aparece 0,2 s después de pulsar Intro |
| Compositor | `tools/shell/genesis-shell` | sway en modo quiosco: Windows a pantalla completa y los dominios flotando encima, con su borde |

Medido: «Chrome (aislado)» aparece en Inicio al conectar el agente. Inicio → «aislado» → Intro abre Google Chrome en 0,2 s, con el borde naranja y el testigo en la barra de tareas. Win+Arriba lo maximiza (1280 → 3840 px en el shell) y Win+Abajo lo restaura. Alt+F4 lo cierra en 0,2 s y su VM se apaga y se borra.

Límites conocidos (`docs/autonomo/PENDIENTE.md`):
- El marco del dominio siempre queda **por encima** de las ventanas de Windows, aunque otra ventana de Windows pase al frente.
- Chrome dibuja sus propios botones dentro, además de la barra de Windows.

### 11.2 Lo que ya existía antes

Lo que existía y este diseño reutiliza:

| Pieza | Dónde |
|---|---|
| Formato de trama que el agente debe reproducir | `services/genesis-common/src/lib.rs` (`read_frame`, `write_frame`, `MAX_FRAME`, `valid_op_id`) |
| Esquema de las operaciones de hardware | `api/hardware/genesis.hw.v1.schema.json`; `services/genesis-hwmgr/src/protocol.rs` |
| Permisos por dominio para el hardware | `services/genesis-hwmgr/src/policy.rs` (`allowed`) |
| Cliente de laboratorio que habla `genesis.hw/v1` por TCP local | `tools/hwmgr-client/hwclient.py` |

## 12. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto | Mitigación |
|---|---|---|
| `viosock` en vista previa | Sin canal | Puerto serie virtio |
| Ventanas testigo poco convincentes (miniaturas vacías, foco que salta) | EXP-4 no se cumple a gusto del usuario | Medirlo en uso real (STAB-6) |
| `shutdown /g` no reabre lo que el usuario esperaba | Pérdida de contexto al entrar en modo juego | Aviso previo; medir en E-UX1 |
| S3 del invitado inestable | Suspender desde el menú Inicio falla | Acción «Suspender» del agente como alternativa |
| Clientes de Looking Glass y waypipe analizan datos del invitado en el anfitrión | Vía de ataque al anfitrión | Procesos sin privilegios y confinados |

**Cuestiones abiertas**

1. **Cómo llega la imagen del Windows «Personal» al compositor:** SPICE, pantalla D-Bus de QEMU o IDD de Looking Glass B8 por software. Decide el Display Manager con los datos de PWR-3.
2. **Títulos de las ventanas de Work en Windows:** ¿solo el nombre de la aplicación (propuesta) o el título completo?
3. **Tapa cerrada en modo juego con cargador:** ¿no suspender (propuesta) o apagar Windows siempre?
4. **Identidad del perfil «Juego»** (`DOMAIN_MANAGER.md` §11, cuestión 1): afecta a qué puede hacer G-Helper en modo juego.

## 13. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| E-UX1 | Secuencia de §8.1 |
| GPU-5 | Looking Glass en el panel |
| GPU-6 | Monitor externo manejado por el perfil «Juego» |
| PWR-3 | Coste del Windows sin GPU física y de la vía de pantalla |
| STAB-1 | Tapa con Windows en marcha |
| STAB-5 | Reinicio de Windows sin reiniciar el anfitrión |
| G5 (HW-1…6 y pruebas del fork) | Funciones de G-Helper a través de C8; respuesta < 200 ms |
| SEC-2 | Identidad del agente |

Se propone añadir:

| Propuesta | Pregunta |
|---|---|
| WIN-1 | Ventanas testigo: crear, enfocar, minimizar, cerrar, soltar ficheros y escritorios virtuales, 100 ciclos sin desincronizar |
| WIN-2 | «Suspender» desde el menú Inicio en el perfil «Personal»: S3 del invitado → suspensión del anfitrión → vuelta, 20 ciclos |

## 14. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

EXP-1, EXP-3, EXP-4, EXP-5, EXP-6 (parte de Windows), EXP-7, EXP-8, EXP-11, GH-21, GH-23, GH-25, STAB-R1, STAB-R3.
