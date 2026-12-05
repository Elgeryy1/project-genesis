# BENCHMARKS — formato de resultados y registro de mediciones

**Estado a 2026-12-04: no hay ningún resultado de rendimiento, consumo ni autonomía.** Ninguna línea base nativa (BASE-1…5) ni ningún experimento en VM se ha ejecutado todavía. `../benchmarks/results/` está vacía.

La metodología (qué se mide y cómo se calcula) está en `PERFORMANCE.md`; los experimentos y las puertas, en `TEST_PLAN.md`; el estado de cada requisito, solo en `PROJECT_STATUS.md`. Este documento fija el formato en que se guardan las mediciones y las tablas donde se resumen.

## 1. Estructura de cada resultado

Cada ejecución de un experimento va en su carpeta:

```
benchmarks/results/<AAAA-MM-DD>-<id>/
├── meta.json        metadatos obligatorios (§2)
├── commands.txt     órdenes exactas ejecutadas, en orden, con su salida resumida
├── run.log          registro con marcas de tiempo (incidencias, reinicios, avisos)
├── raw/             datos en bruto: CSV de PresentMon, muestras de WMI o power_now, capturas
├── summary.json     métricas calculadas por la herramienta del repositorio (§4)
└── notes.md         escena o guion usado, desviaciones del protocolo, observaciones
```

- `<id>` es el identificador de `TEST_PLAN.md` (por ejemplo `BASE-2`, `GPU-7`, `PWR-3`). Si el mismo día hay varias ejecuciones, se añade un sufijo: `2027-01-15-BASE-2-b`.
- `raw/` no se versiona (`../benchmarks/README.md`); se conserva fuera del repositorio con la misma ruta y se anota su suma SHA-256 en `meta.json`.
- Un resultado sin `meta.json` completo o sin `raw/` no cuenta como medido.
- No se guardan datos personales: ni números de serie, ni nombres de usuario, ni rutas del perfil del usuario. El inventario de Windows ya sigue esa regla.

## 2. Metadatos obligatorios (`meta.json`)

| Campo | Ejemplo de forma (no es un dato) | Para qué |
|---|---|---|
| `experiment` | `"BASE-2"` | Enlaza con `TEST_PLAN.md` |
| `date` | `"AAAA-MM-DD"` | |
| `environment` | `"WIN"`, `"USB"`, `"VM"` o `"LAB"` | Código de entorno de `TEST_PLAN.md` |
| `branch` | `"native"`, `"vm-looking-glass"`, `"vm-external"`, `"vm-warp"`, `"console"` | Vía de pantalla (`PERFORMANCE.md` §6) |
| `hardware.model`, `hardware.bios` | modelo y versión de BIOS | Toda medición se invalida si cambia la BIOS |
| `os.host`, `os.guest` | compilación de Windows; versión de Ubuntu y kernel | |
| `drivers` | NVIDIA, AMD, virtio-win, Looking Glass | |
| `power` | perfil (Silent/Balanced/Turbo/custom), modo de GPU, cargador sí/no, límite de carga | |
| `display` | resolución, Hz, brillo medido (lux o nivel fijo), HDR, VRR | |
| `ambient_c` | temperatura ambiente | |
| `battery.full_charge_mwh` | energía a plena carga leída en esa sesión | Base del cálculo de autonomía |
| `vm` | vCPU y su fijación, memoria, enlightenments de Hyper-V, VBS en el invitado | Solo en VM |
| `workload` | título y versión, API, preajuste, resolución interna, DLSS/FG, escena; o guion de carga | |
| `tools` | versión de PresentMon u otra herramienta y la columna de frametime usada | `PERFORMANCE.md` §3.1 |
| `method` | `"1pct_low": "M"`, método del percentil, pasadas, calentamiento | `PERFORMANCE.md` §3 |
| `passes` | número de pasadas y su orden (alternado o por bloques) | |
| `software_hash` | SHA-256 de los scripts y binarios de medición usados | El repositorio no está bajo git todavía |
| `raw_sha256` | suma de cada fichero de `raw/` | |
| `deviations` | lista de desviaciones del protocolo | Vacía si no hubo |

## 3. Tablas de resultados

Las tablas se rellenan solo con datos de una carpeta de `benchmarks/results/`. Cada fila enlaza su carpeta. Hoy están vacías a propósito.

### 3.1 Juego (BASE-2, GPU-5, GPU-6, GPU-7, E5)

| Fecha | Experimento | Título | API / función | Vía | FPS medio | 1 % low (M) | 0,1 % low (M) | p99 (ms) | Cociente FPS vs. nativo | Cociente 1 % low vs. nativo | Latencia añadida (ms) | Carpeta |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — | — | — | — | — |

### 3.2 CPU, almacenamiento y desarrollo (BASE-3)

| Fecha | Experimento | Vía | Cinebench 1 hilo | Cinebench todos | Compilación de `services/` (s) | DiskSpd secuencial | DiskSpd 4K | Cociente vs. nativo | Carpeta |
|---|---|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — | — |

### 3.3 Consumo y autonomía (BASE-1, PWR-1…5)

| Fecha | Experimento | Vía | Carga | Modo de GPU | Hz | Perfil | Potencia media (W) | Autonomía estimada (h) | Relación con nativo | Carpeta |
|---|---|---|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — | — | — |

### 3.4 Latencia y transiciones (BASE-5, E-UX1)

| Fecha | Experimento | Vía | Medida | Mediana | Mínimo | Máximo | Repeticiones | Carpeta |
|---|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — |

## 4. Protocolo de reproducibilidad

1. **Antes de medir:** anotar en `meta.json` la configuración; comprobar que la BIOS es la del perfil de hardware (`configs/hardware/ga403wp.json`, `bios_tested`); cerrar las aplicaciones en segundo plano que no formen parte de la línea base y anotar cuáles quedan.
2. **Estabilizar:** cargador según el caso, 10 minutos de reposo tras arrancar, pasada de calentamiento descartada, caché de shaders caliente.
3. **Ejecutar** el número de pasadas que pide `TEST_PLAN.md`, alternando nativo y VM cuando sea posible (`PERFORMANCE.md` §5). Registrar cada orden en `commands.txt`.
4. **Calcular** las métricas con la herramienta del repositorio sobre `raw/`, nunca copiar el resumen de la aplicación de captura. Guardar la salida en `summary.json`.
5. **Revisar:** si alguna condición cambió durante la sesión (actualización, aviso térmico, desconexión del cargador), se anota en `deviations` y la ejecución se repite.
6. **Repetir con las mismas versiones** para GPU-8: los resultados deben coincidir ±3 % (`TEST_PLAN.md`).
7. **Publicar** la fila en §3 con el enlace a la carpeta y anotar el resultado del experimento en `PROJECT_STATUS.md` (eso lo hace quien mantiene ese registro).

## 5. Configuración de referencia

Datos medidos por el inventario sin privilegios del 2026-12-04 [MED] (`../hardware/g14-ga403wp/inventory/2026-12-04-windows/inventory.md`). **No son resultados de rendimiento**: describen el equipo sobre el que se harán las líneas base.

| Elemento | Valor |
|---|---|
| Modelo | ASUS ROG Zephyrus G14 GA403WP |
| BIOS | GA403WP.312, fecha 22-09-2026 |
| Sistema | Windows 11 Pro Insider Preview, compilación 26340 (26H2), con módulos de AtlasOS; licencia RETAIL |
| CPU | AMD Ryzen AI 9 HX 370, 24 procesadores lógicos; L2 12 288 KB, L3 24 576 KB; núcleos 0–3 con EfficiencyClass 1 (lógicos 0–7), núcleos 4–11 con clase 0 (lógicos 8–23) |
| Memoria | 4 × 8 GiB a 7500 MT/s; 31,12 GiB utilizables |
| iGPU | Radeon 890M, controlador 32.0.13062.3005, activa en el panel a 2880×1800 y 120 Hz |
| dGPU | RTX 5070 Laptop (PCI 10de:2D58) y su audio (22EB): no presentes en el bus durante el inventario. Es coherente con `gpu_mode = 0` de G-Helper, que en su código es Eco [INF] |
| Panel | SDC ATNA40CU05-0 (OLED) |
| Seguridad | VBS con HVCI, Secure Launch y medición de SMM en marcha; Secure Boot activo según el registro; TPM no legible sin elevar; BitLocker desactivado en C: |
| Disco interno | Fanxiang S660 de 2 TB, GPT (nunca se escribe en él desde Genesis) |
| Virtualización | Plataforma de máquina virtual activa; Hyper-V y Windows Sandbox desactivados; WSL2 en uso |
| Energía | Solo S0 de bajo consumo (S3 no disponible), hibernación e inicio rápido; batería A32-K55 con 66 737 mWh a plena carga; capacidad de diseño no legible sin privilegios |
| G-Helper | 0.291 en ejecución (el registro de programas instalados indica 0.285); en su configuración, `gpu_mode` 0, `gpu_auto` 1, `mid_fan` 1, `charge_limit` 100 |
| nvidia-smi | Sin permiso para leer sin elevar |

## 6. Herramientas de medición

| Herramienta | Experimentos | Dónde |
|---|---|---|
| `tools/benchmarks/windows/Measure-GenesisBattery.ps1` | BASE-1 (descarga real por WMI cada 5 s) | Windows nativo |
| `tools/benchmarks/frametime.py` | BASE-2, GPU-7 (FPS medio, 1 % y 0,1 % low y p99 a partir de PresentMon) | Cualquier equipo |
| `tools/benchmarks/linux/measure-idle.sh` | PWR-1, PWR-2, suspensión (consumo, CPU, interrupciones y memoria en reposo; solo lectura) | Linux en el G14 |
| `tools/benchmarks/os_compare.py` | Sin uso: era para OS-1, cancelado (D9). Resume pasadas de `measure-idle.sh` agrupadas por distribución | Cualquier equipo |

Ninguna se ha ejecutado todavía con una carga real en el G14. Sus pruebas automáticas usan datos sintéticos o árboles falsos.
