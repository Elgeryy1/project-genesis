#!/usr/bin/env bash
# =============================================================================
# arranque-directo.sh — Deja el Ubuntu del SSD arrancando directo a Windows a
# pantalla completa (Project Genesis, Hito 4; decisión del propietario del
# 2026-12-04: sin contraseña).
#
# - Inicio de sesión automático del usuario genesis en tty1 (getty).
# - Al entrar en tty1 se abre genesis-sesion: cage + VM de Windows.
# - genesis en los grupos kvm, video y render.
# - Tapa del portátil: no suspende (la suspensión con la VM aún no está probada,
#   R4/GPU-4). La pantalla se queda encendida.
# - Las demás consolas (Ctrl+Alt+F2…) siguen pidiendo usuario y contraseña.
#
# Uso (root, en WSL, con el SSD conectado): bash arranque-directo.sh
# =============================================================================
set -Eeuo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$AQUI/lib-chroot.sh"
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR
trap desmontar_raiz EXIT

paso "Arranque directo a Windows"
montar_raiz
for f in genesis-windows genesis-sesion; do
    bash -n "$AQUI/$f"; ! grep -q $'\r' "$AQUI/$f" || parada "$f tiene CRLF."
    install -m 755 "$AQUI/$f" "$MNT/usr/local/bin/$f"
done
for f in genesis-rtx genesis-modo; do
    bash -n "$AQUI/$f"; ! grep -q $'\r' "$AQUI/$f" || parada "$f tiene CRLF."
    install -m 755 "$AQUI/$f" "$MNT/usr/local/sbin/$f"
done
install -d -m 755 "$MNT/etc/genesis"
[ -e "$MNT/etc/genesis/vm.conf" ] || cat > "$MNT/etc/genesis/vm.conf" <<'EOF'
# Project Genesis: ajustes de la VM de Windows (los lee genesis-windows).
# Memoria y procesadores de la VM. El G14 tiene 32 GB y 24 hilos.
GENESIS_VM_MEM=16G
GENESIS_VM_CPUS=16
# Gráficos: virtual (siempre funciona) o rtx (la RTX por VFIO y Looking Glass).
# Cambiar con: sudo genesis-modo virtual|rtx
GENESIS_VM_GPU=virtual
EOF
grep -q '^GENESIS_VM_GPU=' "$MNT/etc/genesis/vm.conf" || printf '# Gráficos: virtual o rtx (sudo genesis-modo virtual|rtx)
GENESIS_VM_GPU=virtual
' >> "$MNT/etc/genesis/vm.conf"

# RTX por VFIO (modo rtx): el servicio la prepara al arrancar si toca; los
# dispositivos /dev/vfio/* para el grupo kvm; y memoria bloqueable para el
# usuario genesis (VFIO fija en memoria toda la RAM de la VM).
cat > "$MNT/etc/systemd/system/genesis-rtx.service" <<'EOF'
[Unit]
Description=Project Genesis: preparar la RTX para Windows (VFIO) si el modo es rtx
Before=getty@tty1.service
After=systemd-udev-settle.service systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/genesis-rtx arranque

[Install]
WantedBy=multi-user.target
EOF
chroot "$MNT" systemctl enable genesis-rtx.service >/dev/null 2>&1
cat > "$MNT/etc/udev/rules.d/81-genesis-vfio.rules" <<'EOF'
# Project Genesis: la VM de Windows (usuario genesis, grupo kvm) usa /dev/vfio/*.
SUBSYSTEM=="vfio", GROUP="kvm", MODE="0660"
EOF
cat > "$MNT/etc/security/limits.d/genesis-vfio.conf" <<'EOF'
# Project Genesis: VFIO fija en memoria la RAM de la VM de Windows.
genesis  soft  memlock  unlimited
genesis  hard  memlock  unlimited
EOF
echo "RTX: genesis-rtx, genesis-modo, genesis-rtx.service, reglas de vfio y memlock instalados."
# Batería virtual para la VM en modo rtx (el controlador de NVIDIA para portátiles
# no arranca sin batería): SSDT compilado con iasl.
command -v iasl >/dev/null || apt-get install -y -qq acpica-tools >/dev/null
B=$(mktemp -d); sed 's/\r$//' "$AQUI/bateria-virtual.asl" > "$B/bateria-virtual.asl"
( cd "$B" && iasl -we -p bateria-virtual bateria-virtual.asl >/dev/null ) || parada "no compila bateria-virtual.asl."
install -d -m 750 "$MNT$VM_DIR"
install -m 644 "$B/bateria-virtual.aml" "$MNT$VM_DIR/bateria-virtual.aml"; rm -rf "$B"
echo "RTX: batería virtual (SSDT) en $VM_DIR/bateria-virtual.aml."

# Sonido de Windows por PipeWire (sesión del usuario genesis).
if [ -e "$MNT/usr/lib/systemd/user/pipewire.socket" ]; then
    chroot "$MNT" systemctl --global enable pipewire.socket wireplumber.service >/dev/null 2>&1 || true
    echo "Sonido: PipeWire activado para la sesión."
fi

install -d -m 755 "$MNT/etc/systemd/system/getty@tty1.service.d"
cat > "$MNT/etc/systemd/system/getty@tty1.service.d/genesis-autologin.conf" <<'EOF'
# Project Genesis: inicio de sesión automático en tty1 (abre Windows).
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \\u' --noclear --autologin genesis %I $TERM
EOF

cat > "$MNT/etc/profile.d/zz-genesis-sesion.sh" <<'EOF'
# Project Genesis: en tty1, el usuario genesis entra directo a Windows.
if [ "$(id -un)" = genesis ] && [ "$(tty)" = /dev/tty1 ] && [ -z "${WAYLAND_DISPLAY:-}" ] \
   && [ ! -e "$HOME/.genesis-sin-windows" ] && [ -x /usr/local/bin/genesis-sesion ]; then
    /usr/local/bin/genesis-sesion
fi
EOF
chmod 644 "$MNT/etc/profile.d/zz-genesis-sesion.sh"

chroot "$MNT" usermod -aG kvm,video,render genesis

# La RTX no la usa Ubuntu: queda en frío hasta pasarla a Windows por VFIO
# (ADR-0011). nouveau no tiene OpenGL para Blackwell y hacía fallar a cage al
# iniciar EGL en todas las GPU (2026-12-04). Se quita del arranque.
cat > "$MNT/etc/modprobe.d/genesis-sin-nouveau.conf" <<'EOF'
# Project Genesis: la RTX no la maneja el anfitrión (ADR-0011).
blacklist nouveau
options nouveau modeset=0
EOF
if chroot "$MNT" sh -c 'command -v lsinitrd' >/dev/null &&    chroot "$MNT" sh -c 'lsinitrd /boot/initrd.img-$(ls /boot | sed -n "s/^vmlinuz-//p" | sort -V | tail -1)' 2>/dev/null | grep -q '/nouveau\.ko'; then
    echo "nouveau está en el initramfs: regenerándolo."
    chroot "$MNT" sh -c 'dracut -f --regenerate-all' >/dev/null
fi
echo "nouveau: fuera del arranque (/etc/modprobe.d/genesis-sin-nouveau.conf)."
# Sin controlador, la RTX y su audio pueden quedarse encendidos: que el núcleo
# los suspenda cuando no se usan (gestión de energía en tiempo de ejecución).
cat > "$MNT/etc/udev/rules.d/80-genesis-rtx-runtime-pm.rules" <<'EOF'
# Project Genesis: RTX (y su audio HDA) sin controlador en el anfitrión: suspensión en tiempo de ejecución.
ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x030000", TEST=="power/control", ATTR{power/control}="auto"
ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x040300", TEST=="power/control", ATTR{power/control}="auto"
EOF
echo "RTX: suspensión en tiempo de ejecución (/etc/udev/rules.d/80-genesis-rtx-runtime-pm.rules)."

# AppArmor limita swtpm a las carpetas de libvirt y del usuario; el TPM de la VM
# vive en /var/lib/genesis/vm/tpm y su socket en /run/user/UID/genesis. Sin esto,
# en el G14 swtpm no arranca («Permission denied», 2026-12-04; en WSL no hay
# AppArmor y no se vio). Se añade en el fichero local que prevé el perfil.
P="$MNT/etc/apparmor.d/usr.bin.swtpm"
if [ -f "$P" ]; then
    grep -q 'local/usr.bin.swtpm' "$P" || parada "el perfil de AppArmor de swtpm no incluye local/usr.bin.swtpm."
    install -d -m 755 "$MNT/etc/apparmor.d/local"
    cat > "$MNT/etc/apparmor.d/local/usr.bin.swtpm" <<'EOF'
# Project Genesis: TPM emulado de la VM de Windows (genesis-windows).
owner /var/lib/genesis/vm/tpm/ rw,
owner /var/lib/genesis/vm/tpm/** rwk,
owner /run/user/[0-9]*/genesis/ rw,
owner /run/user/[0-9]*/genesis/** rwk,
EOF
    rm -f "$MNT"/var/cache/apparmor/*/usr.bin.swtpm
    if chroot "$MNT" apparmor_parser -QTK /etc/apparmor.d/usr.bin.swtpm 2>"$MNT/tmp/aa.err"; then
        echo "AppArmor: swtpm puede usar el TPM de la VM (perfil comprobado)."
    else
        cat "$MNT/tmp/aa.err"; parada "el perfil de AppArmor de swtpm no compila."
    fi
fi
echo "Grupos de genesis: $(chroot "$MNT" id -nG genesis)"

install -d -m 755 "$MNT/etc/systemd/logind.conf.d"
cat > "$MNT/etc/systemd/logind.conf.d/50-genesis.conf" <<'EOF'
# Project Genesis: con la VM de Windows abierta, cerrar la tapa no suspende
# (suspensión con VM sin probar: RISKS.md R4, TEST_PLAN.md GPU-4).
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF

V="$MNT$VM_DIR"
# Resolución de Windows: el controlador básico de pantalla usa la del firmware
# (OVMF), que por defecto es 1280x800. 1920x1200 es 16:10 como el panel del G14
# (2880x1800) y se escala a 1,5x. Variable «PlatformConfig» de OVMF
# (OvmfPkg/PlatformDxe): dos UINT32, ancho y alto, NV+BS.
if [ -e "$V/OVMF_VARS.fd" ]; then
    command -v virt-fw-vars >/dev/null || apt-get install -y -qq python3-virt-firmware >/dev/null
    J=$(mktemp)
    printf '{"version": 2, "variables": [{"name": "PlatformConfig", "guid": "7235c51c-0c80-4cab-87ac-3b084a6304b1", "attr": 3, "data": "80070000b0040000"}]}
' > "$J"
    virt-fw-vars -i "$V/OVMF_VARS.fd" -o "$V/OVMF_VARS.fd.nuevo" --set-json "$J" >/dev/null
    mv -f "$V/OVMF_VARS.fd.nuevo" "$V/OVMF_VARS.fd"
    virt-fw-vars -i "$V/OVMF_VARS.fd" --output-json "$J" >/dev/null 2>&1; grep -q '"PlatformConfig"' "$J" && rm -f "$J" &&
        echo "Resolución de Windows: 1920x1200 (PlatformConfig de OVMF)." || parada "no se pudo escribir PlatformConfig."
fi
if [ -e "$V/windows.qcow2" ]; then
    chown -R 1000:1000 "$V"; chmod 750 "$V"
    echo "VM: $(ls "$V" | tr '\n' ' ')"
else
    echo "AVISO: todavía no hay $VM_DIR/windows.qcow2; genesis-sesion avisará y dejará la consola."
fi
echo "TERMINADO: arranque directo a Windows configurado."
