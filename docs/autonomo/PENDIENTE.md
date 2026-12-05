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
- Portapapeles: comprobar que lo copiado en Chromium no llega al de GNOME ni a Windows sin pasar por el canal de la Fase 4.
