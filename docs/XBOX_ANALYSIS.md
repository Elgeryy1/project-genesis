# XBOX_ANALYSIS — la arquitectura de Xbox y qué se traslada a Genesis

El encargo toma Xbox Series X como inspiración principal (§1): varios entornos de ejecución, un sistema que reparte los recursos y una experiencia unificada en la que el usuario no sabe qué sistema ejecuta cada tarea. Este documento separa lo que Microsoft ha dicho de lo que viene de ingeniería inversa o de la prensa, y decide qué se copia.

Parte de `../research/inputs/A-g14-consola/g14-consola/XBOX_ANALYSIS.md`, `../research/inputs/B-g14-virtualizacion/XBOX_ANALYSIS.md`, `../research/inputs/C-g14-xbox-investigacion/XBOX_ANALYSIS.md` y `../research/findings/competitive-and-agents.md` §1.

Etiquetas: **[DOC]** fuente oficial o primaria; **[COM]** prensa, foros o ingeniería inversa de terceros; **[INF]** inferencia; **[PREV]** afirmado por las investigaciones previas sin verificar en esta revisión. «Verificado el 2026-12-04» indica que la página se abrió de nuevo para redactar este documento.

## 1. Lo que dice Microsoft

| Afirmación | Fuente | Evidencia |
|---|---|---|
| Xbox One ejecuta **tres máquinas virtuales**: un *host*, una *compartida* y una *exclusiva*. El trabajo del host es «set the other two up and manage resources between them». La compartida arranca al encender la consola; la exclusiva «gets the majority of the resources of the box». La palabra clave es «predictability» | Boyd Multerer (Microsoft) citado por Game Informer, 2013: https://gameinformer.com/b/news/archive/2013/05/21/microsoft-s-bold-os-approach | [COM]: cita directa de un directivo de Microsoft recogida por la prensa. Verificado el 2026-12-04 |
| Las apps UWP en Xbox comparten 2–4 núcleos y el 45 % de la GPU. Los juegos UWP tienen «4 exclusive and 2 shared CPU cores» y «full access to available GPU cycles». En primer plano, 1 GB para apps y 5 GB para juegos; en segundo plano, 128 MB, y los juegos se suspenden y terminan | Microsoft Learn: https://learn.microsoft.com/en-us/windows/uwp/xbox-apps/system-resource-allocation | [DOC]. Verificado el 2026-12-04. La página está archivada (fecha 2017) y describe el entorno UWP/Creators, **no** el de los títulos GDK |
| Series X: 16 GB GDDR6 con bus de 320 bits, 10 GB a 560 GB/s y 6 GB a 336 GB/s | Xbox Wire, 2020-03-16: https://news.xbox.com/en-us/2020/03/16/xbox-series-x-tech/ | [DOC]. Verificado. Son regiones de ancho de banda, no un reparto entre particiones; la página no dice cuánta memoria reserva el sistema |
| Quick Resume guarda el estado de varios juegos «directly in the system's SSD» y sobrevive a apagar, desenchufar y actualizar la consola | Misma página | [DOC]. Verificado. No describe el mecanismo interno |
| El reparto de 13,5 GB para juegos y 2,5 GB para el sistema en Series X | Prensa de 2020 (AnandTech, GamingBolt) | [COM]. No hay página oficial vigente con esa cifra |
| La seguridad de Xbox One parte de que «all data read from flash, the hard drive, and even DRAM cannot be trusted». La agenda de la charla incluye «Multi-VM», «Keys», «Secure Boot» y «Attestation» | Tony Chen (Microsoft), Platform Security Summit 2019: https://www.platformsecuritysummit.com/2019/speaker/chen/ | [DOC] resumen oficial. Verificado. El resumen no da detalles técnicos y no se ha visto el vídeo |
| Series X incluye HSP/Pluton como raíz de confianza, SHACK (claves que no salen del hardware) y SPLEAP contra la escalada de privilegios | Hot Chips 32, Microsoft: https://hc32.hotchips.org/assets/program/conference/day1/HotChips2020_GPU_Microsoft_Jeff_Andrews_v2.pdf | [DOC] por extractos: el PDF superó el límite de lectura |
| Las particiones de memoria son «fundamental components of the memory manager» del GDK | https://devdocs.xbox.com/build/console-features/memory | [DOC] solo en extractos; la página redirige |

**Terminología SRA/ERA.** A atribuye a Frank Savage (Build 2014) los nombres de las particiones: la compartida (SRA) contiene un Windows y la exclusiva (ERA) se levanta al lanzar un juego **[PREV]** (fuente secundaria: https://wccftech.com/xbox-one-architecture-explained-runs-windows-8-virtually-indistinguishable/). La wiki de ingeniería inversa usa «ERA VM» para el TitleOS de los juegos XDK **[COM]**. Este documento usa las siglas solo como nombres de la arquitectura de Xbox One. No describen Series X con certeza.

**Testimonio de Dave Cutler.** B cita la historia oral del Computer History Museum: tres VM, tablas de páginas anidadas, búferes compartidos y un ejemplo en el que un juego en primer plano recibía 6 de 8 núcleos y 4 al pasar al fondo **[PREV]** (https://archive.computerhistory.org/resources/access/text/2018/10/102717163-05-01-acc.pdf). Es un testimonio de Xbox One, no una tabla de reservas de Series X.

## 2. Lo que viene de ingeniería inversa o de la prensa

| Afirmación | Fuente | Evidencia |
|---|---|---|
| El hipervisor se llama «Hydra» y «is supposedly based on HyperV» | Xbox One Research Wiki, FAQ: https://xboxoneresearch.github.io/wiki/faq | [COM]. Verificado. La propia wiki dice «supposedly» |
| HostOS de «around a 90MB footprint»; SystemOS ejecuta el panel, la guía y las aplicaciones | Misma página | [COM]. Verificado |
| Los juegos GameCore usan «GameOS (once called GameCoreOS)»; los XDK, el TitleOS en la VM ERA | Misma página | [COM]. Verificado |
| `system.xvd` se monta en solo lectura desde la flash; ranuras de arranque A y B (y C para kits internos) | Misma página | [COM]. Verificado |
| Cada juego trae su propio SO fino, que se crea al lanzarlo y se destruye al salir | Multerer (Game Informer) y wiki | [COM] |
| Comunicación entre VM por el controlador XVIO con anillos en memoria compartida | A, a partir de la wiki | [PREV] |
| Raíz de confianza en el procesador de seguridad del SoC, claves por etapa, anti-rollback, juego recifrado en DRAM; objetivo de que un ataque cueste «más que 10 juegos» | Crónica de 3mdeb de la charla de Chen: https://blog.3mdeb.com/2019/2019-10-22-psec-2019/ | [COM] |
| 2026: primera brecha en la boot ROM del PSP de la Xbox One original por inyección de fallos de voltaje («Bliss») | Keysight: https://www.keysight.com/blogs/en/tech/nwvs/2026/05/27/security-highlight-breaking-the-unhackable-xbox-one | [COM] |
| «Hasta 5 juegos» en Quick Resume y unos 9 s por cambio | Prensa (TrueAchievements) | [COM], sin confirmar |
| Desde abril de 2026 se puede excluir un juego de Quick Resume | Xbox Wire: https://news.xbox.com/en-us/2026/04/30/april-xbox-update-2026/ | [PREV], citado por C |
| «NanoVisor» como nombre del hipervisor | Fuentes terciarias | Descartado por falta de fuente |

**Quick Resume como instantánea de VM.** Como cada juego vive en su partición con su propio SO, Quick Resume equivale en la práctica a guardar en el SSD el estado de memoria de una partición invitada **[INF]**. Microsoft nunca lo ha llamado así.

## 3. Lo que no se puede reproducir en un PC

- Un SoC a medida con procesador de seguridad, claves en fusibles por consola y una cadena de arranque firmada por un solo fabricante. En un portátil x86 hay TPM (fTPM en este equipo), Secure Boot y, en AMD, SME/SEV, pero sin control de una clave por VM en equipos cliente **[INF]**.
- Una GPU pensada para virtualizarse y un SDK que sabe en qué partición corre el juego. Las dGPU de portátil no tienen SR-IOV y el juego no sabe que está en una VM **[INF]**. La 890M tampoco tiene SR-IOV **[DOC]** (https://github.com/amd/MxGPU-Virtualization).
- Invitados que cooperan con el hipervisor. Aquí el invitado principal es un Windows de serie con un controlador NVIDIA que no está pensado para un portátil virtualizado **[INF]**.
- Hardware idéntico en todas las unidades. Genesis tendrá firmware OEM heterogéneo; por eso existen los perfiles de hardware (`configs/hardware/`).

## 4. El modelo de amenazas está invertido

En Xbox **el atacante es el propietario**: el diseño protege los juegos y el servicio frente a quien tiene la consola en la mano **[COM]** (3mdeb). En Genesis el propietario es a quien se protege. Los adversarios son el malware, los documentos hostiles, los agentes manipulados y el robo del portátil (encargo §11) **[INF]**.

Consecuencias:

- Lo que Xbox cierra frente al usuario (depuración, arranque de código propio), Genesis lo deja al propietario. El encargo y la GPLv3 de G-Helper (§6 «Installation Information») lo exigen **[DOC]** (`../research/findings/ghelper-asus-linux.md` §4.1).
- Lo que Xbox no necesita proteger, Genesis sí: credenciales, sesiones y proyectos del usuario dentro de los invitados. Por eso Genesis tiene la bóveda, el broker y el camino de confianza, que Xbox no tiene.

## 5. Qué se traslada y qué no

| Principio de Xbox | ¿Se traslada? | Cómo en Genesis | Referencia |
|---|---|---|---|
| Un host mínimo que reparte recursos y garantiza fronteras, y no ejecuta software del usuario | **Sí** | Management OS en Ubuntu mínimo; no ejecuta navegadores, juegos ni agentes | `ARCHITECTURE.md` §2, ADR-0002 |
| El entorno más expuesto no es el dueño de la plataforma | **Sí** | Windows *pide* (perfil, transición de GPU, abrir un fichero en otro dominio); decide el anfitrión | ADR-0005, ADR-0006, `HARDWARE_API.md` |
| Entorno exclusivo con la mayoría de los recursos para el juego | **Sí, con matices** | Perfil «Juego»: RTX por VFIO en frío, núcleos Zen 5 y memoria fija. No hay reasignación en caliente | ADR-0011, E5 |
| Entorno compartido siempre disponible | **Parcial** | Personal sin RTX siempre en marcha; Work, AI y Disposable bajo demanda. En Genesis el entorno compartido es Windows, el más expuesto | `ARCHITECTURE.md` §3 |
| Reserva fija y predecible («predictability») | **Sí** | Admisión de memoria en `genesis-core::admission`; pocos perfiles bien definidos en lugar de un planificador continuo | E6 |
| Un SO desechable por título | **Sí, para otros dominios** | Disposable y AI se construyen desde una imagen verificada en cada uso. No para Windows | SEC-R5, DOM-5, DOM-6 |
| Sistema en solo lectura con ranuras A/B | **Sí** | Imagen firmada con dm-verity, UKI y systemd-sysupdate o RAUC. Se decide en el Hito 10 | ADR-0002 |
| Canales entre VM estrechos y tipados | **Sí** | vsock con tramas JSON acotadas, esquema versionado e identidad asignada por el anfitrión | ADR-0005 |
| Quick Resume | **Parcial** | Instantánea y restauración para VM **sin** dispositivos asignados (Work, AI, Disposable). No para la VM con la RTX: libvirt rechaza `save`/`managedsave` con hostdev PCI **[DOC]** (https://bugzilla.redhat.com/show_bug.cgi?id=1942315) | ADR-0011 |
| El juego parece una aplicación más | **Parcial** | Entrar en modo juego reinicia la VM Windows en la fase 1 (E-UX1, objetivo < 45 s) | ADR-0004 |
| Raíz de confianza en el silicio y resistencia a ataques físicos | **No al nivel de Xbox** | Secure Boot, TPM 2.0 y cifrado con recuperación verificada. Un atacante con laboratorio gana | SEC-R8 |
| Arranque medido y atestación | **Parcial** | Arranque medido con TPM del anfitrión; sin atestación remota por ahora | `THREAT_MODEL.md` |

## 6. Lecciones que se copian

1. **Disciplina de recursos.** Pocos estados bien definidos (Eco, Personal, Juego, Consola) con transiciones transaccionales, mejor que un reparto «inteligente» continuo difícil de depurar.
2. **El host es pequeño y no confía en nadie.** Cada petición de un invitado se valida contra límites del anfitrión, como hace `genesis-hwmgr` con el perfil de hardware.
3. **Imagen inmutable con vuelta atrás.** Un arranque en frío devuelve el sistema a un estado conocido **[COM]** (3mdeb). En Genesis, la raíz A/B y los dominios desechables.
4. **Coste del ataque y renovabilidad.** Claves por etapa y anti-rollback: se aplica a las actualizaciones firmadas (SEC-R9).

## 7. Lo que no se copia

- **No se promete Quick Resume para el juego.** El estado de una GPU asignada por VFIO no se puede serializar en general **[DOC]** (https://www.qemu.org/docs/master/devel/migration/vfio.html).
- **No se imita un esquema de memoria propietario** ni se deducen sobrecargas del G14 a partir de la consola.
- **No se toma la «Xbox full screen experience» como prueba de rendimiento.** Microsoft dijo que devolvía unos 2 GB de memoria a los juegos **[COM]**, pero Notebookcheck no midió mejoras de FPS **[COM]**. Sirve como modelo de «modo juego» dentro del invitado Windows, no como cifra.
- **No se oculta el hipervisor.** Xbox es una plataforma cerrada con sus propios anti-trampas; Genesis corre juegos de terceros cuyos anti-trampas pueden rechazar las VM. Se documenta la incompatibilidad y se ofrece la alternativa legítima (ADR-0007, ADR-0012).

## 8. Dónde se rompe la analogía

- En Xbox el entorno exclusivo no guarda la identidad digital del usuario. En Genesis, Windows es a la vez lo que se ve, donde se juega (en la fase 1) y donde más malware llega. Por eso el camino de confianza vive en el anfitrión y no en Windows (ADR-0008).
- La variante más fiel a Xbox en un PC es Windows con Hyper-V como partición raíz (arquitectura F). Es el peldaño de retirada, no la arquitectura principal, porque deja a Windows como autoridad de seguridad (`ARCHITECTURE.md` §5).
- Xbox controla hardware, firmware, hipervisor e invitados. Genesis solo controla el anfitrión y su propio software.

## 9. Lagunas

- No se ha leído el PDF completo de Hot Chips 2020 ni se ha visto la charla de Tony Chen.
- No se ha verificado de nuevo la historia oral de Cutler ni la nota de abril de 2026 sobre Quick Resume.
- No hay documentación pública de Series X sobre el IPC entre particiones, la planificación de la GPU ni el mecanismo interno de Quick Resume. Ninguna decisión de Genesis depende de ellos.
