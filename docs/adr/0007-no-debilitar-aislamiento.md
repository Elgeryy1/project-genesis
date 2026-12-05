# ADR-0007 — No se debilita el aislamiento para conseguir compatibilidad o rendimiento

- Estado: Aceptada
- Fecha: 2026-12-04

## Decisión
Quedan prohibidos por defecto: parche ACS override, `allow_unsafe_interrupts`, IOMMU en modo laxo (`iommu=pt` se permite solo para dispositivos del anfitrión si se mide y justifica), ocultar el hipervisor o falsificar SMBIOS para engañar a anticheat o DRM, desactivar automáticamente VBS/HVCI en invitados, desactivar AppArmor/seccomp de QEMU, KSM entre dominios de distinta confianza.

## Contexto y evidencia
Encargo §11. [MED] El Windows nativo actual ya ejecuta VBS con HVCI y Secure Launch: la línea base de rendimiento incluye su coste, así que desactivarlo en el invitado sería comparar en condiciones distintas.

## Consecuencias
Algunos juegos con anticheat que bloquea VMs no funcionarán en el invitado. Se documentan como incompatibles y se ofrece la alternativa legítima (perfil de arranque nativo o Windows nativo).

## Condiciones para reconsiderarla
Solo con medición, análisis en `THREAT_MODEL.md` y un ADR nuevo por cada excepción concreta.
