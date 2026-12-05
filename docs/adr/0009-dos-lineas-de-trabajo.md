# ADR-0009 — Dos líneas: servicios portables primero, ruta del portátil detrás de puertas

- Estado: Aceptada
- Fecha: 2026-12-04

## Contexto
Las tres investigaciones coinciden en que el aislamiento de credenciales y agentes es lo que más seguridad da por hora invertida y no depende de la RTX, mientras que virtualizar el Windows de juego en un portátil es lo más arriesgado.

## Decisión
- **Línea S (servicios):** broker, Vault, aislamiento de agentes, API de hardware, orquestador y fork de G-Helper se desarrollan y prueban sin el G14 (simuladores, sobremesa, NAS). Son portables a cualquier peldaño de la escalera de retirada.
- **Línea H (hardware):** auditoría Linux del G14, gestión ASUS desde Ubuntu, VFIO, energía, suspensión. Avanza solo pasando puertas medibles.

## Consecuencias
El proyecto entrega valor de seguridad aunque la ruta del portátil fracase. Ninguna decisión de la línea S presupone que la línea H tendrá éxito.

## Condiciones para reconsiderarla
Si la línea H fracasa en G1 o G3, la línea S pasa a ser el producto (arquitectura F + servicios remotos).
