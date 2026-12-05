# Consolidación de las investigaciones previas (Hito 0)

Fecha: 4 de diciembre de 2026. Autor: responsable técnico del proyecto (Claude, sesión en el propio G14).

Este documento compara las investigaciones anteriores, revisa su evidencia y su código, y fija qué se reutiliza. Las decisiones resultantes viven en `docs/adr/` y la arquitectura vigente en `docs/ARCHITECTURE.md`. El estado de cada requisito está **solo** en `docs/PROJECT_STATUS.md`.

Etiquetas de evidencia (se mantienen las de la investigación A, que son las más útiles):

| Etiqueta | Significado |
|---|---|
| **[MED]** | Medido por nosotros en el hardware de referencia, con artefacto guardado en el repositorio |
| **[DOC]** | Documentación oficial o código fuente del proyecto citado |
| **[COM]** | Informe comunitario (foros, issues, wikis). Indicio, no garantía |
| **[INF]** | Inferencia propia a partir de lo anterior |
| **[PREV]** | Conocimiento previo no contrastado en esta sesión. Hipótesis |

## 1. Qué había realmente

El encargo habla de **dos** investigaciones. En `Descargas` hay **tres entregas distintas** y dos copias duplicadas (comprobado por SHA-256 y comparación byte a byte):

| Id | Archivo | Autoría declarada | Tamaño | Contenido |
|---|---|---|---|---|
| **A** | `g14-consola-entrega.zip` (= `_1.zip`, = los `.md` sueltos) | «Claude (Mythos 5.2)», noche 3→4 dic | 150 KB | 15 documentos, scripts de auditoría Linux y Windows, núcleo Python del orquestador con 30 pruebas |
| **B** | `G14-virtualizacion.zip` (= `(1).zip`) | Sin firma; se dirige a «Gerard» | 91 KB | 14 documentos, laboratorio en Node.js (política, análisis de fotogramas, 28 pruebas), inventario Linux, XML de dominio de laboratorio |
| **C** | `G14-Xbox-investigacion.zip` | Sin firma; «handoff para Claude» | 34 KB | 14 documentos breves y un `.wsb` de Windows Sandbox sin red |

Los originales se conservan sin modificar en `research/inputs/` con sus sumas en `research/inputs/SHA256SUMS.txt`. **Supuesto:** la «segunda investigación» del encargo es B, y C es un tercer informe menor. Si no es así, la consolidación no cambia: las tres se tratan igual.

## 2. Hechos medidos hoy que cambian el punto de partida

Esta sesión se ejecuta en el propio portátil. Con `tools/diagnostics/windows/Get-GenesisInventory.ps1` (solo lectura, sin elevar privilegios) se obtuvo `hardware/g14-ga403wp/inventory/2026-12-04-windows/`.

| Hecho | Valor medido | Qué corrige o confirma |
|---|---|---|
| Modelo y firmware | ROG Zephyrus G14 GA403WP, BIOS GA403WP.312 (22/09/2026) | Confirma B |
| Memoria | 4 × 8 GiB LPDDR5X-7500; **31,12 GiB utilizables** | Confirma B. Con este dato dos de los cuatro perfiles de A **no caben** |
| Topología de CPU | Windows clasifica 4 núcleos con `EfficiencyClass` 1 (procesadores lógicos 0–7, Zen 5) y 8 con clase 0 (8–23, Zen 5c); SMT en todos | Windows **sí** distingue núcleos en nativo. Hay que reproducirlo en el invitado (experimento E5) |
| Pantalla | Panel interno Samsung ATNA40CU05-0 (OLED), 2880 × 1800 a 120 Hz, servido ahora por la **Radeon 890M** | El MUX está en modo híbrido |
| RTX 5070 Laptop | `PCI\VEN_10DE&DEV_2D58` y su audio `DEV_22EB` **conocidos pero no presentes** | Con G-Helper en Eco la dGPU **desaparece del bus PCI**: apagado físico real, no ocultación |
| G-Helper | 0.291 en ejecución (winget); modo GPU Eco con cambio automático («Optimized»), curvas propias para **tres ventiladores** (CPU, GPU y «mid»), límites de potencia por modo, desfases de reloj de la RTX, barra Slash, OSD | Define qué funciones de G-Helper usa de verdad el propietario (ver `docs/GHELPER_INTEGRATION.md`) |
| Suspensión | Solo S0 de bajo consumo (Modern Standby) e hibernación. **S3 no existe en el firmware** | Confirma B. En Linux será `s2idle` |
| Windows | Windows 11 Pro **Insider Preview** 26340 (26H2), con módulos de **AtlasOS** | Ninguna investigación lo menciona. La línea base nativa no es un Windows de serie |
| Seguridad de Windows | VBS en ejecución con HVCI, System Guard Secure Launch y medición SMM; Secure Boot activo; **BitLocker desactivado en C:** | A daba por hecho BitLocker. Hoy un robo del portátil expone el disco |
| Licencia | Canal **RETAIL** para Windows Pro; la clave del firmware es Home OEM | Resuelve la duda de A: hay una licencia minorista que se puede mover a una VM. Una segunda instancia (Gaming separado) exige otra licencia |
| Disco | Un NVMe **Fanxiang S660 de 2 TB**, GPT, Windows ocupa todo (855 GB libres); **no hay partición de macOS** | A decía 1 TB con Windows y macOS: obsoleto |
| Virtualización ya instalada | Plataforma de máquina virtual activa (WSL2, Docker Desktop), VMware Workstation 26, VirtualBox 7.2; Hyper-V completo desactivado; Windows Sandbox desactivado | El Windows actual ya corre sobre el hipervisor de Microsoft (VBS) |
| Batería | A32-K55, capacidad a plena carga 66,7 Wh (la nominal no se pudo leer sin privilegios) | Línea base de salud de batería |
| Red | MediaTek MT7925 (Wi-Fi 7), Tailscale activo | Confirma A |

## 3. Comparación de arquitecturas

| Tema | A «Consola» | B «Virtualización» | C «Xbox» | Consolidación |
|---|---|---|---|---|
| Recomendación | Anfitrión Ubuntu compone el panel con la 890M; un Windows con la RTX por VFIO visto con Looking Glass; entornos sensibles como VMs Linux dibujadas por el anfitrión. «Modo Consola» con salida directa como perfil de arranque | Ubuntu Server con la Radeon y compositor; **Personal** Windows sin GPU física a pantalla completa; **Gaming** Windows aparte con la RTX; Work/AI en Linux | Dos etapas: **ya**, Windows nativo + Hyper-V/Sandbox; en paralelo, laboratorio Ubuntu/KVM con un único Windows | Ninguna es aprobable sin experimentos. Se mantienen como candidatas y se ordenan con criterios medibles (`docs/ARCHITECTURE.md` §4) |
| Personal y Gaming | Misma VM, de forma permanente | Separados cuando haya licencia | Una VM al principio | Una VM al principio; separación como **objetivo** condicionado al mismo mecanismo que exige la autonomía: soltar y apagar la RTX sin reiniciar el anfitrión (ADR-0004) |
| Dueño del panel | El anfitrión (seguro) o Windows en Modo Consola | El anfitrión | No decide | El anfitrión por defecto; salida directa solo como perfil explícito con entornos sensibles cerrados |
| Autonomía y RTX apagada | Acepta que «la RTX no se suelta» y que la autonomía será menor | No la trata a fondo | La menciona | **Requisito de aprobación** nuevo. Ninguna de las tres lo resuelve (§5) |
| G-Helper | «El agente sustituirá sus funciones» | No aparece | «No instalar asusctl» | **Requisito crítico** nuevo: fork con dos backends y API de hardware acotada (ADR-0006) |
| VBS/HVCI en el invitado | Desactivado en el perfil de juego | No decide | No desactivar protecciones | **No se desactiva por defecto.** Hoy el nativo corre con HVCI; se mide su coste y solo se cambia con justificación |
| Sistema base | Ubuntu 26.04 mínimo; mkosi + dm-verity + UKI + sysupdate | Ubuntu Server 26.04; Core o RAUC | Ubuntu soportado | Ubuntu 26.04 LTS clásico mínimo en laboratorio; la imagen inmutable se decide en el Hito 10 (ADR-0002) |
| Lenguaje del orquestador | Rust | Go o Rust | Go o Rust; nada de Python privilegiado | Rust (ADR-0003). Python solo para herramientas y pruebas |
| Canal entre dominios | vsock + token por arranque | vsock + credencial efímera; mTLS de respaldo | vsock no es autenticación | Coinciden. vsock + identidad por CID asignada por el anfitrión + token por arranque (ADR-0005) |
| Microentornos | Cloud Hypervisor o Firecracker | Firecracker tras validar | Más adelante | libvirt/QEMU primero por uniformidad; microVM cuando se mida el beneficio |
| Memoria | Perfiles sin medir sobre 32 GiB | 31 GiB, reserva de 8 GiB para el anfitrión | 16–20 GiB para Windows, 6–8 de margen | 31,12 GiB medidos. La reserva del anfitrión se medirá; el admisor rechaza lo que no cabe |
| Pruebas de aceptación | Puertas G1–G5 | Tres hitos físicos | Umbrales de rendimiento | Se fusionan en las puertas de `docs/MASTER_ROADMAP.md` |

## 4. Contradicciones y cómo se resuelven

1. **Personal/Gaming juntos o separados.** A los une por el fallo de reinicio de Blackwell; B los separa por seguridad. Ambos dependen del mismo hecho no medido: si la RTX puede soltarse y volver a usarse sin reiniciar el anfitrión. Se resuelve con el experimento GPU-2 (`docs/GPU_SWITCHING.md`), no por opinión.
2. **Salida directa frente a captura.** B prefiere salida directa y deja Looking Glass como alternativa; A prefiere captura por seguridad. Ambos tienen razón en su eje. Se mide el coste de la captura (puerta G2) y se ofrece la salida directa solo en un perfil donde no haya nada sensible abierto.
3. **VBS en el invitado.** A lo desactiva para jugar; el encargo prohíbe desactivarlo automáticamente. Prevalece el encargo.
4. **Reserva del anfitrión.** A 2,5 GiB, B 8 GiB. Ninguna medida. El admisor usa un valor configurable y la cifra se mide en el Hito 1.
5. **Estado del disco y del cifrado.** A describe un disco que ya no existe (1 TB con macOS) y da por hecho BitLocker. Se corrige con la medición.
6. **Licencia.** A no la conocía; B citaba la cláusula OEM; la medición dice canal minorista. Ver `docs/RISKS.md` R-LIC.

## 5. El hueco que ninguna resolvió: autonomía con la RTX apagada

Hoy el propietario usa Eco con cambio automático: con batería la RTX está físicamente fuera del bus y Windows se dibuja con la 890M **[MED]**. Las tres investigaciones dan a la 890M al anfitrión y la RTX a Windows. Entonces, con la RTX apagada, Windows **no tiene ninguna GPU** y se dibuja por software a 2880 × 1800 y 120 Hz, lo que cuesta CPU y, por tanto, batería **[INF]**. A lo admite («autonomía menor»), B lo esquiva y C lo evita con Windows nativo.

Es la incógnita que más condiciona la arquitectura y se convierte en el bloque de experimentos PWR (`docs/POWER_MANAGEMENT.md` §5): medir vatios de (a) Eco nativo, (b) invitado sin GPU con escritorio por software, (c) invitado con la RTX en reposo, (d) RTX en `vfio-pci` sin usar con D3cold. Si (b) y (c) superan claramente a (a), la arquitectura de anfitrión compositor no cumple la condición de autonomía y hay que elegir entre las alternativas de `docs/ARCHITECTURE.md` §5.

## 6. Revisión del código heredado

Las pruebas se ejecutaron en el G14 (Windows, sin virtualización implicada):

| Prototipo | Comando | Resultado |
|---|---|---|
| A `prototypes/consola` (Python) | `python -I -m unittest discover -s tests` con Python 3.12.10 | **30/30 correctas** |
| B `lab/selftest.cjs` (Node) | `node lab/selftest.cjs` con Node 24.19 | **28/28 correctas** |
| A y B, scripts de shell | `sh -n` | Sintaxis válida. No hay `shellcheck` en el equipo; no se ejecutaron en Linux |
| A `g14_audit_windows.ps1` | No ejecutado | Sustituido por `Get-GenesisInventory.ps1`, que cubre lo mismo sin exponer claves parciales y añade topología, G-Helper y dispositivos no presentes |
| B `live-domain.xml`, A `domain.py` | No validados contra el esquema de libvirt | No hay libvirt en Windows. Pendiente para el laboratorio Linux |
| C `Disposable-Offline.wsb` | No ejecutado | Windows Sandbox está desactivado en este equipo; activarlo cambia el sistema y requiere autorización |

Defectos y límites encontrados (ninguno invalida los prototipos como ideas; todos se corrigen en la reimplementación):

| Origen | Hallazgo | Tratamiento |
|---|---|---|
| A `broker._file_copy` | Hacia más confianza devuelve como destino la desechable y **pierde el destino final** del fichero | El broker nuevo modela el saneado como etapa intermedia que conserva el destino |
| A `broker._notify` | Las notificaciones de Trabajo se muestran **a través de Windows**, que es de confianza baja: fuga de información hacia abajo | Las notificaciones de dominios de confianza alta las muestra el anfitrión, no Windows |
| A `broker.TRUST` | Agente y Windows con la misma confianza: copiar ficheros de Windows a un agente solo pide confirmación | El flujo hacia agentes pasa por la misma regla de saneado |
| A `policy.PROFILES` | Con los 31,12 GiB medidos, `escritorio` deja 121 MiB de margen y `trabajo` igual: no caben | Perfiles recalculados en el orquestador nuevo a partir de la memoria medida |
| A `domain.py` | Topología de CPU plana: no distingue Zen 5 de Zen 5c; sin memoria compartida para Looking Glass; hugepages sin reserva previa | Se conserva como referencia de XML; E5 decide la topología |
| B `policy.cjs` | Estado solo en memoria, sin persistencia ni conciliación tras un fallo (que su propio documento exige); reserva fija de 8 GiB; Disposable y AI excluyentes sin justificación | El orquestador nuevo persiste la intención y concilia al arrancar |
| B `frames.cjs` | Calcula 1 % low como media del 1 % más lento; no da 0,1 % low; no lee CSV de PresentMon | Herramienta nueva con ambas definiciones y lectura de PresentMon |
| A y B inventario Linux | A es más completo; B evita datos personales | Se fusionan en `tools/diagnostics/linux/genesis-inventory.sh` |

## 7. Qué se reutiliza

| Pieza | Decisión |
|---|---|
| Convención de evidencia de A | Se adopta en todo el proyecto |
| Modelo de amenazas de A (activos, adversarios, escenarios) | Base de `docs/THREAT_MODEL.md`, ampliada con G-Helper, la API de hardware y la autonomía |
| Matriz de B «decisión / motivo / condición de aceptación» | Formato de las puertas de `docs/MASTER_ROADMAP.md` |
| Criterios de parada de B | Se adoptan literalmente como condiciones de parada del piloto físico |
| Umbrales de rendimiento de C (≥0,95 FPS medio, ≥0,90 1 % low, p99 ≤1,15× nativo) | Base de `docs/PERFORMANCE.md`, revisada por perfil |
| Política del broker de A y admisión de B | Reimplementadas en Rust con persistencia, pruebas y los defectos corregidos |
| XML de laboratorio de B | Se conserva como primer arranque de prueba |
| Plan de fijado de CPU de A | Se reimplementa con la topología medida |
| Scripts de A/B/C | Archivados en `research/inputs/`, sustituidos por `tools/diagnostics/` |

## 8. Qué queda sin resolver

No hay ninguna medición en Linux sobre el G14, ninguna prueba de VFIO, de suspensión con invitado ni de autonomía. Todo lo que dependa de eso está en estado **Investigado** o **Diseñado**, nunca **Probado**, en `docs/PROJECT_STATUS.md`.
