#!/usr/bin/env bash
# =============================================================================
# probar-todo.sh — Prueba de punta a punta en WSL (Project Genesis), con lo que
# no necesita el portátil.
#
# - genesis-hwmgr del SSD arrancado con la MISMA orden que su servicio systemd
#   (backend sysfs en solo lectura). En WSL no hay atributos del G14, pero
#   comprueba que el servicio arranca: en la primera ronda en el G14
#   (2026-12-04) se reiniciaba en bucle con código 2.
# - genesis-netd del SSD con el backend simulado en 127.0.0.1:47801.
# - Windows con genesis-windows en modo virtual, sin pantalla, y por el agente
#   de QEMU: controladores, red virtio, modelo del G14, G-Helper conectado,
#   Genesis Red hablando con genesis-netd, y G-Helper sin congelarse cuando
#   genesis-hwmgr se cae (y reconectando cuando vuelve).
# - Al final, SIGTERM como al apagar Ubuntu: Windows debe apagarse solo.
#
# Uso: bash probar-todo.sh REGISTRO
# =============================================================================
set -Eeuo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
LOG=${1:?falta el registro}
exec > >(tee -a "$LOG") 2>&1
R=/run/genesis-prueba
PID=""; HW=""; NET=""
OK=0; FALLOS=0
bien() { echo "  OK    $*"; OK=$((OK + 1)); }
mal()  { echo "  FALLO $*"; FALLOS=$((FALLOS + 1)); }

# genesis-hwmgr con la orden de su servicio (ExecStart de genesis-hwmgr.service).
arrancar_hwmgr() {
    local orden
    orden=$(sed -n "s/^ExecStart=\/bin\/sh -c '\(.*\)'$/\1/p" "$MNT/etc/systemd/system/genesis-hwmgr.service" | sed 's/%%/%/g')
    [ -n "$orden" ] || parada "no encuentro ExecStart en genesis-hwmgr.service."
    echo "Orden del servicio: $orden"
    chroot "$MNT" env GENESIS_HWMGR_ESCRITURA=--read-only /bin/sh -c "$orden" 2>> "$MNT$R/hwmgr.log" &
    HW=$!
}
parar_hwmgr() { [ -n "${HW:-}" ] && kill "$HW" 2>/dev/null; pkill -f '^/usr/local/bin/genesis-hwmgr' 2>/dev/null || true; HW=""; return 0; }
# Modo nativo (en el propio G14): genesis-hwmgr y genesis-netd ya corren como
# servicios en esos puertos. Se paran durante la prueba (para lanzar hwmgr con
# su registro y netd simulado) y se vuelven a arrancar al terminar, pase lo que pase.
SERVICIOS=()
limpiar() { trap - ERR; set +e; [ -n "$PID" ] && kill "$PID" 2>/dev/null; sleep 2
    [ -n "$PID" ] && for _ in $(seq 1 60); do pgrep -f 'process=genesis-windows' >/dev/null || break; sleep 2; done
    pkill -f 'process=genesis-windows' 2>/dev/null; parar_hwmgr; [ -n "$NET" ] && kill "$NET" 2>/dev/null
    [ ${#SERVICIOS[@]} -gt 0 ] && systemctl start "${SERVICIOS[@]}" && echo "Servicios del anfitrión de nuevo en marcha: ${SERVICIOS[*]}"
    desmontar_raiz; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap limpiar EXIT

paso "1. genesis-hwmgr (orden del servicio), genesis-netd (simulado) y Windows"
montar_raiz
if [ "${GENESIS_NATIVO:-}" = 1 ]; then
    for s in genesis-hwmgr genesis-netd; do
        systemctl is-active -q "$s" && SERVICIOS+=("$s")
    done
    [ ${#SERVICIOS[@]} -gt 0 ] && systemctl stop "${SERVICIOS[@]}" && echo "Parados durante la prueba: ${SERVICIOS[*]}"
fi
install -m 755 "$AQUI/genesis-windows" "$MNT/usr/local/bin/genesis-windows"
install -m 755 "$AQUI/qga.py" "$MNT/usr/local/bin/genesis-qga"
install -d -o 1000 -g 1000 "$MNT$R"
: > "$MNT$R/hwmgr.log"
# En WSL no hay DMI: los del G14 según el inventario del primer arranque. En
# el G14 se usan los reales (genesis-windows los lee de /sys).
D="$MNT$R/dmi"; mkdir -p "$D"; DMI_VM="$R/dmi"; [ "${GENESIS_NATIVO:-}" = 1 ] && DMI_VM=/sys/class/dmi/id
printf 'American Megatrends International, LLC.' > "$D/bios_vendor"; printf 'GA403WP.312' > "$D/bios_version"
printf '09/22/2026' > "$D/bios_date"; printf 'ASUSTeK COMPUTER INC.' > "$D/sys_vendor"
printf 'ROG Zephyrus G14 GA403WP_GA403WP' > "$D/product_name"; printf 'ROG Zephyrus G14' > "$D/product_family"
printf 'GA403WP' > "$D/product_sku"; printf 'ASUSTeK COMPUTER INC.' > "$D/board_vendor"; printf 'GA403WP' > "$D/board_name"
install -d -m 750 "$MNT/var/lib/genesis/hwmgr"
arrancar_hwmgr
sleep 2
if kill -0 "$HW" 2>/dev/null; then bien "genesis-hwmgr arranca con la orden de su servicio"
else cat "$MNT$R/hwmgr.log"; mal "genesis-hwmgr no arranca con la orden de su servicio"; parada "sin genesis-hwmgr no sigue la prueba."; fi
grep -q 'SOLO LECTURA' "$MNT$R/hwmgr.log" && bien "genesis-hwmgr avisa de que está en solo lectura" || mal "genesis-hwmgr no avisa de solo lectura"
chroot "$MNT" python3 /usr/local/lib/genesis/genesis_netd.py --simulado --listen 127.0.0.1:47801 2> "$MNT$R/netd.log" &
NET=$!
MEM=$(( $(awk '/MemAvailable/ {print $2}' /proc/meminfo) / 1024 - 1536 )); [ "$MEM" -gt 8192 ] && MEM=8192
KVMGID=$(stat -c %g /dev/kvm)
chroot --userspec=1000:1000 --groups="$KVMGID" "$MNT" env HOME=/home/genesis XDG_RUNTIME_DIR=$R GENESIS_SIN_CONF=1 \
    GENESIS_VM_MEM="${MEM}M" GENESIS_VM_CPUS=4 GENESIS_VM_DISPLAY=none GENESIS_VM_AUDIO=none \
    GENESIS_DMI="$DMI_VM" /usr/local/bin/genesis-windows &
PID=$!
Q() { chroot "$MNT" python3 /usr/local/bin/genesis-qga "$R/genesis/qga.sock" "$@"; }

paso "2. Esperando al agente de Windows"
for i in $(seq 1 60); do
    sleep 10
    kill -0 "$PID" 2>/dev/null || parada "la VM se paró antes de tiempo."
    Q ping >/dev/null 2>&1 && { echo "Agente listo tras $((i * 10)) s."; break; }
done
Q ping >/dev/null 2>&1 && bien "agente de QEMU responde" || mal "el agente de QEMU no responde"
sleep 60   # que inicie sesión y arranquen G-Helper y Genesis Red

paso "3. Windows"
Q ps '(Get-ChildItem Cert:\LocalMachine\TrustedPublisher | Where-Object Subject -match "Hardware Compatibility Publisher").Count' | grep -q '^0' &&
    bien "sin certificados de más en editores de confianza" || mal "hay un certificado WHCP en editores de confianza"
Q ps '$b = Get-BitLockerVolume -MountPoint C:; "BitLocker: " + $b.VolumeStatus' || true
N=$(Q ps '(Get-NetAdapter | Where-Object Status -eq Up | Select-Object -First 1).InterfaceDescription' 2>/dev/null | tr -d '\r')
[[ $N == *VirtIO* || $N == *Red\ Hat* ]] && bien "red virtio activa ($N)" || mal "la red no es virtio ($N)"
Q ps '(Get-CimInstance Win32_ComputerSystem).Model + " | " + (Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion' > "$MNT$R/modelo" || true
grep -q GA403 "$MNT$R/modelo" && bien "Windows ve el modelo del G14 (SMBIOS)" || mal "Windows no ve el modelo del G14"

paso "3a. G-Helper de Genesis → genesis-hwmgr"
Q ps 'Test-NetConnection 10.0.2.2 -Port 47800 -InformationLevel Quiet' | grep -q True && bien "Windows llega a genesis-hwmgr (10.0.2.2:47800)" || mal "Windows no llega a 10.0.2.2:47800"
Q ps 'Get-Process GHelper -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Responding' | grep -q True &&
    bien "G-Helper de Genesis en marcha y respondiendo" || mal "G-Helper no está en marcha"
GL=$(Q ps 'Get-Content -Tail 60 "C:\Users\genesis\AppData\Roaming\GHelper\log.txt"' 2>/dev/null || true)
echo "$GL" | grep -E 'Genesis' | tail -6 || true
echo "$GL" | grep -q 'Genesis: conectado' && bien "G-Helper conectado con el anfitrión" || mal "G-Helper no dice «Genesis: conectado»"

paso "3b. Genesis Red (Wi-Fi desde Windows) → genesis-netd"
Q ps "& 'C:\Program Files\Genesis\GenesisRed\GenesisRed.exe' --probar C:\Genesis\red.json | Out-Null; Get-Content C:\Genesis\red.json" > "$MNT$R/red" || true
cat "$MNT$R/red"; echo
grep -q '"ok":true' "$MNT$R/red" && bien "Genesis Red habla con genesis-netd (10.0.2.2:47801)" || mal "Genesis Red no llega a genesis-netd"
grep -q '"redes":4' "$MNT$R/red" && bien "Genesis Red recibe las redes del anfitrión" || mal "Genesis Red no recibe las redes"
Q ps 'Get-Process GenesisRed -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Responding' | grep -q True &&
    bien "Genesis Red en marcha en la bandeja" || mal "Genesis Red no está en marcha"

paso "3c. G-Helper sin anfitrión: no se congela y reconecta"
parar_hwmgr; sleep 25
Q ps 'Get-Process GHelper | Select-Object -ExpandProperty Responding' | grep -q True &&
    bien "G-Helper sigue respondiendo sin genesis-hwmgr" || mal "G-Helper no responde sin genesis-hwmgr"
arrancar_hwmgr; sleep 20
GL2=$(Q ps 'Get-Content -Tail 12 "C:\Users\genesis\AppData\Roaming\GHelper\log.txt"' 2>/dev/null || true)
echo "$GL2" | grep -E 'Genesis' | tail -4 || true
echo "$GL2" | grep -q 'Genesis: conectado' && bien "G-Helper reconecta solo al volver genesis-hwmgr" || mal "G-Helper no ha reconectado"

paso "4. Lo que ha pedido G-Helper a genesis-hwmgr"
{ grep -o '"op":"[A-Za-z]*"' "$MNT$R/hwmgr.log" | sort | uniq -c | sort -rn | head -10; } || true
cp "$MNT$R/hwmgr.log" "${LOG%.log}-hwmgr.log"

paso "5. Apagado como al apagar Ubuntu"
kill -TERM "$PID"; wait "$PID" && RC=0 || RC=$?; PID=""
[ "$RC" -eq 0 ] && bien "Windows se apagó solo al pedírselo" || mal "Windows no se apagó bien (código $RC)"

echo; echo "RESULTADO: $OK correctas, $FALLOS fallos."
[ "$FALLOS" -eq 0 ]
