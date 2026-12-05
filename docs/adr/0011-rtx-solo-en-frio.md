# ADR-0011 — La RTX se asigna solo en frío

- Estado: Aceptada (diseño). Puede relajarse si GPU-1 pasa
- Fecha: 2026-12-04
- Matiza: ADR-0004 (la fase 1 sigue con un único Windows, ahora con dos perfiles de hardware en libvirt sobre el mismo disco: «Personal» sin RTX y «Juego» con RTX; la condición para separar no cambia)

## Contexto
La hipótesis inicial de `ARCHITECTURE.md` §5 conectaba la RTX en caliente a un Windows en marcha al abrir algo exigente y la soltaba al volver a Eco. La investigación de GPU (`research/findings/gpu-virtualization.md` §5.4 y §11) encontró dos problemas:
- No hay informes recientes de conexión en caliente de una GPU NVIDIA a un Windows invitado.
- En Blackwell, sacar la GPU provoca un FLR, que es justo la ruta del fallo de reinicio conocido.
Además, una VM con un dispositivo asignado no puede suspenderse.

## Problema
Diseñar sobre una capacidad sin evidencia pondría en el camino crítico el experimento con más probabilidad de fallar.

## Alternativas
1. Mantener la conexión en caliente como camino principal.
2. Asignar solo en frío: la VM arranca ya con la RTX y la suelta al apagarse.
3. Asignar solo al arrancar el portátil.

## Decisión
Opción 2. En la fase 1 se usan dos perfiles de hardware del mismo Windows («Personal» sin RTX y «Juego» con RTX), y entrar en modo juego reinicia la VM. En la fase 2 se usa una VM Gaming separada de vida corta. La opción 3 queda como peldaño de retirada si GPU-2 falla.

## Evidencia
- [DOC] `virsh` y libvirt admiten `hostdev` al arrancar; la conexión en caliente de GPU está documentada pero sin casos NVIDIA/Windows recientes.
- [INF] FLR al extraer.
- [DOC] Sin suspensión con dispositivos asignados.

## Consecuencias
- Entrar en modo juego cuesta un reinicio de Windows (objetivo < 45 s, E-UX1).
- `genesis-core::gpu_lease` implementa la máquina de estados con las invariantes I1–I5, y `genesis-hwmgr::gpu` rechaza `dgpu_disable=1` mientras haya arrendamiento.
- La suspensión detiene antes la VM con la RTX.

## Riesgos
- La experiencia de usuario empeora frente a la promesa de «gestionar aplicaciones, no VM». Se mitiga con el guardado de sesión de Windows y la fase 2.

## Condiciones para reconsiderarla
GPU-1 pasa 50 ciclos de conexión y desconexión en caliente sin errores, sin cabeceras 7f y sin reiniciar el anfitrión, con el GB206 real.
