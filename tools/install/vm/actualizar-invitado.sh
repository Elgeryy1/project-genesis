#!/usr/bin/env bash
# =============================================================================
# actualizar-invitado.sh — Actualiza G-Helper de Genesis, Genesis Red y el
# agente de sesión dentro del Windows de la VM (Project Genesis), por el agente
# de QEMU.
#
# Hace un CD virtual con invitado/actualizar.ps1 y los ejecutables, arranca
# Windows sin pantalla con ese CD, ejecuta actualizar.ps1 por el agente (como
# SYSTEM) y apaga Windows limpiamente.
#
# Uso (root, en WSL, con el SSD conectado):
#   bash actualizar-invitado.sh GHELPER_EXE GENESISRED_EXE REGISTRO [AGENTE_EXE]
# «-» en lugar de un ejecutable lo deja como está en Windows.
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
GH=${1:?falta GHelper.exe o -}; RED=${2:?falta GenesisRed.exe o -}; LOG=${3:?falta el registro}; AG=${4:--}
exec > >(tee -a "$LOG") 2>&1
T=$(mktemp -d); R=/run/genesis-actualizar; PID=""
limpiar() { trap - ERR; set +e; if [ -n "$PID" ]; then kill -TERM "$PID"; wait "$PID"; fi
    pkill -f 'process=genesis-windows' 2>/dev/null
    mountpoint -q "$MNT$R/genesis.iso" && umount "$MNT$R/genesis.iso"; rm -rf "$T"; desmontar_raiz; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap limpiar EXIT

paso "1. CD con la actualización"
command -v xorriso >/dev/null || apt-get install -y -qq xorriso >/dev/null
montar_raiz
pgrep -f 'process=genesis-windows' >/dev/null && parada "la VM está en marcha."
mkdir -p "$T/cd"
[ "$GH" = - ] || cp "$GH" "$T/cd/GHelper.exe"
[ "$RED" = - ] || cp "$RED" "$T/cd/GenesisRed.exe"
[ "$AG" = - ] || cp "$AG" "$T/cd/GenesisAgente.exe"
printf '\xef\xbb\xbf' > "$T/cd/actualizar.ps1"; sed 's/\r$//; s/$/\r/' "$AQUI/invitado/actualizar.ps1" >> "$T/cd/actualizar.ps1"
xorriso -as mkisofs -quiet -V GENESIS -J -joliet-long -r -o "$T/genesis.iso" "$T/cd"
install -d -o 1000 -g 1000 "$MNT$R"; touch "$MNT$R/genesis.iso"; mount --bind -o ro "$T/genesis.iso" "$MNT$R/genesis.iso"
install -m 755 "$AQUI/genesis-windows" "$MNT/usr/local/bin/genesis-windows"
install -m 755 "$AQUI/qga.py" "$MNT/usr/local/bin/genesis-qga"

paso "2. Windows con el CD"
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 )); [ "$MEM" -gt 8192 ] && MEM=8192
chroot --userspec=1000:1000 --groups="$(stat -c %g /dev/kvm)" "$MNT" env HOME=/home/genesis XDG_RUNTIME_DIR=$R \
    GENESIS_SIN_CONF=1 GENESIS_VM_MEM="${MEM}M" GENESIS_VM_CPUS=4 GENESIS_VM_DISPLAY=none GENESIS_VM_AUDIO=none \
    GENESIS_VM_CD="$R/genesis.iso" /usr/local/bin/genesis-windows &
PID=$!
Q() { chroot "$MNT" python3 /usr/local/bin/genesis-qga "$R/genesis/qga.sock" "$@"; }
for _ in $(seq 1 90); do sleep 5; Q ping >/dev/null 2>&1 && break; done
Q ping || parada "el agente de Windows no responde."
sleep 45   # que inicie sesión el usuario (las tareas se lanzan en su sesión)

paso "3. actualizar.ps1 por el agente"
L=$(Q ps '(Get-CimInstance Win32_CDROMDrive | Where-Object VolumeName -eq GENESIS).Drive' | tr -d '\r\n ')
[ -n "$L" ] || parada "Windows no ve el CD GENESIS."
echo "CD en $L"
Q ps "powershell -NoProfile -ExecutionPolicy Bypass -File $L\\actualizar.ps1" || true
Q ps 'Get-Content C:\Genesis\actualizar.log -Tail 20' || true
sleep 20
Q ps 'Get-Process GHelper,GenesisRed,GenesisAgente -ErrorAction SilentlyContinue | Format-Table Name,Id,SessionId,Responding -AutoSize | Out-String' || true
Q ps 'Test-Path C:\Genesis\actualizar-hecho.txt' | grep -q True || parada "actualizar.ps1 no terminó."

paso "4. Apagar Windows"
kill -TERM "$PID"; wait "$PID" && RC=0 || RC=$?; PID=""
[ "$RC" -eq 0 ] || parada "Windows no se apagó bien (código $RC)."
echo "TERMINADO: piezas de Genesis actualizadas en Windows."
