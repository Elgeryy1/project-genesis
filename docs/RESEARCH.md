# RESEARCH — índice razonado de la investigación

Qué se ha investigado, dónde está, qué se concluye y qué falta. No sustituye a los informes: los resume y enlaza. Las decisiones están en `adr/`, la arquitectura vigente en `ARCHITECTURE.md` y el estado de cada requisito solo en `PROJECT_STATUS.md`.

Etiquetas: **[MED]** medido en el equipo; **[DOC]** documentación oficial o código fuente; **[COM]** comunidad; **[INF]** inferencia; **[PREV]** afirmado por investigaciones previas o conocimiento previo sin verificar. Definición completa en `../research/CONSOLIDATION.md`.

Fecha de corte: 2026-12-04.

## 1. Mapa de la investigación

| Pieza | Ruta | Qué contiene | Fiabilidad |
|---|---|---|---|
| Encargo | `../research/inputs/00-encargo-original.md` | Requisitos del propietario, §0–§28 | Fuente de los requisitos |
| Investigación A «Consola» | `../research/inputs/A-g14-consola/g14-consola/` | 15 documentos, scripts de auditoría, prototipo Python con 30 pruebas | Sin mediciones en el equipo; etiquetas de evidencia propias |
| Investigación B «Virtualización» | `../research/inputs/B-g14-virtualizacion/` | 14 documentos, laboratorio Node.js con 28 pruebas, XML de dominio | Sin mediciones; buena trazabilidad de fuentes (códigos X1…L4) |
| Investigación C «Xbox» | `../research/inputs/C-g14-xbox-investigacion/` | 14 documentos breves, un `.wsb` sin red | Breve; prudente con la evidencia |
| Sumas de los originales | `../research/inputs/SHA256SUMS.txt` | SHA-256 de A, B y C | Los originales no se editan |
| Consolidación | `../research/CONSOLIDATION.md` | Comparación de A/B/C, contradicciones, revisión de código, qué se reutiliza | Base del Hito 0 |
| GPU y pantalla | `../research/findings/gpu-virtualization.md` | Fallo de reinicio de Blackwell, MUX, D3cold, Looking Glass, anti-trampas, VBS anidado, suspensión, veredicto por arquitectura A–G, pruebas P1–P8 | Investigación documental; nada ejecutado en el equipo |
| G-Helper y Linux | `../research/findings/ghelper-asus-linux.md` | Código de G-Helper, identificadores WMI, asus-wmi/asus-armoury, asusctl, estrategia de fork | Código leído en revisiones fijadas; nada compilado ni ejecutado |
| Competencia, agentes y Vault | `../research/findings/competitive-and-agents.md` | Xbox, Qubes, Ghaf, Spectrum, ChromeOS, Hyper-V, SINA, sandboxes de agentes, diseño del Vault, inyección de prompts | Investigación documental |
| Distribución del anfitrión | `../research/findings/ubuntu-vs-fedora.md` | Ubuntu 26.04 LTS frente a Fedora 45: kernel, soporte, asus-linux, SELinux/AppArmor, inmutable | Investigación documental; el propietario eligió Ubuntu (D9) |
| Inventario medido | `../hardware/g14-ga403wp/inventory/2026-12-04-windows/` | Inventario Windows de solo lectura, sin privilegios | **Única medición en el equipo** |
| Código propio | `../services/`, `../clients/ghelper-backend/`, `../tools/`, `../configs/hardware/ga403wp.json` | Servicios Rust con pruebas de lógica, cliente C# de la API para el backend de G-Helper, cliente de laboratorio, inventarios, perfil de hardware | Pruebas sin hardware |

Documentos derivados: `XBOX_ANALYSIS.md`, `COMPETITIVE_ANALYSIS.md`, `PERFORMANCE.md`, `SOURCES.md` (bibliografía consolidada).

## 2. Conclusiones principales

### 2.1 Equipo de referencia

- El equipo es un GA403WP con BIOS GA403WP.312, 31,12 GiB utilizables, 4 núcleos de clase de eficiencia 1 (procesadores lógicos 0–7) y 8 de clase 0 (8–23), todos con SMT **[MED]**.
- El panel interno (Samsung ATNA40CU05-0, 2880 × 1800 a 120 Hz) lo sirve la Radeon 890M: el MUX está en modo híbrido **[MED]**.
- Con G-Helper en Eco, la RTX 5070 Laptop (`10DE:2D58`) y su audio (`10DE:22EB`) no están presentes en el bus PCI: es un apagado físico, no una ocultación **[MED]**.
- El firmware solo ofrece S0 de bajo consumo e hibernación; no hay S3 **[MED]**. En Linux será `s2idle` **[INF]**.
- La línea base nativa no es un Windows de serie: Windows 11 Pro Insider 26340 con módulos de AtlasOS, VBS con HVCI y Secure Launch en marcha, BitLocker desactivado en C: **[MED]**.
- Disco interno: un único NVMe Fanxiang S660 de 2 TB, sin partición de macOS **[MED]**. A describía 1 TB con macOS; está obsoleto.

### 2.2 GPU y pantalla

- El fallo de reinicio (FLR) de Blackwell en VFIO existe en GPU de **sobremesa** y NVIDIA lo atribuyó a un defecto de firmware conocido **[DOC]** (https://lkml.iu.edu/2604.2/01326.html). No hay ningún informe en el GB206 de portátil **[COM, por ausencia]**. Es el riesgo técnico número uno y solo se resuelve con GPU-2.
- No hay informes recientes de conectar en caliente una NVIDIA a un Windows invitado en marcha **[COM, por ausencia]**, y en Blackwell extraerla provoca un FLR **[INF]**. Por eso la RTX se asigna **en frío** (ADR-0011).
- Una VM con un dispositivo asignado no se puede suspender **[DOC]** (https://bugzilla.redhat.com/show_bug.cgi?id=1373805).
- Cambiar `gpu_mux_mode` exige reiniciar y, con el MUX en dGPU, la RTX no se puede apagar **[DOC]** (https://kernel.org/doc/Documentation/ABI/testing/sysfs-platform-asus-wmi). Además nadie ha documentado un panel eDP manejado desde una VM **[INF, por ausencia]**. La variante A queda descartada como modo diario.
- No existe un controlador 3D virtio-gpu utilizable para invitados Windows **[DOC]** (https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943). Un Windows sin GPU física dibuja por software. Su coste energético es el bloqueo PWR-3.
- Looking Glass B7 es la versión estable; B8-rc1 (2026-11-06) añade IDD y HDR. No hay evidencia de VRR a través de Looking Glass **[DOC, por ausencia]**.
- HDMI y USB-C derecho cuelgan de la RTX; USB4 izquierdo de la 890M **[COM]**. Un monitor externo en los puertos de la RTX puede manejarlo directamente la VM de juego.
- GPU-P y DDA de Hyper-V no están soportados en Windows 10/11 cliente **[DOC]** (https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues).
- Vanguard bloquea las VM por política **[DOC]** (https://support.riotgames.com/en-us/riot/client/error-van-9100), y EA Javelin persigue las VM **[DOC]**. FACEIT también, pero su página dio 403 y solo se vio un fragmento **[DOC, no verificado]**. Esos títulos solo funcionan en Windows nativo (ADR-0012).

### 2.3 G-Helper y gestión ASUS

- Todo el acceso ACPI/WMI de G-Helper pasa por `AsusACPI` → `DeviceIoControl(\\.\ATKACPI)` **[DOC]**. Un segundo backend cabe en una costura de transporte de unas 40 líneas, sin tocar los 181 puntos de llamada **[INF]**.
- G-Helper es GPL-3.0 **[DOC]**. El servicio del anfitrión no queda contaminado si no incorpora código de G-Helper **[INF]**.
- `asus-armoury` entró en Linux 6.19, pero **no tiene entrada DMI para GA403WP**: sus atributos `ppt_*` y `nv_*` no aparecen en este modelo **[DOC]**. Quedan los atributos heredados de `asus-nb-wmi`.
- En los GA403W* con entrada, el BIOS ignora los límites de potencia sin una curva de ventilador personalizada activa (`requires_fan_curve`) **[DOC]**. Se supone lo mismo en el WP **[INF]**.
- G-Helper no incluye el GA403WP en `DynamicBoost15()` y usa 25 W en lugar de los 15 W que especifica ASUS **[DOC]**.
- supergfxctl está deprecado y archivado **[DOC]**. El anfitrión de Genesis no usará ni supergfxctl ni Cardwire **[INF]**.
- Ubuntu 26.04 LTS trae Linux 7.0 **[COM]**. Le faltan la protección «dGPU en uso» y `dgpu_power_state` (7.4) y el bloqueo de PPT sin curva (7.3) **[DOC]**.
- Fedora 45 sale con 7.2 y llegará antes a 7.4; asus-linux la recomienda **[COM]**. Ubuntu da 5 años de soporte frente a unos 13 meses **[DOC]**. El propietario eligió Ubuntu (D9); la comparación está en `../research/findings/ubuntu-vs-fedora.md`.

### 2.4 Competencia, agentes y Vault

- El aislamiento por dominios en portátiles ya existe (Qubes, Ghaf, SINA) **[DOC]**. Lo que nadie ofrece es la combinación de Windows 11 como escritorio principal transparente, una dGPU de juego en un portátil con gestión de energía coherente y un dominio de agentes con una bóveda de operaciones **[INF]**. Detalle en `COMPETITIVE_ANALYSIS.md`.
- El precedente más parecido de juego dentro de una VM, Steam en ChromeOS (Borealis), terminó el 1 de enero de 2026 **[COM]**.
- La bóveda debe vender **operaciones** (firmar, autenticar SSH, acuñar un token de una hora), no secretos. El proxy de salida sustituye marcadores por credenciales reales solo hacia los hosts autorizados **[INF basado en DOC]**.
- De Xbox se trasladan la disciplina de un anfitrión mínimo, la reserva de recursos y la imagen inmutable firmada, no el hardware ni el modelo de amenazas **[INF]**. Ver `XBOX_ANALYSIS.md`.

### 2.5 Código heredado y propio

- Los prototipos de A (30/30) y B (28/28) pasan sus pruebas en el G14 **[MED]**, pero tienen defectos de diseño (CONSOLIDATION §6) y se reimplementan en Rust, no se amplían.
- El código propio (`services/`) tiene 83 pruebas de lógica que pasan **[MED, 2026-12-04]**: genesis-broker 12, genesis-common 6, genesis-core 20 y genesis-hwmgr 45. Prueban el diseño, no el hardware.

## 3. Contradicciones resueltas

Resumen de `../research/CONSOLIDATION.md` §4 y de lo que se resolvió después con los informes de `findings/`:

| Contradicción | Entre | Resolución | Dónde |
|---|---|---|---|
| Personal y Gaming juntos o separados | A los une; B los separa | Un Windows con dos perfiles de hardware en la fase 1; separar depende de GPU-2 y de una segunda licencia | ADR-0004, ADR-0011 |
| Salida directa o captura | B prefiere salida directa; A prefiere captura | El anfitrión es dueño del panel; salida directa solo a un monitor externo desde la VM de juego o en Consola nativa | ADR-0008, ADR-0012 |
| VBS en el invitado | A lo desactiva para jugar | Prevalece el encargo: no se desactiva por defecto; se mide su coste | ADR-0007 |
| Reserva de memoria del anfitrión | A 2,5 GiB; B 8 GiB | Valor configurable en `genesis-core::admission`; se mide en E6 | TEST_PLAN E6 |
| Disco y cifrado | A: 1 TB con macOS y BitLocker | Medido: 2 TB, sin macOS, BitLocker desactivado | Inventario |
| Licencia de Windows | A no la conocía; B citaba la cláusula OEM | Medido: canal minorista para Windows Pro; una segunda instancia exige otra licencia | ADR-0004 |
| RTX en caliente o en frío | Hipótesis inicial de `ARCHITECTURE.md` | En frío; la conexión en caliente sale del camino crítico | ADR-0011 |
| Perfil Consola como VM con el MUX | ADR-0008 original | Variante A descartada; Consola = Windows nativo en arranque dual, pendiente del propietario | ADR-0012 |
| Umbrales de rendimiento | A: 90–95 %; B: 95/95; C: 0,95/0,90 y p99 ≤ 1,15× | Puerta G2: mínimo 85 % FPS medios y 80 % 1 % low; objetivo 95 % | `TEST_PLAN.md` §7, `PERFORMANCE.md` |
| Cálculo del 1 % low | B usaba la media del 1 % más lento sin 0,1 % | Se informan las dos definiciones y se fija cuál decide | `PERFORMANCE.md` §3 |
| Dynamic Boost del GA403WP | G-Helper usa 25 W; ASUS publica 15 W | El perfil de Genesis usa 15 W | `configs/hardware/ga403wp.json`, GH-15 |
| Estado de OpenXT | `competitive-and-agents.md` lo da por abandonado | Solo el repositorio de construcción antiguo está sin mantenimiento; `xenclient-oe` tiene commits en agosto de 2026 **[DOC]** | `COMPETITIVE_ANALYSIS.md` §2.2 |

## 4. Lagunas abiertas

Ordenadas por cuánto condicionan la arquitectura. Cada una tiene su experimento en `TEST_PLAN.md`.

| Laguna | Por qué importa | Experimento |
|---|---|---|
| Si la RTX está sola en su grupo IOMMU sin ACS override | Sin eso no hay paso seguro: arquitectura F | GPU-0 (G1) |
| Si el GB206 sufre el fallo de reinicio de Blackwell y si un ciclo de `dgpu_disable` lo recupera | Decide si la RTX se reutiliza sin reiniciar el portátil | GPU-2 |
| Coste energético de Windows sin GPU física | Es el bloqueo de autonomía más importante | PWR-3 (G4) |
| Consumo de la RTX ligada a `vfio-pci` sin VM, y si llega a D3cold | Decide Optimized con cargador | GPU-3, PWR-4 |
| Suspensión `s2idle` del anfitrión con el ciclo de la VM de juego | Un portátil que no suspende no sirve | GPU-4, STAB-1 (G3) |
| Latencia y estabilidad de Looking Glass a 2880 × 1800 y 120 Hz | Decide si se juega en el panel o en un monitor externo | GPU-5 |
| Qué expone el kernel de Ubuntu en este modelo: armoury, curvas, `pwm3`, PPT, Slash | Decide el backend del gestor de hardware | HW-1 |
| Si el firmware respeta curvas y límites escritos desde Linux | Decide qué funciones de G-Helper son posibles | HW-2, HW-5 |
| Si las teclas Fn llegan al anfitrión | Tecla de atención segura (SAK) y GH-21 | HW-4 |
| Coste de VBS anidado en Zen 5 con juegos | Decide la configuración de la VM de juego | E5 y GPU-7 con y sin VBS |
| Reserva real de memoria del anfitrión y sobrecarga por VM | Sustituye las cifras [INF] del admisor | E6 |
| Rendimiento nativo de referencia | Sin él no se puede afirmar nada de rendimiento ni de autonomía | BASE-1…5 |
| Comportamiento de PlayReady y Widevine con passthrough | Vídeo protegido | Sin experimento todavía |
| Charla completa de Tony Chen y el PDF completo de Hot Chips 2020 | Detalle de la seguridad de Xbox | No bloquea; ver `XBOX_ANALYSIS.md` |
| Redacción exacta de FACEIT y EAC (la página dio 403) | Lista de juegos incompatibles | Revisión documental |

No hay ninguna medición en Linux sobre el G14, ninguna prueba de VFIO, de suspensión con invitado ni de autonomía. Todo lo que depende de eso es hipótesis.
