#!/usr/bin/env bash
# =============================================================================
# red.sh — Genesis Network Manager en el Ubuntu del SSD (Project Genesis).
#
# 1. NetworkManager gestiona la red del anfitrión (Wi-Fi y cable): escanear,
#    WPA2/WPA3, WPA2-Enterprise, redes guardadas y conexión automática. netplan
#    pasa a «renderer: NetworkManager». Los ficheros de netplan anteriores
#    (cable con networkd y redes de genesis-wifi) se guardan en
#    /etc/genesis/red-antigua/ (root, 0600) y dejan de usarse: las redes se
#    vuelven a añadir desde Windows (Genesis Red) o con nmtui.
# 2. genesis-netd (servicio, 127.0.0.1:47801): deja que la app Genesis Red de
#    Windows maneje el Wi-Fi. La VM llega por 10.0.2.2:47801 (red de usuario de
#    QEMU), sin depender de Internet. La conexión es del anfitrión: la comparten
#    Ubuntu y todas las VM (NAT).
# 3. genesis-wifi pasa a abrir nmtui (la herramienta de texto de NetworkManager).
#
# Uso (root, en WSL, con el SSD conectado): bash red.sh
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$AQUI/../../.." && pwd)
. "$AQUI/lib-chroot.sh"
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap desmontar_raiz EXIT

paso "1. NetworkManager"
montar_raiz
chroot "$MNT" apt-get update -qq
chroot "$MNT" apt-get install -y -qq --no-install-recommends network-manager >/dev/null
chroot "$MNT" apt-get clean
A="$MNT/etc/genesis/red-antigua"
install -d -m 700 "$A"
for f in "$MNT"/etc/netplan/50-genesis-cable.yaml "$MNT"/etc/netplan/60-genesis-wifi-*.yaml; do
    [ -e "$f" ] || continue
    mv "$f" "$A/"; chmod 600 "$A/$(basename "$f")"
    echo "Guardado y retirado de netplan: $(basename "$f")"
done
cat > "$MNT/etc/netplan/01-genesis-red.yaml" <<'EOF'
# Project Genesis: NetworkManager gestiona la red (Wi-Fi y cable); Windows la
# maneja con Genesis Red (genesis-netd). Sin interfaces fijas: NetworkManager
# configura el cable por DHCP y el Wi-Fi según las redes guardadas.
network:
  version: 2
  renderer: NetworkManager
EOF
chmod 600 "$MNT/etc/netplan/01-genesis-red.yaml"
# Ubuntu Server deja el cable fuera de NetworkManager salvo que netplan diga
# otra cosa; este fichero vacío (mismo nombre que el de /usr/lib) hace que
# NetworkManager gestione todos los dispositivos. networkd ya no hace nada.
install -d -m 755 "$MNT/etc/NetworkManager/conf.d"
: > "$MNT/etc/NetworkManager/conf.d/10-globally-managed-devices.conf"
chroot "$MNT" systemctl disable systemd-networkd.service systemd-networkd.socket >/dev/null 2>&1 || true
# Que el arranque no espere a tener red (la VM no la necesita para arrancar).
chroot "$MNT" systemctl disable systemd-networkd-wait-online.service NetworkManager-wait-online.service >/dev/null 2>&1 || true
chroot "$MNT" systemctl enable NetworkManager.service >/dev/null 2>&1
echo "NetworkManager: $(chroot "$MNT" systemctl is-enabled NetworkManager.service); netplan: renderer NetworkManager"

paso "2. genesis-netd"
python3 -m unittest discover -s "$REPO/services/genesis-netd/tests" 2>&1 | tail -1
install -d -m 755 "$MNT/usr/local/lib/genesis"
install -m 644 "$REPO/services/genesis-netd/genesis_netd.py" "$MNT/usr/local/lib/genesis/genesis_netd.py"
chroot "$MNT" python3 -m py_compile /usr/local/lib/genesis/genesis_netd.py
cat > "$MNT/usr/local/sbin/genesis-netd" <<'EOF'
#!/bin/sh
exec /usr/bin/python3 /usr/local/lib/genesis/genesis_netd.py "$@"
EOF
chmod 755 "$MNT/usr/local/sbin/genesis-netd"
cat > "$MNT/etc/systemd/system/genesis-netd.service" <<'EOF'
[Unit]
Description=Project Genesis: gestor de red para Windows (genesis.net/v1)
After=NetworkManager.service
Wants=NetworkManager.service

[Service]
ExecStart=/usr/local/sbin/genesis-netd --listen 127.0.0.1:47801
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
ProtectHome=yes
PrivateTmp=yes
ProtectSystem=strict
ReadWritePaths=/etc/NetworkManager/system-connections

[Install]
WantedBy=multi-user.target
EOF
chroot "$MNT" systemctl enable genesis-netd.service >/dev/null 2>&1
echo "genesis-netd: servicio $(chroot "$MNT" systemctl is-enabled genesis-netd.service)"
# Prueba en el sistema instalado (Python del SSD) con el backend simulado.
chroot "$MNT" python3 /usr/local/lib/genesis/genesis_netd.py --simulado --cli scan >/dev/null &&
    echo "genesis-netd responde en el Python del SSD ($(chroot "$MNT" python3 --version))."

paso "3. genesis-wifi → nmtui"
cat > "$MNT/usr/local/sbin/genesis-wifi" <<'EOF'
#!/bin/sh
# Project Genesis: la red la gestiona NetworkManager. Desde Windows: Genesis Red
# (icono de Wi-Fi en la bandeja). Desde aquí: nmtui.
echo "Las redes Wi-Fi se gestionan desde Windows (Genesis Red, en la bandeja) o aquí con nmtui."
exec nmtui connect
EOF
chmod 755 "$MNT/usr/local/sbin/genesis-wifi"
rm -f "$MNT/etc/profile.d/genesis-wifi.sh"
echo "TERMINADO: Genesis Network Manager instalado en el anfitrión."
