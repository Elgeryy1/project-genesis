#!/usr/bin/env bash
# =============================================================================
# preparar-primer-arranque.sh — Deja en el Ubuntu del SSD externo el
# inventario automático del primer arranque (Project Genesis, Hito 1).
#
# Se ejecuta como root en la distribución Ubuntu de WSL, con el disco conectado
# con «wsl --mount --bare» (lo hace Prepare-GenesisPrimerArranque.ps1).
#
# - Comprueba la identidad del disco (lib-ssd.sh) y que la partición 4 es la
#   raíz de Ubuntu instalada el 2026-12-04 (UUID del sistema de ficheros).
# - Solo escribe en la partición 4: /opt/genesis, /usr/local/sbin, el servicio
#   de systemd y una configuración de red por cable (DHCP). No toca la 1, la 2
#   ni la 3, ni la NVRAM.
# - Prueba el servicio en QEMU con el disco como USB y snapshot=on (sin
#   escribir en el disco) y un pendrive falso: comprueba que hace el
#   inventario, lo copia al pendrive y apaga.
#
# Uso: bash preparar-primer-arranque.sh FICHERO_DE_REGISTRO
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive

LOG=${1:?falta el fichero de registro}
exec > >(tee -a "$LOG") 2>&1

AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$AQUI/../.." && pwd)
# shellcheck source=lib-ssd.sh
. "$AQUI/lib-ssd.sh"
UUID4_ESPERADO=2ee17e88-5353-4d98-a581-bc11e8ada23d
MNT=/mnt/genesis-target
TMPV=$(mktemp -d)

paso()  { printf '\n==== %s  [%s]\n' "$*" "$(date -u +%H:%M:%S)"; }
parada() { printf '\nPARADA: %s\nNo se ha escrito nada más en el disco.\n' "$*"; exit 3; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
limpiar() {
    set +e
    for m in "$MNT/proc" "$MNT/dev" "$MNT" "$TMPV/pen"; do mountpoint -q "$m" && umount -l "$m"; done
    sync
}
trap 'limpiar; rm -rf "$TMPV"' EXIT

# -----------------------------------------------------------------------------
paso "1. Identificación del disco y de la raíz de Ubuntu"
command -v qemu-system-x86_64 >/dev/null && [ -d /usr/share/OVMF ] && command -v mkfs.vfat >/dev/null || {
    apt-get update -qq; apt-get install -y -qq qemu-system-x86 ovmf dosfstools >/dev/null; }
identificar_ssd
[ "$(blkid -p -s TYPE -o value "$P4")" = ext4 ] || parada "la partición 4 no es ext4."
[ "$(blkid -s UUID -o value "$P4")" = "$UUID4_ESPERADO" ] || parada "la partición 4 no es la raíz de Ubuntu instalada (UUID distinto)."
for f in genesis-primer-arranque.sh genesis-primer-arranque.service; do
    [ -f "$AQUI/primer-arranque/$f" ] || parada "falta tools/install/primer-arranque/$f."
done
bash -n "$AQUI/primer-arranque/genesis-primer-arranque.sh"
bash -n "$REPO/tools/diagnostics/linux/genesis-inventory.sh"
if grep -lq $'\r' "$AQUI/primer-arranque/"* "$REPO/tools/diagnostics/linux/genesis-inventory.sh"; then
    parada "hay finales de línea de Windows (CRLF) en los scripts."
fi
echo "Identidad comprobada: $P4 es la raíz de Ubuntu ($UUID4_ESPERADO)."

# -----------------------------------------------------------------------------
paso "2. Instalación del servicio en la partición 4"
mkdir -p "$MNT"
mount "$P4" "$MNT"
grep -qs '^ID=ubuntu' "$MNT/etc/os-release" || parada "la partición 4 no contiene Ubuntu."
install -d -m 755 "$MNT/opt/genesis/tools/diagnostics/linux" "$MNT/opt/genesis/configs/hardware"
install -m 755 "$REPO/tools/diagnostics/linux/genesis-inventory.sh" "$MNT/opt/genesis/tools/diagnostics/linux/"
install -m 644 "$REPO/configs/hardware/ga403wp.json" "$MNT/opt/genesis/configs/hardware/"
install -m 755 "$AQUI/primer-arranque/genesis-primer-arranque.sh" "$MNT/usr/local/sbin/genesis-primer-arranque"
install -m 644 "$AQUI/primer-arranque/genesis-primer-arranque.service" "$MNT/etc/systemd/system/"
rm -f "$MNT/var/lib/genesis/primer-arranque.hecho"
systemctl --root="$MNT" enable genesis-primer-arranque.service
echo "Servicio: $(systemctl --root="$MNT" is-enabled genesis-primer-arranque.service)"

# Red por cable con DHCP (no hace falta para el inventario; sirve para después).
if [ -x "$MNT/usr/sbin/netplan" ]; then
    install -d -m 755 "$MNT/etc/netplan"
    cat > "$MNT/etc/netplan/50-genesis-cable.yaml" <<'EOF'
# Project Genesis: cualquier tarjeta de red por cable, con DHCP, sin esperar a ella al arrancar.
network:
  version: 2
  renderer: networkd
  ethernets:
    cable:
      match:
        name: "en*"
      dhcp4: true
      optional: true
EOF
    chmod 600 "$MNT/etc/netplan/50-genesis-cable.yaml"
    echo "Red por cable: DHCP configurado con netplan."
else
    echo "AVISO: no está netplan; la red por cable queda sin configurar."
fi

# Ubuntu 26.04 genera el initramfs con dracut: comprobar que lleva lo necesario
# para arrancar con la raíz en un disco USB (solo lectura).
KVER=$(ls "$MNT/boot" | sed -n 's/^vmlinuz-//p' | sort -V | tail -1)
mount --bind /dev "$MNT/dev"; mount -t proc proc "$MNT/proc"
if chroot "$MNT" sh -c 'command -v lsinitrd' >/dev/null; then
    chroot "$MNT" lsinitrd "/boot/initrd.img-$KVER" > "$TMPV/initrd.txt" 2>/dev/null || true
    declare -A CFG=([xhci-pci]=USB_XHCI_PCI [xhci-hcd]=USB_XHCI_HCD [usb-storage]=USB_STORAGE
                    [uas]=USB_UAS [sd_mod]=BLK_DEV_SD [ext4]=EXT4_FS)
    for m in "${!CFG[@]}"; do
        if grep -Eq "/${m//[-_]/[-_]}\.ko" "$TMPV/initrd.txt"; then echo "initramfs: $m (módulo)"
        elif grep -q "^CONFIG_${CFG[$m]}=y" "$MNT/boot/config-$KVER"; then echo "initramfs: $m (integrado en el kernel)"
        else echo "AVISO: el initramfs no lleva $m"; fi
    done
    ls "$MNT/etc/dracut.conf.d/" 2>/dev/null | sed 's/^/dracut.conf.d: /' || true
else
    echo "AVISO: no está lsinitrd en el sistema instalado."
fi
(cd "$MNT" && ls -l opt/genesis/tools/diagnostics/linux/genesis-inventory.sh opt/genesis/configs/hardware/ga403wp.json \
    usr/local/sbin/genesis-primer-arranque etc/systemd/system/genesis-primer-arranque.service \
    etc/systemd/system/multi-user.target.wants/genesis-primer-arranque.service)
limpiar

# -----------------------------------------------------------------------------
paso "3. Prueba en QEMU: Secure Boot, shim y GRUB del SSD como USB, sin escribir en él, y pendrive falso"
truncate -s 64M "$TMPV/pen.img"
mkfs.vfat -F 32 -n UBUNTU2604 "$TMPV/pen.img" >/dev/null
CODE=$(ls /usr/share/OVMF/OVMF_CODE_4M.secboot.fd 2>/dev/null || ls /usr/share/OVMF/OVMF_CODE*.secboot.fd | head -1)
VARS=$(ls /usr/share/OVMF/OVMF_VARS_4M.ms.fd 2>/dev/null || ls /usr/share/OVMF/OVMF_VARS*.ms.fd | head -1)
cp "$VARS" "$TMPV/vars.fd"
SERIE="$TMPV/serie.log"
# Mismo camino que en el equipo: firmware con Secure Boot, EFI/BOOT/BOOTX64.EFI
# del SSD y GRUB, sin cambiar la línea del kernel. El modo de prueba se activa con
# una cadena OEM de SMBIOS. El pendrive falso va como virtio: es la parte que se
# prueba aquí (el arranque desde USB ya se probó al instalar).
timeout 900 qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 4096 \
    -machine q35,smm=on -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,unit=0,file="$CODE",readonly=on \
    -drive if=pflash,format=raw,unit=1,file="$TMPV/vars.fd" \
    -smbios type=11,value=genesis.prueba=1 \
    -drive file="$DEV",format=raw,if=none,id=ssd,snapshot=on \
    -device qemu-xhci,id=xhci -device usb-storage,bus=xhci.0,drive=ssd,removable=on \
    -drive file="$TMPV/pen.img",format=raw,if=virtio \
    -nic none -display none -serial file:"$SERIE" -no-reboot || echo "AVISO: QEMU terminó con código $?"
cp "$SERIE" "${LOG%.log}-serie-vm.log"
echo "--- Mensajes del servicio en la consola de la VM ---"
grep -a 'GENESIS:' "$SERIE" | tr -d '\r' || true

mkdir -p "$TMPV/pen"
mount -o ro,loop "$TMPV/pen.img" "$TMPV/pen"
echo "--- Contenido del pendrive falso ---"
(cd "$TMPV/pen" && find . -type f | sort)
R=$(find "$TMPV/pen/genesis-lab/resultados" -maxdepth 1 -name 'primer-arranque-*' -type d 2>/dev/null | head -1 || true)
OK=1
[ -n "$R" ] || { echo "FALLO: no hay resultados en el pendrive."; OK=0; }
if [ -n "$R" ]; then
    for f in inventario/inventory.json inventario/inventory.md efibootmgr.txt lsblk.txt registro-kernel.txt; do
        [ -s "$R/$f" ] || { echo "FALLO: falta $f o está vacío."; OK=0; }
    done
    tail -1 "$R/inventario.log" | sed 's/^/inventario.log: /' || true
    grep -a 'Secure boot' "$R/registro-kernel.txt" | head -1 || true
    if grep -rEiq '([0-9a-f]{2}:){5}[0-9a-f]{2}' "$R"; then
        echo "FALLO: queda alguna dirección MAC sin ocultar."; OK=0
    fi
fi
grep -aq 'reboot: Power down' "$SERIE" && echo "La VM se apagó sola." || { echo "FALLO: la VM no se apagó sola."; OK=0; }
umount "$TMPV/pen"

[ "$OK" = 1 ] || { echo "PRUEBA EN VM: FALLA. Ver ${LOG%.log}-serie-vm.log"; exit 4; }
echo
echo "TERMINADO: inventario automático instalado en el SSD y probado en VM."
