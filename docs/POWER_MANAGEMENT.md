# POWER_MANAGEMENT — energía, autonomía y modos inteligentes

La autonomía es una **condición de aprobación** (encargo §2.5 y §18). Este documento dice qué consume cada parte, cómo se mide y qué hace el sistema en cada modo. Los experimentos (BASE-1, PWR-1…5, GPU-3, GPU-4) y la puerta G4 están en `TEST_PLAN.md`.

## 1. Lo que se sabe y lo que no

| Dato | Valor | Evidencia |
|---|---|---|
| Capacidad de la batería | 66 737 mWh completa frente a 73 000 de diseño (≈ 91 %) | [MED] inventario 2026-12-04 |
| Eco saca la RTX del bus | Sí, con G-Helper en Windows | [MED] |
| Consumo nativo en reposo, navegación y vídeo | **Sin medir** | BASE-1 pendiente |
| Consumo del anfitrión Ubuntu con la RTX apagada | **Sin medir** | PWR-1 |
| Coste de Windows sin GPU, dibujado por software | **Sin medir.** Es el mayor riesgo de autonomía | PWR-3 |
| Consumo de la RTX encendida sin uso | Sin medir en este modelo | PWR-4 |

No hay ninguna cifra de autonomía de Genesis. Cualquier número que aparezca antes de BASE-1 y PWR-3 es una estimación y se marca [INF].

## 2. Dónde se va la energía en la arquitectura

| Consumidor | Por qué existe | Cómo se reduce | Medición |
|---|---|---|---|
| Management OS | Kernel, systemd, servicios de Genesis | Imagen mínima; servicios dormidos sin peticiones | PWR-1, PWR-2 |
| Compositor del anfitrión | Compone la imagen de Windows en la 890M | Solo recompone cuando cambia la imagen; 60 Hz con batería si el usuario lo acepta | PWR-2 |
| Windows Personal | Sin GPU física, dibuja por CPU (WARP) | Medir primero. Opciones si cuesta mucho: IDD de Looking Glass B8, menos resolución interna, 60 Hz, efectos visuales mínimos | PWR-3 |
| Dominios secundarios | Work, AI y Disposable | Arranque bajo demanda; Work se guarda a disco al cerrar la tapa; AI y Disposable se destruyen | PWR-5 |
| RTX | GPU dedicada | Fuera del bus salvo durante el juego | GPU-3, PWR-4 |
| Pantalla | OLED 2880×1800 | Brillo y frecuencia | Común con el nativo |

## 3. Modos energéticos (encargo §8.4)

La API expone los modos de G-Helper (`HARDWARE_API.md`). El orquestador añade lo que corresponde a cada dominio.

| Modo | Hardware | Dominios | Estado |
|---|---|---|---|
| **Eco** (perfil Silent + GPU Eco) | RTX fuera del bus; `platform_profile=quiet`; límites del APU recortados con batería | Solo Personal y los que el usuario tenga abiertos; los inactivos se guardan o se apagan | Diseñado |
| **Balanced** | `balanced`; RTX según el modo de GPU | Dominios bajo demanda | Diseñado |
| **Turbo** | `performance`; límites del perfil; RTX disponible para el juego | Menos prioridad de CPU para los dominios secundarios (`RESOURCE_MANAGER.md`) | Diseñado |
| **Optimized** | Cambia con el cargador, con 5 s de histéresis | Nunca interrumpe una VM con trabajo: si la RTX está arrendada, se queda encendida hasta que termine el juego | Prototipo de lógica (`genesis-hwmgr::gpu`) |

Reglas comunes:
- **Nunca se pierde trabajo por un cambio automático.** Una transición que exige parar una VM con trabajo sin guardar se pregunta o se aplaza.
- Con batería, los límites de potencia del perfil se recortan al rango de batería del modelo. Al conectar el cargador se restauran (`service.rs`, prueba `profile_apply_order_and_battery_clamp`).
- La política automática (`SetAutoPolicy`) cambia perfil y GPU al conectar o desconectar, pero solo entre Eco y Standard, para que nunca provoque un reinicio.

## 4. Método de medición

Encargo §18: medir el consumo real, no el porcentaje de la interfaz.

| Plataforma | Fuente | Herramienta |
|---|---|---|
| Windows nativo | WMI `BatteryStatus.DischargeRate` (mW) cada 5 s | `tools/benchmarks/windows/Measure-GenesisBattery.ps1` |
| Ubuntu (anfitrión) | `/sys/class/power_supply/BAT1/power_now` (µW), y RAPL del paquete si el kernel lo expone en Zen 5 | Script de registro (Hito 2); por escribir |
| Por dominio | Diferencia de `power_now` al arrancar y parar cada dominio con el resto fijo | PWR-5 |

Condiciones fijas en cada medición:
- brillo medido con luxómetro, no por porcentaje;
- Wi-Fi conectado a la misma red;
- Bluetooth apagado;
- 10 minutos de estabilización;
- batería entre el 90 % y el 30 %;
- 3 repeticiones;
- kernel, BIOS y controladores anotados.

Escenarios (encargo §18): reposo, navegación con guion, vídeo local, ofimática con guion y compilación. Cada uno con RTX apagada y encendida, a 60 y 120 Hz y en Silent, Balanced y Turbo. Con batería y con cargador. La combinatoria completa son 60 casos, demasiados: se empieza por los 12 del uso diario (Eco, 60 y 120 Hz, Silent y Balanced, reposo, navegación y vídeo) y se amplía si hay diferencias.

## 5. Criterio de aprobación (G4)

- **Mínimo:** autonomía en uso ligero (navegación + ofimática, con la RTX apagada) ≥ 80 % de la nativa con Eco.
- **Objetivo:** ≥ 90 %.
- **Rechazo:** < 65 %. Windows sin GPU no sirve con batería; se pasa a la escalera de retirada (`ARCHITECTURE.md` §5).

El encargo pide además investigar si mantener la GPU asignada a Windows hace inviable el uso diario con batería. La arquitectura vigente no la mantiene asignada salvo durante el juego. PWR-4 mide lo que costaría hacerlo, para cerrar la pregunta con datos.

## 6. Suspensión

- s2idle (Modern Standby en el lado Linux). `mem_sleep` se lee en HW-1.
- La VM con la RTX se detiene antes de suspender (`GPU_SWITCHING.md` §5.3).
- La VM Personal sin dispositivos asignados se pausa (`virsh suspend`) y se reanuda. Windows no sabe que el equipo ha dormido: su reloj se corrige con el agente de Windows [INF; verificar en STAB-1].
- Pérdida en suspensión: se mide en BASE-4 (nativo) y en GPU-4 / STAB-1 (Genesis).
- Hibernación: pendiente de investigar (STAB-R5). Con el cifrado y las VM en memoria es complicada [INF].
