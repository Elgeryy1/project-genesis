# Project Genesis: análisis competitivo, aislamiento de agentes y diseño del Vault

**Fecha:** 2026-12-04
**Ámbito:** arquitectura de Xbox Series X|S, proyectos competidores y adyacentes, aislamiento de agentes de IA, diseño del Vault, defensas frente a la inyección de prompts y veredicto sobre si estamos reinventando algo.

## Convenciones de evidencia

| Etiqueta | Significado |
|---|---|
| **[DOC]** | Documentación oficial, código, ponencia o artículo primario. Lo he consultado en esta investigación. |
| **[COM]** | Fuente comunitaria o de terceros: prensa, foros, wikis de ingeniería inversa o blogs. |
| **[INF]** | Inferencia propia a partir de lo anterior. No lleva URL. |
| **[PREV]** | Conocimiento previo que no he vuelto a verificar en esta sesión. Lleva URL de referencia, pero conviene comprobarlo antes de tomar decisiones. |

Cuando una fuente oficial solo se ha podido leer en parte (un PDF demasiado grande, una página que redirige), lo indico.

---

## 0. Resumen ejecutivo

- **El aislamiento por dominios en un portátil ya está resuelto, y bien.** Lo resuelven Qubes OS, Ghaf, Spectrum, OpenXT (el repositorio principal está sin mantenimiento; ver la fila de OpenXT), SINA Workstation y HP Sure Click/Bromium. **Ninguno resuelve lo que hace distinto a Genesis:** Windows 11 como escritorio principal y transparente, con juegos sobre la GPU del portátil, gestión de energía de portátil y un dominio de agentes de IA de primera clase. [INF]
- **El precedente más parecido en gaming dentro de VM, Steam en ChromeOS (Borealis con crosvm y virtio-gpu/Venus), se canceló el 1 de enero de 2026.** Google alegó falta de hardware con GPU potente, poca base de usuarios y la mejor alternativa del juego en la nube. [COM] (https://chromeunboxed.com/google-officially-ends-support-for-steam-on-chromebooks/) Es una advertencia seria.
- **Bloqueante duro:** algunos anticheats de kernel rechazan explícitamente las VM. Riot Vanguard lo hace con los errores VAN 9100 y VAN 138. [DOC] (https://support.riotgames.com/en-us/riot/client/error-van-9100) Habrá juegos que no funcionen con Windows como invitado, por mucha calidad que tenga el passthrough.
- **Xbox:** la división en host, partición compartida y partición exclusiva con recursos reservados sí está atestiguada por Microsoft. El resto (NanoVisor, tamaños, detalle de Quick Resume) es sobre todo ingeniería inversa o prensa. Lo transferible es la *disciplina*: imagen de sistema inmutable y firmada, reserva fija de recursos y "predictibilidad". El hardware no es transferible.
- **Vault recomendado:** una microVM sin red que guarda claves en TPM o FIDO2. Expone por vsock *operaciones* (firmar, autenticar SSH, acuñar un token de GitHub de una hora) en lugar de secretos, con una política por dominio al estilo qrexec, confirmación en una ruta de UI de confianza que controla el host, y sustitución de credenciales en el proxy de salida. El dominio del agente solo ve marcadores. Detalle en la §3.

---

## 1. Arquitectura del SO de Xbox Series X|S

### 1.1 Lo que Microsoft ha dicho oficialmente

1. **Modelo de tres entornos (Xbox One, 2013), descrito por Microsoft.** Boyd Multerer, director de desarrollo de Xbox, habló de "tres máquinas virtuales": un *host* cuyo trabajo es "set the other two up and manage resources between them", un lado *compartido* que arranca con la consola y persiste para las apps, y un lado *exclusivo* que "gets the majority of the resources of the box". Cada juego trae su propio SO "muy fino", que se destruye y se vuelve a crear al cambiar de juego. Palabra clave: "predictability". [COM] Son citas directas de Microsoft recogidas por la prensa. (https://gameinformer.com/b/news/archive/2013/05/21/microsoft-s-bold-os-approach) Microsoft también lo presentó en Xbox Wire (Marc Whitten). [PREV] (https://news.xbox.com/en-us/?p=11109)
2. **Reserva de recursos (documento oficial, aplicable también a Series X|S).** En modo UWP, los juegos tienen "4 exclusive and 2 shared CPU cores" y "full access to available GPU cycles". Las apps comparten entre 2 y 4 núcleos y "45% of the GPU". Memoria en primer plano: apps 1 GB y juegos UWP 5 GB. En segundo plano, 128 MB. Los juegos en segundo plano se suspenden y terminan. [DOC] (https://learn.microsoft.com/en-us/windows/uwp/xbox-apps/system-resource-allocation) Ojo: describe el entorno UWP/Creators, no el de los títulos GDK nativos.
3. **Memoria en Series X.** De 16 GB, 13,5 GB son para juegos (10 GB "GPU optimal" y 3,5 GB estándar) y 2,5 GB para el SO. [COM] (https://www.anandtech.com/show/16217/the-xbox-series-x-review-ushering-in-next-gen/3 ; https://gamingbolt.com/15-xbox-series-x-and-ps5-tech-details-that-the-layman-gamer-probably-doesnt-care-about/6) Microsoft lo comunicó en 2020 a través de Digital Foundry. No he encontrado una página oficial vigente que lo recoja.
4. **GDK y particiones de memoria.** La documentación pública de Xbox dice que las "memory partitions are fundamental components of the memory manager" y que `XMemVirtualAlloc` sustituye a los flags `MEM_TITLE`, `MEM_GRAPHICS` y `MEM_TOOL` del "Xbox One ERA". [DOC] (https://devdocs.xbox.com/build/console-features/memory) La página ahora redirige a docs.xbox.com y solo la he visto en extractos.
5. **Quick Resume.** Glosario oficial: "Quick Resume enables players to seamlessly switch between multiple titles and resume instantly from where you last left off", gracias a la Xbox Velocity Architecture (SSD NVMe propio, bloque de descompresión hardware, DirectStorage y SFS). [DOC] (https://news.xbox.com/news/xbox-series-x-glossary) El texto técnico de Microsoft de marzo de 2020 dice que Quick Resume "will quickly write the active contents of the game's memory to storage". [COM] Es texto de Microsoft reproducido por la prensa. (https://www.gematsu.com/2020/03/xbox-series-x-technology-overview-glossary-and-loading-times-and-quick-resume-tech-demo-videos)
6. **Seguridad en Hot Chips 32 (2020).** La presentación de Microsoft enumera "HSP/Pluton RoT, SHACK" y "SPLEAP", este último como hardware para impedir escaladas de privilegio. [DOC] (https://hc32.hotchips.org/assets/program/conference/day1/HotChips2020_GPU_Microsoft_Jeff_Andrews_v2.pdf) El PDF supera el límite de lectura, así que lo cito por extractos. Las notas de AnandTech recogen además una diapositiva "Main title OS vs system OS". [COM] (https://anandtech.com/show/15994) Pluton se llevó después a los PC con Intel, AMD y Qualcomm. [COM] (https://www.tomshardware.com/news/microsoft-pluton-processor-intel-adopt-amd-security-approach)

### 1.2 Lo que viene de ingeniería inversa o especulación

- **"Hydra"/NanoVisor**, supuestamente derivado de Hyper-V. HostOS de unos 90 MB. SystemOS (dashboard y apps) y GameOS (antes GameCoreOS) como VM. El sistema va en archivos XVD de solo lectura y hay bootslots A/B. [COM] (https://xboxoneresearch.github.io/wiki/faq) La propia wiki usa "supposedly" y no cita fuentes oficiales.
- Las cifras de "hasta 5 juegos en Quick Resume" y "unos 9 s por cambio" vienen de la prensa y no están confirmadas. [COM] (https://www.trueachievements.com/news/xbox-quick-resume-guide)
- **Inferencia:** como cada juego vive en su propia partición con un SO propio, Quick Resume equivale en la práctica a *serializar a SSD el estado de memoria de una partición invitada*. Es decir, un snapshot de VM más el estado de GPU que el SO del título sabe restaurar. Microsoft nunca lo ha llamado "snapshot de VM". [INF]

### 1.3 Tony Chen y la seguridad de Xbox

- **"Guarding Against Physical Attacks: The Xbox One Story"** se presentó en BlueHat Seattle 2019 y en Platform Security Summit 2019, no en Black Hat. Se parte de que "all data read from flash, the hard drive, and even DRAM cannot be trusted". [COM] Es el resumen del vídeo. (https://xboxoneresearch.github.io/wiki/_files/bluehat-2019-the-xbox-one-story/source.txt)
- Según la crónica de 3mdeb, **el atacante es el propietario**. Solo se confía en el SoC. Un procesador de seguridad aplica revocación por fusibles, anti-rollback y arranque medido con registros tipo PCR. Cada etapa tiene su clave y la pierde al terminar. El juego se descifra en la CPU y se vuelve a cifrar en DRAM con otra clave. El SO tiene una parte de solo lectura verificada (XVD) y otra de lectura y escritura que arranca vacía, de modo que un arranque en frío devuelve el sistema a un estado de confianza. Objetivo económico: que un ataque cueste "más que 10 juegos" (unos 600 $). [COM] (https://blog.3mdeb.com/2019/2019-10-22-psec-2019/)
- **Series X (2020)** añade HSP/Pluton, SHACK (claves que no salen del hardware) y SPLEAP. [DOC] Hot Chips, en extractos.
- **2026:** Markus Gaasedelen presentó en RE//verse 2026 "Bliss", una doble inyección de fallos por voltaje contra la boot ROM del PSP de la **Xbox One original**. Es la primera brecha a ese nivel en unos 12 años y no se puede parchear. [COM] (https://www.keysight.com/blogs/en/tech/nwvs/2026/05/27/security-highlight-breaking-the-unhackable-xbox-one) Lección: incluso con el mejor diseño, la raíz de confianza física cae con presupuesto y tiempo suficientes.

### 1.4 Qué se puede llevar a un portátil y qué no

| Transferible | No transferible, o al revés |
|---|---|
| Un host mínimo cuyo único trabajo es repartir y garantizar fronteras ("the host is here to guarantee the boundaries"). [COM] | **El modelo de amenaza está invertido.** En Xbox el propietario es el atacante. En Genesis el propietario es a quien se protege, y los atacantes son el malware, los agentes comprometidos y el contenido hostil. [INF] |
| Reserva fija y predecible para el dominio de juego: núcleos aislados y pinning, hugepages y GPU entera. Equivale a `isolcpus`/cgroups más vCPU pinning en KVM. [INF] | Un SoC propio con cifrado de memoria por partición, claves fusionadas y SHACK. En portátiles x86 solo hay TPM/Pluton, SME/SEV (AMD) o TME (Intel), sin control sobre la clave por VM en cliente. [INF] |
| Imagen de sistema inmutable y firmada con A/B y una capa de escritura que empieza vacía. Equivale a UKI + dm-verity + systemd-sysupdate (§2.6). [INF] | Una GPU diseñada para virtualizarse, con colas virtualizadas, sobre la que los juegos se programan con un SDK que conoce la partición. Las dGPU de portátil (NVIDIA/AMD de consumo) no traen SR-IOV, y el juego no sabe que está en una VM. [INF] |
| Un "Quick Resume" de dominios: snapshot y restauración de VM a NVMe. QEMU y Cloud Hypervisor lo admiten para VM sin dispositivos VFIO. [INF] | Quick Resume con una **GPU en passthrough**: el estado de una dGPU asignada por VFIO no se puede serializar de forma general. CH v54 añade migración en vivo de VFIO, pero para servidores y dispositivos concretos. [COM] (https://phoronix.com/news/Cloud-Hypervisor-54) |
| Separar "title OS" y "system OS": el SO del juego no es el SO de las apps ni del sistema. | Windows 11 no es un "Game OS fino". Es un SO de propósito general, con su propio Hyper-V/VBS, actualizaciones y telemetría. [INF] |
| Pensar en el coste del ataque y en la renovabilidad: claves por etapa y anti-rollback. | La cadena de suministro cerrada con un único SKU. Genesis tendrá que soportar firmware OEM heterogéneo. [INF] |

**Referencia moderna dentro de Windows:** la "Xbox full screen experience" de la ROG Xbox Ally desactiva el escritorio y procesos en segundo plano. Microsoft dijo que devolvía "about 2GB" de memoria a los juegos. [COM] (https://www.techradar.com/computing/gaming-pcs/microsofts-rog-xbox-ally-will-feature-a-new-xbox-full-screen-experience-to-finally-rival-the-steam-decks-ease-of-use-and-more-windows-11-gaming-handhelds-will-get-it-too) Notebookcheck no midió ganancias de rendimiento. [COM] (https://www.notebookcheck.net/Microsoft-s-new-Xbox-full-screen-experience-does-not-improve-the-gaming-performance.1141838.0.html) Es útil como modelo de "modo juego" dentro del invitado Windows.

---

## 2. Proyectos competidores y adyacentes

### 2.1 Tabla resumen

| Proyecto | Qué resuelve | Qué no resuelve | Madurez y actividad en 2026 | Licencia | Piezas reutilizables |
|---|---|---|---|---|---|
| **Qubes OS** | Aislamiento por VM sobre Xen, GUI aislada, qrexec con política, disposables, split-gpg/ssh | Juegos y 3D en VM, Windows como escritorio principal, gestión de energía fina, UX transparente | 4.3.0 (21-12-2025), 4.3.1 (11-06-2026), 4.3.2-rc1 (sep. 2026) [DOC] | GPLv2 [PREV] | Modelo de política qrexec, split-gpg2, diseño de sys-gui y sys-net, preloaded disposables |
| **Ghaf (TII)** | Portátil compartimentado sobre NixOS y KVM: net-vm, gui-vm, app-VMs, givc (gRPC), A/B | Gaming, Windows como principal (solo un escenario con QEMU), madurez en x86 | Versiones mensuales 26.02 a 26.06 [DOC] | Apache-2.0 [PREV] | givc (Rust/Go), módulos NixOS de VM, net-vm, waypipe sobre vsock, A/B por volúmenes |
| **Spectrum OS** | Compartimentación con Cloud Hypervisor y crosvm, virtio-gpu, Wayland | Producto acabado, Windows, gaming | Activo en las listas de correo en 2026 (CH 52, COSMIC) [COM] | EUPL-1.2+ [PREV] | Parches de virtio-gpu para Cloud Hypervisor, sandboxing de los VMM |
| **OpenXT** | Cliente Xen con Windows invitado (origen gubernamental) | Mantenimiento | El README del repositorio `OpenXT/openxt` dice "UNMAINTAINED!!!" [DOC]; `bordel` y `xenclient-oe` tienen cambios en 2026 según la API de GitHub (revisión del 2026-12-04) [COM] | (no indicada en la página) | Lecciones históricas |
| **ChromeOS crosvm + Crostini/Borealis** | VMM en Rust con sandbox por dispositivo, Sommelier, Steam en VM con virtio-gpu/Venus | Continuidad: Steam se canceló el 1-1-2026 [COM] | crosvm activo; Borealis discontinuado | BSD-3 (crosvm) [PREV] | crosvm, Venus, Sommelier, gfxstream |
| **Windows Hyper-V / Sandbox** | VM y sandbox desechable de Windows (`.wsb`, vGPU, sin red opcional) | Host Linux; GPU-P solo con host Windows Server 2025 [DOC] | Activo | Propietaria | Ideas: `.wsb` declarativo, sandbox desechable |
| **MDAG** | Edge y Office en contenedor Hyper-V | Ya no existe: retirado de Windows 11 24H2; Edge 154 deja de soportarlo [COM] | Retirado | Propietaria | Lección: Microsoft lo abandonó por fricción en la UX |
| **Windows 365 Link** | Dispositivo que arranca directamente en un Cloud PC, Windows CPC bloqueado | Trabajo offline, gaming local | GA desde abril de 2025, 20 países [COM] | Propietaria | Patrón "host mínimo y bloqueado, el escritorio real está en otro sitio" |
| **HP Sure Click / Bromium** | Una micro-VM por tarea (pestaña, adjunto) en Windows | Host no Windows, aislamiento por dominios completos | Producto comercial (HP Wolf) [COM] | Propietaria | Patrón de desechables por tarea |
| **SINA Workstation S** | Portátil con Windows y Linux invitados aislados sobre un SO de seguridad, varios dominios en paralelo | Gaming, consumo | Comercial, homologado (RESTRINGIDO) [DOC] | Propietaria | Es el análogo comercial más cercano en arquitectura |
| **Edera** | Hipervisor tipo 1 en Rust sobre Xen (y KVM desde 2026) para contenedores y GPU | Escritorio | Comercial, orientado a servidor [DOC] | krata open source [PREV] | Zonas de driver de GPU aisladas |
| **Inmutables** (Fedora Atomic/bootc, Ubuntu Core 26, SteamOS, ParticleOS/mkosi) | Imagen atómica firmada, A/B, rollback | Aislamiento por dominios | Fedora 44 con imágenes selladas; Ubuntu Core Desktop apunta a 28.04 [COM] | Libres | mkosi, systemd-sysupdate, UKI, dm-verity, IPE |
| **Virtualización de escritorio** (VMware, Parallels, WinApps, WinBoat) | Apps de Windows integradas por RDP RemoteApp | Seguridad por dominios, gaming | WinBoat 0.9, "WIP" [COM] | WinBoat MIT [COM]; WinApps: AGPL-3.0 para el código nuevo y «All Rights Reserved» para el original (revisión del 2026-12-04) [COM] | Integración de ventanas por RemoteApp |
| **Passthrough de GPU** (Looking Glass, VFIO, supergfxctl) | Juegos casi nativos en un Windows invitado con dGPU | Portátiles muxless, anticheat, suspensión | Looking Glass B7 [DOC] | GPL-2.0 [PREV] | KVMFR/DMABUF, guía VFIO de asus-linux |
| **VMM de microVM** (Firecracker, Cloud Hypervisor, Kata, microvm.nix, libkrun, crosvm) | VM ligeras para desechables y agentes | GUI y gaming (salvo crosvm y QEMU) | CH v55 (20-11-2026), Kata 4.0 (22-07-2026) [COM] | Apache-2.0 / BSD [PREV] | Todo el plano de microVM |
| **Sandboxes de agentes** | Ejecución aislada de agentes | Aislamiento de escritorio | Mercado muy activo | Varias | Patrones de proxy de salida e inyección de credenciales |

### 2.2 Qubes OS

- **Versión actual:** 4.3.0, publicada el 21-12-2025: dom0 en Fedora 41, Xen 4.19, preloaded disposables, New Devices API y "Qubes Windows Tools reintroduced with improved features". [DOC] (https://www.qubes-os.org/news/2025/12/21/qubes-os-4-3-0-has-been-released/) La 4.3.1 salió el 11-06-2026 con la plantilla de Fedora 43, y la 4.2 llegó al final de soporte el 21-06-2026. [DOC] (https://qubes-os.org/news/2026/06/11/qubes-os-4-3-1-has-been-released/) Hay un anuncio de 4.3.2-rc1 en septiembre que no he verificado. [COM] (https://groups.google.com/g/qubes-announce)
- **Soporte de Windows (QWT):** la documentación de R4.3 permite integrar Windows 7, 10 y 11 como Standalone, Template o AppVM, pero "only the emulated SVGA GPU is supported (although there have been reports on working GPU passthrough)". [DOC] (https://doc.qubes-os.org/en/r4.3/user/templates/windows/qubes-windows-tools.html ; https://current-qubes-docrtd.readthedocs.io/en/latest/user/templates/windows/qubes-windows-tools.html) El modo seamless en Windows 11 está en duda según el foro. [COM] (https://forum.qubes-os.org/t/qubes-windows-tools-for-qubes-4-3-0/40542)
- **Postura sobre la GPU:** sys-gui-gpu sirve para sacar la GPU y la GUI de dom0, no para dar 3D a los qubes. El passthrough de GPU es "low priority" y desaconsejado por seguridad. [COM] (https://forum.qubes-os.org/t/qubesos-gpu-passthrough/18477 ; https://groups.google.com/g/qubes-devel/c/MeLYpHyLRHQ) Hay debate sobre SR-IOV en Intel Xe2 y sobre native contexts. [COM] (https://groups.google.com/g/qubes-devel/c/7qDzq5c-iK4/m/O6wvfQZTAgAJ)
- **GUI aislada:** el demonio de GUI pinta las ventanas con bordes de color por dominio y no permite que una VM lea los píxeles de otra. qrexec es RPC entre VM con una política central en dom0 (allow, deny, ask, con un destino forzado). [PREV] (https://doc.qubes-os.org/en/latest/developer/services/qrexec.html)
- **Para Genesis:** Qubes es la referencia conceptual del Vault, de qrexec y de los desechables. Su postura sobre la GPU es la contraria a la nuestra. Xen y dom0 no encajan con un host KVM, pero el *modelo de política* se puede portar. [INF]

### 2.3 Ghaf (TII)

- Es un framework de virtualización de borde sobre NixOS y KVM con net-vm, gui-vm, admin-vm y app-VMs. **givc** es "a set of services for administering and controlling virtual machines, their services, and applications", en Rust y Go sobre gRPC. [DOC] (https://ghaf.tii.ae/givc/overview/ ; https://github.com/tiiuae/ghaf-givc)
- **Estado en 2026:** versiones mensuales. La 26.03.1 añade "volume-based A/B updates", una política dinámica vía givc, una revisión a fondo de waypipe y el escritorio COSMIC, y da soporte a X1 Carbon Gen10-13, T14 AMD, Dell Latitude, Alienware M18 y System76. Problemas conocidos: pantalla negra al abrir la tapa y YubiKey o huella sin funcionar en X1. [DOC] (https://ghaf.tii.ae/ghaf/releases/ghaf-26031) La 26.05.1 solo soporta Jetson Orin. [DOC] (https://ghaf.tii.ae/ghaf/releases/ghaf-26051/)
- **Funciones:** la tabla de funciones marca la GUI VM como 🚧 (implementada en X1) y waypipe sobre vsock "for test and demo purpose only". Esa tabla puede estar desfasada respecto a las versiones de 2026. [DOC] (https://ghaf.tii.ae/ghaf/overview/features/) La ADR de net-vm figura como "proposed". [DOC] (https://ghaf.tii.ae/ghaf/overview/arch/adr/netvm/)
- **Windows:** solo existe el escenario "Running Windows 11 in VM on Ghaf" con QEMU desde un lanzador en Weston. No es un dominio principal. [DOC] (https://ghaf.tii.ae/ghaf/scenarios/run_win_vm/)
- **Para Genesis:** es el proyecto abierto con la *topología* más parecida (host KVM con net-vm, gui-vm y app-VMs en un portátil) y una licencia permisiva. givc y los módulos NixOS son la mejor pieza de "plano de control" que se puede estudiar o reutilizar. [INF]

### 2.4 Spectrum OS

- Desarrollo activo en las listas: sandboxing de Cloud Hypervisor, crosvm y virtiofsd (finales de 2025), actualización a Cloud Hypervisor 52 (junio de 2026) y COSMIC "almost ready" (julio de 2026). Alyssa Ross mantiene parches que llevan virtio-gpu de crosvm a Cloud Hypervisor. [COM] (https://inbox.spectrum-os.org/spectrum-devel/20251203-sandbox-v3-0-f16ae06a251e@gmail.com ; https://inbox.spectrum-os.org/spectrum-devel/87bjk8kney.fsf@alyssa.is)
- **Para Genesis:** su trabajo en virtio-gpu sobre Cloud Hypervisor y en el sandboxing de los VMM es directamente útil si elegimos Cloud Hypervisor como VMM de los dominios ligeros. [INF]

### 2.5 ChromeOS: crosvm, Crostini y Borealis

- Borealis es una VM de Arch Linux sobre crosvm y KVM con dispositivos virtio paravirtualizados. Steam funcionaba dentro de ella con virtio-gpu y **Venus** (Vulkan virtualizado), que se distribuye en Chromebooks con Steam desde mayo de 2022. [DOC] (https://chromeos.dev/en/posts/bringing-steam-to-chromeos ; https://chromeos.dev/en/posts/improving-vulkan-availability-with-venus)
- **Steam en Chromebook se canceló el 1-1-2026.** Motivos: falta de dispositivos con GPU potente, pocos usuarios y que GeForce NOW ofrece "a far superior experience". [COM] (https://chromeunboxed.com/google-officially-ends-support-for-steam-on-chromebooks/)
- **Para Genesis:** crosvm (sandbox por dispositivo, Sommelier) y Venus/gfxstream son reutilizables. Lo más valioso es la lección: el gaming dentro de VM con GPU paravirtualizada no alcanzó la calidad ni el mercado necesarios. Genesis tiene que apostar por la GPU *asignada* (VFIO) al dominio Windows, no por la paravirtualizada. [INF]

### 2.6 Windows: Hyper-V, Sandbox, MDAG y Windows 365 Link

- **Windows Sandbox:** un kernel separado sobre el hipervisor de Microsoft, configurable en XML `.wsb` (vGPU, red, carpetas, memoria). La red está activa por defecto. [DOC] (https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-configure-using-wsb-file)
- **MDAG está retirado:** se eliminó en Windows 11 24H2. Edge retira el soporte de MDAG y WIP a finales de septiembre de 2026 (MC1459132) y deja de funcionar a partir de Edge 154. Microsoft recomienda Windows Sandbox o AVD como alternativa. [COM] (https://techcommunity.microsoft.com/blog/coreinfrastructureandsecurityblog/-/4395724 ; https://mc.merill.net/message/MC1459132 ; https://windowsreport.com/microsoft-gives-edge-users-a-deadline-to-replace-mdag-and-wip/)
- **GPU-P en Hyper-V:** "the host computer has to run Windows Server 2025 or a newer version". DDA y GPU-P no están soportados en hardware de escritorio ni en Windows 10/11 como host. [DOC] (https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues)
- **Windows 365 Link:** GA en abril de 2025 por 349,99 $. Usa un "small, locked-down operating system, Windows CPC" sin datos ni apps locales y sin administrador local. Hay un equipo de ASUS previsto para el tercer trimestre de 2026. [COM] (https://redmondmag.com/articles/2025/04/03/cloud-pc-designed-for-windows-365-now-available.aspx ; https://techcommunity.microsoft.com/blog/windows-itpro-blog/windows-365-link-the-first-cloud-pc-device-for-windows-365/4302687)
- **Para Genesis:** Microsoft retiró la contenedorización por aplicación (MDAG) y apuesta por un host mínimo cuyo escritorio está en otro sitio (Windows 365 Link/CPC). Genesis es la variante *local* de este segundo patrón. [INF]

### 2.7 Bromium / HP Sure Click y SINA

- **HP Sure Click:** el Microvisor crea una micro-VM por tarea (enlace, adjunto o app) y la desecha al cerrar. Se basa en virtualización x86 con MAC por tarea y es de origen Xen. [COM] (https://en.wikipedia.org/wiki/Bromium ; https://intelligentcio.com/wp-content/uploads/sites/20/2021/08/HP_Sure_Click_Enterprise_WP.pdf)
- **SINA Workstation S (secunet):** los invitados Windows y Linux se ejecutan virtualizados sobre el "SINA security operating system". Puede haber varios puestos en paralelo de dominios de seguridad distintos, y ni Windows ni el malware acceden directamente al hardware. El host controla los periféricos y el arranque firmado. [DOC] (https://www.secunet.com/en/loesungen/sina-workstation-s ; https://www.secunet.com/fileadmin/user_upload/02_Downloads/Produkt-_und_Serviceseiten_Brosch%C3%BCren_und_Factsheets/SINA_Produkte/Technische_Info/Factsheets_Englisch/SINA_Workstation_S_Factsheet_EN.pdf)
- **Para Genesis:** SINA demuestra que *Windows invitado sobre un host endurecido en un portátil* ya es un producto en el mercado gubernamental. Lo que no tiene es gaming ni una UX de consumo. [INF]

### 2.8 Edera y otros tipo 1

- **Edera:** Xen con la mayor parte de la pila reescrita en Rust. Aísla los drivers de GPU en "zonas". Tiene backend KVM en early access con objetivo en verano de 2026 (hay versiones contradictorias). El foco es Kubernetes e IA, no el escritorio. [DOC] (https://docs.edera.dev/overview/ ; https://arxiv.org/html/2501.04580v2 ; https://thenewstack.io/edera-adds-kvm-support/)
- **Cyberus:** documentó Windows 11 sobre Cloud Hypervisor, sin TPM (`--tpm` provocaba un pánico) y sin gráficos ("Cloud Hypervisor does not have graphical support yet"). Se accede por RDP. [DOC] (https://cyberus-technology.de/en/articles/windows-11-on-chv/)

### 2.9 SO inmutables

- **Fedora Atomic:** Fedora 44 trae imágenes de contenedor *selladas* de los Atomic Desktops con UKI y systemd-boot, y hay una propuesta para construirlas con Konflux en Fedora 46. [COM] (https://www.theregister.com/2026/04/29/fedora_44_countless_versions/ ; https://www.fedoraproject.org/wiki/Changes/BuildAtomicDesktopsWithKonflux)
- **Ubuntu:** Ubuntu Core 26 (mayo de 2026) está orientado a IoT. **Core Desktop** apunta a 28.04, con la ambición de ser la opción por defecto en 30.04. [DOC] (https://ubuntu.com/blog/canonical-launches-ubuntu-core-26) [COM] (https://theregister.com/os-platforms/2026/11/20/ubuntu-core-desktop-targets-2804-debut-with-default-status-in-its-sights/5310837) **Consecuencia:** un "Ubuntu endurecido e inmutable" como host *no existe aún de serie*. Habrá que construirlo con mkosi/systemd o con Core sin escritorio. [INF]
- **SteamOS:** esquema A/B con imágenes atómicas aplicadas con RAUC y casync. [DOC] (https://www.collabora.com/news-and-blog/news-and-events/steamos-3-6-how-the-steam-deck-atomic-updates-are-improving.html) La 3.8 añade soporte para Steam Machine y dGPU. [COM] (https://www.gamingonlinux.com/2026/03/steamos-3-8-0-preview-brings-initial-steam-machine-support-and-improvements-for-many-handhelds/page=1/)
- **ParticleOS/mkosi/systemd-sysupdate:** el SO se construye con mkosi y se actualiza con systemd-sysupdate. Usa UEFI Secure Boot, dm-verity e IPE, con bases Arch o Fedora, y la filosofía es "assemble, configure and sign their own image". [DOC] (https://github.com/systemd/particleos ; https://fosdem.org/2026/events/attachments/DVVAV9-particle-os-from-trad-distro-to-immutable-image/slides/267652/fosdem_20_tcaoshr.pdf)
- **NixOS:** es la base de Ghaf y microvm.nix y permite declarar host y VM en un solo repositorio. [DOC] (https://github.com/microvm-nix/microvm.nix)
- **Para Genesis:** el host de Genesis debería ser una imagen sellada (UKI + dm-verity) con A/B (systemd-sysupdate o RAUC). Es el equivalente directo del XVD de solo lectura de Xbox. [INF]

### 2.10 Virtualización de escritorio

- **VMware Workstation Pro** es gratuito para todo uso desde finales de 2024. [PREV] (https://blogs.vmware.com/workstation/) **Parallels** solo existe en Mac y con Windows on Arm. [PREV] (https://www.parallels.com/) Ninguno de los dos da aislamiento por dominios ni GPU real.
- **WinBoat:** Windows en una VM dentro de un contenedor, apps presentadas con FreeRDP y RemoteApp. Está marcado como "Work in Progress" y en la prueba de The Register la instalación llevó más de un día. [COM] (https://github.com/winboat-org/winboat ; https://www.theregister.com/2026/02/14/winapps_and_winboat/) **WinApps** sigue el mismo enfoque con libvirt. [PREV] (https://github.com/winapps-org/winapps)
- **Para Genesis:** RemoteApp/RDP sirve para *ventanas de apps Windows en otros contextos*, no para el escritorio principal ni para juegos. [INF]

### 2.11 Passthrough de GPU

- **Looking Glass B7:** recomienda KVMFR/DMABUF ("allowing DMA GPU transfers"). Hay problemas de compilación con kernels recientes. [DOC] (https://looking-glass.io/docs/B7/ivshmem_kvmfr ; https://github.com/gnif/LookingGlass/releases) [COM] (https://forum.level1techs.com/t/looking-glass-b6-and-b7-rc1-not-working-with-new-kernels/222134)
- **Portátiles:** que haya MUX o no es decisivo. En muxless suele hacer falta un dummy plug o un Virtual Display Driver, y aparecen errores Code 43 con NVIDIA móviles. asus-linux tiene una guía VFIO para ROG y supergfxctl ofrece un modo VFIO. [COM] (https://asus-linux.org/guides/vfio-guide/ ; https://community.frame.work/t/framework-16-dynamic-nvidia-dgpu-passthrough-support-sanity-check/80456 ; https://github.com/T-vK/MobilePassThrough/blob/a1fb73404f304c4b7d131ea8d19fcb1ccc5d1a7b/README.md)
- **iGPU con SR-IOV:** Intel lo soporta en Core Ultra Series 1 (Meteor Lake), Series 3 (Panther Lake) y Wildcat Lake con host Linux e invitado Windows. Nova Lake (Xe3P) llega en Linux 7.2. Hay regresiones en los drivers de Windows en 2026. [DOC] (https://www.intel.com/content/www/us/en/support/articles/000093216/graphics/intel-uhd-graphics-family.html) [COM] (https://phoronix.com/news/intel-nova-lake-graphics-sr-iov ; https://community.intel.com/t5/Intel-Arc-Discrete-Graphics/Intel-Arc-Pro-B50-code-43-on-32-0-101-8515-driver/m-p/1744708)
- **virtio-gpu native context:** AMDGPU (Mesa 25.0) e Intel (Mesa 26.1) para invitados *Linux* en QEMU. crosvm no soporta KMS para native contexts. [DOC] (https://www.qemu.org/docs/master/system/devices/virtio/virtio-gpu.html ; https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/29870) **No sirve para invitados Windows.** [INF]
- **Anticheat:** Vanguard no se ejecuta en VM (VAN 9100/138), y Riot dice en general que sus juegos "don't support being run inside a Virtual Machine". [DOC] (https://support.riotgames.com/en-us/riot/client/error-van-9100 ; https://support.riotgames.com/riot/performance/error-van-138)
- **Para Genesis:** la combinación viable es *dGPU asignada por VFIO al dominio Windows mientras juega, con el iGPU (o SR-IOV del iGPU) para el host y los demás dominios*. Encaja con un G14, que tiene iGPU AMD y dGPU NVIDIA y MUX según el modelo. Esto hay que validarlo por modelo. [INF]

### 2.12 Orquestadores de microVM

- **Cloud Hypervisor:** v51 a v55 en 2026. La v52 añade SEV-SNP, la v53 un demonio de snapshot y restauración, la v54 migración de VFIO y la v55 (20-11-2026) virtualización anidada en AArch64. [COM] (https://phoronix.com/news/cloud-hypervisor-52 ; https://phoronix.com/news/Cloud-Hypervisor-53 ; https://phoronix.com/news/Cloud-Hypervisor-55)
- **Firecracker:** no he encontrado notas oficiales de 2026. Una fuente secundaria habla de v1.16.0 en junio de 2026. [COM] (https://rywalker.com/research/firecracker) Licencia Apache-2.0. [PREV] (https://github.com/firecracker-microvm/firecracker)
- **Kata Containers 4.0** (22-07-2026): runtime por defecto en Rust, posicionado para "sandboxing AI agents". [COM] (https://katacontainers.io/blog/kata-containers-4-0-0-release-overview/ ; https://www.hpcwire.com/aiwire/2026/07/22/openinfras-kata-containers-4-0-brings-rust-runtime-to-ai-agent-sandboxing/)
- **microvm.nix:** VM NixOS declarativas sobre 8 hipervisores (qemu, firecracker, cloud-hypervisor, crosvm, kvmtool y otros) con rootfs de solo lectura en erofs o squashfs. [DOC] (https://github.com/microvm-nix/microvm.nix)
- **libkrun/krunvm:** VMM como biblioteca. Es la base de microsandbox (Apache-2.0). [DOC] (https://github.com/superradcompany/microsandbox) libkrun en sí. [PREV] (https://github.com/containers/libkrun)
- **crosvm:** activo. [DOC] (https://chromium.googlesource.com/crosvm/crosvm/+log)

### 2.13 Sistemas de aislamiento de agentes de IA (2026)

| Sistema | Mecanismo | Red | Credenciales | Fuente |
|---|---|---|---|---|
| **Claude Code sandbox** | Seatbelt en macOS, bubblewrap con socat en Linux y WSL2. Sin sandbox en Windows nativo | Proxy HTTP/SOCKS *fuera* del sandbox con lista de dominios permitidos. No inspecciona TLS por defecto | `credentials.envVars`/`files` con `mode: mask`: el comando ve un marcador y el proxy (con `tlsTerminate`) sustituye el valor real **solo hacia `injectHosts`**. Re-firma SigV4 de AWS | [DOC] https://code.claude.com/docs/en/sandboxing |
| **OpenAI Codex** | `read-only` / `workspace-write` / `danger-full-access`. Seatbelt en macOS, bubblewrap en Linux y WSL2, sandbox nativo en Windows. Aprobaciones `on-request`/`never` y `auto_review` | La política de red local no queda clara en la página | — | [DOC] https://learn.chatgpt.com/docs/sandboxing |
| **Docker Sandboxes** | Una microVM por agente con kernel y Docker Engine propios. VMM propio sobre Hypervisor.framework, WHP o KVM | — | "Credentials are injected at runtime and outside the MicroVM boundary" | [DOC] https://www.docker.com/blog/why-microvms-the-architecture-behind-docker-sandboxes/ |
| **E2B** | microVM Firecracker | — | — | [COM] https://fly.io/learn/sprites-vs-e2b-vs-modal-vs-daytona/ |
| **Daytona** | Contenedores por defecto, con un nivel de VM opcional | — | — | [COM] idem |
| **Modal** | gVisor (las GPU solo con gVisor) o un runtime de VM | — | — | [COM] idem |
| **Vercel Sandbox** | Una microVM Firecracker por sandbox | — | — | [DOC] https://vercel.com/docs/sandbox/concepts |
| **Cloudflare Sandbox** | Un contenedor dentro de una microVM Firecracker, gestionado desde un Durable Object | — | — | [COM] https://vercel.com/kb/guide/vercel-sandbox-vs-cloudflare-sandbox |
| **microsandbox** | libkrun (KVM / Hypervisor.framework), Apache-2.0 | — | — | [DOC] https://github.com/superradcompany/microsandbox |
| **gVisor** | Kernel en espacio de usuario que intercepta las syscalls | — | — | [PREV] https://gvisor.dev/ |
| **Docker MCP Gateway** | Proxy central de servidores MCP en contenedores. `--block-secrets` escanea las cargas | — | Los secretos se montan solo en el contenedor destino y se guardan en el llavero del SO | [DOC] https://www.docker.com/blog/docker-mcp-gateway-secure-infrastructure-for-agentic-ai/ |

**Advertencias explícitas de Anthropic** [DOC] (https://code.claude.com/docs/en/sandboxing):
- Con dominios amplios como `github.com` es posible exfiltrar datos.
- Sin inspeccionar TLS cabe el *domain fronting*.
- Permitir `/var/run/docker.sock` equivale a dar acceso al host.
- "Effective sandboxing requires both filesystem and network isolation".
- Las herramientas que ignoran el proxy (ssh, drivers de bases de datos) no tienen salida.

**Para Genesis:** el sandbox de un proceso (bubblewrap o Seatbelt) es la capa *interior*. Genesis añade la exterior, con una VM por agente y un proxy en otra VM. Además, el agente se ejecuta *fuera* del dominio Windows, así que un compromiso del agente no toca el escritorio. [INF]

---

## 3. Vault: usar una credencial sin recibirla

### 3.1 Patrones que existen

| Patrón | Cómo funciona | Garantía | Límite | Fuente |
|---|---|---|---|---|
| **Split-GPG(2) en Qubes** | El cliente llama a `qubes.Gpg2` por qrexec y la clave nunca sale del vault qube. La política puede pedir confirmación | El dominio cliente nunca ve la clave privada | Un cliente comprometido puede pedir firmas de datos arbitrarios mientras la política lo permita | [DOC] https://current-qubes-docrtd.readthedocs.io/en/latest/user/security-in-qubes/split-gpg-2.html ; https://www.qubes-os.org/doc/split-gpg |
| **Split-SSH en Qubes** | El socket del agente del cliente se reenvía por qrexec (`qubes.SshAgent`) al agente del vault, con aviso en cada uso. Algunas variantes crean un agente por conexión con una sola clave | Igual que el anterior | Es comunitario, no oficial | [COM] https://github.com/Qubes-Community/Contents/blob/9c0d278ab7f2283b1bfacd06150439891b11f9aa/docs/configuration/split-ssh.md ; https://codeberg.org/obi/qubes-app-split-ssh |
| **ssh-agent con restricciones de destino** | `ssh-add -h host` o `-h "a>b"`: la clave solo se usa hacia los hosts declarados, también al reenviar el agente (OpenSSH 8.9+) | Limita *dónde* se usa la clave | "if an agent is forwarded to an attacker-controlled host, then they will still be able to steal use" | [DOC] https://www.openssh.com/agent-restrict.html ; https://man.openbsd.org/ssh-add |
| **ssh-agent con confirmación** | `ssh-add -c` pide confirmación con `ssh-askpass` en cada uso | Hay un humano en el bucle | La UI de confirmación tiene que ser de confianza | [PREV] https://man.openbsd.org/ssh-add |
| **Claves FIDO2 sk** | `ed25519-sk`/`ecdsa-sk`: hace falta tocar la llave física, y con `verify-required` también un PIN (OpenSSH 8.2+) | El software no puede fabricar la presencia física | Requiere hardware y pasar el USB al Vault | [PREV] https://www.openssh.com/txt/release-8.2 |
| **Claves en TPM** | `ssh-tpm-agent`: claves selladas en el TPM, PIN con protección contra diccionario, puede encadenar otros agentes, MIT | La clave no se puede exportar | El TPM está en el host: el Vault tiene que acceder a él (vTPM o passthrough) | [DOC] https://github.com/Foxboron/ssh-tpm-agent |
| **Secretive (macOS)** | Claves en el Secure Enclave, con aviso por uso | No exportables | Solo macOS. Sirve como referencia de UX | [PREV] https://github.com/maxgoedjen/secretive |
| **Remoting de PKCS#11** | `p11-kit server` expone tokens en un socket. El cliente carga `p11-kit-client.so`. Se puede reenviar (por ejemplo con `ssh -R`) | La aplicación ve un token PKCS#11 local, pero el material está en el otro lado | Mecanismos PKCS#11 v3 limitados según la plataforma | [DOC] https://www.redhat.com/en/blog/smart-card-forwarding-fedora ; https://manpages.debian.org/testing/p11-kit/p11-kit.8 |
| **Firma de git con SSH** | `gpg.format=ssh` y `user.signingkey`. La firma se hace a través del agente (git 2.34+) | El repositorio nunca ve la clave | — | [PREV] https://git-scm.com/docs/git-config#Documentation/git-config.txt-gpgformat |
| **Tokens de instalación de GitHub App** | El Vault guarda la clave privada de la App, firma un JWT y acuña un token de **1 hora** limitado a `repositories` y `permissions`. Desde abril de 2026, formato `ghs_APPID_JWT` | Corta vida y alcance mínimo | Hay que proteger la clave de la App | [DOC] https://docs.github.com/en/enterprise-server@3.22/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app |
| **Fine-grained PAT** | Un token por repositorio con permisos y caducidad | Mejor que un PAT clásico | De larga vida y ligado al usuario | [PREV] https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens |
| **OAuth Token Exchange (RFC 8693)** | Intercambia un token por otro de menor alcance o audiencia | Delegación limitada | Depende del IdP | [PREV] https://www.rfc-editor.org/rfc/rfc8693 |
| **Proxy con sustitución de credenciales** | El sandbox ve un marcador y el proxy con terminación TLS lo cambia por el secreto real solo hacia los hosts autorizados (Claude Code `mask`). Docker inyecta fuera de la microVM | El proceso nunca tiene el secreto en memoria | Hay que confiar en la CA del proxy dentro del dominio. El proxy pasa a ser un objetivo de alto valor | [DOC] https://code.claude.com/docs/en/sandboxing ; https://www.docker.com/blog/why-microvms-the-architecture-behind-docker-sandboxes/ |

### 3.2 Diseño recomendado para Genesis

**Principio:** el Vault vende *operaciones con alcance*, no secretos. Cada operación pasa por una política declarativa por dominio, y las de alto impacto requieren una confirmación que el dominio solicitante no puede falsificar. [INF]

1. **Dominio Vault.** Una microVM mínima (Cloud Hypervisor o crosvm) con rootfs de solo lectura firmado. **Sin NIC**, sin GPU y sin carpetas compartidas, con vsock como único canal hacia el host. Las claves se guardan así:
   - Claves de uso diario (SSH y firma de commits) en el TPM con `ssh-tpm-agent` o `tpm2-pkcs11`, mediante un vTPM respaldado por el TPM físico o por passthrough controlado del TPM.
   - Claves de alto valor (push a producción, firma de releases) como **FIDO2 sk** en una YubiKey cuyo USB se asigna *solo* al Vault, con `verify-required`.
   - Clave privada de la GitHub App de Genesis, cifrada y sellada al TPM con política PCR para que solo se abra si el host arrancó la imagen esperada.
2. **Broker (`genesis-vaultd`).** Expone por vsock una API pequeña y tipada. Nada de genérico tipo "dame la clave":
   - `ssh.auth(domain, dest_host)`: proxy del protocolo ssh-agent con **un socket por dominio**. Solo se muestran las claves que la política asigna a ese dominio, siempre con restricciones de destino (`-h`).
   - `git.sign(domain, repo, commit_digest, summary)`: firma SSH del commit (`ssh-keygen -Y sign` contra el agente). En la confirmación se enseña el repositorio, la rama, el autor y un resumen del diff.
   - `github.token(domain, repo, perms)`: acuña un token de instalación de 1 hora con `repositories=[repo]` y permisos mínimos (`contents:write`, `pull_requests:write`; **nunca** `administration` ni `workflows` para el dominio de IA).
   - `pkcs11.*`: solo para el dominio Work, mediante `p11-kit server` reenviado por vsock cuando una app necesite PKCS#11.
3. **Política de capacidades** al estilo qrexec, en el host, firmada y versionada. Por ejemplo:
   - `ai-agent → github.token(repo=X, perms=contents:write,pull_requests:write) : allow, ttl=1h, max=4/h`
   - `ai-agent → git.sign : ask`
   - `ai-agent → ssh.auth : deny`. Sus pushes van por HTTPS con un token enmascarado.
   - `work → ssh.auth(dest=*.empresa.com) : allow-with-touch`
   - `windows → *: deny` por defecto. Windows usa Windows Hello o FIDO2 nativo para sus propias cuentas. [INF]
4. **Ruta de confianza.** Las confirmaciones las dibuja el compositor del host (o la gui-vm) en una capa que ningún invitado puede imitar ni tapar, con el nombre y color del dominio solicitante, al estilo de los bordes de Qubes. **Nunca** se muestran dentro de Windows ni dentro del dominio del agente. Para las FIDO2, la confirmación es el toque físico.
5. **Proxy de salida en net-vm** (patrón `mask` de Claude Code y Docker). El dominio del agente recibe `GH_TOKEN=<centinela>`. El proxy termina TLS solo para `api.github.com`/`github.com` y sustituye el centinela por el token que acuña el Vault en ese momento. El agente *nunca* tiene el token real en memoria, así que una inyección de prompts no lo puede exfiltrar. Como mucho puede *usarlo* dentro de la política. [INF] basado en [DOC] (https://code.claude.com/docs/en/sandboxing)
6. **Auditoría:** un registro de solo anexado en el host con dominio, operación, alcance, decisión y hash, enviado opcionalmente fuera del equipo. El agente no lo puede leer ni escribir.
7. **Controles en el servidor que lo complementan:** protección de rama en GitHub (sin push directo a `main`, revisión obligatoria y commits firmados verificados), y la GitHub App instalada solo en los repositorios necesarios.

**Por qué este diseño y no otro:**
- split-ssh y split-gpg resuelven el "no exportar", pero no limitan *qué* se firma.
- Las restricciones de destino limitan el *dónde*.
- Los tokens de una hora limitan el *cuánto tiempo* y el *qué repositorio*.
- El enmascaramiento en el proxy evita que el secreto *exista* en el dominio comprometible.
- FIDO2 y la ruta de confianza añaden *intención humana* que no se puede falsificar.

Cada capa cubre un hueco distinto. [INF]

---

## 4. Defensas frente a la inyección de prompts en sandboxes de agentes

1. **Aislamiento por diseño (CaMeL, Google DeepMind, 2025).** Un LLM privilegiado genera el plan a partir de la consulta de confianza. Un LLM en cuarentena procesa los datos no confiables *sin herramientas*. Un intérprete propio sigue la procedencia de los datos y aplica políticas de capacidades. Resultados: 67-77 % de tareas de AgentDojo con seguridad demostrable, frente al 84 % sin defensa. [DOC] (https://arxiv.org/abs/2503.18813 ; https://github.com/google-research/camel-prompt-injection)
2. **Patrones de diseño (Beurer-Kellner et al., 2025):** seis patrones arquitectónicos (Action-Selector, Plan-Then-Execute, Map-Reduce, Dual LLM, Code-Then-Execute y Context-Minimization) que limitan lo que el agente puede hacer *después* de leer entrada no confiable. [DOC] (https://arxiv.org/abs/2506.08837) [COM] (https://simonwillison.net/2025/Jun/13/prompt-injection-design-patterns/) Uno de ellos es el Dual LLM de Simon Willison (2023). [PREV] (https://simonwillison.net/2023/Apr/25/dual-llm-pattern/)
3. **"Agents Rule of Two" (Meta, 31-10-2025).** En una misma sesión, como mucho dos de estas tres cosas: procesar entrada no confiable, acceder a sistemas o datos sensibles, y cambiar estado o comunicarse fuera. [DOC] (https://ai.meta.com/blog/practical-ai-agent-security/) Amplía la "lethal trifecta" de Willison. [COM] (https://simonwillison.net/2025/Nov/2/new-prompt-injection-papers/)
4. **Listas de salida permitidas y aislamiento real.** Un proxy con lista de dominios permitidos, sin la salida directa por socket. Hay que cuidar el domain fronting y los dominios amplios. [DOC] (https://code.claude.com/docs/en/sandboxing)
5. **Herramientas por capacidades y gateways MCP.** Un broker central de servidores MCP con secretos fuera del agente y escaneo de cargas. [DOC] (https://www.docker.com/blog/docker-mcp-gateway-secure-infrastructure-for-agentic-ai/)
6. **Revisión humana de diffs y del merge.** El agente propone en una rama y la integración la decide una persona (protección de rama). En Genesis, el paso del repositorio del dominio de IA al de Work se hace como `git bundle` por un canal tipo qrexec con política `ask`. [INF]

**Aplicación a Genesis (Rule of Two por dominio):**
- El *AI-agent* tiene entrada no confiable (web, issues) y cambia estado, pero **no** tiene datos sensibles: no ve Vault ni Work, solo marcadores.
- El *Work* tiene datos sensibles y cambia estado, pero no ingiere contenido arbitrario de agentes. Recibe diffs revisados.
- Los *Disposable* tienen entrada no confiable y no guardan nada.

[INF]

---

## 5. ¿Estamos reinventando algo que ya existe?

### 5.1 Lo más cercano

| Propuesta de Genesis | Lo más cercano | En qué se parece |
|---|---|---|
| Host Linux mínimo, dominios en VM, net-vm, gui-vm, plano de control | **Ghaf** (abierto, KVM, portátil) y **Qubes** (Xen) | Topología casi idéntica [INF] |
| Windows invitado sobre un host endurecido en un portátil, con varios dominios en paralelo | **SINA Workstation S** (comercial) y **OpenXT** (actividad reducida) | Mismo patrón de producto, para el gobierno [INF] |
| Desechables por tarea | **Qubes disposables**, **HP Sure Click**, **Windows Sandbox** | Concepto resuelto [INF] |
| Vault que firma sin exportar | **Qubes split-gpg2 / split-ssh** | Concepto resuelto [INF] |
| Agentes en microVM con proxy de salida y credenciales inyectadas | **Docker Sandboxes**, **Claude Code sandbox `mask`**, **E2B/Vercel**, **microsandbox** | Patrón resuelto en un solo host o en la nube [INF] |
| Juegos dentro de una VM | **Borealis**: cancelado. **VFIO + Looking Glass**: hecho a mano por entusiastas | Nadie lo productiza [INF] |
| Host inmutable con A/B | **SteamOS**, **ParticleOS**, **Fedora Atomic sellado** | Resuelto [INF] |

### 5.2 Lo que es genuinamente nuevo

1. **Windows 11 como escritorio *principal y transparente*.** El usuario no debe percibir el host: arranque directo a Windows, sin bordes de VM ni pasos extra. Qubes y Ghaf exponen su modelo, y SINA está pensado para operadores entrenados. [INF]
2. **GPU de gaming asignada al dominio Windows *de forma dinámica*,** con el iGPU para el host y los demás dominios, cambio de MUX y resincronización de la pantalla interna en un portátil. Nadie lo ofrece como producto, y Borealis demostró que el camino paravirtualizado no basta. [INF]
3. **Gestión de energía de portátil a través de dominios:** s2idle/S3 con un dispositivo VFIO asignado, apagar la dGPU cuando Windows no juega y coordinar los perfiles de energía de ASUS/OEM. Ningún proyecto abierto lo trata como objetivo de primera clase. Ghaf sigue teniendo errores de suspensión y tapa en 2026. [DOC] (https://ghaf.tii.ae/ghaf/releases/ghaf-26031) [INF]
4. **Un dominio de agentes de IA de primera clase con un Vault de operaciones** integrado en el SO, en lugar de en la herramienta (Claude Code, Codex) o en la nube (E2B). [INF]
5. **"Quick Resume" de dominios,** es decir, un snapshot y restauración rápidos de Work, AI y Disposable. Factible con Cloud Hypervisor y QEMU para VM sin VFIO. Para el dominio Windows con dGPU no es viable sin hacer antes un hot-unplug de la GPU. [INF]

### 5.3 Riesgos que comparten todos los anteriores

- **Anticheat:** Vanguard y similares no funcionan en VM. Genesis debe ofrecer un "arranque nativo de Windows" (dual boot medido) o asumir que esos juegos no son compatibles. [DOC] (https://support.riotgames.com/en-us/riot/client/error-van-9100) [INF]
- **VBS/HVCI de Windows dentro de KVM:** exige virtualización anidada y que KVM exponga las enlightenments de Hyper-V. Cuesta rendimiento y algunas funciones (Credential Guard, Windows Hello ESS) pueden degradarse. Hay que validarlo. [INF]
- **GPU-P de Microsoft no está disponible** con host cliente. No hay atajo oficial de vGPU para Windows en portátiles. [DOC] (https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues)
- **Fragilidad de Looking Glass y KVMFR** con kernels nuevos. [COM] (https://forum.level1techs.com/t/looking-glass-b6-and-b7-rc1-not-working-with-new-kernels/222134)

### 5.4 Qué proyectos pueden aportar código o conocimiento

1. **KVM con QEMU, Cloud Hypervisor y crosvm:** los VMM. QEMU para el dominio Windows con VFIO, TPM (swtpm) y OVMF; Cloud Hypervisor o crosvm para los dominios ligeros. Con **microvm.nix** y Ghaf como ejemplos de configuración declarativa. [DOC] (https://github.com/microvm-nix/microvm.nix)
2. **Ghaf (Apache-2.0):** givc (gRPC entre VM), net-vm, gui-vm, A/B por volúmenes y soporte de portátiles. Es la mejor base de código para el plano de control. [DOC] (https://github.com/tiiuae/ghaf-givc)
3. **Qubes OS (GPLv2):** el modelo de política de qrexec, split-gpg2, split-ssh, disposables y la GUI con bordes de confianza. Reutilizable sobre todo como *diseño*; el código está ligado a Xen y dom0 y la licencia es GPL. [DOC] (https://www.qubes-os.org/doc/split-gpg)
4. **La ruta gráfica:** Looking Glass (KVMFR/DMABUF), la guía VFIO y supergfxctl de asus-linux para ROG, SR-IOV de Intel donde exista y los parches de virtio-gpu de Spectrum para los dominios Linux. [DOC] (https://looking-glass.io/docs/B7/ivshmem_kvmfr) [COM] (https://asus-linux.org/guides/vfio-guide/)
5. **La pila de imagen de systemd:** mkosi, systemd-sysupdate, UKI, dm-verity e IPE (ParticleOS). Sirve para el host sellado con A/B, lo que equivale al XVD de Xbox. [DOC] (https://github.com/systemd/particleos)

**Para el dominio de agentes y el Vault también:**
- `@anthropic-ai/sandbox-runtime` como capa interior. [DOC] (https://code.claude.com/docs/en/sandboxing)
- libkrun/microsandbox o el patrón de Docker Sandboxes. [DOC]
- `ssh-tpm-agent`. [DOC]
- Las restricciones de destino de OpenSSH. [DOC]
- Los tokens de GitHub App. [DOC]
- CaMeL como referencia para un orquestador de agentes con capacidades. [DOC]

### 5.5 Veredicto

**Sí reinventamos los componentes, si los construimos desde cero; no, si los integramos.** El aislamiento por dominios, el Vault que no exporta, los desechables, el host inmutable y los sandboxes de agentes ya existen y están maduros. Genesis debería *componerlos*: Ghaf o qrexec como modelo de control, VMM existentes y la pila de imagen de systemd.

**Nadie ofrece todavía la combinación.** Esto es lo único que justifica el proyecto:
- Windows 11 como escritorio principal invisible.
- dGPU de gaming asignada dinámicamente en un portátil, con gestión de energía coherente.
- Un dominio de agentes con un Vault de operaciones integrado en el SO.

Es también donde más ha fallado la industria: Borealis se canceló, el repositorio principal de OpenXT está sin mantenimiento, MDAG se retiró y Qubes rechaza el 3D. El riesgo técnico se concentra en la GPU, la energía y el anticheat, no en el aislamiento. [INF]

---

## Anexo A. Lagunas y elementos pendientes de verificar

- No he podido leer completo el PDF de Hot Chips 2020 de Microsoft (supera el tamaño máximo), ni la página de memoria de Xbox, que redirige a docs.xbox.com.
- No he encontrado transcripción completa de la charla de Tony Chen de 2019. Los detalles vienen del resumen de 3mdeb. Tampoco he localizado una charla pública específica de Tony Chen sobre la seguridad de Series X; lo único citable es Hot Chips 2020.
- No he verificado: la versión exacta de Firecracker en 2026, la licencia actual de E2B y Daytona, la licencia de Spectrum (marcada [PREV]) ni el estado de "agentgateway".
- No he verificado los datos de Codex sobre la red local por defecto (la página no lo indica).
- Antes de decidir el hardware conviene validar en un G14 concreto: la topología de MUX y la salida de la pantalla interna desde la dGPU, la suspensión con VFIO y VBS en un invitado Windows sobre KVM.
