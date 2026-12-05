# GHELPER_INTEGRATION — G-Helper en Genesis

Cómo conserva Genesis las funciones de G-Helper (encargo §8). G-Helper sigue siendo la interfaz que conoce el usuario, pero cuando Windows corre virtualizado ya no toca el hardware.

Otros documentos:
- Decisión: ADR-0006.
- API: `HARDWARE_API.md` y `api/hardware/genesis.hw.v1.schema.json`.
- Servicio: `services/genesis-hwmgr`.
- Cliente C#: `clients/ghelper-backend/README.md`, con la matriz completa de device IDs.
- Investigación: `research/findings/ghelper-and-asus-linux.md`.
- Estado de cada función: `PROJECT_STATUS.md`.

## 1. Principio

| Dónde corre Windows | Quién toca el hardware | Backend de G-Helper |
|---|---|---|
| Nativo (perfil Consola, ADR-0012) | G-Helper, como hoy, por `\\.\ATKACPI` | **Nativo:** el código actual, movido tal cual |
| Virtualizado (Personal, «Juego», Gaming) | `genesis-hwmgr` en el anfitrión, con una lista cerrada de atributos sysfs | **Virtualizado:** `AsusAcpiTranslator` → `GenesisHwClient` → vsock |

El invitado nunca recibe root en el anfitrión, ni ACPI, WMI, EC o sysfs genéricos, ni comandos (encargo §8.3; GH-25). Lo que pide G-Helper se traduce a una de las 21 operaciones tipadas de `genesis.hw/v1`, y el servicio decide según:
- la identidad del transporte;
- la política del dominio;
- los límites del perfil de hardware;
- el estado de la GPU según el orquestador.

## 2. Diseño del fork

**Hecho el 2026-12-04** en `forks/g-helper` (ver `forks/g-helper/GENESIS.md`): costura en `AsusACPI` (constructor, `CallMethod`, `DeviceGetLarge`, `DeviceSetWmi`), sin `shutdown /r` ni actualización automática en la VM. Transporte de laboratorio por TCP (`netsh portproxy` → 10.0.2.2:47800); vsock pendiente. Probado en WSL contra `genesis-hwmgr` simulado.

El fork vive en su propio repositorio GPL-3.0 y sigue el diff mínimo del README del cliente, §«Integración en el fork»:

1. **Costura de transporte en `AsusACPI`.** Una interfaz con tres miembros: conectado, llamar a un método y suscribirse a eventos. Tiene dos implementaciones: la nativa (`DeviceIoControl`) y la virtual (traductor). No cambia ningún punto de llamada de upstream: `DeviceGet`, `DeviceSet`, `SetFanCurve`, `IsSupported` y el resto siguen igual. Son unas 40 líneas en `AsusACPI.cs` y 2 en `Program.cs`.
2. **`DeviceSetWmi`** también pasa por la costura. Si no, el límite de carga la saltaría.
3. **Fuera de `AsusACPI`**, en modo virtual:
   - `GPUModeControl` no ejecuta `shutdown /r` tras pedir Ultimate: en la VM reiniciaría el invitado, no el anfitrión.
   - Optimized pasa a `RequestGpuTransition(optimized)`.
   - Se desactivan PawnIO/SMU, las actualizaciones de BIOS y controladores, la detención de servicios de ASUS, «TestACPI» y `ScanRange`.
4. **Costuras pendientes:** HID (Aura y brillo del teclado del GA403, que parece ir por HID 0x19B6 [INF]) y pantalla (`ScreenControl` → `SetDisplayMode`).
5. **Mantenimiento frente a upstream (R12).** Los ficheros nuevos no chocan con upstream; el diff sobre ficheros existentes se limita a los puntos anteriores. Cada versión de upstream se integra con una prueba que comprueba que la tabla de constantes de `AsusACPI` no ha cambiado. Si cambiara, `TranslatorTests` falla porque toda constante debe estar clasificada.

## 3. Traducción de device IDs

Es una lista cerrada:
- **19 IDs admitidos** se traducen a operaciones tipadas.
- **55 IDs conocidos** se rechazan, cada uno con su motivo.
- **Cualquier otro ID** se rechaza sin abrir conexión, y una prueba cuenta los bytes enviados para comprobarlo.

La tabla completa está en el README del cliente, y otra prueba comprueba que coincide con el código. Resumen:

| Área | IDs admitidos | Operación |
|---|---|---|
| Modo de rendimiento | `PerformanceMode` | `Get/SetPowerProfile` |
| GPU | `GPUEcoROG`, `GPUMuxROG` | `GetGpuState`, `RequestGpuTransition` |
| Batería | `BatteryLimit` (escritura), `ChargerMode` (lectura) | `GetBatteryStatus`, `SetChargeLimit` |
| Ventiladores | 3 RPM y 3 curvas (CPU, GPU, medio) | `GetFanTelemetry`, `Get/SetFanCurve` |
| Temperaturas | `Temp_CPU`, `Temp_GPU` (semántica dudosa; ver §5) | `GetTemperatures` |
| Potencia | SPL, sPPT, fPPT, Dynamic Boost, objetivo de temperatura NV | `Get/SetPowerLimits` |
| Teclado | `TUF_KB_BRIGHTNESS` | `SetKeyboardBacklight` |

Respuestas a G-Helper:
- **DSTS** devuelve `0x10000 | valor`, o 0 si la función no existe; con 0, G-Helper oculta el control.
- **DEVS** devuelve 1 si el servicio respondió `ok` o `pending`, y 0 en cualquier otro caso.

## 4. Paridad de funciones en el GA403WP

Qué hace cada función del encargo §8.2 en este modelo. El estado de implementación está en `PROJECT_STATUS.md`.

| Id | Función | En el GA403WP | Ruta en Genesis |
|---|---|---|---|
| GH-1 | Silent, Balanced, Turbo | `platform_profile` | `PerformanceMode` → `SetPowerProfile` |
| GH-2 | Modos personalizados | G-Helper admite ilimitados; la API, dos (`custom1`, `custom2`) | Discrepancia 4: el fork asigna sus modos a `custom1`/`custom2` |
| GH-3 | Eco | Saca la RTX del bus [MED] | `RequestGpuTransition{eco}`; se rechaza si el orquestador retiene la GPU |
| GH-4 | Standard | `dgpu_disable=0` | Ídem; en cuarentena se rechaza |
| GH-5 | Ultimate | El MUX exige reiniciar | Perfil de arranque Consola (ADR-0012); en virtual, solo `awaiting_reboot` |
| GH-6 | Optimized | Lógica del servicio | En el servicio, con histéresis de 5 s, no en el invitado |
| GH-7 | Perfil según cargador | — | `SetAutoPolicy` |
| GH-8 | Encendido físico de la RTX | `dgpu_disable` | Solo el coordinador; doble barrera con el arrendamiento |
| GH-9 | Ventiladores individuales | 3 ventiladores [DOC] | Una curva por ventilador; HW-2 |
| GH-10 | Curvas | 8 puntos | Validadas contra la cota del perfil |
| GH-11 | RPM | hwmon | `GetFanTelemetry` |
| GH-12 | Temperaturas | CPU en el anfitrión | La GPU, desde el invitado que tiene el controlador (NVAPI) |
| GH-13 | Consumo | Descarga de batería | `GetPowerConsumption`; la APU por RAPL está pendiente |
| GH-14 | Potencia de CPU | SPL/sPPT/fPPT con curva activa | Discrepancias 2 y 3: el fork aplica modo → curvas → PPT y agrupa los PPT |
| GH-15 | Potencia de GPU | Dynamic Boost 5–15 W; sin TGP | Se rechazan 25 W (`out_of_range`); TGP sin operación |
| GH-16 | Límites de potencia | `requires_fan_curve` | `precondition_failed` sin curva |
| GH-17 | Límite de carga | Solo 60/80/100 | G-Helper ya redondea en el GA403 |
| GH-18 | Batería | — | `GetBatteryStatus`; falta el tipo de cargador (discrepancia 11) |
| GH-19 | Teclado | Brillo | `SetKeyboardBacklight`; los efectos Aura necesitan la costura HID |
| GH-20 | Refresco y overdrive | Panel del compositor | `SetDisplayMode` mediante la costura de `ScreenControl` |
| GH-21 | Teclas Fn | Llegan al anfitrión por `asus-nb-wmi` [INF] | Eventos de la API v1.1 |
| GH-22 | Persistencia | — | Ajustes del servicio, revalidados al cargarse |
| GH-23 | Dos backends | — | §2 |
| GH-24 | API formal | — | `HARDWARE_API.md` |
| GH-25 | Sin acceso arbitrario | — | §1 y §3 |

## 5. Discrepancias abiertas

La tabla completa, con 15 filas, está en el README del cliente. Las que cambian el diseño:

| Tema | Decisión o siguiente paso |
|---|---|
| Idempotencia tras reconectar | **Resuelto en el laboratorio el 2026-12-04:** todas las conexiones del servidor comparten `boot_id` (`--boot-id`). En el producto, `boot_id` sale del token por arranque de la VM, nunca de la conexión |
| PPT de uno en uno | El fork agrupa los tres PPT en un `SetPowerLimits`; el servicio sigue validando el orden tras fusionar |
| `Temp_GPU` (0x00120097) | En el kernel es `DGPU_POWER_STATE`. Verificar en HW-1 |
| Argumento de modo de las curvas (1↔2) | Verificar en HW-1 |
| Volver de Ultimate | Se traduce a `standard`; falta una operación explícita para elegir el perfil de arranque |
| Teclas Fn | API v1.1 |

## 6. Experimentos

- **HW-1:** device IDs, curvas y `Temp_GPU`.
- **HW-2:** potencia y curvas.
- **HW-4:** teclas Fn.
- **HW-5:** perfiles.
- **G5:** paridad, en `TEST_PLAN.md`.

La paridad solo se da por superada cuando cada función del §4 funciona en el G14 desde el G-Helper del invitado, o queda descartada con motivo y alternativa.
