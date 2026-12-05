#!/usr/bin/env bash
# =============================================================================
# servicios.sh — Servicios de Project Genesis en el Ubuntu del SSD:
#
#   1. Paquetes: sonido (PipeWire), SPICE para QEMU, compiladores (Rust, CMake)
#      y lo que necesita el visor de Looking Glass.
#   2. genesis-hwmgr compilado aquí (Rust del propio Ubuntu 26.04) e instalado
#      como servicio systemd en 127.0.0.1:47800, con el backend sysfs en solo
#      lectura (--read-only) hasta la fase de pruebas (decisión del 2026-12-04). El G-Helper de la VM llega
#      por 10.0.2.2:47800 (la red de usuario de QEMU lleva esa dirección al
#      127.0.0.1 del anfitrión).
#   3. looking-glass-client B8-rc1 compilado para Wayland (cage) y PipeWire.
#
# Uso (root, en WSL, con el SSD conectado):
#   bash servicios.sh RUTA_A_looking-glass-B8-rc1.tar.gz
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$AQUI/../../.." && pwd)
. "$AQUI/lib-chroot.sh"
LG_TGZ=${1:?falta el código de Looking Glass (looking-glass-B8-rc1.tar.gz)}
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap desmontar_raiz EXIT

paso "1. Paquetes"
montar_raiz
PAQ=(pipewire wireplumber pipewire-bin libspa-0.2-modules qemu-system-modules-spice
     rustc cargo build-essential cmake pkg-config
     binutils-dev libegl-dev libgl-dev libgles-dev libfontconfig-dev libgmp-dev
     libspice-protocol-dev nettle-dev libwayland-dev wayland-protocols libxkbcommon-dev
     libsamplerate0-dev libpipewire-0.3-dev libspa-0.2-dev libdecor-0-dev libfuse3-dev)
chroot "$MNT" apt-get update -qq
chroot "$MNT" apt-get install -y -qq --no-install-recommends "${PAQ[@]}" >/dev/null
chroot "$MNT" apt-get clean
echo "Rust: $(chroot "$MNT" rustc --version)"

paso "2. genesis-hwmgr"
S="$MNT/opt/genesis/src/services"
rm -rf "$S"; install -d "$S"
( cd "$REPO/services" && tar --exclude=./target -cf - . ) | tar -xf - -C "$S"
chroot "$MNT" sh -c 'cd /opt/genesis/src/services && CARGO_HOME=/opt/genesis/src/cargo cargo build --release -q -p genesis-hwmgr'
install -m 755 "$S/target/release/genesis-hwmgr" "$MNT/usr/local/bin/genesis-hwmgr"
install -d -m 755 "$MNT/opt/genesis/configs/hardware"
install -m 644 "$REPO/configs/hardware/ga403wp.json" "$MNT/opt/genesis/configs/hardware/ga403wp.json"
install -d -m 750 "$MNT/var/lib/genesis/hwmgr"
cat > "$MNT/etc/systemd/system/genesis-hwmgr.service" <<'EOF'
[Unit]
Description=Project Genesis: servicio de hardware (genesis.hw/v1) para el G-Helper de Windows
Documentation=file:///opt/genesis/src/services/genesis-hwmgr
After=local-fs.target

[Service]
# Solo lectura hasta la fase de pruebas (--read-only: lee el hardware real y
# rechaza toda escritura). Para permitir escrituras (dentro de los límites del
# perfil y con el vigilante térmico): /etc/genesis/hwmgr.conf con
# GENESIS_HWMGR_ESCRITURA=--allow-hardware-writes
Environment=GENESIS_HWMGR_ESCRITURA=--read-only
EnvironmentFile=-/etc/genesis/hwmgr.conf
ExecStart=/bin/sh -c 'exec /usr/local/bin/genesis-hwmgr --profile /opt/genesis/configs/hardware/ga403wp.json --listen 127.0.0.1:47800 --principal personal --boot-id "$(date +%%s)" --state /var/lib/genesis/hwmgr/estado.json --backend sysfs --sysfs-root /sys $GENESIS_HWMGR_ESCRITURA'
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
ProtectHome=yes
PrivateTmp=yes
ProtectSystem=full
ReadWritePaths=/var/lib/genesis/hwmgr

[Install]
WantedBy=multi-user.target
EOF
chroot "$MNT" systemctl enable genesis-hwmgr.service 2>&1 | tail -1
echo "genesis-hwmgr: $(ls -l "$MNT/usr/local/bin/genesis-hwmgr" | awk '{print $5}') bytes, servicio $(chroot "$MNT" systemctl is-enabled genesis-hwmgr.service)"

paso "3. looking-glass-client (B8-rc1)"
L="$MNT/opt/genesis/src/looking-glass"
rm -rf "$L"; install -d "$L"
tar -xzf "$LG_TGZ" -C "$L" --strip-components=1
chroot "$MNT" sh -c 'cd /opt/genesis/src/looking-glass && mkdir -p client/build && cd client/build &&
    cmake -DENABLE_X11=no -DENABLE_WAYLAND=yes -DENABLE_PIPEWIRE=yes -DENABLE_PULSEAUDIO=no \
          -DENABLE_LIBDECOR=yes -DENABLE_BACKTRACE=no -DCMAKE_BUILD_TYPE=Release .. >/dev/null &&
    make -j"$(nproc)" >/dev/null'
install -m 755 "$L/client/build/looking-glass-client" "$MNT/usr/local/bin/looking-glass-client"
chroot "$MNT" looking-glass-client --help 2>&1 | head -2 || true
echo "TERMINADO: servicios de Genesis instalados."
