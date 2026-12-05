# COMPETITIVE_ANALYSIS — proyectos que ya resuelven parte del problema

Responde al encargo §21: qué resuelve cada proyecto, qué problemas mantiene, qué se puede reutilizar, en qué se diferencia Genesis y si estamos reinventando algo. Xbox tiene su propio documento: `XBOX_ANALYSIS.md`.

Base: `../research/findings/competitive-and-agents.md` §2 y §5, y los análisis de las investigaciones A, B y C (`../research/inputs/`). En esta revisión (2026-12-04) se comprobaron de nuevo varias licencias y estados contra la API de GitHub y las páginas de los proyectos; donde no se comprobó, la etiqueta es **[PREV]**.

Etiquetas: **[DOC]** documentación oficial o repositorio; **[COM]** prensa, foros o comunidad; **[INF]** inferencia; **[PREV]** afirmado por la investigación previa sin verificar aquí. No hay cifras de rendimiento de terceros en este documento: ningún proyecto publica mediciones comparables con el G14.

## 1. Resumen

- **El aislamiento por dominios, los desechables, la bóveda que no exporta claves, el host inmutable y los sandboxes de agentes ya existen y son maduros** [INF]. Genesis no debe reescribirlos: debe componerlos.
- **Nadie ofrece la combinación que pide el encargo**: Windows 11 como escritorio principal e invisible, la dGPU de un portátil asignada al juego con gestión de energía coherente, G-Helper funcionando a través de dominios y un dominio de agentes integrado en el sistema [INF].
- **Es donde más ha fallado la industria**: Borealis (Steam en ChromeOS) se canceló, MDAG se retiró, Qubes no prioriza el 3D y el repositorio de construcción antiguo de OpenXT está sin mantenimiento. El riesgo técnico de Genesis está en la GPU, la energía y los anti-trampas, no en el aislamiento [INF].

## 2. Proyecto por proyecto

### 2.1 Qubes OS

- **Qué resuelve.** Aislamiento por VM sobre Xen; interfaz gráfica aislada con bordes de color por dominio que una VM no puede falsificar; qrexec, un RPC entre VM con política central (allow, deny, ask); desechables; split-gpg y split-ssh [DOC] (https://doc.qubes-os.org/en/latest/developer/services/qrexec.html, https://www.qubes-os.org/doc/split-gpg).
- **Qué no resuelve.** 3D y juegos en VM: la documentación de Qubes Windows Tools dice que «only the emulated SVGA GPU is supported» [DOC] (https://doc.qubes-os.org/en/r4.3/user/templates/windows/qubes-windows-tools.html) y el paso de GPU es de baja prioridad y desaconsejado [COM]. Windows no es el escritorio principal. La gestión de energía fina no es un objetivo.
- **Estado.** 4.3.0 (21-12-2025) y 4.3.1 (11-06-2026) [PREV] (https://www.qubes-os.org/news/2025/12/21/qubes-os-4-3-0-has-been-released/).
- **Licencia.** GPLv2 [PREV].
- **Copiar.** El modelo de política de qrexec (que el broker de Genesis, ADR-0005, sigue en espíritu), la bóveda tipo split-ssh, los desechables precargados y los bordes de confianza dibujados fuera del invitado (ADR-0008).
- **Evitar.** Exponer el modelo de VM al usuario. Atar el diseño a Xen y dom0. Renunciar al 3D.

### 2.2 OpenXT

- **Qué resuelve.** Cliente Xen para puestos con Windows invitado y varios dominios, de origen gubernamental [PREV].
- **Corrección sobre la investigación previa.** `competitive-and-agents.md` lo daba por abandonado. Lo verificado el 2026-12-04 en la API de GitHub [DOC]:
  - el README del repositorio `OpenXT/openxt` dice «UNMAINTAINED!!! Please use bordel», y su último cambio es de 2021;
  - `OpenXT/bordel`, el sistema de construcción que lo sustituye, tiene cambios del 2026-08-12;
  - `OpenXT/xenclient-oe` tiene cambios en 2026 (último commit de agosto, actualización de parches a Xen 4.21).
  - Conclusión: lo que está sin mantenimiento es el repositorio de construcción antiguo, no el proyecto. Sigue teniendo poca actividad pública y ningún foco en juego ni en consumo [INF].
- **Licencia.** No indicada en el repositorio principal; no verificada por componente.
- **Copiar.** Lecciones de diseño de un cliente Xen con Windows invitado y servicios de plataforma en VM separadas (red, interfaz) [INF].
- **Evitar.** Su dependencia de Xen y de una cadena de construcción OpenEmbedded compleja para un proyecto de una persona [INF].

### 2.3 Spectrum OS y Ghaf

El encargo los cita como «Spectro/Ghost»; se interpretan como Spectrum OS y Ghaf, los dos proyectos abiertos de portátil compartimentado sobre KVM [INF].

**Ghaf (TII)**
- **Qué resuelve.** Portátil compartimentado sobre NixOS y KVM con net-vm, gui-vm, admin-vm y app-VMs; plano de control **givc** en Rust y Go sobre gRPC; actualizaciones A/B por volúmenes desde la 26.03.1 [DOC] (https://ghaf.tii.ae/givc/overview/, https://ghaf.tii.ae/ghaf/releases/ghaf-26031).
- **Qué no resuelve.** Juegos. Windows solo aparece como escenario de demostración con QEMU, no como dominio principal [DOC] (https://ghaf.tii.ae/ghaf/scenarios/run_win_vm/). Las notas de la 26.03.1 listan problemas de tapa y de lector de huella en portátiles soportados [DOC].
- **Estado.** Versiones mensuales en 2026 [PREV].
- **Licencia.** Apache-2.0 [DOC] (repositorio `tiiuae/ghaf`, verificado el 2026-12-04).
- **Copiar.** Es la topología abierta más parecida a la de Genesis y con licencia permisiva. givc es la mejor referencia para el plano de control de `genesisd`; la net-vm y el esquema A/B también.
- **Evitar.** Depender de NixOS como requisito del producto sin haberlo decidido en un ADR (ADR-0002 fija Ubuntu para el laboratorio).

**Spectrum OS**
- **Qué resuelve.** Compartimentación con Cloud Hypervisor y crosvm, virtio-gpu y Wayland; sandboxing de los propios VMM [COM] (https://inbox.spectrum-os.org/).
- **Qué no resuelve.** No es un producto acabado; no tiene Windows ni juegos.
- **Licencia.** EUPL-1.2 o posterior [PREV].
- **Copiar.** Su trabajo para llevar virtio-gpu a Cloud Hypervisor y el sandboxing de VMM, si Genesis usa Cloud Hypervisor para los dominios ligeros (AI, Disposable) [INF].

### 2.4 ChromeOS, crosvm y Borealis

- **Qué resuelve.** crosvm es un VMM en Rust con un sandbox por dispositivo; Sommelier integra ventanas de la VM en el escritorio; Borealis ejecutaba Steam en una VM con virtio-gpu y Venus (Vulkan virtualizado) [DOC] (https://chromeos.dev/en/posts/bringing-steam-to-chromeos, https://chromeos.dev/en/posts/improving-vulkan-availability-with-venus).
- **Qué no resuelve.** Continuidad: Steam en Chromebook terminó el 1-1-2026 [COM] (https://chromeunboxed.com/google-officially-ends-support-for-steam-on-chromebooks/).
- **Licencia.** crosvm, BSD-3-Clause [DOC] (verificado el 2026-12-04).
- **Copiar.** El diseño de procesos de dispositivo aislados y la integración de ventanas.
- **Evitar.** Apostar el juego a una GPU paravirtualizada. Genesis asigna la RTX entera por VFIO (ADR-0011) [INF].

### 2.5 Windows Sandbox, MDAG, Hyper-V y Windows 365 Link

- **Windows Sandbox.** Un Windows desechable sobre el hipervisor de Microsoft, configurable con ficheros `.wsb` (vGPU, red, carpetas, memoria) [DOC] (https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-configure-using-wsb-file). Copiar: la configuración declarativa de un desechable. En el inventario del G14 Sandbox está desactivado [MED] (`../hardware/g14-ga403wp/inventory/2026-12-04-windows/inventory.md`).
- **MDAG (Application Guard).** Edge y Office en un contenedor Hyper-V; retirado de Windows 11 24H2 [COM] (https://techcommunity.microsoft.com/blog/coreinfrastructureandsecurityblog/-/4395724). Lección: el aislamiento por aplicación que se nota en la experiencia de uso acaba retirado [INF].
- **Hyper-V con GPU.** GPU-P exige un anfitrión Windows Server 2025 o posterior; DDA y GPU-P no están soportados con Windows 10/11 como anfitrión [DOC] (https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues). Por eso no hay atajo oficial de vGPU en un portátil.
- **Windows 365 Link.** Un dispositivo con un sistema mínimo y bloqueado cuyo escritorio real es un Cloud PC [COM] (https://redmondmag.com/articles/2025/04/03/cloud-pc-designed-for-windows-365-now-available.aspx). Genesis es la versión local de ese patrón: anfitrión mínimo, escritorio en otro sitio [INF].
- **Evitar.** La arquitectura F (Windows como partición raíz) deja a Windows como autoridad de seguridad. Es el último peldaño de retirada, no el diseño (`ARCHITECTURE.md` §5).

### 2.6 Bromium / HP Sure Click y SINA

- **HP Sure Click** crea una micro-VM por tarea (pestaña, adjunto, documento) y la desecha al cerrarla [DOC] (https://www.hp.com/us-en/security/products.html, verificado el 2026-12-04). Copiar: el desechable por tarea para Disposable (DOM-6). No resuelve dominios completos ni anfitrión no Windows.
- **SINA Workstation S (secunet)** ejecuta invitados Windows y Linux sobre un sistema de seguridad propio, con varios dominios en paralelo y sin acceso directo de Windows al hardware [DOC] (https://www.secunet.com/en/loesungen/sina-workstation-s). Es el análogo comercial más cercano en arquitectura, para entornos gubernamentales y sin juego ni experiencia de consumo [INF].

### 2.7 Proxmox y Unraid como escritorio

- **Qué resuelven.** Paso de dispositivos PCI con VFIO y gestión de VM, con interfaz web. Hay usuarios que los usan como «escritorio» con una VM Windows y su GPU [COM].
- **Lo que dicen sus guías** (verificado el 2026-12-04) [DOC]:
  - Proxmox exige un grupo IOMMU dedicado; el ACS override es «a last option and is not without risks»; sin remapeo de interrupciones el paso es inseguro o imposible; el dispositivo deja de estar disponible para el anfitrión, y con una sola GPU hay que retirar la salida de vídeo del anfitrión (https://pve.proxmox.com/wiki/PCI_Passthrough).
  - Unraid: GPU física o VNC, OVMF y Q35, VFIO e IOMMU; advierte de que los portátiles con Optimus varían (https://docs.unraid.net/unraid-os/using-unraid-to/create-virtual-machines/vm-setup, https://docs.unraid.net/unraid-os/using-unraid-to/create-virtual-machines/overview-and-system-prep).
- **Qué no resuelven.** Son servidores: interfaz web, sin suspensión, sin batería, sin pantalla interna del portátil compartida, sin aislamiento por dominios para el usuario.
- **Copiar.** Sus reglas de seguridad del paso de dispositivos, que Genesis ya adopta en ADR-0007 (sin ACS override, sin interrupciones inseguras).
- **Evitar.** El encargo §2.1 descarta una «simple interfaz web» como experiencia.

### 2.8 WinApps y WinBoat

- **Qué resuelven.** Aplicaciones de Windows integradas en un escritorio Linux mediante RDP RemoteApp, con Windows en una VM (WinApps con libvirt; WinBoat dentro de un contenedor) [COM] (https://github.com/winapps-org/winapps, https://github.com/winboat-org/winboat).
- **Qué no resuelven.** Seguridad por dominios, juegos y un Windows como escritorio principal. El encargo §2.1 descarta precisamente «un escritorio Linux con programas Windows».
- **Licencias** (verificadas el 2026-12-04) [DOC]: WinBoat, MIT. WinApps es mixta: AGPL-3.0 para el código nuevo, y el código original heredado figura como «All Rights Reserved». La investigación previa decía solo AGPL-3.0.
- **Copiar.** RemoteApp como vía para mostrar ventanas sueltas de un dominio Windows de trabajo dentro de otro contexto (EXP-4), no para el escritorio principal [INF].
- **Evitar.** Copiar código de WinApps sin aclarar la licencia de cada fichero (ADR-0010 sigue pendiente).

### 2.9 Looking Glass y el paso de GPU

- **Qué resuelve.** Ver la salida de una GPU asignada a una VM Windows sin monitor físico, copiando el búfer por memoria compartida (IVSHMEM o KVMFR/DMABUF) [DOC] (https://looking-glass.io/docs/B7/ivshmem_kvmfr).
- **Qué no resuelve.** Portátiles sin MUX o con la pantalla interna cableada a la iGPU necesitan un monitor virtual en el invitado; NVIDIA móviles dan errores Code 43 en algunos casos; los anti-trampas rechazan VM; la suspensión con VFIO es frágil [COM] (https://asus-linux.org/guides/vfio-guide/). Problemas de compilación del módulo con kernels recientes [COM].
- **Estado.** B7; último cambio en el repositorio, 2026-11-06 [DOC].
- **Licencia.** GPL-2.0 [DOC] (verificado el 2026-12-04).
- **Copiar.** Es la vía de pantalla para la VM con la RTX en la pantalla interna (GPU-5). Se usa como programa externo, sin enlazar su código en los servicios de Genesis mientras ADR-0010 esté pendiente [INF].
- **Evitar.** Prometer VRR o latencia nativa por esta vía sin medirlo (`PERFORMANCE.md` §6).

### 2.10 Orquestadores de microVM

- Cloud Hypervisor, Firecracker, Kata Containers, microvm.nix, libkrun y crosvm resuelven VM ligeras con arranque rápido [PREV] (`competitive-and-agents.md` §2.12). No resuelven interfaz gráfica ni juego (salvo crosvm y QEMU).
- **Copiar.** El plano de microVM entero para AI y Disposable (DOM-5, DOM-6). La decisión del VMM concreto queda para el paquete de trabajo correspondiente (`IMPLEMENTATION.md`).
- **Evitar.** Usarlos para el dominio Windows con VFIO, que se queda en QEMU con OVMF y swtpm (`ARCHITECTURE.md`).

### 2.11 Sandboxes de agentes de IA

- Claude Code (bubblewrap o Seatbelt con proxy de salida y credenciales enmascaradas), Codex, Docker Sandboxes (una microVM por agente, credenciales inyectadas fuera de la VM), E2B, Vercel Sandbox, microsandbox y gVisor [DOC]/[COM] (`competitive-and-agents.md` §2.13).
- **Qué no resuelven.** Viven en una herramienta o en la nube, no en el sistema operativo; no separan al agente del escritorio del usuario [INF].
- **Copiar.** El sandbox de proceso como capa interior, la microVM por tarea como capa exterior, el proxy de salida con lista y la inyección de credenciales fuera del alcance del agente (SEC-R4).
- **Evitar.** Listas de dominios amplias (exfiltración por `github.com`) y dar acceso al socket de Docker; son advertencias de la propia documentación de Anthropic [DOC] (https://code.claude.com/docs/en/sandboxing).

### 2.12 Sistemas inmutables y Edera

- **Inmutables.** Fedora Atomic con imágenes selladas, SteamOS con A/B y RAUC, ParticleOS con mkosi y systemd-sysupdate [DOC]/[COM]. Ubuntu Core Desktop apunta a 28.04, así que un Ubuntu de escritorio inmutable no existe de serie hoy [COM] (`competitive-and-agents.md` §2.9). Copiar: UKI, dm-verity y A/B para el Hito 10.
- **Edera.** Hipervisor tipo 1 sobre Xen reescrito en buena parte en Rust, con zonas aisladas para controladores de GPU; orientado a servidores y Kubernetes [DOC] (https://docs.edera.dev/overview/). Copiar la idea de aislar el controlador de GPU; no es una base para escritorio.

## 3. Cobertura del encargo §21

| Punto de §21 | Dónde | Veredicto en una línea |
|---|---|---|
| Xbox OS | `XBOX_ANALYSIS.md` | Se copia la disciplina de recursos y el host mínimo; el modelo de amenazas está invertido |
| Qubes OS | §2.1 | Referencia de política, bóveda y bordes de confianza; sin 3D |
| Ghaf | §2.3 | Topología más parecida y licencia permisiva; sin Windows principal ni juego |
| ChromeOS y crosvm | §2.4 | crosvm reutilizable; el juego paravirtualizado fracasó |
| Windows Hyper-V | §2.5 | Sin GPU-P con anfitrión cliente; F es el último recurso |
| Linux KVM | `ARCHITECTURE.md`, ADR-0002 | Es la base elegida, no un competidor |
| Aislamiento empresarial | §2.5, §2.6 | Sure Click, SINA, MDAG y Windows 365 Link: patrones, no bases de código |
| Sistemas inmutables | §2.12 | Pila de systemd para el Hito 10 |
| Virtualización de escritorio | §2.7, §2.8 | Proxmox, Unraid, WinApps y WinBoat: reglas de VFIO y RemoteApp |
| Paso de GPU | §2.9 | Looking Glass para GPU-5; el portátil es el caso difícil |
| Orquestadores de microVM | §2.10 | Plano completo para AI y Disposable |
| Aislamiento de agentes | §2.11 | Capas interior y exterior, proxy e inyección de credenciales |

## 4. ¿Estamos reinventando algo?

**Sí, si se construyen las piezas desde cero; no, si se integran** [INF]. Lo que existe y se reutiliza:

| Necesidad de Genesis | Se toma de |
|---|---|
| Hipervisor y VMM | KVM, QEMU, libvirt; Cloud Hypervisor o crosvm para dominios ligeros |
| Política entre dominios | Modelo de qrexec (Qubes), givc (Ghaf) como referencia |
| Bóveda | split-ssh y split-gpg (Qubes), `ssh-tpm-agent`, claves FIDO2 |
| Desechables | Patrón de Qubes, Sure Click y Windows Sandbox |
| Pantalla de la VM con RTX | Looking Glass |
| Imagen inmutable A/B | mkosi, systemd-sysupdate, UKI, dm-verity |
| Agentes | Sandbox de proceso más microVM con proxy de salida |

Lo que no existe como producto y justifica el proyecto [INF]:

1. Windows 11 como escritorio principal en el que el anfitrión no se ve (EXP-1, EXP-2).
2. La dGPU de un portátil asignada al juego en frío, con la iGPU componiendo el panel y la RTX apagada físicamente fuera del juego (ADR-0011, PWR-R1).
3. Las funciones de G-Helper servidas por el anfitrión a través de una API tipada (ADR-0006, GH-24).
4. Un dominio de agentes con bóveda integrado en el sistema, no en la herramienta.

## 5. Riesgos que comparten todos

- **Anti-trampas.** Vanguard no se ejecuta en VM [DOC] (https://support.riotgames.com/en-us/riot/client/error-van-9100). Genesis no lo oculta; ofrece Consola en arranque nativo (ADR-0012, pendiente).
- **VBS dentro de KVM.** Exige virtualización anidada y cuesta rendimiento [COM]. Hoy su coste solo se mide de forma indirecta, dentro de GPU-7 y la puerta G2, porque ADR-0007 impide desactivar VBS en el invitado (`PERFORMANCE.md` §7).
- **Suspensión con VFIO.** Ningún proyecto abierto la resuelve como objetivo de primera clase; es la puerta G3.
