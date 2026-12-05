# PROJECT_STATUS — estado del proyecto

**Fuente única de estado** (ADR-0001). Ningún otro documento clasifica requisitos; la CI lo comprueba con `tools/ci/check_status_tables.py`.

Fecha de corte: **2026-12-04**. Hito en curso: **0 — Consolidación**.

Clasificación (encargo §23):
- **No investigado**
- **Investigado:** hay estudio con fuentes.
- **Diseñado:** hay diseño escrito.
- **Prototipo:** hay código que lo implementa, con pruebas de lógica, **sin hardware**.
- **Probado:** se ha ejecutado en el G14.
- **Validado:** ha superado su experimento y su puerta con las repeticiones exigidas.
- **Bloqueado**
- **Descartado**

Nada está «Validado». Ubuntu arrancó por primera vez en el G14 el 2026-12-04, una sola vez y solo para el inventario de solo lectura (`hardware/g14-ga403wp/boot/2026-12-04-primer-arranque/equipo-real/`).

## 1. Resumen

| Área | Situación |
|---|---|
| Investigación | Tres investigaciones previas consolidadas; tres informes nuevos con fuentes (GPU, G-Helper/ASUS en Linux, competencia/agentes) |
| Equipo | Inventario de Windows medido: 31,12 GiB utilizables, 4 Zen 5 + 8 Zen 5c, disco de 2 TB sin macOS, Eco saca la RTX del bus, BitLocker desactivado, Windows Insider |
| Arquitectura | Hipótesis revisada «anfitrión compositor, RTX en frío» (ADR-0011). **No aprobada**: ninguna puerta medida |
| Código | 4 crates Rust con 83 pruebas que pasan y clippy sin avisos; servidor de laboratorio probado de punta a punta; cliente C# del backend de G-Helper con 117 pruebas que pasan, 10 de ellas contra el servidor; herramientas con 42 pruebas de Python, 111 comprobaciones del inventario Linux y 50 de la medición en reposo, las dos sobre árboles falsos |
| Bloqueos | §2. El mayor: GPU-2 (reinicio de Blackwell) y PWR-3 (Windows sin GPU con batería) |
| Decisiones del propietario | §3 |

## 2. Bloqueos que pueden invalidar el proyecto

| Bloqueo | Riesgo | Experimento | Necesita | Situación |
|---|---|---|---|---|
| RTX sola en su grupo IOMMU | R3 | GPU-0 | Ubuntu en el G14 | **Superado** para la BIOS GA403WP.312 (GPU-0 pide una vez por versión de BIOS; 2026-12-04): la RTX 0000:64:00.0 y su audio 0000:64:00.1 están solos en el grupo 18, sin ACS override, IOMMU en DMA-FQ. Repetir si cambia la BIOS |
| Reinicio de la RTX tras apagar la VM (Blackwell) | R1 | GPU-2 | VM en el G14 | Sin medir |
| Batería con Windows sin GPU física | R2 | PWR-3 frente a BASE-1 | BASE-1 en Windows (ya posible); PWR-3 en el G14 | Sin medir |
| Suspensión con VM y RTX | R4 | GPU-4, STAB-1 | VM en el G14 | Sin medir |
| Límites de potencia por sysfs en el GA403WP | R8 | HW-2 | Ubuntu en el G14 | **Superado** (2026-12-05, Ubuntu interno, kernel 7.0.0-44, RAPL con todos los núcleos): los atributos heredados de asus-nb-wmi (`ppt_pl1_spl`, `ppt_pl2_sppt`, `ppt_fppt`) sí limitan el APU: 15/15/15 W → 15,0 W; 20/20/30 → 20 W; 40/40/40 → 39,9 W, frente a ~80 W sin límites. El DSDT los implementa (DEVS 0x001200A3/A0/C1 → ALIB 0x0C, valor en mW), la misma llamada que usa G-Helper en Windows. La primera prueba falló por tiempos: al escribir el modo (`platform_profile`), el firmware aplica los límites de fábrica de ese modo con retraso y pisa los escritos justo después (con 0,5 y 1 s de espera, ~80 W; con 2, 3, 4 y 6 s se cumplen), y la caché del kernel sigue mostrando los valores escritos. Cualquier cambio de modo posterior (power-profiles-daemon, Fn+F5) los devuelve a fábrica. Corregido en `genesis-hwmgr`: tras aplicar un perfil vuelve a escribir los límites 3 s después (`LimitsReapplied` en la auditoría); probado con escritura: Turbo con 25/25/35 W → 26,8 W. Descartado `amd-pmf` como causa. Queda: cambios de modo hechos fuera de Genesis |
| Looking Glass a 120 Hz en el panel | R5 | GPU-5 | VM en el G14 | Sin medir |

## 3. Decisiones e intervenciones que necesita el propietario

| # | Qué | Por qué | Referencia |
|---|---|---|---|
| D1 | ~~Elegir la licencia del código propio~~. **Decidido por el propietario el 2026-12-05: GPL-3.0** (`LICENSE`). Repositorio `Elgeryy1/project-genesis` creado en privado y **público desde el 2026-12-05** por decisión del propietario, tras revisar el historial (sin claves, tokens ni contraseñas reales) | — | ADR-0010 |
| D2 | Autorizar y preparar un **SSD externo** para Ubuntu, e identificarlo (modelo, serie y tamaño). 2026-12-04: el propietario conecta un ROG ESD-S1CL de 954 GB (GPT, una partición NTFS «Juegos» sin BitLocker, 399 GB usados) y **no puede dedicarlo entero**. Propuesta: copia de seguridad comprobada de lo importante y reducir la partición desde Windows para dejar unos 150 GB sin asignar al final del disco, donde se instala sin tocar la partición NTFS. Copia de seguridad: el propietario indica el 2026-12-04 que lo necesario de `GTA6-trabajo` ya está en su NAS (no comprobado por el equipo técnico; el NAS no era accesible desde esta sesión). Reducción hecha por el propietario el 2026-12-04 y comprobada en solo lectura: 150 GB sin asignar al final del disco; «Juegos» queda en 803,9 GB, sana, con sus 399,4 GB usados y las mismas carpetas. Instalación hecha el 2026-12-04 desde Windows con WSL2 (`tools/install/Install-GenesisUbuntuSsd.ps1`), tras comprobar el disco por modelo, bus USB, GUID de la tabla GPT, PARTUUID y tamaño de cada partición: Ubuntu Server 26.04 mínimo (kernel 7.0.0-44) en la partición 3 (ESP propia, 1 GiB) y la 4 (raíz ext4, 149 GiB), con shim firmado también en `EFI/BOOT/BOOTX64.EFI` y sin tocar la NVRAM. Probado en QEMU con Secure Boot y el disco como USB, sin escribir en él: llega al inicio de sesión. «Juegos» sigue sana con sus 399,4 GB usados y la ESP interna no ha cambiado (registro en `hardware/g14-ga403wp/boot/2026-12-04-instalacion/`). Arrancado en el G14 real el 2026-12-04 desde el menú de arranque (Esc), con Secure Boot activado, kernel 7.0.0-44, raíz en /dev/sda4 por USB; sin servicios fallidos; el NVMe interno no se montó. Efecto no previsto: al arrancar por la ruta extraíble, el fallback de shim (`fbx64.efi`) creó la entrada de firmware Boot0009 «ubuntu» hacia la ESP del SSD y la añadió a BootOrder detrás de Windows Boot Manager (0000) y OpenCore (0005), que siguen en cabeza; Windows arranca igual. Pendiente: comprobar el número de serie del disco (Linux no lo lee: el SSD no da identificador SCSI). Decisión del propietario (2026-12-04): se conserva Boot0009 | Todo el Hito 1 y lo siguiente | `MASTER_ROADMAP.md` §3 |
| D3 | Ejecutar las líneas base en Windows nativo: batería (BASE-1) y juegos (BASE-2) | Sin ellas no se puede comparar nada. Son de solo lectura, pero exigen desconectar el cargador y lanzar cargas | `TEST_PLAN.md` §1 |
| D4 | Licencia de Windows para la VM de laboratorio, y si se usa una build estable en lugar de la Insider actual. **Decidido por el propietario el 2026-12-04: Windows 11 Pro estable (25H2) sin activar por ahora**, instalado desde su ISO oficial de Microsoft (firma de `setup.exe` comprobada) con la clave genérica de instalación, que no activa. La licencia definitiva queda pendiente | Una licencia minorista no puede usarse a la vez en nativo y en VM | `HARDWARE_COMPATIBILITY.md` §4 |
| D5 | ¿Perfil Consola nativo en arranque dual? Exige disco o partición, licencia y cifrado propios | Único camino para Vanguard, FACEIT y Javelin | ADR-0012 |
| D6 | ¿Segunda licencia de Windows para separar Personal y Gaming (fase 2)? | Separación Personal/Gaming | ADR-0004 |
| D7 | Confirmar los umbrales de G2 (85 % FPS, 80 % 1 % low) y G4 (80 % de autonomía) **antes** de medir | No se ajustan después de ver los datos | `TEST_PLAN.md` §7 |
| D8 | ~~Inicializar git y decidir dónde se aloja (privado)~~. **Hecho el 2026-12-05**: repositorio `Elgeryy1/project-genesis` en GitHub, CI en verde; público desde el 2026-12-05 | — | `.github/workflows/ci.yml` |
| D9 | Base del Management OS. **Decidido por el propietario el 2026-12-04: Ubuntu 26.04 LTS**, sin comparar con Fedora. Confirma ADR-0002; OS-1 queda cancelado | Cerrada | `research/findings/ubuntu-vs-fedora.md` |
| D10 | Investigar una **distribución Linux propia y muy ligera** para el anfitrión, en lugar de Ubuntu Server: solo el núcleo, los controladores y los servicios que necesita Genesis, para dejar el máximo de CPU, memoria, batería y GPU a los invitados. Pedido por el propietario el 2026-12-05. **Sin decidir**: D9 (Ubuntu 26.04 LTS) sigue vigente hasta medir la alternativa con las mismas puertas (G2, G4) y conservando Secure Boot y actualizaciones firmadas | Rendimiento y autonomía del anfitrión | Hito 12 |
| — | Informativo: **arranque dual en el disco interno** (autorizado por el propietario solo para esto). 2026-12-05: Ubuntu Desktop 26.04.1 instalado por el propietario con el instalador oficial, «junto a Windows»: C: queda en 1396 GiB y Ubuntu en la partición 5 (465,7 GiB, ext4); la ESP es compartida con Windows y OpenCore. Un primer intento con instalación automática se apagó a mano a mitad de ntfsresize (sin progreso visible); C: no cambió de tamaño y Windows la reparó en línea. Comprobado desde ese Ubuntu el 2026-12-05 (solo lectura): GRUB muestra el menú 5 s con Ubuntu por defecto y Windows Boot Manager en la lista; en el firmware siguen Windows Boot Manager (0000) y OpenCore (0005), y el instalador puso Ubuntu (0003) el primero de BootOrder; Boot0009 (ESP del SSD externo) ya no aparece. Salud del SSD interno (Fanxiang S660, firmware SN21530): SMART correcto, 0 errores de medio, 3 % de desgaste, 48,4 TB escritos, 47 °C en reposo, 12 min acumulados por encima del umbral de aviso de 90 °C y 0 por encima del crítico (95 °C), 296 apagados inesperados en 1588 arranques; el contador de entradas del registro de errores (4,1 millones) no tiene ninguna entrada con error. Entorno de desarrollo desde los repositorios de Ubuntu (Rust 1.93, .NET 10, ShellCheck): fmt, clippy y 85 pruebas Rust pasan; el cliente .NET pasa 119 de 120 en Linux (la que falla serializa una dirección vsock, cosa que .NET solo admite en Windows, donde lo prueba la CI); las comprobaciones de Python y de shell pasan. NVIDIA: controlador 620.73.04 abierto de Ubuntu con módulos firmados por Canonical para el kernel 7.0.0-44 (sin DKMS ni clave MOK, Secure Boot sigue activo); nouveau queda en la lista negra de ese Ubuntu. Probado tras reiniciar: `nvidia-smi` ve la RTX 5070 Laptop (P8 en reposo), PRIME en «on-demand», Secure Boot activo. Efecto no previsto en el primer arranque con 7.0.0-44: el controlador USB 0000:67:00.0 arrancó sin dispositivos (sin teclado interno ITE 0b05:19b6 ni Bluetooth MT7925), cuando con 7.0.0-30 sí estaban; volvieron al reiniciar ese controlador (unbind/bind). Queda `genesis-teclado-rescate.service`, que lo hace solo al arrancar si falta el teclado y lo deja en el registro; falta ver si se repite. asusctl 6.5.0 compilado desde el código oficial (el proyecto pasó de GitLab asus-linux a GitHub opengamingcollective; se comprobó que continúa la misma historia): perfiles, límite de carga (80/100 probado y devuelto a 100), modo de GPU, overdrive y teclado responden; `ppt_*`, `nv_dynamic_boost`, `nv_temp_target` y `nv_tgp` siguen sin valor (R8, igual que en el SSD externo); `nv_base_tgp` = 55. Lee del firmware las curvas de ventilador de fábrica de los tres perfiles (sin curva propia activa), que sustituyen a las de G-Helper como referencia del perfil `ga403wp.json` (copia local, fuera de git, en `hardware/g14-ga403wp/asusctl/2026-12-05-ubuntu-interno/`). Los perfiles los sigue llevando power-profiles-daemon (asusd configurado para no tocarlos). supergfxctl no se instala: la documentación oficial lo da por obsoleto y en conflicto con asusctl. `asusd-user` 6.5.0 se cuelga al arrancar (fallo de tokio en el propio programa) y queda desactivado; no hace falta para lo anterior. Pendiente: que Windows pase su comprobación de C: tras la reducción. Traspaso: `docs/CONTINUAR-EN-UBUNTU.md` | Entorno Linux nativo en el equipo | `docs/CONTINUAR-EN-UBUNTU.md` |
| — | Informativo: BitLocker está desactivado en el disco interno | El proyecto no lo cambia; si se quiere cifrar antes, guardar primero la clave de recuperación fuera del equipo | `RISKS.md` R18 |

## 4. Hitos

| Hito | Estado | Nota |
|---|---|---|
| 0 Consolidación | En curso | Falta lo de §3 (D1, D3, D7, D8) |
| 1 Auditoría del G14 | Hecho (criterio de salida: GPU-0 y HW-1) | HW-1: informe completo y archivado en `hardware/g14-ga403wp/boot/2026-12-04-primer-arranque/equipo-real/`, con cada ruta del perfil marcada; el perfil se corrigió (BAT1). Quedan para el Hito 2 la suspensión (0 suspensiones probadas) y los límites de potencia (R8). Primer arranque real hecho el 2026-12-04: inventario de solo lectura completo (código 0), copiado al pendrive y apagado automático. Hallazgos: AMD Ryzen AI 9 HX 370, BIOS GA403WP.312, RTX 10de:2d58 con nouveau, Wi-Fi MediaTek MT7925 (sin red por cable), batería BAT1 (el perfil decía BAT0; corregido), UAS desactivado para el SSD (va por usb-storage), sin controlador ASoC para el audio ACP 7.0. Antes: Herramientas listas: `genesis-inventory.sh` y `measure-idle.sh`. Ubuntu Server instalado en el SSD externo y probado en VM. En su primer arranque en el equipo hace solo el inventario de solo lectura, lo copia al pendrive UBUNTU2604 y se apaga (`tools/install/Prepare-GenesisPrimerArranque.ps1`, probado en VM con Secure Boot). Para la red, `sudo genesis-wifi` (instalado en el SSD el 2026-12-04 con `tools/install/Update-GenesisSsd.ps1`; probado con una red falsa, sin probar todavía con el Wi-Fi real): el propietario elige la red y escribe la contraseña; se guarda la clave WPA2 derivada, no la contraseña. También admite redes con usuario y contraseña (WPA2-Enterprise, PEAP con MSCHAPv2, como la del instituto), guardando el hash NT y sin comprobar el certificado del servidor; la red del instituto usa FT-802.1X en Windows y no se sabe si acepta 802.1X sin FT. 2026-12-04: el arranque ya muestra su progreso en la pantalla (antes parecía colgado a los 3 s) y el reloj del equipo se trata como hora local, como en Windows. Falta HW-1 completo con sesión iniciada |
| 2 Gestión de hardware | Escrituras probadas en el G14: límites de potencia (HW-2, superado), curvas y límite de carga; falta la prueba larga de HW-3 | Segunda ronda, 2026-12-05, en el Ubuntu del disco interno (kernel 7.0.0-44, NVIDIA 620), `genesis-hwmgr --backend sysfs --read-only` contra el hardware real: capacidades, perfil, GPU, batería, ventiladores (RPM), temperatura de CPU, curvas y límites responden; las escrituras se rechazan con `not_available` y el firmware no cambia (comprobado en sysfs). Dos fallos encontrados y corregidos con pruebas: la BAT1 del GA403WP publica carga (µAh, µA) y no energía, así que capacidad y potencia salían vacías (ahora 67,2 de 73 Wh); y `GetBatteryStatus.charge_limit` devolvía el último valor guardado por Genesis en vez del real del hardware. Además, en solo lectura el arranque ya no intenta aplicar los ajustes ni deja un «error» en la auditoría en cada arranque (queda `skipped`). Inventario repetido con ese kernel (`hardware/.../inventory/2026-12-05-ubuntu-interno-k44/`): 15 de 15 rutas del perfil presentes, GPU-0 se mantiene (RTX y su audio solos en el grupo 18), `nv_temp_target` heredado lee 75. `GetGpuState.mode` es el modo elegido (por defecto `eco`), no el medido: con la RTX encendida responde `eco` y `dgpu_powered: true`, como dice la API. Primera ronda en el G14 (2026-12-04): `genesis-hwmgr.service` en bucle de reinicios (código 2: el backend sysfs exigía `--allow-hardware-writes`) y G-Helper congelado al cambiar ajustes (4 intentos × 5 s por llamada sin anfitrión). Corregido el 2026-12-05: modo `--read-only` (`ReadOnlyBackend`, con pruebas) y `ResilientAcpiGateway` en el cliente (sin anfitrión responde al momento; reconecta solo; comprueba cada 10 s), 120 pruebas del cliente. Antes, 2026-12-04: `genesis-hwmgr` compilado en el Ubuntu del SSD (Rust 1.93) y como servicio en 127.0.0.1:47800 con el backend sysfs **sin escritura** (se activa en la fase de pruebas). G-Helper de Genesis (`forks/g-helper`, `GENESIS.md`): la misma app con la costura en `AsusACPI.CallMethod` hacia `AsusAcpiTranslator`; instalado en la VM al iniciar sesión. Probado en WSL con el backend simulado: conecta, lee el estado de la GPU, aplica el modo (`SetPowerProfile`) y rechaza con motivo lo que no aplica al GA403WP (`hardware/g14-ga403wp/vm/2026-12-04-probar-todo-3.log`: 9 de 9) |
| 3 Virtualización gráfica | En curso | VM de Windows con KVM, UEFI con Secure Boot (OVMF), TPM 2.0 emulado (swtpm) y gráficos virtuales sin aceleración (VGA estándar, 1920x1200). Sin la RTX: el paso por VFIO espera a GPU-1/GPU-2 |
| 4 Windows visible | Primera versión funcionando en el G14 | 2026-12-04: **Genesis Network Manager** (2026-12-05, sin probar en el G14): el Wi-Fi del portátil desde Windows con la app Genesis Red (bandeja) y `genesis-netd` sobre NetworkManager en el anfitrión (WPA2/WPA3, WPA2-Enterprise PEAP, guardadas, conexión automática; claves solo en el anfitrión, root 0600, nunca en órdenes ni registros); 18 pruebas del servicio y 4 del cliente. Primera ronda: Wi-Fi de casa sin conectar porque solo estaba guardada la red del instituto. Segunda versión: Segunda versión (2026-12-04, sin probar en el G14): controladores virtio (red virtio-net, balón, vsock), agente de QEMU, SMBIOS del G14 en Windows (sin números de serie), sonido por PipeWire (`ich9-intel-hda`) y BitLocker quitado del disco de la VM (decisión del propietario: la clave de recuperación no estaba guardada). Primera versión: Windows 11 Pro instalado sin intervención en `/var/lib/genesis/vm/windows.qcow2` del SSD (49 min). Ubuntu inicia sesión solo en tty1 y abre `genesis-sesion` (cage + `genesis-windows`) a pantalla completa; al apagar Windows se apaga el equipo y al apagar Ubuntu se le pide a Windows que se apague. Probado en WSL con el mismo lanzador: llega al escritorio con inicio de sesión automático, red por NAT y teclado español. Primer intento en el G14 (2026-12-04): cage no arrancó (EGL fallaba al tocar la RTX con nouveau); corregido: cage solo en la GPU AMD, reintento por software y nouveau fuera del arranque. Segundo intento: cage ya abre el panel con aceleración (Radeon 890M, 2880x1800 a 120 Hz); fallaba swtpm por AppArmor; corregido. **Tercer intento (2026-12-04): funciona en el G14**: al elegir «ubuntu», Windows se abre solo a pantalla completa (confirmado por el propietario). Sin audio (falta el controlador ASoC del anfitrión) |
| 5 GPU y energía | Preparado, sin probar (la primera ronda no llegó a arrancar la RTX: el Windows anterior seguía abierto) | 2026-12-05: `genesis-modo` apaga Windows antes de cambiar de modo y la sesión lo vuelve a abrir; si falla con la RTX se abre en modo virtual; RTX en puerto PCIe propio, batería ACPI virtual (`bateria-virtual.asl`, la pide el controlador de NVIDIA para portátiles) y vBIOS si se puede leer (`genesis-rtx rom`). Antes: 2026-12-04: modo `rtx` (`sudo genesis-modo rtx`): `genesis-rtx` pasa la RTX y su audio a vfio-pci solo si están solos en su grupo (GPU-0), sin ACS override; QEMU con VFIO, IVSHMEM y SPICE; `looking-glass-client` B8-rc1 compilado y servicio de Looking Glass en Windows; el controlador de NVIDIA lo pondrá Windows Update. Faltan GPU-1 y GPU-2 en el G14. Obligatorio antes del uso diario |
| 6 Orquestador | Prototipo de lógica | `genesis-core`, `genesis-broker`; sin libvirt |
| 7 Compartimentación | Primer dominio funcionando (prototipo) | Navegador aislado desechable (DOM-6, Fase 1 del modo autónomo, 2026-12-05): ver DOM-6 y `DOMINIO_NAVEGADOR.md` |
| 8 Integración Windows | Diseñado | |
| 9 G-Helper integrado | Prototipo de software | Ver §5 |
| 10 Endurecimiento | Diseñado | |
| 11 Uso real | No iniciado | |
| 12 Distribución instalable | No iniciado | A propósito (encargo §27). Incluye la investigación de una distribución propia muy ligera que sustituya a Ubuntu Server (D10) |

## 5. Requisitos

### Experiencia

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| EXP-1 | Diseñado | `USER_EXPERIENCE.md`; Hito 4 |
| EXP-2 | Diseñado | `ARCHITECTURE.md` §2 |
| EXP-3 | Diseñado | `USER_EXPERIENCE.md`; en la fase 1, entrar en modo juego reinicia Windows (ADR-0011) |
| EXP-4 | Investigado | `WINDOWS_INTEGRATION.md` |
| EXP-5 | Prototipo | Solo la política de enrutado: `genesis-broker::decide` (D2) |
| EXP-6 | Investigado | STAB-2, STAB-4 |
| EXP-7 | Investigado | GPU-5, GPU-6 |
| EXP-8 | Diseñado | STAB-5 |
| EXP-9 | Diseñado | `SECURITY.md` §4; combinación SAK pendiente de HW-4 |
| EXP-10 | Diseñado | `genesis-broker` reduce confirmaciones con permisos temporales |
| EXP-11 | Investigado | `gpu-virtualization.md` §6 |

### Seguridad

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| SEC-R1 | Diseñado | `THREAT_MODEL.md`; G1 |
| SEC-R2 | Prototipo | Políticas en servicios del anfitrión: `policy.rs`, `genesis-broker`, `gpu_lease.rs` |
| SEC-R3 | Diseñado | `SECURE_BROKER.md`; `competitive-and-agents.md` |
| SEC-R4 | Diseñado | Ídem |
| SEC-R5 | Diseñado | `STORAGE.md` |
| SEC-R6 | Diseñado | `NETWORKING.md`, `STORAGE.md` |
| SEC-R7 | Diseñado | ADR-0007 |
| SEC-R8 | Investigado | Secure Boot activo [MED]; cifrado solo tras verificar la recuperación |
| SEC-R9 | Diseñado | `RECOVERY.md` |
| SEC-R10 | Prototipo | Auditoría JSON por línea en `genesis-hwmgr` |

### Rendimiento

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| PERF-1 | Investigado | Sin líneas base. BASE-2, GPU-7 |
| PERF-2 | Investigado | BASE-5 |
| PERF-3 | Investigado | BASE-3 |
| PERF-4 | Diseñado | E-UX1 |

### Energía

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| PWR-R1 | Prototipo | Lógica con doble barrera (`gpu.rs`, `gpu_lease.rs`) y backend sysfs. Que Eco saca la RTX del bus está medido en Windows [MED]; en Linux, sin probar (GPU-3). La segunda barrera solo existe en la lógica: el contrato C5 (orquestador → `genesis-hwmgr`) no tiene transporte todavía |
| PWR-R2 | Diseñado | `POWER_MANAGEMENT.md`; G4 |
| PWR-R3 | Diseñado | PWR-1…5 |

### G-Helper

Todas las funciones marcadas «Prototipo» funcionan contra el backend simulado y el servidor de laboratorio. Ninguna se ha probado en el hardware.

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| GH-1 | Prototipo | `SetPowerProfile`; HW-5 |
| GH-2 | Prototipo | Perfiles `custom1`/`custom2` con curvas y límites |
| GH-3 | Prototipo | `RequestGpuTransition{eco}`; GPU-3 |
| GH-4 | Prototipo | Ídem |
| GH-5 | Diseñado | Consola nativa, pendiente de D5 |
| GH-6 | Prototipo | Histéresis de 5 s; STAB-3 |
| GH-7 | Prototipo | `SetAutoPolicy` |
| GH-8 | Prototipo | Ídem que PWR-R1 |
| GH-9 | Prototipo | 3 ventiladores; HW-2 |
| GH-10 | Prototipo | Validación contra la cota medida; HW-2. 2026-12-05: curvas de fábrica leídas del firmware con asusctl. La Quiet de fábrica baja de la cota actual a temperatura alta (32 % desde 78 °C frente a 41 % a 100 °C), así que no sustituye a la cota sin decisión del propietario |
| GH-11 | Prototipo | HW-1 |
| GH-12 | Prototipo | CPU en el anfitrión; GPU desde el invitado (v1.1) |
| GH-13 | Prototipo | Descarga de batería; APU por RAPL pendiente |
| GH-14 | Probado | HW-2 superado (2026-12-05): `genesis-hwmgr` con escritura limita el APU (Turbo 25/25/35 W → 26,8 W) volviendo a escribir los límites 3 s después del cambio de modo. Falta probarlo desde G-Helper en la VM |
| GH-15 | Prototipo | Dynamic Boost limitado a 15 W; sin Dynamic Boost en la VM |
| GH-16 | Probado | 2026-12-05 en el G14: curva propia aplicada con `pwm_enable=1` (ventilador CPU de 2600 a 3100 RPM en reposo), curva bajo la cota rechazada con `out_of_range` y vuelta a fábrica con `pwm_enable=3`. Requisito: que no corra asusd a la vez, porque reescribe sus curvas al momento |
| GH-17 | Probado | 2026-12-05 en el G14: 60, 80 y 100 se aplican y se leen; 70 se rechaza. Falta ver que la carga se detiene (HW-3 completo) |
| GH-18 | Prototipo | HW-1 |
| GH-19 | Prototipo | Solo brillo |
| GH-20 | Diseñado | Lo aplica el compositor; HW-6 |
| GH-21 | Diseñado | Eventos v1.1; HW-4 |
| GH-22 | Prototipo | Ajustes revalidados al cargarse |
| GH-23 | Prototipo | Fork de G-Helper con los dos backends (`forks/g-helper`); probado en WSL contra `genesis-hwmgr` simulado; falta el G14 |
| GH-24 | Prototipo | `HARDWARE_API.md` + esquema + `genesis-hwmgr`: versión, esquemas cerrados, límites, autorización, registro, errores, idempotencia, abuso, estados transitorios y recuperación. **La autenticación no está implementada**: el laboratorio atribuye la identidad por argumento y el transporte vsock está sin probar |
| GH-25 | Prototipo | Sin operaciones genéricas; lista cerrada de sysfs |

### Estabilidad

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| STAB-R1 | Investigado | GPU-4, STAB-1 |
| STAB-R2 | Investigado | STAB-2 |
| STAB-R3 | Diseñado | STAB-5 |
| STAB-R4 | Investigado | STAB-4 |
| STAB-R5 | No investigado | Hibernación |

### Dominios

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| DOM-1 | Diseñado | |
| DOM-2 | Investigado | Anti-trampas: solo Consola nativa |
| DOM-3 | Diseñado | Fase 2: GPU-2 + D6 |
| DOM-4 | Diseñado | |
| DOM-5 | Diseñado | |
| DOM-6 | Prototipo probado (navegador) | 2026-12-05, Fase 1: Chromium en una VM Debian desechable con ventana por waypipe/vsock y borde de color del anfitrión; `tools/dominios/navegador/demo.py` 9 de 9 en el G14 (marco, DNS e Internet, loopback del anfitrión inalcanzable, limpieza total al cerrar). Fase 3 (2026-12-05): se abre desde Inicio de Windows como «Chrome (aislado)» (Google Chrome), con barra de título de Windows y sesión de reserva (0,2 s); `tools/shell/prueba-e2e.py` 16 de 16. Fase 4 (2026-12-05): las descargas van a una cuarentena del anfitrión y nunca a Windows (`CANAL_SEGURO.md`); ClamAV y entrega a Windows solo con «Guardar» del usuario; Windows no recibe ni la imagen ni las teclas de Chrome (medido); una ventana de Windows delante esconde el marco (Fase 5); `prueba-e2e.py --descarga --aislamiento` 23 de 23. Falta: aislar la LAN y el portapapeles. `DOMINIO_NAVEGADOR.md` |
| DOM-7 | Diseñado | |

### Operación

| Id | Estado | Evidencia / siguiente paso |
|---|---|---|
| OPS-1 | Diseñado | `RECOVERY.md`, `STORAGE.md` |
| OPS-2 | Diseñado | `RECOVERY.md` |
| OPS-3 | Prototipo | Inventarios de Windows y Linux; perfil de hardware |
| OPS-4 | No investigado | A propósito: no se empieza por la ISO |
| OPS-5 | Prototipo | `HardwareProfile::check()` |

## 6. Entregables del Hito 0

| Entregable | Ruta | Verificación |
|---|---|---|
| Encargo original | `research/inputs/00-encargo-original.md` | Copia literal |
| Consolidación | `research/CONSOLIDATION.md` | — |
| Informes nuevos | `research/findings/` | Con fuentes y etiquetas |
| Inventario medido | `hardware/g14-ga403wp/inventory/2026-12-04-windows/` | [MED] |
| Documentos obligatorios | `docs/` | Ver la lista del encargo §25 |
| Esquema de la API | `api/hardware/genesis.hw.v1.schema.json` | Prueba de coherencia con el código |
| Servicios Rust | `services/` | `cargo test --workspace`: 83 pruebas, pasan; clippy sin avisos |
| Servidor de laboratorio | `genesis-hwmgr` | Probado a mano por TCP local con `hwclient.py` |
| Herramientas | `tools/` | Ver `tools/README.md` |
| Backend de G-Helper | `clients/ghelper-backend/` | Ver su README |
