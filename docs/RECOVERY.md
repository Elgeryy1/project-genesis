# RECOVERY — recuperación del anfitrión, de la GPU y de los dominios

Documento de diseño del Recovery Engine y de las partes de recuperación de `genesisd` y `genesis-update` (ARCHITECTURE §7). Cubre el encargo §11.3 (aislar, cortar red, revocar, preservar registros, restaurar, recuperar ficheros, reconstruir), §14 (A/B, vuelta atrás, modo recuperación) y §19 (recuperar la GPU, reiniciar Windows sin reiniciar el equipo).

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito y principio

El anfitrión debe poder recuperarse y recuperar a los dominios **sin depender de Windows** (encargo §11.3). Windows puede estar colgado, comprometido o simplemente apagado; las herramientas de recuperación viven en el Management OS y se llega a ellas por la tecla de atención (SAK) o por el arranque.

| Hace | No hace |
|---|---|
| Volver a la versión anterior del anfitrión si una actualización falla | Reparar Windows por dentro: restaura su disco entero o le deja arrancar |
| Poner la RTX en cuarentena y recuperarla solo por vías validadas | Intentar recuperar la RTX con un ciclo de `dgpu_disable` antes de que P3/P4 lo validen (I4) |
| Detectar y escalar una VM colgada | Forzar la parada de la VM con la RTX como primer recurso |
| Aislar un dominio comprometido y conservar pruebas | Analizar el malware: conserva el material para quien lo haga |
| Restaurar dominios desde instantáneas o desde el NAS | Restaurar claves no exportables de la bóveda: por diseño no están en ninguna copia (`STORAGE.md` §9.3) |

## 2. Actualizaciones A/B del Management OS

ADR-0002: el laboratorio usa Ubuntu 26.04 clásico; la imagen inmutable se construye después del Hito 5. Este apartado describe el destino y lo que se hace mientras tanto.

### 2.1 Diseño de destino

| Pieza | Diseño | Evidencia |
|---|---|---|
| Imagen | Raíz de solo lectura verificada con dm-verity, en una UKI firmada | **[DOC]** https://docs.kernel.org/admin-guide/device-mapper/verity.html; https://uapi-group.org/specifications/specs/unified_kernel_image/ |
| Ranuras | Dos particiones de raíz (A y B) y dos UKI | **[DOC]** https://www.freedesktop.org/software/systemd/man/latest/systemd-sysupdate.html |
| Descarga | `systemd-sysupdate` escribe la versión nueva en la ranura inactiva; solo imágenes firmadas (SEC-R9) | **[DOC]** misma URL |
| Primer arranque | Contador de intentos de systemd-boot: la entrada nueva tiene N intentos; si no llega a «arranque correcto», se vuelve a la anterior sin intervención | **[DOC]** https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/ |
| «Arranque correcto» | `boot-complete.target` solo se alcanza si arrancan `genesis-hwmgr`, `genesis-broker`, `genesisd` y `genesis-shell`, y la conciliación (`DOMAIN_MANAGER.md` §7) termina sin error | **[INF]** |
| Datos | `/var` con estado, diario y configuración en un volumen aparte que ambas ranuras usan | **[INF]** |
| Compatibilidad del estado | Cada versión declara qué versión de diario y de configuración lee; una vuelta atrás no puede leer un formato más nuevo sin migración inversa | **[INF]** |

Que Windows arranque **no** forma parte de «arranque correcto»: un fallo de Windows no debe hacer que el anfitrión vuelva a la versión anterior **[INF]**.

### 2.2 Mientras dure el laboratorio

- Kernel fijado por prueba y el anterior siempre disponible en el menú de arranque (`../research/findings/gpu-virtualization.md` §3.6: hay regresiones de VFIO en kernels 7.x **[COM]**).
- Paquetes y configuración versionados en `configs/` (ADR-0002).
- Antes de cambiar kernel, controlador NVIDIA del invitado o firmware: repetir GPU-2 y GPU-7 (GPU-8).

### 2.3 Modo recuperación

Entrada de arranque aparte, mínima y de solo lectura, sin dominios de usuario **[INF]**:

- Se elige en el menú de arranque o se activa sola si ambas ranuras fallan.
- Permite: elegir ranura, ver registros, restaurar volúmenes desde el NAS (§7), abrir volúmenes con la clave de recuperación.
- No arranca Windows ni ningún invitado.

## 3. Vuelta atrás de los dominios

| Qué falla | Cómo se vuelve |
|---|---|
| Actualización de Windows o de Work | Instantánea del volumen tomada antes (`STORAGE.md` §6.1); restauración con la VM parada |
| Imagen base de Disposable o AI | Se vuelve a la versión firmada anterior; las instancias son efímeras |
| Política del broker o de la bóveda | La versión firmada anterior; las políticas están versionadas (`SECURE_BROKER.md` §10.3) |
| Plantilla libvirt | La versión anterior del repositorio; `genesisd` valida antes de definir |

## 4. La RTX en cuarentena

Implementado como lógica en `services/genesis-core/src/gpu_lease.rs`:

| Elemento | Código |
|---|---|
| Entrada en cuarentena | `Resetting` + `Event::ResetFailed(r)` → `LeaseState::Quarantined{reason}` y `NotifyHold{hold: Quarantined}` (I3, I4) |
| No se reasigna | `Quarantined` + `AssignRequested` → `LeaseError::Busy("GPU en cuarentena…")` |
| No se suspende | `suspend_check()` → `SuspendCheck::Blocked("…apaga el equipo en lugar de suspender")` |
| Recuperar | `RecoverRequested`: si `LeaseConfig::power_cycle_recovers` (resultado de P3/P4), `SetDgpuPower{on:false}` y vuelta a `Off`; si no, `RequireHostReboot{reason}` y sigue en cuarentena (I4) |

Por qué no se intenta el ciclo sin validar: la investigación lo propone como la prueba prioritaria para recuperar la RTX sin reiniciar, pero no está verificado en el firmware del GA403W\* y en otro modelo ASUS el estado fue poco fiable **[COM]** (`gpu-virtualization.md` §3.5 y §5.2). `power_cycle_recovers` es `false` hasta medirlo.

Qué ve el usuario (por `genesis-shell`, C6):

- «La tarjeta gráfica dedicada no se ha reiniciado bien. Windows sigue funcionando sin ella. Para volver a jugar hay que reiniciar el portátil.»
- Al cerrar la tapa: apagado en lugar de suspensión, con aviso previo.
- El perfil «Personal» arranca con normalidad: no necesita la RTX.

Coste en batería: una RTX que no respondió al reinicio puede quedarse en un estado de consumo desconocido hasta reiniciar **[INF]**. GPU-2 debe medirlo si ocurre.

### 4.1 Coordinación con `genesis-hwmgr`

`genesis-hwmgr` puede cambiar el encendido de la dGPU por su cuenta: el modo Optimized enciende y apaga según el cargador en `GpuCoordinator::tick`, y una petición Eco o Standard que llegue por C2 lo hace en `GpuCoordinator::request` (`services/genesis-hwmgr/src/gpu.rs`). En la primera versión la única protección era que no apagaba con un titular, y `genesis-hwmgr` **no sabía** que la RTX estaba en cuarentena: recibía `NotifyLease{holder: None}` tanto tras un reinicio correcto como tras uno fallido. Consecuencias posibles:

- Con batería, Optimized apagaría una RTX en cuarentena y, al conectar el cargador, la encendería: es exactamente el ciclo que I4 prohíbe sin validar.
- Con la RTX en `Idle` (encendida y en vfio-pci), Optimized puede apagarla sin desvincularla de vfio-pci, y el estado de `GpuLease` quedaría desfasado.

**Corregido el 2026-12-04:**
- C5 transmite `GpuHold` (`Free`, `Leased(dominio)`, `Quarantined`) mediante `Action::NotifyHold`, y `genesis-hwmgr` solo cambia el encendido con `Free`. En cuarentena no enciende ni apaga, tampoco desde Optimized (prueba `quarantine_blocks_power_changes_in_both_directions`).
- Si la RTX está libre (`Idle`) y `genesis-hwmgr` la apaga o la enciende, la máquina de arrendamiento acepta `PoweredOff` desde `Idle` y `PoweredOn` desde `Off` para resincronizarse (`quarantine_is_reported_and_external_power_changes_resync`). Apagar con `dgpu_disable` saca el dispositivo del bus, y el núcleo desliga vfio-pci al retirarlo [INF, se comprueba en GPU-3].
- La recuperación por ciclo de energía, solo con `power_cycle_recovers`, envía primero `NotifyHold{Free}` y después `SetDgpuPower{on:false}`.

## 5. VM colgada

### 5.1 Detección

| Señal | Fuente | Qué indica |
|---|---|---|
| Sin latido del agente durante 30 s | Broker (C1 → C3) | El agente o Windows no responden **[INF]** |
| `guest-ping` del agente de QEMU sin respuesta | Agente de QEMU **[DOC]** https://www.qemu.org/docs/master/interop/qemu-ga-ref.html | El sistema invitado no atiende |
| Estado de QEMU y uso de CPU de las vCPU | libvirt | Distingue «parado», «en bucle» y «esperando E/S» |
| Evento de error de E/S | libvirt | Disco lleno o fallo de almacenamiento (`STORAGE.md` §4.2) |

Ninguna de estas señales viene firmada: un invitado comprometido puede fingir que está vivo. La detección sirve para cuelgues, no para seguridad.

### 5.2 Escalada

| Paso | VM sin RTX (Personal, Work…) | VM con la RTX («Juego») |
|---|---|---|
| 1 | Aviso en la capa del anfitrión: «Windows no responde» con opciones (esperar, reiniciar) | Igual |
| 2 | Apagado ACPI; esperar 60 s **[INF]** | Apagado ACPI; esperar 90 s **[INF]** |
| 3 | Apagado por el agente de QEMU | Igual |
| 4 | Parada forzada. El disco queda coherente frente a caídas | Parada forzada, **último recurso**: forzar es la vía más peligrosa para el fallo de reinicio de Blackwell **[COM/INF]** (`gpu-virtualization.md` §3.3) |
| 5 | Arrancar de nuevo si el usuario lo pide | `VmStopped` → `ResetAndVerify`; si falla, cuarentena (§4). Después se arranca «Personal» |

Los pasos 2–4 requieren que el usuario lo pida o lo acepte, salvo que el usuario haya activado la recuperación automática **[INF]**. La SAK siempre lleva a estas opciones aunque Windows tenga el teclado bloqueado (`USER_EXPERIENCE.md` §5.2).

### 5.3 Reinicio dentro del perfil «Juego»

Reiniciar Windows (por actualización o por pantalla azul) con la RTX asignada hace que QEMU reinicie también el dispositivo asignado **[INF]**, que es la ruta del fallo de Blackwell. Por eso el perfil «Juego» se define con `on_reboot=destroy` (`DOMAIN_MANAGER.md` §4.2): cada reinicio pasa por `VmStopped` → `ResetAndVerify` → arranque nuevo, y un reinicio fallido acaba en cuarentena en lugar de en una VM con la GPU muerta.

## 6. Dominio comprometido: aislar y reconstruir

Respuesta a un incidente (encargo §11.3), iniciada por el usuario desde el Centro de seguridad o por una regla:

| Paso | Acción | Pieza |
|---|---|---|
| 1. Aislar | Pausar las vCPU del dominio | `genesisd` |
| 2. Cortar la red | Enlace de su interfaz abajo; puente vacío | `NETWORKING.md` §9 |
| 3. Revocar | Retirar su entrada CID del broker; cerrar sus conexiones; anular sus permisos (`Grants`) y sus tokens de la bóveda | `SECURE_BROKER.md` |
| 4. Preservar | Instantánea del disco y copia de sus registros de auditoría a una zona de solo lectura; opcionalmente volcado de memoria (solo sin dispositivos asignados) | `STORAGE.md` §6 |
| 5. Decidir | El usuario elige: restaurar, reconstruir o conservar en cuarentena | `genesis-shell` |
| 6. Restaurar o reconstruir | Volumen desde una instantánea anterior al incidente o desde el NAS; los desechables se recrean desde la imagen verificada | §7 |
| 7. Recuperar ficheros permitidos | La instantánea del paso 4 se arranca en un Disposable sin red y los ficheros salen por el broker, saneados | `STORAGE.md` §6.3 |

El dominio queda en el estado `Quarantined` de `DOMAIN_MANAGER.md` §5.1 hasta el paso 6.

## 7. Restauración desde el NAS

### 7.1 Un dominio

1. VM parada; instantánea del estado actual (para poder deshacer la restauración).
2. El anfitrión lee la copia del NAS con sus credenciales (el modo de solo añadir permite leer **[DOC]** https://github.com/restic/rest-server).
3. Escribe el volumen y verifica la suma.
4. Arranca la VM y espera al agente.
5. Si es Windows: el vTPM es el del dominio actual; si se restaura en otro equipo, BitLocker del invitado pedirá su clave de recuperación **[INF]**.

### 7.2 El equipo entero (disco nuevo o portátil nuevo)

1. Arrancar el medio de recuperación (USB) **[INF]**.
2. Instalar la imagen del Management OS desde su versión firmada.
3. Restaurar la configuración y la política desde el NAS (necesita la clave de cifrado de las copias, `STORAGE.md` §9.2).
4. Restaurar los volúmenes de los dominios.
5. Volver a registrar el desbloqueo por TPM (los PCR cambian).
6. **Vault:** sus volúmenes se restauran, pero las claves no exportables no existen en la copia. Hay que generar claves nuevas y registrarlas en los servicios, o usar la llave FIDO2 de respaldo.

Ningún paso de §7 se ha probado. Es lo que OPS-1 exige antes de dar las copias por buenas.

## 8. Reiniciar Windows sin reiniciar el equipo

- Perfil «Personal»: un reinicio de Windows es un reinicio de la VM (`on_reboot=restart`); el anfitrión y los demás dominios siguen (STAB-R3, STAB-5).
- Perfil «Juego»: pasa por §5.3.
- Apagar desde Windows apaga la VM; si no hay otros dominios con trabajo, `genesisd` apaga el equipo (EXP-8; `WINDOWS_INTEGRATION.md` §8).

## 9. Qué está implementado y qué es diseño

| Pieza | Dónde | Estado del código |
|---|---|---|
| Cuarentena de la RTX, bloqueo de suspensión, recuperación condicionada (I3, I4) | `services/genesis-core/src/gpu_lease.rs`: `handle`, `suspend_check`, `LeaseConfig::power_cycle_recovers` | Implementado con pruebas (`crash_and_failed_reset_quarantine`) |
| Reparación de transacciones abiertas tras una caída | `services/genesis-core/src/journal.rs`: `repair` | Implementado |
| Protección de `dgpu_disable` con titular | `services/genesis-hwmgr/src/gpu.rs`: `GpuCoordinator::power_off` | Implementado; sin noción de cuarentena (§4.1) |
| A/B, modo recuperación, detección de cuelgues, escalada, aislamiento de incidentes, restauración | — | Solo diseño |

## 10. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto | Mitigación |
|---|---|---|
| GB206 afectado por el fallo de reinicio de Blackwell | Cada salida del modo juego exige reiniciar el portátil | Peldaño de retirada de ARCHITECTURE §5; GPU-2 |
| Una vuelta atrás del anfitrión no entiende el diario nuevo | Conciliación fallida tras volver | Versión de formato en el diario; modo seguro |
| Copias del NAS nunca restauradas | Falsa seguridad | Prueba de restauración periódica (`STORAGE.md` §9.4) |
| El usuario no sabe llegar a la recuperación | Sigue usando un sistema roto | SAK y Centro de seguridad siempre accesibles (`USER_EXPERIENCE.md` §5.2) |

**Cuestiones abiertas**

1. **Cuarentena y Optimized** (§4.1). Hay dos máquinas que pueden encender o apagar la RTX: `GpuLease` en `genesis-core` y `GpuCoordinator` en `genesis-hwmgr`. **Decidido e implementado el 2026-12-04:** manda `genesisd`. C5 transmite `GpuHold`, y `genesis-hwmgr` solo cambia el encendido con la GPU libre (§4.1). Queda pendiente el transporte real de C5: hoy `set_hold` solo se invoca dentro del proceso, así que la doble barrera no está activa en el binario de laboratorio.
2. **Hibernar el Windows de juego al cerrar la tapa**, en lugar de apagarlo. La investigación lo menciona como opción, pero la suspensión S3/S4 de una VM con un dispositivo asignado no está soportada según el responsable de VFIO **[DOC]** https://bugzilla.redhat.com/show_bug.cgi?id=1373805. Si Windows hiberna por su cuenta, para el anfitrión la VM simplemente se apaga; hay que medir si al volver la RTX funciona. No hay experimento para ello en `TEST_PLAN.md`.
3. **Recuperación automática de cuelgues:** ¿activada por defecto? Forzar una parada puede perder trabajo; esperar puede dejar el portátil inutilizable.

## 11. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| GPU-2 | Liberar y reutilizar la RTX; si falla, si el ciclo de `dgpu_disable` la recupera (decide `power_cycle_recovers`) |
| GPU-4 | Suspensión con la VM de juego: parada previa y recuperación de la RTX al volver |
| GPU-8 | Que una vuelta atrás de kernel o controlador reproduce los resultados |
| STAB-1 | Tapa con Windows en marcha |
| STAB-5 | Reiniciar Windows sin reiniciar el anfitrión |

Faltan en `TEST_PLAN.md` y se proponen:

| Propuesta | Pregunta |
|---|---|
| REC-1 | Actualización deliberadamente rota del anfitrión: ¿vuelve sola a la ranura anterior? |
| REC-2 | VM colgada a propósito (con y sin RTX): ¿la escalada de §5.2 termina en un estado conocido? |
| REC-3 | Restauración de un dominio y del equipo entero desde el NAS, con tiempos (igual que STO-3 de `STORAGE.md`) |
| REC-4 | 20 reinicios de Windows dentro del perfil «Juego» con `on_reboot=destroy`: ¿la RTX vuelve siempre? |

## 12. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

OPS-1, OPS-2, SEC-R5, SEC-R9, STAB-R1 (suspensión con la RTX), STAB-R3, STAB-R4 (recuperar la GPU), EXP-8.
