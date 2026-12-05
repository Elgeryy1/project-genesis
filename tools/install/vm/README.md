# tools/install/vm — Windows dentro del Ubuntu del SSD

Todo se ejecuta como root en la distribución Ubuntu de WSL con el SSD conectado (`tools/install/Connect-GenesisSsdWsl.ps1`, con `-Forzar` si «Juegos» está bloqueada, y `-Desconectar` al acabar). Los scripts usan el QEMU, el OVMF y el swtpm del propio Ubuntu del SSD (chroot), los mismos que en el G14.

## Orden de instalación

| Paso | Script | Qué hace |
|---|---|---|
| 1 | `paquetes.sh` | QEMU, OVMF, swtpm, cage y Mesa |
| 2 | `instalar-windows.sh` + `autounattend.xml` | Windows 11 Pro sin intervención en `/var/lib/genesis/vm/windows.qcow2` |
| 3 | `servicios.sh` | PipeWire, SPICE, `genesis-hwmgr` (servicio, solo lectura) y `looking-glass-client` B8-rc1 |
| 4 | `arranque-directo.sh` | Inicio automático en tty1 → `genesis-sesion`; RTX (`genesis-rtx`, `genesis-modo`, servicio, vfio, memlock); nouveau fuera; AppArmor de swtpm; resolución 1920x1200; PipeWire |
| 5 | `invitado.sh` + `invitado/setup.ps1` | Dentro de Windows: controladores virtio y agentes, Looking Glass y el G-Helper de Genesis (CD virtual y teclas simuladas; solo la primera vez) |
| 6 | `red.sh` | Genesis Network Manager en el anfitrión: NetworkManager + `genesis-netd` (127.0.0.1:47801) |
| 7 | `actualizar-invitado.sh` + `invitado/actualizar.ps1` | Actualiza G-Helper de Genesis e instala Genesis Red, por el agente de QEMU |
| — | `probar-vm.sh`, `probar-todo.sh`, `vm-ps.sh` | Pruebas en WSL (ver abajo) |

## Piezas en el Ubuntu del SSD

| Pieza | Dónde | Para qué |
|---|---|---|
| `genesis-sesion` | `/usr/local/bin` | cage solo en la GPU AMD; registros en `~/.local/state/genesis/` |
| `genesis-windows` | `/usr/local/bin` | QEMU: modo `virtual` (VGA, ventana GTK) o `rtx` (VFIO + Looking Glass); SMBIOS del G14; agente; balón; vsock; sonido |
| `genesis-rtx` | `/usr/local/sbin` | `estado`, `vfio`, `anfitrion`; comprueba GPU-0 antes de pasar la RTX |
| `genesis-modo` | `/usr/local/sbin` | `sudo genesis-modo virtual|rtx` |
| `genesis-hwmgr.service` | systemd | `127.0.0.1:47800`, backend sysfs en **solo lectura** (`--read-only`) hasta la fase de pruebas (`/etc/genesis/hwmgr.conf`) |
| `genesis-netd.service` | systemd | Gestor de red para Windows (`services/genesis-netd`), 127.0.0.1:47801 |
| `/etc/genesis/red-antigua/` | — | Configuración de red anterior (netplan), guardada al pasar a NetworkManager |
| `genesis-rtx.service` | systemd | Prepara la RTX al arrancar si el modo es `rtx` |
| `/etc/genesis/vm.conf` | — | Memoria, CPU, modo de gráficos |
| `genesis-qga` | `/usr/local/bin` | Cliente del agente de QEMU (`qga.py`) |

## Piezas dentro de Windows

| Pieza | Para qué |
|---|---|
| virtio-win 0.1.302 (`virtio-win-guest-tools`) | Red virtio, balón, vsock, pantalla virtio, agente de QEMU y de SPICE |
| Looking Glass host B8-rc1 | Captura de la RTX para verla en el panel (modo `rtx`); incluye pantalla virtual (IDD) |
| G-Helper de Genesis (`forks/g-helper`, ver `GENESIS.md`) | Misma app; sus órdenes de hardware van a `genesis-hwmgr`; nunca se congela si Ubuntu no responde |
| Genesis Red (`clients/genesis-red`) | El Wi-Fi del portátil desde Windows: icono en la bandeja, redes, conectar, guardadas, conexión automática |
| Controlador de NVIDIA | Lo instala Windows Update la primera vez que vea la RTX (modo `rtx`) |

## Segunda ronda de pruebas en el G14

Primera ronda (2026-12-04): arranque, sonido, teclas Fn y vuelta al modo virtual bien; fallaron `genesis-hwmgr` (bucle de reinicios: no tenía modo de solo lectura), G-Helper (se congelaba al no haber anfitrión), la RTX (en realidad no se llegó a probar: el Windows anterior seguía abierto y tenía el disco bloqueado) y el Wi-Fi de casa (no estaba guardado). Todo corregido y probado en WSL (`hardware/g14-ga403wp/vm/2026-12-05-probar-todo-3.log`: 15 de 15).

| # | Prueba | Cómo | Se espera |
|---|---|---|---|
| 1 | Arranque | Esc → «ubuntu» | Windows a pantalla completa |
| 2 | Wi-Fi desde Windows | Icono de barras de Genesis Red (bandeja) → elegir la red de casa → contraseña → Conectar | Conecta; Windows tiene Internet; al reiniciar se conecta sola |
| 3 | Red del insti | Igual, con usuario y contraseña | Conecta (sin comprobar el certificado del servidor) |
| 4 | G-Helper | Abrirlo desde la bandeja | Ve el G14 y muestra RPM, temperaturas y batería; no se congela al tocar nada (las escrituras se rechazan: solo lectura) |
| 5 | Escrituras | Ctrl+Alt+F2 → `echo GENESIS_HWMGR_ESCRITURA=--allow-hardware-writes \| sudo tee /etc/genesis/hwmgr.conf` → `sudo systemctl restart genesis-hwmgr` → Ctrl+Alt+F1 → cambiar Silencio/Equilibrado/Turbo, límite de carga 80 %, una curva | Se aplica y se nota |
| 6 | RTX | Ctrl+Alt+F2 → `sudo genesis-modo rtx` | Windows se apaga y vuelve a abrirse solo con Looking Glass; Windows Update instala el controlador de NVIDIA |
| 7 | RTX dos veces | Apagar Windows desde dentro, encender, repetir | La RTX sigue funcionando (GPU-2) |
| 8 | Si la RTX falla | — | Windows se abre solo en modo virtual con un aviso; `genesis-rtx estado` y los registros |
| 9 | Juego | Con la RTX | Que vaya; anotar FPS |
| 10 | Volver | `sudo genesis-modo virtual` | Windows se apaga y se vuelve a abrir en modo virtual |

Si algo falla: apagar, arrancar el Windows normal y decírselo a Claude; los registros quedan en `~/.local/state/genesis/` del SSD y Claude los lee desde Windows.
