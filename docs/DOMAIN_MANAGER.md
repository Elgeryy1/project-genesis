# DOMAIN_MANAGER — ciclo de vida de los dominios

Documento de diseño del Domain Manager, que vive dentro de `genesisd` (ARCHITECTURE §7). Especifica los contratos **C3** (broker ↔ `genesisd`), **C4** (`genesisd` ↔ libvirt) y la parte de **C5** (`genesisd` ↔ `genesis-hwmgr`) que toca al ciclo de vida. El arrendamiento de la GPU en detalle está en `GPU_SWITCHING.md`; los recursos, en `RESOURCE_MANAGER.md`.

Este documento no registra el estado de ningún requisito: eso está solo en `PROJECT_STATUS.md` (ADR-0001). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito

Crear, arrancar, parar, pausar, guardar, destruir y recuperar los dominios de ejecución a partir de plantillas, de forma transaccional, sin que el usuario tenga que pensar en máquinas virtuales (encargo §5 capa 3, §10.1). Toda decisión la toma el anfitrión; ningún invitado decide qué arranca ni con qué recursos (ARCHITECTURE §1, principios 1 y 2).

## 2. Responsabilidades

| Responsabilidad | Detalle |
|---|---|
| Plantillas | Generar la definición libvirt de cada dominio a partir de una plantilla versionada y de parámetros del anfitrión. Nunca a partir de datos que vengan de un invitado |
| Ciclo de vida | Máquina de estados por dominio (§5), con las capacidades reales de cada uno (§5.2) |
| Perfiles de hardware del Windows | En la fase 1, un único Windows con dos perfiles: «Personal» y «Juego» (ADR-0004, ADR-0011). Garantizar que nunca corren a la vez (§4.3) |
| Transacciones | Las operaciones de varios pasos siguen los 9 pasos del encargo §10.1 y quedan en el diario antes de ejecutarse (§6) |
| Conciliación | Al arrancar `genesisd`, comparar lo que el diario dice que se estaba haciendo con lo que libvirt y `genesis-hwmgr` miden, y reparar (§7) |
| Identidad | Asignar a cada VM su CID de vsock y su token por arranque, y comunicárselos al broker (ver `SECURE_BROKER.md` §4) |
| Desechables | Crear Disposable y AI desde imágenes verificadas y destruirlos sin dejar disco (`STORAGE.md`) |
| Eventos | Escuchar los eventos de libvirt (arranque, parada, reinicio, suspensión del invitado, errores de E/S) y reflejarlos en el estado |

## 3. Lo que el Domain Manager NO hace

- No decide cuánta memoria o cuántos núcleos recibe un dominio: lo pregunta al Resource Manager (`RESOURCE_MANAGER.md`), que está en el mismo proceso.
- No escribe en sysfs ni toca el hardware ASUS. Enciende o apaga la RTX pidiéndolo a `genesis-hwmgr` por C5.
- No decide si un flujo entre dominios se permite: eso es el broker (`SECURE_BROKER.md`).
- No dibuja nada ni recibe teclado: las confirmaciones y el progreso van a `genesis-shell` por C6 (`USER_EXPERIENCE.md`).
- No ejecuta órdenes que lleguen de un invitado. Un invitado solo puede **pedir** operaciones tipadas por C1 → broker → C3.
- No conecta la RTX en caliente a una VM en marcha (ADR-0011, invariante I5).
- No suspende una VM que tenga la RTX asignada (invariante I2).

## 4. Dominios y plantillas

### 4.1 Plantillas

Cada dominio tiene una plantilla de definición libvirt versionada en el repositorio (ruta propuesta: `configs/domains/`, aún no existe). `genesisd` la rellena con parámetros del anfitrión (UUID, memoria y núcleos admitidos, CID, ruta del disco, red) y valida el resultado contra el esquema RNG de libvirt (`virt-xml-validate`) antes de usarla **[DOC]** https://libvirt.org/manpages/virt-xml-validate.html.

Elementos comunes a todas las plantillas:

| Elemento | Motivo | Evidencia |
|---|---|---|
| OVMF con Secure Boot | Arranque verificado del invitado (SEC-R8) | [DOC] https://libvirt.org/formatdomain.html#operating-system-booting |
| Etiqueta de seguridad de libvirt (AppArmor) activa | ADR-0007 prohíbe desactivar el confinamiento de QEMU | [DOC] https://libvirt.org/drvqemu.html |
| `<vsock>` con CID fijado por el anfitrión (`auto='no'`) | Identidad del invitado (ADR-0005) | [DOC] https://libvirt.org/formatdomain.html#vsock |
| `<memtune><hard_limit>` | `locked` elimina el límite de memoria bloqueada y libvirt recomienda fijar `hard_limit` para evitar una denegación de servicio | [DOC] https://libvirt.org/formatdomain.html#memory-backing |
| Sin `<filesystem>` (virtio-fs) compartido | Encargo §13: no compartir el almacenamiento personal | `STORAGE.md` |
| Sin redirección de USB por defecto | Los USB se asignan con regla visible (EXP-6) | [INF] |
| Sin KSM entre dominios de distinta confianza | ADR-0007 | — |

Parámetros por dominio (los recursos son los de `RESOURCE_MANAGER.md` §3):

| Dominio | Base | Gráficos | Dispositivos extra | Red | Disco |
|---|---|---|---|---|---|
| Windows, perfil «Personal» | Windows 11 Pro | GPU virtual 2D; Windows dibuja por software | vTPM (swtpm) | `br-personal` | Disco del Windows |
| Windows, perfil «Juego» | El mismo Windows | RTX por VFIO (`hostdev` de la GPU y su audio) + memoria compartida de Looking Glass | vTPM (el mismo estado, §4.3) | `br-personal` | El mismo disco |
| Work | Linux | Ventanas por waypipe sobre vsock al compositor del anfitrión (`WINDOWS_INTEGRATION.md` §5) | — | `br-work` | Disco propio |
| AI (×N) | Linux mínimo | Sin gráficos | — | `br-ai-<n>`, solo hacia el proxy | Capa efímera + proyecto |
| Disposable | Linux o Windows desde plantilla firmada | waypipe (Linux) o pantalla virtual (Windows) | — | Ninguna o `br-disp-<n>` aislada | Capa efímera |
| Vault | Linux mínimo | Sin gráficos | vTPM; USB FIDO2 solo aquí | **Ninguna interfaz de red** | Disco propio cifrado |

### 4.2 Los dos perfiles del mismo Windows (fase 1)

ADR-0004 y ADR-0011 fijan un solo Windows con dos perfiles de hardware sobre el mismo disco. Entrar en modo juego **reinicia Windows** (no el portátil). Diferencias entre perfiles:

| Aspecto | «Personal» | «Juego» |
|---|---|---|
| RTX | No | Sí, asignada en frío (I5) |
| Núcleos | Zen 5c (`topology.rs`, `Preference::Efficiency`) | Zen 5 (`Preference::Performance`) |
| Memoria | 12 GiB (fase 1) | 16 GiB propuestos; E6 decide |
| Páginas enormes | No | Opcional, asignadas en el momento (`RESOURCE_MANAGER.md` §5) |
| Suspensión S3 del invitado | Puede habilitarse (§8.2) | Deshabilitada: `<pm><suspend-to-mem enabled='no'/>` **[DOC]** https://libvirt.org/formatdomain.html#power-management |
| Ver la pantalla | Compositor del anfitrión | Looking Glass en el panel o monitor externo en HDMI / USB-C derecho (ARCHITECTURE §5) |
| `on_reboot` | `restart` | `destroy`: un reinicio del invitado reinicia también la RTX asignada **[INF]**, así que `genesisd` lo trata como parada (`VmStopped` → `ResetAndVerify`) y vuelve a arrancar el perfil. Así todo reinicio de la RTX pasa por la máquina de arrendamiento (`RECOVERY.md` §5.3) |

### 4.3 Invariantes de los perfiles

- **P-1. Nunca corren a la vez.** Ambas definiciones apuntan al mismo disco. Además de la comprobación de `genesisd`, se activa el bloqueo de discos de libvirt (`virtlockd`) para que un segundo arranque falle aunque haya un error de lógica **[DOC]** https://libvirt.org/kbase/locking-lockd.html.
- **P-2. Mismo vTPM.** libvirt guarda el estado de swtpm por UUID de dominio **[PREV]**. Si «Personal» y «Juego» fueran dos dominios libvirt distintos, tendrían dos TPM virtuales distintos y BitLocker o Windows Hello del invitado dejarían de abrir al cambiar de perfil **[INF]**. Por eso el diseño usa **un único dominio libvirt** (mismo UUID, mismo vTPM, misma MAC, mismo SMBIOS) cuya definición persistente `genesisd` reescribe antes de cada arranque con el perfil pedido. Hay que comprobar en el laboratorio que la activación de Windows no cambia al alternar perfiles **[INF, no medido]**.
- **P-3. El perfil se elige antes de arrancar.** Cambiar de perfil exige que la VM esté parada (ADR-0011).

### 4.4 Identidad del perfil «Juego» frente al broker

En la fase 1 el perfil «Juego» lleva dentro los datos y credenciales del Windows Personal. Si el broker lo identificara como `Domain::Gaming`, aplicaría una separación que no existe (el disco es el mismo) y cambiarían reglas que el usuario sí nota: las notificaciones irían a la capa del anfitrión (`genesis-broker`, D2) y el fork de G-Helper perdería permisos de escritura (`genesis-hwmgr/src/policy.rs`, `allowed`). Propuesta: en la fase 1 el perfil «Juego» se identifica como `Domain::Personal` con `instance = "juego"`. Esto choca con `LeaseConfig::default()` en `genesis-core/src/gpu_lease.rs`, que solo deja recibir la RTX a `Gaming` y `Ai`: ver §11.

## 5. Máquina de estados de un dominio

### 5.1 Estados

```
          define            start            ok
Absent ─────────► Defined ─────────► Starting ───────► Running ◄─────────┐
   ▲                 ▲                   │ fallo          │  │  │        │ resume
   │ undefine        │ parado            ▼                │  │  └─pause─► Paused
   │                 └──────────── Stopping ◄─ shutdown ──┘  │
   │                                     │ tiempo agotado    └─save──► Saving ─► Saved
   │                                     ▼                                       │
   └──── destroy (efímeros) ◄──── Destroying ◄── destroy forzado          restore│
                                                                                 ▼
                              Quarantined  ◄── incidente o fallo repetido    Starting
```

| Estado | Significado | Quién lo mide |
|---|---|---|
| `Absent` | Sin definición en libvirt | libvirt |
| `Defined` | Definido y parado | libvirt (`shutoff`) |
| `Starting` | Arranque pedido; aún sin latido del agente | libvirt `running` + falta el latido por C1 |
| `Running` | VM en marcha y agente conectado con el token de este arranque | libvirt + broker |
| `Paused` | vCPU detenidas (`virsh suspend`); memoria intacta | libvirt `paused` |
| `Saving` / `Saved` | Estado volcado a disco (`managedsave`) | libvirt |
| `Stopping` | Apagado ACPI pedido; esperando | libvirt |
| `Destroying` | Parada forzada en curso | libvirt |
| `Quarantined` | Aislado por un incidente: sin red, sin canales del broker, sin arrancar hasta que el usuario decida (`RECOVERY.md` §6) | `genesisd` |

El latido del agente es una señal de vida, no de salud: un invitado comprometido puede enviarlo igual **[INF]**. Solo sirve para detectar cuelgues (`RECOVERY.md` §5).

### 5.2 Capacidades por dominio

El encargo §10 pide comprobar las capacidades antes de operar. Tabla que consulta `genesisd`:

| Capacidad | Windows «Personal» | Windows «Juego» | Work | AI | Disposable | Vault |
|---|---|---|---|---|---|---|
| Pausar (vCPU) | Sí | No se recomienda: la RTX sigue encendida | Sí | Sí | Sí | Sí |
| `managedsave` a disco | Sí | **No**: libvirt lo rechaza con `hostdev` PCI **[DOC]** https://bugzilla.redhat.com/show_bug.cgi?id=1942315 | Sí | No (efímero) | No (efímero) | Sí |
| Seguir en marcha mientras el anfitrión suspende | Sí, QEMU se congela con él **[COM/INF]** (`../research/findings/gpu-virtualization.md` §11) | **No** (I2) | Sí | Sí | Sí | Sí |
| Instantánea de disco | Sí, con la VM parada o con instantánea externa (`STORAGE.md`) | Igual (mismo disco) | Sí | No aplica | No aplica | Sí, cifrada |
| Globo de memoria | Sí (virtio-balloon) | **No**: VFIO fija toda la memoria del invitado para el DMA y QEMU inhibe el globo con dispositivos VFIO **[PREV]** | Sí | Sí | Sí | No necesario |
| Destrucción completa | No | No | No | **Sí** | **Sí** | No |

## 6. Transacciones (encargo §10.1)

Toda operación de varios pasos es una transacción con los 9 pasos del encargo. Antes de ejecutar cada paso con efectos se escribe en el diario (escritura adelantada) y se sincroniza a disco (`fsync`) **[INF]**.

### 6.1 Ejemplo completo: entrar en modo juego (fase 1)

| Paso del encargo | Qué hace `genesisd` | Entrada del diario |
|---|---|---|
| 1. Solicitar | Llega `RequestGameMode{enter}` por C3 (del lanzador de Windows o del Centro de seguridad) | — |
| 2. Comprobar requisitos | RTX no en cuarentena (`LeaseState`), admisión de memoria del perfil «Juego» (`admission::admit`), plan de núcleos (`topology::plan`), MUX en híbrido, GPU-0 superado (marcado en la configuración) | — |
| 3. Identificar afectados | Todas las aplicaciones de Windows se cerrarán. Dominios Linux no se tocan salvo que falte memoria (entonces se propone pausar o guardar Disposable/AI) | — |
| 4. Preparar | `Begin{SwitchProfile}` (tipo nuevo, §6.3). Progreso a `genesis-shell` (C6). En paralelo, encender la RTX: `PowerOnRequested` → `SetDgpuPower{on:true}` por C5 → `PoweredOn` → `BindVfio` | `Begin`, `Step{gpu_on}`, `Step{vfio_bound}` |
| 5. Liberar | Pedir a Windows un apagado limpio con registro de aplicaciones para reabrirlas (`WINDOWS_INTEGRATION.md` §8.1). Esperar el evento de parada de libvirt con tiempo máximo; si vence, escalar como en `RECOVERY.md` §5 | `Step{windows_stopped}` |
| 6. Aplicar | Reescribir la definición con el perfil «Juego» (P-2), `AssignRequested` → `NotifyHold{Leased}` por C5 → `StartVmWithGpu` | `Step{lease_notified}`, `Step{vm_started}` |
| 7. Verificar | VM `running`; el agente se conecta con el token **de este arranque** antes del tiempo máximo; Looking Glass recibe imagen o el monitor externo tiene señal | `Step{agent_up}` |
| 8. Confirmar | `VmStarted` en la máquina de arrendamiento; `Commit`; `genesis-shell` muestra «Modo juego» | `Commit` |
| 9. Revertir | Si falla el arranque: `VmStartFailed` → `ResetAndVerify`; si el reinicio va bien, RTX a `Idle` y después apagada, y se arranca otra vez el perfil «Personal». Si el reinicio falla, RTX en cuarentena y se arranca «Personal» igualmente (no la necesita). El usuario recibe el motivo | `Abort{reason}` |

El objetivo de tiempo es el de E-UX1: menos de 45 s para entrar y menos de 30 s para volver. No se ha medido **[INF]**. Encender la RTX mientras Windows se apaga (paso 4 en paralelo con el 5) es la principal palanca para acercarse.

Salir del modo juego es la transacción inversa: apagar Windows limpio → `VmStopped` → `ResetAndVerify` → `ResetOk` → `NotifyHold{Free}` → `PowerOffRequested` → arrancar «Personal». Si `ResetFailed`, cuarentena (I3) y, sin P3/P4 validados, hace falta reiniciar el portátil para volver a usar la RTX (I4).

### 6.2 Reglas de las transacciones

- **Una transacción de GPU a la vez.** La máquina de `gpu_lease` ya rechaza una segunda asignación (`LeaseError::Busy`).
- **Las transacciones de un mismo dominio se serializan.** Las de dominios distintos pueden correr en paralelo si no compiten por recursos (la admisión se evalúa dentro de la transacción, con el estado ya reservado por las demás) **[INF]**.
- **Idempotencia.** Cada petición de C3 lleva un `id` (`genesis_common::valid_op_id`). Repetir el mismo `id` con los mismos parámetros devuelve el resultado guardado; con parámetros distintos, error `conflict`. Es el mismo patrón que `genesis-hwmgr/src/limits.rs` (`IdempotencyCache`).
- **Nada irreversible antes de verificar.** El único paso destructivo es destruir un efímero, y solo después de que esté parado.

### 6.3 Tipos de transacción

| Tipo | En `journal.rs` | Reparación tras caída |
|---|---|---|
| `StartGamingVm{vm}` | Sí | `StopVmAndResetGpu` |
| `StopGamingVm{vm}` | Sí | `StopVmAndResetGpu` |
| `GpuPowerOn` / `GpuPowerOff` | Sí | `MeasureGpuPower` |
| `HostSuspend` | Sí | `Nothing` |
| `SwitchProfile{from,to}` | **No; propuesto** | Detener la VM si sigue viva, reparar la GPU como `StopVmAndResetGpu`, arrancar «Personal» |
| `StartDomain{name}` / `StopDomain{name}` | **No; propuesto** | Medir en libvirt y llevar al estado deseado guardado |
| `DestroyEphemeral{name}` | **No; propuesto** | Completar la destrucción (es idempotente) |
| `RestoreDomain{name, snapshot}` | **No; propuesto** | Volver a la instantánea previa a la restauración (`RECOVERY.md` §7) |

## 7. Diario y conciliación

Implementado en `services/genesis-core/src/journal.rs` (funciones puras, sin E/S):

- Formato: una línea JSON por entrada, de solo añadir (`encode`, `Entry::{Begin, Step, Commit, Abort}`).
- `parse`: una última línea truncada se ignora (caída escribiendo); una línea ilegible en medio es corrupción y devuelve `JournalError`.
- `open_transactions`: transacciones con `Begin` sin `Commit` ni `Abort`.
- `repair`: qué hacer con cada una (`Repair::{StopVmAndResetGpu, MeasureGpuPower, Nothing}`).
- `next_tx`: siguiente identificador.

Conciliación al arrancar `genesisd` (diseño):

1. Leer el diario. Si `parse` devuelve corrupción, no se repara nada automáticamente: se entra en modo seguro (ningún dominio con RTX, RTX apagada si el hardware lo permite) y se avisa en el Centro de seguridad **[INF]**.
2. Aplicar `repair` a cada transacción abierta.
3. **Lo medido manda.** Comparar el estado deseado guardado con lo que dicen libvirt (lista de dominios y estados) y `genesis-hwmgr` (estado físico de la dGPU, `GetGpuState`). Si discrepan, se corrige el estado guardado, nunca al revés.
4. Volver a informar a `genesis-hwmgr` de la situación de la GPU (`NotifyHold`), porque su estado en memoria pudo perderse.
5. Volver a registrar en el broker los CID y tokens de las VM vivas. Las VM vivas cuyo token no esté guardado se paran: no se puede probar su identidad **[INF]**.
6. Cerrar las transacciones reparadas con `Abort{reason:"conciliación"}`.

Lo que falta para que el diario sea útil: el escritor con `fsync`, la rotación y el sellado. El destino previsto es el mismo que la auditoría de `genesis-hwmgr` (diario de systemd con sellado; `genesis-hwmgr/src/audit.rs`) **[INF]**.

## 8. Contratos

### 8.1 C3 — broker ↔ `genesisd`

Transporte: socket Unix local; el broker se autentica con `SO_PEERCRED` **[DOC]** https://man7.org/linux/man-pages/man7/unix.7.html. Trama: la de `genesis-common` (longitud `u32` big-endian + JSON ≤ 64 KiB, `read_frame`/`write_frame`). Sobre: `{v, id, op, params, principal}`, con `v = "genesis.domain/v1"` y campos desconocidos rechazados (mismo patrón que `RequestEnvelope` en `genesis-hwmgr/src/protocol.rs`). El `principal` lo añade el broker a partir del transporte; `genesisd` rechaza cualquier petición que llegue por otro socket.

| Operación | Quién puede pedirla | Parámetros | Respuesta |
|---|---|---|---|
| `LaunchApp` | Personal, Work | `app_id` (del catálogo del anfitrión) y, opcional, una referencia a un fichero ya entregado por el broker | `{domain, state}` |
| `RequestGameMode` | Personal | `enter` o `exit` | `{tx}`; el progreso llega por C6 |
| `GetDomainStatus` | Cualquiera, solo sobre sí mismo | — | Estado propio |
| `RequestHostPower` | Personal | `suspend`, `shutdown`, `reboot_windows` | `{tx}` |
| `Heartbeat` | Cualquiera | `seq` | — |
| `RequestConfirmation` | Solo el broker en nombre propio | `kind`, `from`, `to`, `summary` | `{accepted}` (lo decide el usuario en `genesis-shell`, C6) |

Errores (código estable + texto en español):

| Código | Cuándo |
|---|---|
| `invalid` | Sobre, versión o parámetros mal formados |
| `forbidden` | El dominio no puede pedir esa operación |
| `not_admitted` | No cabe; incluye `short_by_mib` de `Admission::Deny` |
| `busy` | Transacción en curso o GPU de otro (`LeaseError::Busy`) |
| `gpu_quarantined` | RTX en cuarentena; incluye si hace falta reiniciar el portátil |
| `conflict` | Mismo `id` con parámetros distintos |
| `rate_limited` | Demasiadas peticiones |
| `timeout` | Un paso superó su tiempo máximo; la transacción se revirtió |
| `internal` | Error del anfitrión; queda en la auditoría |

### 8.2 C4 — `genesisd` ↔ libvirt

- Conexión local `qemu:///system`; `genesisd` corre como usuario de servicio con acceso al socket de libvirt (ARCHITECTURE §7).
- Operaciones: definir (con validación previa), arrancar, apagar por ACPI, forzar parada, pausar, reanudar, `managedsave`, listar y consultar estado.
- Eventos que se escuchan (API de eventos de dominio **[DOC]** https://libvirt.org/html/libvirt-libvirt-domain.html): ciclo de vida, reinicio, suspensión del invitado (`PMSUSPEND`), error de E/S, vigilante y retirada de dispositivo.
- Ganchos de libvirt (`/etc/libvirt/hooks/qemu`) solo para lo que no se pueda hacer desde `genesisd`, por ejemplo mantener un inhibidor de suspensión mientras la VM con la RTX está viva **[DOC]** https://libvirt.org/hooks.html, **[COM]** `../research/findings/gpu-virtualization.md` §11.
- Los adaptadores de Rust para libvirt pueden ser inmaduros (ADR-0003, riesgos). Si bloquean, el adaptador se aísla tras una interfaz.

### 8.3 C5 — `genesisd` ↔ `genesis-hwmgr` (parte de ciclo de vida)

Socket Unix con `SO_PEERCRED`. `genesisd` traduce las `Action` de `GpuLease::handle` en peticiones a `genesis-hwmgr`:

| `Action` (`gpu_lease.rs`) | Petición a `genesis-hwmgr` |
|---|---|
| `SetDgpuPower{on}` | Encender o apagar la dGPU; `genesis-hwmgr` solo cambia el encendido si la GPU está libre (`GpuCoordinator::set_hold` en `genesis-hwmgr/src/gpu.rs`) |
| `NotifyHold{hold}` | Informar de la situación de la GPU: libre, arrendada o en cuarentena |
| `BindVfio`, `ResetAndVerify` | Las ejecuta `genesisd` sobre vfio-pci o se delegan; decisión en `GPU_SWITCHING.md` |
| `RequireHostReboot{reason}` | No va a `genesis-hwmgr`: va a `genesis-shell` para informar al usuario |

## 9. Modelo de fallos

| Fallo | Detección | Respuesta |
|---|---|---|
| Caída de `genesisd` a mitad de transacción | Al arrancar, `open_transactions` | `repair` + conciliación (§7) |
| VM no arranca | Evento de libvirt o tiempo máximo en `Starting` | Paso 9 de la transacción; con RTX, `VmStartFailed` |
| Agente no conecta | Sin latido en el tiempo máximo | El dominio queda en `Starting` y se avisa; no se reintenta en bucle (máximo 2 intentos) **[INF]** |
| VM colgada | Latido perdido y sin respuesta del agente de QEMU | Escalada de `RECOVERY.md` §5 |
| Apagado del invitado que no termina | Tiempo máximo en `Stopping` | Escalada; con la RTX, forzar es el último recurso (riesgo Blackwell **[COM/INF]**) |
| Reinicio de la RTX falla | `ResetFailed` | Cuarentena (I3); ver `RECOVERY.md` §4 |
| Dos perfiles intentan arrancar | `genesisd` + `virtlockd` | El segundo falla; se registra como error de lógica |
| Corrupción del diario | `parse` devuelve error | Modo seguro (§7) |
| libvirt caído | Error de conexión | `genesisd` no inicia transacciones; las VM siguen corriendo bajo QEMU; reconexión y conciliación |

## 10. Qué está implementado y qué es diseño

| Pieza | Dónde | Estado del código |
|---|---|---|
| Máquina de arrendamiento de la RTX con I1–I5 | `services/genesis-core/src/gpu_lease.rs`: `GpuLease::handle`, `suspend_check`, `LeaseState`, `Action` | Implementada como lógica pura, con pruebas (incluida una de 200 secuencias aleatorias). No ejecuta nada |
| Diario y conciliación | `services/genesis-core/src/journal.rs`: `parse`, `open_transactions`, `repair`, `next_tx` | Implementado sin E/S; faltan los tipos de §6.3 y el escritor con `fsync` |
| Admisión de memoria | `services/genesis-core/src/admission.rs`: `admit`, `MemoryBudget::g14_default` | Implementada; ver `RESOURCE_MANAGER.md` |
| Plan de núcleos | `services/genesis-core/src/topology.rs`: `plan`, `g14_topology` | Implementado; ver `RESOURCE_MANAGER.md` §4 |
| Proceso `genesisd` | — | **No existe.** `genesis-core` es una biblioteca sin binario |
| Plantillas libvirt, adaptador C4, servidor C3, cliente C5 | — | Solo diseño |
| XML de laboratorio heredado | Investigación B (`research/inputs/`) | Referencia; no validado contra libvirt (`../research/CONSOLIDATION.md` §6) |

## 11. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto | Mitigación |
|---|---|---|
| El vTPM cambia entre perfiles si se implementan como dos dominios | BitLocker y Windows Hello del invitado no abren | Un solo dominio libvirt reescrito (P-2) |
| La activación de Windows reacciona al cambio de hardware entre perfiles | Windows pide reactivar | Mismo SMBIOS, UUID y MAC; medirlo en el laboratorio **[INF]** |
| El apagado limpio de Windows tarda más de lo previsto | E-UX1 no se cumple | Encender la RTX en paralelo; medir; ver `USER_EXPERIENCE.md` §3.3 |
| Adaptadores libvirt en Rust inmaduros | Retraso | ADR-0003: aislar tras una interfaz |
| Forzar la parada de la VM con la RTX | GPU muerta hasta reiniciar (Blackwell) **[COM/INF]** | Escalada lenta; forzar es el último paso |

**Cuestiones abiertas**

1. **Identidad del perfil «Juego» y dominios que pueden recibir la RTX.** `LeaseConfig::default()` (`gpu_lease.rs`) solo admite `Gaming` y `Ai`. En la fase 1 el perfil «Juego» es el Windows Personal (§4.4). O se identifica como `Gaming` (y entonces broker y `genesis-hwmgr` le aplican reglas pensadas para un dominio separado que no lo es), o como `Personal` y hay que añadir `Personal` a `eligible` solo en la fase 1. **Decidido (2026-12-04): lo segundo.** `LeaseConfig::default()` solo admite `Personal` con la VM `PHASE1_GAME_VM` (`personal-juego`); el perfil «Personal» normal no puede recibir la RTX. `LeaseConfig::phase2()` añade `Gaming`.
2. **¿Debe la RTX poder ir a un dominio AI?** El código lo permite por defecto; ARCHITECTURE §3 describe AI como «pequeña, efímera» y no menciona GPU. Asignarla a AI reabre el riesgo de reinicio de Blackwell con invitados Linux, que según la investigación es el peor caso (`../research/findings/gpu-virtualization.md` §3.3). **Decidido (2026-12-04):** `Ai` ya no figura en ningún valor por defecto; se reconsidera después de GPU-2.
3. **Tipos de transacción de §6.3:** añadidos a `journal.rs` el 2026-12-04 (`SwitchProfile`, `StartDomain`, `StopDomain`, `DestroyEphemeral`, `RestoreDomain`), cada uno con su reparación.
4. **Mensajes de un arranque anterior.** `Principal::boot_id` existe en `genesis-common`, pero falta decidir cómo se genera (contador persistente o aleatorio) y dónde se guarda para la conciliación.

## 12. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| E-UX1 | Tiempo de la transacción de §6.1 y de la inversa |
| GPU-2 | Que la transacción inversa deja la RTX reutilizable sin reiniciar el portátil |
| GPU-4 | Suspensión con la VM de juego: parada previa (I2) |
| GPU-8 | Reproducibilidad con versiones fijadas |
| STAB-5 | Reiniciar Windows sin reiniciar el anfitrión |
| SEC-2 | Que el CID y el token asignados aquí no se pueden suplantar |
| E6 | Cifras de memoria de las plantillas |
| STAB-6 | Una semana sin pérdidas de datos en las transacciones |

No hay en `TEST_PLAN.md` un experimento de caída deliberada de `genesisd` a mitad de transacción. Se propone añadirlo (inyección de fallos en cada paso de §6.1).

## 13. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

EXP-3, EXP-8, PERF-4, STAB-R3, DOM-1, DOM-2 (vía perfil «Juego»), DOM-3 (fase 2), DOM-4, DOM-5, DOM-6, DOM-7, SEC-R1, SEC-R2, SEC-R5, SEC-R10, GH-3 y GH-8 (a través del arrendamiento), OPS-2 (parte de dominios).
