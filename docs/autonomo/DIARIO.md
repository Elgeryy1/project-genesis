# Diario del trabajo autónomo

Una entrada por bloque de trabajo. Etiquetas: `[MEDIDO]` (en el G14 real), `[SIMULADO]` (backend simulado, VM o datos de prueba), `[NO PROBADO]`.

## 2026-12-05 — Fase 0: higiene

- Entorno completo montado en el Ubuntu del disco interno del G14 (kernel 7.0.0-44): QEMU 10.2.1, OVMF con Secure Boot, swtpm 0.10.1, `genesis-hwmgr` (servicio, solo lectura), `genesis-netd` (servicio), Looking Glass B8-rc1 compilado, lanzador «Windows (Genesis)» en el escritorio. `[MEDIDO]`
- Scripts de `tools/install/vm/` con modo nativo (`GENESIS_NATIVO=1`): los mismos que se usaban desde WSL con chroot ahora corren en el propio G14. `escritorio.sh` sustituye a `arranque-directo.sh` en un Ubuntu con escritorio (no toca el inicio de sesión). `[MEDIDO]`
- Windows 11 25H2 instalado sin intervención en la VM en 11 minutos (KVM nativo). `[MEDIDO]`
- HW-2 (R8) superado: los límites SPL/SPPT/FPPT funcionan; fallaban porque el firmware aplica los de fábrica 1–2 s después de cambiar de modo. `genesis-hwmgr` los vuelve a escribir 3 s después. Turbo 25/25/35 W → 26,8 W de paquete por RAPL. `[MEDIDO]`
- Repositorio público (decisión del propietario). Historial revisado antes: sin claves, tokens, contraseñas reales ni correos (correo oculto de GitHub). Docs que decían «privado» corregidos.
- Pruebas locales equivalentes a la CI: Rust (fmt, clippy, 99 pruebas), .NET (119 de 120 en Linux: la de vsock solo aplica en Windows, la CI la ejecuta en `windows-latest`), Genesis Red 4 de 4, Python, ShellCheck y pruebas con árboles falsos. `[MEDIDO]`
- Preparación del invitado (`invitado.sh`): Windows arranca, se lanza `setup.ps1` como administrador, pero `virtio-win-guest-tools.exe /quiet` lleva más de 20 minutos sin terminar. Se deja correr hasta el límite de 45 minutos del propio script (el encargo pide no interrumpirla).

## 2026-12-05 19:0x — Recibido el prompt «Imagen mínima Project Genesis»
- Complementa al prompt maestro. Se hará al terminar las fases 1-7 y lo aparcado (rama propia, VERSION 1.0.0, genesis-base-files, fastfetch, canal apt propio, pruebas en QEMU [SIMULADO]).
- Recibido también el principio rector «todo dentro de Windows, como una Xbox» (D-A4).

## 2026-12-05 19:15 — Fase 1: navegador aislado
- Plantilla Debian 13 (hash SHA512 comprobado) con Chromium 156 y waypipe en 5 min.
- Fallos encontrados y corregidos con pruebas reales: `-vga none` reinicia el núcleo de Debian en bucle (bochs-display); passt aparte bloqueado por su perfil de AppArmor (socket, epoll y señales) → `-netdev passt` lanzado por QEMU; DNS por el resolvedor del anfitrión imposible con `--no-map-gw` → DNS de la red; waypipe huérfano al cerrar sway; un proceso que no admite señales impedía limpiar.
- `demo.py`: 9 de 9 [MEDIDO] (marco con borde, DNS, HTTPS 200, 6 puertos de loopback del anfitrión inalcanzables, limpieza total).
- Quedan 3 procesos passt de las pruebas que no se pueden parar sin tocar AppArmor (no escuchan nada útil, sin clientes); desaparecen al reiniciar. Anotado en PENDIENTE.
- Windows: el cuelgue de la preparación era UAC (Ctrl+Mayús+Intro no elevaba). Arreglo en `invitado.sh`/`setup.ps1`, pendiente de repetir cuando termine el intento actual.

## 2026-12-05 19:55 — Fase 3: Windows abre Chrome aislado desde Inicio
- `genesis-shell` (sway en modo quiosco) con Windows dentro en el MSI. Cada orden de `exec` va entre comillas porque sway parte las órdenes por las comas. La ventana X11 de sway se reconoce por ser la ventana «wlroots» nueva, ya que no lleva `_NET_WM_PID`.
- `genesis-lanzador` (Rust) y `GenesisAgente` (C#):
  - token por arranque en el SMBIOS tipo 11, pasado por fichero;
  - catálogo en el anfitrión;
  - accesos de Inicio;
  - ventanas testigo.
- Agente instalado en Windows por `actualizar-invitado.sh` (tarea al iniciar sesión, sin administrador).
- vsock no conectaba. Causa: `viosocklib` solo admite E/S síncrona; desde PowerShell (.NET Framework, síncrono) sí conectaba [MEDIDO]. Corregido con `SocketSyncStream`, que también arregla G-Helper.
- El propietario, mirando el MSI: «se abre muy lento, no sale para hacerlo grande, minimizar o cerrar, y eso parece Chromium». Corregido:
  - Google Chrome 158 del repositorio oficial (D-A5);
  - barra de título real de Windows (D-A6);
  - sesión de reserva (D-A7).
- `prueba-e2e.py`: 16 de 16 [MEDIDO]:
  - Inicio → Intro → Chrome visible en 0,2 s;
  - es Google Chrome con el borde de 6 px;
  - hay testigo en Windows;
  - maximizar 1280 → 3840 px y restaurar;
  - Alt+F4 cierra en 0,2 s y la VM se borra.

## 2026-12-05 20:27 — Fase 4: canal seguro y cuarentena de descargas
- `docs/CANAL_SEGURO.md`: qué cruza entre dominios, por qué canal y con qué autenticación. `api/sesion/genesis.sesion-v1.md`: esquema versionado.
- Cuarentena de descargas en `genesis-navegador`:
  - revisa `~/Downloads` de la VM cada 2 s por el agente de QEMU, tratando la VM como hostil;
  - copia a `~/.local/share/genesis/cuarentena/<sesión>/` (0700, ficheros 0600);
  - nombres saneados, límites de tamaño y manifiesto con SHA-256.
- Fallo encontrado con la prueba real: el agente de QEMU atiende a un único cliente. `AgenteVM.cerrar()` cerraba el socket pero no el fichero de `makefile()`, así que la conexión seguía abierta y la cuarentena no podía entrar. Corregido, con una prueba que lo detecta.
- `prueba-e2e.py --descarga`: 17 de 17 [MEDIDO]. Chrome descarga GNU hello 2.12 (1 MB) y el fichero llega a la cuarentena en 3 s, 0600, con su SHA-256 en el manifiesto.
- Pruebas: Python 25 (incluido un fuzz de 20 000 listados y nombres hostiles), Rust 100, .NET (agente 14, HardwareClient 123 + 4 de `SocketSyncStream`).

## 2026-12-05 21:10 — Fase 4b: antivirus, entrega a Windows y aislamiento medido
- **ClamAV** (paquete de Ubuntu, firmas firmadas por `freshclam`) en la cuarentena. Analiza por lotes y con `nice`; cada llamada tarda 10 s y usa 1 GB [MEDIDO]. EICAR queda parado, en modo 000 y no se ofrece.
- **Entrega a Windows con aprobación** (`download_ready` → aviso «Guardar en Descargas» → trozos por el canal de sesión). El agente escribe con los permisos del usuario, comprueba el SHA-256 y pone la marca de la Web (D-A11).
- **Aislamiento medido.**
  - El `screendump` de Windows bajo Chrome solo tiene el testigo: el 99 % del área, con una diferencia de 227/255 frente a Chrome.
  - Lo que se teclea en Chrome no llega a Windows: `GetLastInputInfo` da 0 cambios, y el control positivo da 1.
- **Fallos encontrados por la prueba real.**
  - El HMP de QEMU mueve el ratón en relativo y no sirve para hacer clic en un punto. Ahora se pulsa con UI Automation desde la sesión del usuario: es el clic de verdad sobre el botón.
  - La prueba leía una línea del registro de una pasada anterior. Ahora filtra por la hora de Windows del inicio.
  - **Alt+F4 en Windows** llega al lanzador, que manda SIGTERM, y ese camino se saltaba la última revisión de descargas: lo recién descargado se perdía. `barrido_final()` sirve ahora para los dos finales, marco cerrado y SIGTERM.
- `prueba-e2e.py --descarga --aislamiento`: **22 de 22** [MEDIDO].
- Pruebas: Python 27, Rust 16 de la biblioteca del lanzador, .NET SessionClient 35.

## 2026-12-05 21:25 — Fase 5: integración de extremo a extremo
- Flujo completo medido en el G14 con la VM de Windows ya preparada (`prueba-e2e.py --descarga --aislamiento`, **23 de 23**):
  - Inicio → «Chrome (aislado)» en 0,2–0,4 s;
  - borde y testigo;
  - el Bloc de notas delante esconde a Chrome y, al cerrarlo, vuelve;
  - Windows no tiene su imagen ni sus teclas;
  - descarga, cuarentena, antivirus y «Guardar»;
  - maximizar y restaurar;
  - Alt+F4: la VM se destruye en 0,7 s, contando la última revisión de descargas.
- Orden de apilado resuelto (D-A12). Se esconde 0,6–1,0 s después de abrir la ventana delante; vuelve al instante al cerrarla, porque el testigo pasa al frente y manda `raise`.
- Registro de eventos `covered`/`uncovered` en el agente y en el lanzador.

### 2026-12-05 — genesis-sesion arranca genesis-shell
- `genesis-sesion` usa ahora `genesis-shell` en modo virtual (y `cage` en modo RTX o con `~/.genesis-sin-shell`). `genesis-shell` sale con el código de Windows.
- `tools/shell/probar-shell.sh`: 8/8 `[SIMULADO]` (sway headless, Windows y lanzador falsos, apagado sustituido por un `echo`). Aún no está en CI: necesita sway en el runner.
- Sin instalar en `/usr/local/bin` todavía: la sesión en marcha usa la copia anterior.
