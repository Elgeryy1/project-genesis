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
