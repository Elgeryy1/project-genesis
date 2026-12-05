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
- Entregarlas a Windows solo con aprobación del usuario: aviso del agente («Hay una descarga nueva: ¿guardarla en Descargas?») y copia por un canal propio, nunca automática.
- Análisis antivirus en el anfitrión antes de entregarlas (ClamAV desde los repositorios de Ubuntu, sin firmas de terceros no oficiales).
- Limpieza de la cuarentena: hoy no se borra nada. Propuesta: 30 días.

## Ventanas de dominio dentro de Windows (Fase 3)
- **Orden de apilado.** El marco del dominio siempre está por encima de Windows. Si otra ventana de Windows pasa al frente, Chrome la sigue tapando hasta que se minimiza. Siguiente idea: que el agente avise cuando el testigo deja de estar en primer plano (`WM_ACTIVATE` / `GetForegroundWindow`) y que el anfitrión mande el marco al scratchpad o lo recorte.
- **Botones duplicados.** Chrome dibuja dentro sus propios botones de minimizar, maximizar y cerrar, además de los de la barra de Windows. Su X funciona (cierra la sesión); los otros dos no hacen nada dentro del marco.
- **Minimizar desde la barra de tareas y restaurar** está implementado (`minimize`/`restore` → scratchpad), pero la prueba automática no lo cubre: hace falta el ratón sobre la barra de tareas.
- **Actualizaciones de Chrome.** Las sesiones no se actualizan. Hay que rehacer la plantilla periódicamente (`tools/dominios/navegador/plantilla.sh --rehacer`); falta un temporizador que lo haga solo.
- **Arranque en el producto.** Hoy `genesis-shell --salida HDMI-1` se lanza a mano desde el escritorio. Falta integrarlo en `genesis-sesion` (inicio de sesión sin escritorio de Ubuntu).
