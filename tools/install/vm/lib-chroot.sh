# shellcheck shell=bash
# =============================================================================
# lib-chroot.sh — Monta la raíz de Ubuntu del SSD externo y prepara un chroot
# con red (Project Genesis). Lo cargan los scripts de tools/install/vm/ dentro
# de WSL, con el disco conectado con Connect-GenesisSsdWsl.ps1.
#
# montar_raiz: identifica el disco (lib-ssd.sh), comprueba el UUID de la raíz y
# la monta en $MNT con /dev, /proc, /sys, un /run propio y el DNS de WSL, y
# bloquea el arranque de servicios dentro del chroot (policy-rc.d).
# desmontar_raiz: deshace todo lo anterior.
# =============================================================================

UUID4_ESPERADO=2ee17e88-5353-4d98-a581-bc11e8ada23d
MNT=${MNT:-/mnt/genesis-target}
VM_DIR=/var/lib/genesis/vm

parada() { printf '\nPARADA: %s\nNo se ha escrito nada más en el disco.\n' "$*"; exit 3; }
paso()   { printf '\n==== %s  [%s]\n' "$*" "$(date -u +%H:%M:%S)"; }

# shellcheck source=../lib-ssd.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib-ssd.sh"

montar_raiz() {
    if mountpoint -q "$MNT"; then
        [ "$(findmnt -no UUID "$MNT")" = "$UUID4_ESPERADO" ] || parada "$MNT tiene montado otro sistema de ficheros."
    else
        identificar_ssd
        [ "$(blkid -s UUID -o value "$P4")" = "$UUID4_ESPERADO" ] || parada "la partición 4 no es la raíz de Ubuntu instalada."
        mkdir -p "$MNT"
        mount "$P4" "$MNT"
    fi
    grep -qs '^ID=ubuntu' "$MNT/etc/os-release" || parada "la partición 4 no contiene Ubuntu."
    mountpoint -q "$MNT/dev"  || mount --bind /dev "$MNT/dev"
    mountpoint -q "$MNT/dev/pts" || mount -t devpts devpts "$MNT/dev/pts"
    mountpoint -q "$MNT/proc" || mount -t proc proc "$MNT/proc"
    mountpoint -q "$MNT/sys"  || mount -t sysfs sysfs "$MNT/sys"
    if ! mountpoint -q "$MNT/run"; then
        mount -t tmpfs tmpfs "$MNT/run"
        mkdir -p "$MNT/run/systemd/resolve"
        grep -v '^#' /etc/resolv.conf > "$MNT/run/systemd/resolve/stub-resolv.conf"
        cp "$MNT/run/systemd/resolve/stub-resolv.conf" "$MNT/run/systemd/resolve/resolv.conf"
    fi
    printf '#!/bin/sh\nexit 101\n' > "$MNT/usr/sbin/policy-rc.d"; chmod 755 "$MNT/usr/sbin/policy-rc.d"
}

desmontar_raiz() {
    set +e
    rm -f "$MNT/usr/sbin/policy-rc.d"
    local m
    for m in "$MNT/run" "$MNT/sys" "$MNT/proc" "$MNT/dev/pts" "$MNT/dev" "$MNT"; do
        mountpoint -q "$m" && umount -l "$m"
    done
    sync
}
