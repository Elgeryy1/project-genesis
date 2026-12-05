# SOURCES — bibliografía consolidada

Fuentes citadas en `../research/findings/`, `ARCHITECTURE.md` y `adr/`, deduplicadas y agrupadas por tema, más las que se comprobaron al redactar los documentos de investigación el 2026-12-04.

**Cómo leer esta lista**

- La etiqueta indica el **tipo de fuente**: **[DOC]** documentación oficial, código fuente, repositorio, lista de correo del kernel o seguimiento de errores del proyecto; **[COM]** foros, prensa, blogs y wikis de terceros. La etiqueta de cada *afirmación* está en el documento que la usa; una fuente [DOC] puede sostener una afirmación [INF].
- **«V»** = página abierta y comprobada de nuevo el 2026-12-04. Sin «V», la fuente la citó la investigación previa y no se ha vuelto a abrir.
- Los enlaces a código con commit fijo apuntan a esa revisión; los ficheros concretos se citan en `../research/findings/ghelper-asus-linux.md`.

## 0. Fuentes internas (medidas en el equipo)

| Fuente | Qué contiene | Tipo |
|---|---|---|
| `../hardware/g14-ga403wp/inventory/2026-12-04-windows/inventory.md` y `inventory.json` | Inventario sin privilegios del G14 en Windows: BIOS, CPU, memoria, GPU, pantalla, seguridad, disco, energía, G-Helper | [MED] |
| `../tools/diagnostics/windows/Get-GenesisInventory.ps1` | Script que generó el inventario | Código del proyecto |
| `../research/findings/*.md` | Las tres revisiones de 2026: GPU, G-Helper/ASUS/Linux, competencia y agentes | Investigación consolidada |
| `../research/CONSOLIDATION.md` | Contradicciones entre investigaciones y su resolución | Investigación consolidada |
| `../research/inputs/A-g14-consola/g14-consola/SOURCES.md`, `../research/inputs/B-g14-virtualizacion/SOURCES.md`, `../research/inputs/C-g14-xbox-investigacion/SOURCES.md` | Bibliografías completas de las investigaciones A, B y C. No se copian aquí: lo que se usa de ellas ya está en `findings/`; el resto es [PREV] | Investigación previa |

## 1. Xbox

- [COM] V https://gameinformer.com/b/news/archive/2013/05/21/microsoft-s-bold-os-approach — Multerer: tres VM (host, compartida, exclusiva).
- [DOC] V https://learn.microsoft.com/en-us/windows/uwp/xbox-apps/system-resource-allocation — reparto de CPU, GPU y memoria para UWP en Xbox (página archivada).
- [DOC] V https://news.xbox.com/en-us/2020/03/16/xbox-series-x-tech/ — memoria de Series X y Quick Resume.
- [DOC] V https://www.platformsecuritysummit.com/2019/speaker/chen/ — resumen de la charla de Tony Chen.
- [COM] V https://xboxoneresearch.github.io/wiki/faq — Hydra, HostOS, SystemOS, GameOS, XVD, ranuras de arranque.
- [COM] https://xboxoneresearch.github.io/wiki/_files/bluehat-2019-the-xbox-one-story/source.txt — transcripción comunitaria de la charla de Chen.
- [COM] https://blog.3mdeb.com/2019/2019-10-22-psec-2019/ — crónica de la charla de Chen.
- [DOC] https://hc32.hotchips.org/assets/program/conference/day1/HotChips2020_GPU_Microsoft_Jeff_Andrews_v2.pdf — Hot Chips 32 (leído solo en extractos).
- [DOC] https://devdocs.xbox.com/build/console-features/memory — memoria del GDK (redirige; extractos).
- [DOC] https://news.xbox.com/news/xbox-series-x-glossary y https://news.xbox.com/en-us/?p=11109 — glosario y artículos de Xbox Wire.
- [COM] https://www.gematsu.com/2020/03/xbox-series-x-technology-overview-glossary-and-loading-times-and-quick-resume-tech-demo-videos
- [COM] https://anandtech.com/show/15994 y https://www.anandtech.com/show/16217/the-xbox-series-x-review-ushering-in-next-gen/3 — reparto 13,5/2,5 GB y Hot Chips.
- [COM] https://gamingbolt.com/15-xbox-series-x-and-ps5-tech-details-that-the-layman-gamer-probably-doesnt-care-about/6
- [COM] https://www.trueachievements.com/news/xbox-quick-resume-guide
- [COM] https://www.keysight.com/blogs/en/tech/nwvs/2026/05/27/security-highlight-breaking-the-unhackable-xbox-one — «Bliss», 2026.
- [COM] https://www.tomshardware.com/news/microsoft-pluton-processor-intel-adopt-amd-security-approach
- [COM] https://www.techradar.com/computing/gaming-pcs/microsofts-rog-xbox-ally-will-feature-a-new-xbox-full-screen-experience-to-finally-rival-the-steam-decks-ease-of-use-and-more-windows-11-gaming-handhelds-will-get-it-too
- [COM] https://www.notebookcheck.net/Microsoft-s-new-Xbox-full-screen-experience-does-not-improve-the-gaming-performance.1141838.0.html
- Citadas por A, B o C y no reabiertas: historia oral de Dave Cutler, https://archive.computerhistory.org/resources/access/text/2018/10/102717163-05-01-acc.pdf; Frank Savage en Build 2014 (vía https://wccftech.com/xbox-one-architecture-explained-runs-windows-8-virtually-indistinguishable/); Xbox April 2026 update, https://news.xbox.com/en-us/2026/04/30/april-xbox-update-2026/.

## 2. Hardware del G14 GA403WP

- [DOC] https://rog.asus.com/laptops/rog-zephyrus/rog-zephyrus-g14-2025/ y https://rog.asus.com/bd/laptops/rog-zephyrus/rog-zephyrus-g14-2025/spec — especificaciones del modelo.
- [DOC] https://rog.asus.com/articles/rog-gaming-laptops/the-complete-list-of-geforce-gpu-power-specifications-for-2025-rog-and-tuf-gaming-laptops/ — TGP y Dynamic Boost del GA403WP.
- [COM] https://www.notebookcheck.net/14-inches-with-the-GeForce-RTX-5080-Laptop-Asus-ROG-Zephyrus-G14-2025-review.1014019.0.html — puertos y GPU (GA403WW).
- [COM] https://note.com/kaede35/n/n9835392a0b53 — USB-C derecho cableado a la dGPU.
- [COM] https://github.com/jhnhnsn/linux-asus-g14-ga403wr, https://github.com/navik61/rog-zephyrus-g14-ga403wm-arch-niri, https://github.com/Mhsbrian/OpenBook/blob/main/docs/kernel.md — Linux en modelos hermanos (no hay informe del WP).
- [DOC] https://lkml.iu.edu/2604.0/04180.html y https://lkml.iu.edu/2604.0/05500.html — topología Strix Point con dGPU NVIDIA y S0ix en el ProArt PX13.

## 3. G-Helper, ASUS y Linux

- [DOC] https://github.com/seerge/g-helper/blob/f4b1435fecdee4b6bf4e9c0efa1d25944a8237b6 — código de G-Helper analizado (AsusACPI, GPUModeControl, FanSensorControl, AppConfig, NvidiaSmi).
- [DOC] Issues y discusiones de G-Helper: https://github.com/seerge/g-helper/discussions/2626, https://github.com/seerge/g-helper/issues/4086, https://github.com/seerge/g-helper/issues/5487, https://github.com/seerge/g-helper/issues/5547, https://github.com/seerge/g-helper/issues/6132, https://github.com/seerge/g-helper/issues/6241, https://github.com/seerge/g-helper/issues/6362, https://github.com/seerge/g-helper/issues/6371
- [DOC] https://github.com/torvalds/linux/blob/v7.4-rc5 — asus-wmi, asus-armoury, asus-nb-wmi, Kconfig y ABI en v7.4-rc5.
- [DOC] https://kernel.org/doc/Documentation/ABI/testing/sysfs-platform-asus-wmi y https://gbmc.googlesource.com/linux/+/refs/heads/master/drivers/platform/x86/asus-armoury.c
- [DOC] Lista del kernel sobre asus-armoury y `dgpu_disable`: https://lkml.iu.edu/2511.0/00953.html, https://lkml.iu.edu/2601.2/06032.html, https://lkml.iu.edu/2605.1/08201.html, https://lkml.iu.edu/hypermail/linux/kernel/2108.0/00627.html
- [COM] https://www.phoronix.com/news/ASUS-Armoury-More-Hardware
- [COM] https://discourse.ubuntu.com/t/26-04-lts-resolute-raccoon-shipping-with-the-final-7-0-linux-kernel/80838 — Ubuntu 26.04 con Linux 7.0.
- [DOC] https://github.com/OpenGamingCollective/asusctl (commit `f96a174`), https://github.com/OpenGamingCollective/cardwire, https://opengamingcollective.github.io/cardwire/print.html
- [DOC] https://gitlab.com/asus-linux/supergfxctl, https://asus-linux.org/manual/supergfxctl-manual, https://asus-linux.org/faq/; [COM] https://gitlab.com/asus-linux/supergfxctl/-/issues/165, https://gitlab.com/asus-linux/supergfxctl/-/issues/178
- [DOC] https://github.com/utajum/g-helper-linux (commit `d8d4608`) y https://github.com/itsameandrea/rog-helper (commit `c3433bf`) — ports de G-Helper a Linux.
- [DOC] https://download.nvidia.com/XFree86/Linux-x86_64/595.84/README/dynamicboost.html — Dynamic Boost exige soporte de la SBIOS.

## 4. GPU: reinicio de Blackwell, VFIO y energía de la dGPU

- [DOC] https://lkml.iu.edu/2604.2/01326.html, https://ratatoskr.run/linux-pci/2026/04/3521924/t, https://patchew.org/linux/20260416070707.3242381-1-yuan.gao@ucloud.cn/, https://lkml.iu.edu/2602.1/08091.html, https://raw.githubusercontent.com/torvalds/linux/master/drivers/pci/quirks.c — FLR en Blackwell y quirks.
- [COM] https://forum.level1techs.com/t/do-your-rtx-5090-or-general-rtx-50-series-has-reset-bug-in-vm-passthrough/228549?page=2 y ?page=3
- [COM] https://forums.developer.nvidia.com/t/rtx-5070-ti-gpu-passthrough-fails-in-proxmox-stuck-in-d3-flr-reset-loop-device-becomes-unresponsive-ffff/370541
- [COM] https://forums.developer.nvidia.com/t/rtx-pro-6000-blackwell-max-q-10de-2bb4-flr-fails-on-vfio-pci-release-after-kvm-guest-shutdown-gpu-inaccessible-until-cold-power-cycle/386790
- [COM] https://labs.cloudrift.ai/research/bug-bounty-nvidia-reset-bug
- [COM] https://forum.proxmox.com/threads/gpu-passthrough-hang-lockup-after-kernel-update-%E2%80%94-rtx-5070-ti-gb203-blackwell-%E2%80%94-7-0-6-2-pve-regression.184197/, https://forum.proxmox.com/threads/pcie-passthrough-crashes-host.184188/
- [DOC] https://bugzilla.proxmox.com/show_bug.cgi?id=7374, https://bugzilla.proxmox.com/show_bug.cgi?id=7548
- [COM] https://forums.unraid.net/topic/195807-rtx-5090-gb202-passthrough-stable-gpu-no-audio-reset-bug-isolated/, https://forums.unraid.net/topic/111647-hotplug-guest-gpu/
- [COM] https://github.com/farhanjml/proxmox-blackwell-gpu-passthrough — módulo que borra `require_direct`; citado para **evitarlo** (ADR-0007).
- [COM] https://www.tomshardware.com/pc-components/gpus/nvidia-releases-emergency-rtx-5060-series-firmware-to-fix-blank-screens-on-reboot
- [DOC] https://github.com/gnif/vendor-reset — solo AMD.
- [COM] https://community.frame.work/t/framework-16-gen-2-nvidia-passthrough/79526, https://community.frame.work/t/framework-16-dynamic-nvidia-dgpu-passthrough-support-sanity-check/80456, https://github.com/T-vK/MobilePassThrough/blob/a1fb73404f304c4b7d131ea8d19fcb1ccc5d1a7b/README.md, https://lantian.pub/en/article/modify-computer/laptop-muxed-nvidia-passthrough.lantian/ — portátiles.
- [COM] https://asus-linux.org/guides/vfio-guide/
- [DOC] https://lkml.iu.edu/hypermail/linux/kernel/2205.2/04617.html, https://lkml.iu.edu/hypermail/linux/kernel/2208.3/05891.html, https://github.com/ctrliq/kernel-src-tree/commit/7ab5e10eda02da1d9562ffde562c51055d368e9c — D3cold con vfio-pci.
- [COM] https://forum.level1techs.com/t/solved-gpu-passthrough-dynamically-allocating-dgpu-to-vm/219431 — consumo con vfio-pci sin VM.
- [COM] https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1117, https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1162, https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1300 — s2idle y NVPCF.
- [DOC] https://libvirt.org/pci-hotplug.html, https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/managing-virtual-devices_configuring-and-managing-virtualization, https://listman.redhat.com/archives/libvir-list/2020-February/198033.html — conexión en caliente.
- [COM] https://listman.redhat.com/archives/vfio-users/2017-March/003774.html, https://listman.redhat.com/archives/vfio-users/2017-November/004352.html
- [DOC] https://bugzilla.redhat.com/show_bug.cgi?id=1942315 — `managedsave` rechazado con hostdev PCI.
- [DOC] https://www.qemu.org/docs/master/devel/migration/vfio.html — migración de VFIO.
- [DOC] V https://pve.proxmox.com/wiki/PCI_Passthrough — grupos IOMMU, ACS override, remapeo de interrupciones.
- [DOC] V https://docs.unraid.net/unraid-os/using-unraid-to/create-virtual-machines/vm-setup y V https://docs.unraid.net/unraid-os/using-unraid-to/create-virtual-machines/overview-and-system-prep
- [COM] https://forum.proxmox.com/posts/807349/, https://github.com/isc30/ryzen-gpu-passthrough-proxmox — paso de iGPU Ryzen (sin 890M).

## 5. Pantalla: Looking Glass, monitores virtuales y escritorio remoto

- [DOC] V https://github.com/gnif/LookingGlass (licencia GPL-2.0 y actividad comprobadas con la API de GitHub)
- [DOC] https://looking-glass.io/docs/B7/ivshmem_kvmfr, https://github.com/gnif/LookingGlass/releases, https://github.com/gnif/LookingGlass/releases/tag/B7
- [DOC] https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/requirements.rst, https://raw.githubusercontent.com/gnif/LookingGlass/B7/doc/install_libvirt.rst, https://raw.githubusercontent.com/gnif/LookingGlass/master/doc/requirements.rst, https://raw.githubusercontent.com/gnif/LookingGlass/master/doc/install_libvirt.rst
- [COM] https://forum.level1techs.com/t/looking-glass-b8-rc1-released/260162, https://forum.level1techs.com/t/looking-glass-b6-and-b7-rc1-not-working-with-new-kernels/222134
- [DOC] https://github.com/VirtualDrivers/Virtual-Display-Driver, https://github.com/ClassicOldSong/Apollo
- [DOC] https://learn.microsoft.com/en-us/windows-hardware/drivers/display/automatic-display-switch — conmutación de MUX en Windows.
- [DOC] https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/frame-rate-limited-to-30-fps, https://learn.microsoft.com/en-us/azure/virtual-desktop/graphics-encoding — RDP a 30 fps por defecto; AVC444.
- [COM] https://forum.proxmox.com/threads/proxmox-9-1-kernel-6-17-13-7-7-0-2-2-virtio-nic-offloading-broken-in-win-11.183525/ — Sunshine y NIC VirtIO.

## 6. GPU paravirtualizada, GPU-P y SR-IOV

- [DOC] https://www.qemu.org/docs/master/system/devices/virtio/virtio-gpu.html, https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/29870 — native context solo para invitados Linux.
- [DOC] https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943, https://github.com/virtio-win/kvm-guest-drivers-windows/pull/1753, https://github.com/virtio-win/kvm-guest-drivers-windows/issues/841 — sin controlador 3D virtio-gpu usable en Windows.
- [COM] https://github.com/utmapp/UTM/discussions/7801, https://www.linuxcompatible.org/story/triton-v06-brings-vulkan-and-directx-11-to-qemu-windows-games/
- [DOC] https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues — GPU-P solo con Windows Server 2025.
- [DOC] https://support.microsoft.com/help/4570006 — RemoteFX vGPU retirado.
- [COM] https://github.com/jamesstringerparsec/Easy-GPU-PV — archivado.
- [DOC] https://github.com/amd/MxGPU-Virtualization; [COM] https://www.tomshardware.com/pc-components/gpu-drivers/amd-releases-open-source-gim-driver-aimed-at-gpu-virtualization-support-for-mainstream-radeon-gpus-coming-later — sin SR-IOV en Radeon de consumo.
- [DOC] https://www.intel.com/content/www/us/en/support/articles/000093216/graphics/intel-uhd-graphics-family.html; [COM] https://phoronix.com/news/intel-nova-lake-graphics-sr-iov, https://community.intel.com/t5/Intel-Arc-Discrete-Graphics/Intel-Arc-Pro-B50-code-43-on-32-0-101-8515-driver/m-p/1744708 — SR-IOV de Intel.

## 7. Suspensión, VBS anidado y virtualización

- [DOC] https://bugzilla.redhat.com/show_bug.cgi?id=1373805 — S3/S4 del invitado con dispositivo asignado no soportado.
- [COM] https://listman.redhat.com/archives/vfio-users/2016-October/003235.html — suspender el anfitrión con VM en marcha.
- [DOC] https://qemu.googlesource.com/qemu/+/0cb51c183a91e882b10ead4ddf2321296a537c47 — `cpr-reboot`.
- [DOC] https://qemu.googlesource.com/qemu/+/refs/heads/master/docs/system/i386/hyperv.rst — enlightenments de Hyper-V en QEMU.
- [DOC] https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/creating-nested-virtual-machines_configuring-and-managing-virtualization
- [DOC] https://issues.redhat.com/browse/RHEL-50779, https://patchew.org/linux/20260428110946.11466-1-pbonzini@redhat.com/, https://lkml.iu.edu/2604.3/09856.html — VBS en EPYC y GMET anidado.
- [COM] https://forum.proxmox.com/threads/windows-vbs-hvci-credential-guard-on-pve-9-2-amd-epyc-and-intel-xeon-test-results-hv-reenlightenment-vs-live-migration-and-questions.187576/, https://forum.proxmox.com/goto/post?id=876057, https://forum.proxmox.com/goto/post?id=783933 — coste de VBS anidado.
- [COM] https://www.tomshardware.com/news/windows-11-gaming-benchmarks-performance-vbs-hvci-security — coste de VBS en nativo.
- [DOC] https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/oem-hvci-enablement — HVCI por defecto.
- [COM] https://cyberus-technology.de/en/articles/windows-11-on-chv/ — Windows 11 sobre Cloud Hypervisor.

## 8. Anti-trampas y DRM

- [DOC] https://support.riotgames.com/en-us/riot/client/error-van-9100, https://support.riotgames.com/riot/performance/error-van-138, https://support.riotgames.com/riot/client/tpm-20-guide
- [DOC] https://battleye.com/support/faq; [COM] https://forum.level1techs.com/t/warning-dont-play-battleye-multiplayer-games-in-a-vm-you-could-be-banned-rainbow-six-is-a-definite-ban/160059, https://forums.unraid.net/topic/133384-blocked-by-battleye-for-virtual-machine
- [DOC] https://docs.vrchat.com/docs/using-vrchat-in-a-virtual-machine
- [DOC] https://support.faceit.com/hc/en-us/articles/22851956652956, https://support.faceit.com/hc/en-us/articles/360015788779 (solo fragmento; la página dio 403)
- [DOC] https://support.activision.com/articles/trusted-platform-module-and-secure-boot, https://www.ea.com/games/battlefield/battlefield-6/news/secure-boot-information; [COM] https://forums.ea.com/discussions/wrc-technical-issues-en/unable-to-run-in-a-virtual-machine-please-exit-the-vm-and-try-again-142/11940254
- [DOC] https://help.netflix.com/en/node/23931, https://learn.microsoft.com/windows/uwp/audio-video-camera/hardware-drm — PlayReady SL3000 y HDCP.

## 9. Proyectos competidores y adyacentes

- Qubes OS: [DOC] https://www.qubes-os.org/news/2025/12/21/qubes-os-4-3-0-has-been-released/, https://qubes-os.org/news/2026/06/11/qubes-os-4-3-1-has-been-released/, https://doc.qubes-os.org/en/r4.3/user/templates/windows/qubes-windows-tools.html, https://current-qubes-docrtd.readthedocs.io/en/latest/user/templates/windows/qubes-windows-tools.html, https://doc.qubes-os.org/en/latest/developer/services/qrexec.html, https://www.qubes-os.org/doc/split-gpg, https://current-qubes-docrtd.readthedocs.io/en/latest/user/security-in-qubes/split-gpg-2.html; [COM] https://groups.google.com/g/qubes-announce, https://groups.google.com/g/qubes-devel/c/MeLYpHyLRHQ, https://groups.google.com/g/qubes-devel/c/7qDzq5c-iK4/m/O6wvfQZTAgAJ, https://forum.qubes-os.org/t/qubesos-gpu-passthrough/18477, https://forum.qubes-os.org/t/qubes-windows-tools-for-qubes-4-3-0/40542
- OpenXT: [DOC] V https://github.com/OpenXT/openxt, V https://github.com/OpenXT/bordel, V https://github.com/OpenXT/xenclient-oe (estado comprobado con la API de GitHub).
- Ghaf: [DOC] V https://github.com/tiiuae/ghaf (licencia), https://ghaf.tii.ae/givc/overview/, https://github.com/tiiuae/ghaf-givc, https://ghaf.tii.ae/ghaf/releases/ghaf-26031, https://ghaf.tii.ae/ghaf/releases/ghaf-26051/, https://ghaf.tii.ae/ghaf/overview/features/, https://ghaf.tii.ae/ghaf/overview/arch/adr/netvm/, https://ghaf.tii.ae/ghaf/scenarios/run_win_vm/
- Spectrum OS: [COM] https://inbox.spectrum-os.org/spectrum-devel/20251203-sandbox-v3-0-f16ae06a251e@gmail.com, https://inbox.spectrum-os.org/spectrum-devel/87bjk8kney.fsf@alyssa.is
- ChromeOS: [DOC] https://chromeos.dev/en/posts/bringing-steam-to-chromeos, https://chromeos.dev/en/posts/improving-vulkan-availability-with-venus, https://chromium.googlesource.com/crosvm/crosvm/+log, V https://github.com/google/crosvm (licencia); [COM] https://chromeunboxed.com/google-officially-ends-support-for-steam-on-chromebooks/
- Windows: [DOC] https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-configure-using-wsb-file, https://learn.microsoft.com/deployedge/microsoft-edge-security-windows-defender-application-guard; [COM] https://techcommunity.microsoft.com/blog/coreinfrastructureandsecurityblog/-/4395724, https://mc.merill.net/message/MC1459132, https://windowsreport.com/microsoft-gives-edge-users-a-deadline-to-replace-mdag-and-wip/, https://redmondmag.com/articles/2025/04/03/cloud-pc-designed-for-windows-365-now-available.aspx. La URL de Windows 365 Link en `competitive-and-agents.md` está partida por una coma; la base es https://techcommunity.microsoft.com/blog/windows-itpro-blog/windows-365-link (no reabierta).
- Bromium / HP Sure Click: [DOC] V https://www.hp.com/us-en/security/products.html, V https://www.hp.com/us-en/shop/tech-takes/hp-wolf-security-ai-powered-data-protection; [COM] https://en.wikipedia.org/wiki/Bromium, https://intelligentcio.com/wp-content/uploads/sites/20/2021/08/HP_Sure_Click_Enterprise_WP.pdf
- SINA: [DOC] https://www.secunet.com/en/loesungen/sina-workstation-s, https://www.secunet.com/fileadmin/user_upload/02_Downloads/Produkt-_und_Serviceseiten_Brosch%C3%BCren_und_Factsheets/SINA_Produkte/Technische_Info/Factsheets_Englisch/SINA_Workstation_S_Factsheet_EN.pdf
- Edera: [DOC] https://docs.edera.dev/overview/, https://arxiv.org/html/2501.04580v2; [COM] https://thenewstack.io/edera-adds-kvm-support/
- Virtualización de escritorio: [DOC] V https://github.com/winapps-org/winapps (licencia mixta), V https://github.com/winboat-org/winboat (MIT); [COM] https://www.theregister.com/2026/02/14/winapps_and_winboat/, https://blogs.vmware.com/workstation/, https://www.parallels.com/

## 10. Sistemas inmutables

- [DOC] https://github.com/systemd/particleos, https://fosdem.org/2026/events/attachments/DVVAV9-particle-os-from-trad-distro-to-immutable-image/slides/267652/fosdem_20_tcaoshr.pdf
- [DOC] https://www.collabora.com/news-and-blog/news-and-events/steamos-3-6-how-the-steam-deck-atomic-updates-are-improving.html; [COM] https://www.gamingonlinux.com/2026/03/steamos-3-8-0-preview-brings-initial-steam-machine-support-and-improvements-for-many-handhelds/page=1/
- [DOC] https://www.fedoraproject.org/wiki/Changes/BuildAtomicDesktopsWithKonflux; [COM] https://www.theregister.com/2026/04/29/fedora_44_countless_versions/
- [DOC] https://ubuntu.com/blog/canonical-launches-ubuntu-core-26; [COM] https://theregister.com/os-platforms/2026/11/20/ubuntu-core-desktop-targets-2804-debut-with-default-status-in-its-sights/5310837

## 11. MicroVM

- [DOC] https://github.com/microvm-nix/microvm.nix, https://github.com/containers/libkrun, https://github.com/firecracker-microvm/firecracker, https://github.com/superradcompany/microsandbox
- [COM] https://phoronix.com/news/cloud-hypervisor-52, https://phoronix.com/news/Cloud-Hypervisor-53, https://phoronix.com/news/Cloud-Hypervisor-54, https://phoronix.com/news/Cloud-Hypervisor-55, https://rywalker.com/research/firecracker
- [COM] https://katacontainers.io/blog/kata-containers-4-0-0-release-overview/, https://www.hpcwire.com/aiwire/2026/07/22/openinfras-kata-containers-4-0-brings-rust-runtime-to-ai-agent-sandboxing/

## 12. Agentes de IA y bóveda

- Sandboxes: [DOC] https://code.claude.com/docs/en/sandboxing, https://learn.chatgpt.com/docs/sandboxing, https://www.docker.com/blog/why-microvms-the-architecture-behind-docker-sandboxes/, https://www.docker.com/blog/docker-mcp-gateway-secure-infrastructure-for-agentic-ai/, https://vercel.com/docs/sandbox/concepts, https://gvisor.dev/; [COM] https://fly.io/learn/sprites-vs-e2b-vs-modal-vs-daytona/, https://vercel.com/kb/guide/vercel-sandbox-vs-cloudflare-sandbox
- Bóveda y credenciales: [DOC] https://github.com/Foxboron/ssh-tpm-agent, https://www.openssh.com/agent-restrict.html, https://man.openbsd.org/ssh-add, https://www.openssh.com/txt/release-8.2, https://git-scm.com/docs/git-config#Documentation/git-config.txt-gpgformat, https://manpages.debian.org/testing/p11-kit/p11-kit.8, https://www.redhat.com/en/blog/smart-card-forwarding-fedora, https://www.rfc-editor.org/rfc/rfc8693, https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens, https://docs.github.com/en/enterprise-server@3.22/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app, https://github.com/maxgoedjen/secretive; [COM] https://codeberg.org/obi/qubes-app-split-ssh, https://github.com/Qubes-Community/Contents/blob/9c0d278ab7f2283b1bfacd06150439891b11f9aa/docs/configuration/split-ssh.md

## 13. Inyección de prompts

- [DOC] https://arxiv.org/abs/2503.18813 (CaMeL), https://github.com/google-research/camel-prompt-injection, https://arxiv.org/abs/2506.08837 (patrones de diseño), https://ai.meta.com/blog/practical-ai-agent-security/ («Agents Rule of Two»)
- [COM] https://simonwillison.net/2023/Apr/25/dual-llm-pattern/, https://simonwillison.net/2025/Jun/13/prompt-injection-design-patterns/, https://simonwillison.net/2025/Nov/2/new-prompt-injection-papers/
