# G-Helper, ASUS WMI y Linux para el GA403WP: investigación de la gestión de hardware

**Proyecto:** Genesis. Ubuntu mínimo como «Management OS» (KVM/QEMU/VFIO) y Windows 11 como VM.
**Equipo de referencia:** ASUS ROG Zephyrus G14 2025 GA403WP (Ryzen AI 9 HX 370, Radeon 890M, RTX 5070 Laptop 8 GB, MUX + Advanced Optimus, BIOS GA403WP.312).
**Fecha:** 2026-12-04.
**Autor:** responsable de investigación de gestión de hardware (subagente).

## Etiquetas de evidencia

- **[DOC]**: código o documentación oficial que he leído.
- **[COM]**: informe de la comunidad (issues, repos personales).
- **[INF]**: inferencia mía.
- **[PREV]**: conocimiento previo que no he podido volver a verificar.

## Código fuente leído

Todo se clonó o descargó en el scratchpad. No se compiló ni se ejecutó nada.

| Proyecto | Revisión fijada | Base de los permalinks |
|---|---|---|
| G-Helper (seerge/g-helper) | `f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6` (main, 2026-11-25). Última release v0.291 (2026-11-02); `AssemblyVersion` 0.295 en main | `GH` = https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6 |
| Linux mainline | tag `v7.4-rc5`, ficheros `drivers/platform/x86/asus-{wmi,armoury,nb-wmi}.{c,h}`, `include/linux/platform_data/x86/asus-wmi.h`, `Documentation/ABI/testing/sysfs-platform-asus-wmi`, `drivers/platform/x86/Kconfig` | `LX` = https://github.com/torvalds/linux/blob/v7.4-rc5 |
| asusctl | `f96a17463381968631e1b82753dc6d56a25497fc`, 2026-11-29 (OpenGamingCollective) | `AC` = https://github.com/OpenGamingCollective/asusctl/blob/f96a17463381968631e1b82753dc6d56a25497fc |
| g-helper-linux | `d8d460859ec392e332796002376b194244c7c75d`, 2026-12-03 | `GHL` = https://github.com/utajum/g-helper-linux/blob/d8d460859ec392e332796002376b194244c7c75d |
| rog-helper | `c3433bf` | https://github.com/itsameandrea/rog-helper/tree/c3433bf |

---

## 0. Resumen ejecutivo

1. **El acceso de G-Helper a ACPI/WMI pasa por un único cuello de botella** [DOC]. Es `AsusACPI.CallMethod()` / `DeviceGetLarge()` → `Control()` → `DeviceIoControl(\\.\ATKACPI, 0x0022240C, …)` ([GH/app/AsusACPI.cs#L389-L426](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AsusACPI.cs#L389-L426)). Todo el resto de la aplicación lo usa a través de `Program.acpi`: **181 referencias en 14 ficheros** y unas **154 llamadas** a `DeviceGet`/`DeviceSet`/`SetFanCurve`/… [DOC, contadas con grep]. Por tanto se puede insertar un segundo backend con un diff mínimo en el transporte, sin tocar los puntos de llamada.
2. **Hay otros canales de hardware fuera de AsusACPI:**
   - USB HID: Aura y Slash, 0x0B05:0x19B6.
   - NVAPI y nvidia-smi.
   - AMD ADL2.
   - SMU de Ryzen vía el driver **PawnIO**.
   - API de pantalla Win32.
   - Servicios de ASUS.

   Cada uno necesita su propia decisión en el modo virtualizado (sección 4).
3. **GA403WP en G-Helper** [DOC]:
   - Entra en las comprobaciones genéricas de `GA403`: Slash, OLED, LampArray/Dynamic Lighting, sin RGB directo, `IsCPULight` (MaxTotal = 90 W) y `IsChargeLimit6080` (límite de carga redondeado a 60/80/100).
   - Ventilador central: `FanSensorControl` tiene 3 máximos por defecto para GA403.
   - TGP por defecto de 90 W en `NvidiaSmi`.
   - **No** está en `DynamicBoost15()`. Así, `MaxGPUBoost` queda en 25 W aunque ASUS especifica 15 W de Dynamic Boost para el 5070 del G14. Es el mismo tipo de bug que se arregló para GA403UH en el issue #6362.
4. **Linux (finales de 2026):**
   - `asus-armoury` (firmware-attributes) se fusionó en **Linux 6.19** [DOC].
   - **No tiene entrada DMI para GA403WP** en su tabla de límites de potencia (sí para GA403WM, WR y WW) [DOC]. En un GA403WP con kernel mainline, los atributos `ppt_*` y `nv_*` de asus-armoury **no aparecen**.
   - Solo quedan los atributos `ppt_*` heredados de `asus-nb-wmi`. Están marcados como DEPRECATED, `CONFIG_ASUS_WMI_DEPRECATED_ATTRS` vale `default y` y solo validan el rango 5–250 W [DOC].
   - `gpu_mux_mode`, `dgpu_disable`, `throttle_thermal_policy`/`platform_profile`, las curvas de ventilador hwmon (incluida la del ventilador central, `pwm3`) y `charge_control_end_threshold` son genéricos y no dependen del modelo [DOC]. Su presencia real en el GA403WP no está verificada en el equipo [INF].
5. **supergfxctl está deprecado.** asusctl ya no lo usa, y su sustituto comunitario es **Cardwire** (eBPF LSM, experimental) [DOC]. asusctl ha migrado a GitHub (OpenGamingCollective) y va por la versión 6.5.0 [DOC]. **Para Genesis no se recomienda ninguno de los dos como pieza del host** [INF]. El host debe poseer el dGPU con VFIO.
6. **Estrategia de fork recomendada** [INF]:
   - En el invitado: fork GPL-3.0 con una **costura de transporte** dentro de `AsusACPI` (unas 40 líneas en 2 ficheros), un **traductor semántico con lista blanca** que convierte DSTS/DEVS en llamadas RPC tipadas, y costuras separadas para HID (Aura/Slash) y para PawnIO (desactivado).
   - En el host: el HMS aplica cada petición sobre sysfs/firmware-attributes con límites por modelo. **Nunca** reenvía DSTS/DEVS en crudo.

---

## 1. Arquitectura de G-Helper

### 1.1 Estructura de la solución [DOC]

- `app/GHelper.sln` contiene un único proyecto, `app/GHelper.csproj`:
  - `TargetFramework net10.0-windows`, WinForms.
  - Paquetes: `HidSharpCore 1.3.0`, `NvAPIWrapper.Net 0.8.1.101`, `System.Management 10.0.12`, `TaskScheduler`, `WinForms.DataVisualization`, `NAudio.Wasapi`, `FftSharp`.
- 170 ficheros `.cs` y unas 49.600 líneas sin contar los `.Designer.cs`.
- Licencia GPL-3.0 (`LICENSE`, y SPDX `GPL-3.0` según la API de GitHub).

| Carpeta / clase | Función |
|---|---|
| `AsusACPI.cs` (1000 líneas) | **Capa de hardware ACPI/WMI**: constantes de device ID, transporte `DeviceIoControl`, helpers (curvas de ventilador, Eco, PPT, núcleos, VRAM…) |
| `AppConfig.cs` (860) | Configuración JSON (`%AppData%\GHelper\config.json`) **y detección de modelo** (`Win32_ComputerSystem.Model`, `Win32_BIOS.SMBIOSBIOSVersion`) con más de 100 predicados `IsXxx()` |
| `Program.cs` | Arranque. Instancia `acpi = new AsusACPI()` (L99). Si no hay conexión y el equipo es ASUS y no es sobremesa, **muestra un error y cierra la aplicación**. También gestiona los eventos de energía y la fuente de alimentación (`ChargerMode`) |
| `Mode/ModeControl.cs`, `Mode/Modes.cs`, `Mode/PowerNative.cs` | Modos de rendimiento, curvas, PPT, TGP, reloj de GPU, SMU de Ryzen y planes de energía de Windows |
| `Gpu/GPUModeControl.cs` | Eco / Standard / Ultimate / Optimized y XG Mobile |
| `Gpu/NVidia/*` (NvAPI, NVML, nvidia-smi), `Gpu/AMD/*` (ADL2) | Telemetría, overclock y underclock de GPU |
| `Fans.cs` (UI), `Fan/FanSensorControl.cs` | Editor de curvas, calibración y límites de PPT/TGP en la UI |
| `Battery/BatteryControl.cs` | Límite de carga |
| `Display/ScreenControl.cs`, `ScreenNative.cs`, `DisplayNative.cs`, `VisualControl.cs`, `ColorProfileHelper.cs` | Refresco (Win32 `ChangeDisplaySettingsEx`), overdrive, mini-LED, HDR y perfiles de color de ASUS |
| `HardwareControl.cs` | Sensores: temperatura de CPU y GPU, ventiladores, batería, potencia y uso |
| `USB/AsusHid.cs`, `USB/Aura.cs`, `USB/AsusLampArray.cs`, `USB/XGM.cs` | HID de Aura (informe 0x5D, PIDs como 0x19B6) y XG Mobile |
| `AnimeMatrix/*` (`AniMatrixControl`, `AnimeMatrixDevice`, `SlashDevice`, `Communication/Platform/UsbProvider`) | AniMe Matrix y **Slash** por HID |
| `Input/InputDispatcher.cs` | Teclas de función: eventos WMI `AsusAtkWmiEvent` + HID 0x5A, LEDs de mute, FnLock, cámara |
| `Pawn/*` (`PawnIOWrapper`, `RyzenSmu`, `IntelMsr`, blobs `RyzenSMU.bin`, `IntelMSR.bin`) | Acceso al **SMU/MSR** mediante el driver PawnIO (`\\?\GLOBALROOT\Device\PawnIO`): undervolt, límite de temperatura y STAPM |
| `Helpers/AsusService.cs` | Detiene los servicios de ASUS |
| `Peripherals/*`, `Ally/*`, `Overlay/*`, `AutoUpdate/*` | Ratones y headsets ASUS, ROG Ally, OSD/FPS (ETW), actualizaciones |

### 1.2 Cómo habla con el hardware [DOC]

Referencia: [GH/app/AsusACPI.cs#L29-L38, L295-L508](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AsusACPI.cs#L29-L38).

- **Dispositivo:** `\\.\ATKACPI` (`FILE_NAME`). Se abre con `CreateFile(GENERIC_READ|GENERIC_WRITE)`. Lo expone el driver de **ASUS System Control Interface** [PREV: atkwmiacpi64.sys].
- **IOCTL:** `CONTROL_CODE = 0x0022240C`. Los IOCTL experimentales de eventos son `0x222400` (registrar evento `ATK4001`) y `0x222408` (leer el código). `RunListener` no se usa.
- **Buffer de entrada de `CallMethod`:** `[u32 MethodID][u32 len(args)][args…]`. Salida de 16 bytes, o de 64 en `DeviceGetLarge`.
- **Method IDs** (ASCII little-endian):
  - `DSTS = 0x53545344`: leer estado.
  - `DEVS = 0x53564544`: escribir estado.
  - `INIT = 0x54494E49`: se usa en `InputDispatcher` L51/L99.
  - `WDOG = 0x474F4457`: watchdog, sin uso.
- **`DeviceSet(id, int)`:** args = `[u32 id][u32 value]`. Devuelve el `int` del firmware; **1 = OK**.
- **`DeviceSet(id, byte[])`:** args = `[u32 id][payload]`. Se usa para curvas de 16 bytes, el rango de ventilador, la histéresis y el `StatusMode`.
- **`DeviceGet(id)`:** devuelve `ToInt32(out) - 65536`. El firmware pone el bit 16 (`0x10000`) cuando el dispositivo **existe**, así que un resultado `< 0` significa «no soportado».
- **`IsSupported(id)`:** `DeviceGet(id) >= 0`, con caché ([L798-L806](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AsusACPI.cs#L798-L806)).
  - **Importante para el fork:** casi toda la UI se activa o desactiva según `IsSupported`. Basta con que un backend responda «no soportado» para que la función desaparezca de la UI sin errores.
- **`DeviceGetBuffer(id, status)`:** DSTS con un segundo argumento. Se usa para curvas de ventilador, donde el argumento es el modo. Atención: G-Helper intercambia 1↔2 (L639-L645).
- **Alternativa WMI:**
  - `DeviceSetWmi()` usa `root\wmi` → `AsusAtkWmi_WMNB.DEVS(Device_ID, Control_status)`. Solo se llama para `BatteryLimit` (Program.cs L509).
  - Los eventos llegan por `SELECT * FROM AsusAtkWmiEvent` en `root\wmi` (`SubscribeToEvents`, L983-L997).
- **Acceso crudo que expone la propia UI:**
  - `Extra.cs` L579: campo «TestACPI» para lanzar `DEVS` con un ID y un valor arbitrarios.
  - `ScanRange()` (L880-L917): barre los IDs de 0x00000000 a 0x001600FF.
  - En el backend virtualizado **hay que bloquear o eliminar las dos cosas** [INF].

### 1.3 Tabla de device IDs ASUS WMI que usa G-Helper

**Todas las constantes están verificadas en el código** ([GH/app/AsusACPI.cs](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AsusACPI.cs)). La columna «L» es el número de línea en ese fichero. «Kernel» indica el `#define` equivalente en [LX/include/linux/platform_data/x86/asus-wmi.h](https://github.com/torvalds/linux/blob/v7.4-rc5/include/linux/platform_data/x86/asus-wmi.h) y el atributo sysfs de Linux, cuando existe. L/E = lectura/escritura según el uso real en G-Helper.

#### Modos de rendimiento

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `PerformanceMode` (72) | 0x00120075 | Modo térmico del BIOS | E (y L) | 0 Balanced, 1 Turbo, 2 Silent, 3 FullSpeed (solo Vivo), 4 Manual (L169-L173) | `THROTTLE_THERMAL_POLICY` → `throttle_thermal_policy` (0/1/2) y `platform_profile` (balanced/performance/quiet) [DOC] |
| `VivoBookMode` (73) | 0x00110019 | Modo Vivobook (1↔2 intercambiados) | L/E | — | `..._POLICY_VIVO` |
| `StatusMode` (69) | 0x00090031 | Estado de modo, opt-in con `status_mode` | E buffer `[0x00, 2\|3]` | — | — |
| `PowerSavingMode` (70) | 0x00090032 | Definido, sin uso | — | — | — |

#### GPU

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `GPUEcoROG` (75) / `GPUEcoVivo` (76) | 0x00090020 / 0x00090120 | **Eco: apagar el dGPU** | L/E | 1 = Eco (dGPU desactivado), 0 = dGPU activo | `DGPU` / `GPU_MODE` → `dgpu_disable` |
| `GPUMuxROG` (82) / `GPUMuxVivo` (83) | 0x00090016 / 0x00090026 | **MUX** | L/E | **0 = Ultimate (dGPU al panel)**, 1 = híbrido | `GPU_MUX` / `GPU_MUX_VIVO` → `gpu_mux_mode` |
| `GPUXGConnected` (78) | 0x00090018 | XG Mobile conectado | L | 1 = conectado | `EGPU_CONNECTED` → `egpu_connected` |
| `GPUXG` (79) | 0x00090019 | Activar XG Mobile | L/E | 0, 1, 0x101 (`xgm_special`) | `EGPU` → `egpu_enable` |
| `GPUDisplayConnect` (80) | 0x00090030 | Monitor externo en el dGPU | L | bits (L780-L784) | — |
| `GPU_BASE` (133) | 0x00120099 | TGP base | L | W | `DGPU_BASE_TGP` → `nv_base_tgp` (solo armoury) |
| `GPU_POWER` (134) | 0x00120098 | TGP adicional | L/E | 0..`MaxGPUPower` (75 estático; se recalcula como `max nvidia-smi − base − MaxGPUBoost`, Fans.cs) | `DGPU_SET_TGP` → `nv_tgp` (armoury) |

#### Batería y carga

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `BatteryLimit` (85) | 0x00120057 | Límite de carga | E | 40–100; en **GA403** se redondea a 60/80/100 (BatteryControl.cs L67-L80) | `RSOC` → `power_supply/BAT*/charge_control_end_threshold` (0–100, sin lectura del firmware) |
| `BatteryDischarge` (67) | 0x0012005A | Potencia de descarga | L buffer (Int16/100 W) | — | — |
| `ChargerMode` (58) | 0x0012006C | Tipo de cargador | L | 1 = barril, 2 = USB-C | `CHARGE_MODE` → `charge_mode` (RO) |

#### Ventiladores

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `CPU_Fan` (63) / `GPU_Fan` (64) / `Mid_Fan` (65) | 0x00110013 / 0x00110014 / 0x00110031 | Velocidad del ventilador | L | `raw & 0xFFFF` en unidades de 100 rpm; > 120 se considera inválido | `*_FAN_CTRL` → hwmon `fan1/2/3_input` (rpm) |
| `DevsCPUFan` (97) / `DevsGPUFan` (98) | 0x00110022 / 0x00110023 | Rango mínimo/máximo (método alternativo) | E 2 bytes (0–255) | — | — |
| `DevsCPUFanCurve` (100) / `DevsGPUFanCurve` (101) / `DevsMidFanCurve` (102) | 0x00110024 / 0x00110025 / 0x00110032 | **Curvas de ventilador** | L/E 16 bytes (8 temperaturas en °C + 8 % de duty); en lectura, el arg = modo | % 0–100 por punto, escalado con `fan_scale` | `*_FAN_CURVE` → hwmon `asus_custom_fan_curve`: `pwmN_auto_point[1-8]_{temp,pwm}` (pwm 0–255) y `pwmN_enable` (1 custom, 2 auto, 3 reset) |
| `DevsCPUFanFloor` (104) / `GPU` (105) / `Mid` (106) | 0x00110026 / 0x00110027 / 0x00110033 | Suelo de ventilador | L buffer | — | — |
| `FanHysteresis` (108) | 0x00110034 | Histéresis | L/E | `up \| down<<8`; escritura de 16 bytes, 2 o 3 ranuras | — |

#### Temperaturas

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `Temp_CPU` (109) | 0x00120094 | Temperatura de CPU | L (°C) | — | — (hwmon `k10temp` en Linux) |
| `Temp_GPU` (110) | 0x00120097 | Temperatura de GPU (lectura de respaldo) | L | se acepta 0–125 | ⚠ El kernel define 0x00120097 como **`DGPU_POWER_STATE`** (0 = D3cold, 1 = D0) → `dgpu_power_state` (armoury, 7.4). **Semántica en conflicto** [DOC ambos; INF: G-Helper solo lo usa si NVAPI falla] |

#### Límites de potencia (PPT) y GPU NVIDIA

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `PPT_APUA0` (112) | 0x001200A0 | sPPT (AMD) / PL2 | E | 5..MaxTotal (150 por defecto; **90 en GA403** por `IsCPULight`) | `PPT_PL2_SPPT` → `ppt_pl2_sppt` |
| `PPT_EDCA1` (113) / `PPT_TDCA2` (114) | 0x001200A1 / 0x001200A2 | EDC / TDC | definidos, sin uso | — | — |
| `PPT_APUA3` (115) | 0x001200A3 | SPL / PL1 | E | 5..MaxTotal | `PPT_PL1_SPL` → `ppt_pl1_spl` |
| `PPT_CPUB0` (117) | 0x001200B0 | PPT de CPU (todo AMD) | E | 5..MaxCPU (100) | `PPT_APU_SPPT` → `ppt_apu_sppt` |
| `PPT_CPUB1` (118) | 0x001200B1 | Plataforma (2022) | definido, sin uso | — | `PPT_PLAT_SPPT` → `ppt_platform_sppt` |
| `PPT_TOTAL9A` (120) | 0x0012009A | Cross-load (NVIDIA antiguas) | E | 0..40 (125 Intel HX) | — |
| `PPT_GPUCPU9C` (121) | 0x0012009C | Dynamic Boost GPU→CPU | E | 0..10, en pasos de 5 | — |
| `PPT_TEMP9E` (122) | 0x0012009E | Límite de temperatura de CPU | E | 75..97 (103 Intel HX) | — |
| `PPT_CROSS9F` (123) | 0x0012009F | Cross-loading | E | 0..40 | — |
| `PPT_GPUC0` (125) | 0x001200C0 | **NVIDIA Dynamic Boost** | E | 5..MaxGPUBoost (25; 15/20/5 según el modelo) | `NV_DYN_BOOST` → `nv_dynamic_boost` |
| `PPT_APUC1` (126) | 0x001200C1 | fPPT (AMD) | E | 5..MaxTotal | `PPT_PL3_FPPT` → `ppt_pl3_fppt` (`ppt_fppt` en asus-wmi) |
| `PPT_GPUC2` (127) | 0x001200C2 | **Temperatura objetivo de NVIDIA** | E | 75..87 | `NV_THERM_TARGET` → `nv_temp_target` |

#### CPU y memoria

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `CORES_CPU` / `CORES_MAX` / `CORES_MIN` (129-131) | 0x001200D2 / D3 / D4 | Núcleos E/P (solo Intel) | L/E | `0x0[E]0[P]` | — |
| `APU_MEM` (136) | 0x000600C1 | Memoria asignada al iGPU | L/E | enum `[0,2,3,4,5,7,8,9,6]`, con `0x100` como bandera | `APU_MEM` → `apu_mem` (armoury; rechaza 0x100/0x101) |
| `VRAM_MEM` (137) | 0x000600C4 | Opciones de VRAM (modelos nuevos) | L buffer / E | — | — |

#### Pantalla

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `ScreenOverdrive` (87) / `ScreenOverdriveSupport` (88) | 0x00050019 / 0x00050020 | Overdrive del panel | L/E | 0/1 | `PANEL_OD` → `panel_od` / `panel_overdrive` |
| `ScreenMiniled1` (89) / `ScreenMiniled2` (90) | 0x0005001E / 0x0005002E | Mini-LED | L/E | 0/1/2 | `MINI_LED_MODE{,2}` → `mini_led_mode` |
| `ScreenFHD` (91) | 0x0005001C | Panel en FHD/UHD | L/E | 0/1 | `PANEL_HD` → `panel_hd_mode` |
| `ScreenHDRControl` (92) | 0x00050071 | Control HDR del panel | L/E | 0/1 | **No existe en el kernel** |
| `ScreenOptimalBrightness` (94) | 0x0005002A | Brillo óptimo | L/E | 0/1 | `SCREEN_AUTO_BRIGHTNESS` → `screen_auto_brightness` |
| `ScreenInit` (95) | 0x00050011 | `// ?`, sin uso | — | — | `BACKLIGHT` |
| `ScreenPadToggle` / `Brightness` (155-156) | 0x00050031 / 0x00050032 | ScreenPad | E | — | `SCREENPAD_*` |

#### Teclado, entrada, LEDs y otros

| Constante (L) | ID | Uso | L/E | Valores (código) | Kernel / sysfs Linux |
|---|---|---|---|---|---|
| `TUF_KB_BRIGHTNESS` (139) | 0x00050021 | Brillo del teclado (vía ACPI) | E | `0x80 \| nivel` | `KBD_BACKLIGHT` → LED `asus::kbd_backlight` |
| `KBD_BACKLIGHT_OOBE` (140) | 0x0005002F | OOBE (Vivo/Zen) | E | — | `OOBE` |
| `TUF_KB` / `TUF_KB2` / `TUF_KB_STATE` (142-145) | 0x00100056 / 0x0010005A / 0x00100057 | RGB y estado de energía del teclado TUF | E | buffer de 6 bytes / máscaras | `TUF_RGB_MODE{,2}`, `TUF_RGB_CMD` → `kbd_rgb_mode` / `kbd_rgb_state` |
| `MicMuteLed` / `SoundMuteLed` (147-148) | 0x00040017 / 0x0004001C | LEDs de mute | E | 0/1 | `MICMUTE_LED` / `MUTE_LED` (LED class) |
| `SlateMode`, `TabletState`, `TentState` (150-152) | 0x00120063, 0x00060077, 0x00060062 | Modo tableta | L | — | `KBD_DOCK`, `LID_FLIP_ROG`, `LID_FLIP` |
| `FnLock` (153) | 0x00100023 | FnLock | L/E | 0/1 | `FNLOCK` |
| `CameraShutter` / `CameraLed` (158-159) | 0x00060078 / 0x00060079 | Obturador y LED de la cámara | L/E | — | `CAMERA_LED_NEG` / `CAMERA_LED` |
| `StatusLed` (160) | 0x000600C2 | LED de estado | L/E | 0/7 | — |
| `BootSound` (162) | 0x00130022 | Sonido POST | L/E | 0/1 | `BOOT_SOUND` → `boot_sound` |
| `UniversalControl` (40) | 0x00100021 | Emula teclas | E | 0x88 modo avión, 0x6C dormir, 0x10/0x20 brillo, 0xC4/0xC5 retroiluminación… | — (las teclas llegan por evdev en Linux) |

> Las constantes con un solo uso (`PPT_EDCA1`, `PPT_TDCA2`, `PPT_CPUB1`, `PowerSavingMode`, `ScreenInit`) se han verificado con grep: solo aparecen en su declaración [DOC].

### 1.4 Otros canales de hardware fuera de AsusACPI [DOC, recuentos con grep]

| Canal | Ficheros / referencias | Notas para el modo virtual [INF] |
|---|---|---|
| HID de ASUS (`AsusHid.*`) | 84 refs / 8 ficheros | PIDs de Aura `MAIN_AURA_PIDS` (incluye **0x19B6**), informe 0x5D. El teclado del G14 2025 es un dispositivo USB interno: se queda en el host |
| Slash/AniMe (`SlashDevice`, `AnimeMatrixDevice`) | 101 refs / 6 ficheros | `SlashDevice.Detect()`: 0x19B6 + informe 0x5D → `SlashDeviceAura` (2025); 0x193B + 0x5E → `SlashDevice` (2024). Ya existe la abstracción `UsbProvider`/`WindowsUsbProvider`, una costura natural |
| NVIDIA (`NvidiaGpuControl`, NvAPI, NVML, nvidia-smi) | 37 / 6 | Funciona dentro del invitado si el dGPU se pasa por VFIO |
| AMD ADL2 (`AmdGpuControl`) | 45 / 4 | El iGPU no estará en el invitado. Telemetría a través del HMS |
| PawnIO / Ryzen SMU | 28 / 2 | **Desactivar en el invitado.** No hay SMU físico, y sería acceso en crudo. El undervolt y el límite de temperatura pasan al HMS (opcional) |
| `XGM.*` | 90 / 11 | No aplica al G14 2025 [INF] |
| `PowerNative` (planes de Windows) | 24 / 5 | Sigue siendo local en el invitado |
| `ScreenNative` (Win32) | 12 / 3 | Funciona sobre la pantalla que vea el invitado |
| `AsusService` | 12 / 4 | Sin servicios de ASUS en la VM: no hace nada |

---

## 2. Funciones con comprobación de modelo y qué aplica al GA403WP

La detección usa `ContainsModel()`, una subcadena sin distinguir mayúsculas sobre `Win32_ComputerSystem.Model` ([GH/app/AppConfig.cs#L182-L183](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AppConfig.cs#L182-L183), `LoadModel` L131-L145) [DOC].

⚠ **En una VM, el modelo sale del SMBIOS que proporcione QEMU** (`-smbios type=1,product=…`). Si no se copian los strings del host, ninguna de estas comprobaciones se activa [INF].

Predicados que se cumplen para GA403WP (verificados en `AppConfig.cs`) [DOC]:

| Predicado (línea) | Condición | Efecto |
|---|---|---|
| `IsSlash()` (L500) | `GA403`… | UI de Slash en lugar de AniMe |
| `IsOLED()` (L515) | incluye `IsSlash()` | Panel tratado como OLED (sin overdrive, etc.) |
| `IsLampArray()` (L560), `IsDynamicLighting()` (L802) | incluyen `IsSlash()` | Windows Dynamic Lighting / LampArray |
| `IsNoDirectRGB()` (L575) | incluye `IsSlash()` | Sin RGB directo |
| `IsCPULight()` (L682) | `GA403` | **`MaxTotal = 90 W`** ([AsusACPI.cs L366-L369](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/AsusACPI.cs#L366-L369)) |
| `IsChargeLimit6080()` (L795) | `GA403` | Límite de carga **solo 60/80/100** |
| `FanSensorControl.GetDefaultMax()` / `GetDefaultMin()` ([Fan/FanSensorControl.cs#L76-L84](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/Fan/FanSensorControl.cs#L76-L84)) | `GA403` | Máximos {68, 68, **80**} (×100 rpm) y mínimos {22, 22, 22}: **3 ventiladores** (CPU, GPU y central) |
| `NvidiaSmi.GetDefaultMaxGPUPower()` ([Gpu/NVidia/NvidiaSmi.cs#L11](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/Gpu/NVidia/NvidiaSmi.cs#L11)) | `GA403` | Respaldo de 90 W cuando nvidia-smi no responde |
| `ColorProfileHelper` (L469) | `GA403WP` exacto | Paquete de perfil de color de ASUS `22129-XXPL3G…zip` |

Predicados que **no** se cumplen y por qué importan:

- **`DynamicBoost15()` (L640)** incluye GA403UM/UH/GM, pero **no GA403WP ni GA403WM** [DOC].
  - En consecuencia, `MaxGPUBoost` = 25 W.
  - La especificación de ASUS para el GA403WP (y el GA403UP) es TGP 75 W en Turbo / 85 W en Manual, **Dynamic Boost de 15 W** y máximo de 90/100 W [DOC: [ROG, lista de TGP 2025](https://rog.asus.com/articles/rog-gaming-laptops/the-complete-list-of-geforce-gpu-power-specifications-for-2025-rog-and-tuf-gaming-laptops/)].
  - Efecto: el slider de TGP adicional se calcula con 25 en lugar de 15 y queda recortado. Es el mismo fallo que el issue [#6362](https://github.com/seerge/g-helper/issues/6362) para GA403UH, que se arregló añadiendo el modelo a la lista [COM].
  - g-helper-linux sí incluye `GA403WP` en su lista ([GHL/src/Helpers/AppConfig.cs#L599](https://github.com/utajum/g-helper-linux/blob/d8d460859ec392e332796002376b194244c7c75d/src/Helpers/AppConfig.cs#L599)) [DOC].
  - **Conviene corregirlo upstream o en el fork** [INF].
- **`IsResetRequired()` (L672)**: solo GA403UI/UU/UV (la solución temporal del G14 2024 en ModeControl L148-L152). No aplica [DOC].
- **`IsAnimeMatrix()`, `IsWhite()`, `NoAura()`, `IsSlashLong()`**: no aplican [DOC].
- **`IsG14AMD()`**: `GA402R` (G14 2022). No aplica [DOC].

Funciones que **se detectan en tiempo de ejecución** (no por modelo) [DOC]:

- **MUX y Eco:** botones visibles si `DeviceGet(GPUEco) >= 0` y `DeviceGet(GPUMux) >= 0` (`GPUModeControl.InitGPUMode`, L32-L48).
- **Ventilador central:** `IsSupported(Mid_Fan)` o una curva central no vacía (Fans.cs L1200). Se guarda `mid_fan = 1`.
- **Paneles de PPT:** `IsSupported(PPT_APUA0)` o CPU AMD; `IsAllAmdPPT()` = B0 sin C0. El GA403WP tiene NVIDIA, así que no es «all-AMD» y muestra SPL, sPPT y fPPT. También se comprueban C1, 9C, 9E y 9F (Fans.cs L1044-L1050).
- **Dynamic Boost y temperatura de NVIDIA:** `IsSupported(PPT_GPUC0 / PPT_GPUC2)`.
- **TGP:** `GPU_BASE` + `GPU_POWER`.

Notas de hardware del G14 2025:

- **Ventiladores:** ASUS publicita «Tri-Fan Technology» [DOC: [página del producto](https://rog.asus.com/laptops/rog-zephyrus/rog-zephyrus-g14-2025/), «varía según SKU»]. El código de G-Helper asume 3 ventiladores para GA403. **3 ventiladores controlables (CPU, GPU y central)**: [INF a partir de [DOC] de los dos lados]. Hay que confirmarlo leyendo `0x00110031` o `fan3_input` en el equipo.
- **Slash:** el GA403 2025 usa el PID 0x19B6 (informe 0x5D), compartido con Aura. El 2024 usaba 0x193B (0x5E) [DOC: G-Helper `SlashDevice.Detect`; asusctl `rog-slash/src/data.rs`, que mapea `GA403W` → `GA403_2025`].
- **Retroiluminación del teclado:** asusctl define GA403WR/WW como RGB de una zona (`Static, Breathe, RainbowCycle, RainbowWave, Pulse`, sin zonas, layout `ga401q`). **No hay entrada GA403WP** ([AC/rog-aura/data/aura_support.ron L948-L963](https://github.com/OpenGamingCollective/asusctl/blob/f96a17463381968631e1b82753dc6d56a25497fc/rog-aura/data/aura_support.ron#L948-L963)) [DOC]. En Windows, G-Helper lo controla con HID 0x5D y, como no hay RGB directo, también con LampArray [DOC].
- **Optimized y cambio automático con cargador:** son genéricos y no dependen del modelo (sección 3).

---

## 3. Modos de GPU en G-Helper: Eco, Standard, Ultimate y Optimized

Código: [GH/app/Gpu/GPUModeControl.cs](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/app/Gpu/GPUModeControl.cs) [DOC].

### Estado actual (`InitGPUMode`, L24-L76)

- Si `mux == 0` → **Ultimate**.
- Si no: `eco == 1` → **Eco**; en otro caso, **Standard**.

### Eco y Standard (`SetGPUEco`, L164-L233)

1. Si se pasa a Eco:
   - Cierra las apps que usan el dGPU (`KillGPUApps`).
   - Libera el control de NVAPI.
   - En plataformas NV, detiene el servicio de NVIDIA.
2. `acpi.SetGPUEco(eco)` (`AsusACPI.cs` L544-L558): lee el flag y **solo escribe si cambia** (DEVS 0x00090020).
3. Espera `refresh_delay` (500 ms), vuelve a leer el estado y ajusta el refresco.
4. Si se pasa a Standard:
   - Puede reiniciar los servicios de NVIDIA (`nv_delay`, 5 s).
   - Vuelve a crear el control de GPU con reintentos.
   - Comprueba el «Standard half-state» (en GU605/H7606 fuerza de nuevo `GPUEco = 0`).
5. **No requiere reinicio** [DOC].

### Ultimate (L107-L135)

1. Comprueba que existe el MUX.
2. Pide confirmación («Ultimate Mode requires restart», `Strings.resx` L144-L146).
3. Pasa a Standard (`SetGPUEco(0)`) y espera 500 ms.
4. Si el dGPU sigue en Eco, aborta.
5. Escribe **`GPUMux = 0`** y ejecuta `shutdown /r /t 1`: **reinicio obligatorio**.

Al salir de Ultimate escribe `GPUMux = 1` y también reinicia (L97-L106). Existe una «MUX hybrid recovery»: manteniendo Ctrl+Shift+Alt+M4 durante 3 s se fuerza `GPUMux = 1` y se reinicia (InputDispatcher L595-L605) [DOC].

### Optimized (`ButtonOptimized_Click` en Settings.cs L1660-L1665 y `AutoGPUMode`, L241-L299)

- Activa o desactiva `gpu_auto`.
- Con `eco == 1` y el equipo enchufado, pasa a Standard.
- Con `eco == 0` y batería, pasa a Eco. Antes:
  - Pregunta si hay apps usando el dGPU (`AlertDGPU`).
  - Pregunta si hay un monitor externo conectado al dGPU (`IsExternalDisplayConnected`).
- Con `mux == 0` (Ultimate) no hace nada.
- «Enchufado» (`IsPlugged`, L235-L237) significa cargador de barril, o USB-C salvo que esté activo `optimized_usbc`.
- Se dispara con los eventos de cambio de alimentación (`SetAutoModes`, Program.cs) [DOC].
- Según el README de G-Helper, «Optimized» = Eco con batería y Standard enchufado [DOC: [README](https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6/docs/README.md)].

### Qué ocurre con el dGPU a nivel PCI en Eco

- El autor de G-Helper explica que Eco es un *toggle* propietario de ASUS que **apaga el dGPU por completo** y que lo gestiona el firmware. Tras arrancar en Eco, el dGPU **no debería aparecer en el Administrador de dispositivos** [COM: seerge en [#4086](https://github.com/seerge/g-helper/issues/4086)].
- En Linux, el comentario del driver dice que puede ser necesario escribir dos veces y hacer un *PCI rescan* porque el ACPI tiene una ruta extra cuando el bus está alimentado ([LX/asus-wmi.c#L841-L846](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-wmi.c#L841-L846)) [DOC]. La FAQ de asus-linux dice que en modo iGPU el dGPU «se elimina forzosamente del sistema» [COM: [asus-linux.org/faq](https://asus-linux.org/faq/)].
- Conclusión: **en Eco el dispositivo PCI desaparece del bus** (hot-unplug del puerto PCIe/root port gestionado por el firmware) [INF con apoyo DOC/COM].
- Implicaciones para Genesis [INF]:
  - **Nunca** debe ejecutarse `dgpu_disable = 1` con el dGPU ligado a `vfio-pci` y asignado a una VM en marcha.
  - Desde Linux 7.4, `asus-armoury` rechaza `dgpu_disable = 1` si el MUX está en dGPU o si `dgpu_power_state` = D0 ([LX/asus-armoury.c#L515-L566](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-armoury.c#L515-L566); commits `bf6e7e433e83` y `b3f06a74fea6`, que **no** están en v7.3 y sí en v7.4-rc) [DOC].

### Interacción con el MUX en Linux

- `gpu_mux_mode`: 0 = dGPU y 1 = Optimus. Al escribirlo, armoury activa **`pending_reboot`** ([LX/asus-armoury.c#L465-L513](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-armoury.c#L470-L513)).
- Rechaza MUX = dGPU con el dGPU desactivado (`-ENODEV`) o con la eGPU activa [DOC].
- La ABI confirma «On switch a reboot is required» ([LX/Documentation/ABI/testing/sysfs-platform-asus-wmi#L70-L91](https://github.com/torvalds/linux/blob/v7.4-rc5/Documentation/ABI/testing/sysfs-platform-asus-wmi#L70-L91)) [DOC].

### Advanced Optimus

- G-Helper **no tiene código** para Advanced Optimus: grep sin resultados para «advanced optimus», «dynamic mux» o «DisplayMode» fuera de ADL [DOC por ausencia].
- En Windows lo gestiona el driver de NVIDIA (ajuste «Display mode» de la NVIDIA App). seerge recomienda dejarlo en *Optimus*, y no en «NVIDIA GPU only», para evitar problemas con Eco [COM: [#5487](https://github.com/seerge/g-helper/issues/5487)].
- En Genesis, el invitado no posee el iGPU ni el MUX, así que **Advanced Optimus no puede funcionar dentro de la VM**. El HMS solo debe exponer los estados estáticos Híbrido y dGPU (MUX), este último con reinicio del host [INF].
- Hay informes de pantallas negras al cambiar de modo, normalmente atribuidas al firmware o a los drivers [COM: [#6132](https://github.com/seerge/g-helper/issues/6132), [#6371](https://github.com/seerge/g-helper/issues/6371), [#5487](https://github.com/seerge/g-helper/issues/5487)].

### Correspondencia en Linux (asusctl / rog-control-center) [DOC: [AC/docs/faq/gpu-switching.md](https://github.com/OpenGamingCollective/asusctl/blob/f96a17463381968631e1b82753dc6d56a25497fc/docs/faq/gpu-switching.md)]

| Modo | `dgpu_disable` | `gpu_mux_mode` |
|---|---|---|
| Integrated (= Eco) | 1 | 1 |
| Hybrid (= Standard) | 0 | 1 |
| Ultimate | 0 | 0 |

asusctl indica que hay que reiniciar tras cambiar.

---

## 4. Licencia, fork y punto de inserción del backend

### 4.1 Licencia

- G-Helper es **GPL-3.0** [DOC: `LICENSE`; API de GitHub `GPL-3.0`].
- Consecuencias [DOC: texto de la GPLv3; INF: aplicación]:
  - El fork (en el invitado) debe seguir siendo GPL-3.0 y distribuirse con su código fuente (o con una oferta escrita), avisos de cambios y licencia completa.
  - **El HMS en el host es un programa independiente** que se comunica por socket/vsock. Según la interpretación habitual de la FSF (comunicación «a distancia» entre programas separados), no queda contaminado. **Salvo** que incorpore código de G-Helper o de g-helper-linux (GPL-3.0), en cuyo caso el HMS también tendría que ser GPL-3.0 [INF].
  - **GPLv3 §6 «Installation Information» (anti-tivoización):** si Genesis se entrega como un *User Product* (un portátil de consumo) con la imagen del invitado firmada o bloqueada, habría que facilitar al usuario la información necesaria para instalar versiones modificadas del fork. Es relevante si se plantea arranque medido o atestación del invitado [INF; texto GPLv3 §6].
  - Upstream incluye blobs (`Pawn/RyzenSMU.bin`, `Pawn/IntelMSR.bin`) que en la variante virtualizada deberían excluirse [DOC; INF].
  - Para evitar confusión con el proyecto original se recomienda **otro nombre para el fork** (p. ej. «G-Helper Genesis») [INF].
- Licencias de terceros:
  - asusctl: **MPL-2.0** [DOC: API de GitHub].
  - g-helper-linux: GPL-3.0 [DOC].
  - rog-helper: MIT [DOC].
  - Kernel: GPL-2.0 (solo se usa desde espacio de usuario).

### 4.2 Dónde se concentra el acceso al hardware [DOC]

- **ACPI/WMI:** el 100 % pasa por `AsusACPI` → `CallMethod` / `DeviceGetLarge` → `Control` → `DeviceIoControl`, más dos accesos `ManagementObject`: `DeviceSetWmi` y `SubscribeToEvents`.
- **Puntos de llamada:** 181 referencias a `Program.acpi` en 14 ficheros. Las principales:
  - `ModeControl.cs`: 39.
  - `InputDispatcher.cs`: 27.
  - `GPUModeControl.cs`: 23.
  - `Fans.cs`: 21.
  - `ScreenControl.cs`: 20.
  - `Extra.cs`: 17.
  - `HardwareControl.cs`: 10.
- **Ritmo de cambios upstream en 2026** (commits que tocan cada fichero, API de GitHub):
  - `AppConfig.cs`: ≥ 100.
  - `ModeControl.cs`: 45.
  - `GPUModeControl.cs`: 35.
  - `AsusACPI.cs`: 33.
  - `AsusHid.cs`: 17.
  - Upstream publica con mucha frecuencia (> 100 commits desde junio de 2026). **Tocar `AppConfig` o los puntos de llamada produciría conflictos constantes** [INF].

### 4.3 Diseño de fork recomendado (diff mínimo y API estrecha) [INF]

**Capa 1: costura de transporte en el invitado** (unas 40 líneas, solo en `AsusACPI.cs` + `Program.cs`).

```csharp
// Nuevo fichero (no conflictivo): app/Platform/IAcpiTransport.cs
public interface IAcpiTransport {
    bool IsConnected { get; }
    // methodId = DSTS/DEVS/INIT; args tal como hoy; outSize 16 o 64
    byte[] Call(uint methodId, byte[] args, int outSize);
    void SubscribeEvents(Action<int> onEvent);   // sustituye AsusAtkWmiEvent
}
// AsusACPI: Control(CONTROL_CODE, …) dentro de CallMethod/DeviceGetLarge → _transport.Call(...)
// Program.cs L99: acpi = new AsusACPI(Transport.Create());   // ATK (bare metal) o Genesis (VM)
```

- `AtkAcpiTransport` contiene el código actual (`CreateFile`/`DeviceIoControl`): **backend 1, bare metal**.
- `GenesisTransport` implementa el **backend 2**. **No reenvía DSTS/DEVS en crudo.** Contiene una tabla cerrada `devId → operación semántica`:
  - `0x00120075` → `SetThermalPolicy(0..2)`.
  - `0x00110024/25/32` → `SetFanCurve(fan, temps[8], duty[8])`.
  - `0x001200A0/A3/C1` → `SetPpt(kind, watts)`.
  - `0x001200C0/C2/0x00120098` → `SetNvTunable(...)`.
  - `0x00090020/16` → `RequestGpuMode(...)`.
  - `0x00120057` → `SetChargeLimit(pct)`.
  - Las lecturas de ventiladores y temperaturas se convierten en `GetTelemetry()`.
- Cualquier otro ID se responde **localmente** como «no soportado»: `DSTS` devuelve 0, de modo que `DeviceGet` < 0. Así `IsSupported()` oculta la UI correspondiente sin tocar ningún punto de llamada.
- El traductor sintetiza la codificación del firmware (bit `0x10000` de «presente»; `1` = OK en DEVS).

**Capa 2: protocolo semántico y HMS en el host.**

- Transporte: `virtio-vsock`. El CID del invitado lo asigna el host, así que el invitado no puede falsificar su identidad. Además se usa un token o clave por VM y mensajes versionados con schema estricto, p. ej. protobuf o CBOR.
- El HMS **revalida** todo:
  - Rangos por modelo (tabla propia; se pueden copiar los rangos de asus-armoury y de la especificación de ASUS).
  - Límite de frecuencia de peticiones.
  - Máquina de estados de la GPU: no permite Eco con el dGPU asignado a la VM y trata un cambio de MUX como una «petición de reinicio del host» que el usuario confirma en el host.
- El HMS aplica los cambios sobre sysfs/firmware-attributes y **nunca da al invitado ACPI, WMI, EC ni sysfs**.

**Capa 3: otras costuras.**

- **HID (Aura y Slash):**
  - Reemplazar `WindowsUsbProvider` por un `RemoteUsbProvider` semántico (`SetSlashMode`, `SetSlashBrightness`, `SetAuraEffect`) en `AnimeMatrix/Communication/Device.cs` (1 línea en L44).
  - Añadir un despachador en `AsusHid` (Write/SetFeature).
  - El HMS implementa los efectos con su propio driver HID, reutilizable a partir de `rog-slash`/`rog-aura` de asusctl (MPL-2.0).
  - **No** se reenvían informes HID en crudo.
- **PawnIO y SMU:** un flag `virtual_backend` que desactive `RyzenSmu`, el undervolt y el límite de temperatura de CPU (`ModeControl` y `Fans`). Opcionalmente, una RPC `SetCpuTempLimit` hacia el host.
- **Modelo:** QEMU `-smbios type=1,manufacturer=ASUSTeK…,product=<DMI del host>`, y `type=0` con la versión de BIOS. Alternativa: `LoadModel()` pregunta al HMS (2 líneas).
- **Fuente de alimentación:** `Program.currentSource` usa `ChargerMode` (DSTS 0x0012006C) y `SystemInformation.PowerStatus`. El traductor responde con datos del HMS, y la VM necesita batería/AC ACPI emulada o eventos del HMS. La disponibilidad de batería emulada en QEMU **no está verificada** [PREV].
- **Funciones que hay que deshabilitar en la variante virtual:**
  - `Extra.cs` TestACPI (L579) y `ScanRange` (L642).
  - Las actualizaciones de BIOS y drivers (el firmware se gestiona desde el host).
  - `AsusService` (no hace nada en la VM).
  - Ultimate y Optimized, o bien redefinirlos como peticiones al host.

**¿Por qué no una interfaz `IAsusHardware` semántica dentro de la aplicación?**

- Exigiría reescribir unas 150 llamadas en 14 ficheros, varios con mucho movimiento upstream (ModeControl, GPUModeControl, Fans). Cada merge de upstream generaría conflictos.
- La estrategia transporte + traductor concentra el diff en `AsusACPI.cs` (33 commits en 2026, casi nunca en `CallMethod`/`Control`) y en ficheros nuevos.
- La estrechez de la API la garantiza el traductor del invitado más la revalidación del HMS, no la forma de las llamadas [INF].
- Una alternativa, para un fork divergente que no siga a upstream, es la interfaz `IHardwareControl` de g-helper-linux ([GHL/src/Platform/IHardwareControl.cs](https://github.com/utajum/g-helper-linux/blob/d8d460859ec392e332796002376b194244c7c75d/src/Platform/IHardwareControl.cs)). Tiene unas 45 operaciones (`DeviceGet/Set`, `Get/SetFanCurve`, `SetPptLimit`, `SetGpuEco`, `SetGpuMuxMode`, `SetBatteryChargeLimit`, eventos…) y es una **buena referencia para el esquema del protocolo HMS** [DOC; INF].

---

## 5. Equivalentes en Linux (estado a finales de 2026)

### 5.1 asus-wmi / asus-nb-wmi (`/sys/devices/platform/asus-nb-wmi/`) [DOC]

Atributos `DEVICE_ATTR` en [LX/asus-wmi.c](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-wmi.c):

- `throttle_thermal_policy` (L4253): 0 = default, 1 = overboost, 2 = silent; > 2 se rechaza.
- `platform_profile`: quiet/balanced/performance (L4311-L4318).
- `charge_control_end_threshold` en `BAT*` (L1600-L1637): 0–100. Escribe `RSOC`. No se puede leer del firmware y el valor se guarda en memoria.
- hwmon:
  - `pwm1`, `pwm{1,2,3}_enable`, `fan{1,2,3}_input` (L3355-L3366).
  - Dispositivo hwmon `asus_custom_fan_curve` (L4120): 8 puntos por ventilador (`FAN_CURVE_POINTS`), `pwmN_auto_pointM_{temp,pwm}` y `pwmN_enable` (1 = custom, 2 = auto, 3 = reset a los valores de fábrica; L3815-L3845). Incluye el ventilador **central** (`mid_fan_curve_available`).
  - Al cambiar de perfil, las curvas custom se **desactivan** (L4190-L4197).
- Detrás de `CONFIG_ASUS_WMI_DEPRECATED_ATTRS` (**`default y`**, [LX/drivers/platform/x86/Kconfig#L290-L299](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/Kconfig#L290-L299)):
  - `dgpu_disable`, `gpu_mux_mode`, `egpu_enable`, `egpu_connected`, `charge_mode`, `panel_od`, `mini_led_mode`, `available_mini_led_mode`, `boot_sound`, `mcu_powersave`.
  - `ppt_pl1_spl`, `ppt_pl2_sppt`, `ppt_fppt`, `ppt_apu_sppt`, `ppt_platform_sppt`: solo validan **5–250 W**.
  - `nv_dynamic_boost` (5–25) y `nv_temp_target` (75–87).
  - La ABI los marca como «DEPRECATED, WILL BE REMOVED SOON: please use asus-armoury».
- **No existen** en el kernel: el control HDR (0x00050071), la histéresis y el suelo de ventilador, `BatteryDischarge`, PPT 9A/9C/9E/9F, `VRAM_MEM`, `StatusLed` ni el LED de Slash.
  - Para esos casos solo queda el **debugfs** de asus-wmi (`/sys/kernel/debug/asus-nb-wmi/{dev_id,ctrl_param,method_id,dsts,devs,call}`, L5104-L5148). Es acceso en crudo y solo debe usarse para diagnóstico en el host [DOC; INF].
- No hay *quirks* específicos de GA403 en `asus-nb-wmi.c` ni en `asus-wmi.c` (grep `GA403`/`G14` vacío) [DOC].

### 5.2 asus-armoury (`/sys/class/firmware-attributes/asus-armoury/attributes/<attr>/{current_value,min_value,max_value,possible_values,…}`)

- **Fusión:** el primer commit (`f99eb098090e`, «move existing tunings to asus-armoury module») **no está en v6.18 y sí en v6.19** [DOC: comparación de tags con la API de GitHub]. asusctl: «available mainline since linux 6.19» [DOC: README de asusctl en GitLab].
- **Evolución del driver:**
  - `d2d2e7c8fb37` (arreglo de mini-LED MODE2): presente en v7.1.
  - `7bc99dff4d97`: «gate PPT writes behind active fan curve», en **v7.3**.
  - `bf6e7e433e83` (`dgpu_power_state`) y `b3f06a74fea6` («Prevent disabling dGPU when in use»): **v7.4-rc**, merge `platform-drivers-x86-v7.4-1` del 2026-10-28.
- **Atributos** ([LX/asus-armoury.c#L851-L911](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-armoury.c#L851-L911)):
  - `mini_led_mode`, `gpu_mux_mode`, `egpu_connected`, `egpu_enable`, `dgpu_disable`, `dgpu_power_state` (7.4), `apu_mem`.
  - `ppt_pl1_spl`, `ppt_pl2_sppt`, `ppt_pl3_fppt`, `ppt_apu_sppt`, `ppt_platform_sppt`.
  - `nv_dynamic_boost`, `nv_temp_target`, `nv_base_tgp` (RO), `nv_tgp`.
  - `charge_mode`, `boot_sound`, `mcu_powersave`, `panel_overdrive`, `panel_hd_mode`, `screen_auto_brightness`.
  - A nivel global: `pending_reboot`.
  - Los `ppt_*` y `nv_*` tienen límites distintos para AC y para DC.
- **Activación de los ajustes ROG:**
  - Solo si hay coincidencia DMI en la tabla `power_limits` de [LX/asus-armoury.h](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-armoury.h) (91 entradas `DMI_BOARD_NAME`). Si no la hay, aparece «No matching power limits found» y `has_valid_limit()` devuelve false: **atributos invisibles** (L811-L841, L969-L1001).
  - **Entradas GA403:** GA403UI, GA403UM, GA403UV, **GA403WM** (L1496), **GA403WR** (L1528) y **GA403WW** (L1560). **Ninguna para GA403WP** [DOC].
  - En las entradas GA403W*: AC `ppt_pl1_spl` 15–80, `ppt_pl2_sppt` 25–80, `ppt_pl3_fppt` 35–80 y `nv_temp_target` 75–87. `nv_dynamic_boost` 0–15 (WM) / 0–25 (WR/WW); `nv_tgp` 55–85 (WM) / 80–95 (WR/WW). DC: pl1/pl2 hasta 35, fppt hasta 65. Todas tienen **`requires_fan_curve = true`** [DOC].
- **`requires_fan_curve`:** en esos modelos el BIOS **ignora** las escrituras de PPT salvo que haya una curva de ventilador custom activa. Desde 7.3 el driver devuelve `-EBUSY` en ese caso ([LX/asus-armoury.c#L218-L232](https://github.com/torvalds/linux/blob/v7.4-rc5/drivers/platform/x86/asus-armoury.c#L218-L232); hilo LKML de mayo de 2026: [lkml.iu.edu/2605.1/08201.html](https://lkml.iu.edu/2605.1/08201.html), que lista GA403UI/UV/WM/WR/WW entre 28 modelos afectados) [DOC/COM].
- **Inferencia para el GA403WP** [INF]: probablemente se comporta igual que el WM (misma familia, mismo esquema TGP 75/85 + 15). Al no tener entrada:
  - asus-armoury no le aplica el *gating*.
  - Los `ppt_*` heredados pueden «escribirse con éxito» y aun así no tener efecto sin una curva activa.
  - Recomendación: **aportar upstream una entrada DMI `GA403WP`** (también `GA403UP`) basada en la del WM, verificando los rangos en el equipo. Mientras tanto, el HMS debe activar una curva custom antes de escribir PPT, igual que hace g-helper-linux con `EnsureManualFanMode()`.
- **`platform_profile`:** está en asus-wmi (sección anterior). asusctl recomienda no usarlo junto con power-profiles-daemon [COM: notas de la release 6.4.0].

### 5.3 asusctl / asusd / rog-control-center

- **Proyecto migrado:** el README de GitLab dice «This project has been migrated to the OGC … on GitHub» (commit `321b1114a0`, 2026-06-02) [DOC]. Repositorio activo: [github.com/OpenGamingCollective/asusctl](https://github.com/OpenGamingCollective/asusctl), MPL-2.0.
- **Versiones:**
  - Última release **6.5.0** (2026-09-13).
  - main a 2026-11-29 (`f96a174633`, incluye «manage nvidia-powerd…»).
  - Anteriores: 6.4.0 (2026-08-14) y 6.3.11 (2026-07-29). En GitLab, la última fue 6.3.8 (2026-06-02) [DOC].
- **Capacidades** (README y notas de versión) [DOC]:
  - Perfiles y `platform_profile`.
  - Curvas de ventilador por perfil (`fan_curves.ron`).
  - PPT y ajustes vía `asusctl armoury list/get/set` (**exige asus-armoury, 6.19+**).
  - Límite de carga y oneshot.
  - Aura según `aura_support.ron`.
  - AniMe y **Slash** (`rog-slash`: `GA403W` → `GA403_2025`, PID 0x19B6, informe 0x5D).
  - MUX y `dgpu_disable` desde rog-control-center.
  - `boot_sound`, `panel_overdrive`.
  - «Remove supergfxctl completely» (CHANGELOG L91).
- **GA403WP:**
  - Slash: sí, por prefijo [DOC].
  - Aura: no hay entrada; el GA403WM necesitó un `.ron` propio para pasar de Static [COM: [navik61/rog-zephyrus-g14-ga403wm-arch-niri](https://github.com/navik61/rog-zephyrus-g14-ga403wm-arch-niri)].
  - PPT: no vía armoury (sin entrada DMI) [DOC].
- **Para Genesis** [INF]:
  - asusd es un daemon D-Bus pensado para escritorio, no un servicio mínimo y endurecido.
  - Lo más razonable es **reutilizar crates concretos** (`rog-slash`, `rog-aura`, `rog-platform`) o la lógica, y no desplegar asusd en el Management OS.

### 5.4 supergfxctl y Cardwire

- **supergfxctl:**
  - Última release **5.2.7** (2025-02-15) en GitLab y último merge el 2025-11-08 [DOC].
  - Modos: `Integrated`, `Hybrid`, **`Vfio`** (liga el dGPU a vfio-pci), `AsusEgpu`, `AsusMuxDgpu` (siempre con reinicio).
  - `hotplug_type`: `None` (por defecto), `Std` (hotplug del kernel) o `Asus` (usa `dgpu_disable`).
  - Hybrid requiere cerrar sesión; Integrated/Vfio son instantáneos [DOC: [README](https://gitlab.com/asus-linux/supergfxctl)].
  - **Deprecado:** la documentación de asusctl dice «Cardwire is the community's new replacement for the now-deprecated supergfxctl» [DOC: [AC/docs/faq/gpu-switching.md](https://github.com/OpenGamingCollective/asusctl/blob/f96a17463381968631e1b82753dc6d56a25497fc/docs/faq/gpu-switching.md)]. No hay repositorio supergfxctl en OGC (404) [DOC].
- **Cardwire** ([github.com/OpenGamingCollective/cardwire](https://github.com/OpenGamingCollective/cardwire)):
  - Rust, GPL-3.0, creado el 2026-04-27, «early development».
  - Bloquea el GPU con **eBPF LSM**: devuelve `-ENOENT` a quien abra `/dev/dri/*` o `nvidia*`.
  - No refleja el MUX físico [DOC; COM: [jhnhnsn/linux-asus-g14-ga403wr](https://github.com/jhnhnsn/linux-asus-g14-ga403wr)].
- **Para Genesis** [INF]:
  - El host no debe cargar `nvidia`. El dGPU debe ligarse a `vfio-pci` desde el arranque (`driver_override`/`ids=`).
  - Ni supergfxctl ni Cardwire son necesarios. La única lección útil de supergfxctl es su modo `Vfio` y su manejo de `dgpu_disable` y el hotplug.

### 5.5 Tabla de viabilidad para el GA403WP desde Linux (funciones obligatorias)

| Función de G-Helper | Mecanismo en el host | Kernel mínimo | Soporte documentado para GA403WP | Viabilidad |
|---|---|---|---|---|
| Modos Silent/Balanced/Turbo | `throttle_thermal_policy` / `platform_profile` | antiguo (5.6+) | Genérico [DOC] | **Alta** [INF] |
| Curvas de ventilador (3) | hwmon `asus_custom_fan_curve` `pwm{1,2,3}_*` | 5.17+ / ventilador central más reciente [PREV] | Genérico; detección en tiempo de ejecución [DOC] | **Alta**, a confirmar en el equipo |
| Lectura de ventiladores y temperaturas | `fanN_input`, `k10temp`, `amdgpu` hwmon | — | Genérico | **Alta** |
| Límite de carga | `charge_control_end_threshold` | antiguo | Genérico; G-Helper restringe GA403 a 60/80/100 [DOC] | **Alta** (el HMS debe aplicar el redondeo 60/80/100) [INF] |
| PPT (SPL/sPPT/fPPT) | armoury `ppt_*` (**sin entrada para WP**) o `asus-nb-wmi/ppt_*` heredado | 6.19 armoury / heredado (antiguo) | **No** en armoury [DOC] | **Media**: heredado sin límites por modelo + probable requisito de curva activa [INF] |
| Dynamic Boost y temperatura objetivo de NV | armoury `nv_*` (sin entrada) o heredado `nv_dynamic_boost`, `nv_temp_target` | — | **No** en armoury | **Media** (heredado); `nv_tgp` solo en armoury → **baja** sin un parche DMI |
| Eco (`dgpu_disable`) | armoury `dgpu_disable` | 6.19 (+ protecciones en 7.4) | Genérico | **Alta** técnicamente; **incompatible** con el dGPU asignado a la VM [INF] |
| Ultimate (MUX) | armoury `gpu_mux_mode` + `pending_reboot` | 6.19 | Genérico | **Alta**, con reinicio del host [INF] |
| Overdrive del panel / brillo óptimo | `panel_overdrive`, `screen_auto_brightness` | 6.19 | Genérico; en OLED probablemente no aplica [INF] | Baja prioridad |
| HDR | No hay atributo ASUS. HDR es cosa del compositor o del driver | — | — | **No** vía WMI; depende de quién controle el eDP [INF] |
| Refresco | KMS/compositor en el host, o el invitado si controla el panel | — | — | Depende de la topología de pantalla [INF] |
| Slash | HID 0x19B6 (rog-slash) | — | **Sí**, `GA403W` [DOC] | **Alta** |
| Retroiluminación del teclado | LED `asus::kbd_backlight` + HID Aura | — | Sin entrada en asusctl para WP [DOC] | **Alta** para brillo; los efectos necesitan una entrada `.ron` [COM] |
| Undervolt y límite de temperatura de CPU | ryzen_smu / ryzenadj en el host | — | No documentado | Opcional y de riesgo [INF] |

**Kernel de referencia:**

- Ubuntu 26.04 LTS incluye **Linux 7.0** [COM: [Ubuntu Discourse](https://discourse.ubuntu.com/t/26-04-lts-resolute-raccoon-shipping-with-the-final-7-0-linux-kernel/80838)]. Tiene asus-armoury (6.19+), pero **no** el *gating* de PPT (7.3) ni `dgpu_power_state` y la protección «dGPU en uso» (7.4).
- Para Genesis se recomienda un kernel HWE/mainline ≥ 7.4 o *backports* [INF].
- Que `CONFIG_ASUS_ARMOURY=m` esté activado en Ubuntu no está verificado [PREV].

---

## 6. itsameandrea/rog-helper

- **Qué es:** «A TUI for managing ASUS ROG laptops. Tested on 2025 G14.» [DOC: [repo](https://github.com/itsameandrea/rog-helper)].
- **Lenguaje:** **Ruby** (56 KB, unas 1.600 líneas; UI con Charm Ruby) + 1 KB de shell. **Licencia MIT.**
- **Madurez:** creado el 2026-03-23 con **19 commits, todos del mismo día**. Último push el 2026-03-23, **4 estrellas**, 0 forks, sin releases. Paquete AUR declarado. Los documentos de diseño se generaron con una plantilla «superpowers» (`docs/superpowers/…`) [DOC]. Proyecto abandonado o puntual [INF].
- **Alcance:**
  - Envoltorio de las CLI `asusctl` y **`supergfxctl` (deprecado)**.
  - Perfiles, modo de GPU (Integrated/Hybrid/AsusMuxDgpu), límite de carga 60/80/100, Aura, Slash, perfiles de ventilador y preferencias por estado de alimentación.
  - Lee hwmon y `power_supply` directamente.
  - Usa `/sys/devices/platform/asus-nb-wmi/leds/asus::slash`, que **no existe en mainline v7.4-rc5** (grep `slash` vacío en asus-wmi.c). Probablemente procede de un kernel con parches [DOC por ausencia; INF].
- **Seguridad:** construye comandos con interpolación de cadenas (`system("asusctl profile set #{name} …")`, `lib/rog_helper/commands/asusctl.rb`) [DOC]. Sería un riesgo de inyección si alguna vez recibiera entradas no fiables [INF].
- **¿Reutilizable?** **No** como componente de Genesis. A lo sumo sirve como lista de funciones o confirmación de que el límite de carga 60/80/100 y el Slash funcionan en el G14 2025 a través de asusctl [INF].
- **Alternativa relevante encontrada: [utajum/g-helper-linux](https://github.com/utajum/g-helper-linux).**
  - Port de G-Helper a Linux en **C# / .NET 10 (AOT) + Avalonia**, **GPL-3.0**.
  - Unas 594 estrellas, 656 commits, release v1.0.102 (2026-12-01) y canal beta, un solo mantenedor.
  - Backend ASUS por sysfs con detección de asus-nb-wmi o armoury, debugfs WMI opcional y una interfaz `IHardwareControl` con protecciones de seguridad en `SetGpuEco`/`SetGpuMuxMode`.
  - Conoce GA403W para Slash/Aura y Dynamic Boost [DOC].
  - **Es la mejor base de código para el HMS en C#**, o al menos para portar su lógica sysfs. Implica que el HMS sea GPL-3.0 si se reutiliza su código [INF].

---

## 7. Informes públicos sobre GA403WP / GA403 (2025) en Linux

No he encontrado **ningún informe específico del GA403WP** en Linux. Lo más cercano: un listado de Geekbench «GA403WP» en Linux [COM, resultado de búsqueda] y un repo cuyo autor primero creyó tener un WP y resultó ser un WR [COM: [Mhsbrian/OpenBook docs/kernel.md](https://github.com/Mhsbrian/OpenBook/blob/main/docs/kernel.md)].

| Tema | Hallazgo | Etiqueta / fuente |
|---|---|---|
| Atributos MUX / dGPU / PPT | En un GA403WR con kernel 6.18, `asus-wmi` ya expone `dgpu_disable`, `gpu_mux_mode` y `ppt_*` (antes de armoury) | [COM] [OpenBook kernel.md](https://github.com/Mhsbrian/OpenBook/blob/main/docs/kernel.md) |
| amd-pmf | Bloqueado en esa configuración por la dependencia `AMDTEE`/`CRYPTO_DEV_SP_PSP`. Los perfiles van por asus-wmi | [COM] ídem |
| Audio | GA403WR: ALC285 SSID 1043:1024 necesitó un *quirk* (commit mainline `cbd46cbc5470`, *backport*). El micrófono del jack no funciona. Dos amplificadores CS35L56 | [COM] ídem |
| Suspensión | GA403WR (kernel 7.2.x, CachyOS): s2idle solo es fiable descargando `nvidia` antes. Bloqueos por el notificador D de nvidia. Pantalla negra en resume (gfx1150 MES) sin solución. Hibernar funciona con `HibernateMode=shutdown` | [COM] [jhnhnsn/linux-asus-g14-ga403wr](https://github.com/jhnhnsn/linux-asus-g14-ga403wr) |
| Suspensión y RTD3 | GA403WM (kernel 7.3.6, nvidia-open 620.73): servicios de suspensión de NVIDIA + script `nvidia-rtd3-rebind` porque el dGPU no entra en suspensión en 7.3+ | [COM] [navik61/…ga403wm…](https://github.com/navik61/rog-zephyrus-g14-ga403wm-arch-niri) |
| Ventiladores | GA403WR y GA403WM: curvas custom por `fan_curves.ron` de asusd funcionando | [COM] ambos repos |
| Modo MUX dGPU | GA403WR: con MUX = dGPU, NVIDIA mantenía el panel y no se podía descargar el driver, lo que causó pantallas negras tras suspender | [COM] jhnhnsn |
| Límite de carga | rog-helper ofrece 60/80/100 en el «2025 G14». El README del WM no lo confirma | [COM] |
| Slash | Soportado en asusctl `rog-slash` (`GA403W`) | [DOC] |
| Teclado | GA403WM: solo Static sin un `.ron` propio. Fn+F4 lo gestiona un script | [COM] |
| HDR | Sin informes en las fuentes consultadas | — |
| PPT / armoury | Sin entrada GA403WP en mainline. El WM, WR y WW requieren una curva activa | [DOC] / [COM] LKML |
| Windows (G-Helper) | GA403WR: bloqueos con el límite de temperatura de CPU (PawnIO/SMU) tras Windows 26H2 [#6241](https://github.com/seerge/g-helper/issues/6241). GA403WM: ventiladores que no paran en reposo con Silent + curva sin punto a 0 % [#5547](https://github.com/seerge/g-helper/issues/5547) | [COM] |

---

## 8. Recomendaciones para Genesis [INF]

1. **HMS (host):**
   - Servicio mínimo, preferiblemente Rust o C#, que hable con `asus-armoury`, el `asus-nb-wmi` heredado (solo para PPT/NV mientras no haya entrada DMI), hwmon `asus_custom_fan_curve`, `power_supply` y HID 0x19B6 (Slash y Aura).
   - Tabla de límites por modelo propia. Para el GA403WP: SPL/sPPT/fPPT hasta 80 W en AC, Dynamic Boost 0–15, temperatura NV 75–87, TGP según la especificación de ASUS. Todo **verificado en el equipo**.
   - Antes de escribir PPT, activa la curva custom.
2. **dGPU:**
   - `vfio-pci` desde el arranque y `dgpu_disable = 0`.
   - En el invitado, Eco y Optimized se convierten en **peticiones** que el HMS rechaza mientras la VM tenga el dGPU asignado. Opcionalmente: apagar la VM, quitar el dispositivo y aplicar `dgpu_disable`.
   - Ultimate se convierte en una petición de reinicio del host.
3. **Fork del invitado:**
   - Costura de transporte + traductor con lista blanca (sección 4.3).
   - Costuras HID y PawnIO.
   - SMBIOS del host replicado en QEMU.
   - Bloquear TestACPI y ScanRange.
   - Corregir `DynamicBoost15()` para GA403WP.
4. **Upstream:**
   - Proponer la entrada DMI `GA403WP` en `asus-armoury.h`, la entrada `aura_support.ron` en asusctl y `DynamicBoost15` en G-Helper. Reducen la deuda del fork.
5. **Verificaciones en el equipo antes de comprometer el diseño:**
   - `ls /sys/class/firmware-attributes/asus-armoury/attributes`.
   - `cat /sys/devices/platform/asus-nb-wmi/{dgpu_disable,gpu_mux_mode,throttle_thermal_policy}`.
   - `ls /sys/devices/platform/asus-nb-wmi/hwmon/hwmon*/` (buscar `pwm3*`).
   - Lectura del `debugfs` DSTS de 0x00110031, 0x001200A0, 0x001200C0 y 0x00120097.
   - `lsusb | grep 0b05:19b6`.
   - DMI `board_name`.
