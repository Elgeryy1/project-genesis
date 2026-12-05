# PERFORMANCE — metodología de rendimiento

Cómo se mide el rendimiento de Genesis frente a Windows nativo (encargo §17 y §18). Aquí no hay resultados: las mediciones van en `BENCHMARKS.md` y el estado de cada requisito en `PROJECT_STATUS.md`. Los experimentos y las puertas están definidos en `TEST_PLAN.md`; este documento explica cómo se calculan y se comparan sus métricas.

Etiquetas: **[MED]** medido en el equipo; **[DOC]** documentación oficial o código; **[COM]** comunidad; **[INF]** inferencia; **[PREV]** afirmado por las investigaciones previas sin verificar.

## 1. Principios

1. **Primero la línea base nativa** (§17: «Antes de afirmar que el sistema es rápido, mide Windows nativo»). Ningún número de Genesis vale sin su BASE correspondiente medida en el mismo equipo, con la misma BIOS y el mismo controlador.
2. **La referencia es el Windows que hay hoy en el G14, no un Windows de serie.** El inventario del 2026-12-04 muestra Windows 11 Pro Insider Preview 26340, con módulos de AtlasOS, VBS con HVCI activo y G-Helper 0.291 [MED] (`../hardware/g14-ga403wp/inventory/2026-12-04-windows/inventory.md`). Cada resultado de BASE lleva esa configuración en sus metadatos. Si el propietario reinstala o cambia de rama, las BASE se repiten.
3. **Mismas condiciones en las dos ramas.** Título y versión, API, resolución interna, preajuste, límite de FPS, VRR, modo de G-Helper o perfil equivalente, cargador conectado, caché de shaders caliente, temperatura ambiente anotada.
4. **Cada número es una distribución, no una pasada.** Se guardan los datos en bruto y se calcula la métrica a partir de ellos con la herramienta del repositorio, no con el resumen de la aplicación de captura.
5. **Los umbrales se fijan antes de medir** y solo los puede ajustar el propietario antes de la primera medición (`TEST_PLAN.md`, reglas).

## 2. Métricas del encargo §17 y dónde se miden

| Métrica (§17) | Herramienta prevista | Experimento | Notas |
|---|---|---|---|
| FPS medios, 1 % low, 0,1 % low, frametime | PresentMon 2 | BASE-2, GPU-7 | Cálculo en §3 |
| CPU monohilo y multihilo | Cinebench 2026 | BASE-3 | |
| Rendimiento GPU | Títulos de §4; sintético opcional (3DMark) | BASE-2, GPU-7 | El sintético solo como apoyo, no decide G2 |
| VRAM | Contadores del controlador o de PresentMon | Sin experimento propio | Se añade a GPU-7 como dato registrado |
| Almacenamiento | DiskSpd secuencial y 4K | BASE-3 | En la VM depende del disco virtual; se anota el tipo |
| Latencia de entrada | Cámara de 240 fps, clic → destello | BASE-5 | PERF-2: ≤ BASE-5 + 1 fotograma |
| Latencia de audio | Bucle de audio | BASE-5 | |
| Latencia de red | — | Sin experimento propio | Pendiente de definir en `TEST_PLAN.md` |
| Consumo, temperaturas, ventiladores | `BatteryStatus.DischargeRate` (WMI) en Windows; `power_now` de BAT1 en Ubuntu; hwmon; RPM | BASE-1, PWR-1…5 | Metodología en §8 |
| Autonomía | Derivada del consumo medido | BASE-1, G4 | §8 |
| RAM | Reserva y sobrecarga por VM | E6 | Sustituye las cifras [INF] de `genesis-core::admission` |
| Tiempo de arranque | Cronómetro desde el encendido hasta el inicio de sesión | Sin BASE propia | EXP-1 exige ≤ nativo + 15 s; falta la medición nativa |
| Tiempo de apertura de aplicaciones | — | Sin experimento propio | Pendiente |
| Tiempo de transición entre perfiles | Cronómetro y registro de `genesisd` | E-UX1 | §9 |
| Compilación y herramientas de desarrollo | Compilación limpia de `services/` | BASE-3 | |
| Cargas de IA | — | Sin experimento propio | Se define cuando exista el dominio AI |

Las filas «sin experimento propio» son lagunas del plan de pruebas, no métricas descartadas.

## 3. FPS medios, 1 % low y 0,1 % low

### 3.1 Datos de partida

La entrada es la lista de intervalos entre fotogramas en milisegundos (frametimes) de una pasada, tal como la escribe PresentMon. Qué columna se usa (intervalo entre presentaciones o entre cambios en pantalla) depende de la versión de PresentMon y se fija en el paquete S1 de `IMPLEMENTATION.md`; la columna usada se anota en los metadatos de cada resultado [INF]. Hasta entonces, cualquier nombre de columna citado en las investigaciones previas es [PREV].

### 3.2 Dos definiciones de «1 % low»

Las herramientas y las investigaciones usan dos definiciones distintas [COM]:

| Nombre aquí | Definición | Quién la usa |
|---|---|---|
| **M (media de la cola)** | 1000 / (media del 1 % de frametimes más largos) | Investigación B (`../research/inputs/B-g14-virtualizacion/PERFORMANCE.md`) |
| **P (percentil)** | 1000 / (percentil 99 de los frametimes) | Muchas herramientas de captura la ofrecen como «P1» o «1 % percentile» [COM] |

Con la misma pasada, M es siempre igual o menor que P, porque promedia la cola en lugar de tomar su borde [INF]. Mezclarlas en una comparación nativo/VM invalida el cociente.

**Decisión de este documento:** el «1 % low» y el «0,1 % low» de Genesis son la definición **M**. El percentil 99 del frametime se informa aparte como **p99 (ms)**, que es lo que pide BASE-2 («percentil 99 de frametime»). Así cada resultado lleva las dos lecturas sin ambigüedad.

### 3.3 Fórmulas

Con `t` = frametimes de una pasada en ms y `n` = número de fotogramas:

- **FPS medio** = 1000 / media(`t`). Es igual a fotogramas / segundos de la pasada. No se usa la media de los FPS instantáneos, que sobrepondera los fotogramas rápidos.
- **1 % low** = 1000 / media de los `ceil(0,01·n)` valores más grandes de `t`.
- **0,1 % low** = 1000 / media de los `ceil(0,001·n)` valores más grandes de `t`.
- **p99** = percentil 99 de `t` en ms (interpolación lineal; el método se anota).

### 3.4 Tamaño mínimo de la cola

El 0,1 % low necesita fotogramas suficientes en la cola para no ser un solo pico:

- Una pasada de 60 s a 60 FPS tiene unos 3600 fotogramas, y su 0,1 % son 4 fotogramas [INF, aritmética].
- A 120 FPS son unos 7200 fotogramas y 8 en la cola.

Regla: **si la cola del 0,1 % tiene menos de 10 fotogramas**, el 0,1 % low se calcula sobre la concatenación de las pasadas del mismo caso y se marca como «agregado»; si ni así llega a 10, se informa como «muestra insuficiente» y no entra en ninguna puerta. El 1 % low con 60 s a 60 FPS tiene 36 fotogramas en la cola y se calcula por pasada.

### 3.5 Frame Generation y reescalado

Con Frame Generation, los fotogramas presentados no son los renderizados. Se registran por separado los FPS presentados y, si la herramienta lo permite, los renderizados; la comparación nativo/VM se hace entre la misma configuración [PREV] (B y C lo piden igual). Raster nativo, DLSS y DLSS con Frame Generation son tres configuraciones distintas del mismo título, no una.

## 4. Títulos y API

BASE-2 fija una lista de **6 títulos** que cubre DX11, DX12, Vulkan, trazado de rayos, DLSS y Frame Generation (`TEST_PLAN.md`). La lista la elige el propietario **antes** de la primera medición, con estos criterios:

1. Cada API y función del §17 aparece al menos una vez.
2. Escena repetible: prueba integrada del juego o una ruta fija documentada en `notes.md` del resultado.
3. Al menos un título limitado por GPU y otro limitado por CPU, para que E5 (reparto de núcleos) se note.
4. **Sin anti-trampas que rechacen VM** en la lista de G2. Vanguard no se ejecuta en VM [DOC] (https://support.riotgames.com/en-us/riot/client/error-van-9100); esos títulos solo se miden en Consola (arranque nativo, ADR-0012) y no cuentan para G2. Nunca se oculta el hipervisor para medirlos (ADR-0007).
5. Versión del juego congelada durante la campaña; si se actualiza, se repite la BASE de ese título.

Los títulos instalados que muestra el inventario (BeamNG.drive en Steam, PC Building Simulator 2 en Epic) [MED] son candidatos, no una lista decidida.

## 5. Comparación nativo/VM y relación con las puertas

**Protocolo:**

- Mínimo 3 pasadas de 60 s por título y rama (`TEST_PLAN.md`, BASE-2 y GPU-7), tras una pasada de calentamiento que no se cuenta.
- Las pasadas se alternan por bloques nativo/VM cuando el cambio de rama lo permite. Si el cambio exige reiniciar (Consola frente a VM), se hacen bloques completos y se anota el orden.
- Por título: cociente = mediana VM / mediana nativa, para FPS medio y para 1 % low. Se informan también los valores absolutos, la dispersión (mínimo y máximo) y el p99.
- Si el intervalo entre el peor y el mejor cociente de las pasadas cruza el umbral de la puerta, se amplía a 5 pares alternados, como propone B [PREV]; si sigue cruzándolo, el título se declara «no concluyente».

**Puerta G2** (`TEST_PLAN.md` §7): FPS medios ≥ 85 % y 1 % low ≥ 80 % del nativo **en la mediana de los títulos**; latencia añadida ≤ 1 fotograma; objetivo 95 %; por debajo del 70 % se descarta el juego virtualizado.

**Relación con las investigaciones previas.** A, B y C propusieron umbrales distintos (B, 95 % en FPS medio y 1 % low; C, ≥ 0,95 en FPS, ≥ 0,90 en 1 % low y p99 ≤ 1,15×) [PREV]. `../research/CONSOLIDATION.md` §7 dice que los de C son la base de este documento, pero la puerta vigente es la de `TEST_PLAN.md`, que es el catálogo único de puertas. Aquí se aplica `TEST_PLAN.md`; el p99 ≤ 1,15× de C se informa como dato, no como condición.

## 6. Qué se espera de cada vía de pantalla y por qué

Son expectativas para diseñar las pruebas, no resultados.

| Vía | Experimento | Qué se espera | Por qué |
|---|---|---|---|
| **Consola (Windows nativo, arranque dual)** | BASE-2 | Es la referencia: 100 % por definición | Sin hipervisor de Genesis; conserva Dynamic Boost, Advanced Optimus y G-Sync [INF] |
| **VM con la RTX y monitor externo** (HDMI o USB-C derecho) | GPU-6, GPU-7 | La vía virtualizada más cercana al nativo, con VRR de la propia GPU | La RTX dibuja directamente en la salida que tiene cableada; no hay copia de fotogramas [INF] (cableado según `../research/findings/gpu-virtualization.md` §7, [COM]) |
| **VM con la RTX y Looking Glass en el panel interno** | GPU-5, GPU-7 | Por debajo del monitor externo; latencia añadida a vigilar (umbral: 1 fotograma, 8,3 ms a 120 Hz); sin VRR | Cada fotograma se copia de la RTX a memoria compartida y el anfitrión lo vuelve a componer en la 890M: unos 2,49 GB/s por copia a 2880×1800 y 120 Hz [INF, aritmética]; el búfer IVSHMEM necesita 64 MiB en SDR [DOC] (https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/install_libvirt.rst). No hay evidencia de VRR a través de Looking Glass [DOC, por ausencia] |
| **Personal sin GPU física (WARP)** | PWR-3 | Apta para ofimática y navegación; no para juegos ni 3D | Windows dibuja por CPU y el anfitrión compone [PREV]; a 2880×1800 y 120 Hz el coste de CPU y batería es el mayor riesgo de autonomía (`POWER_MANAGEMENT.md`) |
| **RDP / RemoteApp** | — | Ventanas sueltas de otros dominios, no juegos | Limitado a 30 fps por defecto; se puede subir a 60 [DOC] (https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/frame-rate-limited-to-30-fps) |
| **virtio-gpu 3D para Windows** | — | No disponible | No existe un controlador 3D virtio-gpu usable para Windows [DOC] (https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943) |

## 7. Factores que pueden restar rendimiento en la VM

- **Dynamic Boost.** El GA403WP tiene 75 W de TGP base y 15 W de Dynamic Boost (90 W en total) [DOC] (ficha de TGP de ROG, ver `SOURCES.md` §2). Dynamic Boost depende de la SBIOS y del dispositivo ACPI NVPCF, que la VM no tiene [DOC]/[COM]. Cabe esperar solo los 75 W base dentro de la VM [INF]. Es una pérdida moderada esperada, no medida.
- **VBS anidado.** Windows 11 activa HVCI por defecto con hardware compatible [DOC] y ADR-0007 impide desactivarlo en el invitado. El único dato público es de EPYC Zen 2 con Windows 11 25H2: con todas las enlightenments, +22 % en creación de procesos y +14 % en escrituras de ficheros, sin cambio en CPU pura [COM] (hilo del foro de Proxmox, `SOURCES.md` §7). No hay datos de juegos con VBS anidado en Zen 5. Su efecto queda dentro de GPU-7 y BASE-3; no hay un experimento que lo aísle.
- **Topología Zen 5 / Zen 5c.** El HX 370 tiene 4 núcleos de clase de eficiencia 1 (procesadores lógicos 0–7) y 8 de clase 0 (8–23) según Windows [MED]. Qué grupo es Zen 5 y cuál Zen 5c se confirma desde Linux; el reparto y su efecto en el 1 % low se miden en E5.
- **DLSS en VM.** Hay un informe aislado de rendimiento muy bajo de DLSS en una VM [COM] (citado por A, `../research/inputs/A-g14-consola/g14-consola/SOURCES.md`, S43). Por eso DLSS se mide como configuración separada (§3.5).
- **Advanced Optimus y G-Sync en el panel.** No disponibles en la VM [INF] (`../research/findings/gpu-virtualization.md` §8).

## 8. Energía y autonomía (§18 y G4)

- **Se mide la potencia, no el porcentaje.** En Windows, `BatteryStatus.DischargeRate` por WMI cada 5 s; en Ubuntu, `power_now` de BAT1 (`TEST_PLAN.md`, BASE-1 y PWR-1). El porcentaje de la interfaz no se usa (§18).
- **Autonomía estimada** = energía de la batería a plena carga / potencia media de la carga. La energía de referencia es la medida en el inventario: 66 737 mWh a plena carga [MED]; la capacidad de diseño no se pudo leer sin privilegios. Se anota el valor de cada sesión, porque cambia con el desgaste.
- **Cargas** (§18): reposo con pantalla encendida, navegación con guion, vídeo local, ofimática con guion y compilación; combinadas con Eco y Standard, 60 y 120 Hz, Silent y Balanced (BASE-1). Uso con cargador: se mide consumo en la pared solo si se dispone de un medidor, y se anota.
- **Brillo fijo y medido** (luxómetro en PWR-1), Wi-Fi en el mismo estado, mismos servicios en segundo plano.
- **Atribución del consumo** (§18, PWR-R3): anfitrión en reposo con la RTX fuera del bus (PWR-1), compositor y servicios de Genesis (PWR-2), Windows sin GPU física (PWR-3), la RTX en sus estados (PWR-4) y cada dominio adicional (PWR-5). Cada delta se calcula sobre la medición anterior en la misma sesión.
- **Puerta G4:** autonomía en uso ligero (navegación + ofimática) ≥ 80 % de la nativa en Eco; objetivo 90 %; por debajo del 65 %, Windows por software no sirve con batería.

## 9. Transiciones

E-UX1 mide el tiempo para entrar en el perfil «Juego» (reinicio de la VM Windows con la RTX, fase 1) y para volver: objetivos < 45 s y < 30 s. Se cronometra desde la petición del usuario hasta que Windows acepta entrada, y se cruzan las marcas con el diario de `genesisd`. `TEST_PLAN.md` no fija todavía el número de repeticiones de E-UX1; hasta que lo haga, se informan todas las repeticiones con su mediana y su dispersión, y una sola no basta.

## 10. Qué no se puede afirmar todavía

- **Ningún porcentaje de rendimiento de Genesis frente a nativo.** No hay BASE-2 ni GPU-7 medidos.
- **Ninguna cifra de autonomía.** No hay BASE-1 ni PWR-1…5.
- Que Looking Glass llegue a 120 Hz estables en el panel sin superar 1 fotograma de latencia (GPU-5).
- Que la RTX se pueda reutilizar tras apagar la VM sin reiniciar el portátil (GPU-2), de lo que depende E-UX1.
- El coste real de VBS anidado en juegos sobre Zen 5.
- El coste de Windows dibujando por WARP a 2880×1800 y 120 Hz (PWR-3).
- Cualquier dato del simulador de `genesis-hwmgr`: devuelve valores fijos inventados para probar el protocolo (por ejemplo, la batería), no mediciones (`DEVELOPMENT_GUIDE.md`).
