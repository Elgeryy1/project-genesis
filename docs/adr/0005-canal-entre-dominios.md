# ADR-0005 — Canal entre dominios: vsock, tramas JSON acotadas, identidad asignada por el anfitrión

- Estado: Aceptada
- Fecha: 2026-12-04

## Contexto
Toda comunicación sensible entre dominios debe pasar por un broker. Las tres investigaciones coinciden en virtio-vsock; C recuerda que vsock es transporte, no autenticación.

## Alternativas
1. Red virtual + mTLS. 2. vsock + gRPC/protobuf (como GIVC de Ghaf). 3. vsock + tramas JSON con longitud y esquema estricto. 4. Puerto serie virtio.

## Decisión
Opción 3 para la versión 1: trama = longitud u32 big-endian + JSON UTF-8, máximo 64 KiB; esquema versionado (`genesis.broker/v1`, `genesis.hw/v1`); campos desconocidos rechazados. Identidad del par = CID de vsock que asigna el anfitrión al crear la VM, ligado a un token aleatorio por arranque inyectado en la definición; el token evita que un CID reutilizado tras un reinicio herede la sesión. El puerto serie virtio queda como respaldo si el controlador vsock de Windows falla.

## Evidencia
[DOC, vía A] El controlador `viosock` para Windows existe y Red Hat lo publica como vista previa. Sin pruebas propias.

## Consecuencias
Analizador trivial de auditar en Rust y en C#; sin dependencia de una pila gRPC en Windows. El rendimiento no importa: son mensajes de control.

## Riesgos
JSON tolera ambigüedades (claves duplicadas, números grandes). Mitigación: `serde` con tipos estrictos, límites de profundidad y tamaño, pruebas de fuzzing.

## Condiciones para reconsiderarla
Si se reutiliza código de Ghaf/Qubes con otro protocolo, o si el control requiere flujos (vídeo, ficheros grandes), que irán por canales separados.
