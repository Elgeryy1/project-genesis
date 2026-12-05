# DEVELOPMENT_GUIDE — guía de desarrollo

Cómo preparar el entorno, compilar, probar y trabajar con seguridad en el laboratorio. Todas las órdenes de esta guía se ejecutaron el 2026-12-04 en Windows 11 con PowerShell 7 y Git Bash; el resultado que se indica es el obtenido ese día. Las normas generales del repositorio están en `../CONTRIBUTING.md` y no se repiten aquí.

## 1. Requisitos

| Herramienta | Para qué | Versión comprobada | Notas |
|---|---|---|---|
| Rust estable con `clippy` y `rustfmt` | Servicios del anfitrión (`services/`) | rustc y cargo 1.99.0, clippy 0.1.99, rustfmt 1.10.0 | `services/rust-toolchain.toml` fija `channel = "stable"` y esos dos componentes; rustup los instala solo. La versión mínima declarada es 1.80 (`rust-version` en `services/Cargo.toml`) |
| .NET SDK 10 | Cliente C# de la API y backend de G-Helper (`clients/ghelper-backend/`) | 10.0.401 | Destino `net10.0`, avisos como errores |
| Python 3 | Solo herramientas (`tools/`) | 3.12.10 | Ejecutar siempre con `python -I`. La CI usa 3.12 |
| PowerShell 7 | Script de inventario de Windows y ejemplos de esta guía | 7.6.9 | |
| Bash | Script de inventario de Linux y su prueba | Git Bash en Windows o bash en Linux | `shellcheck` lo usa la CI |

No hay más dependencias: el espacio de trabajo de Rust solo usa `serde` y `serde_json`, y la biblioteca C# no usa paquetes NuGet (las pruebas usan xUnit).

## 2. Estructura del repositorio

| Ruta | Contenido |
|---|---|
| `services/` | Espacio de trabajo de Rust: `genesis-common` (tramas y tipos), `genesis-hwmgr` (servicio de hardware y servidor de laboratorio), `genesis-core` (admisión, topología, arrendamiento de la RTX, diario), `genesis-broker` |
| `clients/ghelper-backend/` | `Genesis.HardwareClient` (cliente de `genesis.hw/v1`, transportes TCP de laboratorio y vsock, traductor DSTS/DEVS) y sus pruebas |
| `api/hardware/genesis.hw.v1.schema.json` | Esquema de la API de hardware |
| `configs/hardware/` | Perfiles de hardware por modelo (`ga403wp.json`) |
| `tools/` | `hwmgr-client/hwclient.py`, `diagnostics/windows/`, `diagnostics/linux/`, `ci/check_status_tables.py` |
| `hardware/` | Inventarios medidos del equipo |
| `benchmarks/results/` | Resultados de medición (`BENCHMARKS.md`) |
| `docs/` | Documentación y ADR |
| `research/` | Encargo, investigaciones previas y revisiones consolidadas |

## 3. Compilar y probar

### 3.1 Rust

Desde `services/`:

```sh
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check
```

Resultado el 2026-12-04 (con `--locked`):

- `cargo test --workspace`: 83 pruebas, todas pasan (`genesis-broker` 12, `genesis-common` 6, `genesis-core` 20, `genesis-hwmgr` 45); sin doctests.
- `cargo clippy …`: sin avisos, código de salida 0.
- `cargo fmt --all --check`: sin diferencias, código de salida 0.

Consejo: para no llenar el repositorio de artefactos durante pruebas puntuales, se puede compilar fuera con `CARGO_TARGET_DIR=<carpeta>`. Las pruebas de C# buscan el servidor en `services/target/release/`, así que para ellas hay que compilarlo en su sitio (§3.2).

### 3.2 C#

Las pruebas de integración arrancan el servidor de laboratorio, así que primero hay que compilarlo en modo release:

```sh
cd services && cargo build --release -p genesis-hwmgr && cd ..
dotnet test clients/ghelper-backend
```

Si la salida de compilación se lleva fuera del repositorio (`--artifacts-path <carpeta>`), hay que indicar la raíz con la variable `GENESIS_REPO_ROOT`, porque las pruebas la buscan subiendo desde su propia carpeta.

Resultado el 2026-12-04, tras escribirse el README del cliente: 117 pruebas, todas pasan (107 unitarias y 10 de integración contra el servidor de laboratorio).

### 3.3 Herramientas

```sh
python -I tools/ci/check_status_tables.py .
python -I -m unittest discover -s tools/benchmarks/tests -t tools/benchmarks
bash tools/diagnostics/linux/tests/run-fake-sysfs.sh
bash tools/benchmarks/linux/tests/run-fake-tree.sh
```

Resultado el 2026-12-04:

- `check_status_tables.py`: «ok: el estado de los requisitos solo está en PROJECT_STATUS.md», código 0.
- `unittest`: 42 pruebas de `frametime.py` y `os_compare.py`, todas pasan.
- `run-fake-sysfs.sh` y `run-fake-tree.sh` (en Git Bash): «RESULTADO: todas las comprobaciones pasan», código 0. Crean su árbol falso en una carpeta temporal y no leen el sistema real.

La CI (`.github/workflows/ci.yml`) pasa además `shellcheck` a los dos scripts de Linux. En este equipo no está instalado, así que no se ha ejecutado.

## 4. Servidor de laboratorio de `genesis-hwmgr`

El binario `genesis-hwmgr` es el servidor de laboratorio: TCP **solo en bucle local**, tramas de 4 bytes de longitud (u32 big-endian) más JSON, como máximo 64 KiB. En producción el transporte será un socket Unix con `SO_PEERCRED` (contrato C2, `HARDWARE_API.md`).

```
genesis-hwmgr --profile <perfil.json> [--listen 127.0.0.1:47800] [--principal personal]
              [--state <fichero>] [--backend sim|sysfs] [--sysfs-root /sys] [--allow-hardware-writes]
```

- `--principal` fija el dominio que se atribuye a todas las conexiones: `management`, `personal`, `gaming`, `work`, `ai`, `disposable` o `vault`. La política de `policy.rs` decide qué puede pedir cada uno.
- `--state` guarda los ajustes de forma atómica en ese fichero y los recupera al arrancar.
- `--backend sim` (por defecto) no toca el hardware. `--backend sysfs` escribe en atributos del kernel y **exige** `--allow-hardware-writes`; solo se usa en una sesión autorizada en el G14 (§8).
- El registro de auditoría sale por la salida de error, un objeto JSON por línea.
- Cada conexión TCP cuenta como un arranque distinto del invitado (`boot_id` nuevo), así que la idempotencia no se comparte entre conexiones.

Arranque, desde la raíz del repositorio:

```sh
cd services
cargo run -p genesis-hwmgr -- --profile ../configs/hardware/ga403wp.json --state <carpeta-temporal>/estado-lab.json
```

El fichero de estado va fuera del repositorio: es un dato de la sesión, no del proyecto.

Salida comprobada:

```
genesis-hwmgr: escuchando en 127.0.0.1:47800 como dominio personal (solo laboratorio)
```

Comprobado también que se rechazan, con código 2: `--backend sysfs` sin `--allow-hardware-writes`, `--listen 0.0.0.0:…`, un perfil con un campo desconocido y un perfil con un rango no válido.

### 4.1 Hablarle con el cliente

`tools/hwmgr-client/hwclient.py OP [JSON]`; `--addr` cambia el destino. Devuelve 0 si la respuesta es `ok` o `pending` y 1 si es un error.

```sh
python -I tools/hwmgr-client/hwclient.py GetCapabilities
python -I tools/hwmgr-client/hwclient.py SetPowerProfile '{"profile": "turbo"}'
python -I tools/hwmgr-client/hwclient.py SetChargeLimit '{"percent": 80}'
python -I tools/hwmgr-client/hwclient.py RequestGpuTransition '{"target": "eco"}'
python -I tools/hwmgr-client/hwclient.py GetGpuState
```

En PowerShell 7 el JSON entre comillas simples funciona igual. Resultados comprobados:

| Petición | Respuesta |
|---|---|
| `GetCapabilities`, `SetPowerProfile turbo`, `SetChargeLimit 80` | `ok` |
| `SetChargeLimit 70` | `error` `out_of_range`: «este modelo solo admite [60, 80, 100] %», campo `percent` |
| `RequestGpuTransition eco` | `ok`, `state: done`, `transition_id: gpu-1` |
| `GetGpuState` | `ok`: `mode: eco`, `mux: hybrid`, `dgpu_powered: false` |
| `SetFanCurve` con un 0 % a 50 °C | `error` `out_of_range`: «a 50 °C el mínimo seguro para este ventilador es 1 %», campo `points[2].duty_pct` |
| Operación inexistente (`Shell`) | `error` `unknown_op` |
| Con `--principal gaming`: `SetChargeLimit 60` | `error` `unauthorized`: «el dominio gaming no puede invocar SetChargeLimit» |
| Con `--principal gaming`: `SetPowerProfile silent` | `ok` |

**El backend simulado devuelve valores fijos inventados** (por ejemplo, la batería: energía de diseño 73 000 mWh y 9500 mW de consumo). Sirven para probar el protocolo; no son mediciones y no se citan como datos del G14 en ningún documento.

Las 21 operaciones, sus parámetros y errores están en `HARDWARE_API.md` y en `api/hardware/genesis.hw.v1.schema.json`.

## 5. Añadir un perfil de hardware

Un modelo nuevo se añade con un fichero JSON en `configs/hardware/`, sin cambiar código, siempre que use los mismos tipos de ventilador y de límite (OPS-5).

1. **Inventario primero.** Ejecutar el inventario de Windows y el de Linux (§7 y `tools/diagnostics/linux/genesis-inventory.sh -p <perfil>`), que marca qué rutas del perfil existen en el equipo.
2. **Copiar** `ga403wp.json` como `<modelo>.json` y rellenar con fuentes: `model`, `display_name`, `bios_tested` (versiones de BIOS probadas) y `provenance` (de dónde sale cada valor).
3. **Los cinco perfiles** son obligatorios: `silent`, `balanced`, `turbo`, `custom1`, `custom2`.
4. **Ventiladores y curva.** `fans` solo admite `cpu`, `gpu` y `mid`. `fan_curve` define el número de puntos, el rango de temperatura y la cota mínima por ventilador (`floor`), que debe ser monótona y no superar el 100 %.
5. **Límites.** `power_limits` (con cargador) y `power_limits_battery` usan `spl_w`, `sppt_w`, `fppt_w`, `nv_dynamic_boost_w` y `nv_temp_target_c`, cada uno con mínimo ≤ máximo. En ejecución se intersectan con el mínimo y el máximo que publique el firmware. `ppt_requires_fan_curve` indica si el firmware ignora los límites sin curva activa.
6. **Resto.** `charge_limit` (`min`, `max` ≤ 100) y `charge_limit_allowed` dentro del rango; `keyboard_backlight_levels`; `refresh_rates_hz`; `supports_overdrive`; `gpu` (`has_dgpu`, `has_mux`, `ultimate_requires_reboot`); `thermal_watchdog` (`cpu_c`, `gpu_c`, `hold_s`); `sysfs` con las rutas del modelo.
7. **Validar** arrancando el servidor con el perfil nuevo y el backend simulado: un campo desconocido o un rango incoherente hacen que se niegue a arrancar con «perfil no válido» y el motivo (`deny_unknown_fields` y `HardwareProfile::check()`).
8. **No escribir en el hardware** con el perfil nuevo hasta pasar HW-1 y HW-2 en ese equipo.

Un ventilador o un tipo de límite nuevo **sí exige cambiar código**: `FanId` y `LimitKind` son enumeraciones cerradas en `services/genesis-hwmgr/src/profile.rs`, a propósito.

## 6. Normas de código, commits y ADR

- **Normas** (encargo §26, ADR-0003, `../CONTRIBUTING.md`): Rust estable para los servicios del anfitrión, C# para Windows, Python solo para herramientas. `cargo fmt` y `clippy -D warnings` sin avisos. Una prueba por cada regla de seguridad. Sin `unsafe` en los servicios salvo justificación en un ADR. Esquemas cerrados, tamaños acotados, identidad desde el transporte y denegación por defecto; ninguna operación genérica ni de shell. `overflow-checks = true` también en release. Código y documentación en español de España.
- **Licencias:** el código propio es GPL-3.0 (ADR-0010, decidido el 2026-12-05). No se copia código de terceros con licencia incompatible ni sin anotar su origen.
- **Commits:** la convención está en `../CONTRIBUTING.md` (español, imperativo, con el porqué, un cambio lógico por commit, CI en verde). El repositorio todavía no está bajo git; se inicializa en el paquete S0.
- **ADR:** un cambio de decisión empieza por un ADR nuevo a partir de `adr/TEMPLATE.md`, numerado de forma correlativa (`NNNN-titulo.md`). Los ADR aceptados no se reescriben: se sustituyen o se matizan con otro, y del antiguo solo cambia la línea de estado.
- **Estado:** el estado de los requisitos se escribe solo en `PROJECT_STATUS.md` (ADR-0001). `tools/ci/check_status_tables.py` falla si aparece en otra tabla.
- **Evidencia:** toda afirmación técnica lleva [MED], [DOC], [COM], [INF] o [PREV].

## 7. Inventario de Windows

```powershell
pwsh -NoProfile -File tools/diagnostics/windows/Get-GenesisInventory.ps1 -OutDir <carpeta>
```

Solo lectura y sin privilegios. Escribe `inventory.json` e `inventory.md` en la carpeta indicada; comprobado el 2026-12-04. Lo que necesita elevación (TPM, `nvidia-smi`, capacidad de diseño de la batería) aparece como no legible.

## 8. Seguridad en el laboratorio

Resumen de `TEST_PLAN.md` §9 y `../CONTRIBUTING.md`. Son obligatorias.

1. **El disco interno no se toca nunca.** El G14 lleva un Fanxiang S660 de 2 TB con Windows [MED]. Ubuntu, las VM y los datos de laboratorio van en un SSD externo.
2. **Identificar el disco antes de escribir**, en cada sesión:
   ```sh
   lsblk -o NAME,MODEL,SERIAL,SIZE,TRAN
   ls -l /dev/disk/by-id/
   ```
   Modelo, número de serie, tamaño y transporte (`usb`, no `nvme`) se confirman con el propietario. Las órdenes que escriben en disco usan la ruta de `/dev/disk/by-id/`, nunca `/dev/sdX` ni `/dev/nvmeXnY`.
3. **Nada de EC, BIOS, claves de Secure Boot ni MUX** sin autorización expresa de esa sesión.
4. **El backend `sysfs` de `genesis-hwmgr` solo en una sesión autorizada**, con el vigilante térmico activo y valores dentro de la cota del perfil. En cualquier otro caso, `--backend sim`.
5. **Ningún atajo que debilite el aislamiento** (ADR-0007): ni ACS override, ni interrupciones inseguras, ni ocultar el hipervisor, ni desactivar VBS en el invitado.
6. **Datos personales:** los inventarios y resultados no guardan números de serie, nombres de usuario ni rutas del perfil; revisar antes de añadir nada a `hardware/` o `benchmarks/`.
