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
- Nada de terceros no redistribuible (Windows, controladores de NVIDIA, firmware) entra en ningún artefacto del proyecto.
