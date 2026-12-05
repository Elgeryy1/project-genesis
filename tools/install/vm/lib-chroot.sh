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
#
# Modo nativo (GENESIS_NATIVO=1): los mismos scripts se ejecutan como root en el
# propio Ubuntu del G14 (disco interno, 2026-12-05), sin WSL ni chroot. MNT
# queda vacío, «chroot RAÍZ orden» ejecuta la orden aquí mismo (con
# --userspec/--groups cambia de usuario con setpriv), montar_raiz solo
# comprueba que esto es el G14 y desmontar_raiz no hace nada (en nativo
# desmontaría /run, /sys y /proc del sistema en marcha).
# =============================================================================

UUID4_ESPERADO=2ee17e88-5353-4d98-a581-bc11e8ada23d
VM_DIR=/var/lib/genesis/vm

parada() { printf '\nPARADA: %s\nNo se ha escrito nada más en el disco.\n' "$*"; exit 3; }
paso()   { printf '\n==== %s  [%s]\n' "$*" "$(date -u +%H:%M:%S)"; }

if [ "${GENESIS_NATIVO:-}" = 1 ]; then
MNT=""
chroot() {
    local usuario="" grupos=""
    while [ $# -gt 0 ]; do
        case $1 in
            --userspec=*) usuario=${1#*=} ;;
            --groups=*) grupos=${1#*=} ;;
            --*) parada "chroot nativo: opción no prevista «$1»." ;;
            *) break ;;
        esac
        shift
    done
    [ "${1-x}" = "" ] || parada "chroot nativo: la raíz debe ser «\$MNT» vacío."
    shift
    local pre=()
    if [ -n "$usuario" ]; then
        local g=(--init-groups)
        [ -n "$grupos" ] && g=(--groups "$grupos")
        pre=(setpriv --reuid "${usuario%%:*}" --regid "${usuario##*:}" "${g[@]}" --)
    fi
    # Lanzada con «&» (p. ej. genesis-windows), la función corre en un subshell:
    # «exec» para que $! sea el propio programa y le lleguen las señales (sin
    # esto, «kill -TERM $!» mataba el subshell y Windows se cortaba de golpe,
    # 2026-12-05). En el shell principal no se puede hacer exec.
    if [ "$BASHPID" != "$$" ]; then exec "${pre[@]}" "$@"; fi
    "${pre[@]}" "$@"
}
montar_raiz() {
    [ "$(id -u)" -eq 0 ] || parada "hay que ejecutarlo como root."
    grep -qs '^ID=ubuntu' /etc/os-release || parada "esto no es Ubuntu."
    grep -qs 'GA403' /sys/class/dmi/id/product_name || parada "esto no es el G14 (GA403)."
    grep -qs microsoft /proc/version && parada "modo nativo en WSL: use el modo normal con el SSD."
    return 0
}
desmontar_raiz() { return 0; }
else
MNT=${MNT:-/mnt/genesis-target}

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
fi
