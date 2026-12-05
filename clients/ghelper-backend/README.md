# Backend virtualizado de G-Helper (`clients/ghelper-backend`)

Prototipo de la biblioteca C# que el fork de G-Helper usará dentro de una VM de Genesis. En lugar de abrir `\\.\ATKACPI` y lanzar DSTS/DEVS contra el firmware, traduce cada llamada de hardware de G-Helper a una operación tipada de la API `genesis.hw/v1` del servicio de hardware del anfitrión (`genesis-hwmgr`).

Cubre GH-23 (fork con dos backends) y GH-25 (sin canal genérico hacia ACPI, WMI, EC o sysfs) de `docs/PRODUCT_REQUIREMENTS.md`, según ADR-0006 y el diseño de `research/findings/ghelper-asus-linux.md` §4.3.

**No contiene código de G-Helper.** G-Helper es GPL-3.0 y la licencia de Genesis está pendiente (ADR-0010). Los nombres de las constantes (`GPUEcoROG`, `PPT_APUA0`…) se usan solo como identificadores para encontrarlas en el fork; los valores salen de la tabla §1.3 de la investigación.

## Contenido

| Ruta | Qué es |
|---|---|
| `GhelperBackend.slnx` | Solución .NET 10 |
| `src/Genesis.HardwareClient/` | Biblioteca `net10.0`, sin paquetes NuGet |
| `src/.../Protocol/` | Tramas, sobre, identificadores, 21 peticiones, 15 códigos de error, resultados tipados |
| `src/.../GenesisHwClient.cs` | Cliente: conexión persistente, id único por petición, reintento idempotente |
| `src/.../Transport/` | `IHwTransport`, `TcpLabTransport` (laboratorio) y `VirtioVsockTransport` (hueco de producto, sin probar) |
| `src/.../Acpi/` | `AsusAcpiTranslator`, lista cerrada `TranslationTable`, `AsusDeviceIds`, `FanCurveCodec` |
| `tests/Genesis.HardwareClient.Tests/` | Pruebas unitarias y de integración (xUnit) |

## Compilar y probar

```powershell
cd clients\ghelper-backend
dotnet build
dotnet test
```

- Las pruebas de integración arrancan el servidor real `services/target/release/genesis-hwmgr.exe --profile configs/hardware/ga403wp.json --listen 127.0.0.1:<puerto libre>`, uno por prueba, con el backend simulado. Si no existe, compílalo antes: `cargo build --release -p genesis-hwmgr` en `services/`.
- La raíz del repositorio se busca subiendo desde el directorio de salida de las pruebas. Se puede fijar con `GENESIS_REPO_ROOT`.
- Solo las pruebas de integración: `dotnet test --filter Categoria=Integracion`.

### Por qué xUnit

- **Funciona sin red.** `xunit 2.9.2`, `xunit.runner.visualstudio 2.8.2` y `Microsoft.NET.Test.Sdk 17.12.0` ya están en la caché local de NuGet (son los de la plantilla `dotnet new xunit`). Son los únicos paquetes NuGet de la solución; la biblioteca no tiene ninguno.
- **Aislamiento por defecto.** Crea una instancia de la clase por prueba. Cada prueba de integración arranca su propio `genesis-hwmgr`, y eso importa: el servidor limita la frecuencia por (dominio, instancia) y en el laboratorio todas las conexiones son la instancia `lab`, así que compartir servidor haría que unas pruebas frenasen a otras.
- **Paralelismo entre clases** sin configurar nada, útil con procesos externos.
- MSTest y NUnit también valdrían; xUnit es el más extendido en .NET moderno y el que trae la plantilla del SDK.

## Cliente `GenesisHwClient`

- **Trama:** longitud `u32` big-endian + JSON UTF-8 de 1 a 65 536 bytes (`genesis-common`). Una cabecera mayor se rechaza sin reservar memoria ni leer el contenido.
- **Sobre:** `{"v":"genesis.hw/v1","id","op","params"}`. `params` se omite en las operaciones sin parámetros. Las respuestas se validan: versión, `status`, `id` igual al enviado (o ausente en `malformed`/`invalid_id`) y código de error conocido. Cualquier otra cosa es `HwProtocolException`.
- **Tipos fuertes:** una clase por operación (`SetChargeLimit`, `SetFanCurve`…), sin petición genérica; `HwErrorCode` con los 15 códigos; resultados como `record` (`CapabilitiesInfo`, `GpuTransitionInfo`…). Los campos de respuesta desconocidos se ignoran, porque §3 de `HARDWARE_API.md` los declara compatibles.
- **Identificadores:** `gh-<64 bits aleatorios>-<contador>`, siempre dentro de `[A-Za-z0-9_-]{1,64}`. Cada petición lógica tiene uno nuevo y **todos sus reintentos repiten el mismo**. `SendAsync(request, id)` permite fijarlo.
- **Reintentos** (hasta 4 intentos por defecto):
  - Errores `busy`, `backend_failure` y `rate_limited`. Los dos primeros los pide el encargo; `rate_limited` lo marca §7 como «sí, tras esperar». `not_available` e `internal` se pueden añadir en `HwClientOptions.RetryOn`.
  - Tiempo agotado (5 s por intento) o conexión caída: se descarta la conexión, porque puede quedar una respuesta tardía en el flujo, y se abre otra.
  - Se espera exactamente `retry_after_ms` cuando el servidor lo envía. Si pide esperar más que `MaxRetryDelay` (5 s), no se reintenta y se devuelve el error: nunca se reintenta antes de tiempo. Ejemplo: la GPU admite una transición cada 15 s.
  - Sin `retry_after_ms`: espera exponencial desde 200 ms con un 20 % de dispersión.
  - `out_of_range`, `precondition_failed`, `idempotency_conflict`, `invalid_params`, `unauthorized`… no se reintentan.
- **Concurrencia:** una petición en vuelo por conexión (el servidor responde en orden). Todo el código asíncrono usa `ConfigureAwait(false)` para que la llamada síncrona desde WinForms no se bloquee.

## Transportes

### `TcpLabTransport`

TCP hacia `127.0.0.1`/`::1`. Se niega a cualquier otra dirección, igual que el servidor de laboratorio. TCP no autentica: el servidor atribuye todas las conexiones al dominio `--principal` (por defecto `personal`).

### `VirtioVsockTransport`: el hueco para producto (sin probar)

En el producto, el invitado Windows habla por virtio-vsock con `genesis-broker` en el anfitrión (CID 2), que reenvía a `genesis-hwmgr` (HARDWARE_API.md §2). Desde un invitado Windows en KVM no sirve AF_HYPERV: es el transporte de VMBus de Hyper-V y QEMU no emula `hv_sock` [PREV]. Lo que hay es el controlador `viosock` de virtio-win.

Lo leído en `github.com/virtio-win/kvm-guest-drivers-windows`, commit `54e1cb60` del 2026-12-03 [DOC]:

- `viosock/inc/vio_sockets.h`:
  - **La familia de direcciones no es fija.** `ViosockGetAF()` abre `\\??\Viosock` y la pide con `DeviceIoControl(IOCTL_GET_AF = 0x0801300C)`; si falla, devuelve `AF_UNSPEC`.
  - `IOCTL_GET_CONFIG = 0x08013004` devuelve el `guest_cid`.
  - `sockaddr_vm = { USHORT svm_family; USHORT svm_reserved1; UINT svm_port; UINT svm_cid; }`, con puerto y CID en orden del equipo.
  - `VMADDR_CID_HOST = 2`.
- `viosock/lib/install.c`: el proveedor Winsock `%SystemRoot%\System32\viosocklib.dll` («Virtio Vsock STREAM») se registra con `WSCInstallProvider` para `AF_VSOCK`, que vale 40 por defecto en `sys/public.h`, y **solo `SOCK_STREAM`**. Lo mantiene el servicio `VirtioSocketWSP` (`wspsvc`).
- `viosock/tcp-bridge`: puente vsock↔TCP (`vstbridge.exe`) pensado para SSH. Es una alternativa si el proveedor Winsock diera problemas, a costa de un salto TCP local.

Lo que hace `VirtioVsockTransport` [INF, sin verificar en una VM]:

- Pregunta la familia al controlador como `ViosockGetAF()`.
- Crea `new Socket((AddressFamily)af, SocketType.Stream, 0)`; es el mismo patrón que se usa en .NET con AF_HYPERV.
- Conecta con un `VsockEndPoint` propio que serializa `sockaddr_vm` en 16 bytes (el proveedor declara `iMaxSockAddr = sizeof(sockaddr_in)`).

Solo la serialización de la dirección tiene prueba unitaria. En este equipo no hay `viosock`: la prueba comprueba que la consulta falla con un mensaje claro.

Pendiente:

- El puerto del broker (no está fijado en la documentación).
- El saludo con el token por arranque (ADR-0005, `SECURE_BROKER.md`). Pertenece al transporte, no al sobre `genesis.hw/v1`.
- Probarlo en una VM con virtio-win.
- ADR-0005 deja el puerto serie virtio como respaldo.

## `AsusAcpiTranslator`

Recibe exactamente lo que hoy va a `DeviceIoControl(\\.\ATKACPI, 0x0022240C)`: un método (DSTS `0x53545344`, DEVS `0x53564544`, INIT `0x54494E49`) y el bloque de argumentos `[u32 deviceId][u32 valor | búfer]`. Devuelve el búfer de salida con la codificación que espera G-Helper.

1. `Decide` (pura, sin E/S): rechaza, contesta localmente o admite.
   - Se rechaza: un método distinto de DSTS/DEVS/INIT, un device ID fuera de la lista cerrada, una escritura en un ID de solo lectura (o al revés) o un valor fuera de su codificación (modo 3/4, Eco 2, brillo sin `0x80`, curva que no ocupa 16 bytes…).
   - **Lo rechazado no abre conexión ni envía un byte** (hay una prueba de integración que cuenta los bytes del transporte). INIT se contesta en el invitado.
2. `BuildRequest`: convierte lo admitido en una petición tipada. Curvas y límites se aplican al **perfil activo**, que se aprende de `SetPowerProfile`/`GetPowerProfile`.
3. Codificación de las respuestas:
   - DSTS → `0x10000 | valor` si existe y `0` si no. G-Helper resta 65536 y un negativo significa «no soportado», así que el control desaparece de su interfaz sin tocar los puntos de llamada (§1.2).
   - DEVS → `1` si el servicio respondió `ok` o `pending` y `0` en cualquier otro caso. El motivo queda en `LastResult` y los rechazos se avisan en el evento `Rejected`.

La curva de G-Helper (16 bytes: 8 temperaturas en °C y 8 ciclos en %) se convierte en los 8 `{temp_c, duty_pct}` de `SetFanCurve`. El códec no corrige ni recorta: la cota de seguridad la aplica el servicio, que, por ejemplo, rechaza 0 % a 100 °C.

### Matriz de traducción (lista cerrada)

Se genera desde `TranslationTable.ToMarkdown()`; una prueba falla si esta tabla y el código divergen.

| Device ID | Constante | DSTS (lectura) | DEVS (escritura) | Codificación | Notas |
|---|---|---|---|---|---|
| `0x00050021` | `TUF_KB_BRIGHTNESS` | rechazado | `SetKeyboardBacklight` | 0x80 \| nivel | Solo escritura. ⚠ En el GA403 G-Helper parece usar HID Aura (0x19B6) para el brillo [INF §2]: hará falta la costura HID. |
| `0x00090016` | `GPUMuxROG` | `GetGpuState` | `RequestGpuTransition` | 0 Ultimate, 1 híbrido | DEVS 0 → target ultimate (awaiting_reboot, perfil Consola). DEVS 1 → standard [INF: v1 no tiene «volver a híbrido»]. |
| `0x00090020` | `GPUEcoROG` | `GetGpuState` | `RequestGpuTransition` | 1 Eco, 0 dGPU activa | DEVS 1 → target eco; 0 → standard (pending hasta que aparece la dGPU). DSTS = !dgpu_powered. [DOC §1.3, §3] |
| `0x00110013` | `CPU_Fan` | `GetFanTelemetry` `cpu` | rechazado | × 100 rpm | Solo lectura. [DOC §1.3] |
| `0x00110014` | `GPU_Fan` | `GetFanTelemetry` `gpu` | rechazado | × 100 rpm | Solo lectura. [DOC §1.3] |
| `0x00110024` | `DevsCPUFanCurve` | `GetFanCurves` `cpu` | `SetFanCurve` `cpu` | 16 bytes: 8 °C + 8 % | DEVS → SetFanCurve del perfil activo. DSTS con arg de modo → GetFanCurves [INF: arg 0 balanced, 1 silent, 2 turbo]. |
| `0x00110025` | `DevsGPUFanCurve` | `GetFanCurves` `gpu` | `SetFanCurve` `gpu` | 16 bytes: 8 °C + 8 % | Igual que CPU. |
| `0x00110031` | `Mid_Fan` | `GetFanTelemetry` `mid` | rechazado | × 100 rpm | Solo lectura. Presente solo si GetCapabilities.fans incluye mid. [DOC §1.3] |
| `0x00110032` | `DevsMidFanCurve` | `GetFanCurves` `mid` | `SetFanCurve` `mid` | 16 bytes: 8 °C + 8 % | Igual que CPU. |
| `0x00120057` | `BatteryLimit` | `GetBatteryStatus` | `SetChargeLimit` | porcentaje | El servidor solo admite 60/80/100. G-Helper escribe este ID también por WMI (DeviceSetWmi): el fork debe enrutar esa vía aquí. DSTS = charge_limit [INF]. |
| `0x0012006C` | `ChargerMode` | `GetBatteryStatus` | rechazado | 1 barril, 2 USB-C | Solo lectura. v1 no distingue barril de USB-C: se devuelve 1 con cargador y 0 sin él [INF]. |
| `0x00120075` | `PerformanceMode` | `GetPowerProfile` | `SetPowerProfile` | 0 Balanced, 1 Turbo, 2 Silent | 3 (FullSpeed, Vivo) y 4 (Manual) se rechazan. [DOC §1.3] |
| `0x00120094` | `Temp_CPU` | `GetTemperatures` | rechazado | °C | Solo lectura. [DOC §1.3] |
| `0x00120097` | `Temp_GPU` | `GetTemperatures` | rechazado | °C | ⚠ NO CLARO: el kernel define 0x00120097 como DGPU_POWER_STATE. G-Helper solo lo usa si NVAPI falla. Se traduce a gpu_c (null → no soportado). [DOC ambos] |
| `0x001200A0` | `PPT_APUA0` | `GetPowerLimits` `sppt_w` | `SetPowerLimits` `sppt_w` | W | sPPT → sppt_w. Exige curva propia. |
| `0x001200A3` | `PPT_APUA3` | `GetPowerLimits` `spl_w` | `SetPowerLimits` `spl_w` | W | SPL/PL1 → spl_w del perfil activo. Exige curva propia (precondition_failed). |
| `0x001200C0` | `PPT_GPUC0` | `GetPowerLimits` `nv_dynamic_boost_w` | `SetPowerLimits` `nv_dynamic_boost_w` | W | Dynamic Boost → nv_dynamic_boost_w (5–15 en el GA403WP; G-Helper ofrece hasta 25). |
| `0x001200C1` | `PPT_APUC1` | `GetPowerLimits` `fppt_w` | `SetPowerLimits` `fppt_w` | W | fPPT → fppt_w. Exige curva propia. |
| `0x001200C2` | `PPT_GPUC2` | `GetPowerLimits` `nv_temp_target_c` | `SetPowerLimits` `nv_temp_target_c` | °C | Objetivo de temperatura NV → nv_temp_target_c (75–87). |

Lecturas de los ID admitidos:

| ID | Valor devuelto |
|---|---|
| `PerformanceMode` | 0/1/2 según `firmware_mode` |
| `GPUEcoROG` | 1 si la dGPU está apagada |
| `GPUMuxROG` | 0 si el MUX está en dGPU |
| `BatteryLimit` | `charge_limit`, o 100 si no hay |
| `*_Fan` | rpm / 100 |
| `Temp_*` | °C redondeados |
| `PPT_*` | El valor **efectivo** (con el recorte de batería). Se marca presente si el modelo publica ese límite en `GetCapabilities` |
| Curvas | Los 16 bytes; ceros si es la de fábrica |

### Device IDs rechazados a propósito

Son todas las demás constantes de la tabla §1.3. Cualquier otro ID, por ejemplo el barrido `ScanRange` o el campo «TestACPI» de `Extra.cs`, se rechaza con el motivo «fuera de la lista cerrada».

| Device ID | Constante | Motivo |
|---|---|---|
| `0x00040017` | `MicMuteLed` | LED del anfitrión; llegará con eventos (API v1.1). |
| `0x0004001C` | `SoundMuteLed` | LED del anfitrión; llegará con eventos (API v1.1). |
| `0x00050011` | `ScreenInit` | Sin uso en G-Helper. |
| `0x00050019` | `ScreenOverdrive` | SetDisplayMode exige refresh_hz; el overdrive solo no se expresa en v1. G-Helper trata el GA403 como OLED (sin overdrive). |
| `0x0005001C` | `ScreenFHD` | Modo FHD/UHD del panel: sin operación; el panel es del compositor. |
| `0x0005001E` | `ScreenMiniled1` | Mini-LED: el GA403WP es OLED. |
| `0x00050020` | `ScreenOverdriveSupport` | Ver ScreenOverdrive; GetCapabilities.supports_overdrive da la respuesta. |
| `0x0005002A` | `ScreenOptimalBrightness` | Brillo óptimo: sin operación en v1. |
| `0x0005002E` | `ScreenMiniled2` | Mini-LED: el GA403WP es OLED. |
| `0x0005002F` | `KBD_BACKLIGHT_OOBE` | OOBE Vivo/Zen. |
| `0x00050031` | `ScreenPadToggle` | ScreenPad: no existe en el GA403WP. |
| `0x00050032` | `ScreenPadBrightness` | ScreenPad: no existe en el GA403WP. |
| `0x00050071` | `ScreenHDRControl` | HDR: no existe en el kernel; lo gestiona el compositor. |
| `0x00060062` | `TentState` | Modo tableta: no aplica. |
| `0x00060077` | `TabletState` | Modo tableta: no aplica. |
| `0x00060078` | `CameraShutter` | Cámara del anfitrión: sin operación. |
| `0x00060079` | `CameraLed` | Cámara del anfitrión: sin operación. |
| `0x000600C1` | `APU_MEM` | Memoria del iGPU: la iGPU es del anfitrión. |
| `0x000600C2` | `StatusLed` | LED de estado: sin operación ni atributo en el kernel. |
| `0x000600C4` | `VRAM_MEM` | Opciones de VRAM: la iGPU es del anfitrión. |
| `0x00090018` | `GPUXGConnected` | XG Mobile: no aplica al G14 2025. |
| `0x00090019` | `GPUXG` | XG Mobile: no aplica al G14 2025. |
| `0x00090026` | `GPUMuxVivo` | Variante Vivo; el GA403WP usa GPUMuxROG. |
| `0x00090030` | `GPUDisplayConnect` | Sin operación en v1; el panel es del compositor del anfitrión (ADR-0008). |
| `0x00090031` | `StatusMode` | Escritura de búfer opcional (status_mode) sin operación en v1. |
| `0x00090032` | `PowerSavingMode` | Definido y sin uso en G-Helper. |
| `0x00090120` | `GPUEcoVivo` | Variante Vivo; el GA403WP usa GPUEcoROG. |
| `0x00100021` | `UniversalControl` | Emula teclas (modo avión, dormir…): canal genérico, prohibido (GH-25). |
| `0x00100023` | `FnLock` | FnLock: teclas Fn como eventos (API v1.1). |
| `0x00100056` | `TUF_KB` | Búfer RGB TUF en bruto: canal genérico, prohibido (GH-25). |
| `0x00100057` | `TUF_KB_STATE` | Máscaras de energía del teclado TUF: sin operación. |
| `0x0010005A` | `TUF_KB2` | Búfer RGB TUF en bruto: canal genérico, prohibido (GH-25). |
| `0x00110019` | `VivoBookMode` | Vivobook, no ROG. El GA403WP usa PerformanceMode. |
| `0x00110022` | `DevsCPUFan` | Rango mín./máx. en bruto (método alternativo): sin operación; las curvas van por SetFanCurve. |
| `0x00110023` | `DevsGPUFan` | Rango mín./máx. en bruto: sin operación. |
| `0x00110026` | `DevsCPUFanFloor` | Suelo de ventilador: la cota la fija el perfil del anfitrión. |
| `0x00110027` | `DevsGPUFanFloor` | Suelo de ventilador: la cota la fija el perfil del anfitrión. |
| `0x00110033` | `DevsMidFanFloor` | Suelo de ventilador: la cota la fija el perfil del anfitrión. |
| `0x00110034` | `FanHysteresis` | Histéresis de ventilador: sin operación ni atributo en el kernel. |
| `0x0012005A` | `BatteryDischarge` | NO CLARO: búfer (Int16/100 W) de formato no documentado. Usar GetPowerConsumption directamente. |
| `0x00120063` | `SlateMode` | Modo tableta: no aplica. |
| `0x00120098` | `GPU_POWER` | TGP adicional: sin operación en v1 (nv_tgp solo en asus-armoury, sin entrada GA403WP). |
| `0x00120099` | `GPU_BASE` | TGP base: sin operación en v1 (nv_base_tgp solo en asus-armoury, sin entrada GA403WP). |
| `0x0012009A` | `PPT_TOTAL9A` | Cross-load NVIDIA antiguo: sin operación ni atributo en el kernel. |
| `0x0012009C` | `PPT_GPUCPU9C` | Dynamic Boost GPU→CPU: sin operación ni atributo en el kernel. |
| `0x0012009E` | `PPT_TEMP9E` | Límite de temperatura de CPU: sin operación ni atributo en el kernel. |
| `0x0012009F` | `PPT_CROSS9F` | Cross-loading: sin operación ni atributo en el kernel. |
| `0x001200A1` | `PPT_EDCA1` | EDC: definido y sin uso. |
| `0x001200A2` | `PPT_TDCA2` | TDC: definido y sin uso. |
| `0x001200B0` | `PPT_CPUB0` | PPT de CPU de equipos «todo AMD»; el GA403WP (NVIDIA) usa SPL/sPPT/fPPT. |
| `0x001200B1` | `PPT_CPUB1` | Plataforma (2022): definido y sin uso. |
| `0x001200D2` | `CORES_CPU` | Núcleos E/P: solo Intel. |
| `0x001200D3` | `CORES_MAX` | Núcleos E/P: solo Intel. |
| `0x001200D4` | `CORES_MIN` | Núcleos E/P: solo Intel. |
| `0x00130022` | `BootSound` | Ajuste de firmware: se gestiona en el anfitrión. |

## Integración en el fork de G-Helper

El cambio previsto sigue §4.3 de la investigación. Aquí solo se describe; el fork vivirá en su propio repositorio GPL-3.0.

**Ficheros nuevos** (sin conflictos con upstream):

- Una interfaz de transporte ACPI con tres miembros: «¿conectado?», «llamar al método `methodId` con estos argumentos y este tamaño de salida» y «suscribirse a eventos».
- Dos implementaciones:
  - La actual, con `CreateFile`/`DeviceIoControl`, movida tal cual: el backend de equipo físico.
  - Una que delega en `AsusAcpiTranslator` con un `GenesisHwClient` sobre `VirtioVsockTransport` (o `TcpLabTransport` en laboratorio).

**Cambios en `AsusACPI.cs`** (unas 40 líneas):

1. El constructor recibe el transporte en lugar de abrir `\\.\ATKACPI` directamente. La comprobación de «conectado» pregunta al transporte.
2. En `CallMethod` y `DeviceGetLarge`, la llamada a `Control(CONTROL_CODE, …)` pasa a ser la llamada al transporte, con el mismo bloque de argumentos y el mismo tamaño de salida. **Ningún punto de llamada cambia**: `DeviceGet`, `DeviceSet`, `DeviceGetBuffer`, `SetFanCurve`, `IsSupported`… siguen igual, y el traductor sintetiza el bit `0x10000` y el `1` de éxito.
3. `DeviceSetWmi` (por `root\wmi`, que solo usa `BatteryLimit`, Program.cs L509) también pasa por el transporte. Si no, el límite de carga saltaría la costura.
4. `SubscribeToEvents` no hace nada en modo virtual hasta que exista la API v1.1.

**`Program.cs`** (unas 2 líneas): al crear `acpi` (L99) se elige el transporte según una opción de configuración del fork (p. ej. `virtual_backend`).

**Fuera de `AsusACPI`.** Pequeño, pero imprescindible para que el comportamiento sea correcto, no solo seguro:

- `GPUModeControl`:
  - Tras escribir `GPUMux` ejecuta `shutdown /r`. En la VM reiniciaría **el invitado**, cuando Ultimate exige reiniciar **el anfitrión** en el perfil Consola (ADR-0012). En modo virtual hay que sustituirlo por un aviso.
  - Optimized se implementa en el invitado alternando Eco con los eventos de alimentación. Debe pasar a `RequestGpuTransition(optimized)` (o `SetAutoPolicy`), que el servicio ya resuelve con histéresis.
- Desactivar PawnIO/SMU, las actualizaciones de BIOS y controladores, y la detención de servicios de ASUS en modo virtual.
- `Extra.cs`: ocultar «TestACPI» y `ScanRange`. El traductor ya los neutraliza; ocultarlos evita confusión.
- Costura HID aparte para Aura y Slash (`RemoteUsbProvider`, §4.3 capa 3). En el GA403 el brillo del teclado parece ir por HID 0x19B6 y no por `TUF_KB_BRIGHTNESS` [INF].
- Corregir `DynamicBoost15()` para el GA403WP: el servicio ya rechaza 25 W con `out_of_range`.

**Licencia.** Al distribuirse junto al fork, esta biblioteca tendrá que llevar una licencia compatible con GPL-3.0. La propuesta de ADR-0010 (Apache-2.0 para el código propio) lo es. Mientras ADR-0010 no se decida, no se publica nada.

## Discrepancias entre `genesis.hw/v1` y lo que necesita G-Helper

| # | Tema | Detalle | Propuesta |
|---|---|---|---|
| 1 | **Idempotencia tras reconexión** | La caché se indexa por `(dominio, instancia, boot_id, id)`. **Corregido el 2026-12-04:** el servidor de laboratorio ya no da a cada conexión TCP su propio `boot_id`. Todas comparten el de `--boot-id` (1 por defecto), así que un reintento que reconecta con el mismo id se reconoce | En producto, `boot_id` debe salir del arranque de la VM (token del broker), no de la conexión |
| 2 | Escrituras PPT una a una | G-Helper escribe cada PPT con su propio DEVS. El servicio valida SPL ≤ sPPT ≤ fPPT **después de fusionar** cada petición, así que el orden importa: bajar sPPT por debajo del SPL configurado falla con `invalid_params` aunque la siguiente escritura lo arreglase | Que el fork agrupe los PPT en un solo `SetPowerLimits`, o que el servicio valide el orden solo al aplicar |
| 3 | PPT antes de la curva | Si G-Helper escribe PPT antes de la curva, el servicio responde `precondition_failed` (`requires_fan_curve`) y G-Helper ve un 0 | Ordenar en el fork: modo → curvas → PPT, como hace el propio servicio |
| 4 | Perfiles | G-Helper tiene modos personalizados ilimitados sobre 3 modos de firmware; v1 tiene 5 perfiles. `PerformanceMode` solo distingue 0/1/2, así que curvas y límites de un modo personalizado de G-Helper caen sobre `silent`/`balanced`/`turbo` y sobrescriben los ajustes guardados de ese perfil | Mapear modos personalizados a `custom1`/`custom2` en el fork, o añadir más perfiles personalizados a la API |
| 5 | Curvas de fábrica | `GetFanCurves` devuelve `"factory"` sin puntos; G-Helper lee la curva de fábrica por DSTS para mostrarla | Añadir los puntos de fábrica a `GetFanCurves` (v1.x, campo de respuesta nuevo, compatible) |
| 6 | Modo de la lectura de curvas | El argumento de modo del DSTS de curvas lleva 1↔2 intercambiados [DOC §1.2 + PREV asus-wmi]. Se asume 0 balanced, 1 silent, 2 turbo | Verificar en el equipo (HW-1) |
| 7 | TGP (`GPU_BASE`, `GPU_POWER`) | Sin operación: `nv_tgp` solo existe en asus-armoury y no hay entrada DMI para el GA403WP | Añadir `nv_tgp_w` cuando haya atributo; hasta entonces G-Helper oculta el control |
| 8 | PPT 9A/9C/9E/9F, histéresis, suelo y rango de ventilador, `BatteryDischarge` | Sin operación ni atributo en el kernel; el formato de `BatteryDischarge` no está claro | Rechazados. El consumo va por `GetPowerConsumption` desde código del fork, no por device ID |
| 9 | Overdrive y refresco | G-Helper cambia el refresco por Win32 en el invitado y el overdrive por ACPI. En Genesis el panel es del compositor del anfitrión (`SetDisplayMode`, que exige `refresh_hz`) | Costura en `ScreenControl` que llame a `SetDisplayMode` |
| 10 | Volver de Ultimate | DEVS `GPUMux = 1` no tiene equivalente exacto (Ultimate es un perfil de arranque); se traduce a `RequestGpuTransition(standard)`, que anula `ultimate_requested` [INF] | Operación explícita para elegir el perfil de arranque, o documentarlo así |
| 11 | Cargador | `ChargerMode` distingue barril (1) de USB-C (2) y G-Helper lo usa para Optimized (`optimized_usbc`). `GetBatteryStatus` solo da `ac_online` | Añadir `ac_type` a `GetBatteryStatus` |
| 12 | `Temp_GPU` | 0x00120097 es temperatura en G-Helper y `DGPU_POWER_STATE` en el kernel | Se traduce a `gpu_c` (null → no soportado). Con la RTX en la VM, NVAPI la lee localmente |
| 13 | Teclas Fn, LED de mute, FnLock | Llegan al anfitrión. Sin eventos en v1 | API v1.1 (`Subscribe`, tema `hotkey`) |
| 14 | Lecturas fallidas | Una lectura que falla (transporte o error) se presenta como «no soportado» y oculta el control hasta que G-Helper vuelva a preguntar (`IsSupported` usa caché) | Que el fork no guarde en caché los «no soportado» en modo virtual |
| 15 | Límite de carga 70 % | G-Helper ya redondea a 60/80/100 en GA403 (`IsChargeLimit6080`); si no lo hiciera, el servicio responde `out_of_range` | Ninguna: coherente |

## Lo que falta

- **Teclas Fn como eventos** (API v1.1, `Subscribe` con tema `hotkey`), junto con LED de mute, FnLock y la actualización de la interfaz sin sondeo.
- **vsock real:** probar `VirtioVsockTransport` en una VM con virtio-win, fijar el puerto del broker e implementar el saludo con el token por arranque.
- **Firma del binario:** Authenticode de la biblioteca y del fork. Ojo con GPLv3 §6 (información de instalación) si la imagen del invitado se bloquea.
- Costuras de HID (Aura/Slash), pantalla y GPU en el fork, y las propuestas de la tabla de discrepancias.
- Verificaciones en el equipo: argumento de modo de las curvas, 3 ventiladores y semántica de 0x00120097.

## Resultado de las pruebas

Ejecución del 2026-12-04 en Windows 11 con el SDK 10.0.401 y `services/target/release/genesis-hwmgr.exe` ya compilado:

- `dotnet build`: 0 errores, 0 advertencias (`TreatWarningsAsErrors` activado).
- `dotnet test`: **117 superadas, 0 con error, 0 omitidas**. 107 son unitarias (casos de `Theory` incluidos) y 10 de integración contra el servidor real.

| Grupo | Qué comprueba |
|---|---|
| `FrameCodecTests` | Cabecera big-endian, ida y vuelta, trama vacía, máximo exacto, trama grande rechazada sin leer el contenido, truncados |
| `ProtocolTests` | Las 21 operaciones y los 15 códigos coinciden con `protocol.rs`; parámetros iguales a `example_params`; validación de id; respuestas fuera de protocolo |
| `ClientRetryTests` | Mismo id en reintentos ante `busy`/`backend_failure`/`rate_limited`; `retry_after_ms` respetado; tiempo agotado → reconexión con el mismo id; errores definitivos sin reintento |
| `TranslatorTests` | Lista cerrada: cada constante clasificada una vez, ID desconocidos y conocidos rechazados en ambos sentidos, valores fuera de codificación, traducción de cada ID admitido, curva de 16 bytes → 8 puntos, codificación `0x10000`/`1` |
| `FanCurveAndTransportTests` | Códec de curvas, transporte de laboratorio solo en bucle local, `sockaddr_vm`, matriz del README = código |
| `LabServerClientTests` (integración) | `GetCapabilities`; carga 80 aceptada y 70 → `out_of_range`; `precondition_failed` sin curva y aceptación tras la curva; `standard` → `pending` → `done`; repetición con el mismo id idéntica byte a byte y una sola entrada de auditoría; `idempotency_conflict`; Ultimate → `awaiting_reboot` |
| `LabServerTranslatorTests` (integración) | 22 llamadas prohibidas (ID desconocidos, `UniversalControl`, `GPU_POWER`, barrido, WDOG) sin ninguna conexión ni byte enviado; flujo completo de G-Helper (modo, curva, PPT, carga, Eco → Standard, teclado) por DSTS/DEVS |
