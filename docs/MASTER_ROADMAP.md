# MASTER_ROADMAP — hitos, puertas y tareas en el G14

Cuándo se hace cada cosa y qué debe cumplirse para seguir. El cómo está en `IMPLEMENTATION.md`; los experimentos y puertas en `TEST_PLAN.md`; el estado actual en `PROJECT_STATUS.md`.

Hay dos líneas de trabajo (ADR-0009):
- **Línea S (servicios portables):** se puede hacer en cualquier equipo y sirve para cualquier arquitectura, incluida la retirada F.
- **Línea H (hardware):** necesita el G14 con Ubuntu y avanza detrás de las puertas.

## 1. Hitos

| Hito | Contenido (encargo §22) | Línea | Puerta de salida |
|---|---|---|---|
| **0 — Consolidación** | Revisar investigaciones y prototipos, arquitectura, ADR, requisitos, incógnitas críticas | S | Documentación coherente; bloqueos con experimento asignado |
| **1 — Auditoría del G14** | Inventario Linux, IOMMU, GPU, MUX, firmware, ACPI, sensores, ventiladores, suspensión, estado energético | H | GPU-0 (parte de G1) y HW-1 hechos |
| **2 — Gestión de hardware** | Control energético desde Ubuntu, perfiles equivalentes a G-Helper, consumo real, Eco, Hardware Manager | H + S | HW-2…HW-6, GPU-3, PWR-1, PWR-2 |
| **3 — Virtualización gráfica** | VM Windows de laboratorio, VFIO, RTX, 890M, salida, reinicios | H | **GPU-2** (decide la escalera), GPU-5, GPU-7 |
| **4 — Windows visible** | Arranque automático, pantalla completa, entrada, audio, apagado, recuperación | H | EXP-1 en laboratorio; STAB-5 |
| **5 — GPU y energía** | Modos de G-Helper, transiciones, consumo, suspensión, autonomía, rendimiento | H | **G2, G3, G4** |
| **6 — Orquestador** | Dominios, recursos, políticas, broker, registro, recuperación | S | Pruebas de `genesis-core` y `genesis-broker` integradas con libvirt |
| **7 — Compartimentación** | Personal, Gaming, Work, AI, Disposable, Vault | S + H | **G1** completa (SEC-1, SEC-2) |
| **8 — Integración Windows** | Lanzador, ventanas, barra de tareas, notificaciones, portapapeles, ficheros, indicadores | S + H | EXP-3…EXP-5, EXP-9 |
| **9 — G-Helper integrado** | Fork, backend, telemetría, control físico, seguridad, experiencia | S + H | **G5** |
| **10 — Endurecimiento** | Arranque, cifrado, inmutable, actualizaciones firmadas, recuperación, aislamiento | S + H | SEC-3, SEC-4, revisión independiente |
| **11 — Uso real** | Uso diario cada vez más largo; registro de fricciones | H | STAB-6 |
| **12 — Distribución instalable** | ISO, instalador, diagnóstico, compatibilidad, recuperación. Investigar una distribución propia muy ligera para el anfitrión que sustituya a Ubuntu Server (D10) | S | — |

Orden: 0 → 1 → 2 → 3 → 5 (decide la arquitectura) → 4 → 6/7/8 → 10 → 11 → 12. La línea S (broker, hwmgr, core, agente de Windows y fork de G-Helper) avanza en paralelo desde ya. Si una puerta falla, se aplica la escalera de `ARCHITECTURE.md` §5 y se registra un ADR.

## 2. Puertas de decisión

| Cuándo | Pregunta | Si sí | Si no |
|---|---|---|---|
| Tras GPU-0 | ¿RTX sola en su grupo IOMMU? | Seguir | Arquitectura F |
| Tras GPU-2 | ¿Se reutiliza la RTX sin reiniciar el portátil? | Fase 2 posible | RTX una vez por arranque |
| Tras PWR-3 | ¿Windows sin GPU cumple G4? | Seguir | Perfil nativo con batería o F |
| Tras G2 | ¿Rendimiento ≥ mínimo? | Juego virtualizado | Consola nativa para jugar |
| Tras G3 | ¿Tapa y suspensión fiables? | Uso diario | F |

## 3. Tareas que exigen arrancar Ubuntu en el G14

Encargo §27, punto 16. Todas usan un **SSD externo** que el propietario identifica. El NVMe interno no se toca. Cada sesión necesita autorización del propietario, porque implica reiniciar el portátil y arrancar desde un medio externo.

| Orden | Tarea | Experimentos | Escribe en el hardware | Autorización adicional |
|---|---|---|---|---|
| 1 | Instalar Ubuntu 26.04 en el SSD externo verificado | — | Solo en el SSD externo | Identificación del disco con el propietario |
| 2 | Inventario de solo lectura | HW-1, GPU-0, SEC-1 | No | — |
| 3 | Medir el consumo del anfitrión con la RTX apagada (G-Helper ya la deja en Eco) | PWR-1 | No | — |
| 4 | Teclas Fn y frecuencia del panel | HW-4, HW-6 | No | — |
| 5 | Ciclos de `dgpu_disable` (Eco ↔ Standard) y consumo | GPU-3 | `dgpu_disable` | Sí: escritura en un atributo de firmware documentado |
| 6 | Curvas, límites de potencia, carga y perfiles | HW-2, HW-3, HW-5 | Atributos sysfs documentados | Sí; con el vigilante térmico activo |
| 7 | Servicios de Genesis en el anfitrión | PWR-2 | Igual que 6 | Sí |
| 8 | KVM + VM Windows de laboratorio con la RTX por VFIO | GPU-2, GPU-7, GPU-8, E5, E6 | No en el firmware | Licencia de Windows para la VM de laboratorio (decisión del propietario) |
| 9 | Looking Glass y monitor externo | GPU-5, GPU-6 | No | Dummy HDMI si se usa B7 |
| 10 | Suspensión, tapa, monitores, cargador, Wi-Fi y Bluetooth | GPU-4, STAB-1…5 | No | — |
| 11 | Windows sin GPU: autonomía | PWR-3, PWR-4, PWR-5 | No | — |
| 12 | Seguridad dinámica | SEC-2, SEC-4 | No | — |

Antes de la tarea 1 no hace falta Ubuntu: las líneas base BASE-1…5 se miden en el Windows nativo actual con herramientas de solo lectura.

## 4. Hito 0: qué falta para cerrarlo

El estado de cada hito y de cada requisito está en `PROJECT_STATUS.md`. Entregado en el Hito 0:
- Lectura y consolidación de las tres investigaciones previas.
- Inventario medido del equipo en Windows.
- Arquitectura revisada y ADR 0001–0012.
- Requisitos con identificador.
- Catálogo de experimentos y puertas.
- Especificación formal de la API de hardware.
- Prototipos con pruebas de lógica de `genesis-hwmgr`, `genesis-core` y `genesis-broker`.
- Herramientas de diagnóstico.
- Cliente C# del backend de G-Helper.

Para cerrar el Hito 0 falta:
1. Las decisiones del propietario de `PROJECT_STATUS.md` §3.
2. Medir las líneas base BASE-1 y BASE-2 en Windows nativo: no exige Ubuntu, pero sí que el propietario ejecute las cargas.
3. Inicializar el repositorio git y la integración continua, ya definida en `.github/workflows/ci.yml`.
