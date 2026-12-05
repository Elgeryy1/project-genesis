# HARDWARE_API — especificación de `genesis.hw/v1`

API del **Hardware Management Service** (`genesis-hwmgr`). Con ella G-Helper y los servicios del anfitrión controlan el hardware ASUS sin acceso a ACPI, WMI, EC, sysfs ni comandos. Cubre GH-24 y GH-25 de `PRODUCT_REQUIREMENTS.md`.

| Artefacto | Ruta |
|---|---|
| Esquema JSON (2020-12) | `api/hardware/genesis.hw.v1.schema.json` |
| Implementación de referencia | `services/genesis-hwmgr/` (`protocol.rs`, `service.rs`, `validate.rs`, `policy.rs`, `limits.rs`, `gpu.rs`) |
| Perfil del modelo | `configs/hardware/ga403wp.json` |
| Cliente de laboratorio | `tools/hwmgr-client/hwclient.py` |

Una prueba (`protocol::tests::json_schema_matches_code`) falla si el esquema y el código divergen en operaciones o códigos de error.

## 1. Modelo de seguridad

- **Un Windows comprometido con privilegios de administrador es el atacante de referencia.** Puede enviar cualquier byte por el canal. La API debe impedirle tres cosas: provocar daños térmicos, desactivar protecciones del firmware y ejecutar operaciones arbitrarias en el anfitrión (encargo §8.3).
- No existe ninguna operación genérica: ni «escribe este atributo», ni «llama a este método WMI», ni «ejecuta este comando». Cada operación tiene parámetros tipados y cerrados.
- Las protecciones del firmware siguen activas por debajo. El servicio es una capa más, no la única.
- El servicio escribe solo en ficheros sysfs **que ya existen** y que están en una lista cerrada calculada al arrancar a partir del perfil del modelo (`backend/sysfs.rs`). Nunca crea ficheros, nunca sigue rutas que vengan de fuera y nunca escribe en el EC.
- `gpu_mux_mode` no se escribe desde la API. Ultimate es un perfil de arranque.

## 2. Transporte e identidad

| Capa | Producto | Laboratorio |
|---|---|---|
| Transporte invitado → anfitrión | virtio-vsock hasta `genesis-broker` (C1); el broker reenvía por socket Unix (C2) | TCP solo en 127.0.0.1 (`genesis-hwmgr --listen`) |
| Identidad | CID asignado por el anfitrión al crear la VM + token por arranque. El broker adjunta un `Principal {domain, instance, boot_id}` verificado | `--principal` fija el dominio y `--boot-id` el arranque (1 por defecto) de todas las conexiones. Así un reintento tras reconectar sigue siendo idempotente. **No hay autenticación:** cualquiera que llegue a 127.0.0.1 es ese dominio |
| Trama | Longitud u32 big-endian + JSON UTF-8, 1–65 536 bytes (`genesis-common`) | Igual |

**El mensaje nunca declara su propio dominio.** Un campo `domain` en el sobre se rechaza como `malformed` (`deny_unknown_fields`). Hay una prueba que lo comprueba.

Una trama mayor de 64 KiB se rechaza sin leer el contenido y se cierra la conexión.

## 3. Sobre y versionado

Petición:

```json
{"v": "genesis.hw/v1", "id": "a1b2c3", "op": "SetChargeLimit", "params": {"percent": 80}}
```

Respuesta:

```json
{"v": "genesis.hw/v1", "id": "a1b2c3", "status": "ok", "result": {"percent": 80}}
{"v": "genesis.hw/v1", "id": "a1b2c3", "status": "pending", "result": {"transition_id": "gpu-4", "state": "pending", ...}}
{"v": "genesis.hw/v1", "id": "a1b2c3", "status": "error", "error": {"code": "out_of_range", "message": "este modelo solo admite [60, 80, 100] %", "field": "percent"}}
```

- `v`: versión mayor. Una versión distinta se responde con `unsupported_version`, sin interpretar nada más.
- Los cambios compatibles se anuncian en `GetCapabilities.operations`: operaciones nuevas y campos de respuesta nuevos. Un campo de **petición** nuevo exige una versión nueva, porque las peticiones rechazan los campos desconocidos.
- `id`: 1–64 caracteres `[A-Za-z0-9_-]`. Lo elige el cliente y es la clave de idempotencia.
- `params`: ausente, `null` o `{}` en las operaciones sin parámetros. Cualquier otra cosa es `invalid_params`.

## 4. Orden de procesamiento

Cada paso produce su propio código de error:

1. JSON del sobre → `malformed`.
2. `v` → `unsupported_version`.
3. `id` → `invalid_id`.
4. `op` → `unknown_op`; `params` contra el tipo exacto → `invalid_params`.
5. Autorización por dominio → `unauthorized`.
6. Idempotencia, solo escrituras: repetición → la misma respuesta; mismo id con otros parámetros → `idempotency_conflict`.
7. Limitación de frecuencia → `rate_limited` con `retry_after_ms`.
8. Validación contra el perfil del modelo → `out_of_range`, `unsupported_on_model`, `invalid_params` o `precondition_failed`.
9. Ejecución en el backend → `backend_failure`, `not_available` o `busy`.
10. Auditoría de escrituras y denegaciones.

## 5. Operaciones

Clase: **R** lectura, **W** escritura, **G** transición de GPU. Permisos: **M** Management (servicios del anfitrión), **P** Personal, **Ga** Gaming, **Wk** Work. AI, Disposable y Vault no tienen ningún permiso.

| Operación | Clase | Parámetros | Resultado | Permitida a |
|---|---|---|---|---|
| `GetCapabilities` | R | — | Modelo, operaciones permitidas **a quien pregunta**, perfiles, ventiladores, política de curvas, rangos de potencia con cargador y con batería, `ppt_requires_fan_curve`, límite de carga (rango y valores), niveles de teclado, frecuencias, overdrive, capacidades de GPU | M, P, Ga, Wk |
| `GetPowerProfile` | R | — | `profile`, `firmware_mode`, `thermal_watchdog_tripped` | M, P, Ga |
| `SetPowerProfile` | W | `profile` | `profile` | M, P, Ga |
| `GetGpuState` | R | — | `mode`, `dgpu_powered` (medido), `mux`, `leased_to`, `pending_transition`, `ultimate_requested` | M, P, Ga |
| `RequestGpuTransition` | G | `target`: eco, standard, optimized, ultimate | Transición: `transition_id`, `state` (pending, done, failed, awaiting_reboot) | M, P |
| `GetTransition` | R | `transition_id` | Transición | M, P, Ga |
| `GetBatteryStatus` | R | — | `percent`, `state`, `ac_online`, `energy_full_mwh`, `energy_design_mwh`, `power_now_mw`, `cycle_count`, `charge_limit` | M, P, Ga, Wk |
| `SetChargeLimit` | W | `percent` | `percent` | M, P |
| `GetFanTelemetry` | R | — | `fans[] {fan, rpm}` | M, P, Ga |
| `GetFanCurves` | R | `profile` | Curva de cada ventilador o `"factory"` | M, P |
| `SetFanCurve` | W | `profile`, `fan`, `points[] {temp_c, duty_pct}` | `profile`, `fan` | M, P |
| `ResetFanCurves` | W | `profile` | `apu_limits_ignored_by_firmware` | M, P |
| `GetTemperatures` | R | — | `cpu_c`, `gpu_c` | M, P, Ga |
| `GetPowerConsumption` | R | — | `battery_discharge_w`, `apu_w` | M, P, Ga |
| `GetPowerLimits` | R | `profile` | `configured`, `effective` (con el recorte de batería aplicado) | M, P |
| `SetPowerLimits` | W | `profile` y uno o más de `spl_w`, `sppt_w`, `fppt_w`, `nv_dynamic_boost_w`, `nv_temp_target_c` | `effective` | M, P |
| `GetDisplayMode` | R | — | `refresh_hz`, `overdrive`, `applied_by: "compositor"` | M, P |
| `SetDisplayMode` | W | `refresh_hz`, `overdrive?` | Igual | M, P |
| `SetKeyboardBacklight` | W | `level` | `level` | M, P |
| `GetAutoPolicy` | R | — | `policy` o `null` | M, P |
| `SetAutoPolicy` | W | `on_battery {profile, gpu}`, `on_ac {profile, gpu}` | `policy` | M, P |

Notas:
- Gaming puede elegir perfil mientras juega, pero no tocar curvas, límites, carga ni GPU. Work solo ve la batería, para avisar antes de una compilación larga.
- `SetDisplayMode` no toca el hardware: el panel es del compositor del anfitrión (ADR-0008), que lee este ajuste.
- La política automática solo admite `eco` o `standard`. Conectar el cargador no puede provocar un reinicio (Ultimate) ni un modo automático anidado (Optimized).

## 6. Límites de parámetros

Los rangos dependen del modelo y salen del perfil. Para el GA403WP (`configs/hardware/ga403wp.json`):

| Parámetro | Regla | Origen |
|---|---|---|
| Curva de ventilador | Exactamente 8 puntos; 20–110 °C (`fan_curve.temp_min_c`/`temp_max_c` del perfil); temperaturas estrictamente crecientes; ciclo no decreciente; **ciclo ≥ cota inferior** interpolada hacia arriba; último punto ≥ 100 °C | Cota = curvas Silent que el propietario usa en G-Helper [MED-config] |
| `spl_w` | 15–80 W; con batería se recorta a 35 | [DOC] + [INF] |
| `sppt_w` | 25–80 W; con batería, 35 | [DOC] + [INF] |
| `fppt_w` | 35–80 W; con batería, 65 | [DOC] + [INF] |
| Orden | SPL ≤ sPPT ≤ fPPT **después** de fusionar con lo ya configurado | [INF] |
| `nv_dynamic_boost_w` | 5–15 W (G-Helper permite 25 por un fallo de lista de modelos) | [DOC] especificación ASUS |
| `nv_temp_target_c` | 75–87 °C | [DOC] |
| Límites del APU | Exigen una curva personalizada en ese perfil (`requires_fan_curve` de asus-armoury); si no, `precondition_failed` | [DOC] código de asus-armoury |
| `percent` de carga | Solo 60, 80 o 100 | [DOC] G-Helper `IsChargeLimit6080` |
| `level` de teclado | 0–3 | [DOC] |
| `refresh_hz` | 60 o 120 | [MED] inventario |

Todos los rangos del perfil están marcados [PREV] hasta verificarlos en el kernel del laboratorio (HW-1, HW-2). En Linux se intersectarán además con los `min_value`/`max_value` que publique el firmware.

**Vigilante térmico.** CPU ≥ 98 °C o GPU ≥ 88 °C durante 10 s seguidos:
- se vuelve a las curvas y límites de fábrica del modo actual (los que el BIOS considera seguros);
- se audita el disparo;
- **ninguna operación de la API lo desarma**: cambiar de perfil o de curva se guarda, pero mientras esté disparado se aplica lo de fábrica;
- se rearma solo cuando todas las temperaturas leídas llevan 10 s por debajo del umbral menos 10 °C. Sin lecturas no se rearma.

Limitación: con el backend sysfs la temperatura de la GPU no está disponible (`gpu_c: null`), porque la RTX está apagada o pertenece a una VM. La mitad de GPU del vigilante solo actúa si una lectura la aporta; hasta entonces protege el firmware de la propia GPU. Si la batería no se puede leer, el servicio supone que no hay cargador y aplica los límites recortados.

## 7. Errores

| Código | Significado | ¿Reintentar con el mismo id? |
|---|---|---|
| `unsupported_version` | `v` distinta de `genesis.hw/v1` | No |
| `malformed` | El sobre no es JSON válido o tiene campos de más | No |
| `invalid_id` | Identificador fuera del formato | No |
| `unknown_op` | Operación inexistente | No |
| `unauthorized` | El dominio no puede invocarla | No |
| `invalid_params` | Tipos, campos o coherencia (orden de límites, curva no monótona) | No |
| `out_of_range` | Fuera de la envolvente del modelo | No |
| `unsupported_on_model` | El modelo o el kernel no lo tienen | No |
| `rate_limited` | Demasiadas peticiones; `retry_after_ms` dice cuánto esperar | Sí, tras esperar |
| `busy` | Hay otra transición en curso, o la RTX está arrendada | Sí |
| `not_available` | Existe pero no ahora (MUX en dGPU, GPU apagada) | Sí |
| `idempotency_conflict` | Mismo id con otros parámetros | No: es un error del cliente |
| `precondition_failed` | Falta una condición del modelo (curva antes de límites) | No, hasta cumplirla |
| `backend_failure` | El hardware o el kernel devolvieron un error | Sí |
| `internal` | Fallo del servicio | Sí |

`message` es texto en español para el usuario; no se debe analizar. `field` señala el parámetro culpable con notación de ruta (`points[3].duty_pct`).

## 8. Idempotencia

- Se aplica a las clases W y G. Clave: `(dominio, instancia, boot_id, id)`. Otro arranque de la misma VM no ve las respuestas del anterior.
- Huella de la petición: FNV-1a de 64 bits sobre `op` + JSON canónico (claves ordenadas). Reordenar claves no cambia la huella.
- La respuesta se guarda 10 minutos, hasta 1024 entradas, en orden de llegada.
- **No se guardan los errores transitorios** (`busy`, `backend_failure`, `not_available`, `internal`): reintentar con el mismo id puede funcionar después.
- Las lecturas no se guardan: siempre dan el estado actual.

## 9. Protección contra abuso

| Clase | Ráfaga | Ritmo sostenido | Cubo |
|---|---|---|---|
| R | 40 | 20/s | Por (dominio, instancia, clase) |
| W | 10 | 1/s | Ídem |
| G | 2 | 1 cada 15 s | Ídem |

Además:
- tramas ≤ 64 KiB;
- curvas ≤ 16 puntos en el esquema, y exactamente los del modelo en la validación;
- una sola transición de GPU a la vez;
- la histéresis de Optimized (5 s de alimentación estable) evita oscilaciones aunque alguien conecte y desconecte el cargador.

## 10. Registro

Toda escritura (W y G), toda denegación (`unauthorized`, `rate_limited`, `malformed`, `unknown_op`) y todo evento del servicio queda en un registro JSON por línea. Eventos del servicio: arranque, cambio de alimentación, política automática, vigilante térmico y avance de la GPU.

```json
{"at_ms":1488,"domain":"personal","instance":"lab","boot_id":3,"request_id":"3a3e49df366d45d3","op":"SetChargeLimit","outcome":"ok","params_digest":"aa09cd1e00b2ef33","detail":null}
```

- Se guarda la huella de los parámetros, no los parámetros. No hay secretos que proteger, pero así el registro no crece con datos.
- Producto: diario de systemd con sellado (Forward Secure Sealing) y copia al NAS. Laboratorio: stderr.
- Un fallo al escribir la auditoría se avisa por stderr y no detiene el servicio. Es un riesgo aceptado y registrado en `RISKS.md`.

## 11. Estados transitorios

`RequestGpuTransition` devuelve `pending` cuando el resultado no es inmediato. El cliente consulta `GetTransition`.

| Destino | Comportamiento |
|---|---|
| `eco` | Si la RTX está arrendada a una VM: `busy`. Si el MUX está en dGPU: `not_available`. Si no: `dgpu_disable=1` y `done` |
| `standard` | `dgpu_disable=0`; `pending` hasta que el dispositivo aparece; `failed` a los 10 s si no aparece |
| `optimized` | `done` al momento. Después, cada segundo: con cargador estable 5 s, encendida; con batería estable 5 s y sin arrendamiento, apagada |
| `ultimate` | `awaiting_reboot`. No se escribe nada: el usuario elige el arranque Consola (ADR-0012) |

## 12. Persistencia y recuperación

- Ajustes persistentes: perfil activo, curvas y límites por perfil, límite de carga, teclado, pantalla, modo de GPU y política automática. Se guardan de forma atómica (temporal y renombrado) tras cada cambio.
- **Al cargarlos se vuelven a validar contra el perfil.** Un fichero manipulado con un límite fuera de rango no carga: el servicio arranca con los de fábrica y lo avisa.
- Al arrancar el servicio se aplican en orden: modo de firmware → curvas → límites. En ASUS, cambiar el modo devuelve los límites a fábrica, así que los límites van al final.
- Si el backend falla a mitad de un cambio, se restauran los ajustes anteriores y se reaplican (mejor esfuerzo). El cliente recibe `backend_failure`.
- El modo de GPU guardado **no** se fuerza al arrancar: lo concilia `genesisd` cuando sabe qué VM tiene la RTX (`genesis-core::journal`).

## 13. Pendiente (v1.1, diseñado, sin implementar)

| Función | Diseño | Requisito |
|---|---|---|
| Eventos | `Subscribe {topics: [...]}` mantiene la conexión abierta y el servicio envía tramas `{"v":..,"event":..}`. Temas: `power_source`, `thermal_watchdog`, `gpu_transition`, `hotkey` | GH-21 (teclas Fn), y actualizar la interfaz sin sondeo |
| Teclas Fn | El anfitrión lee el dispositivo de entrada de asus-nb-wmi (HW-4) y publica `hotkey {key: "rog" \| "m4" \| "fan" \| ...}` al dominio con el foco | GH-21 |
| Potencia de GPU en uso | `GetPowerConsumption.gpu_w`, que lo aporta el invitado que tiene la RTX por el broker, marcado como «declarado por el invitado» | GH-13 |
| Retroiluminación por efectos | Depende de una entrada para el GA403WP en asusctl | GH-19 |
