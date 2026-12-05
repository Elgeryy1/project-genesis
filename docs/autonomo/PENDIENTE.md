# Pendiente

Lo aparcado y lo que necesita al propietario, con las órdenes exactas.

## Necesita al propietario

- **chkdsk de C: en Windows nativo.** El volumen NTFS está marcado como sucio (ntfs3 se niega a montarlo; ntfs-3g en solo lectura sí). Desde Windows, como administrador:
  ```
  chkdsk C: /scan
  ```

## Aparcado

- **Cambios de modo hechos fuera de Genesis** (power-profiles-daemon, Fn+F5): devuelven los límites del APU a los de fábrica y `genesis-hwmgr` no se entera (la caché del kernel sigue mostrando los valores escritos). Siguiente idea: vigilar `/sys/firmware/acpi/platform_profile` (inotify o comparación en `tick`) y volver a aplicar el perfil de Genesis.

## Procesos passt de prueba (2026-12-05)
- Tres procesos `passt` de las primeras pruebas del navegador siguen vivos (sockets en `/tmp/genesis-navegador-*`, sin clientes). Su perfil de AppArmor no admite señales de fuera y no he querido desactivar el perfil. Desaparecen al reiniciar; si molestan: `sudo aa-complain /usr/bin/passt && pkill -x passt.avx2 && sudo aa-enforce /usr/bin/passt`.

## Navegador aislado: LAN y portapapeles
- La VM llega a la LAN (router incluido). Falta un espacio de nombres de red con nftables propio, sin tocar el cortafuegos del anfitrión.
- Portapapeles: comprobar que lo copiado en Chrome no llega al de GNOME ni a Windows sin pasar por el canal de la Fase 4.

## Descargas en cuarentena (Fase 4)
- Hecho y medido (22 de 22): ClamAV, aviso en Windows y entrega aprobada con SHA-256 y marca de la Web.
- Limpieza de la cuarentena: hoy no se borra nada. Propuesta: 30 días, con un temporizador de systemd de usuario.
- `clamd` en vez de `clamscan`: evita los 10 s y 1 GB de cada análisis, a cambio de 1 GB residente siempre. Decidirlo con datos de uso.
- Aislamiento del **ratón** no medido: hace falta un inyector de puntero en Wayland (`wlrctl` o `ydotool`) para repetir la prueba de `GetLastInputInfo` con movimientos.
- La prueba de aislamiento supone que nadie usa el portátil durante la medida: cualquier entrada real daría un falso positivo.

## Ventanas de dominio dentro de Windows (Fase 3)
- **Orden de apilado: resuelto (Fase 5, D-A12).** Si una ventana de Windows tapa al testigo, el marco se esconde, y vuelve cuando deja de taparlo. Queda una limitación: si la tapa solo en parte, se esconde Chrome entero (sway no recorta ventanas) y se ve el testigo con el nombre del dominio.
- **Botones duplicados.** Chrome dibuja dentro sus propios botones de minimizar, maximizar y cerrar, además de los de la barra de Windows. Su X funciona (cierra la sesión); los otros dos no hacen nada dentro del marco.
- **Minimizar desde la barra de tareas y restaurar** está implementado (`minimize`/`restore` → scratchpad), pero la prueba automática no lo cubre: hace falta el ratón sobre la barra de tareas.
- **Actualizaciones de Chrome.** Las sesiones no se actualizan. Hay que rehacer la plantilla periódicamente (`tools/dominios/navegador/plantilla.sh --rehacer`); falta un temporizador que lo haga solo.
- **Arranque en el producto.** Hoy `genesis-shell --salida HDMI-1` se lanza a mano desde el escritorio. Falta integrarlo en `genesis-sesion` (inicio de sesión sin escritorio de Ubuntu).

## Sesión (2026-12-05)
- Instalar el nuevo `genesis-shell`/`genesis-sesion` y probar un arranque real (hoy solo `[SIMULADO]`).
- Meter `tools/shell/probar-shell.sh` en CI (instalar sway en el runner).
- El lanzador tenía dos VMs de navegador precalentadas a la vez (2 GB cada una): revisar que solo quede una.
