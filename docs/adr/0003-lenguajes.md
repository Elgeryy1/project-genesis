# ADR-0003 — Lenguajes: Rust en el anfitrión, C# en Windows, Python para herramientas

- Estado: Aceptada
- Fecha: 2026-12-04

## Contexto
Los servicios del anfitrión analizan mensajes de invitados no fiables y tienen privilegios sobre hardware y VMs. G-Helper es C#/.NET. A propone Rust; B, Go o Rust; C, Go o Rust y nada de Python privilegiado.

## Alternativas
Rust; Go; C/C++; Python.

## Decisión
- **Rust** para `genesisd`, `genesis-hwmgr`, `genesis-broker` y Vault: memoria segura sin recolector, tipos algebraicos para máquinas de estados, análisis de mensajes con `serde` y `deny_unknown_fields`.
- **C#/.NET** para el agente de Windows y el backend de G-Helper: mismo ecosistema que G-Helper, acceso nativo a la shell de Windows.
- **Python** solo para herramientas de laboratorio, análisis de mediciones y pruebas; nunca como intermediario privilegiado permanente.
- **Shell POSIX** solo para diagnósticos de solo lectura.

## Evidencia
[MED] En el equipo de desarrollo hay Rust 1.99, .NET 10.0.401, Python 3.12, Go y Node. Los prototipos A (Python) y B (Node) se reimplementan, no se amplían.

## Consecuencias
Dependencias Rust mínimas y auditadas (`serde`, `serde_json`; las demás requieren justificación en el PR). SBOM con `cargo` en CI.

## Riesgos
Curva de Rust para colaboradores. Bindings de libvirt en Rust menos maduros que en Go: si bloquean, el adaptador de libvirt puede aislarse tras una interfaz y escribirse en otro lenguaje.

## Condiciones para reconsiderarla
Bindings de libvirt inutilizables en Rust; o un componente reutilizado de Ghaf/Qubes que justifique otro lenguaje.
