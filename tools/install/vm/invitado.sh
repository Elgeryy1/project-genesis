#!/usr/bin/env bash
# =============================================================================
# invitado.sh — Prepara el Windows de la VM (Project Genesis): controladores
# virtio y agentes, Looking Glass y el G-Helper de Genesis.
#
# El disco de Windows viene cifrado con BitLocker (cifrado automático de
# Windows 11), así que no se puede preparar desde fuera. En su lugar:
#   1. Hace un CD virtual (etiqueta GENESIS) con setup.ps1, go.cmd,
#      los MSI de virtio-win y del agente de QEMU, los controladores de Windows 11 x64 de la ISO
#      de virtio-win, el instalador de Looking Glass y el G-Helper de Genesis.
#   2. Arranca Windows con ese CD (sin pantalla, red e1000e) y, cuando ha
#      iniciado sesión, escribe en «Ejecutar» d:\go.cmd y lo lanza;
#      go.cmd pide ser administrador y se pulsa «Sí» en el aviso de UAC, con capturas para
#      comprobar cada paso. setup.ps1 quita BitLocker, instala todo y apaga.
#   3. Si Windows se apaga solo, deja /var/lib/genesis/vm/invitado-preparado (a
#      partir de ahí genesis-windows usa virtio-net). Las comprobaciones de
#      detalle, por el agente de QEMU, las hace probar-todo.sh.
#
# Uso (root, en WSL, con el SSD conectado):
#   bash invitado.sh VIRTIO_ISO LG_HOST_ZIP GHELPER_EXE REGISTRO
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
VISO=${1:?falta la ISO de virtio-win}; LGZIP=${2:?falta el zip de Looking Glass}
GH=${3:?falta GHelper.exe}; LOG=${4:?falta el registro}
exec > >(tee -a "$LOG") 2>&1
CAPT="${LOG%.log}-capturas"; mkdir -p "$CAPT"
T=$(mktemp -d)
R=/run/genesis-invitado
PID=""
limpiar() { trap - ERR; set +e; [ -n "$PID" ] && kill "$PID" 2>/dev/null; sleep 2
    pkill -f 'process=genesis-windows' 2>/dev/null
    mountpoint -q "$MNT$R/genesis.iso" && { umount "$MNT$R/genesis.iso" || umount -l "$MNT$R/genesis.iso"; }
    mountpoint -q "$T/iso" && umount "$T/iso"; rm -rf "$T"; desmontar_raiz; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap limpiar EXIT

paso "1. CD virtual con los instaladores"
command -v xorriso >/dev/null && command -v unzip >/dev/null || apt-get install -y -qq xorriso unzip >/dev/null
montar_raiz
[ -f "$MNT$VM_DIR/windows.qcow2" ] || parada "no existe $VM_DIR/windows.qcow2."
pgrep -f 'process=genesis-windows' >/dev/null && parada "la VM está en marcha."
mkdir -p "$T/cd/virtio" "$T/iso"
mount -o loop,ro "$VISO" "$T/iso"
mkdir -p "$T/cd/guest-agent"
cp "$T/iso/virtio-win-gt-x64.msi" "$T/cd/"
cp "$T/iso/guest-agent/qemu-ga-x86_64.msi" "$T/cd/guest-agent/"
( cd "$T/iso" && find . -type d -path '*/w11/amd64' ) | while read -r d; do
    mkdir -p "$T/cd/virtio/$d"; cp -r "$T/iso/$d/." "$T/cd/virtio/$d/"
done
umount "$T/iso"
unzip -q -o "$LGZIP" looking-glass-host-setup.exe -d "$T/cd"
cp "$GH" "$T/cd/GHelper.exe"
# PowerShell 5.1 lee como UTF-8 los .ps1 con BOM; .cmd con finales CRLF.
printf '\xef\xbb\xbf' > "$T/cd/setup.ps1"; sed 's/\r$//; s/$/\r/' "$AQUI/invitado/setup.ps1" >> "$T/cd/setup.ps1"
# go.cmd pide la elevación de forma explícita (aviso de UAC en primer plano):
# en Windows 11 25H2, Ctrl+Mayús+Intro en «Ejecutar» no elevaba (2026-12-05) y
# setup.ps1 corría sin permisos; el instalador pedía UAC por detrás y se quedaba
# esperando.
printf '@echo off\r\npowershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList \x27-NoProfile -ExecutionPolicy Bypass -File \"%%~dp0setup.ps1\"\x27"\r\n' > "$T/cd/go.cmd"
xorriso -as mkisofs -quiet -V GENESIS -J -joliet-long -r -o "$T/genesis.iso" "$T/cd"
du -h "$T/genesis.iso"
install -d -o 1000 -g 1000 "$MNT$R"
touch "$MNT$R/genesis.iso"; mount --bind -o ro "$T/genesis.iso" "$MNT$R/genesis.iso"

paso "2. Windows con el CD (sin pantalla)"
chown -R 1000:1000 "$MNT$VM_DIR"
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 )); [ "$MEM" -gt 8192 ] && MEM=8192
KVMGID=$(stat -c %g /dev/kvm)
chroot --userspec=1000:1000 --groups="$KVMGID" "$MNT" env HOME=/home/genesis XDG_RUNTIME_DIR=$R GENESIS_SIN_CONF=1 \
    GENESIS_VM_MEM="${MEM}M" GENESIS_VM_CPUS=4 GENESIS_VM_DISPLAY=none GENESIS_VM_AUDIO=none GENESIS_VM_NIC=e1000e \
    GENESIS_VM_CD="$R/genesis.iso" /usr/local/bin/genesis-windows &
PID=$!
mon() { printf '%s\n' "$@" | chroot "$MNT" python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.settimeout(2)
try: s.recv(4096)
except Exception: pass
for l in sys.stdin:
    s.sendall(l.encode()); time.sleep(0.25)
time.sleep(0.5)' "$R/genesis/monitor.sock" >/dev/null 2>&1 || true; }
captura() { mon "screendump $R/c.ppm"; sleep 1
    python3 - "$MNT$R/c.ppm" "$CAPT/$1.png" <<'PY' || true
import sys, zlib, struct
d = open(sys.argv[1], 'rb').read(); p = d.split(b'\n', 3); w, h = map(int, p[1].split()); px = p[3]
raw = b''.join(b'\x00' + px[y*w*3:(y+1)*w*3] for y in range(h))
def ch(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw, 6)) + ch(b'IEND', b''))
print("captura", sys.argv[2].rsplit("/", 1)[-1])
PY
}
# Escribe texto con la distribución de teclado española del invitado.
teclear() {
    local s=$1 c k=()
    for ((i = 0; i < ${#s}; i++)); do
        c=${s:i:1}
        case "$c" in
            [a-z0-9]) k+=("sendkey $c") ;;
            ':') k+=("sendkey shift-dot") ;;
            '\') k+=("sendkey ralt-grave_accent") ;;
            '.') k+=("sendkey dot") ;;
            ' ') k+=("sendkey spc") ;;
            *) parada "teclear: carácter no previsto «$c»." ;;
        esac
    done
    mon "${k[@]}"
}
for m in 1 2 3 4; do sleep 60; kill -0 "$PID" || parada "Windows se paró antes de iniciar sesión."; done
captura 01-escritorio

paso "3. Lanzar d:\\go.cmd como administrador"
mon "sendkey meta_l-r"; sleep 3
teclear 'd:\go.cmd'; sleep 1
captura 02-ejecutar
mon "sendkey ret"; sleep 8
captura 03-aviso-uac
mon "sendkey left" "sendkey ret"; sleep 20
captura 04-instalando

paso "4. Esperando a que setup.ps1 termine y apague Windows"
for m in $(seq 1 45); do
    sleep 60
    kill -0 "$PID" 2>/dev/null || break
    [ $((m % 3)) -eq 0 ] && captura "$(printf '05-min%02d' "$m")"
done
if kill -0 "$PID" 2>/dev/null; then echo "Más de 45 minutos: se pide apagar."; kill -TERM "$PID"; fi
wait "$PID" && RC=0 || RC=$?; PID=""
echo "Windows se apagó (código $RC)."
if [ "$RC" -eq 0 ]; then
    touch "$MNT$VM_DIR/invitado-preparado"; chown 1000:1000 "$MNT$VM_DIR/invitado-preparado"
    echo "TERMINADO: Windows preparado; los detalles los comprueba probar-todo.sh por el agente de QEMU."
else
    parada "Windows no se apagó solo; ver las capturas en $CAPT."
fi
