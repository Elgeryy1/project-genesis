# Project Genesis: virtualización de GPU y opciones de pantalla en un G14 2025 (GA403WP)

**Fecha de corte:** 2026-12-04
**Equipo:** ASUS ROG Zephyrus G14 2025 GA403WP. Ryzen AI 9 HX 370 (Strix Point), Radeon 890M, RTX 5070 Laptop 8 GB GDDR7 (GB206), MUX y NVIDIA Advanced Optimus, OLED de 2880x1800 a 120 Hz con G-Sync.
**Anfitrión previsto:** Ubuntu mínimo con KVM/QEMU/libvirt/VFIO. El usuario trabaja en un invitado Windows 11.
**Restricciones:**
- Nada de ACS override ni de unsafe interrupts.
- Nada de ocultar el hipervisor ni de evadir anti-cheat.
- La RTX debe estar apagada físicamente cuando no se use.
- La suspensión del portátil tiene que seguir funcionando.

**Etiquetas de evidencia**
- **[DOC]** documentación oficial, código, commits o parches en listas del kernel.
- **[COM]** informes de la comunidad.
- **[INF]** inferencia propia.
- **[PREV]** conocimiento previo que no se ha vuelto a verificar.

Toda afirmación que no sea [INF] lleva su URL. Cuando importa, se distingue entre la evidencia de **sobremesa (5090/5080/5070 Ti desktop, RTX PRO)** y la de **portátil (5070 Laptop GB206 y similares)**.

> **Limitaciones de la investigación**
> - Reddit (r/VFIO, r/ZephyrusG14), ArchWiki, el foro de ROG, looking-glass.io y Phoronix rechazaron las descargas automáticas (403/Anubis). Lo que procede de esos sitios se ha visto solo como fragmento de buscador y va marcado como no verificado.
> - No se ha ejecutado nada en el equipo. Todo lo que dependa del hardware concreto (grupos IOMMU, D3cold, reset de la RTX) queda como **prueba pendiente** en la sección 12.

---

## 1. Resumen ejecutivo

1. **El bug de reset de Blackwell existe y sigue sin corregir**, pero toda la evidencia firme es de **sobremesa**.
   - Un ingeniero de NVIDIA habló en abril de 2026 de un "defecto conocido de firmware" [DOC] https://lkml.iu.edu/2604.2/01326.html
   - No hay firmware ni quirk del kernel publicado [DOC] https://raw.githubusercontent.com/torvalds/linux/master/drivers/pci/quirks.c
   - Para el GB206 de portátil, el impacto **no está verificado**. Es el riesgo número uno del proyecto y solo se resuelve probándolo en el propio equipo.
2. **La arquitectura más viable es la B**: la RTX por VFIO a un invitado Windows de juego, el escritorio del anfitrión en la 890M y Looking Glass para ver el invitado.
   - Hay un precedente con la RTX 5070 Laptop en un Framework 16 [COM] https://community.frame.work/t/framework-16-gen-2-nvidia-passthrough/79526
   - Con B7, en el GA403WP harían falta un dummy en HDMI o la IDD de B8-rc1.
3. **Para el día a día, la opción C (invitado con GPU virtual) es viable, pero sin 3D.**
   - No existe un driver 3D virtio-gpu para Windows que se pueda usar [DOC] https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943
   - Conectar la RTX en caliente a un Windows en marcha no está probado y, en Blackwell, es peligroso [INF].
4. **El MUX no sirve para cambiar en caliente**: `gpu_mux_mode` exige reiniciar, y en modo dGPU la RTX no se puede apagar [DOC] https://kernel.org/doc/Documentation/ABI/testing/sysfs-platform-asus-wmi
5. **Los juegos con Vanguard, FACEIT o EA Javelin no son viables en VM por política oficial** [DOC] https://support.riotgames.com/en-us/riot/client/error-van-9100
   - La única vía legítima es un Windows nativo (arranque dual, "modo consola").

---

## 2. Verificación de las afirmaciones previas

| # | Afirmación previa | Veredicto | Evidencia clave |
|---|---|---|---|
| 1 | Blackwell RTX 50 tiene un bug de reset en VFIO (tarjeta muerta tras FLR al apagar la VM; hace falta reiniciar el anfitrión) | **VERIFICADA (sobremesa)**. **NO VERIFICADA (portátil)** | Casos de 5090, PRO 6000 y 5070 Ti; ver la sección 3 |
| 1a | NVIDIA lo atribuyó a firmware en la 5090 en abril de 2026 | **VERIFICADA, con matiz**: fue en la lista del kernel, no en notas de versión | Gunthorpe, 2026-04-16 [DOC] https://lkml.iu.edu/2604.2/01326.html. Courbot (nova-core): "a nasty bug in the Blackwell VBIOS" [DOC] https://ratatoskr.run/linux-pci/2026/04/3521924/t |
| 1b | Hay informes en la 5070 Ti | **VERIFICADA (5070 Ti de sobremesa)** | [COM] https://forums.developer.nvidia.com/t/rtx-5070-ti-gpu-passthrough-fails-in-proxmox-stuck-in-d3-flr-reset-loop-device-becomes-unresponsive-ffff/370541 |
| 1c | Sobre todo con invitados Linux | **PARCIALMENTE REFUTADA**: los invitados Linux son el peor caso, pero también hay casos con Windows 11 | Sección 3.3 |
| 2 | Regresión del kernel 7.0.6 con una 5070 Ti; 6.17.13 funciona | **VERIFICADA como informe de la comunidad.** No parece específica de Blackwell y su causa no se conoce | [COM] https://forum.proxmox.com/threads/gpu-passthrough-hang-lockup-after-kernel-update-%E2%80%94-rtx-5070-ti-gb203-blackwell-%E2%80%94-7-0-6-2-pve-regression.184197/ y [DOC/COM] https://bugzilla.proxmox.com/show_bug.cgi?id=7548 |
| 3 | La RTX 5070 Laptop en un Framework 16 funciona con Looking Glass para un usuario e inestable para otro | **VERIFICADA** | [COM] https://community.frame.work/t/framework-16-gen-2-nvidia-passthrough/79526 y https://community.frame.work/t/framework-16-dynamic-nvidia-dgpu-passthrough-support-sanity-check/80456 |
| 4 | Looking Glass B7 es estable; B8-rc1 añade el driver IDD, entrada directa y HDR | **VERIFICADA.** B8 final **no** está publicada a 2026-12-04 | [DOC] https://forum.level1techs.com/t/looking-glass-b8-rc1-released/260162 (2026-11-06) y https://github.com/gnif/LookingGlass/releases |
| 5 | El cambio de `gpu_mux_mode` en asus-nb-wmi exige reiniciar | **VERIFICADA** | [DOC] https://kernel.org/doc/Documentation/ABI/testing/sysfs-platform-asus-wmi y el código de asus-armoury (sección 5) |
| 5a | `gpu_mux_mode` puede desaparecer en el kernel 6.19 | **PARCIALMENTE VERIFICADA**: en 6.19 llega asus-armoury y los atributos antiguos quedan tras `CONFIG_ASUS_WMI_DEPRECATED_ATTRS` (por defecto y) | [DOC] https://lkml.iu.edu/2511.0/00953.html. Caso de un GA403WW con 6.19 [COM] https://gitlab.com/asus-linux/supergfxctl/-/issues/178 |
| 6 | Microsoft no admite GPU-P ni DDA en Windows 11 cliente | **VERIFICADA** | [DOC] https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues (2026-02-12) |

---

## 3. El problema de reset/FLR de Blackwell en VFIO

### 3.1 Qué se sabe y quién lo ha dicho

- **Abril de 2026, propuesta de quirk.** El parche "PCI: Avoid FLR for NVIDIA 5090 GPU" proponía `quirk_no_flr` para 10de:2b85, 2b87 y 2b8c. El síntoma que lo motivó: al apagar la VM, el FLR se queda en "not ready 65535ms … giving up" y luego el anfitrión sufre un soft lockup. [DOC] https://patchew.org/linux/20260416070707.3242381-1-yuan.gao@ucloud.cn/
- **Respuesta de Jason Gunthorpe (NVIDIA), 2026-04-16.** Literalmente: "I asked and was told there is a known device firmware defect that causes this". Añade que desactivar FLR para todos sin distinguir firmware bueno y malo "is not a good idea". El parche no se aceptó. [DOC] https://lkml.iu.edu/2604.2/01326.html (verificado directamente)
- **Alexandre Courbot (NVIDIA, nova-core), 2026-04-21.** Habla de "a nasty bug in the Blackwell VBIOS that sometimes borks the GPU upon PCI reset, requiring a reboot". Lo relaciona con el estado GSP/WPR2 que queda tras desvincular la GPU. [DOC] https://ratatoskr.run/linux-pci/2026/04/3521924/t
- **CloudRift, 2025-08-06.** RTX 5090 y PRO 6000. Tras el FLR aparece "Unknown PCI header type '127'" y solo se recupera reiniciando el nodo. El invitado era Ubuntu. [COM] https://labs.cloudrift.ai/research/bug-bounty-nvidia-reset-bug
- **RTX PRO 6000 Max-Q (10de:2bb4).** Con invitado Ubuntu y el módulo abierto 595.99.02, sigue abierto a 2026-11-07 sin respuesta de NVIDIA. Solo se recupera con un apagado completo. [COM] https://forums.developer.nvidia.com/t/rtx-pro-6000-blackwell-max-q-10de-2bb4-flr-fails-on-vfio-pci-release-after-kvm-guest-shutdown-gpu-inaccessible-until-cold-power-cycle/386790
- **5070 Ti de sobremesa:**
  - Level1Techs, 2025-09-30: VM de juegos Windows y "Unable to change power state from D3cold to D0". [COM] https://forum.level1techs.com/t/do-your-rtx-5090-or-general-rtx-50-series-has-reset-bug-in-vm-passthrough/228549?page=3
  - Foro de NVIDIA, 2026-05-18: Proxmox, Windows 11 y un bucle de FLR que acaba en ffff. [COM] https://forums.developer.nvidia.com/t/rtx-5070-ti-gpu-passthrough-fails-in-proxmox-stuck-in-d3-flr-reset-loop-device-becomes-unresponsive-ffff/370541
- **NVIDIA lo reprodujo.** Un usuario transmite la respuesta del soporte de NVIDIA en 2025: "able to reproduce… thinking about fix". [COM] https://forum.level1techs.com/t/do-your-rtx-5090-or-general-rtx-50-series-has-reset-bug-in-vm-passthrough/228549?page=2

### 3.2 Estado a finales de 2026

- **No hay corrección pública de firmware, VBIOS ni driver** para el FLR en GeForce ni en RTX PRO. Se han revisado notas R580/R595/R615 y no aparece. [COM] Hilo Max-Q citado arriba; [INF] por ausencia.
  - La frase de Gunthorpe sobre "FW bueno y malo" sugiere que existe o está previsto un firmware corregido, pero no se ha publicado. [INF]
- **La NVIDIA GPU UEFI Firmware Update Tool v2.0 (mayo de 2025)** corrigió pantallas negras al reiniciar en la 5060/5060 Ti. No corrigió el FLR. [DOC/COM] https://www.tomshardware.com/pc-components/gpus/nvidia-releases-emergency-rtx-5060-series-firmware-to-fix-blank-screens-on-reboot
- **Ningún quirk de reset para GB20x en `drivers/pci/quirks.c`** (master, 2026-12-04). [DOC] https://raw.githubusercontent.com/torvalds/linux/master/drivers/pci/quirks.c
  - Las entradas de NVIDIA que hay son anteriores a Blackwell: la máscara 0x2340 de `quirk_nvidia_no_bus_reset`, y `quirk_no_bus_reset` para los puertos raíz de GB10 (DGX Spark) [DOC] https://lkml.iu.edu/2602.1/08091.html
  - `quirk_no_flr` no tiene ninguna entrada de NVIDIA.
- **En linux-pci circula desde octubre de 2026 un RFC** para que `pci_restore_state()` aborte si lee todo 1s. Solo evitaría el bloqueo del anfitrión; no revive la GPU. [COM] Lo cita el hilo Max-Q; la copia en lore no se pudo consultar.
- **QEMU:** no hay cambios específicos para Blackwell. [INF] Por ausencia.

### 3.3 ¿Depende de si el invitado es Linux o Windows?

- **Linux con el módulo abierto es el peor caso:**
  - `nvidia_drm`/`nvidia_modeset` se cuelgan al descargarse, el GSP no se apaga y WPR2 queda activo. [COM] Hilo Max-Q.
  - Con una 5090, un invitado Windows 11 iba bien y uno Debian tumbaba el anfitrión. Se arregló con `nvidia-drm modeset=0` en el invitado. [COM] https://forum.level1techs.com/t/do-your-rtx-5090-or-general-rtx-50-series-has-reset-bug-in-vm-passthrough/228549?page=2
- **Windows no está a salvo:**
  - 5070 Ti con Windows (L1T y foro de NVIDIA, arriba).
  - 5090 en Unraid con Windows 11, donde el FLR que fallaba era el de la función de audio HD [COM] https://forums.unraid.net/topic/195807-rtx-5090-gb202-passthrough-stable-gpu-no-audio-reset-bug-isolated/
  - Clúster Proxmox con invitados Linux y Windows [COM] https://forum.proxmox.com/goto/post?id=783933
- **Conclusión:** el disparador es un desmontaje sucio de GSP/WPR2 antes del FLR. Un apagado limpio del invitado reduce el riesgo, pero no lo elimina. **Forzar el apagado (destroy) es lo más peligroso.** [INF]

### 3.4 ¿Afecta a los chips de portátil (GB206 / GB205)?

- **No se ha encontrado ningún informe de tarjeta muerta tras FLR en GB206 (5070 Laptop) ni en GB205 (5070 Ti Laptop).** [COM, por ausencia]
- **Lo más cercano es un Clevo con RTX 5090 Laptop (GB203M, 10de:2c58)** e invitado Windows 11. [COM] https://bbs.archlinux.org/viewtopic.php?pid=2309542
  - Ese usuario vacía `reset_method` de forma preventiva.
  - Su fallo es una regresión del kernel (funciona en 7.1.6 y falla en 7.2.4), no una tarjeta muerta.
- **Los informes de GB206 en el Framework 16 (sección 4) hablan de inestabilidad**, pero nadie capturó registros de reset.
- **[INF]** Como el defecto se describe como de VBIOS/GSP de Blackwell en general, es **plausible** que afecte al GB206. Tómese como riesgo abierto hasta probarlo en el equipo.

### 3.5 Soluciones que no debilitan el aislamiento

| Medida | Efecto | Aislamiento | Fuente |
|---|---|---|---|
| Vincular a vfio-pci desde el arranque | **No evita el bug**: quienes lo sufrieron ya lo hacían | Se mantiene | [COM] CloudRift y Proxmox, arriba |
| Apagar siempre el invitado de forma limpia, nunca `virsh destroy` | Reduce el riesgo | Se mantiene | [COM] Hilo Max-Q |
| `vfio_pci.disable_idle_d3=1` / `d3cold_allowed=0` | Resultados dispares (vuelven fallos a los días). **Sube el consumo en reposo**, lo que choca con la restricción de batería | Se mantiene | [COM] Hilos de L1T |
| Pasar solo la función .0, sin el audio HDA | Estable según un caso de Unraid, pero ese usuario también usaba ACS override, que aquí **no se copiaría** | Se mantiene (sin ACS override) | [COM] Unraid, arriba |
| Vaciar `reset_method` | Evita el cuelgue del FLR, pero no hay reset entre sesiones: la VRAM y el estado persisten | **Lo debilita entre invitados**. Solo sería aceptable con un único invitado de confianza | [COM] Clevo; [INF] |
| vendor-reset | No sirve: solo cubre AMD | — | [DOC] https://github.com/gnif/vendor-reset |
| Módulo de farhanjml que borra `require_direct` | **Evitar**: anula una restricción RMRR del firmware | Lo debilita | [COM] https://github.com/farhanjml/proxmox-blackwell-gpu-passthrough |
| **Específico de portátil:** `dgpu_disable=1` y luego `dgpu_disable=0` + rescan PCI | Un corte de alimentación real equivale al "ciclo en frío" que, según los informes, recupera la tarjeta. **Podría recuperarla sin reiniciar el portátil** | Se mantiene | [INF] Por el comportamiento de dgpu_disable (sección 5). **Prueba prioritaria** |

### 3.6 Regresiones del kernel 7.x

- **7.0.6-2-pve se cuelga al arrancar la VM con una 5070 Ti (GB203) e invitado Windows. 6.17.13 y 6.14.8 funcionan.** [COM] https://forum.proxmox.com/threads/gpu-passthrough-hang-lockup-after-kernel-update-%E2%80%94-rtx-5070-ti-gb203-blackwell-%E2%80%94-7-0-6-2-pve-regression.184197/
- **El caso de una 5090 citado en el mismo hilo era un error de la VM** (SeaBIOS en lugar de UEFI). [COM] https://forum.proxmox.com/threads/pcie-passthrough-crashes-host.184188/
- **El bloqueo del anfitrión en 7.0 también afecta a RTX 3080, 4070 y GTX 1060**, así que no es de Blackwell. [DOC/COM] https://bugzilla.proxmox.com/show_bug.cgi?id=7548
  - Está en MORE INFO NEEDED a 2026-10-23.
  - Una solución en 7.0.14 consiste en desactivar Secure Boot en OVMF y poner `pcie=1`.
- **Fallo "Firmware has requested 1:1 IOMMU mapping" en 5080/5090** (6.17 y 7.0). Se sospecha de la placa/RMRR. [DOC/COM] https://bugzilla.proxmox.com/show_bug.cgi?id=7374
- **[INF] Para Ubuntu:**
  - Fijar una versión del kernel probada y no actualizar sin repetir la batería de pruebas.
  - Conservar siempre en GRUB el kernel anterior que funcionaba.

---

## 4. Passthrough de RTX 50 en portátiles y grupos IOMMU

- **No se ha encontrado ningún informe de passthrough en GA403WP, GA403WR, GA403WW ni en el G14 2024 (GA403U*).** [COM, por ausencia; Reddit no se pudo consultar]
- **El SKU GA403WP existe** según las fichas regionales de ASUS:
  - RTX 5070 Laptop de 8 GB, 1595 MHz a **90 W = 75 W base + 15 W de Dynamic Boost**.
  - Pantalla OLED 2880x1800 a 120 Hz, G-Sync, "MUX Switch + NVIDIA Advanced Optimus".
  - [DOC] https://rog.asus.com/bd/laptops/rog-zephyrus/rog-zephyrus-g14-2025/spec
- **Framework 16 con RTX 5070 Laptop (GB206M)**, el análogo más cercano (con CPU Phoenix, no Strix Point):
  - **Grupos limpios:** la GPU y su audio (01:00.0/.1) van solos en el grupo 14. [COM] https://community.frame.work/t/framework-16-dynamic-nvidia-dgpu-passthrough-support-sanity-check/80456 (2026-02-07)
  - **Inestable:** ese mismo usuario sufrió Code 43, caídas de Hyprland y kernel panic con el kernel 6.18.7 y el driver 590.48.01. [COM] misma URL.
  - **Funciona:** otro usuario (CachyOS, 2026-01-26) usa Looking Glass con Windows 11 sin Code 43, renderizando el anfitrión con la iGPU. Un tercero se quedó atascado en Code 43. [COM] https://community.frame.work/t/framework-16-gen-2-nvidia-passthrough/79526
- **Topología de Strix Point con dGPU NVIDIA (ProArt PX13, HX 370 + RTX 4050):** la dGPU cuelga de su propio puerto raíz AMD (00:03.1, 1022:150b, bus c4) con GPU y HDA en c4:00.0/.1. [DOC/COM] https://lkml.iu.edu/2604.0/04180.html
  - [INF] Suele dar un grupo IOMMU propio para GPU+HDA, que es lo necesario para no usar ACS override. **Hay que comprobarlo en el GA403WP.**
- **La guía VFIO de asus-linux (2021)** dice que los ROG desde 2020 "should be configured with the dGPU in its own IOMMU group". [COM] https://asus-linux.org/guides/vfio-guide/
  - También documenta el arreglo del Code 43 en portátiles: un SSDT de batería falsa y datos SMBIOS.
  - [INF] El SSDT de batería no es ocultar el hipervisor; da al driver de NVIDIA la batería ACPI que espera en un portátil. Con drivers NVIDIA ≥465 el Code 43 por detectar la VM ya no existe [PREV].

---

## 5. Encendido y apagado dinámico de la dGPU (supergfxctl, dgpu_disable, D3cold, hotplug)

### 5.1 supergfxctl y asus-armoury

- **supergfxctl está archivado (solo lectura) en GitLab.** La última versión vista es la 5.2.7. [DOC] https://gitlab.com/asus-linux/supergfxctl
  - Un propietario de un GA403WR da el cambio de gráficos de supergfxctl por "deprecated upstream" y ha pasado a cardwire. [COM] https://github.com/jhnhnsn/linux-asus-g14-ga403wr
  - **cardwire no apaga ni desvincula la GPU**: solo bloquea el acceso con eBPF/LSM. No sirve para ahorrar batería ni para VFIO. [DOC] https://opengamingcollective.github.io/cardwire/print.html; [INF]
- **Cómo era el modo Vfio de supergfxctl:** necesitaba `vfio_enable`. Pasar entre Integrated y Vfio no exigía reiniciar; AsusMuxDgpu sí. [DOC] https://asus-linux.org/manual/supergfxctl-manual
- **6.19 en un GA403WW:** supergfxd falla porque `/sys/devices/platform/asus-nb-wmi/gpu_mux_mode` no existe; en 6.18.9 funcionaba. [COM] https://gitlab.com/asus-linux/supergfxctl/-/issues/178
- **asus-armoury (6.19)** usa la clase firmware-attributes. Los atributos antiguos (`gpu_mux_mode`, `dgpu_disable`, `egpu_enable`, `nv_dynamic_boost`…) quedan tras `CONFIG_ASUS_WMI_DEPRECATED_ATTRS` (por defecto y) y está previsto retirarlos en el siguiente ciclo LTS. [DOC] https://lkml.iu.edu/2511.0/00953.html; [COM] https://www.phoronix.com/news/ASUS-Armoury-More-Hardware
  - **[INF] En Ubuntu:** la herramienta propia debe usar `/sys/class/firmware-attributes/asus-armoury/attributes/` y, si no existe, recurrir a asus-nb-wmi.
  - En la tabla de límites de potencia de armoury hay entradas para GA403WW y GA403WR, pero no para GA403WP. [DOC] https://lkml.iu.edu/2601.2/06032.html
  - [INF] Esa tabla no afecta a mux ni a dgpu_disable.

### 5.2 Semántica de `gpu_mux_mode` y `dgpu_disable` (código de asus-armoury)

Fuente: [DOC] https://gbmc.googlesource.com/linux/+/refs/heads/master/drivers/platform/x86/asus-armoury.c y el ABI en https://kernel.org/doc/Documentation/ABI/testing/sysfs-platform-asus-wmi

- **`gpu_mux_mode`:** "On switch a reboot is required". El código marca `pending_reboot`. [DOC]
- **`dgpu_disable=1` devuelve -EBUSY** si el MUX está en modo dGPU, o si `DGPU_POWER_STATE` ≠ 0 ("Cannot disable dGPU when it is in use"). [DOC]
  - **[INF]** Hay que comprobar qué devuelve `DGPU_POWER_STATE` cuando la GPU está vinculada a vfio-pci sin VM. Si cuenta como "en uso", habría que desvincularla antes de apagarla.
- **No se puede poner el MUX en dGPU con la dGPU desactivada.** [DOC]
- **Ni dgpu_disable=1 ni dgpu_disable=0 hacen rescan PCI por su cuenta**; solo `egpu_enable` llama a `armoury_pci_rescan()`. [DOC]
  - El parche original (2021) explica que la llamada WMI corta la alimentación y que, al reactivar, hay que hacer "rescan PCI bus to ensure the device is powered". [DOC] https://lkml.iu.edu/hypermail/linux/kernel/2108.0/00627.html
- **[INF] Secuencia para la herramienta propia:**
  1. Desvincular de vfio-pci.
  2. Quitar el dispositivo (`remove`).
  3. `dgpu_disable=1`.
  4. Para volver: `dgpu_disable=0`, rescan PCI y volver a vincular a vfio-pci.
  - **No verificado en el firmware del GA403W\*.** En un GA402XY con supergfxctl 5.2.7 se vio un estado poco fiable. [COM] https://gitlab.com/asus-linux/supergfxctl/-/issues/165
- **Con la dGPU desactivada, los puertos cableados a ella (HDMI y USB-C derecho, sección 7) dejan de funcionar.** [COM] https://github.com/seerge/g-helper/discussions/2626

### 5.3 D3cold en tiempo de ejecución con vfio-pci

- **Desde Linux 5.19**, un dispositivo vinculado a vfio-pci que no se usa entra en suspensión por runtime PM y, si la plataforma lo permite, tanto la GPU como el puente superior pasan a D3cold. [DOC] https://lkml.iu.edu/hypermail/linux/kernel/2205.2/04617.html; commit 7ab5e10eda02 https://github.com/ctrliq/kernel-src-tree/commit/7ab5e10eda02da1d9562ffde562c51055d368e9c
- **Desde Linux 6.1** existen `VFIO_DEVICE_FEATURE_LOW_POWER_ENTRY/EXIT` para la baja energía con la VM conectada (parte 2, Abhishek Sahu, NVIDIA). [DOC] https://lkml.iu.edu/hypermail/linux/kernel/2208.3/05891.html
  - [INF] No consta que QEMU lo use, así que con la VM en marcha la GPU sigue en manos del driver del invitado.
- **Riesgo propio de Blackwell:** en los registros, el fallo ocurre justo en la transición D3cold→D0. Por eso hay usuarios que desactivan D3cold, lo que sube el consumo. [COM] L1T, sección 3; [INF]
- **No hay informes de una dGPU RTX de portátil que llegue a D3cold vinculada a vfio-pci.** [COM, por ausencia]
- **Datos de consumo:**
  - HP OMEN con MUX: la GPU vinculada a vfio-pci se quedó en D3hot, unos 10 W, tras apagar la VM. [COM] https://lantian.pub/en/article/modify-computer/laptop-muxed-nvidia-passthrough.lantian/ (2023)
  - Sobremesa con una RTX 3060 Ti eGPU: unos 26 W en la pared con vfio-pci sin VM, frente a unos 13 W con nvidia-open. [COM] https://forum.level1techs.com/t/solved-gpu-passthrough-dynamically-allocating-dgpu-to-vm/219431
  - G14 con RTX 50 Laptop y el driver nvidia en el anfitrión: 9,2 W en todo el portátil con la GPU en D3cold, y 15–19 W por los despertares de NVPCF (ACPI NVDA0820). Sigue abierto y sin respuesta de NVIDIA. [COM] https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1300 (2026-08)
  - **No hay medidas de una RTX de portátil en reposo bajo un invitado Windows en marcha.** [INF] Cabe esperar varios vatios, porque Windows gestiona la GPU como dGPU de sobremesa sin la plataforma Optimus.
- **[INF] Conclusión para la batería:** el estado "apagada" fiable en el GA403WP es **`dgpu_disable=1`** (corte físico). La suspensión D3cold vía vfio-pci es un complemento que hay que medir, no la garantía.

### 5.4 Conexión y desconexión en caliente en un Windows en marcha

- **Mecánica documentada:** `virsh attach-device/detach-device --live`. Hace falta un `pcie-root-port` vacío y con hotplug activado, definido de antemano. [DOC] https://libvirt.org/pci-hotplug.html; https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/managing-virtual-devices_configuring-and-managing-virtualization
- **Windows sí procesa la extracción en caliente PCIe de un root-port de QEMU.** [DOC] https://listman.redhat.com/archives/libvir-list/2020-February/198033.html
- **Con GPU NVIDIA solo hay informes antiguos (2017):**
  - Funcionaba "until the next reboot" [COM] https://listman.redhat.com/archives/vfio-users/2017-March/003774.html
  - Congelaciones al volver a añadirla [COM] https://listman.redhat.com/archives/vfio-users/2017-November/004352.html
  - "Unknown PCI header type 127" [COM] https://forums.unraid.net/topic/111647-hotplug-guest-gpu/
- **No hay informes de 2024–2026 de desconectar y reconectar una NVIDIA en un Windows sin reiniciarlo.** [COM, por ausencia]
- **[INF] En Blackwell es especialmente arriesgado:**
  - La extracción libera el dispositivo de vfio-pci, lo que provoca un FLR y entra exactamente en la ruta del fallo de la sección 3.
  - La GPU añadida en caliente no pasa por el POST de la option ROM en OVMF.
  - Riesgos: tarjeta muerta, Code 43 o Code 12 por el tamaño de los BAR.
  - **Veredicto: conexión en frío (con la VM apagada) solamente.**

---

## 6. Cómo ver la pantalla del invitado Windows

### 6.1 Looking Glass

- **B7** (2025-03-06) es la versión estable. [DOC] https://github.com/gnif/LookingGlass/releases/tag/B7
  - Captura D12 por defecto y KVMFR/DMABUF como configuración recomendada.
  - RGB10 con mapeo de HDR a SDR, sin HDR nativo en Linux.
  - Con B7 y su aplicación anfitriona, **la GPU del invitado necesita un monitor o un dummy plug**. [DOC] https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/requirements.rst
- **B8-rc1** (gnif, 2026-11-06). [DOC] https://forum.level1techs.com/t/looking-glass-b8-rc1-released/260162 (verificado directamente)
  - **IDD:** un monitor virtual propio, sin pantalla física ni dummy, usando D3D12 o un fallback SDR por software. Admite resoluciones a medida y refrescos fraccionarios de hasta 1000 Hz.
  - **Entrada directa** por LGMP con un dispositivo HID virtual; SPICE queda como fallback.
  - **HDR de extremo a extremo** con metadatos. En Linux necesita Wayland con `color-management-v1`.
  - Portapapeles por LGMP y audio USB UAC2.
  - **No es compatible con B7**: cliente, IDD y plugin de OBS deben ser de la misma versión.
- **B8 final no se ha publicado a 2026-12-04**; ni siquiera hay rc2. [DOC] https://github.com/gnif/LookingGlass/releases
- **VRR:** no aparece en ninguna nota de B4 a B8-rc1. **No hay evidencia de VRR/G-Sync a través de LG.** [DOC, por ausencia]
- **KVMFR/DMABUF con la 890M como GPU del anfitrión:** soportado y recomendado ("particularly important for integrated GPUs"). [DOC] https://raw.githubusercontent.com/gnif/LookingGlass/master/doc/requirements.rst
  - B7 advierte que en una iGPU la resolución y la frecuencia pueden quedar limitadas por el ancho de banda de memoria compartido.
- **Memoria compartida para 2880x1800:**
  - **B8:** 3·1800·11520 + 4 MiB = 63,3 MiB, que redondea a **64 MiB** con apenas 0,7 MiB de margen. HDR no la duplica. [DOC] fórmula en https://raw.githubusercontent.com/gnif/LookingGlass/master/doc/install_libvirt.rst; [INF] cálculo
  - **B7:** 64 MiB en SDR y **128 MiB en HDR**. [DOC] https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/install_libvirt.rst
- **Ancho de banda:** 2880·1800·4·120 ≈ **2,49 GB/s** por copia. [INF]
  - Frente a la LPDDR5X-8000 de 128 bits (unos 128 GB/s teóricos) [PREV], dos copias suponen alrededor del 4 % del ancho de banda. Es viable, pero hay que medirlo.
- **[INF] En el GA403WP:**
  - Con B7, el HDMI está cableado a la dGPU (sección 7), así que un dummy HDMI permite usar LG sin IDD.
  - Con B8-rc1 no hace falta dummy, pero es software candidato.

### 6.2 virtio-gpu 3D para invitados Windows

- **No hay ningún driver 3D aceptado en upstream.**
  - El PR #943 "viogpu3d" (virgl, D3D10/OpenGL) sigue abierto desde 2023, con BSOD y pantallas negras. Un colaborador lo calificó de "dead" el 2026-07-30. [DOC/COM] https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943
  - El 2026-12-03 se abrieron los borradores #1752 y #1753 ("WDDM 2.0 render and display driver on Venus"). Solo se han probado en ARM64 sobre macOS y sin compilación x86. [DOC] https://github.com/virtio-win/kvm-guest-drivers-windows/pull/1753; plan en https://github.com/virtio-win/kvm-guest-drivers-windows/issues/841
- **viogpudo sigue siendo un driver solo 2D.** [DOC] mismas URLs.
- **Triton/Neptune (UTM):** DX11 y Venus, experimental y sobre todo en ARM64/Apple. **No está verificado en x86_64 con KVM.** [COM] https://github.com/utmapp/UTM/discussions/7801; https://www.linuxcompatible.org/story/triton-v06-brings-vulkan-and-directx-11-to-qemu-windows-games/
- **Native context (amdgpu) y Venus solo están documentados para invitados Linux (y Android).** [DOC] https://www.qemu.org/docs/master/system/devices/virtio/virtio-gpu.html

### 6.3 Radeon 890M: SR-IOV y passthrough

- **No hay SR-IOV ni MxGPU para la 890M ni para ninguna Radeon de consumo.** GIM/MxGPU es solo para Instinct MI300X por ahora. [DOC] https://github.com/amd/MxGPU-Virtualization; [COM] https://www.tomshardware.com/pc-components/gpu-drivers/amd-releases-open-source-gim-driver-aimed-at-gpu-virtualization-support-for-mainstream-radeon-gpus-coming-later
- **Passthrough de la 890M a Windows:**
  - Error 43 frecuente; con éxito parcial en un N5 Pro usando VBIOS/GOP y un script de reset.
  - El error vuelve al reiniciar el invitado y solo se arregla reiniciando el anfitrión.
  - [COM] https://forum.proxmox.com/posts/807349/; la guía de isc30 no incluye la 880M/890M https://github.com/isc30/ryzen-gpu-passthrough-proxmox
- **[INF]** En este portátil la 890M es la que muestra el escritorio del anfitrión en el panel. Pasarla al invitado deja al anfitrión sin pantalla.

### 6.4 Streaming y RDP

- **No hay medidas de latencia de Sunshine/Moonlight entre una VM y su propio anfitrión.** [COM, por ausencia]
- **Pantallas virtuales para una GPU sin monitor:**
  - Virtual-Display-Driver, v26.12.2, con HDR en Windows 11 23H2+. [DOC] https://github.com/VirtualDrivers/Virtual-Display-Driver
  - Apollo con SudoVDA, que ajusta la resolución a la del cliente. [DOC] https://github.com/ClassicOldSong/Apollo
- **Problema con NIC VirtIO:** se rompió el vídeo de Sunshine tras actualizar el kernel; se arregló desactivando offloads. [COM] https://forum.proxmox.com/threads/proxmox-9-1-kernel-6-17-13-7-7-0-2-2-virtio-nic-offloading-broken-in-win-11.183525/
- **RDP:**
  - Limitado a 30 fps por defecto; con `DWMFRAMEINTERVAL` se sube a 60. [DOC] https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/frame-rate-limited-to-30-fps
  - AVC444 se activa por GPO. [DOC] https://learn.microsoft.com/en-us/azure/virtual-desktop/graphics-encoding
  - RemoteFX vGPU fue eliminado en 2021. [DOC] https://support.microsoft.com/help/4570006
  - **[INF] RDP no sirve para 120 Hz.**

### 6.5 GPU-P y DDA en Windows cliente

- "DDA and GPU-P aren't supported on desktop-class hardware or client operating systems such as Windows 10 or 11 Pro." GPU-P exige Windows Server 2025 y GPU NVIDIA de centro de datos. [DOC] https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues (2026-02-12)
- **Windows Sandbox usa vGPU (GPU-PV) por defecto** en equipos que no son Arm64. [DOC] https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-configure-using-wsb-file
- **Easy-GPU-PV está archivado** y no admite portátiles NVIDIA. [COM] https://github.com/jamesstringerparsec/Easy-GPU-PV

---

## 7. MUX y cableado de puertos del G14 2025

- **Ficha oficial del GA403WP** [DOC] https://rog.asus.com/bd/laptops/rog-zephyrus/rog-zephyrus-g14-2025/spec (verificada directamente):
  - "MUX Switch + NVIDIA Advanced Optimus".
  - HDMI 2.1 FRL.
  - 1× USB4 Type-C con DP y PD.
  - 1× USB 3.2 Gen2 Type-C con DP, PD **y G-SYNC**.
  - Compatible con XG Mobile.
- **USB4 (izquierda) → iGPU.** Notebookcheck (GA403WW) dice que está "connected via the iGPU". [COM/prensa] https://www.notebookcheck.net/14-inches-with-the-GeForce-RTX-5080-Laptop-Asus-ROG-Zephyrus-G14-2025-review.1014019.0.html
- **USB-C derecho → dGPU.** Mantiene la dGPU despierta y estropea la suspensión en Windows. [COM] https://note.com/kaede35/n/n9835392a0b53 (2025-06-10)
  - [INF] Coincide con que solo ese puerto anuncia G-SYNC.
- **HDMI → dGPU.** En un GA403WR con Linux en modo híbrido, el panel (eDP-1) va por amdgpu, mientras que HDMI-A-1 y DP-9 van por NVIDIA. [COM] https://github.com/jhnhnsn/linux-asus-g14-ga403wr
- **El panel interno sigue al MUX:** con `gpu_mux_mode=0` (dGPU directa), tras reiniciar, el panel pasa a NVIDIA como eDP-2. [COM] misma URL.
  - En modo híbrido el panel va siempre por la 890M. Advanced Optimus solo lo conmuta dinámicamente en Windows nativo. [COM]
- **[INF] Para VFIO:**
  - En modo híbrido, un invitado con la RTX puede manejar **directamente** un monitor externo por HDMI o por el USB-C derecho, con su G-Sync/VRR nativo.
  - Esos puertos dejan de funcionar con `dgpu_disable=1`.
  - Y lo que se conecte a ellos mantiene la dGPU despierta.

---

## 8. Advanced Optimus y Dynamic Boost dentro de una VM

- **Advanced Optimus:** no hay evidencia directa ni a favor ni en contra.
  - La conmutación automática de Microsoft exige un dispositivo ACPI de mux (métodos DMQU/DMCF/DMSL, con `_DEP` en ambas GPU) y que el SO controle las dos GPU. [DOC] https://learn.microsoft.com/en-us/windows-hardware/drivers/display/automatic-display-switch
  - **[INF] En un invitado no es posible:** solo tiene la dGPU y no tiene ese ACPI.
- **Dynamic Boost:** necesita soporte de la SBIOS. [DOC] https://download.nvidia.com/XFree86/Linux-x86_64/595.84/README/dynamicboost.html
  - En la práctica pasa por el dispositivo ACPI NVDA0820 en `\_SB.NPCF`, que no es hijo PCIe de la GPU. [COM] https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1162
  - **[INF] En la VM cabe esperar solo el TGP base: 75 W en lugar de 90 W en el GA403WP.** Es una pérdida de rendimiento moderada, no un bloqueo.

---

## 9. Anti-cheat y DRM en VM (2026)

**Bloqueo explícito de VM, según el soporte oficial:**
- **Riot Vanguard (Valorant, LoL, 2XKO):** "Riot Vanguard is not supported in virtual machine environments". [DOC] https://support.riotgames.com/en-us/riot/client/error-van-9100 (2026-07-16)
  - Además exige fTPM; un dTPM no basta para VAN:RESTRICTION. [DOC] https://support.riotgames.com/riot/client/tpm-20-guide
- **FACEIT:** el uso en VM aparece como prohibido. Solo se vio el fragmento de buscador porque la página dio 403. [DOC, no verificado] https://support.faceit.com/hc/en-us/articles/360015788779
  - TPM 2.0 y Secure Boot son obligatorios desde 2025-11-25, y se están desplegando IOMMU y VBS. [DOC] https://support.faceit.com/hc/en-us/articles/22851956652956
- **EA Javelin (Battlefield 6):** Secure Boot obligatorio; "Virtual Machines and Emulation" figura entre las técnicas que persigue. [DOC] https://www.ea.com/games/battlefield/battlefield-6/news/secure-boot-information
  - Existe un error 142 "Unable to run in a virtual machine". [COM] https://forums.ea.com/discussions/wrc-technical-issues-en/unable-to-run-in-a-virtual-machine-please-exit-the-vm-and-try-again-142/11940254

**Requisitos de plataforma (sin mención expresa de VM):**
- **Call of Duty (BO7/Warzone):** TPM 2.0 y Secure Boot obligatorios, con atestación en el servidor. [DOC] https://support.activision.com/articles/trusted-platform-module-and-secure-boot
- **EAC/BattlEye:** depende de cada desarrollador. [DOC] https://battleye.com/support/faq
  - VRChat dice que EAC "generally fails" en VM. La solución que propone (ocultar el vendor ID) **queda excluida por las restricciones del proyecto**. [DOC] https://docs.vrchat.com/docs/using-vrchat-in-a-virtual-machine
  - Hay casos de expulsión en Fortnite y avisos de baneo en R6 [COM] https://forums.unraid.net/topic/133384-blocked-by-battleye-for-virtual-machine ; https://forum.level1techs.com/t/warning-dont-play-battleye-multiplayer-games-in-a-vm-you-could-be-banned-rainbow-six-is-a-definite-ban/160059

**Lo que no funciona:**
- **No se ha encontrado ningún título que admita oficialmente una VM** ni ningún proveedor que acepte un vTPM (swtpm). [INF, por ausencia]
- [INF] Riot exige fTPM y Activision atesta en el servidor, así que el EK de swtpm (firmado por una CA local) probablemente falle además de la detección de VM.

**DRM:**
- PlayReady SL3000 y Netflix 4K exigen HDCP 2.2 en todas las pantallas. [DOC] https://help.netflix.com/en/node/23931 ; https://learn.microsoft.com/windows/uwp/audio-video-camera/hardware-drm
- [INF] Por Looking Glass o SPICE no hay HDCP, así que cabe esperar calidad reducida. Con la RTX y un monitor externo HDCP podría funcionar. **No verificado.**

---

## 10. VBS/HVCI dentro de un invitado KVM en AMD (Zen 5)

- **Windows 11 activa la integridad de memoria por defecto en instalaciones limpias** con hardware compatible (Zen 2+, virtualización disponible). [DOC] https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/oem-hvci-enablement (2026-06-12)
  - [INF] Si se expone `svm` al invitado, puede activarse sola y pagar el coste de la virtualización anidada.
- **Requisitos:** `kvm_amd nested=1` y `svm` en el modelo de CPU.
  - Red Hat soporta la virtualización anidada de forma limitada (sobre todo WSL2 en Windows L1). [DOC] https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/creating-nested-virtual-machines_configuring-and-managing-virtualization
  - Hay fallos abiertos de VBS en EPYC. [DOC] https://issues.redhat.com/browse/RHEL-50779
- **Enlightenments de QEMU:**
  - `hv-evmcs` es solo para Intel.
  - `hv-emsr-bitmap`, `hv-tlbflush-direct` y `hv-avic` sirven para AMD.
  - [DOC] https://qemu.googlesource.com/qemu/+/refs/heads/master/docs/system/i386/hyperv.rst
- **Coste medido (EPYC Zen 2, Win11 25H2, noviembre de 2026):**
  - Solo con los hv básicos: +52 % al crear procesos y +92 % en escrituras de ficheros.
  - Con todos los enlightenments: +22 % y +14 %. La CPU pura no cambia.
  - En Zen 5, el personal de Proxmox no reprodujo el cuelgue de `invtsc`.
  - [COM] https://forum.proxmox.com/threads/windows-vbs-hvci-credential-guard-on-pve-9-2-amd-epyc-and-intel-xeon-test-results-hv-reenlightenment-vs-live-migration-and-questions.187576/
- **Causa:** KVM aún no expone MBEC/GMET al invitado anidado, y Windows recurre a una emulación lenta. [COM] https://forum.proxmox.com/goto/post?id=876057
  - El parche de Bonzini (v4, 2026-04-28) añade GMET anidado. [DOC] https://patchew.org/linux/20260428110946.11466-1-pbonzini@redhat.com/
  - Con él hubo invitados en AMD que no arrancaban en marzo y abril. [COM] https://lkml.iu.edu/2604.3/09856.html
  - **No se ha verificado si está integrado.**
- **No hay benchmarks de juegos con VBS anidado en Zen 5.** En nativo, VBS/HVCI cuesta entre el 0 y el 10 %. [COM] https://www.tomshardware.com/news/windows-11-gaming-benchmarks-performance-vbs-hvci-security
- **[INF] Recomendación:**
  - VM personal: VBS activado, con todos los enlightenments; la seguridad pesa más.
  - VM de juego: valorarlo según el coste medido en el propio equipo.
  - Kernel DMA Protection (que exige FACEIT) probablemente no esté disponible en la VM. [COM] mismo hilo de Proxmox.

---

## 11. Suspensión (s2idle) con un invitado VFIO

- **Suspender una VM (S3/S4) con un dispositivo asignado no está soportado.** Alex Williamson: "we do not support suspending a VM (S3/S4) with an assigned device attached". [DOC] https://bugzilla.redhat.com/show_bug.cgi?id=1373805
- **libvirt rechaza `save`/`managedsave` con hostdev PCI.** [DOC] https://bugzilla.redhat.com/show_bug.cgi?id=1942315
- **Suspender el anfitrión con el invitado en marcha:** hay casos de no despertar y de estado del dispositivo perdido. La solución de la comunidad es un inhibidor de suspensión mientras la VM está en marcha. [COM] https://listman.redhat.com/archives/vfio-users/2016-October/003235.html
- **QEMU solo admite `cpr-reboot` después de un `guest-suspend-ram`** iniciado por el propio invitado. [DOC] https://qemu.googlesource.com/qemu/+/0cb51c183a91e882b10ead4ddf2321296a537c47
- **s2idle de Strix Point en el G14 2025:**
  - Solo s2idle, sin S3. Residencia en sueño hardware del 71–98,7 %.
  - Cuelgues en suspensiones largas atribuidos a nvidia, que se arreglan descargándolo antes de dormir.
  - Hay un bloqueo del anillo MES de amdgpu al reanudar que sigue abierto.
  - [COM] https://github.com/jhnhnsn/linux-asus-g14-ga403wr
- **Riesgos en máquinas parecidas:**
  - Cuelgues de s2idle con nvidia-open en los kernels 7.0–7.2. [COM] https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1117
  - En el **ProArt PX13 (HX 370 + RTX 4050)**, S0ix corrompe el puerto raíz de la dGPU (cabecera 7f). Limonciello (AMD) lo atribuye probablemente al firmware de ASUS/AGESA, sin quirk disponible. [DOC/COM] https://lkml.iu.edu/2604.0/04180.html ; https://lkml.iu.edu/2604.0/05500.html
- **No se han encontrado cifras de consumo en suspensión (mW) del G14 2025.**
- **[INF] Buenas prácticas para Genesis:**
  1. Mientras la VM de juego tenga la RTX, mantener un `systemd-inhibit` desde un hook de libvirt.
  2. Al cerrar la tapa con la VM de juego activa, hacer `shutdown` limpio del invitado (o hibernar Windows dentro del invitado), luego `dgpu_disable=1` y después suspender el anfitrión.
  3. La VM personal, sin dispositivos asignados, puede seguir en marcha durante la suspensión del anfitrión (QEMU se congela con él) o guardarse con `managedsave`.
  4. **No suspender nunca con la RTX encendida en vfio-pci** (riesgo PX13 + Blackwell D3cold→D0).

---

## 12. Veredicto por arquitectura

### A) Invitado Windows con la RTX por VFIO manejando el panel directamente (MUX en modo dGPU)

**Veredicto: NO VIABLE para el uso diario. Como modo especial, solo con reservas fuertes.**
- Cambiar el MUX exige reiniciar. [DOC] ABI asus-wmi y asus-armoury.
- Con el MUX en dGPU, `dgpu_disable` devuelve -EBUSY, así que la RTX no se puede apagar. Rompe la restricción de batería mientras dure ese modo. [DOC] asus-armoury.c
- El anfitrión se queda sin panel. [COM] El panel pasa a eDP-2 de NVIDIA (repo del GA403WR).
- En el invitado no hay Advanced Optimus ni Dynamic Boost (sección 8). [INF] El control de brillo por ACPI del panel probablemente tampoco funcione.
- El reset de Blackwell sigue siendo un riesgo.
- **No se ha encontrado ningún informe de un portátil que maneje su panel eDP desde una VM.** [INF, por ausencia]

### B) RTX por VFIO y escritorio del anfitrión en la 890M con Looking Glass

**Veredicto: VIABLE CON RIESGO. Es el candidato principal para el modo de juego.**
- **A favor:**
  - Hay precedente con la 5070 Laptop y LG en un Framework 16. [COM]
  - KVMFR/DMABUF está recomendado para iGPU AMD. [DOC]
  - 64 MiB bastan para 2880x1800 en SDR. [DOC/INF]
  - La topología de Strix Point da a la dGPU su propio puerto raíz. [DOC/COM]
  - Con el HDMI cableado a la dGPU, un dummy HDMI sirve para B7 sin depender de B8-rc1. [COM/INF]
- **En contra:**
  - Riesgo de reset de Blackwell en GB206 sin verificar.
  - Inestabilidad y Code 43 en uno de los dos Framework.
  - Sin VRR ni G-Sync a través de LG. [DOC, por ausencia]
  - Sin Dynamic Boost: 75 W.
  - La RTX encendida mientras la VM de juego está activa, lo cual es aceptable.
  - B8 (IDD/HDR) todavía es rc.
- **Condición:** superar las pruebas P1–P6 de la sección 13.

### C) Invitado Windows con GPU virtual para el día a día y la RTX añadida a demanda

**Veredicto: VIABLE en frío; NO VIABLE en caliente.**
- **Día a día:** viogpudo/QXL solo 2D. No hay driver 3D para Windows en upstream. [DOC] Windows renderiza por CPU (WARP) [PREV]; sirve para ofimática y navegación, pero la carga de la CPU será notable a 2880x1800 a 120 Hz.
  - [INF] La IDD de LG B8 con fallback por software podría servir también aquí. No verificado.
- **"RTX a demanda":** solo apagando la VM, conectando la GPU y arrancándola de nuevo. La conexión en caliente no tiene informes recientes y en Blackwell provoca un FLR al extraerla (sección 5.4). [INF]
- **[INF] Variante recomendada:** dos perfiles libvirt del mismo invitado (con y sin hostdev) sobre el mismo disco, alternando con un reinicio de la VM.

### D) Las dos GPU pasadas al invitado

**Veredicto: NO VIABLE.**
- La 890M muestra el escritorio del anfitrión en el panel; pasarla deja al anfitrión sin pantalla. [INF]
- El passthrough de la 890M a Windows da Error 43 y vuelve tras reiniciar el invitado. [COM] https://forum.proxmox.com/posts/807349/
- No hay SR-IOV en la 890M. [DOC/COM]

### E) Dos invitados Windows (Personal y Gaming) con traspaso controlado de la RTX

**Veredicto: VIABLE si la RTX es exclusiva de "Gaming"; el traspaso entre invitados es CONDICIONAL.**
- "Personal" usa la GPU virtual (como C) y "Gaming" la RTX con LG (como B). Esto es viable y separa bien la confianza. [INF]
- Cada traspaso implica liberar el dispositivo y hacer un FLR, la ruta exacta del bug de Blackwell. Si el GB206 está afectado, cada traspaso puede obligar a reiniciar o a un ciclo `dgpu_disable`. [INF, sección 3]
- **No usar `reset_method` vacío entre dos invitados**: filtraría VRAM/estado entre dominios de confianza. [INF]
- Dynamic Boost, VRR por LG y anti-cheat (Vanguard/FACEIT/Javelin) quedan igual de limitados que en B.

### F) Windows nativo con compartimentación Hyper-V

**Veredicto: TÉCNICAMENTE EL MÁS ROBUSTO para juegos, batería y suspensión, pero INVIERTE la premisa del proyecto.**
- Conserva Advanced Optimus, Dynamic Boost, G-Sync, Modern Standby y la gestión de energía de NVIDIA, y permite los juegos con anti-cheat. [INF]
- DDA y GPU-P no están soportados en Windows 11 cliente. [DOC] Las VM Hyper-V de compartimentación irían sin GPU; Sandbox tiene vGPU pero es efímero. [DOC] Application Guard ya no existe desde 24H2. [DOC] https://learn.microsoft.com/deployedge/microsoft-edge-security-windows-defender-application-guard
- La confianza recae en el Windows anfitrión.

### G) Híbridos

1. **Arranque dual "modo consola" (Windows nativo en su propia partición o disco).**
   - **Veredicto: VIABLE, y es la única vía legítima para los títulos con Vanguard, FACEIT o Javelin.** [DOC, sección 9]
   - Cuesta un reinicio.
   - [INF] Exige su propio cifrado (BitLocker) y que no monte los volúmenes de Linux. Es un dominio de confianza separado.
2. **Streaming de la VM de juego a la VM personal (Sunshine/Apollo → Moonlight).**
   - **Veredicto: POSIBLE, PERO INFERIOR.** Añade codificación y decodificación, y la VM personal no tiene decodificación por hardware. [INF]
   - Mejor Moonlight en el anfitrión (VCN de la 890M) o LG. No hay medidas de latencia. [COM, por ausencia]
3. **Monitor externo cableado a la dGPU (HDMI o USB-C derecho) manejado por la VM de juego.**
   - **Veredicto: VIABLE Y RECOMENDABLE en el escritorio.** Una sola copia, G-Sync/VRR nativo de la propia GPU y no hace falta dummy. [COM, cableado de la sección 7; INF]
   - Con `dgpu_disable=1` esos puertos no funcionan, lo cual es coherente con el ahorro.

**Arquitectura recomendada [INF]:**
- Anfitrión Ubuntu en modo híbrido permanente (MUX en iGPU).
- La RTX apagada por `dgpu_disable` por defecto.
- VM "Personal" con GPU virtual.
- VM "Gaming" con la RTX por VFIO, vista con LG en el panel (B) o en un monitor externo por HDMI/USB-C derecho (G3).
- Arranque dual de Windows nativo solo para los títulos con anti-cheat que bloquea VM (G1).

---

## 13. Pruebas pendientes en el propio GA403WP

Todas son no destructivas y se harían con el anfitrión Ubuntu ya instalado:

| # | Prueba | Criterio de éxito |
|---|---|---|
| P1 | Volcado de los grupos IOMMU | GPU (y su HDA) solas en su grupo, sin ACS override |
| P2 | `DGPU_POWER_STATE` y `dgpu_disable=1` con la GPU sin driver y con vfio-pci | Desaparece del bus PCI y el consumo baja; medirlo con `upower`/RAPL/batería |
| P3 | `dgpu_disable=0` + rescan, 20 ciclos | La GPU vuelve con el mismo BDF y se vincula a vfio-pci |
| P4 | Arrancar y apagar la VM de juego 20 veces (apagado limpio) y hacer 3 `destroy` forzados | Sin "not ready 65535ms", sin cabecera 7f y la GPU usable en el siguiente arranque. Si falla, comprobar si P3 la recupera sin reiniciar el portátil |
| P5 | D3cold con vfio-pci sin VM (`power_state`, `runtime_status`) | `D3cold` y consumo equivalente a P2. Si no, usar `dgpu_disable` |
| P6 | Ciclo de suspensión: apagar la VM, `dgpu_disable=1`, s2idle y reanudar, 10 veces | Reanuda bien y la dGPU vuelve con P3 |
| P7 | LG B7 con dummy HDMI frente a B8-rc1 IDD a 2880x1800 a 120 Hz | UPS/FPS estables y latencia aceptable |
| P8 | Fijar un kernel probado y anotar la versión del driver del invitado | Reproducibilidad |

---

## 14. Lagunas que siguen abiertas

- Si el GB206 de portátil sufre el bug de reset (sección 3.4).
- Grupos IOMMU, D3cold y FLR en ningún GA403W\*.
- Si los kernels de Ubuntu activan `CONFIG_ASUS_WMI_DEPRECATED_ATTRS`, y qué significa `DGPU_POWER_STATE` con vfio-pci.
- Cuándo saldrá la versión final de B8 y si habrá VRR en LG.
- Consumo de la RTX en reposo bajo un invitado Windows.
- Consumo en s2idle del G14 2025.
- Si los parches de GMET anidado están integrados, y benchmarks de VBS anidado en Zen 5.
- Comportamiento de PlayReady y Widevine con passthrough.
- Redacción exacta de FACEIT y EAC (403).
