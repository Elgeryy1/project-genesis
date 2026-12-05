#!/usr/bin/env bash
# =============================================================================
# genesis-primer-arranque.sh — Inventario automático de SOLO LECTURA en el
# primer arranque de Ubuntu en el G14 real (Project Genesis, Hito 1).
#
# Lo lanza genesis-primer-arranque.service una sola vez. No hay que iniciar
# sesión ni escribir nada: recoge los datos, los copia al pendrive UBUNTU2604
# si está conectado y apaga el equipo.
#
# - Solo se ejecuta en el equipo real. En una máquina virtual no hace nada,
#   salvo que la línea de órdenes del kernel o una cadena OEM de SMBIOS lleven
#   genesis.prueba=1.
# - Solo lee el sistema. Escribe en /var/lib/genesis (en el propio SSD) y en
#   genesis-lab/resultados/ del pendrive FAT32 con etiqueta UBUNTU2604.
# - No guarda direcciones MAC ni números de serie (se enmascaran).
# - Marca /var/lib/genesis/primer-arranque.hecho al empezar, para no repetirse
#   ni apagar el equipo en cada arranque. Para repetirlo: borrar esa marca.
# =============================================================================
set -u
export LC_ALL=C

BASE=/var/lib/genesis
MARCA=$BASE/primer-arranque.hecho
GENESIS=/opt/genesis
ETIQUETA=UBUNTU2604
PRUEBA=0
grep -qw 'genesis.prueba=1' /proc/cmdline && PRUEBA=1
# Prueba en QEMU sin cambiar GRUB: cadena OEM de SMBIOS (-smbios type=11,value=genesis.prueba=1).
for f in /sys/firmware/dmi/entries/11-*/raw; do
    grep -aqs 'genesis.prueba=1' "$f" && PRUEBA=1
done

# /dev/console es la última console= de la línea del kernel (ttyS0, el puerto
# serie); en la pantalla del portátil se escribe en tty1.
aviso() {
    printf '\n*** GENESIS: %s\n' "$*"
    [ -w /dev/tty1 ] && printf '\n*** GENESIS: %s\n' "$*" > /dev/tty1 2>/dev/null || true
}

if [ "$PRUEBA" = 0 ] && systemd-detect-virt -q --vm; then
    echo "Máquina virtual: el inventario solo se hace en el equipo real."
    exit 0
fi
[ -e "$MARCA" ] && exit 0
mkdir -p "$BASE"
date -Is > "$MARCA"

FECHA=$(date +%Y%m%d-%H%M%S)
OUT=$BASE/resultados/primer-arranque-$FECHA
mkdir -p "$OUT"
aviso "Inventario automático de solo lectura. No toque nada: el equipo se apagará solo en unos minutos."

ocultar() {
    sed -E 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/XX:XX:XX:XX:XX:XX/g;
            s/MAC\([0-9A-Fa-f]{12}/MAC(oculta/g;
            s/((SerialNumber|Serial Number|serial)[:=] *)[^ ,]+/\1(oculto)/Ig'
}
orden() {  # orden FICHERO COMANDO...: guarda la salida y el código, sin parar si falla
    local f=$1; shift
    { echo "\$ $*"; timeout 300 "$@" 2>&1; echo "[código de salida: $?]"; } | ocultar > "$OUT/$f"
}

aviso "1/3 Inventario del hardware"
timeout 900 bash "$GENESIS/tools/diagnostics/linux/genesis-inventory.sh" -o "$OUT/inventario" \
    > "$OUT/inventario.log" 2>&1
echo "[código de salida: $?]" >> "$OUT/inventario.log"

aviso "2/3 Arranque, discos y registro del sistema"
orden efibootmgr.txt efibootmgr -v
orden lsblk.txt lsblk -o NAME,MODEL,TRAN,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS
orden secure-boot.txt mokutil --sb-state
orden kernel.txt uname -a
orden cmdline.txt cat /proc/cmdline
orden lspci.txt lspci -nnk
orden lsusb.txt lsusb
orden red.txt ip -br link
orden tiempo-arranque.txt systemd-analyze
orden servicios-fallidos.txt systemctl --failed --no-pager
orden registro-kernel.txt journalctl -k -b --no-pager -o short-monotonic
orden avisos-arranque.txt journalctl -b -p warning --no-pager -o short-monotonic
sync

aviso "3/3 Copia al pendrive $ETIQUETA"
PEN=""
for _ in $(seq 1 30); do
    [ -e "/dev/disk/by-label/$ETIQUETA" ] && { PEN=$(readlink -f "/dev/disk/by-label/$ETIQUETA"); break; }
    sleep 2
done
RAIZ=$(findmnt -no SOURCE /)
COPIADO=0
if [ -n "$PEN" ] && [ "$(blkid -s TYPE -o value "$PEN")" = "vfat" ] &&
   [ "$(lsblk -no PKNAME "$PEN")" != "$(lsblk -no PKNAME "$RAIZ")" ]; then
    M=/run/genesis-pendrive
    mkdir -p "$M"
    if mount -t vfat -o rw,nosuid,nodev,noexec "$PEN" "$M"; then
        D="$M/genesis-lab/resultados/primer-arranque-$FECHA"
        mkdir -p "$D" && cp -r "$OUT"/. "$D"/ && sync && COPIADO=1
        umount "$M"
    fi
fi
if [ "$COPIADO" = 1 ]; then
    aviso "Resultados copiados al pendrive (genesis-lab/resultados/primer-arranque-$FECHA)."
else
    aviso "No se pudo copiar al pendrive. Los resultados quedan en el SSD, en $OUT."
fi

aviso "Terminado. El equipo se apaga en 15 segundos. Al volver a encenderlo arrancará Windows."
sleep 15
systemctl --no-block poweroff
