# Pendiente

Lo aparcado y lo que necesita al propietario, con las órdenes exactas.

## Necesita al propietario

- **chkdsk de C: en Windows nativo.** El volumen NTFS está marcado como sucio (ntfs3 se niega a montarlo; ntfs-3g en solo lectura sí). Desde Windows, como administrador:
  ```
  chkdsk C: /scan
  ```

## Aparcado

- **Cambios de modo hechos fuera de Genesis** (power-profiles-daemon, Fn+F5): devuelven los límites del APU a los de fábrica y `genesis-hwmgr` no se entera (la caché del kernel sigue mostrando los valores escritos). Siguiente idea: vigilar `/sys/firmware/acpi/platform_profile` (inotify o comparación en `tick`) y volver a aplicar el perfil de Genesis.
