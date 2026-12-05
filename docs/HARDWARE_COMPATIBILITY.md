# HARDWARE_COMPATIBILITY — equipo de referencia y compatibilidad

Equipo de referencia: **ASUS ROG Zephyrus G14 GA403WP** (encargo §3). Los datos [MED] salen del inventario de solo lectura del 2026-12-04 (`hardware/g14-ga403wp/inventory/2026-12-04-windows/`), hecho con `tools/diagnostics/windows/Get-GenesisInventory.ps1`. Nada de Linux está medido todavía: falta HW-1.

## 1. Configuración medida

| Componente | Valor | Evidencia | Relevancia |
|---|---|---|---|
| Modelo y placa | GA403WP, BIOS `GA403WP.312` (2026-09-22) | [MED] | Clave del perfil `configs/hardware/ga403wp.json`; anotar la BIOS en cada medición |
| CPU | Ryzen AI 9 HX 370: 12 núcleos / 24 hilos. 4 Zen 5 (EfficiencyClass 1, LP 0–7) y 8 Zen 5c (clase 0, LP 8–23), SMT en todos | [MED] | Reparto de núcleos (`genesis-core::topology`) |
| Memoria | 4 × 8 GiB a 7500 MT/s, soldada; 32 GiB instalados, **31,12 GiB utilizables** | [MED] | No ampliable. Admisión de memoria; dos perfiles de la investigación A no caben |
| iGPU | Radeon 890M (1002:150E), panel a 2880×1800 y 120 Hz | [MED] | Escritorio del anfitrión y compositor |
| dGPU | RTX 5070 Laptop (10DE:2D58), **no presente en el bus con Eco**; función de audio HDA asociada | [MED] | Eco real; VFIO junto con su audio |
| Panel | Samsung SDC ATNA40CU05-0 (OLED), interno | [MED] | 60/120 Hz; G-Helper lo trata como OLED, sin overdrive |
| Almacenamiento | Un NVMe Fanxiang S660 de 2 TB, GPT, sin macOS | [MED] | Contradice la investigación previa, que suponía macOS. No se toca en el laboratorio |
| Batería | 66 737 mWh de capacidad completa frente a 73 000 de diseño | [MED] | Base para horas estimadas |
| Seguridad de plataforma | Secure Boot activo; VBS en ejecución con HVCI, System Guard Secure Launch y medición SMM | [MED] | El Windows actual ya usa Hyper-V. Una VM con VBS dentro de KVM necesita virtualización anidada (ADR-0007: no se desactiva VBS) |
| TPM | Sin leer: `Get-Tpm` necesita administrador | — | Leer en HW-1 desde Linux (`/sys/class/tpm`) |
| BitLocker | Desactivado en C: | [MED] | Riesgo para los datos actuales; no se activa sin una recuperación verificada |
| Sistema | Windows 11 Pro **Insider Preview** 26H2 (build 26340), licencia minorista | [MED] | Una sola licencia; versión Insider (ver §4) |
| Otros hipervisores | Adaptadores de VirtualBox presentes | [MED] | Herramientas del propietario; no afectan al diseño |
| Software ASUS | Armoury Crate y sus servicios desactivados; G-Helper en uso | [MED] | El propietario ya usa G-Helper como herramienta principal |

## 2. Compatibilidad Linux por función

Resumen de `research/findings/ghelper-asus-linux.md` §5.5 y de `research/findings/gpu-virtualization.md`. Nada medido en este equipo.

| Función | Mecanismo | Kernel | Para el GA403WP | Experimento |
|---|---|---|---|---|
| Silent / Balanced / Turbo | `platform_profile` | Antiguo | Genérico [DOC] | HW-5 |
| Curvas de 3 ventiladores | hwmon `asus_custom_fan_curve` | ≥ 5.17; el ventilador central más reciente | Detección en tiempo de ejecución [DOC] | HW-1, HW-2 |
| RPM y temperaturas | hwmon `asus`, `k10temp`, `amdgpu` | — | Genérico | HW-1 |
| Límite de carga | `charge_control_end_threshold` | Antiguo | Solo 60/80/100 [DOC] | HW-3 |
| Límites SPL, sPPT y fPPT | `asus-nb-wmi/ppt_*` heredado | Antiguo | **No hay entrada GA403WP en asus-armoury** [DOC]. Probablemente exige curva activa | HW-2 |
| Dynamic Boost y objetivo térmico | `nv_dynamic_boost`, `nv_temp_target` heredados | — | Media; `nv_tgp` solo en armoury | HW-2 |
| Eco | armoury `dgpu_disable` | 6.19; protección en 7.4 | Genérico | GPU-3 |
| MUX | armoury `gpu_mux_mode` | 6.19 | Exige reiniciar | No se toca |
| Teclado (brillo) | LED `asus::kbd_backlight` | — | Sí; efectos sin entrada en asusctl | HW-1 |
| Teclas Fn | Dispositivo de entrada de asus-nb-wmi | — | Sin verificar | HW-4 |
| Slash (barra LED) | HID 0x19B6 | — | Sí, `GA403W` en asusctl | Fuera de los obligatorios |
| IOMMU | AMD-Vi | — | Grupos sin medir | GPU-0 |
| Suspensión | s2idle | — | Sin medir | GPU-4, STAB-1 |

## 3. Kernel y base

| Opción | Kernel | asus-armoury | Protección de `dgpu_disable` | Comentario |
|---|---|---|---|---|
| Ubuntu 26.04 LTS de serie | 7.0 [COM] | Sí (6.19+), módulo sin verificar [PREV] | **No** | `genesis-hwmgr` aplica la protección en espacio de usuario |
| Ubuntu 26.04 + HWE o mainline ≥ 7.4 | ≥ 7.4 | Sí | Sí | **Recomendado** para tener dos barreras. Se decide en HW-1 |

ADR-0002 fija Ubuntu 26.04 como base de laboratorio. El kernel concreto se fija en cada medición (GPU-8).

## 4. Notas para el propietario

- **Windows Insider.** El Windows actual es una build Insider Preview (26340). Para la VM se recomienda una versión estable y conocida. Esa decisión le corresponde al propietario. Usar la misma licencia minorista en una VM implica dejar de usarla en nativo: no pueden ejecutarse los dos a la vez con una sola licencia [DOC, términos de licencia de Windows; verificar el texto vigente].
- **BitLocker desactivado.** Hoy el disco interno no está cifrado. No es un cambio que haga el proyecto. Si el propietario quiere cifrar antes, primero debe tener la clave de recuperación guardada fuera del equipo y comprobada.
- **TPM.** Leerlo requiere privilegios. Se leerá en HW-1 desde Linux sin cambiar nada.

## 5. Otros modelos

Añadir un portátil es añadir un perfil en `configs/hardware/<modelo>.json`, validado por `HardwareProfile::check()` (OPS-5). El perfil debe declarar:
- ventiladores y cotas de curva medidas;
- rangos de potencia con cargador y con batería, y si exige curva activa;
- valores de carga admitidos;
- capacidades de GPU y MUX;
- rutas sysfs con su etiqueta de evidencia.

Mientras un perfil no tenga sus rutas verificadas con HW-1, el backend sysfs no se arranca con escritura en ese modelo.
