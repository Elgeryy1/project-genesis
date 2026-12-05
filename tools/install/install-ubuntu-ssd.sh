#!/usr/bin/env bash
# =============================================================================
# install-ubuntu-ssd.sh — Instala Ubuntu Server 26.04 mínimo en las particiones
# 3 (EFI) y 4 (raíz) del SSD externo ROG ESD-S1CL, desde WSL2 (Project Genesis).
#
# Se ejecuta como root dentro de la distribución Ubuntu de WSL, después de que
# Windows haya conectado el disco entero con «wsl --mount \\.\PHYSICALDRIVEn --bare»
# (lo hace Install-GenesisUbuntuSsd.ps1).
#
# Garantías:
#   - Identifica el disco por el GUID de su tabla GPT y cada partición por su
#     PARTUUID y su tamaño. Si algo no coincide, se para antes de escribir.
#   - Solo formatea y escribe en las particiones 3 y 4. Nunca monta la 1 ni la 2.
#   - No toca la NVRAM de UEFI: grub-install con --no-nvram, y el arranque
#     portátil queda en EFI/BOOT/BOOTX64.EFI (shim firmado, Secure Boot).
#   - Si la partición 3 o la 4 contienen algo que no parezca un intento anterior
#     de instalar Ubuntu, se para sin formatear.
#   - La prueba de arranque en QEMU usa snapshot=on: no escribe en el disco.
#
# Uso: bash install-ubuntu-ssd.sh FICHERO_DE_REGISTRO
# =============================================================================
set -Eeuo pipefail
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive

LOG=${1:?falta el fichero de registro}
exec > >(tee -a "$LOG") 2>&1

# shellcheck source=lib-ssd.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib-ssd.sh"
SUITE=resolute
MIRROR=http://archive.ubuntu.com/ubuntu
HOSTNAME_NUEVO=genesis-lab
USUARIO=genesis
MNT=/mnt/genesis-target

paso()  { printf '\n==== %s  [%s]\n' "$*" "$(date -u +%H:%M:%S)"; }
parada() { printf '\nPARADA: %s\nNo se ha escrito nada más en el disco.\n' "$*"; exit 3; }
trap 'echo "ERROR en la línea $LINENO: $BASH_COMMAND"' ERR

limpiar() {
    set +e
    for m in "$MNT/boot/efi" "$MNT/dev/pts" "$MNT/dev" "$MNT/proc" "$MNT/sys" "$MNT/run" "$MNT" /mnt/genesis-ro; do
        mountpoint -q "$m" && umount -l "$m"
    done
    sync
}
trap limpiar EXIT

# -----------------------------------------------------------------------------
paso "1. Herramientas en WSL"
apt-get update -qq
apt-get install -y -qq debootstrap qemu-system-x86 ovmf dosfstools gdisk e2fsprogs >/dev/null
debootstrap --version | head -1

# -----------------------------------------------------------------------------
paso "2. Identificación del disco"
identificar_ssd
sgdisk -p "$DEV"
echo "Identidad comprobada: GPT $PTUUID; 1 y 2 no se tocan; se usarán $P3 (EFI) y $P4 (raíz)."

# -----------------------------------------------------------------------------
paso "3. Restos del intento anterior"
mkdir -p /mnt/genesis-ro
T3=$(blkid -p -s TYPE -o value "$P3" 2>/dev/null || true)
T4=$(blkid -p -s TYPE -o value "$P4" 2>/dev/null || true)
echo "Partición 3: sistema de ficheros «${T3:-ninguno}»"
echo "Partición 4: sistema de ficheros «${T4:-ninguno}»"
case $T3 in
    "") ;;
    vfat)
        mount -o ro "$P3" /mnt/genesis-ro
        find /mnt/genesis-ro -maxdepth 3 | sed 's/^/  /'
        RAROS=$(find /mnt/genesis-ro -mindepth 1 -maxdepth 2 | grep -viE '^/mnt/genesis-ro/(efi|efi/ubuntu|efi/boot|system volume information)$' || true)
        umount /mnt/genesis-ro
        [ -z "$RAROS" ] || parada "la partición 3 contiene algo que no es de Ubuntu: $RAROS"
        ;;
    *) parada "la partición 3 tiene un sistema de ficheros inesperado ($T3)." ;;
esac
case $T4 in
    "") ;;
    ext4)
        mount -o ro "$P4" /mnt/genesis-ro
        ls -la /mnt/genesis-ro | sed 's/^/  /'
        df -h /mnt/genesis-ro | tail -1 | sed 's/^/  ocupación: /'
        [ -f /mnt/genesis-ro/etc/os-release ] && sed 's/^/  /' /mnt/genesis-ro/etc/os-release | head -3
        OTROS=$(find /mnt/genesis-ro -mindepth 1 -maxdepth 1 ! -name lost+found | wc -l)
        UBU=0; grep -qs '^ID=ubuntu' /mnt/genesis-ro/etc/os-release && UBU=1
        umount /mnt/genesis-ro
        [ "$OTROS" -eq 0 ] || [ "$UBU" -eq 1 ] || parada "la partición 4 tiene ficheros que no son una instalación de Ubuntu."
        ;;
    *) parada "la partición 4 tiene un sistema de ficheros inesperado ($T4)." ;;
esac
echo "Solo hay restos de un intento de instalación (o nada): se pueden formatear la 3 y la 4."

# -----------------------------------------------------------------------------
paso "4. Formato de las particiones 3 y 4"
wipefs -a "$P3" "$P4"
mkfs.vfat -F 32 -n GENESIS-EFI "$P3"
mkfs.ext4 -F -q -L genesis-root "$P4"
UUID3=$(blkid -s UUID -o value "$P3"); UUID4=$(blkid -s UUID -o value "$P4")
echo "UUID EFI: $UUID3   UUID raíz: $UUID4"

# -----------------------------------------------------------------------------
paso "5. Sistema base (debootstrap $SUITE)"
mkdir -p "$MNT"
mount "$P4" "$MNT"
mkdir -p "$MNT/boot/efi"
mount "$P3" "$MNT/boot/efi"
debootstrap --arch=amd64 --components=main,restricted,universe "$SUITE" "$MNT" "$MIRROR" >/dev/null
echo "debootstrap terminado."

for d in dev dev/pts proc sys run; do mkdir -p "$MNT/$d"; done
mount --bind /dev "$MNT/dev"
mount -t devpts devpts "$MNT/dev/pts"
mount -t proc proc "$MNT/proc"
mount -t sysfs sysfs "$MNT/sys"
mount -t tmpfs tmpfs "$MNT/run"
# DNS dentro del chroot: copia del de WSL (al final se vuelve a enlazar a systemd-resolved).
rm -f "$MNT/etc/resolv.conf"
cat /etc/resolv.conf > "$MNT/etc/resolv.conf"
chroot "$MNT" getent hosts archive.ubuntu.com >/dev/null || parada "sin DNS dentro del chroot."

# -----------------------------------------------------------------------------
paso "6. Configuración"
rm -f "$MNT/etc/apt/sources.list"
cat > "$MNT/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: $MIRROR
Suites: $SUITE $SUITE-updates $SUITE-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu
Suites: $SUITE-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

cat > "$MNT/etc/fstab" <<EOF
# /etc/fstab — Project Genesis, SSD externo ROG ESD-S1CL
UUID=$UUID4  /          ext4  defaults,errors=remount-ro  0 1
UUID=$UUID3  /boot/efi  vfat  umask=0077                  0 1
EOF

echo "$HOSTNAME_NUEVO" > "$MNT/etc/hostname"
cat > "$MNT/etc/hosts" <<EOF
127.0.0.1 localhost
127.0.1.1 $HOSTNAME_NUEVO
::1 localhost ip6-localhost ip6-loopback
EOF

# Módulos para arrancar con la raíz en USB. Ubuntu 26.04 genera el initramfs con
# dracut; se deja también la lista de initramfs-tools por si se usa ese.
mkdir -p "$MNT/etc/dracut.conf.d" "$MNT/etc/initramfs-tools"
echo 'add_drivers+=" xhci_pci xhci_hcd usb_storage uas sd_mod ext4 "' > "$MNT/etc/dracut.conf.d/50-genesis-usb.conf"
cat >> "$MNT/etc/initramfs-tools/modules" <<EOF
xhci_pci
xhci_hcd
usb_storage
uas
sd_mod
ext4
EOF

# GRUB: sin tocar la NVRAM, copia en la ruta extraíble y sin os-prober.
mkdir -p "$MNT/etc/default/grub.d"
cat > "$MNT/etc/default/grub.d/50-genesis.cfg" <<'EOF'
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=3
GRUB_CMDLINE_LINUX_DEFAULT=""
GRUB_CMDLINE_LINUX="console=ttyS0,115200n8 console=tty0"
GRUB_DISABLE_OS_PROBER=true
EOF

cat > "$MNT/tmp/debconf.txt" <<'EOF'
grub-efi-amd64 grub2/force_efi_extra_removable boolean true
grub-efi-amd64 grub2/update_nvram boolean false
grub-efi-amd64-signed grub2/force_efi_extra_removable boolean true
grub-efi-amd64-signed grub2/update_nvram boolean false
keyboard-configuration keyboard-configuration/layoutcode string es
keyboard-configuration keyboard-configuration/modelcode string pc105
keyboard-configuration keyboard-configuration/variantcode string
keyboard-configuration keyboard-configuration/xkb-keymap select es
tzdata tzdata/Areas select Europe
tzdata tzdata/Zones/Europe select Madrid
locales locales/default_environment_locale select es_ES.UTF-8
locales locales/locales_to_be_generated multiselect es_ES.UTF-8 UTF-8, en_US.UTF-8 UTF-8
EOF

cat > "$MNT/tmp/dentro.sh" <<EOF
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
apt-get install -y -qq debconf-utils >/dev/null
debconf-set-selections /tmp/debconf.txt
ln -sf /usr/share/zoneinfo/Europe/Madrid /etc/localtime
echo Europe/Madrid > /etc/timezone
apt-get update -qq
apt-get install -y -qq locales >/dev/null
sed -i 's/^# *\(es_ES.UTF-8 UTF-8\)/\1/; s/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
update-locale LANG=es_ES.UTF-8
apt-get install -y -qq --no-install-recommends ubuntu-minimal >/dev/null
apt-get install -y -qq ubuntu-server-minimal linux-generic shim-signed grub-efi-amd64-signed \
    efibootmgr console-setup keyboard-configuration amd64-microcode wpasupplicant iw \
    pciutils usbutils exfatprogs >/dev/null
if [ -d /etc/cloud ]; then touch /etc/cloud/cloud-init.disabled; fi
cat > /etc/default/keyboard <<'KB'
XKBMODEL="pc105"
XKBLAYOUT="es"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
KB
setupcon --save-only 2>/dev/null || true

# Usuario sin contraseña y con la contraseña caducada: en el primer inicio de
# sesión, en la consola física, el propietario escribe la suya.
id $USUARIO >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo,adm $USUARIO
passwd -d $USUARIO >/dev/null
chage -d 0 $USUARIO
grep -q nullok /etc/pam.d/common-auth || echo "AVISO: common-auth sin nullok"

update-initramfs -u -k all
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=ubuntu --uefi-secure-boot --no-nvram
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=ubuntu --uefi-secure-boot --no-nvram --removable
update-grub
apt-get clean
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id
EOF

paso "7. Paquetes de Ubuntu Server mínimo, kernel, shim y GRUB (tarda)"
chroot "$MNT" bash /tmp/dentro.sh
rm -f "$MNT/tmp/dentro.sh" "$MNT/tmp/debconf.txt"

# -----------------------------------------------------------------------------
paso "8. Comprobaciones del sistema instalado"
KVER=$(ls "$MNT/boot" | sed -n 's/^vmlinuz-//p' | sort -V | tail -1)
echo "Kernel: $KVER"
INITRD="$MNT/boot/initrd.img-$KVER"
[ -f "$INITRD" ] || parada "falta el initramfs."
for m in uas usb-storage xhci-pci ext4; do
    # Dentro del sistema instalado: lsinitrd (dracut) o lsinitramfs (initramfs-tools).
    if chroot "$MNT" sh -c "lsinitrd /boot/initrd.img-$KVER 2>/dev/null || lsinitramfs /boot/initrd.img-$KVER" | grep -Eq "/${m//[-_]/[-_]}\.ko"; then echo "initramfs contiene $m"; else echo "AVISO: el initramfs no contiene $m (puede estar integrado en el kernel)"; fi
done
find "$MNT/boot/efi" -type f | sed "s#^$MNT##" | sort
for f in "$MNT/boot/efi/EFI/BOOT/BOOTX64.EFI" "$MNT/boot/efi/EFI/BOOT/grubx64.efi" "$MNT/boot/efi/EFI/ubuntu/shimx64.efi" "$MNT/boot/efi/EFI/ubuntu/grubx64.efi"; do
    [ -f "$f" ] || parada "falta $f"
done
cmp -s "$MNT/boot/efi/EFI/BOOT/BOOTX64.EFI" "$MNT/boot/efi/EFI/ubuntu/shimx64.efi" &&
    echo "EFI/BOOT/BOOTX64.EFI es el shim firmado." || parada "BOOTX64.EFI no es el shim."
for d in BOOT ubuntu; do
    if [ ! -f "$MNT/boot/efi/EFI/$d/grub.cfg" ]; then
        printf "search.fs_uuid %s root\nset prefix=(\$root)'/boot/grub'\nconfigfile \$prefix/grub.cfg\n" "$UUID4" > "$MNT/boot/efi/EFI/$d/grub.cfg"
        echo "Creado EFI/$d/grub.cfg"
    fi
    sed 's/^/  /' "$MNT/boot/efi/EFI/$d/grub.cfg"
done
echo "Entradas de menú en grub.cfg: $(grep -c '^menuentry\|^submenu' "$MNT/boot/grub/grub.cfg" || true)"
cat "$MNT/etc/fstab"
echo "Usuario: $USUARIO (sin contraseña; se pide una nueva en el primer inicio de sesión)."
# debootstrap copia el resolv.conf de WSL; en el equipo real lo gestiona systemd-resolved.
if [ -e "$MNT/lib/systemd/systemd-resolved" ] || [ -e "$MNT/usr/lib/systemd/systemd-resolved" ]; then
    ln -sf ../run/systemd/resolve/stub-resolv.conf "$MNT/etc/resolv.conf"
    echo "resolv.conf apunta a systemd-resolved."
fi

limpiar
trap - EXIT

# -----------------------------------------------------------------------------
paso "9. Prueba de arranque en QEMU (Secure Boot, disco como USB, sin escribir)"
CODE=$(ls /usr/share/OVMF/OVMF_CODE_4M.secboot.fd 2>/dev/null || ls /usr/share/OVMF/OVMF_CODE*.secboot.fd | head -1)
VARS=$(ls /usr/share/OVMF/OVMF_VARS_4M.ms.fd 2>/dev/null || ls /usr/share/OVMF/OVMF_VARS*.ms.fd | head -1)
TMPV=$(mktemp -d)
cp "$VARS" "$TMPV/vars.fd"
SERIE="$TMPV/serie.log"
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 4096 \
    -machine q35,smm=on -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,unit=0,file="$CODE",readonly=on \
    -drive if=pflash,format=raw,unit=1,file="$TMPV/vars.fd" \
    -drive file="$DEV",format=raw,if=none,id=usbdisk,snapshot=on \
    -device qemu-xhci,id=xhci -device usb-storage,bus=xhci.0,drive=usbdisk,removable=on \
    -nic none -display none -serial file:"$SERIE" -no-reboot &
QPID=$!
OK=0
for _ in $(seq 1 120); do
    sleep 5
    if grep -aq 'login:' "$SERIE" 2>/dev/null; then OK=1; break; fi
    kill -0 "$QPID" 2>/dev/null || break
done
kill "$QPID" 2>/dev/null || true
wait "$QPID" 2>/dev/null || true
echo "--- Extracto de la consola serie de la VM ---"
grep -aiE 'secure ?boot|Linux version|EXT4-fs \(sd|uas|usb-storage|Reached target|login:|Kernel panic|ALERT|Gave up waiting' "$SERIE" | tr -d '\r' | head -40
cp "$SERIE" "${LOG%.log}-serie-vm.log"
rm -rf "$TMPV"
if [ "$OK" = 1 ]; then
    echo "PRUEBA EN VM: llega al inicio de sesión."
else
    echo "PRUEBA EN VM: NO llega al inicio de sesión. Ver ${LOG%.log}-serie-vm.log"
    exit 4
fi
grep -aqi 'secureboot: Secure boot enabled' "${LOG%.log}-serie-vm.log" && echo "Secure Boot activo en la VM." || echo "AVISO: no aparece «Secure boot enabled» en la consola."
echo
echo "TERMINADO: Ubuntu instalado en $P3 y $P4 y probado en VM."
