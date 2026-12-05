# Registro de cambios

Formato basado en «Keep a Changelog». Versionado semántico cuando haya versiones publicables.

## [Sin publicar]

### Añadido (2026-12-05, Fase 5)
- Orden de apilado: una ventana de Windows que tapa al testigo esconde el marco del dominio (`covered`/`uncovered`), y este vuelve a su sitio sin quitar el foco. Prueba de extremo a extremo con el Bloc de notas abierto desde Inicio: 23 de 23.

### Corregido (2026-12-05, Fase 5)
- `restore`/`raise` usaban `scratchpad show`, que esconde el marco si ya se veía. Ahora se mira antes si está visible.

### Añadido (2026-12-05, Fase 4b)
- ClamAV en la cuarentena de descargas: lo infectado se queda sin permisos y no se ofrece a Windows.
- Entrega a Windows con aprobación: aviso «Guardar en Descargas» del agente. Mensajes `download_*` en `genesis.sesion/v1`, transferencia por trozos con SHA-256 y marca de la Web.
- `prueba-e2e.py --aislamiento`: Windows no tiene la imagen de Chrome ni recibe sus teclas. Es una medida, con control positivo. Con `--descarga`: 22 de 22.

### Corregido (2026-12-05, Fase 4b)
- Alt+F4 en Windows (SIGTERM a la sesión) se saltaba la última revisión de descargas.

### Añadido (2026-12-05, Fase 4: canal seguro)
- Cuarentena de descargas del navegador aislado. Copia por el agente de QEMU con la VM tratada como hostil, a `~/.local/share/genesis/cuarentena/<sesión>/` (0700/0600, nombres saneados, límites, manifiesto con SHA-256). Nada pasa a Windows. `prueba-e2e.py --descarga`: 17 de 17 en el G14.
- `docs/CANAL_SEGURO.md`: canales, autenticación, límites, fuzzing y qué no cruza nunca.

### Corregido (2026-12-05)
- `AgenteVM.cerrar()` dejaba abierto el descriptor (el fichero de `makefile()`) y bloqueaba el agente de QEMU para cualquier otro cliente.
- La VM del navegador espera 3 s antes de apagarse al cerrar Chrome, para que el anfitrión recoja las últimas descargas.

### Añadido (2026-12-05, Fases 2 y 3: dominios dentro de Windows)
- `tools/shell/genesis-shell`: compositor de Genesis (sway en modo quiosco). Pone Windows a pantalla completa y los dominios flotando encima con su borde; con `--salida HDMI-1` va en un monitor concreto.
- `services/genesis-lanzador`: protocolo `genesis.sesion/v1` (`api/sesion/genesis.sesion-v1.md`) por vsock, con token por arranque en el SMBIOS, catálogo en el anfitrión, límites y sesión de reserva (abre en 0,2 s).
- `clients/genesis-agente`: agente de Windows. Crea el acceso «Chrome (aislado)» en Inicio y abre ventanas testigo con la barra de título real de Windows.
- `tools/shell/prueba-e2e.py`: prueba de extremo a extremo con teclas reales en Windows. Resultado en el G14: 16 de 16.
- `genesis-windows`: token de sesión por arranque (SMBIOS tipo 11 por fichero, 0600).
- `actualizar-invitado.sh`: instala el agente; con «-» se deja una pieza como está.

### Cambiado (2026-12-05)
- Navegador aislado: Google Chrome del repositorio oficial de Google (clave con la huella comprobada) en lugar de Chromium.

### Corregido (2026-12-05)
- `VirtioVsockTransport` (G-Helper y agente): `viosocklib` no admite E/S asíncrona. Ahora conecta en síncrono y devuelve `SocketSyncStream`.
- `genesis-navegador`: la regla del shell se pone antes de que aparezca el marco (antes había una carrera).

### Añadido (2026-12-05, entorno completo en el Ubuntu del disco interno)
- Modo nativo (`GENESIS_NATIVO=1`) en `tools/install/vm/lib-chroot.sh`: los scripts de la VM se ejecutan en el propio G14, sin WSL ni chroot.
- `tools/install/vm/escritorio.sh`: Windows de Genesis en una ventana del escritorio de Ubuntu (lanzador «Windows (Genesis)», 12 GB y 12 hilos), sin tocar el inicio de sesión ni la tapa.
- `tools/benchmarks/windows/Measure-GenesisCpuLoad.ps1`: carga breve y frecuencia efectiva en Windows (contadores CIM, válidos en Windows en español).

### Añadido (2026-12-05, Fase 1: navegador aislado)
- `tools/dominios/navegador/`: Chromium en una VM Debian 13 desechable (plantilla de solo lectura con hash SHA512 comprobado, capa temporal por sesión), ventana por waypipe sobre vsock hasta un marco con el borde de color que pone el anfitrión, red por passt lanzado por QEMU sin camino al loopback del anfitrión y DNS de la red. `demo.py` lo prueba de punta a punta (9 de 9 en el G14). `docs/DOMINIO_NAVEGADOR.md`.

### Corregido (2026-12-05, preparación del Windows de la VM)
- `invitado.sh`: `go.cmd` pide la elevación de forma explícita; en Windows 11 25H2, Ctrl+Mayús+Intro no elevaba y los instaladores esperaban un aviso de UAC por detrás. `setup.ps1` se niega a seguir sin permisos de administrador e instala los MSI de virtio-win y del agente de QEMU, sin el agente de SPICE.

### Corregido (2026-12-05, `genesis-hwmgr`, límites de potencia)
- Tras aplicar un perfil, los límites del APU se vuelven a escribir 3 s después del cambio de modo, cuando el firmware ya ha puesto los suyos. Probado con escritura en el G14: Turbo con 25/25/35 W → 26,8 W (antes ~80 W).

### Corregido (2026-12-05, `genesis-hwmgr`, probado contra el hardware real en solo lectura)
- Batería que publica carga (µAh, µA) en vez de energía, como la BAT1 del GA403WP: capacidad y potencia se calculan con la tensión.
- `GetBatteryStatus.charge_limit` devuelve el límite leído del hardware; el guardado solo si el backend no lo sabe.
- Arranque en solo lectura sin intentar aplicar ajustes; la auditoría lo registra como `skipped`.

### Probado en el G14 con escritura (2026-12-05)
- Límite de carga 60/80/100 y rechazo de 70.
- Curvas de ventilador: se aplican, se rechazan bajo la cota y vuelven a fábrica. asusd las reescribe si está en marcha: en el anfitrión no pueden convivir.
- Límites de potencia del APU (HW-2, R8 superado): funcionan. 15/15/15 W → 15,0 W y 40/40/40 W → 39,9 W de paquete, frente a ~80 W sin límites. La primera prueba falló porque, tras escribir el modo, el firmware aplica los límites de fábrica con 1–2 s de retraso y pisa los nuevos (la caché del kernel sigue mostrando los escritos). `amd-pmf` no era la causa.

### Comprobado (2026-12-05, Ubuntu del disco interno)
- Arranque dual: menú de GRUB con Windows y entradas de firmware de Windows y OpenCore intactas (solo lectura).
- Salud del SSD interno con `nvme smart-log` y `smartctl`: sin errores de medio, 3 % de desgaste, 12 min acumulados por encima de 90 °C.
- Entorno de desarrollo nativo (paquetes de Ubuntu): Rust (fmt, clippy, 85 pruebas), .NET 10 (119 de 120 en Linux; la de vsock solo aplica en Windows), Python y ShellCheck.
- Controlador NVIDIA 620 abierto con módulos firmados (kernel 7.0.0-44, sin MOK), pendiente de reiniciar.
- asusctl 6.5.0 compilado desde el código oficial: perfiles, carga, modo de GPU, overdrive y teclado funcionan en el GA403WP; límites de potencia sin valor (R8); curvas de ventilador de fábrica leídas del firmware. supergfxctl descartado por obsoleto.

### Añadido (2026-12-04, Hito 0)
- Consolidación de las tres investigaciones previas (`research/CONSOLIDATION.md`) y tres informes nuevos: GPU, G-Helper/ASUS en Linux y competencia/agentes (`research/findings/`).
- Inventario de solo lectura del G14 en Windows (`tools/diagnostics/windows/Get-GenesisInventory.ps1`) y sus datos medidos (`hardware/g14-ga403wp/`).
- Arquitectura revisada «anfitrión compositor, RTX en frío» y ADR 0001–0012.
- Requisitos con identificador, catálogo de experimentos, puertas y criterios de aprobación por arquitectura.
- Especificación `genesis.hw/v1` con esquema JSON comprobado contra el código.
- `genesis-hwmgr`:
  - autorización por dominio;
  - validación contra el perfil del modelo;
  - idempotencia;
  - limitación de frecuencia;
  - auditoría;
  - recorte con batería;
  - vigilante térmico;
  - coordinador de GPU;
  - backend sysfs de lista cerrada;
  - servidor de laboratorio.
- `genesis-core`:
  - máquina de arrendamiento de la RTX con invariantes;
  - admisión de memoria;
  - diario y conciliación;
  - reparto de núcleos.
- `genesis-broker`: política con los defectos del prototipo A corregidos.
- Comprobación de CI de ADR-0001 y flujo de integración continua.
- Cliente C# de `genesis.hw/v1` y traductor DSTS/DEVS para el backend virtualizado de G-Helper (`clients/ghelper-backend/`), con pruebas de integración contra el servidor de laboratorio.
- Herramientas:
  - inventario Linux de solo lectura con prueba sobre un sysfs falso;
  - análisis de frametimes;
  - medición de batería en Windows.
- Documentos de dominios, recursos, broker, almacenamiento, red, recuperación, integración con Windows, experiencia, visión, investigación, rendimiento, implementación, desarrollo e integración de G-Helper.

### Corregido (2026-12-04, revisión interna)
- `genesis-broker`:
  - el origen lo fija el transporte y no la petición (`Request` sin `from`);
  - los permisos se atan a la instancia y al arranque;
  - se confirma lo que va hacia un Disposable;
  - la validación de nombres de fichero es completa.
- `genesis-core` y `genesis-hwmgr`:
  - el orquestador comunica la cuarentena de la RTX (`GpuHold`), y `genesis-hwmgr` no cambia su encendido salvo que esté libre;
  - en la fase 1, la RTX solo se asigna al perfil «Juego»;
  - AI ya no la recibe por defecto.
- `genesis-core`:
  - topología de CPU leída de Linux (los hermanos SMT no siguen la numeración de Windows);
  - tipos de transacción del diario que faltaban.
- Servidor de laboratorio: todas sus conexiones comparten `boot_id`, así que un reintento tras reconectar sigue siendo idempotente.

### Corregido (2026-12-04, revisión independiente)
- `genesis-hwmgr`:
  - unos ajustes guardados no válidos ya no impiden arrancar: se usan los de fábrica y se avisa;
  - la política automática reintenta el cambio de GPU cuando la RTX deja de estar arrendada;
  - ninguna operación de la API desarma el vigilante térmico, que se rearma solo al enfriarse;
  - si la batería no se puede leer, se aplican los límites recortados.
- `genesis-core`:
  - un apagado fallido ya no bloquea la máquina de arrendamiento (`PowerOffFailed`);
  - la aritmética de admisión y de núcleos usa sumas saturadas.
- `genesis-broker`:
  - se sanea lo que envía AI aunque vaya a un dominio de igual confianza;
  - la confirmación de un enlace muestra la URL;
  - el filtro de nombres rechaza más caracteres invisibles y más nombres reservados de Windows.
- Cliente C#:
  - un `retry_after_ms` malformado es un error de protocolo y no una excepción sin capturar;
  - el perfil activo ya no se guarda en caché.
- Inventario de Windows: deja de recoger el sufijo de instancia de los dispositivos, que puede ser un número de serie. Se ha redactado del inventario incluido en el repositorio.
- La comprobación de ADR-0001 revisa todo el repositorio y detecta las etiquetas en prosa y entre comillas.

### Añadido (2026-12-04, comparación con Fedora)
- Informe `research/findings/ubuntu-vs-fedora.md`: Ubuntu 26.04 LTS frente a Fedora 45 como Management OS, con fuentes.
- Experimento OS-1 en `docs/TEST_PLAN.md` §2.1, con los criterios y la regla de decisión fijados antes de medir. Tarea 4 de `MASTER_ROADMAP.md` §3, decisión D9 y riesgo R23 (entradas de arranque y ESP interna).
- `tools/benchmarks/linux/measure-idle.sh`: medición de solo lectura del consumo, la CPU, las interrupciones y la memoria en reposo, con prueba sobre un árbol falso.
- `tools/benchmarks/os_compare.py`: resumen de las pasadas y criterios numéricos de OS-1, con pruebas.
- El propietario confirma los umbrales y la regla de decisión de OS-1 antes de medir (D9).

### Cambiado (2026-12-04, decisión D9)
- El propietario decide usar Ubuntu 26.04 LTS y no comparar con Fedora. OS-1 se cancela: su diseño pasa al anexo de `research/findings/ubuntu-vs-fedora.md` y la tarea de Fedora sale de `MASTER_ROADMAP.md` §3. `measure-idle.sh` se mantiene para PWR-1 y PWR-2.
- SSD externo preparado: 150 GB sin asignar al final del ROG ESD-S1CL. Pendrive con el instalador de Ubuntu Server 26.04.1 en una partición FAT32 aparte. Foto del arranque previa en `hardware/g14-ga403wp/boot/`.

### Añadido (2026-12-04, instalación de Ubuntu en el SSD externo)
- `tools/install/Install-GenesisUbuntuSsd.ps1` y `tools/install/install-ubuntu-ssd.sh`: instalan Ubuntu Server 26.04 mínimo en las particiones 3 y 4 del SSD externo desde Windows con WSL2 (debootstrap), tras comprobar la identidad del disco; GRUB y shim firmados solo en la ESP del SSD, también como `EFI/BOOT/BOOTX64.EFI`, sin escribir en la NVRAM; prueba de arranque en QEMU con Secure Boot sin escribir en el disco; comparación de la ESP interna y del orden de arranque antes y después.
- Sustituyen al instalador gráfico, que se quedó parado en «curtin install». Instalación hecha y probada en VM; registro en `hardware/g14-ga403wp/boot/2026-12-04-instalacion/`. Arrancada en el equipo real el 2026-12-04.
- Inventario automático en el primer arranque: `tools/install/Prepare-GenesisPrimerArranque.ps1` y `preparar-primer-arranque.sh` instalan en la partición 4 el servicio `genesis-primer-arranque` (solo en el equipo real, una sola vez: inventario de solo lectura, arranque, discos y registro del sistema con MAC y números de serie ocultos; copia al pendrive UBUNTU2604 y apagado) y DHCP por cable. Probado en QEMU por el camino real (Secure Boot, shim, GRUB) sin escribir en el disco. Identidad del disco común en `lib-ssd.sh` y `GenesisSsd.ps1`.

### Corregido (2026-12-04, instalación)
- Ubuntu 26.04 genera el initramfs con dracut, no con initramfs-tools: el instalador añade `/etc/dracut.conf.d/50-genesis-usb.conf` y comprueba los módulos con `lsinitrd`. En el SSD ya instalado, usb-storage y uas van como módulos en el initramfs y el resto está integrado en el kernel.

### Añadido (2026-12-04, primer arranque en el G14)
- Primer arranque real de Ubuntu desde el SSD externo, con Secure Boot activado: el servicio `genesis-primer-arranque` hizo el inventario de solo lectura, lo copió al pendrive y apagó el equipo. Resultados en `hardware/g14-ga403wp/boot/2026-12-04-primer-arranque/equipo-real/`.

### Corregido (2026-12-04, primer arranque)
- `configs/hardware/ga403wp.json`: la batería del GA403WP es `BAT1`, no `BAT0` (`charge_limit` y `battery_dir`). Actualizados también el árbol falso de `run-fake-sysfs.sh` y las rutas de `PERFORMANCE.md`, `POWER_MANAGEMENT.md` y `TEST_PLAN.md`.

### Añadido (2026-12-04, Wi-Fi en el SSD)
- `genesis-wifi` (`tools/install/primer-arranque/genesis-wifi.sh`): busca las redes Wi-Fi, pide la contraseña sin mostrarla y guarda en netplan la clave WPA2 derivada (PBKDF2, como `wpa_passphrase`), nunca la contraseña; una red por fichero, `--olvidar` para borrarlas. Aviso al iniciar sesión mientras no haya ninguna red guardada.
- `tools/install/Update-GenesisSsd.ps1` y `actualizar-ssd.sh`: añaden herramientas al Ubuntu ya instalado sin repetir el primer arranque; prueban `genesis-wifi` dentro del sistema instalado con una red falsa. Instalado el 2026-12-04; registro en `hardware/g14-ga403wp/boot/2026-12-04-actualizacion/`.
- `genesis-wifi` admite también redes con usuario y contraseña (WPA2-Enterprise, PEAP con MSCHAPv2): las detecta en el escaneo y guarda el hash NT de la contraseña (`hash:` de wpa_supplicant), no la contraseña. No comprueba el certificado del servidor. MD4 propio por si OpenSSL no lo ofrece, comprobado con los vectores de RFC 1320. Probado con netplan 1.2 del sistema instalado.

### Corregido (2026-12-04, arranque en el equipo)
- La pantalla del portátil se quedaba quieta a los 3 s de arranque y parecía colgado: la última `console=` era ttyS0, así que systemd escribía el progreso en un puerto serie que el G14 no tiene. Ahora `console=ttyS0,115200n8 console=tty0` (instalador y SSD ya instalado, con `update-grub`).
- Ubuntu iba una hora adelantada porque leía como UTC el reloj del equipo, que Windows guarda en hora local. `/etc/adjtime` con `LOCAL` (zona Europe/Madrid), para no cambiarle la hora a Windows al sincronizar por red.

### Cambiado (2026-12-04, Hito 1)
- Hito 1 cumple su criterio de salida: HW-1 (inventario completo y archivado, perfil corregido) y GPU-0 superado para la BIOS GA403WP.312.

### Añadido (2026-12-04, VM de Windows y arranque directo)
- `tools/install/Connect-GenesisSsdWsl.ps1`: conecta el SSD a WSL para trabajar un rato (`-Forzar` si algo tiene «Juegos» abierta, con permiso del propietario; `-Reconectar` si se rompe la conexión; `-Desconectar`).
- `tools/install/vm/`: `paquetes.sh` (QEMU 10.2, OVMF, swtpm, cage), `instalar-windows.sh` y `autounattend.xml` (Windows 11 Pro 25H2 sin intervención, sin activar, cuenta local `genesis` sin contraseña; decisión D4), `arranque-directo.sh` (inicio automático en tty1, resolución 1920x1200 por `PlatformConfig` de OVMF, tapa sin suspender), `genesis-sesion` y `genesis-windows` (cage + QEMU a pantalla completa; Windows apagado → apaga el equipo; Ubuntu apagado → pide a Windows que se apague) y `probar-vm.sh`.
- Windows instalado en el SSD y probado en WSL hasta el escritorio. Registros y capturas en `hardware/g14-ga403wp/vm/`.

### Incidencias (2026-12-04)
- Durante la instalación de paquetes se cortó la conexión de WSL con el SSD (errores de E/S en todo el disco, no en sectores concretos; a la vez Windows volvió a detectar los USB). «Juegos» no se tocó y estaba fuera de línea. Se reconectó, `e2fsck` reparó la raíz de Ubuntu (diario y contadores) y se terminó la instalación sin más errores.

### Corregido (2026-12-04, primer intento en el G14)
- cage no arrancaba en el G14 («DRI2: failed to load driver», «Unable to create the wlroots renderer»): intentaba iniciar EGL también en la RTX con nouveau, que Mesa no soporta en Blackwell. Ahora `genesis-sesion` limita cage a la GPU AMD (`WLR_DRM_DEVICES`), si aun así falla reintenta con dibujado por software (`WLR_RENDERER=pixman`), y nouveau queda fuera del arranque (`/etc/modprobe.d/genesis-sin-nouveau.conf`, ADR-0011) con suspensión en tiempo de ejecución para la RTX sin controlador (regla udev).
- Los registros de la sesión (cage, QEMU y entorno) se guardan en `~/.local/state/genesis/` del SSD, no en `/run`, para poder leerlos desde Windows.
- `paquetes.sh` añade `mesa-vulkan-drivers` y comprueba que está `radeonsi`.

### Corregido (2026-12-04, segundo intento en el G14)
- La GPU no era el problema: en el segundo intento cage arrancó con aceleración (Radeon 890M, radeonsi, panel 2880x1800 a 120 Hz). Fallaba swtpm: AppArmor solo le deja escribir en las carpetas de libvirt y del usuario. `arranque-directo.sh` añade `/var/lib/genesis/vm/tpm` y `/run/user/*/genesis` en `/etc/apparmor.d/local/usr.bin.swtpm` (perfil comprobado con `apparmor_parser`). En WSL no hay AppArmor y no se vio.
- `genesis-sesion` solo reintenta con `pixman` si falla el dibujado de cage, no cuando falla la VM. El registro de swtpm va con los demás en `~/.local/state/genesis/`.

### Probado (2026-12-04)
- Arranque directo a Windows funcionando en el G14: Esc → «ubuntu» → Windows 11 a pantalla completa (confirmado por el propietario).

### Añadido (2026-12-04, Windows como nativo, RTX y control del hardware)
- **G-Helper de Genesis** (`forks/g-helper`, GPL-3.0, base upstream `f4b1435f`; ver `GENESIS.md`): la misma aplicación; en la VM (`C:\ProgramData\Genesis\ghelper.json`) cada llamada ACPI pasa por `AsusAcpiTranslator` hacia `genesis-hwmgr` del anfitrión. Sin actualización automática ni `shutdown /r` en la VM. Compilado como ejecutable único con .NET 10.
- **`genesis-hwmgr` como servicio** en el Ubuntu del SSD (`servicios.sh`): 127.0.0.1:47800, backend sysfs, sin escritura hasta la fase de pruebas (`/etc/genesis/hwmgr.conf`).
- **`genesis-windows` v2**: SMBIOS del G14 (sin números de serie), virtio-net cuando Windows tiene NetKVM, agente de QEMU, balón, vsock, sonido por PipeWire, CD opcional, y modo `rtx` (VFIO + IVSHMEM + SPICE + `looking-glass-client` a pantalla completa) con vuelta al modo virtual si la RTX no está lista.
- **`genesis-rtx`** y **`genesis-modo`**, `genesis-rtx.service`, reglas de vfio y memlock (`arranque-directo.sh`).
- **Dentro de Windows** (`invitado.sh` + `invitado/setup.ps1`, por CD virtual y teclas simuladas, porque el disco venía cifrado): virtio-win 0.1.302 (guest tools), Looking Glass host B8-rc1 y el G-Helper de Genesis como tarea al iniciar sesión; BitLocker quitado (decisión del propietario).
- `looking-glass-client` B8-rc1 compilado en el SSD (Wayland, PipeWire).
- Pruebas en WSL: `probar-todo.sh` (9 de 9: agente, red virtio, Windows → `genesis-hwmgr`, modelo del G14, G-Helper en marcha y conectado, órdenes recibidas, apagado limpio), `vm-ps.sh` (órdenes de PowerShell por el agente), `qga.py`. Lista de la fase de pruebas en `tools/install/vm/README.md`.
- `autounattend.xml` impide el cifrado automático en instalaciones nuevas.

### Corregido (2026-12-04)
- La primera versión de `setup.ps1` añadía el editor WHCP de Microsoft a los editores de confianza de la VM; se quitó de la VM y del script.
- La tarea «GHelper» se creaba con la ruta partida por el espacio de «Program Files»; ahora `Register-ScheduledTask`.
- Órdenes pasadas en línea a `wsl -- bash -c` pierden las variables: una copia de `genesis-windows` acabó en el `/usr/local/bin` de WSL en lugar del SSD (ya borrada). Las comprobaciones van siempre en ficheros de script.

### Corregido (2026-12-05, primera ronda de pruebas en el G14)
- **`genesis-hwmgr`** se reiniciaba en bucle (código 2): el backend sysfs exigía `--allow-hardware-writes` y el servicio no lo llevaba. Nuevo `--read-only` (`ReadOnlyBackend`: lee el hardware real y rechaza toda escritura), con pruebas; el servicio lo usa por defecto.
- **G-Helper** se congelaba al cambiar ajustes sin anfitrión (4 intentos × 5 s por llamada). Nuevo `ResilientAcpiGateway` en `Genesis.HardwareClient`: sin anfitrión responde al momento, reconecta en segundo plano y comprueba cada 10 s que sigue ahí; G-Helper arranca siempre en la VM. Pruebas de integración incluidas (120 en total).
- **RTX**: no llegó a arrancar porque el Windows en modo virtual seguía abierto («Failed to get write lock»). `genesis-modo` apaga Windows antes de cambiar y deja una marca para que `genesis-sesion` lo vuelva a abrir en el modo nuevo; `genesis-windows` no abre un segundo Windows; si Windows falla con la RTX, la sesión lo abre en modo virtual con un aviso.
- **RTX** (preparación): puerto PCIe propio, batería ACPI virtual (`bateria-virtual.asl`, compilada con iasl) y vBIOS si se puede leer (`genesis-rtx rom`).
- El disco de la VM tenía refcounts que QEMU reparó solo tras el cierre brusco; `qemu-img check`: sin errores.

### Añadido (2026-12-05, Genesis Network Manager)
- `services/genesis-netd` (Python, sin dependencias): API `genesis.net/v1` en 127.0.0.1:47801 sobre NetworkManager (escanear, conectar, desconectar, guardadas, olvidar, conexión automática, radio). WPA2, WPA3 (SAE), WPA2/WPA3 y WPA2-Enterprise (PEAP/MSCHAPv2). Las contraseñas van al fichero de conexión (root, 0600), nunca a la línea de órdenes ni al registro. 18 pruebas (Windows y Linux).
- `clients/genesis-red`: `Genesis.NetworkClient` (plazos en todas las llamadas; 4 pruebas, una contra `genesis-netd` real) y la app **Genesis Red** (bandeja de Windows, panel como el de Windows, redes guardadas; `--probar` para pruebas).
- `tools/install/vm/red.sh`: el anfitrión pasa a NetworkManager (netplan `renderer: NetworkManager`; lo anterior en `/etc/genesis/red-antigua/`); `genesis-wifi` abre `nmtui`.
- `actualizar-invitado.sh` + `invitado/actualizar.ps1`: actualizaciones de Windows por el agente de QEMU, sin teclas simuladas.
- `probar-todo.sh` v2: arranca `genesis-hwmgr` con la orden exacta de su servicio, prueba Genesis Red y que G-Helper no se congela y reconecta (15 de 15).
