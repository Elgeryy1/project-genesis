#!/usr/bin/env bash
# =============================================================================
# vm-ps.sh — Arranca la VM de Windows en WSL (sin pantalla, con genesis-hwmgr
# simulado y los DMI del G14), ejecuta órdenes de PowerShell por el agente de
# QEMU y la apaga (Project Genesis). Para diagnosticar y para arreglos puntuales.
#
# Uso: bash vm-ps.sh FICHERO_DE_ORDENES   (una orden de PowerShell por línea)
#      Una línea «@espera N» solo espera N segundos.
# =============================================================================
set -Eeuo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
R=/run/genesis-ps
PID=""; HW=""
limpiar() { trap - ERR; set +e; if [ -n "$PID" ]; then kill -TERM "$PID"; wait "$PID"; fi
    pkill -f 'process=genesis-windows' 2>/dev/null; [ -n "$HW" ] && kill "$HW" 2>/dev/null; desmontar_raiz; }
trap limpiar EXIT
montar_raiz >/dev/null
install -m 755 "$AQUI/genesis-windows" "$MNT/usr/local/bin/genesis-windows"
install -m 755 "$AQUI/qga.py" "$MNT/usr/local/bin/genesis-qga"
install -d -o 1000 -g 1000 "$MNT$R"
D="$MNT$R/dmi"; mkdir -p "$D"
printf 'American Megatrends International, LLC.' > "$D/bios_vendor"; printf 'GA403WP.312' > "$D/bios_version"
printf '09/22/2026' > "$D/bios_date"; printf 'ASUSTeK COMPUTER INC.' > "$D/sys_vendor"
printf 'ROG Zephyrus G14 GA403WP_GA403WP' > "$D/product_name"; printf 'ROG Zephyrus G14' > "$D/product_family"
printf 'GA403WP' > "$D/product_sku"; printf 'ASUSTeK COMPUTER INC.' > "$D/board_vendor"; printf 'GA403WP' > "$D/board_name"
chroot "$MNT" /usr/local/bin/genesis-hwmgr --profile /opt/genesis/configs/hardware/ga403wp.json \
    --listen 127.0.0.1:47800 --principal personal --boot-id 1 --backend sim 2> "$MNT$R/hwmgr.log" &
HW=$!
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 )); [ "$MEM" -gt 8192 ] && MEM=8192
chroot --userspec=1000:1000 --groups="$(stat -c %g /dev/kvm)" "$MNT" env HOME=/home/genesis XDG_RUNTIME_DIR=$R \
    GENESIS_SIN_CONF=1 GENESIS_VM_MEM="${MEM}M" GENESIS_VM_CPUS=4 GENESIS_VM_DISPLAY=none GENESIS_VM_AUDIO=none \
    GENESIS_DMI="$R/dmi" /usr/local/bin/genesis-windows &
PID=$!
Q() { chroot "$MNT" python3 /usr/local/bin/genesis-qga "$R/genesis/qga.sock" "$@"; }
for _ in $(seq 1 60); do sleep 5; Q ping >/dev/null 2>&1 && break; done
Q ping
mapfile -t ORDENES < "${1:?falta el fichero de órdenes}"
for o in "${ORDENES[@]}"; do
    [ -z "${o// }" ] && continue
    if [[ $o == @espera* ]]; then sleep "${o#@espera }"; continue; fi
    echo "---- PS> $o"; Q ps "$o" || echo "(código $?)"
done
echo "---- genesis-hwmgr (operaciones):"
{ grep -o '"op":"[A-Za-z]*"' "$MNT$R/hwmgr.log" | sort | uniq -c | sort -rn; } || true
