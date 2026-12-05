# ARCHITECTURE — arquitectura vigente

Estado: **hipótesis de trabajo**, no arquitectura aprobada. Ninguna de las candidatas de §4 ha pasado todavía una puerta física. El estado de cada requisito está en `PROJECT_STATUS.md`; las decisiones y su historia en `adr/`. Etiquetas de evidencia: ver `../research/CONSOLIDATION.md`.

## 1. Principios

1. **Windows es la cara; el anfitrión es la autoridad.** El usuario ve Windows 11 real. Toda decisión de seguridad (qué dominio arranca, qué recurso recibe, qué cruza una frontera) la toma el Management OS, nunca un invitado.
2. **Cualquier invitado puede estar comprometido hasta el kernel.** Nada de lo que diga un invitado sobre su identidad, su estado o el de otro dominio se cree sin verificarlo desde el anfitrión.
3. **Quien dibuja la pantalla y recibe el teclado lo ve todo.** Por eso el dueño por defecto del panel y de la entrada es el anfitrión.
4. **El usuario gestiona aplicaciones, no máquinas.** Las transiciones entre dominios y recursos son automáticas, transaccionales y reversibles.
5. **Un portátil sigue siendo un portátil.** Autonomía, suspensión, G-Helper y los controles físicos son condiciones de aprobación, no mejoras.
6. **Medir antes de afirmar.** Cada capacidad tiene una prueba y un estado; nada pasa a «Validado» por estar documentado.
7. **Reutilizar lo maduro, escribir solo el pegamento.** KVM, QEMU, libvirt, el kernel y sus controladores ASUS, Looking Glass, systemd. Se escribe lo que no existe: orquestador, broker, gestor de hardware, agente de Windows, integración con G-Helper.

## 2. Capas

| Capa | Contenido | Responsable de | Estado |
|---|---|---|---|
| **0 — Hardware y raíz de confianza** | UEFI, Secure Boot, fTPM 2.0, AMD-V, AMD-Vi (IOMMU), protección DMA, cifrado del almacenamiento | Arranque verificado y medido, aislamiento DMA | Investigado. Secure Boot activo **[MED]**; IOMMU y grupos sin medir |
| **1 — Management OS** | Ubuntu 26.04 LTS mínimo y endurecido; sin escritorio de propósito general | Hardware físico, energía, red, almacenamiento, actualizaciones, recuperación | Diseñado |
| **2 — Hipervisor** | KVM + QEMU + libvirt; VFIO para dispositivos; swtpm; OVMF | Aislamiento de CPU, memoria y DMA | Investigado |
| **3 — Domain Manager** | Servicio `genesisd` (Rust) | Ciclo de vida, plantillas, recursos, políticas, transiciones | Prototipo de lógica (`services/`) |
| **4 — Dominios de usuario** | Personal, Gaming, Work, AI, Disposable, Vault | Ejecutar el trabajo del usuario con el mínimo privilegio | Diseñado |
| **5 — Experiencia Windows** | Windows 11 real, agente de Windows, fork de G-Helper | Lo que el usuario ve y toca | Diseñado |

El Management OS **no** ejecuta navegadores, aplicaciones personales, juegos ni agentes de IA.

## 3. Dominios

| Dominio | Base | Confianza | Recursos por defecto | Red | Persistencia | Cuándo corre |
|---|---|---|---|---|---|---|
| **Management** | Ubuntu mínimo | Máxima | Hilos Zen 5c reservados, memoria medida | Solo actualizaciones, copias y Tailscale de administración | Raíz A/B; datos cifrados | Siempre |
| **Personal** | Windows 11 Pro (licencia minorista existente **[MED]**) | Baja | Memoria fija; GPU virtual; en la fase 1 el mismo disco arranca con el perfil «Juego» (§5) | Internet filtrado; sin LAN ni NAS | Disco propio cifrado, vTPM, instantáneas del anfitrión | Arranque automático |
| **Gaming** | Windows 11 (segunda licencia) **o** el mismo Personal en la fase 1 | Baja | RTX arrendada; núcleos Zen 5 | Internet filtrado | Disco propio; cuentas de juego | Al lanzar un juego, en frío (fase 2: GPU-2 y segunda licencia) |
| **Work** | Linux | Alta | Memoria redimensionable; puede guardarse a disco | Lista de destinos de trabajo | Disco propio cifrado | Bajo demanda |
| **AI** | Linux, una instancia por agente y proyecto | Baja | Pequeña, efímera | Proxy de salida con lista por proyecto | Solo el proyecto montado; se descarta | Por tarea |
| **Disposable** | Linux o Windows desde plantilla verificada | Nula | Pequeña | Ninguna o Internet aislado | Ninguna | Por tarea |
| **Vault** | Linux mínimo | Máxima entre los invitados | Mínima | **Sin red** | Disco propio cifrado | Bajo demanda; solo firma, no exporta |

Separación Personal/Gaming: objetivo del producto, condicionado a ADR-0004. Hasta pasar GPU-2, la fase 1 usa un único Windows.

## 4. GPU y pantalla: candidatas

El panel interno cuelga de una sola GPU por arranque (MUX) **[DOC]**; Windows solo tiene aceleración 3D si recibe una GPU física completa **[INF, por verificar en `../research/findings/gpu-virtualization.md`]**; y la autonomía exige poder apagar físicamente la RTX, cosa que hoy G-Helper hace sacándola del bus **[MED]**.

| Id | Descripción | Apaga la RTX | Windows operativo sin RTX | Sin reinicios del anfitrión | Panel e indicadores fiables | HDR/VRR en panel | Separa Personal/Gaming | Esfuerzo |
|---|---|---|---|---|---|---|---|---|
| **A** | Windows con RTX por VFIO y salida directa (MUX en dGPU) | No | No | Cambiar de modo exige reiniciar | **No** (Windows dueño del panel) | Probable | No | Bajo |
| **B** | RTX por VFIO a Windows; anfitrión compone con la 890M; Looking Glass | Solo si se suelta (GPU-2) | Sí, dibujado por software | Depende de GPU-2 | Sí | HDR dudoso, VRR no confirmado | Con GPU-2 | Alto |
| **C** | Windows diario con GPU virtual; RTX conectada en caliente bajo demanda | Sí, si GPU-1 y GPU-2 pasan | Sí, por software | Sí, si pasan | Sí | Como B | Con GPU-2 | Alto |
| **D** | Ambas GPU físicas a Windows; anfitrión sin pantalla | Lo haría Windows | Sí, con la 890M | — | **No** | Probable | No | Desconocido; sin evidencia de paso de la 890M |
| **E** | Dos Windows (Personal sin GPU, Gaming con RTX) con arrendamiento controlado | Sí, al apagar Gaming | Sí, por software | Si GPU-2 pasa | Sí | Como B | **Sí** | Alto + licencia |
| **F** | Windows nativo + Hyper-V/Sandbox; Work, AI y Vault fuera (sobremesa/NAS) | Sí (G-Helper actual) | Sí | Sí | **No** (Windows raíz) | Sí | No | Bajo |
| **G** | Híbridos: perfil de arranque «Consola» (A) junto a B/C; monitor externo directo si un puerto cuelga de la RTX | Según perfil | Según perfil | Cambiar de perfil exige reiniciar | En el perfil seguro | En el perfil Consola | Según perfil | Medio |

Ninguna se da por viable. Las columnas «Sí/No» son hipótesis; las celdas que dependen de un experimento lo nombran.

Veredictos de la investigación de GPU (2026-12-04, sin medir en el equipo):

| Id | Veredicto |
|---|---|
| A | No viable a diario: el MUX exige reiniciar, la RTX no se puede apagar y no hay precedentes de panel eDP desde una VM |
| B | Viable con riesgo; candidata principal para jugar. Condicionada a P1–P6 |
| C | Viable en frío; no viable en caliente. Windows sin RTX solo tiene 2D |
| D | No viable: el anfitrión se queda sin pantalla; Error 43 con la 890M |
| E | Viable si la RTX es exclusiva de Gaming; el traspaso depende de GPU-2 |
| F | La más robusta para juegos y batería, pero invierte la premisa del proyecto |
| G | Consola nativa: única vía con anti-trampas. Monitor externo en la RTX: recomendable |

## 5. Hipótesis de trabajo: «anfitrión compositor, RTX en frío»

Revisada el 2026-12-04 con `../research/findings/gpu-virtualization.md`. La versión anterior («GPU arrendada en caliente») queda en la historia de ADR-0011.

Qué cambió:

| Hallazgo | Evidencia | Efecto en el diseño |
|---|---|---|
| No hay informes fiables de conexión en caliente de una RTX a un Windows en marcha; en Blackwell, sacarla provoca un FLR | [DOC] sin casos; [INF] | La RTX se asigna **en frío**: la VM arranca ya con ella (ADR-0011). GPU-1 sale del camino crítico |
| Una VM con un dispositivo asignado no puede suspenderse | [DOC] | Antes de suspender, la VM con la RTX se detiene. Invariante I2 en `genesis-core::gpu_lease` |
| Nadie ha documentado un panel eDP manejado desde una VM (variante A) | [INF, por ausencia] | A se descarta como modo diario y como perfil Consola virtualizado |
| Vanguard, FACEIT y EA Javelin bloquean las VM por política | [DOC] | Esos juegos solo en Windows nativo: perfil Consola en arranque dual (ADR-0012, decisión del propietario) |
| HDMI y USB-C derecho cuelgan de la RTX; USB4 izquierdo de la 890M | [COM] | Monitor externo de juego por HDMI o USB-C derecho: VRR nativo y sin copia |
| `dgpu_disable` saca la RTX del bus y G-Helper ya lo hace en este equipo | [MED] | Eco real: la RTX apagada por defecto |

```
┌──────────────────────── GA403WP ────────────────────────────────────────────┐
│ Zen 5 ×4 (LP 0-7) · Zen 5c ×8 (LP 8-23) · 31,12 GiB · 890M ─► panel OLED    │
│ RTX 5070 Laptop (fuera del bus en Eco) ─► HDMI · USB-C dcho.                │
└──────────────┬──────────────────────────────────────────────┬───────────────┘
               │ KVM + AMD-Vi estricto                         │ VFIO, solo en frío
┌──────────────┴──────────── MANAGEMENT OS (Ubuntu mínimo) ────┴───────────────┐
│ genesisd ─ dominios, recursos, arrendamiento de la RTX, diario, conciliación │
│ genesis-hwmgr ─ API de hardware ASUS acotada (genesis.hw/v1)                 │
│ genesis-broker ─ vsock, identidad por CID + token de arranque, política      │
│ genesis-shell ─ compositor Wayland quiosco en la 890M, bordes, SAK           │
└───┬───────────┬───────────┬───────────┬──────────────┬──────────────────────┘
┌───┴───┐ ┌─────┴────┐ ┌────┴─────┐ ┌───┴──────┐ ┌─────┴──────────────┐ ┌────────────────────┐
│ Vault │ │   Work   │ │ AI (×N)  │ │Disposable│ │ PERSONAL Windows   │ │ JUEGO (en frío)    │
│sin red│ │  Linux   │ │  Linux   │ │          │ │ sin RTX, G-Helper  │ │ Windows + RTX VFIO │
└───────┘ └──────────┘ └──────────┘ └──────────┘ └────────────────────┘ │ vista por LG o     │
                                                                        │ monitor externo    │
                                                                        └────────────────────┘
```

Cómo se comporta:

- **Día a día y con batería (Eco):** la RTX está fuera del bus. Personal no tiene GPU física: Windows dibuja por software (WARP) y el anfitrión compone su imagen en la 890M. El coste en batería y CPU es el bloqueo PWR-3 y se mide antes de nada.
- **Juego, fase 1 (una sola licencia, ADR-0004):** la misma instalación de Windows tiene dos perfiles de hardware en libvirt sobre el mismo disco:
  - «Personal»: sin RTX.
  - «Juego»: con la RTX por VFIO y los núcleos Zen 5.
  - Para entrar en modo juego: guardar la sesión, apagar la VM, encender la RTX y arrancar el perfil «Juego». Se ve como un reinicio de Windows, no del portátil. El tiempo se mide en E-UX1, con un objetivo de menos de 45 s.
- **Juego, fase 2 (segunda licencia y GPU-2 superado):** una VM «Gaming» separada y de vida corta. Personal sigue en marcha con menos memoria (la admisión de `genesis-core` lo calcula: 8 GiB Personal y 16 GiB Gaming caben; 12 y 16 no).
- **Al salir del juego:** apagar la VM, reiniciar y verificar la GPU y después `dgpu_disable=1`.
  - Si el reinicio falla (riesgo Blackwell), la GPU queda en cuarentena.
  - El ciclo de `dgpu_disable` solo se usa como recuperación si P3/P4 lo validan; si no, hay que reiniciar el portátil.
- **Optimized:** con cargador la RTX puede quedar encendida y ligada a vfio-pci sin VM, para acortar el arranque del perfil de juego. Con batería se apaga. Hay histéresis de 5 s y nunca se apaga si está arrendada (`genesis-hwmgr::gpu`).
- **Suspender:** si la VM con la RTX está activa, se guarda y se detiene; después Eco; después s2idle (P6). Con la RTX en cuarentena no se suspende: se apaga.
- **Monitor externo:**
  - Por HDMI o USB-C derecho lo maneja directamente el Windows de juego: G-Sync/VRR nativo, sin copia ni dummy.
  - Con Eco esos puertos no funcionan. El monitor de escritorio va al USB4 izquierdo (890M), y el centro de seguridad lo dice en lugar de fallar en silencio.
- **Panel interno en modo juego:** Looking Glass. Con B7 hace falta un dummy en el HDMI; B8-rc1 añade IDD y HDR. No hay VRR en el panel.
- **Ultimate / Consola:** Windows **nativo** en arranque dual. Es la única vía legítima para Vanguard, FACEIT y Javelin, y la única con Dynamic Boost, Advanced Optimus y Modern Standby. No hay camino de confianza del anfitrión, así que Work y Vault no existen en ese arranque. Necesita disco, licencia y cifrado propios: decide el propietario (ADR-0012).

### Escalera de retirada

| Si falla… | Se pasa a… | Coste para el usuario |
|---|---|---|
| GPU-2 (P3/P4: la RTX no se reutiliza tras apagar la VM sin reiniciar el portátil) | La RTX se asigna como máximo una vez por arranque del portátil; volver a Eco tras jugar exige reiniciar el equipo | Como «Ultimate» hoy con G-Helper |
| GPU-3 (P2/P5: con vfio-pci la RTX no baja a consumo de Eco) | La RTX solo se enciende justo antes de arrancar la VM de juego y se apaga justo al pararla | Arranque del modo juego algo más lento |
| PWR-3 (Windows por software gasta demasiado) | Perfil de arranque nativo para batería, o F | Se pierde aislamiento del escritorio con batería |
| GPU-5 (P7: Looking Glass no da la latencia o la estabilidad) | Monitor externo por HDMI o USB-C derecho como forma principal de jugar virtualizado; Consola nativa para el panel | Jugar en el panel interno solo en Consola |
| G1/G3 (VFIO no aísla o la tapa y la suspensión no son fiables) | **F**: Windows nativo con Hyper-V; Work, AI y Vault en el sobremesa o el NAS a través del mismo broker | Se pierde la protección del escritorio local; se conserva la de credenciales y agentes |
| GPU-1 (conexión en caliente) | Nada: ya no está en el camino crítico. Si pasara, permitiría entrar en modo juego sin reiniciar Windows | — |

En todos los peldaños se conservan los mismos servicios: broker, Vault, aislamiento de agentes y API de hardware. Por eso se construyen primero.

## 6. Camino de confianza

- El compositor del anfitrión dibuja un **borde por dominio** y las ventanas de Work y Vault. Windows nunca recibe sus píxeles ni su teclado.
- **Tecla de atención (SAK):** combinación que el anfitrión intercepta antes de reenviar la entrada; abre el Centro de seguridad a pantalla completa. Candidata preferente: una tecla que llegue por ACPI/WMI al anfitrión (no existe para Windows en el modelo virtualizado) **[INF, verificar en Hito 1]**.
- Toda confirmación que cruza una frontera importante (firmar, exportar un fichero hacia arriba, entregar un USB, arrendar la RTX a un dominio distinto) se muestra en una superficie del anfitrión.
- En el perfil «Consola» no existe camino de confianza visual; por eso en ese perfil no arrancan Work ni Vault.

## 7. Componentes y contratos

| Componente | Proceso | Lenguaje | Privilegio | Responsabilidad |
|---|---|---|---|---|
| Core / Domain Manager / Resource Manager / Application Manager | `genesisd` | Rust | Usuario de servicio con acceso a libvirt | Estado deseado, admisión de recursos, transacciones, conciliación, catálogo de aplicaciones |
| Hardware Manager | `genesis-hwmgr` | Rust | Escritura solo en atributos sysfs de una lista cerrada (systemd: `ReadWritePaths`, sin capacidades) | Perfiles, ventiladores, potencia, batería, telemetría, encendido de la dGPU |
| Secure Broker | `genesis-broker` | Rust | Sin privilegios; escucha vsock | Identidad de invitados, validación, límites, auditoría, enrutado a los demás servicios |
| Display Manager + Security Center | `genesis-shell` | Compositor wlroots adaptado | Usuario de sesión del anfitrión | Panel, entrada, foco, bordes, SAK, confirmaciones |
| Update Engine / Image Manager / Recovery Engine | `genesis-update` | systemd-sysupdate + Rust | root acotado | Imágenes firmadas, A/B, restauración |
| Telemetry Engine | dentro de `genesisd` y `genesis-hwmgr` al principio | Rust | — | Métricas locales; nada sale del equipo |
| Windows Agent | servicio + aplicación de sesión | C# (.NET) | Servicio sin derechos de administrador en uso normal | Canal con el broker, lanzador, ventanas testigo, notificaciones |
| G-Helper Integration | fork de G-Helper con backend virtualizado | C# | Usuario | Misma interfaz; habla con el agente, que habla con el broker |
| Vault | servicio en el dominio Vault | Rust | Dentro de su VM | Firma SSH/Git, tokens de vida corta; nunca exporta claves |

Contratos (especificación detallada en los documentos citados):

| Id | Entre | Transporte | Autenticación | Especificación |
|---|---|---|---|---|
| C1 | Agente de Windows ↔ broker | virtio-vsock, tramas JSON con longitud | CID asignado por el anfitrión + token por arranque | `SECURE_BROKER.md` |
| C2 | Broker ↔ `genesis-hwmgr` | Socket Unix | `SO_PEERCRED`; el broker adjunta el dominio verificado | `HARDWARE_API.md` |
| C3 | Broker ↔ `genesisd` | Socket Unix | `SO_PEERCRED` | `DOMAIN_MANAGER.md` |
| C4 | `genesisd` ↔ libvirt | API de libvirt local | Socket del sistema | `DOMAIN_MANAGER.md` |
| C5 | `genesisd` ↔ `genesis-hwmgr` | Socket Unix | `SO_PEERCRED` | `GPU_SWITCHING.md` (arrendamiento de GPU) |
| C6 | `genesisd` ↔ `genesis-shell` | Socket Unix | `SO_PEERCRED` | `USER_EXPERIENCE.md` (confirmaciones, foco) |
| C7 | Dominio ↔ Vault | Mediado por el broker | Política por operación + confirmación en el anfitrión | `SECURE_BROKER.md` |
| C8 | G-Helper fork ↔ agente de Windows | Tubería con nombre local con ACL | Defensa en profundidad; la autoridad es el anfitrión | `GHELPER_INTEGRATION.md` |

Reglas transversales: denegar por defecto; esquemas versionados; tamaños acotados; identificadores de operación para idempotencia; ningún mensaje transporta órdenes de shell ni rutas arbitrarias.

## 8. Decisiones registradas

| ADR | Decisión | Estado |
|---|---|---|
| 0001 | Registrar decisiones como ADR y tener un único registro de estado | Aceptada |
| 0002 | Ubuntu 26.04 LTS clásico mínimo como base de laboratorio; imagen inmutable más adelante | Aceptada para laboratorio |
| 0003 | Rust para servicios del anfitrión; C# para Windows; Python solo para herramientas | Aceptada |
| 0004 | Un solo Windows en la fase 1 con dos perfiles de hardware; separación Personal/Gaming condicionada a GPU-2 y licencia | Aceptada (actualizada por 0011) |
| 0005 | vsock + tramas JSON acotadas + identidad asignada por el anfitrión | Aceptada |
| 0006 | Fork de G-Helper con dos backends y API semántica (no WMI en bruto) | Propuesta |
| 0007 | Sin ACS override, sin interrupciones inseguras, sin ocultar el hipervisor, sin desactivar VBS por defecto | Aceptada |
| 0008 | El anfitrión es el dueño por defecto del panel y de la entrada | Propuesta, pendiente de G2 y PWR-3 (Consola: ver 0012) |
| 0009 | Dos líneas de trabajo: servicios portables primero; ruta del portátil detrás de puertas | Aceptada |
| 0010 | Licencias del proyecto | **Pendiente de decisión del propietario** |
| 0011 | La RTX se asigna solo en frío; la conexión en caliente no está en el camino crítico | Aceptada (diseño) |
| 0012 | Perfil Consola = Windows nativo en arranque dual | Propuesta, **pendiente de decisión del propietario** |
