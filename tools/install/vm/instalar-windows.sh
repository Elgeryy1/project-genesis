#!/usr/bin/env bash
# =============================================================================
# instalar-windows.sh — Instala Windows 11 Pro sin intervención en la VM de
# laboratorio, dentro del Ubuntu del SSD (Project Genesis, Hito 4).
#
# Se ejecuta como root en WSL con el SSD conectado (Connect-GenesisSsdWsl.ps1).
# Usa el QEMU, el OVMF y el swtpm del propio Ubuntu del SSD (chroot), los
# mismos que lo arrancarán en el G14. La VM solo ve su disco virtual:
# /var/lib/genesis/vm/windows.qcow2. El SSD y el disco interno no están en ella.
#
# Uso: bash instalar-windows.sh ISO_DE_WINDOWS REGISTRO [--rehacer]
#   Deja capturas de pantalla en <REGISTRO sin .log>-capturas/ para seguirla.
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"

ISO=${1:?falta la ISO de Windows}
LOG=${2:?falta el fichero de registro}
REHACER=${3:-}
exec > >(tee -a "$LOG") 2>&1
CAPT="${LOG%.log}-capturas"
mkdir -p "$CAPT"
RUN=/run/genesis-instalacion        # dentro del chroot
QEMU_PID=""

trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
limpiar() {
    trap - ERR
    set +e
    [ -n "$QEMU_PID" ] && kill "$QEMU_PID" 2>/dev/null
    pkill -f "swtpm socket --tpmstate dir=$VM_DIR/tpm" 2>/dev/null
    sleep 2
    for f in win.iso unattend.iso; do mountpoint -q "$MNT$RUN/$f" && umount "$MNT$RUN/$f"; done
    desmontar_raiz
}
trap limpiar EXIT

paso "1. Comprobaciones"
[ -f "$ISO" ] || parada "no encuentro la ISO $ISO."
[ -e /dev/kvm ] || parada "no hay /dev/kvm en WSL."
command -v xorriso >/dev/null || apt-get install -y -qq xorriso >/dev/null
montar_raiz
for b in usr/bin/qemu-system-x86_64 usr/bin/swtpm usr/share/OVMF/OVMF_CODE_4M.secboot.fd usr/share/OVMF/OVMF_VARS_4M.ms.fd; do
    [ -e "$MNT/$b" ] || parada "falta /$b en el Ubuntu del SSD (ejecute antes paquetes.sh)."
done
echo "ISO: $(basename "$ISO"), $(du -h "$ISO" | cut -f1). Libre en la raíz: $(df -h --output=avail "${MNT:-/}" | tail -1)"

paso "2. Disco virtual, variables UEFI y TPM"
V="$MNT$VM_DIR"
if [ -e "$V/windows.qcow2" ] && [ "$REHACER" != "--rehacer" ]; then
    parada "ya existe $VM_DIR/windows.qcow2. Para empezar de cero: --rehacer."
fi
rm -rf "$V/tpm" "$V/windows.qcow2" "$V/OVMF_VARS.fd"
install -d -m 750 "$V" "$V/tpm"
chroot "$MNT" qemu-img create -q -f qcow2 -o cluster_size=65536,lazy_refcounts=on "$VM_DIR/windows.qcow2" 128G
cp "$MNT/usr/share/OVMF/OVMF_VARS_4M.ms.fd" "$V/OVMF_VARS.fd"
chroot "$MNT" swtpm_setup --tpm2 --tpmstate "$VM_DIR/tpm" --create-ek-cert --create-platform-cert --lock-nvram --overwrite >/dev/null
ls -l "$V"

paso "3. Medios: ISO de Windows y autounattend.xml"
U=$(mktemp -d)
cp "$AQUI/autounattend.xml" "$U/autounattend.xml"
xorriso -as mkisofs -quiet -V GENESIS_UNATTEND -J -r -o "$U/unattend.iso" "$U/autounattend.xml"
mkdir -p "$MNT$RUN"
touch "$MNT$RUN/win.iso" "$MNT$RUN/unattend.iso"
mount --bind -o ro "$ISO" "$MNT$RUN/win.iso"
mount --bind -o ro "$U/unattend.iso" "$MNT$RUN/unattend.iso"

paso "4. Instalación (KVM anidado en WSL; tarda de 20 a 60 minutos)"
chroot "$MNT" swtpm socket --tpmstate dir="$VM_DIR/tpm" --tpm2 \
    --ctrl type=unixio,path="$RUN/swtpm.sock" --daemon --log file="$RUN/swtpm.log"
sleep 1
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 ))
[ "$MEM" -gt 8192 ] && MEM=8192
[ "$MEM" -ge 4096 ] || parada "WSL solo tiene $((MEM + 1536)) MiB libres; Windows 11 necesita 4096 para la VM."
echo "Memoria de la VM durante la instalación: $MEM MiB"
chroot "$MNT" qemu-system-x86_64 -name genesis-windows-instalacion \
    -machine q35,smm=on,accel=kvm -m "$MEM" -smp 4,sockets=1,cores=4,threads=1 \
    -cpu host,hv_relaxed,hv_vapic,hv_spinlocks=0x1fff,hv_vpindex,hv_synic,hv_stimer,hv_time,hv_frequencies \
    -global driver=cfi.pflash01,property=secure,value=on \
    -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1 \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd \
    -drive if=pflash,format=raw,unit=1,file="$VM_DIR/OVMF_VARS.fd" \
    -chardev socket,id=chrtpm,path="$RUN/swtpm.sock" -tpmdev emulator,id=tpm0,chardev=chrtpm -device tpm-tis,tpmdev=tpm0 \
    -drive file="$VM_DIR/windows.qcow2",if=none,id=disco,format=qcow2,cache=unsafe,discard=unmap \
    -device nvme,drive=disco,serial=GENESIS0001,bootindex=2 \
    -drive file="$RUN/win.iso",if=none,id=cd0,media=cdrom,readonly=on -device ide-cd,drive=cd0,bus=ide.0,bootindex=1 \
    -drive file="$RUN/unattend.iso",if=none,id=cd1,media=cdrom,readonly=on -device ide-cd,drive=cd1,bus=ide.1 \
    -device VGA,vgamem_mb=64 -device qemu-xhci -device usb-tablet \
    -nic none -display none -monitor unix:"$RUN/monitor.sock",server,nowait \
    -rtc base=localtime &
QEMU_PID=$!
mon() { printf '%s\n' "$*" | chroot "$MNT" python3 -c '
import socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.settimeout(2)
try: s.recv(4096)
except Exception: pass
for l in sys.stdin: s.sendall(l.encode())
import time; time.sleep(0.5)' "$RUN/monitor.sock" >/dev/null 2>&1 || true; }
captura() { mon "screendump $RUN/captura.ppm"; sleep 1
    [ -s "$MNT$RUN/captura.ppm" ] && python3 - "$MNT$RUN/captura.ppm" "$CAPT/$1.png" <<'PY' || true
import sys, zlib, struct
d = open(sys.argv[1], 'rb').read()
p = d.split(b'\n', 3)
w, h = map(int, p[1].split()); px = p[3]
raw = b''.join(b'\x00' + px[y*w*3:(y+1)*w*3] for y in range(h))
def ch(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw, 6)) + ch(b'IEND', b''))
PY
}
# «Pulse una tecla para arrancar desde el CD o DVD»: solo en el primer arranque.
sleep 3
for _ in $(seq 1 12); do mon "sendkey ret"; sleep 1; done
captura 000-inicio
INICIO=$(date +%s); N=1
while kill -0 "$QEMU_PID" 2>/dev/null; do
    sleep 60
    T=$(( ($(date +%s) - INICIO) / 60 ))
    [ $((T % 3)) -eq 0 ] && { captura "$(printf '%03d' "$N")-min$T"; N=$((N + 1)); }
    [ "$T" -lt 180 ] || { echo "Más de 3 horas: se para."; kill "$QEMU_PID"; break; }
done
wait "$QEMU_PID" && RC=0 || RC=$?
QEMU_PID=""
echo "QEMU terminó con código $RC tras $(( ($(date +%s) - INICIO) / 60 )) minutos."

paso "5. Resultado"
chroot "$MNT" qemu-img info "$VM_DIR/windows.qcow2" | grep -E 'virtual size|disk size'
chown -R 1000:1000 "$V"
sync
[ "$RC" -eq 0 ] || parada "la instalación no terminó bien (código $RC). Ver $CAPT."
echo "TERMINADO: Windows instalado en $VM_DIR/windows.qcow2."
