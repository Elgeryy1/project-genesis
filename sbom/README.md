# SBOM — inventario de software

Cada compilación que salga del laboratorio debe llevar su inventario de componentes en formato **CycloneDX 1.6 JSON**:
- servicios Rust;
- cliente .NET;
- más adelante, la imagen del Management OS.

| Componente | Herramienta | Salida |
|---|---|---|
| Workspace Rust (`services/`) | `cargo cyclonedx --format json` (crate `cargo-cyclonedx`) | `sbom/services-<versión>.cdx.json` |
| Cliente .NET (`clients/ghelper-backend/`) | `dotnet CycloneDX` (herramienta `CycloneDX`) | `sbom/ghelper-backend-<versión>.cdx.json` |
| Imagen del anfitrión (Hito 10) | `syft` sobre la imagen | `sbom/host-image-<versión>.cdx.json` |

Normas:
- Las dependencias de Rust están fijadas en `services/Cargo.lock`. Hoy el workspace solo depende de `serde` y `serde_json`.
- La CI generará el SBOM y ejecutará `cargo audit` y `cargo deny` cuando el repositorio tenga remoto. Hoy no hay ningún SBOM generado: las herramientas no están instaladas en el equipo y no se instalan sin autorización.
- Nada de terceros no redistribuible (Windows, controladores de NVIDIA, firmware, Google Chrome) entra en ningún artefacto del proyecto.
- Plantilla del navegador aislado (se genera en cada equipo, no se publica): Debian 13 genericcloud (SHA512 de cloud.debian.org), `google-chrome-stable` del repositorio oficial de Google (clave con la huella `EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796` comprobada por `plantilla.sh`), `waypipe` y `qemu-guest-agent` de Debian.
- Agente de Windows (`clients/genesis-agente/`) y Genesis Red: solo la biblioteca estándar de .NET; las pruebas, xunit.
- Dependencias del anfitrión (paquetes de Ubuntu 26.04, no se redistribuyen):
  - `clamav` 1.5.4 (antivirus de la cuarentena, opcional; firmas firmadas descargadas por `freshclam` de los espejos oficiales de ClamAV);
  - solo para `tools/shell/prueba-e2e.py`: `wtype` (teclas en Wayland), `grim` y `python3-pil` (capturas).
