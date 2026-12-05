#!/usr/bin/env bash
# =============================================================================
# escritorio.sh — Windows de Genesis dentro del escritorio de Ubuntu (Project
# Genesis, Ubuntu del disco interno del G14, 2026-12-05).
#
# Es la versión de arranque-directo.sh para un Ubuntu con escritorio: instala
# las mismas piezas (genesis-windows, genesis-rtx, genesis-modo, AppArmor de
# swtpm, batería virtual, VFIO), pero NO cambia el inicio de sesión ni el
# comportamiento de la tapa. Windows se abre en una ventana desde el menú de
# aplicaciones («Windows (Genesis)») y el escritorio de Ubuntu sigue igual.
#
# - Usuario: el del escritorio (UID 1000), en los grupos kvm, video y render.
# - /etc/genesis/vm.conf: 12 GB y 12 hilos (el escritorio se queda con el
#   resto), modo virtual, ventana normal (no pantalla completa).
# - Si ya existe el disco de Windows, fija su resolución a 1920x1200.
#
# Uso (root, en el propio G14): GENESIS_NATIVO=1 bash escritorio.sh
# Se puede repetir: no pisa /etc/genesis/vm.conf si ya existe.
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "${GENESIS_NATIVO:-}" = 1 ] || { echo "escritorio.sh es solo para el modo nativo (GENESIS_NATIVO=1)." >&2; exit 2; }
. "$AQUI/lib-chroot.sh"
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR

paso "Windows de Genesis en el escritorio de Ubuntu"
montar_raiz
USUARIO=$(id -nu 1000) || parada "no hay usuario con UID 1000."
CASA=$(getent passwd 1000 | cut -d: -f6)

bash -n "$AQUI/genesis-windows"; ! grep -q $'\r' "$AQUI/genesis-windows" || parada "genesis-windows tiene CRLF."
install -m 755 "$AQUI/genesis-windows" /usr/local/bin/genesis-windows
install -m 755 "$AQUI/qga.py" /usr/local/bin/genesis-qga
install -m 755 "$AQUI/genesis-ver-windows" /usr/local/bin/genesis-ver-windows
for f in genesis-rtx genesis-modo; do
    bash -n "$AQUI/$f"; ! grep -q $'\r' "$AQUI/$f" || parada "$f tiene CRLF."
    install -m 755 "$AQUI/$f" "/usr/local/sbin/$f"
done
install -d -m 755 /etc/genesis
[ -e /etc/genesis/vm.conf ] || cat > /etc/genesis/vm.conf <<'EOF'
# Project Genesis: ajustes de la VM de Windows (los lee genesis-windows).
# Ubuntu con escritorio: la VM se queda 12 GB y 12 hilos; el resto, para Ubuntu.
GENESIS_VM_MEM=12G
GENESIS_VM_CPUS=12
# Gráficos: virtual (siempre funciona) o rtx (la RTX por VFIO y Looking Glass).
# Cambiar con: sudo genesis-modo virtual|rtx
GENESIS_VM_GPU=virtual
# En una ventana del escritorio. Cerrar la ventana no apaga Windows de golpe:
# se apaga desde Windows (Inicio → Apagar).
GENESIS_VM_DISPLAY=gtk,zoom-to-fit=on,show-menubar=off,window-close=off
EOF
echo "vm.conf: $(grep -v '^#' /etc/genesis/vm.conf | tr '\n' ' ')"

# RTX por VFIO (solo si el modo es rtx; por defecto no hace nada).
cat > /etc/systemd/system/genesis-rtx.service <<'EOF'
[Unit]
Description=Project Genesis: preparar la RTX para Windows (VFIO) si el modo es rtx
Before=display-manager.service
After=systemd-udev-settle.service systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/genesis-rtx arranque

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable genesis-rtx.service >/dev/null 2>&1
# vsock de las VM (G-Helper por vsock, navegador aislado) para el usuario
# sentado, como /dev/kvm: sin esto hace falta volver a iniciar sesión.
cat > /etc/udev/rules.d/70-genesis-vhost-vsock.rules <<'EOF'
# Project Genesis: vsock de las VM para el usuario sentado (como /dev/kvm).
KERNEL=="vhost-vsock", GROUP="kvm", MODE="0660", TAG+="uaccess"
EOF
udevadm control --reload && udevadm trigger --name-match=vhost-vsock || true
cat > /etc/udev/rules.d/81-genesis-vfio.rules <<'EOF'
# Project Genesis: la VM de Windows (grupo kvm) usa /dev/vfio/*.
SUBSYSTEM=="vfio", GROUP="kvm", MODE="0660"
EOF
cat > /etc/security/limits.d/genesis-vfio.conf <<EOF
# Project Genesis: VFIO fija en memoria la RAM de la VM de Windows.
$USUARIO  soft  memlock  unlimited
$USUARIO  hard  memlock  unlimited
EOF
command -v iasl >/dev/null || apt-get install -y -qq acpica-tools >/dev/null
B=$(mktemp -d); sed 's/\r$//' "$AQUI/bateria-virtual.asl" > "$B/bateria-virtual.asl"
( cd "$B" && iasl -we -p bateria-virtual bateria-virtual.asl >/dev/null ) || parada "no compila bateria-virtual.asl."
install -d -m 750 -o 1000 -g 1000 "$VM_DIR"
install -m 644 -o 1000 -g 1000 "$B/bateria-virtual.aml" "$VM_DIR/bateria-virtual.aml"; rm -rf "$B"
echo "RTX: genesis-rtx, genesis-modo, servicio, reglas de vfio, memlock y batería virtual."

# AppArmor: swtpm solo puede usar las carpetas de libvirt y del usuario.
P=/etc/apparmor.d/usr.bin.swtpm
if [ -f "$P" ]; then
    grep -q 'local/usr.bin.swtpm' "$P" || parada "el perfil de AppArmor de swtpm no incluye local/usr.bin.swtpm."
    install -d -m 755 /etc/apparmor.d/local
    cat > /etc/apparmor.d/local/usr.bin.swtpm <<'EOF'
# Project Genesis: TPM emulado de la VM de Windows (genesis-windows).
owner /var/lib/genesis/vm/tpm/ rw,
owner /var/lib/genesis/vm/tpm/** rwk,
owner /run/user/[0-9]*/genesis/ rw,
owner /run/user/[0-9]*/genesis/** rwk,
owner /run/genesis-*/ rw,
owner /run/genesis-*/** rwk,
EOF
    apparmor_parser -r -T -W "$P" || parada "el perfil de AppArmor de swtpm no compila."
    echo "AppArmor: swtpm puede usar el TPM de la VM."
fi

usermod -aG kvm,video,render "$USUARIO"
echo "Grupos de $USUARIO: $(id -nG "$USUARIO")"

# Lanzador en el menú de aplicaciones.
A="$CASA/.local/share/applications"
install -d -o 1000 -g 1000 "$A"
cat > "$A/genesis-windows.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Windows (Genesis)
Comment=Windows 11 de Project Genesis en una ventana
Exec=sh -c 'mkdir -p "$HOME/.local/state/genesis" && GENESIS_LOG_DIR="$HOME/.local/state/genesis" exec /usr/local/bin/genesis-windows'
Icon=computer
Terminal=false
Categories=System;Emulator;
StartupNotify=false
EOF
chown 1000:1000 "$A/genesis-windows.desktop"
echo "Lanzador: $A/genesis-windows.desktop"

# Resolución de Windows (variable PlatformConfig de OVMF): 1920x1200 (16:10, el
# panel del G14) o la de GENESIS_VM_RES, p. ej. 1920x1080 para un monitor externo.
if [ -e "$VM_DIR/OVMF_VARS.fd" ]; then
    command -v virt-fw-vars >/dev/null || apt-get install -y -qq python3-virt-firmware >/dev/null
    J=$(mktemp)
    # Dos UINT32 en little-endian: ancho y alto (GENESIS_VM_RES, por defecto 1920x1200).
    RES=${GENESIS_VM_RES:-1920x1200}
    [[ $RES =~ ^([0-9]{3,4})x([0-9]{3,4})$ ]] || parada "GENESIS_VM_RES no válido: $RES (p. ej. 1920x1080)."
    le32() { printf '%08x' "$1" | sed -E 's/(..)(..)(..)(..)/\4\3\2\1/'; }
    DATOS="$(le32 "${BASH_REMATCH[1]}")$(le32 "${BASH_REMATCH[2]}")"
    printf '{"version": 2, "variables": [{"name": "PlatformConfig", "guid": "7235c51c-0c80-4cab-87ac-3b084a6304b1", "attr": 3, "data": "%s"}]}\n' "$DATOS" > "$J"
    virt-fw-vars -i "$VM_DIR/OVMF_VARS.fd" -o "$VM_DIR/OVMF_VARS.fd.nuevo" --set-json "$J" >/dev/null
    mv -f "$VM_DIR/OVMF_VARS.fd.nuevo" "$VM_DIR/OVMF_VARS.fd"
    rm -f "$J"
    echo "Resolución de Windows: $RES."
fi
[ -e "$VM_DIR/windows.qcow2" ] && chown -R 1000:1000 "$VM_DIR" ||
    echo "AVISO: todavía no hay $VM_DIR/windows.qcow2 (instalar-windows.sh)."
echo "TERMINADO: Windows de Genesis listo en el escritorio."
