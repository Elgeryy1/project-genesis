# tools/ — herramientas de diagnóstico y medida

Herramientas pequeñas para tomar datos del G14 (GA403WP) y alimentar los experimentos de [`docs/TEST_PLAN.md`](../docs/TEST_PLAN.md).

**Todas son de solo lectura para el sistema.** No cambian configuraciones, no instalan nada, no cargan módulos y no escriben en sysfs, en el registro ni en el firmware. Solo escriben sus propios ficheros de salida en la carpeta indicada. La excepción es `hwmgr-client`, que tampoco cambia nada por sí mismo pero envía peticiones a un servidor (ver más abajo).

| Herramienta | Entorno | Qué hace | Experimentos |
|---|---|---|---|
| [`diagnostics/windows/Get-GenesisInventory.ps1`](diagnostics/windows/Get-GenesisInventory.ps1) | WIN | Inventario de Windows en JSON y Markdown | Base de BASE-1…5 y de la matriz de compatibilidad |
| [`diagnostics/linux/genesis-inventory.sh`](diagnostics/linux/genesis-inventory.sh) | USB | Inventario de Linux en JSON y Markdown: IOMMU, GPU, ASUS, batería… | HW-1, GPU-0 (P1), SEC-1, base de GPU-3 y PWR-1 |
| [`benchmarks/frametime.py`](benchmarks/frametime.py) | Cualquiera | Métricas de frametime a partir de CSV de PresentMon | BASE-2, GPU-7 (puerta G2), E5 |
| [`benchmarks/windows/Measure-GenesisBattery.ps1`](benchmarks/windows/Measure-GenesisBattery.ps1) | WIN | Registro del consumo real de la batería por WMI | BASE-1 (puerta G4) |
| [`hwmgr-client/hwclient.py`](hwmgr-client/hwclient.py) | LAB | Cliente de prueba del protocolo `genesis.hw/v1` | Pruebas de extremo a extremo del servidor de laboratorio (TEST_PLAN §6) |

Los resultados que cuentan como medidas se guardan en `benchmarks/results/<fecha>-<id>/` junto con la fecha, la versión de BIOS, el kernel y los controladores (TEST_PLAN, reglas).

---

## diagnostics/windows/Get-GenesisInventory.ps1

Inventario de Windows nativo: sistema, CPU y topología, memoria, GPU y monitores, VBS y Secure Boot, TPM, BitLocker (solo el estado), características opcionales, WSL, almacenamiento, red, energía y batería, servicios ASUS, G-Helper, nvidia-smi y juegos instalados.

```powershell
pwsh -NoProfile -File tools\diagnostics\windows\Get-GenesisInventory.ps1 -OutDir hardware\g14-ga403wp\inventory\<fecha>
```

- Salida: `inventory.json` e `inventory.md`.
- Sin administrador funciona; algunas secciones dan menos datos (el TPM, por ejemplo, se lee solo por PnP).
- Privacidad: no recoge números de serie, MAC, claves de producto ni de recuperación, nombre del equipo ni de usuario.

## diagnostics/linux/genesis-inventory.sh

Inventario del G14 con Ubuntu 26.04 arrancado desde el SSD externo. Une la auditoría del prototipo A (`g14_audit_linux.sh`) con el cuidado de privacidad del prototipo B (`inventory-linux.sh`). Usa la misma estructura de salida que el inventario de Windows: `meta`, una clave por sección y `notes`, y una sección con `unavailable` y `reason` si falla.

```bash
bash tools/diagnostics/linux/genesis-inventory.sh                 # ./genesis-inventory-<fecha>/
sudo bash tools/diagnostics/linux/genesis-inventory.sh -o /ruta/salida
bash tools/diagnostics/linux/genesis-inventory.sh --help
```

Secciones: sistema (DMI sin serie), kernel y su configuración, línea de comandos (UUID ocultos con hash), Secure Boot, IOMMU (estricto o no, grupos con sus dispositivos y veredicto de P1), GPU (driver, BDF de la RTX y de su audio, `power_state`, `runtime_status`), `asus-nb-wmi` con valores legibles, `asus-armoury` (current, min, max, possible values), `platform_profile`, hwmon, curvas de `asus_custom_fan_curve`, batería, LED del teclado, dispositivos de entrada ASUS y USB 0b05, RAPL, `mem_sleep`, módulos ASUS y vfio, las claves `sysfs` de [`configs/hardware/ga403wp.json`](../configs/hardware/ga403wp.json) una por una (presente o ausente), disco de arranque y `lspci -nnk`.

Cómo evita alterar lo que mide:

- Lee el estado de energía de la GPU antes de nada. `lspci` va al final, porque lee el espacio de configuración PCI y podría despertar la dGPU.
- De hwmon solo lee valores de `asus`, `asus_custom_fan_curve`, `k10temp`, `acpitz` y `amdgpu`; de los demás lista los ficheros.
- No lee el estado de los conectores DRM, que fuerza un sondeo.
- No hace las lecturas DSTS de debugfs que sugiere `ghelper-asus-linux.md` §8, porque exigen escribir `dev_id` antes.

Sin root funciona. Con root se leen algunos ficheros más, como `energy_uj` de RAPL. Las teclas Fn (HW-4) se prueban aparte con `evtest`.

**Prueba** sobre un árbol sysfs falso. No toca el sistema real y funciona en Linux y en Git Bash:

```bash
bash tools/diagnostics/linux/tests/run-fake-sysfs.sh
```

El script acepta `GENESIS_SYSFS_ROOT` y `GENESIS_PROC_ROOT` (por defecto `/sys` y `/proc`), y también `GENESIS_ETC_ROOT` y `GENESIS_BOOT_ROOT`. Si se cambia la raíz de sysfs o de procfs entra en modo prueba y no ejecuta `lspci` ni `mokutil`. La prueba comprueba los valores detectados, que no aparezcan números de serie, UUID, MAC ni rutas de usuario, y que el árbol no cambie ni un byte.

## benchmarks/frametime.py

Lee CSV de PresentMon 1.x (`MsBetweenPresents`) y 2.x (`MsBetweenPresents` o `FrameTime`) y detecta la columna sola; si hay las dos, usa `MsBetweenPresents` para comparar 1.x con 2.x y nativo con VM. Calcula:

- FPS medios = frames / tiempo total.
- Percentiles de frametime p50, p95, p99 y p99,9 por rango más cercano.
- 1 % low y 0,1 % low con dos definiciones:
  - **(a) percentil:** 1000 / p99 y 1000 / p99,9;
  - **(b) media:** FPS medios del 1 % o del 0,1 % de frames más lentos (frames / su tiempo, es decir, 1000 / su frametime medio).
- Tirones: frames con frametime > 2 × la mediana (ajustable con `--factor-tiron`).

Corrige el prototipo B (`research/inputs/B-g14-virtualizacion/lab/frames.cjs`), que solo daba la definición (b) del 1 % low y no daba el 0,1 %. Las dos definiciones pueden diferir mucho, así que en G2 hay que comparar siempre la misma.

```bash
python tools/benchmarks/frametime.py captura.csv
python tools/benchmarks/frametime.py --proceso juego.exe --recorte 5 --formato json run1.csv run2.csv run3.csv
```

- `--proceso`: nombre (con o sin `.exe`) o PID. Es obligatorio si la captura tiene varios procesos, porque PresentMon también registra `dwm.exe` y otros.
- `--recorte N`: descarta los primeros N segundos. El tiempo se reconstruye sumando los frametimes.
- `--formato tabla|json`. La tabla usa coma decimal; el JSON, punto.
- Python ≥ 3.10, sin dependencias.

**Pruebas** con CSV sintéticos de resultado conocido:

```bash
python -I -m unittest discover -s tools/benchmarks/tests -v     # desde la raíz
cd tools/benchmarks && python -I -m unittest                    # o desde tools/benchmarks
```

## benchmarks/windows/Measure-GenesisBattery.ps1

Registro del consumo real en Windows nativo para BASE-1. Cada N segundos (por defecto 5) lee de WMI `root\wmi`: `BatteryStatus` (`DischargeRate` en mW, `RemainingCapacity`, `Voltage`, `PowerOnline`), `BatteryFullChargedCapacity` y `BatteryStaticData.DesignedCapacity`.

```powershell
pwsh -NoProfile -File tools\benchmarks\windows\Measure-GenesisBattery.ps1 -Scenario reposo-eco-60hz -DurationSeconds 1800 -OutDir benchmarks\results\<fecha>-BASE-1
pwsh -NoProfile -File tools\benchmarks\windows\Measure-GenesisBattery.ps1 -Scenario video-standard-120hz -IncludePowerPlan -IncludeRefreshRate   # hasta Ctrl+C
```

- Salida: `battery-<escenario>-<fecha>.csv` (una fila por muestra) y `battery-<escenario>-<fecha>.summary.json` con los W medios, la mediana, el mínimo y el máximo, los minutos, los Wh consumidos (integración por trapecios), los Wh según `RemainingCapacity` como contraste y las horas estimadas con la capacidad completa medida.
- `-IncludePowerPlan` añade el plan activo (`powercfg /getactivescheme`, solo consulta) y el modo de energía de Windows para batería. `-IncludeRefreshRate` añade la frecuencia de refresco. Si la etiqueta del escenario dice `60hz` y se mide otra frecuencia, lo avisa.
- **Con el cargador conectado la medida no vale:** el script avisa al empezar y cada vez que cambia, descarta esas muestras y marca el resumen con `"valida": false`.
- `BatteryStaticData` (capacidad de diseño) puede fallar sin administrador. Entonces queda en `null` con un aviso; las horas estimadas usan la capacidad completa medida, que sí se lee.
- Para BASE-1: batería al 100 %, límite de carga al 100 % solo para la prueba, cargador desconectado, mismo brillo y 3 repeticiones por combinación. El script no cambia nada de eso; lo prepara la persona que mide.

## hwmgr-client/hwclient.py

Cliente mínimo del protocolo `genesis.hw/v1` para el servidor de laboratorio de `genesis-hwmgr`: tramas TCP de bucle local con longitud u32 big-endian y JSON.

```bash
python tools/hwmgr-client/hwclient.py GetCapabilities
python tools/hwmgr-client/hwclient.py --addr 127.0.0.1:47800 SetChargeLimit '{"percent": 80}'
```

El cliente no toca el hardware ni la configuración: solo envía la operación que se le pide. Las de consulta (`GetCapabilities`…) solo leen. Las `Set*` piden un cambio al servidor: con el backend por defecto del servidor de laboratorio (`--backend sim`) no cambian nada real. El servidor solo escribe en el hardware si se arranca con `--backend sysfs --allow-hardware-writes`; esas escrituras se rigen por TEST_PLAN §9 (autorización de la sesión y vigilante térmico).
