#!/usr/bin/env bash
# =============================================================================
# plantilla.sh — Prepara la plantilla del dominio «navegador» (Project Genesis).
#
# Parte de la imagen oficial de Debian 13 para la nube (genericcloud, hash
# SHA512 comprobado), la copia, la agranda a 8 GiB y la arranca una vez sin
# pantalla con cloud-init (user-data.yaml): instala Google Chrome (repositorio
# oficial de Google, clave con la huella comprobada), waypipe y el agente de
# QEMU y se apaga. El resultado queda de solo lectura en
#   /var/lib/genesis/navegador/plantilla.qcow2
# y cada sesión arranca sobre un disco temporal encima de ella.
#
# Uso (usuario del escritorio, con acceso a /dev/kvm):
#   plantilla.sh [--dry-run] [--rehacer]
# =============================================================================
set -Eeuo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
D=${GENESIS_NAVEGADOR_DIR:-/var/lib/genesis/navegador}
BASE_URL=https://cloud.debian.org/images/cloud/trixie/latest
BASE=debian-13-genericcloud-amd64.qcow2
# Clave de firma de los paquetes de Linux de Google. Huella publicada en
# https://www.google.com/linuxrepositories/ (comprobada el 2026-12-05).
CLAVE_URL=https://dl.google.com/linux/linux_signing_key.pub
CLAVE_HUELLA=EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796
SECO=""; REHACER=""
for a in "$@"; do
    case $a in
        --dry-run) SECO=1 ;;
        --rehacer) REHACER=1 ;;
        *) echo "uso: plantilla.sh [--dry-run] [--rehacer]" >&2; exit 2 ;;
    esac
done
haz() { echo "+ $*"; [ -n "$SECO" ] || "$@"; }
paso() { printf '\n==== %s  [%s]\n' "$*" "$(date +%H:%M:%S)"; }

paso "1. Imagen base de Debian 13 (hash comprobado)"
[ -n "$SECO" ] || [ -w "$D" ] || { echo "no puedo escribir en $D (sudo install -d -o $(id -u) -g $(id -g) $D)" >&2; exit 2; }
if [ ! -s "$D/base/$BASE" ]; then
    haz mkdir -p "$D/base"
    haz curl -fsSL -o "$D/base/SHA512SUMS" "$BASE_URL/SHA512SUMS"
    haz curl -fsSL -o "$D/base/$BASE" "$BASE_URL/$BASE"
fi
if [ -z "$SECO" ]; then
    ( cd "$D/base" && grep " $BASE\$" SHA512SUMS | sha512sum -c --quiet - ) || { echo "el hash de $BASE no cuadra" >&2; exit 3; }
    echo "$BASE: hash SHA512 correcto."
fi

paso "1b. Clave de Google Chrome (huella comprobada)"
if [ -z "$SECO" ]; then
    curl -fsSL -o "$D/base/google.asc" "$CLAVE_URL"
    H=$(gpg --show-keys --with-colons "$D/base/google.asc" 2>/dev/null | awk -F: '$1=="fpr" {print $10; exit}')
    [ "$H" = "$CLAVE_HUELLA" ] || { echo "la huella de la clave de Google no cuadra: $H" >&2; exit 3; }
    echo "clave de Google: huella $H correcta."
else
    echo "+ curl $CLAVE_URL y comprobar la huella $CLAVE_HUELLA"
fi

paso "2. Disco de la plantilla"
P="$D/plantilla.qcow2"
if [ -e "$P" ] && [ -z "$REHACER" ]; then
    echo "ya existe $P (use --rehacer para empezar de cero)."; exit 0
fi
T="$D/plantilla-nueva.qcow2"
haz rm -f "$T"
haz cp "$D/base/$BASE" "$T"
haz qemu-img resize -q "$T" 8G
if [ -n "$SECO" ]; then S=/tmp/genesis-semilla-ejemplo; else S=$(mktemp -d); fi
if [ -z "$SECO" ]; then
    sed "s|@CLAVE_GOOGLE_B64@|$(base64 -w0 "$D/base/google.asc")|" "$AQUI/user-data.yaml" > "$S/user-data.yaml"
else
    cp "$AQUI/user-data.yaml" "$S/user-data.yaml" 2>/dev/null || mkdir -p "$S"
fi
haz cloud-localds "$S/semilla.iso" "$S/user-data.yaml"

paso "3. Primer arranque con cloud-init (sin pantalla; hasta 20 minutos)"
haz timeout 1200 qemu-system-x86_64 -name genesis-navegador-plantilla \
    -machine q35,accel=kvm -cpu host -m 2048 -smp 2 \
    -drive "file=$T,if=virtio,format=qcow2,discard=unmap" \
    -drive "file=$S/semilla.iso,if=virtio,format=raw,readonly=on" \
    -nic user,model=virtio-net-pci \
    -display none -serial "file:$D/plantilla-serie.log" -no-reboot
[ -n "$SECO" ] || rm -rf "$S"

paso "4. Comprobación y cierre"
if [ -z "$SECO" ]; then
    grep -q 'genesis-navegador.service' "$D/plantilla-serie.log" 2>/dev/null ||
        grep -qi 'cloud-init.*finished' "$D/plantilla-serie.log" ||
        { echo "cloud-init no parece haber terminado; ver $D/plantilla-serie.log" >&2; exit 4; }
fi
# A un fichero aparte y luego mv: la plantilla anterior es de solo lectura y
# las sesiones abiertas la siguen usando hasta que terminan.
haz qemu-img convert -q -O qcow2 -c "$T" "$P.nueva"
haz rm -f "$T"
haz chmod 444 "$P.nueva"
haz mv -f "$P.nueva" "$P"
[ -n "$SECO" ] || qemu-img info "$P" | grep -E 'virtual size|disk size'
echo "TERMINADO: plantilla en $P."
