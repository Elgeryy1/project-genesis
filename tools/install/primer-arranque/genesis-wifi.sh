#!/usr/bin/env bash
# =============================================================================
# genesis-wifi.sh — Conecta el Ubuntu del SSD externo a una red Wi-Fi y la deja
# guardada para los siguientes arranques (Project Genesis).
#
# Se instala como /usr/local/sbin/genesis-wifi. Uso, con la sesión iniciada:
#     sudo genesis-wifi            busca las redes, pide la contraseña y conecta
#     sudo genesis-wifi --olvidar  lista las redes guardadas y borra la elegida
#
# - La contraseña se escribe sin que se vea y no se guarda tal cual: se guarda
#   la clave WPA2 derivada (la misma que da wpa_passphrase), en /etc/netplan
#   con permisos 600.
# - Cada red va en su propio fichero /etc/netplan/60-genesis-wifi-*.yaml, así
#   se pueden guardar varias (casa, insti…) y se elige sola la que esté cerca.
# - Las redes solo WPA3 (sin WPA2) no funcionan con la clave derivada.
# - Redes con usuario y contraseña (WPA2-Enterprise, como la de un instituto):
#   PEAP con MSCHAPv2; se guarda el hash NT de la contraseña, no la contraseña.
#   No se comprueba el certificado del servidor (no se conoce su autoridad).
#
# Para las pruebas: GENESIS_RAIZ cambia la raíz de /etc/netplan y
# GENESIS_WIFI_ESCANEO da un fichero con la salida de «iw dev X scan» en lugar
# de escanear; con él no se aplica la red.
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8

RAIZ=${GENESIS_RAIZ:-}
DIR=$RAIZ/etc/netplan
ESCANEO=${GENESIS_WIFI_ESCANEO:-}

fallo() { printf 'genesis-wifi: %s\n' "$*" >&2; exit 1; }

if [ -z "$RAIZ" ] && [ "$(id -u)" != 0 ]; then
    exec sudo -- "$0" "$@"
fi
command -v python3 >/dev/null || fallo "falta python3."

# Nombre de red tal cual dentro de comillas dobles de YAML.
yaml_txt() { local s=${1//\\/\\\\}; s=${s//\"/\\\"}; printf '"%s"' "$s"; }
fichero_de() { printf '%s/60-genesis-wifi-%s.yaml' "$DIR" "$(printf '%s' "$1" | sha256sum | cut -c1-12)"; }

# --- Olvidar una red -----------------------------------------------------------
if [ "${1:-}" = "--olvidar" ]; then
    mapfile -t F < <(ls "$DIR"/60-genesis-wifi-*.yaml 2>/dev/null || true)
    [ "${#F[@]}" -gt 0 ] || { echo "No hay redes guardadas."; exit 0; }
    for i in "${!F[@]}"; do printf '%2d) %s\n' $((i + 1)) "$(sed -n 's/^# Red: //p' "${F[$i]}")"; done
    read -rp "Número de la red que quiere borrar (Intro para salir): " n
    [[ $n =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le "${#F[@]}" ] || exit 0
    rm -f -- "${F[$((n - 1))]}"
    [ -n "$RAIZ" ] || netplan apply
    echo "Red borrada."
    exit 0
fi
[ $# -eq 0 ] || fallo "uso: genesis-wifi [--olvidar]"

# --- Tarjeta Wi-Fi -------------------------------------------------------------
IF=""
for d in "$RAIZ"/sys/class/net/*/wireless; do [ -e "$d" ] && { IF=$(basename "$(dirname "$d")"); break; }; done
[ -n "$IF" ] || { [ -n "$ESCANEO" ] && IF=wlan0; } || fallo "no hay ninguna tarjeta Wi-Fi."

# --- Redes cercanas --------------------------------------------------------------
if [ -z "$ESCANEO" ]; then
    for r in /sys/class/rfkill/rfkill*; do
        [ "$(cat "$r/type" 2>/dev/null)" = wlan ] && echo 0 > "$r/soft" 2>/dev/null || true
    done
    ip link set "$IF" up
    echo "Buscando redes Wi-Fi con $IF..."
    SALIDA=""
    for _ in 1 2 3; do
        SALIDA=$(iw dev "$IF" scan 2>/dev/null) && [ -n "$SALIDA" ] && break
        sleep 2
    done
else
    SALIDA=$(cat "$ESCANEO")
fi
# Una línea por red: señal<TAB>tipo<TAB>nombre, la más fuerte primero, sin repetir
# ni ocultas. Tipo «empresa» si anuncia 802.1X (usuario y contraseña), si no «clave».
mapfile -t REDES < <(printf '%s\n' "$SALIDA" | awk '
    function sacar() { if (s != "" && n != "") print s "\t" (e ? "empresa" : "clave") "\t" n }
    /^BSS / { sacar(); s = ""; n = ""; e = 0 }
    /^[ \t]+signal:/ { s = $2 }
    /^[ \t]+SSID: / { sub(/^[ \t]+SSID: /, ""); n = $0 }
    /Authentication suites:.*802\.1X/ { e = 1 }
    END { sacar() }' |
    sort -t "$(printf '\t')" -k1,1 -g -r | awk -F '\t' '!visto[$3]++' | head -20)

TIPO=""
if [ "${#REDES[@]}" -gt 0 ]; then
    echo "Redes encontradas (la de más señal arriba):"
    for i in "${!REDES[@]}"; do
        IFS=$'\t' read -r sen tip nom <<<"${REDES[$i]}"
        [ "$tip" = empresa ] && tip="(usuario y contraseña)" || tip=""
        printf '%2d) %-32s %s dBm %s\n' $((i + 1)) "$nom" "$sen" "$tip"
    done
    read -rp "Número de su red (o escriba el nombre si no sale): " r
    if [[ $r =~ ^[0-9]+$ ]] && [ "$r" -ge 1 ] && [ "$r" -le "${#REDES[@]}" ]; then
        IFS=$'\t' read -r _ TIPO SSID <<<"${REDES[$((r - 1))]}"
    else
        SSID=$r
    fi
else
    echo "No se ha encontrado ninguna red. Puede escribir el nombre de una red oculta."
    read -rp "Nombre de la red: " SSID
fi
[ -n "$SSID" ] && [ "${#SSID}" -le 32 ] || fallo "nombre de red vacío o de más de 32 caracteres."
if [ -z "$TIPO" ]; then
    read -rp "¿La red pide usuario y contraseña (como la de un instituto)? [s/N]: " r
    [[ $r =~ ^[sS] ]] && TIPO=empresa || TIPO=clave
fi

if [ "$TIPO" = clave ]; then
    # --- Contraseña -> clave WPA2 derivada (la contraseña no se guarda) ------------
    read -rsp "Contraseña de «$SSID» (no se verá al escribirla): " CLAVE; echo
    if [ "${#CLAVE}" -eq 64 ] && [[ $CLAVE =~ ^[0-9A-Fa-f]+$ ]]; then
        PSK=${CLAVE,,}
    else
        [ "${#CLAVE}" -ge 8 ] && [ "${#CLAVE}" -le 63 ] || { CLAVE=""; fallo "la contraseña Wi-Fi debe tener de 8 a 63 caracteres."; }
        # Lo mismo que wpa_passphrase (PBKDF2-SHA1, 4096 vueltas), pero con la
        # contraseña por la entrada estándar y no en la línea de órdenes.
        PSK=$(printf '%s' "$CLAVE" | GW_SSID=$SSID python3 -c 'import hashlib, os, sys
print(hashlib.pbkdf2_hmac("sha1", sys.stdin.buffer.read(), os.environ["GW_SSID"].encode(), 4096, 32).hex())')
    fi
    CLAVE=""
    [[ $PSK =~ ^[0-9a-f]{64}$ ]] || fallo "no se pudo calcular la clave de la red."
    NOTA="Se guarda la clave WPA2 derivada, no la contraseña."
    BLOQUE=$(printf '          password: "%s"' "$PSK")
    PSK=""
else
    # --- Usuario y contraseña (WPA2-Enterprise, PEAP con MSCHAPv2) -------------------
    read -rp "Usuario de «$SSID»: " USU
    [ -n "$USU" ] || fallo "usuario vacío."
    read -rsp "Contraseña de ese usuario (no se verá al escribirla): " CLAVE; echo
    [ -n "$CLAVE" ] || fallo "contraseña vacía."
    # Se guarda el hash NT (MD4 de la contraseña en UTF-16LE), que es lo que usa
    # MSCHAPv2; wpa_supplicant lo acepta como «hash:». MD4 propio por si OpenSSL
    # no lo ofrece.
    NT=$(printf '%s' "$CLAVE" | python3 -c '
import hashlib, struct, sys
def md4(m):
    L = lambda x, n: ((x << n) | (x >> (32 - n))) & 0xffffffff
    n = len(m) * 8
    m += b"\x80" + b"\x00" * ((55 - len(m)) % 64) + struct.pack("<Q", n)
    h = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
    for i in range(0, len(m), 64):
        X = struct.unpack("<16I", m[i:i + 64]); a, b, c, d = h
        for k in range(16):
            a = L((a + ((b & c) | (~b & d)) + X[k]) & 0xffffffff, (3, 7, 11, 19)[k % 4]); a, b, c, d = d, a, b, c
        for k in range(16):
            j = (0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15)[k]
            a = L((a + ((b & c) | (b & d) | (c & d)) + X[j] + 0x5a827999) & 0xffffffff, (3, 5, 9, 13)[k % 4]); a, b, c, d = d, a, b, c
        for k in range(16):
            j = (0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15)[k]
            a = L((a + (b ^ c ^ d) + X[j] + 0x6ed9eba1) & 0xffffffff, (3, 9, 11, 15)[k % 4]); a, b, c, d = d, a, b, c
        h = [(x + y) & 0xffffffff for x, y in zip(h, (a, b, c, d))]
    return struct.pack("<4I", *h)
p = sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")
try:
    print(hashlib.new("md4", p).hexdigest())
except ValueError:
    print(md4(p).hex())')
    CLAVE=""
    [[ $NT =~ ^[0-9a-f]{32}$ ]] || fallo "no se pudo calcular el hash de la contraseña."
    NOTA="Se guarda el hash NT de la contraseña (MSCHAPv2), no la contraseña."
    BLOQUE=$(printf '          auth:\n            key-management: eap\n            method: peap\n            phase2-auth: MSCHAPV2\n            identity: %s\n            password: "hash:%s"' "$(yaml_txt "$USU")" "$NT")
    NT=""
    echo "AVISO: Ubuntu no puede comprobar el certificado del servidor de esta red (no se"
    echo "conoce su autoridad). Úsela solo en el sitio donde está la red de verdad."
fi

install -d -m 755 "$DIR"
F=$(fichero_de "$SSID")
umask 077
{
    printf '# Red: %s\n' "$SSID"
    printf '# Escrito por genesis-wifi. %s\n' "$NOTA"
    printf 'network:\n  version: 2\n  renderer: networkd\n  wifis:\n    %s:\n' "$IF"
    printf '      dhcp4: true\n      optional: true\n      access-points:\n'
    printf '        %s:\n%s\n' "$(yaml_txt "$SSID")" "$BLOQUE"
} > "$F.tmp"
chmod 600 "$F.tmp"
mv -f "$F.tmp" "$F"
BLOQUE=""
echo "Red guardada en $F."
[ -z "$ESCANEO" ] || exit 0

# --- Aplicar y comprobar ---------------------------------------------------------
netplan generate
netplan apply
printf 'Conectando'
for _ in $(seq 1 30); do
    if ip -4 -o addr show dev "$IF" | grep -q 'inet '; then break; fi
    printf '.'; sleep 1
done
echo
if ! ip -4 -o addr show dev "$IF" | grep -q 'inet '; then
    echo "No se ha conectado en 30 s. Compruebe la contraseña y vuelva a ejecutar: sudo genesis-wifi"
    echo "Detalles: sudo journalctl -b -u 'netplan-wpa-*' -n 20"
    exit 1
fi
echo "Conectado a «$SSID»: $(ip -4 -o addr show dev "$IF" | awk '{print $4}' | head -1)"
if getent hosts ubuntu.com >/dev/null 2>&1; then
    echo "Hay Internet. La red queda guardada para los siguientes arranques."
else
    echo "Hay red, pero no responde el DNS todavía (puede ser un portal de inicio de sesión)."
fi
