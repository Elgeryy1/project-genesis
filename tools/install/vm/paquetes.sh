#!/usr/bin/env bash
# =============================================================================
# paquetes.sh — Instala en el Ubuntu del SSD lo necesario para la VM de Windows
# (Project Genesis, Hitos 3 y 4): QEMU con KVM, firmware UEFI con Secure Boot,
# TPM emulado (swtpm) y cage, un compositor Wayland de una sola ventana que
# muestra la VM a pantalla completa en el panel del portátil.
#
# Uso (root, en WSL, con el SSD conectado): bash paquetes.sh
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
. "$(dirname "${BASH_SOURCE[0]}")/lib-chroot.sh"
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap desmontar_raiz EXIT

paso "Paquetes de la VM en el Ubuntu del SSD"
montar_raiz
PAQ=(qemu-system-x86 qemu-system-gui qemu-utils ovmf swtpm swtpm-tools
     cage libgl1-mesa-dri libegl1 libgles2
     # Controladores Mesa de verdad: sin ellos cage no inicia EGL en la GPU AMD
     # («DRI2: failed to load driver», 2026-12-04). Con --no-install-recommends
     # no entraban.
     mesa-libgallium libegl-mesa0 libgbm1 mesa-vulkan-drivers)
# Si una instalación anterior se cortó, terminarla antes de seguir.
chroot "$MNT" dpkg --configure -a
chroot "$MNT" apt-get update -qq
chroot "$MNT" apt-get install -y -qq -f >/dev/null
chroot "$MNT" apt-get install -y -qq --no-install-recommends "${PAQ[@]}" >/dev/null
chroot "$MNT" apt-get clean
for b in usr/bin/qemu-system-x86_64 usr/bin/qemu-img usr/bin/swtpm usr/bin/cage \
         usr/share/OVMF/OVMF_CODE_4M.secboot.fd usr/share/OVMF/OVMF_VARS_4M.ms.fd; do
    [ -e "$MNT/$b" ] && echo "Presente: /$b" || parada "falta /$b."
done
ls "$MNT"/usr/lib/x86_64-linux-gnu/dri/radeonsi_dri.so >/dev/null 2>&1 ||
    ls "$MNT"/usr/lib/x86_64-linux-gnu/libgallium*.so >/dev/null 2>&1 || parada "no está el controlador radeonsi de Mesa."
echo "Mesa: $(ls "$MNT"/usr/lib/x86_64-linux-gnu/dri/ 2>/dev/null | tr '
' ' ')"
ls "$MNT"/usr/lib/x86_64-linux-gnu/libgallium*.so 2>/dev/null || true
ls "$MNT"/usr/lib/x86_64-linux-gnu/qemu/ui-gtk.so "$MNT"/usr/lib/x86_64-linux-gnu/qemu/ui-sdl.so 2>/dev/null ||
    ls "$MNT"/usr/lib/x86_64-linux-gnu/qemu/ | grep -E '^ui-' || true
echo "QEMU: $(chroot "$MNT" qemu-system-x86_64 --version | head -1)"
echo "swtpm: $(chroot "$MNT" swtpm --version | head -1)"
df -h "${MNT:-/}" | tail -1
