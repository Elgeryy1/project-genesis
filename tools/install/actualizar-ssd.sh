#!/usr/bin/env bash
# =============================================================================
# actualizar-ssd.sh — Añade herramientas al Ubuntu ya instalado en el SSD
# externo (Project Genesis). Ahora: el comando genesis-wifi.
#
# Se ejecuta como root en la distribución Ubuntu de WSL, con el disco conectado
# con «wsl --mount --bare» (lo hace Update-GenesisSsd.ps1).
#
# - Comprueba la identidad del disco (lib-ssd.sh) y la raíz de Ubuntu (UUID).
# - Solo escribe en la partición 4: /usr/local/sbin/genesis-wifi, un aviso al
#   iniciar sesión en /etc/profile.d y /etc/adjtime (RTC en hora local, como
#   Windows). No toca la 1, la 2 ni la 3, ni la NVRAM,
#   ni la marca del primer arranque (el inventario no se repite).
# - Prueba genesis-wifi dentro del sistema instalado (chroot) con un escaneo
#   falso y una raíz temporal, y comprueba que su netplan genera la clave WPA2
#   derivada sin comillas. Ninguna contraseña real interviene.
#
# Uso: bash actualizar-ssd.sh FICHERO_DE_REGISTRO
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8

LOG=${1:?falta el fichero de registro}
exec > >(tee -a "$LOG") 2>&1

AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib-ssd.sh
. "$AQUI/lib-ssd.sh"
UUID4_ESPERADO=2ee17e88-5353-4d98-a581-bc11e8ada23d
MNT=/mnt/genesis-target
WIFI="$AQUI/primer-arranque/genesis-wifi.sh"

paso()  { printf '\n==== %s  [%s]\n' "$*" "$(date -u +%H:%M:%S)"; }
parada() { printf '\nPARADA: %s\nNo se ha escrito nada más en el disco.\n' "$*"; exit 3; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
limpiar() {
    set +e
    rm -rf "$MNT/tmp/genesis-wifi-prueba" 2>/dev/null
    for m in "$MNT/sys" "$MNT/proc" "$MNT/dev" "$MNT"; do mountpoint -q "$m" && umount -l "$m"; done
    sync
}
trap limpiar EXIT

# -----------------------------------------------------------------------------
paso "1. Identificación del disco y de la raíz de Ubuntu"
identificar_ssd
[ "$(blkid -s UUID -o value "$P4")" = "$UUID4_ESPERADO" ] || parada "la partición 4 no es la raíz de Ubuntu instalada (UUID distinto)."
[ -f "$WIFI" ] || parada "falta tools/install/primer-arranque/genesis-wifi.sh."
bash -n "$WIFI"
! grep -q $'\r' "$WIFI" || parada "genesis-wifi.sh tiene finales de línea de Windows (CRLF)."
echo "Identidad comprobada: $P4 es la raíz de Ubuntu ($UUID4_ESPERADO)."

# -----------------------------------------------------------------------------
paso "2. Instalación de genesis-wifi en la partición 4"
mkdir -p "$MNT"
mount "$P4" "$MNT"
grep -qs '^ID=ubuntu' "$MNT/etc/os-release" || parada "la partición 4 no contiene Ubuntu."
if [ -e "$MNT/var/lib/genesis/primer-arranque.hecho" ]; then
    echo "Primer arranque ya hecho el $(cat "$MNT/var/lib/genesis/primer-arranque.hecho"): no se repetirá."
else
    echo "AVISO: no está la marca del primer arranque; el próximo arranque hará el inventario y se apagará."
fi
for b in usr/bin/python3 usr/sbin/netplan usr/sbin/wpa_supplicant usr/sbin/iw; do
    [ -x "$MNT/$b" ] && echo "Presente: /$b" || parada "falta /$b en el sistema instalado."
done
install -m 755 "$WIFI" "$MNT/usr/local/sbin/genesis-wifi"
cat > "$MNT/etc/profile.d/genesis-wifi.sh" <<'EOF'
# Project Genesis: recuerda cómo conectar el Wi-Fi mientras no haya ninguna red guardada.
if [ -t 1 ] && ! ls /etc/netplan/60-genesis-wifi-*.yaml >/dev/null 2>&1; then
    printf '\n  Para conectar el Wi-Fi escriba:  sudo genesis-wifi\n\n'
fi
EOF
chmod 644 "$MNT/etc/profile.d/genesis-wifi.sh"
# Windows guarda la hora local en el reloj del equipo (RTC); Ubuntu, por defecto,
# la lee como UTC y en el primer arranque iba una hora adelantada. Con LOCAL,
# Ubuntu lee y escribe el RTC en hora local y no le cambia la hora a Windows.
if [ "$(sed -n 3p "$MNT/etc/adjtime" 2>/dev/null)" != LOCAL ]; then
    printf '0.0 0 0.0\n0\nLOCAL\n' > "$MNT/etc/adjtime"
    echo "Reloj: el RTC se trata como hora local, como en Windows (/etc/adjtime)."
else
    echo "Reloj: el RTC ya se trataba como hora local."
fi
echo "Zona horaria: $(readlink "$MNT/etc/localtime" 2>/dev/null | sed 's#.*/zoneinfo/##' || echo '?')"
ls -l "$MNT/usr/local/sbin/genesis-wifi" "$MNT/etc/profile.d/genesis-wifi.sh"

# -----------------------------------------------------------------------------
paso "3. Prueba de genesis-wifi dentro del sistema instalado (raíz temporal, red falsa)"
mount --bind /dev "$MNT/dev"; mount -t proc proc "$MNT/proc"; mount -t sysfs sysfs "$MNT/sys"

# La última console= de la línea del kernel es /dev/console, donde systemd escribe
# cómo va el arranque. Con ttyS0 al final (para las pruebas en QEMU), la pantalla
# del portátil se quedaba quieta a los 3 s y parecía colgado. tty0 al final: el
# arranque se ve en la pantalla y el puerto serie sigue recibiendo el kernel.
G="$MNT/etc/default/grub.d/50-genesis.cfg"
[ -f "$G" ] || parada "falta /etc/default/grub.d/50-genesis.cfg."
if grep -q '^GRUB_CMDLINE_LINUX="console=tty0 console=ttyS0,115200n8"$' "$G"; then
    sed -i 's/^GRUB_CMDLINE_LINUX="console=tty0 console=ttyS0,115200n8"$/GRUB_CMDLINE_LINUX="console=ttyS0,115200n8 console=tty0"/' "$G"
    chroot "$MNT" update-grub 2>&1 | tail -3
fi
grep -q 'console=ttyS0,115200n8 console=tty0' "$MNT/boot/grub/grub.cfg" &&
    echo "Arranque: los mensajes de systemd salen en la pantalla (console=tty0 al final)." ||
    parada "grub.cfg no tiene la consola nueva."
P=/tmp/genesis-wifi-prueba
mkdir -p "$MNT$P/raiz"
printf 'BSS 00:00:00:00:00:01(on wlan0)\n\tsignal: -50.00 dBm\n\tSSID: GenesisPrueba\n' > "$MNT$P/escaneo.txt"
# Contraseña de prueba inventada; no es la de ninguna red.
printf '1\nprueba-genesis-123\n' |
    chroot "$MNT" env GENESIS_RAIZ=$P/raiz GENESIS_WIFI_ESCANEO=$P/escaneo.txt /usr/local/sbin/genesis-wifi
chroot "$MNT" netplan generate --root-dir "$P/raiz"
C=$(cat "$MNT$P"/raiz/run/netplan/wpa-*.conf)
grep -qE '^[[:space:]]*psk=[0-9a-f]{64}$' <<<"$C" && echo "netplan del sistema instalado: clave WPA2 derivada sin comillas (correcto)." ||
    parada "el netplan del sistema instalado no trata la clave de 64 hexadecimales como PSK."
# Red con usuario y contraseña (PEAP), también inventada.
printf 'BSS 00:00:00:00:00:02(on wlan0)
	signal: -50.00 dBm
	SSID: GenesisEmpresa
	RSN:	 * Version: 1
		 * Authentication suites: IEEE 802.1X
' > "$MNT$P/escaneo2.txt"
printf '1
usuario.prueba
prueba-genesis-123
' |
    chroot "$MNT" env GENESIS_RAIZ=$P/raiz GENESIS_WIFI_ESCANEO=$P/escaneo2.txt /usr/local/sbin/genesis-wifi
chroot "$MNT" netplan generate --root-dir "$P/raiz"
C=$(cat "$MNT$P"/raiz/run/netplan/wpa-*.conf)
grep -qE '^[[:space:]]*password=hash:[0-9a-f]{32}$' <<<"$C" && grep -q 'phase2="auth=MSCHAPV2"' <<<"$C" &&
    echo "netplan del sistema instalado: PEAP con hash NT sin comillas (correcto)." ||
    parada "el netplan del sistema instalado no escribe bien la red con usuario y contraseña."
grep -q 'prueba-genesis-123' -r "$MNT$P/raiz" && parada "la contraseña de prueba aparece en claro." || echo "La contraseña no se guarda en claro."
echo "Versión de netplan: $(chroot "$MNT" dpkg-query -W -f '${Version}' netplan.io 2>/dev/null || echo '?')"

echo
echo "TERMINADO: genesis-wifi instalado en el SSD y probado."
