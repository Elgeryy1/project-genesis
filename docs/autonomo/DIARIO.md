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
