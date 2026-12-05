# RESOURCE_MANAGER — CPU, memoria, GPU y prioridades

Documento de diseño del Resource Manager, que vive dentro de `genesisd` junto al Domain Manager (ARCHITECTURE §7). Decide **cuánto** recibe cada dominio y **cuándo** se le quita; el Domain Manager (`DOMAIN_MANAGER.md`) ejecuta. El arrendamiento de la RTX se especifica en `GPU_SWITCHING.md`; aquí solo se trata como recurso que se admite o no.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

**Este documento sustituye los perfiles de memoria de la investigación A**, que no caben en la RAM medida: el perfil «escritorio» de A da 28 GiB a una VM y `admission::admit` lo rechaza (prueba `previous_research_profiles_do_not_fit` en `services/genesis-core/src/admission.rs`).

## 1. Propósito

Repartir CPU, memoria, GPU, E/S y prioridad energética entre el anfitrión y los dominios de forma que (encargo §10):

- nada arranque si no cabe sin dejar al anfitrión por debajo de su reserva;
- el dominio de juego tenga recursos fijos y predecibles;
- los dominios secundarios gasten lo mínimo, sobre todo con batería;
- no haya cuatro o seis VM completas en marcha de forma permanente.

## 2. Responsabilidades y límites

| Hace | No hace |
|---|---|
| Admisión de memoria antes de cada arranque (`admission::admit`) | Liberar memoria de una VM con VFIO: no se puede **[PREV]** |
| Plan de núcleos con hermanos SMT juntos (`topology::plan`) | Escribir en sysfs: los ajustes por CPU (EPP, frecuencia) los pide a `genesis-hwmgr` por C5 |
| Proponer qué dominio pausar, guardar o reducir cuando algo no cabe | Decidir solo: si la acción afecta al trabajo del usuario, lo pregunta por C6 |
| Prioridades de CPU y E/S por dominio (cgroups vía libvirt) | Tocar el MUX o el encendido de la RTX: eso es `genesis-hwmgr` |
| Páginas enormes para el perfil «Juego» si E6 lo justifica | Ocultar el hipervisor o desactivar protecciones para ganar rendimiento (ADR-0007) |

## 3. Memoria

### 3.1 Datos de partida

| Dato | Valor | Evidencia |
|---|---|---|
| RAM utilizable | 31 867 MiB (31,12 GiB) | **[MED]** inventario de Windows del 2026-12-04; `G14_USABLE_MIB` en `admission.rs` |
| Reserva del anfitrión (Management OS, compositor, Looking Glass, caché mínima) | 3 072 MiB | **[INF]**, sin medir. Se mide en E6. A proponía 2,5 GiB y B 8 GiB, ninguna medida (`CONSOLIDATION.md` §4) |
| Sobrecarga por VM (QEMU, tablas de páginas, búferes) | 384 MiB | **[INF]**, sin medir. E6 |
| Memoria compartida de Looking Glass a 2880 × 1800 | 64 MiB (B8 o B7 SDR); 128 MiB con B7 en HDR | **[DOC]** fórmula de Looking Glass, citada en `../research/findings/gpu-virtualization.md` §6.1 |

La RAM utilizable se midió en Windows. En Linux puede diferir por la memoria que reserve el firmware para la 890M **[INF]**: HW-1 debe leer `MemTotal` y corregir `G14_USABLE_MIB`.

Bolsa normal sin páginas enormes = 31 867 − 3 072 = **28 795 MiB**. Cada VM consume su memoria más 384 MiB.

### 3.2 Perfiles de memoria recalculados

Cálculo con la misma fórmula que `admit` (memoria + 384 MiB por VM, reserva de 3 072 MiB). Las cifras por dominio son **propuestas** que E6 debe confirmar o corregir.

**Fase 1, escritorio** (Windows en perfil «Personal»):

| Dominio | Memoria | Con sobrecarga | Acumulado |
|---|---|---|---|
| Windows «Personal» | 12 GiB | 12 672 | 12 672 |
| Work | 6 GiB | 6 528 | 19 200 |
| Vault | 512 MiB | 896 | 20 096 |
| AI (una instancia) | 3 GiB | 3 456 | 23 552 |
| Disposable (una instancia) | 2 GiB | 2 432 | 25 984 |
| **Libre** | | | **2 811 MiB** |

Una segunda instancia de AI (3 456 MiB) no cabe con todo lo anterior en marcha: faltan 645 MiB. El Resource Manager propondría guardar el Disposable o esperar a que termine.

**Fase 1, modo juego** (el mismo Windows en perfil «Juego»; «Personal» no corre):

| Dominio | Memoria | Con sobrecarga | Acumulado |
|---|---|---|---|
| Windows «Juego» | 16 GiB | 16 768 | 16 768 |
| Looking Glass | 64 MiB | 64 | 16 832 |
| Work | 6 GiB | 6 528 | 23 360 |
| Vault | 512 MiB | 896 | 24 256 |
| **Libre** | | | **4 539 MiB** |

Cabe una AI de 3 GiB (queda 1 083 MiB); no caben a la vez una AI y un Disposable. Con 20 GiB para «Juego» quedarían 443 MiB libres con Work y Vault: demasiado justo sin medir la reserva real.

**Fase 2** (Personal y Gaming separados, ADR-0004): la admisión ya lo demuestra en la prueba `personal_plus_ephemeral_gaming_fits_only_if_personal_shrinks`:

| Combinación | Resultado de `admit` |
|---|---|
| Personal 12 GiB + Gaming 16 GiB | **No cabe**: faltan 645 MiB |
| Personal 8 GiB + Gaming 16 GiB | Cabe; quedan 3 451 MiB |
| + Vault 512 MiB | Quedan 2 555 MiB |
| + Work 2 GiB | Quedan 123 MiB |
| + Work 6 GiB | **No cabe** |

Consecuencia: en la fase 2, al arrancar Gaming, Work debe estar reducido o guardado a disco (`managedsave`), y no hay sitio para AI ni Disposable. Es una limitación de los 32 GB del equipo, no del diseño **[INF]**.

### 3.3 Reducir Personal en la fase 2

Personal no tiene dispositivos asignados, así que puede usar virtio-balloon (el controlador de Windows existe en virtio-win **[DOC]** https://github.com/virtio-win/kvm-guest-drivers-windows). Reglas:

- La admisión debe contar la memoria **actual** del globo, no la máxima declarada. `admit` hoy suma `VmRequest::memory_mib` (la declarada). Falta un campo de memoria actual (§9).
- El globo se infla, se espera y se **mide** (`virsh dommemstat` **[DOC]** https://libvirt.org/manpages/virsh.html) antes de admitir Gaming. Si Windows no suelta la memoria en el tiempo máximo, no se arranca Gaming y se explica por qué.
- virtio-mem es más preciso que el globo, pero su soporte en invitados Windows no está verificado **[PREV]**.

### 3.4 Memoria fijada por VFIO

Una VM con la RTX tiene toda su memoria fijada para el DMA: no se puede reducir ni intercambiar mientras corre **[PREV]**. El Resource Manager la trata como fija durante toda la vida de la VM. Con `<memoryBacking><locked/>` libvirt quita el límite de memoria bloqueada; por eso las plantillas fijan `hard_limit` **[DOC]** https://libvirt.org/formatdomain.html#memory-backing.

### 3.5 Intercambio y deduplicación

- El intercambio del anfitrión, si existe, va cifrado (la memoria de los invitados puede acabar en él) **[INF]**.
- Sin KSM entre dominios de distinta confianza (ADR-0007).

## 4. CPU

### 4.1 Topología medida

| Núcleos | Clase de eficiencia en Windows | Procesadores lógicos en Windows | Evidencia |
|---|---|---|---|
| 0–3, Zen 5 | 1 | 0–7 | **[MED]** inventario 2026-12-04 |
| 4–11, Zen 5c | 0 | 8–23 | **[MED]** |

SMT en todos los núcleos: 24 hilos **[MED]**.

### 4.2 Reglas (implementadas en `topology.rs`)

`services/genesis-core/src/topology.rs`, función `plan(cores, host_min_cores, vms)`:

1. Los dos hilos de un núcleo van siempre al mismo dominio: ningún núcleo físico se comparte entre dominios (canal lateral SMT) **[INF]**.
2. Las VM con `Preference::Performance` se sirven primero y reciben los Zen 5.
3. Las VM con `Preference::Efficiency` reciben Zen 5c, empezando por los números de núcleo más altos.
4. El anfitrión se queda con lo que sobra y nunca con menos de `host_min_cores`. Si no se puede, `PlanError`.

Planes que salen con `host_min_cores = 2` (núcleos físicos):

| Escenario | Windows | Work | Vault | AI | Disposable | Anfitrión |
|---|---|---|---|---|---|---|
| Escritorio | «Personal», 4 Efficiency → 8–11 | 2 → 6–7 | 1 → 5 | 1 → 4 | 1 → 3 | 0–2 |
| Modo juego, fase 1 | «Juego», 4 Performance → 0–3 | 2 → 10–11 | 1 → 9 | — | — | 4–8 |

En el escritorio, con todos los dominios pequeños en marcha, el anfitrión acaba en Zen 5 y Disposable en un Zen 5. Es correcto según las reglas, pero muestra que asignar un núcleo entero a cada dominio pequeño agota los Zen 5c. Ver la cuestión abierta 3.

### 4.3 Numeración en Linux: corrección necesaria

`g14_topology()` construye la topología con la numeración de **Windows** (núcleo n → hilos 2n y 2n+1). En Linux la numeración la decide el kernel y en procesadores AMD con SMT es habitual que los primeros hilos de cada núcleo sean cpu0–cpu11 y sus hermanos cpu12–cpu23 **[COM/INF]**. Si se usara `g14_topology()` tal cual para fijar vCPU en Linux, los hermanos SMT podrían acabar en dominios distintos, justo lo que la regla 1 prohíbe.

Diseño: en el anfitrión, la lista de `Core` se construye leyendo `/sys/devices/system/cpu/cpu*/topology/` (`core_id`, `thread_siblings_list`) **[DOC]** https://docs.kernel.org/admin-guide/cputopology.html. La clase Zen 5 / Zen 5c se deduce del rendimiento máximo por CPU que publica amd-pstate (`amd_pstate_highest_perf`, y `amd_pstate_prefcore_ranking` donde exista) **[DOC]** https://docs.kernel.org/admin-guide/pm/amd-pstate.html. Que ese valor separe limpiamente los dos tipos de núcleo es una inferencia **[INF]** que HW-1 debe comprobar. `g14_topology()` queda solo para pruebas.

### 4.4 Topología vista por el invitado

- Las vCPU se declaran con hilos por núcleo = 2, para que Windows sepa qué vCPU son hermanas **[DOC]** https://libvirt.org/formatdomain.html#cpu-model-and-topology.
- No se mezclan Zen 5 y Zen 5c en un mismo invitado hasta que E5 lo mida: no consta que QEMU exponga al invitado la clase de eficiencia de cada núcleo, así que Windows los trataría como iguales **[INF]**. E5 probará una variante de «Juego» con 4 Zen 5 + 2 Zen 5c.
- Hilos de E/S de QEMU (`iothread`) y hilos del emulador fijados en núcleos del anfitrión, nunca en los del juego **[DOC]** https://libvirt.org/formatdomain.html#cpu-tuning.
- Interrupciones del anfitrión fuera de los núcleos del juego (afinidad de IRQ) **[INF]**; se mide en E5.

## 5. Páginas enormes

Respaldar con páginas enormes la memoria del perfil «Juego» puede reducir fallos de TLB **[DOC]** https://docs.kernel.org/admin-guide/mm/hugetlbpage.html. El beneficio en este equipo no se ha medido.

El problema es la reserva estática. `MemoryBudget::hugepages_reserved_mib` modela páginas reservadas **al arrancar el anfitrión**, que el resto del sistema no puede usar. Con 16 GiB reservados:

- bolsa normal = 31 867 − 16 384 − 3 072 = 12 411 MiB;
- Windows «Personal» con 12 GiB necesita 12 672 MiB: **no cabe** (faltan 261 MiB);
- Personal con 8 GiB cabe, pero entonces Work con 6 GiB ya no.

Decisión de diseño: **sin reserva estática en la fase 1**. Si E6 demuestra beneficio, las páginas de 2 MiB se asignan justo antes de arrancar «Juego», cuando «Personal» ya se ha parado y su memoria está libre, y se devuelven al parar «Juego». Si la asignación se queda corta por fragmentación, «Juego» arranca con páginas normales y se registra **[INF]**. Para esto `admit` debe recibir el presupuesto ya actualizado con la cantidad realmente obtenida (§9).

## 6. GPU

La RTX es un recurso exclusivo: o está apagada, o encendida sin dueño, o arrendada a una sola VM. Su máquina de estados está en `services/genesis-core/src/gpu_lease.rs` y se especifica en `GPU_SWITCHING.md`. Para el Resource Manager:

- Arrancar un perfil con la RTX exige `LeaseState::Idle` (encendida y en vfio-pci) y, antes, la secuencia de encendido.
- La 890M nunca se asigna a un invitado: es la del anfitrión y el panel (ARCHITECTURE §4, variante D descartada).
- Sin Dynamic Boost en la VM: cabe esperar el TGP base de 75 W en lugar de 90 W **[INF]** (`gpu-virtualization.md` §8). Es una pérdida de rendimiento que G2 debe medir, no un bloqueo.

## 7. Prioridad energética de los dominios secundarios

El encargo §8.4 pide, en Turbo, «menor prioridad energética para entornos secundarios», y en Eco, «entornos inactivos suspendidos o apagados». Mecanismos disponibles, de menor a mayor efecto:

| Mecanismo | Qué hace | Quién lo aplica | Evidencia |
|---|---|---|---|
| Fijar secundarios en Zen 5c | Núcleos más eficientes **[INF]** | `genesisd` (`topology::plan`) | — |
| Peso de CPU bajo (`cpu.weight`) | Menos tiempo de CPU cuando hay competencia | libvirt `<cputune><shares>` → cgroup v2 | **[DOC]** https://libvirt.org/formatdomain.html#cpu-tuning |
| Cuota de CPU (`cpu.max`) | Techo duro de uso | libvirt `<cputune><quota>` | **[DOC]** misma URL |
| EPP por CPU en los núcleos de los secundarios | Preferencia energía/rendimiento del hardware por CPU | `genesis-hwmgr` (escritura en `energy_performance_preference`), pedido por C5 | **[DOC]** https://docs.kernel.org/admin-guide/pm/amd-pstate.html |
| Peso de E/S (`io.weight`) | Menos prioridad de disco | libvirt `<blkiotune>` | **[DOC]** https://libvirt.org/formatdomain.html#block-i-o-tuning |
| Pausar vCPU | Consumo de CPU cero; memoria ocupada | `genesisd` | **[DOC]** libvirt |
| Guardar a disco (`managedsave`) | Libera memoria; vuelve en segundos **[INF]** | `genesisd` | **[DOC]** libvirt; no con `hostdev` |
| Apagar | Libera todo | `genesisd` | — |

Como los dominios secundarios están fijados en núcleos propios, el EPP **por CPU** se convierte en una prioridad energética **por dominio** **[INF]**. Es la forma más directa de cumplir §8.4 sin tocar el planificador. Requiere añadir a C5 una operación acotada (por ejemplo `SetCpuEpp{cpus, preference}` con valores de una lista cerrada); hoy no existe en `genesis.hw/v1`.

Política propuesta por modo (valores sin medir; PWR-5 decide):

| Modo | Dominio activo (Windows) | Secundarios en reposo más de N minutos |
|---|---|---|
| Eco / batería | EPP equilibrado | Pausar; guardar a disco si la memoria hace falta |
| Balanced | EPP equilibrado | Peso de CPU bajo; pausar tras inactividad larga |
| Turbo | EPP de rendimiento en sus núcleos | EPP de ahorro, peso bajo, cuota |
| Optimized | Sigue al cargador con histéresis (`genesis-hwmgr/src/gpu.rs`) | Como Eco con batería y como Balanced con cargador |

Ningún cambio de modo pausa o guarda un dominio con una transacción abierta ni con trabajo en curso que el usuario no haya aceptado perder (encargo §8.4, Optimized) **[INF]**.

## 8. Modelo de fallos

| Fallo | Respuesta |
|---|---|
| `admit` deniega | No se arranca. Se devuelve `not_admitted` con `short_by_mib` y una propuesta (pausar, guardar o reducir) para que el usuario decida por C6 |
| `plan` falla | No se arranca; mismo tratamiento |
| El globo de Personal no suelta memoria | Gaming no arranca; se explica |
| La asignación de páginas enormes se queda corta | «Juego» arranca con páginas normales; se registra |
| Presión de memoria real en el anfitrión (PSI) | Pausar o guardar el secundario de menor prioridad; nunca tocar Windows ni Vault **[INF]** **[DOC]** https://docs.kernel.org/accounting/psi.html |
| Cifras de E6 distintas a las supuestas | Se cambian las constantes; los perfiles de §3.2 se recalculan, no se fuerzan |

## 9. Qué está implementado y qué es diseño

| Pieza | Dónde | Estado del código |
|---|---|---|
| Admisión de memoria | `services/genesis-core/src/admission.rs`: `admit`, `MemoryBudget`, `VmRequest`, `G14_USABLE_MIB` | Implementada con pruebas: duplicados, memoria cero, páginas enormes desde su reserva, perfiles de A rechazados, fase 2 (12+16 no, 8+16 sí) |
| Plan de núcleos | `services/genesis-core/src/topology.rs`: `plan`, `g14_topology`, `from_linux_sysfs`, `from_cpu_entries` | Implementado con pruebas. Con la numeración de Windows y, desde el 2026-12-04, leyendo `thread_siblings_list` y `acpi_cppc/highest_perf` de Linux (prueba con hermanos N y N+12). Falta comprobar en HW-1 la clase Zen 5 / Zen 5c deducida de `highest_perf` |
| Arrendamiento de la RTX | `services/genesis-core/src/gpu_lease.rs` | Implementado (ver `GPU_SWITCHING.md`) |
| Histéresis de Optimized y rechazo de apagar con arrendamiento | `services/genesis-hwmgr/src/gpu.rs` (`GpuCoordinator`) | Implementado en `genesis-hwmgr` |
| Topología leída de sysfs, EPP por dominio, cgroups, globo medido, páginas enormes dinámicas, PSI | — | Solo diseño |

Cambios que necesita el código existente (no hechos aquí):

1. `VmRequest` necesita distinguir memoria máxima y actual para contar el globo.
2. La lista de `Core` debe poder construirse desde sysfs (§4.3).
3. `admit` no cuenta la memoria compartida de Looking Glass; o se suma a la sobrecarga de la VM «Juego» o se añade como campo.

## 10. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto | Mitigación |
|---|---|---|
| La reserva real del anfitrión es mayor de 3 GiB | Los perfiles de §3.2 dejan de caber | E6 antes de fijar perfiles |
| Fijar vCPU con la numeración de Windows en Linux | Hermanos SMT en dominios distintos | §4.3 |
| 4 núcleos Zen 5 (8 hilos) se quedan cortos para juegos modernos | 1 % low peor que el nativo | E5 con la variante 4 Zen 5 + 2 Zen 5c |
| El EPP por CPU no está disponible o el firmware lo ignora | Sin prioridad energética fina | Quedan pesos, cuotas y pausa |

**Cuestiones abiertas**

1. **¿Reducir Personal a 8 GiB en la fase 1?** Daría margen para AI y Disposable a la vez, a costa del escritorio. Depende de cuánto usa el propietario; no hay datos de uso de memoria en Windows nativo en el inventario.
2. **Cifras de E6.** Hasta medirlas, todas las de §3 son propuestas.
3. **Núcleos exclusivos para dominios pequeños.** Dar un núcleo entero a Vault, AI y Disposable agota los Zen 5c (§4.2). Alternativa: que compartan núcleos con *core scheduling* del kernel, que impide que dos tareas de distinto grupo corran a la vez en hermanos SMT **[DOC]** https://docs.kernel.org/admin-guide/hw-vuln/core-scheduling.html. Sigue habiendo canales laterales por caché al compartir un núcleo en el tiempo **[INF]**. Decisión de seguridad: debe pasar por `THREAT_MODEL.md`.
4. **Operación `SetCpuEpp` en `genesis.hw/v1`.** Nueva superficie en `genesis-hwmgr`; la decide `HARDWARE_API.md`.

## 11. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| E5 | Reparto Zen 5 / Zen 5c frente a sin fijar; ningún hermano SMT compartido |
| E6 | Reserva del anfitrión y sobrecarga por VM; sustituye las cifras **[INF]** de `admission.rs` |
| GPU-7, BASE-2, G2 | Rendimiento del perfil «Juego» con este reparto |
| BASE-3, PERF-3 | CPU y compilación en Work |
| PWR-4, PWR-5 | Coste de la RTX encendida y de cada dominio adicional; decide la política de §7 |
| G4 (PWR-1…3) | Autonomía con la política de Eco |
| STAB-3 | Optimized sin oscilaciones con el cargador |

## 12. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

PERF-1, PERF-3, PERF-4, PWR-R1 (coordinación con el arrendamiento), PWR-R2, PWR-R3, GH-6 (parte de dominios), DOM-2, DOM-3, EXP-3.
