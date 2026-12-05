#!/usr/bin/env bash
# =============================================================================
# probar-vm.sh — Prueba la VM de Windows ya instalada con el mismo lanzador que
# usa el G14 (genesis-windows), dentro del Ubuntu del SSD, en WSL y sin pantalla
# (Project Genesis, Hito 4).
#
# - Arranca genesis-windows como el usuario genesis, con poca memoria y sin
#   pantalla (GENESIS_SIN_CONF, display none).
# - Hace capturas cada minuto hasta ver el escritorio o agotar el tiempo.
# - Le manda SIGTERM, como haría systemd al apagar Ubuntu, y comprueba que
#   Windows se apaga solo (QEMU sale con 0).
#
# Uso: bash probar-vm.sh REGISTRO [MINUTOS]
# =============================================================================
set -Eeuo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
LOG=${1:?falta el fichero de registro}
MIN=${2:-12}
exec > >(tee -a "$LOG") 2>&1
CAPT="${LOG%.log}-capturas"; mkdir -p "$CAPT"
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
PID=""
limpiar() { trap - ERR; set +e; [ -n "$PID" ] && kill "$PID" 2>/dev/null; sleep 2; pkill -f 'process=genesis-windows' 2>/dev/null; desmontar_raiz; }
trap limpiar EXIT

paso "Prueba de la VM con genesis-windows"
montar_raiz
install -m 755 "$AQUI/genesis-windows" "$MNT/usr/local/bin/genesis-windows"
chroot "$MNT" usermod -aG kvm genesis
chown -R 1000:1000 "$MNT$VM_DIR"
R=/run/genesis-prueba; install -d -o 1000 -g 1000 "$MNT$R"
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 )); [ "$MEM" -gt 8192 ] && MEM=8192
KVMGID=$(stat -c %g /dev/kvm)
chroot --userspec=1000:1000 --groups="$KVMGID" "$MNT" env HOME=/home/genesis XDG_RUNTIME_DIR=$R GENESIS_SIN_CONF=1 \
    GENESIS_VM_MEM="${MEM}M" GENESIS_VM_CPUS=4 GENESIS_VM_DISPLAY=none /usr/local/bin/genesis-windows &
PID=$!
mon() { printf '%s\n' "$*" | chroot "$MNT" python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.settimeout(2)
try: s.recv(4096)
except Exception: pass
for l in sys.stdin: s.sendall(l.encode())
time.sleep(1)' "$R/genesis/monitor.sock" >/dev/null 2>&1 || true; }
captura() { mon "screendump $R/c.ppm"; sleep 1
    [ -s "$MNT$R/c.ppm" ] && python3 - "$MNT$R/c.ppm" "$CAPT/$1.png" <<'PY' || true
import sys, zlib, struct
d = open(sys.argv[1], 'rb').read(); p = d.split(b'\n', 3); w, h = map(int, p[1].split()); px = p[3]
raw = b''.join(b'\x00' + px[y*w*3:(y+1)*w*3] for y in range(h))
def ch(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw, 6)) + ch(b'IEND', b''))
print(f"captura {sys.argv[2].rsplit('/', 1)[-1]}: {w}x{h}")
PY
}
for m in $(seq 1 "$MIN"); do
    sleep 60
    kill -0 "$PID" 2>/dev/null || { echo "genesis-windows terminó antes de tiempo."; break; }
    captura "$(printf 'min%02d' "$m")"
done
if kill -0 "$PID" 2>/dev/null; then
    echo "SIGTERM a genesis-windows (como al apagar Ubuntu)..."
    kill -TERM "$PID"
fi
wait "$PID" && RC=0 || RC=$?
PID=""
echo "genesis-windows terminó con código $RC."
cat "$MNT$R/genesis/qemu.log" 2>/dev/null | tail -5
[ "$RC" -eq 0 ] && echo "PRUEBA: Windows arrancó y se apagó solo al pedírselo." || echo "PRUEBA: FALLA (código $RC)."
