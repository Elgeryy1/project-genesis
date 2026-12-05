#!/usr/bin/env bash
# =============================================================================
# genesis-inventory.sh — Inventario de SOLO LECTURA del ASUS ROG Zephyrus G14
# GA403WP bajo Ubuntu 26.04 arrancado desde un SSD externo (Project Genesis).
#
# SOLO LEE. No escribe nada en sysfs, procfs, debugfs ni efivars, no carga ni
# descarga módulos, no cambia ningún ajuste, no inicia servicios y no escribe
# fuera de la carpeta de salida. Cada sección es independiente: si falla o le
# faltan permisos, se registra como «no disponible» y se sigue con la siguiente.
#
# Alimenta los experimentos HW-1 y GPU-0 (P1, grupos IOMMU) de docs/TEST_PLAN.md
# y las lecturas de research/findings/ghelper-asus-linux.md §5 y §8.
#
# Privacidad: no recoge números de serie, UUID de disco ni de sistema,
# direcciones MAC, nombre del equipo ni nombres de usuario. Los identificadores
# de disco de la línea de comandos del kernel se sustituyen por un hash corto.
#
# Para no alterar lo que mide, lee power_state y runtime_status de la GPU antes
# de cualquier acceso al espacio de configuración PCI. Solo lee valores de hwmon
# de una lista blanca (asus, asus_custom_fan_curve, k10temp, acpitz, amdgpu):
# leer sensores de otros dispositivos (dGPU, NVMe) podría despertarlos. Tampoco
# lee el estado de los conectores DRM, porque esa lectura fuerza un sondeo.
#
# Uso:
#   bash genesis-inventory.sh [-o CARPETA] [-p PERFIL] [CARPETA]
#   sudo bash genesis-inventory.sh        # con root se leen algunos ficheros más
#
# Salida: CARPETA/inventory.json e CARPETA/inventory.md
#         (por defecto ./genesis-inventory-<fecha>).
#
# Variables de entorno (para pruebas sobre un árbol falso):
#   GENESIS_SYSFS_ROOT  raíz de sysfs   (por defecto /sys)
#   GENESIS_PROC_ROOT   raíz de procfs  (por defecto /proc)
#   GENESIS_ETC_ROOT    raíz de /etc    (por defecto /etc; solo os-release)
#   GENESIS_BOOT_ROOT   raíz de /boot   (por defecto /boot; solo config-<kernel>)
# Si se cambia la raíz de sysfs o de procfs, el script entra en «modo prueba» y
# no ejecuta órdenes externas que lean el sistema real (lspci, mokutil).
# =============================================================================

set -u
shopt -s nullglob
export LC_ALL=C

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ] ||
   { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 3 ]; }; then
    echo "genesis-inventory.sh necesita bash 4.3 o posterior." >&2
    exit 2
fi

VERSION="0.1.0"
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

SYS="${GENESIS_SYSFS_ROOT:-/sys}"
PROC="${GENESIS_PROC_ROOT:-/proc}"
ETC="${GENESIS_ETC_ROOT:-/etc}"
BOOT="${GENESIS_BOOT_ROOT:-/boot}"
[ "$SYS" = "/" ] || SYS="${SYS%/}"
[ "$PROC" = "/" ] || PROC="${PROC%/}"

TEST_MODE=0
if [ "$SYS" != "/sys" ] || [ "$PROC" != "/proc" ]; then TEST_MODE=1; fi

PROFILE="$SCRIPT_DIR/../../../configs/hardware/ga403wp.json"
OUT=""

uso() {
    cat <<'EOF'
Uso: genesis-inventory.sh [-o CARPETA] [-p PERFIL] [CARPETA]

Inventario de solo lectura del G14 GA403WP en Linux. No cambia nada.

  -o, --out CARPETA   Carpeta de salida (por defecto ./genesis-inventory-<fecha>).
  -p, --perfil RUTA   Perfil de hardware con las claves sysfs que hay que
                      comprobar (por defecto configs/hardware/ga403wp.json).
  -h, --help          Muestra esta ayuda.

Escribe inventory.json e inventory.md en la carpeta de salida.
EOF
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) uso; exit 0 ;;
        -o|--out)
            [ $# -ge 2 ] || { echo "Falta el valor de $1." >&2; exit 2; }
            OUT=$2; shift 2 ;;
        -p|--perfil|--profile)
            [ $# -ge 2 ] || { echo "Falta el valor de $1." >&2; exit 2; }
            PROFILE=$2; shift 2 ;;
        -*) echo "Opción desconocida: $1" >&2; uso >&2; exit 2 ;;
        *) OUT=$1; shift ;;
    esac
done
[ -n "$OUT" ] || OUT="./genesis-inventory-$(date +%Y-%m-%d-%H%M%S)"

# Protección: la salida nunca puede caer dentro de sysfs, procfs o /dev.
case $OUT in
    /sys|/sys/*|/proc|/proc/*|/dev|/dev/*|"$SYS"|"$SYS"/*|"$PROC"|"$PROC"/*)
        echo "La carpeta de salida no puede estar dentro de sysfs, procfs ni /dev: $OUT" >&2
        exit 2 ;;
esac

umask 077
if ! mkdir -p "$OUT"; then
    echo "No se puede crear la carpeta de salida: $OUT" >&2
    exit 1
fi
WORK=$(mktemp -d 2>/dev/null) || { echo "No se puede crear una carpeta temporal." >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT

TMO=""
if command -v timeout >/dev/null 2>&1; then TMO="timeout 3"; fi

# ---------------------------------------------------------------------------
# Utilidades de lectura y de JSON
# ---------------------------------------------------------------------------
RV=""
REPLY=""

# rd RUTA -> RV. Devuelve 0 si se leyó, 1 si no existe, 2 si no se pudo leer,
# 3 si es una carpeta. Quita los saltos de línea finales y los caracteres de
# control salvo \t, \n y \r. Lee con el «read» interno de bash (sin procesos
# nuevos); solo si el resultado está vacío confirma con una lectura externa,
# con límite de tiempo, si el fichero está vacío o si la lectura falla (EIO).
rd() {
    RV=""
    [ -e "$1" ] || return 1
    [ -d "$1" ] && return 3
    [ -r "$1" ] || return 2
    IFS= read -r -d '' RV 2>/dev/null < "$1"
    if [ -n "$RV" ]; then
        RV=${RV//[$'\001'-$'\010'$'\013'$'\014'$'\016'-$'\037']/}
        while [ "${RV%$'\n'}" != "$RV" ]; do RV=${RV%$'\n'}; done
        return 0
    fi
    RV=""
    if $TMO cat -- "$1" > /dev/null 2>&1; then return 0; fi
    return 2
}

jstr() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    REPLY="\"$s\""
}

# Número entero JSON válido o cadena.
jauto() {
    if [[ $1 =~ ^-?(0|[1-9][0-9]{0,15})$ ]]; then REPLY=$1; else jstr "$1"; fi
}

# Valor JSON de un fichero: número, cadena, null (no existe) o {"error": ...}.
jf() {
    rd "$1"
    case $? in
        0) jauto "$RV" ;;
        1) REPLY=null ;;
        3) REPLY='{"error":"es una carpeta"}' ;;
        *) REPLY='{"error":"no legible"}' ;;
    esac
}

kv()  { local -n __kv_ref=$1; jstr "$2"; __kv_ref+=",$REPLY:$3"; }
ai()  { local -n __ai_ref=$1; __ai_ref+=",$2"; }
obj() { REPLY="{${1#,}}"; }
arr() { REPLY="[${1#,}]"; }
kvs() { local __s; jstr "$3"; __s=$REPLY; kv "$1" "$2" "$__s"; }
kva() { local __s; if [ -z "$3" ]; then __s=null; else jauto "$3"; __s=$REPLY; fi; kv "$1" "$2" "$__s"; }
kvf() { local __s; jf "$3"; __s=$REPLY; kv "$1" "$2" "$__s"; }
kvb() { if [ "$3" = 1 ]; then kv "$1" "$2" true; else kv "$1" "$2" false; fi; }

# Lista de cadenas JSON a partir de argumentos.
jlist() {
    local __l="" __x
    for __x in "$@"; do jstr "$__x"; __l+=",$REPLY"; done
    arr "$__l"
}

hash8() {
    local h=""
    if command -v sha256sum >/dev/null 2>&1; then
        h=$(printf '%s' "$1" | sha256sum 2>/dev/null | cut -c1-8)
    fi
    if [ -z "$h" ]; then h=$(printf '%s' "$1" | cksum 2>/dev/null | cut -d' ' -f1); fi
    REPLY=$h
}

# Ficheros que nunca se leen: identificadores personales, ficheros de solo
# escritura con efectos y el espacio de configuración PCI.
skip_name() {
    case $1 in
        uevent|modalias|driver_override|new_id|remove_id|bind|unbind|remove|rescan|reset|reset_*) return 0 ;;
        config|rom|resource|resource[0-9]*|vpd|label) return 0 ;;
        *serial*|*uuid*|*_mac|mac_address|address|uniq|asset_tag|*asset_tag) return 0 ;;
    esac
    return 1
}

# Objeto {fichero: valor} con los ficheros regulares de una carpeta.
dir_map() {
    local d=$1 f n m="" v
    for f in "$d"/*; do
        [ -f "$f" ] || continue
        n=${f##*/}
        skip_name "$n" && continue
        jf "$f"; v=$REPLY
        kv m "$n" "$v"
    done
    obj "$m"
}

# Nombres de los ficheros regulares de una carpeta (sin leerlos).
dir_files() {
    local d=$1 f
    DIR_FILES=()
    for f in "$d"/*; do
        [ -f "$f" ] || continue
        [ "${f##*/}" = uevent ] && continue
        DIR_FILES+=("${f##*/}")
    done
}

# Texto seguro para una celda de tabla Markdown.
mdc() {
    local s=$1
    s=${s//|/\\|}
    s=${s//$'\n'/ }
    [ -n "$s" ] || s="—"
    REPLY=$s
}

# Valor de un fichero para Markdown.
mdv() {
    rd "$1"
    case $? in
        0) mdc "$RV" ;;
        1) REPLY="(no existe)" ;;
        *) REPLY="(no legible)" ;;
    esac
}

# Como mdv, pero «—» si el fichero no existe (campos opcionales).
mdo() {
    if [ -e "$1" ]; then mdv "$1"; else REPLY="—"; fi
}

# ---------------------------------------------------------------------------
# Marco de secciones
# ---------------------------------------------------------------------------
SECTION_IDS=()
SECTION_TITLES=()
SEC_JSON=""; SEC_MD=""; SEC_NOTES=""

emit() { printf '%s' "$1" > "$SEC_JSON"; }
md()   { printf '%s\n' "$*" >> "$SEC_MD"; }
note() { printf '%s\n' "$*" >> "$SEC_NOTES"; }

run_section() {
    local id=$1 title=$2 fn=$3 rc reason
    SEC_JSON="$WORK/$id.json"; SEC_MD="$WORK/$id.md"; SEC_NOTES="$WORK/$id.notes"
    : > "$SEC_JSON"; : > "$SEC_MD"; : > "$SEC_NOTES"
    # Subshell: un error (también de set -u) solo aborta esta sección.
    ( "$fn" ) 2> "$WORK/$id.err"
    rc=$?
    if [ "$rc" -ne 0 ] || [ ! -s "$SEC_JSON" ]; then
        reason=$(head -c 400 "$WORK/$id.err" 2>/dev/null | tr '\n' ' ')
        [ -n "$reason" ] || reason="la sección terminó con código $rc y sin datos"
        jstr "$reason"
        printf '{"unavailable":true,"reason":%s}' "$REPLY" > "$SEC_JSON"
        printf -- '- **No disponible:** %s\n' "$reason" > "$SEC_MD"
        printf 'no disponible (%s)\n' "$reason" >> "$SEC_NOTES"
    fi
    SECTION_IDS+=("$id")
    SECTION_TITLES+=("$title")
}

# ---------------------------------------------------------------------------
# Datos compartidos
# ---------------------------------------------------------------------------
# /proc/cmdline separa por espacios; por si acaso, los NUL también separan.
CMDLINE_RAW=""
if [ -r "$PROC/cmdline" ]; then
    CMDLINE_RAW=$(tr '\000\n' '  ' 2>/dev/null < "$PROC/cmdline")
fi

# Oculta identificadores de disco de un token de la línea de comandos.
mask_token() {
    local t=$1 k v
    case $t in
        *=*) k=${t%%=*}; v=${t#*=} ;;
        *) REPLY=$t; return ;;
    esac
    case $v in
        UUID=*|PARTUUID=*|LABEL=*|PARTLABEL=*|ZFS=*)
            hash8 "${v#*=}"; REPLY="$k=${v%%=*}=<oculto:$REPLY>" ;;
        /dev/disk/by-*/*)
            hash8 "${v##*/}"; REPLY="$k=${v%/*}/<oculto:$REPLY>" ;;
        *)
            if [[ $v =~ [0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4} ]]; then
                hash8 "$v"; REPLY="$k=<oculto:$REPLY>"
            else
                REPLY=$t
            fi ;;
    esac
}

CMDLINE_TOKENS=()
for __t in $CMDLINE_RAW; do
    mask_token "$__t"
    CMDLINE_TOKENS+=("$REPLY")
done
unset __t
CMDLINE_MASKED="${CMDLINE_TOKENS[*]:-}"

# Tokens de la línea de comandos que empiezan por alguno de los prefijos.
cmdline_matching() {
    local t p
    MATCHED=()
    for t in "${CMDLINE_TOKENS[@]}"; do
        for p in "$@"; do
            case $t in "$p"*) MATCHED+=("$t"); break ;; esac
        done
    done
}

pci_driver() {
    local d=$1 ue line
    RV=""
    if [ -L "$d/driver" ]; then
        RV=$(basename "$(readlink "$d/driver")")
        return 0
    fi
    if rd "$d/uevent"; then
        ue=$RV
        while IFS= read -r line; do
            case $line in DRIVER=?*) RV=${line#DRIVER=}; return 0 ;; esac
        done <<< "$ue"
    fi
    RV="(ninguno)"
}

class_name() {
    case $1 in
        0x0300*) REPLY="VGA" ;;
        0x0302*) REPLY="3D (GPU sin salida VGA)" ;;
        0x0380*) REPLY="Pantalla" ;;
        0x0403*) REPLY="Audio HDA" ;;
        0x040[0-9]*|0x0480*) REPLY="Multimedia" ;;
        0x0600*) REPLY="Puente de host" ;;
        0x0601*) REPLY="Puente ISA" ;;
        0x0604*) REPLY="Puente PCI" ;;
        0x06*) REPLY="Puente" ;;
        0x0108*) REPLY="NVMe" ;;
        0x01*) REPLY="Almacenamiento" ;;
        0x0c03*) REPLY="USB" ;;
        0x0c05*) REPLY="SMBus" ;;
        0x0280*) REPLY="Red inalámbrica" ;;
        0x02*) REPLY="Red" ;;
        0x1080*) REPLY="Cifrado (PSP)" ;;
        0x1180*) REPLY="Procesamiento de señal" ;;
        0x08*) REPLY="Periférico del sistema" ;;
        0x12*) REPLY="Acelerador (NPU)" ;;
        *) REPLY="otra" ;;
    esac
}

iommu_group_of() {
    local d=$1 bdf=$2 g
    RV=""
    if [ -L "$d/iommu_group" ]; then
        RV=$(basename "$(readlink "$d/iommu_group")")
        return 0
    fi
    for g in "$SYS"/kernel/iommu_groups/*; do
        if [ -e "$g/devices/$bdf" ]; then RV=${g##*/}; return 0; fi
    done
    return 1
}

# pci_obj CARPETA [1] -> objeto JSON del dispositivo PCI (1 = con estado de energía).
pci_obj() {
    local d=$1 full=${2:-0} o="" bdf=${1##*/}
    kvs o bdf "$bdf"
    kvf o class "$d/class"
    if rd "$d/class"; then class_name "$RV"; kvs o classDescription "$REPLY"; fi
    kvf o vendor "$d/vendor"
    kvf o device "$d/device"
    pci_driver "$d"; kvs o driver "$RV"
    if [ "$full" = 1 ]; then
        kvf o subsystemVendor "$d/subsystem_vendor"
        kvf o subsystemDevice "$d/subsystem_device"
        kvf o powerState "$d/power_state"
        kvf o runtimeStatus "$d/power/runtime_status"
        kvf o runtimeControl "$d/power/control"
        kvf o d3coldAllowed "$d/d3cold_allowed"
        kvf o resetMethod "$d/reset_method"
        kvf o bootVga "$d/boot_vga"
        iommu_group_of "$d" "$bdf"; kva o iommuGroup "$RV"
    fi
    obj "$o"
}

# Primera GPU NVIDIA visible en el bus (BDF en RV).
find_rtx() {
    local d
    RV=""
    for d in "$SYS"/bus/pci/devices/*; do
        rd "$d/vendor" || continue
        [ "$RV" = "0x10de" ] || { RV=""; continue; }
        rd "$d/class" || { RV=""; continue; }
        case $RV in
            0x0300*|0x0302*) RV=${d##*/}; return 0 ;;
        esac
        RV=""
    done
    return 1
}

find_hwmon_by_name() {
    local h
    RV=""
    for h in "$SYS"/class/hwmon/*; do
        rd "$h/name" || continue
        if [ "$RV" = "$1" ]; then RV=$h; return 0; fi
    done
    RV=""
    return 1
}

legible() {
    case "$1:$2" in
        throttle_thermal_policy:0) REPLY="por defecto (equivale a Balanced)" ;;
        throttle_thermal_policy:1) REPLY="overboost (equivale a Turbo)" ;;
        throttle_thermal_policy:2) REPLY="silencioso (equivale a Silent)" ;;
        gpu_mux_mode:0) REPLY="dGPU conectada al panel (Ultimate)" ;;
        gpu_mux_mode:1) REPLY="híbrido: iGPU al panel (Optimus)" ;;
        dgpu_disable:0) REPLY="dGPU activada" ;;
        dgpu_disable:1) REPLY="dGPU desactivada (Eco)" ;;
        egpu_enable:0) REPLY="eGPU desactivada" ;;
        egpu_enable:1) REPLY="eGPU activada" ;;
        egpu_connected:0) REPLY="sin eGPU conectada" ;;
        egpu_connected:1) REPLY="eGPU conectada" ;;
        panel_od:0|panel_overdrive:0) REPLY="overdrive del panel desactivado" ;;
        panel_od:1|panel_overdrive:1) REPLY="overdrive del panel activado" ;;
        boot_sound:0) REPLY="sonido de arranque desactivado" ;;
        boot_sound:1) REPLY="sonido de arranque activado" ;;
        mcu_powersave:0) REPLY="ahorro del MCU desactivado" ;;
        mcu_powersave:1) REPLY="ahorro del MCU activado" ;;
        pending_reboot:0) REPLY="no hay reinicio pendiente" ;;
        pending_reboot:1) REPLY="hay un reinicio pendiente" ;;
        *) REPLY="" ;;
    esac
}

# ---------------------------------------------------------------------------
# Secciones
# ---------------------------------------------------------------------------

sec_system() {
    local o="" dmi="" k os="" line key val mem="" cpu="" ncpu=0 svm=0 elevated=0
    for k in sys_vendor product_name product_family product_version product_sku \
             board_vendor board_name board_version bios_vendor bios_version \
             bios_date bios_release ec_firmware_release chassis_type; do
        kvf dmi "$k" "$SYS/class/dmi/id/$k"
    done
    obj "$dmi"; kv o dmi "$REPLY"

    if rd "$ETC/os-release"; then
        while IFS= read -r line; do
            key=${line%%=*}; val=${line#*=}; val=${val#\"}; val=${val%\"}
            case $key in NAME|VERSION|VERSION_ID|VERSION_CODENAME|PRETTY_NAME) kvs os "$key" "$val" ;; esac
        done <<< "$RV"
    fi
    obj "$os"; kv o osRelease "$REPLY"

    if rd "$PROC/meminfo"; then
        mem=$(printf '%s\n' "$RV" | awk '/^MemTotal:/ {print $2; exit}')
    fi
    kva o memTotalKiB "$mem"

    if rd "$PROC/cpuinfo"; then
        cpu=$(printf '%s\n' "$RV" | awk -F': *' '/^model name/ {print $2; exit}')
        ncpu=$(printf '%s\n' "$RV" | grep -c '^processor')
        if printf '%s\n' "$RV" | grep -q '^flags.*[[:space:]]svm\([[:space:]]\|$\)'; then svm=1; fi
    fi
    kvs o cpuModel "$cpu"
    kva o logicalCpus "$ncpu"
    kvb o svmFlag "$svm"
    if [ -e "$SYS/class/misc/kvm" ]; then kv o kvmDevice true; else kv o kvmDevice false; fi
    [ "$(id -u 2>/dev/null)" = "0" ] && elevated=1
    kvb o elevated "$elevated"
    obj "$o"; emit "$REPLY"

    mdv "$SYS/class/dmi/id/product_name"; md "- **Producto:** $REPLY"
    mdv "$SYS/class/dmi/id/board_name"; md "- **Placa (board_name):** $REPLY"
    mdv "$SYS/class/dmi/id/bios_version"; local bv=$REPLY
    mdv "$SYS/class/dmi/id/bios_date"; md "- **BIOS:** $bv ($REPLY)"
    mdc "$cpu"; md "- **CPU:** $REPLY, $ncpu procesadores lógicos, svm: $([ "$svm" = 1 ] && echo sí || echo no)"
    md "- **Memoria total:** ${mem:-?} KiB"
    md "- **/dev/kvm (clase misc/kvm):** $([ -e "$SYS/class/misc/kvm" ] && echo presente || echo ausente)"
    md "- **Ejecutado como root:** $([ "$elevated" = 1 ] && echo sí || echo no)"
    md "- Números de serie, UUID y etiquetas de inventario del DMI: no se leen."
}

sec_kernel() {
    local o="" cfg="" src="" rel="" lines line name val
    kvf o osrelease "$PROC/sys/kernel/osrelease"
    kvf o version "$PROC/sys/kernel/version"
    kvf o arch "$PROC/sys/kernel/arch"
    kvf o tainted "$PROC/sys/kernel/tainted"
    rd "$PROC/sys/kernel/osrelease" && rel=$RV
    lines=""
    if [ -r "$PROC/config.gz" ] && command -v zcat >/dev/null 2>&1; then
        lines=$(zcat "$PROC/config.gz" 2>/dev/null); src="/proc/config.gz"
    elif [ -n "$rel" ] && [ -r "$BOOT/config-$rel" ]; then
        lines=$(cat "$BOOT/config-$rel" 2>/dev/null); src="/boot/config-$rel"
    fi
    if [ -n "$lines" ]; then
        while IFS= read -r line; do
            case $line in
                CONFIG_*=*) name=${line%%=*}; val=${line#*=} ;;
                "# CONFIG_"*" is not set") name=${line#\# }; name=${name%% *}; val="no" ;;
                *) continue ;;
            esac
            case $name in
                CONFIG_ASUS*|CONFIG_HID_ASUS*|CONFIG_VFIO*|CONFIG_AMD_IOMMU*|CONFIG_IOMMU_DEFAULT*|\
                CONFIG_ACPI_PLATFORM_PROFILE|CONFIG_FW_ATTR_CLASS|CONFIG_AMD_PMC|CONFIG_KVM_AMD*|\
                CONFIG_INTEL_RAPL*|CONFIG_POWERCAP|CONFIG_SENSORS_K10TEMP|CONFIG_MODULE_SIG_FORCE|CONFIG_SECURITY_LOCKDOWN_LSM)
                    kvs cfg "$name" "$val" ;;
            esac
        done <<< "$lines"
        kvs o configSource "$src"
    else
        kv o configSource null
        note "No se encontró la configuración del kernel (/proc/config.gz ni /boot/config-<versión>)."
    fi
    obj "$cfg"; kv o config "$REPLY"
    obj "$o"; emit "$REPLY"

    mdv "$PROC/sys/kernel/osrelease"; md "- **Kernel:** $REPLY"
    mdv "$PROC/sys/kernel/version"; md "- **Compilación:** $REPLY"
    if [ -n "$lines" ]; then
        md "- **Configuración relevante** (de \`$src\`):"
        md ""
        md "| Opción | Valor |"
        md "|---|---|"
        while IFS= read -r line; do
            case $line in
                CONFIG_ASUS*|CONFIG_HID_ASUS*|CONFIG_VFIO=*|CONFIG_VFIO_PCI=*|CONFIG_AMD_IOMMU=*|CONFIG_IOMMU_DEFAULT*|CONFIG_ACPI_PLATFORM_PROFILE=*|CONFIG_FW_ATTR_CLASS=*|CONFIG_AMD_PMC=*|CONFIG_KVM_AMD=*)
                    md "| ${line%%=*} | ${line#*=} |" ;;
                "# CONFIG_ASUS"*" is not set"|"# CONFIG_IOMMU_DEFAULT"*" is not set")
                    name=${line#\# }; md "| ${name%% *} | no |" ;;
            esac
        done <<< "$lines"
    else
        md "- Configuración del kernel no encontrada."
    fi
}

sec_cmdline() {
    local o="" t
    kvs o masked "$CMDLINE_MASKED"
    jlist "${CMDLINE_TOKENS[@]}"; kv o tokens "$REPLY"
    cmdline_matching iommu amd_iommu intel_iommu iommu.strict iommu.passthrough pcie_acs_override vfio vfio-pci vfio_pci kvm kvm_amd
    jlist "${MATCHED[@]}"; kv o virtualizationFlags "$REPLY"
    cmdline_matching nvidia nouveau modprobe.blacklist module_blacklist rd.driver.blacklist amdgpu
    jlist "${MATCHED[@]}"; kv o gpuDriverFlags "$REPLY"
    cmdline_matching mem_sleep_default amd_pstate acpi pcie_aspm pcie_port_pm
    jlist "${MATCHED[@]}"; kv o powerFlags "$REPLY"
    obj "$o"; emit "$REPLY"

    md "Los identificadores de disco (UUID, PARTUUID, LABEL, by-id…) se sustituyen por un hash corto."
    md ""
    md '```'
    md "$CMDLINE_MASKED"
    md '```'
}

sec_secureboot() {
    local o="" efi=0 sb="" sm="" mok=""
    local guid="8be4df61-93ca-11d2-aa0d-00e098032b8c"
    [ -d "$SYS/firmware/efi" ] && efi=1
    kvb o uefiBoot "$efi"
    efi_byte() {
        RV=""
        [ -r "$1" ] || return 1
        RV=$(od -An -tu1 -j4 -N1 "$1" 2>/dev/null | tr -d ' \n')
        [ -n "$RV" ]
    }
    if efi_byte "$SYS/firmware/efi/efivars/SecureBoot-$guid"; then sb=$RV; fi
    if efi_byte "$SYS/firmware/efi/efivars/SetupMode-$guid"; then sm=$RV; fi
    case $sb in
        1) kv o secureBoot true ;;
        0) kv o secureBoot false ;;
        *) kv o secureBoot null; note "No se pudo leer la variable EFI SecureBoot." ;;
    esac
    case $sm in
        1) kv o setupMode true ;;
        0) kv o setupMode false ;;
        *) kv o setupMode null ;;
    esac
    kvf o lockdown "$SYS/kernel/security/lockdown"
    kvf o moduleSigEnforce "$SYS/module/module/parameters/sig_enforce"
    if [ "$TEST_MODE" = 0 ] && command -v mokutil >/dev/null 2>&1; then
        mok=$($TMO mokutil --sb-state 2>&1 | tr '\n' ' ')
        kvs o mokutilSbState "$mok"
    else
        kv o mokutilSbState null
    fi
    obj "$o"; emit "$REPLY"

    md "- **Arranque UEFI:** $([ "$efi" = 1 ] && echo sí || echo no)"
    md "- **Secure Boot (variable EFI):** $(case $sb in 1) echo activado;; 0) echo desactivado;; *) echo 'no legible';; esac)"
    md "- **Modo de configuración (SetupMode):** $(case $sm in 1) echo sí;; 0) echo no;; *) echo 'no legible';; esac)"
    mdv "$SYS/kernel/security/lockdown"; md "- **Lockdown:** $REPLY"
    mdv "$SYS/module/module/parameters/sig_enforce"; md "- **Firma de módulos obligatoria:** $REPLY"
    [ -n "$mok" ] && { mdc "$mok"; md "- **mokutil --sb-state:** $REPLY"; }
    return 0
}

sec_iommu() {
    local o="" groups="" gl gid gdir g devs dev bdf t n=0 has_dma=0 has_fq=0 has_id=0 has_other=0 nt=0
    local -A GRP=()
    gl=$(for gdir in "$SYS"/kernel/iommu_groups/*; do printf '%s\n' "${gdir##*/}"; done | sort -n)
    for gid in $gl; do
        gdir="$SYS/kernel/iommu_groups/$gid"
        g=""; devs=""
        kva g id "$gid"
        if rd "$gdir/type"; then
            t=$RV; kvs g type "$t"; nt=$((nt + 1))
            case $t in
                DMA) has_dma=1 ;;
                DMA-FQ) has_fq=1 ;;
                identity) has_id=1 ;;
                *) has_other=1 ;;
            esac
        else
            kv g type null
        fi
        for dev in "$gdir"/devices/*; do
            bdf=${dev##*/}
            GRP[$bdf]=$gid
            if [ -d "$SYS/bus/pci/devices/$bdf" ]; then
                pci_obj "$SYS/bus/pci/devices/$bdf" 0
            else
                jstr "$bdf"; REPLY="{\"bdf\":$REPLY}"
            fi
            ai devs "$REPLY"
        done
        arr "$devs"; kv g devices "$REPLY"
        obj "$g"; ai groups "$REPLY"
        n=$((n + 1))
    done

    local mode strict=null
    if [ "$n" -eq 0 ]; then
        mode="sin grupos: IOMMU desactivado en el firmware o en el kernel"
    elif [ "$nt" -eq 0 ]; then
        mode="desconocido: el kernel no expone el tipo de dominio"
    elif [ "$has_fq" = 1 ]; then
        mode="no estricto (DMA-FQ, invalidación diferida)"; strict=false
    elif [ "$has_id" = 1 ] && [ "$has_dma" = 0 ]; then
        mode="paso directo (identity, iommu=pt)"; strict=false
    elif [ "$has_id" = 1 ]; then
        mode="mixto: hay grupos en identity"; strict=false
    elif [ "$has_dma" = 1 ] && [ "$has_other" = 0 ]; then
        mode="estricto (DMA)"; strict=true
    else
        mode="otro"
    fi
    kvb o enabled "$([ "$n" -gt 0 ] && echo 1 || echo 0)"
    kva o groupCount "$n"
    kvs o mode "$mode"
    kv o strict "$strict"
    cmdline_matching iommu amd_iommu iommu.strict iommu.passthrough pcie_acs_override
    jlist "${MATCHED[@]}"; kv o cmdlineFlags "$REPLY"
    local acs=0 x
    for x in "${MATCHED[@]}"; do case $x in pcie_acs_override*) acs=1 ;; esac; done
    kvb o acsOverride "$acs"
    local units=() u
    for u in "$SYS"/class/iommu/*; do units+=("${u##*/}"); done
    jlist "${units[@]}"; kv o iommuUnits "$REPLY"
    local tb=""
    for u in "$SYS"/bus/thunderbolt/devices/domain*; do
        kvf tb "${u##*/}" "$u/iommu_dma_protection"
    done
    obj "$tb"; kv o thunderboltDmaProtection "$REPLY"
    arr "$groups"; kv o groups "$REPLY"

    # P1 de gpu-virtualization.md §13 / GPU-0 de TEST_PLAN.md.
    local p1="" rtx="" slot rg verdict isolated=null mates=() bridges=() others=() b c
    if find_rtx; then
        rtx=$RV; slot=${rtx%.*}
        kvs p1 gpuBdf "$rtx"
        rg=${GRP[$rtx]:-}
        kva p1 group "$rg"
        if [ -n "$rg" ]; then
            for b in "${!GRP[@]}"; do
                [ "${GRP[$b]}" = "$rg" ] || continue
                [ "$b" = "$rtx" ] && continue
                if [ "${b%.*}" = "$slot" ]; then mates+=("$b"); continue; fi
                c=""; rd "$SYS/bus/pci/devices/$b/class" && c=$RV
                case $c in 0x0604*) bridges+=("$b") ;; *) others+=("$b") ;; esac
            done
            if [ ${#others[@]} -eq 0 ]; then isolated=true; else isolated=false; fi
        fi
    fi
    jlist "${mates[@]}"; kv p1 sameSlotFunctions "$REPLY"
    jlist "${bridges[@]}"; kv p1 bridgesInGroup "$REPLY"
    jlist "${others[@]}"; kv p1 otherDevicesInGroup "$REPLY"
    kv p1 isolated "$isolated"
    if [ -z "$rtx" ]; then
        verdict="no evaluable: no se ve ninguna GPU NVIDIA en el bus (¿dgpu_disable=1 o IOMMU apagado?)"
    elif [ -z "${GRP[$rtx]:-}" ]; then
        verdict="no evaluable: la RTX no pertenece a ningún grupo IOMMU visible"
    elif [ "$acs" = 1 ]; then
        verdict="no válido: hay pcie_acs_override en la línea de comandos"
    elif [ "$isolated" = true ]; then
        verdict="sí: la RTX y las funciones de su ranura están solas en su grupo"
    else
        verdict="no: el grupo de la RTX incluye otros dispositivos"
    fi
    kvs p1 verdict "$verdict"
    obj "$p1"; kv o p1 "$REPLY"
    obj "$o"; emit "$REPLY"

    md "- **Grupos:** $n. **Modo:** $mode."
    md "- **Parámetros IOMMU en la línea de comandos:** $(cmdline_matching iommu amd_iommu iommu.strict iommu.passthrough pcie_acs_override; [ ${#MATCHED[@]} -gt 0 ] && echo "${MATCHED[*]}" || echo ninguno)"
    md "- **ACS override:** $([ "$acs" = 1 ] && echo 'SÍ (invalida P1)' || echo no)"
    md "- **P1 / GPU-0 (RTX sola en su grupo):** $verdict"
    [ ${#mates[@]} -gt 0 ] && md "  - Funciones de la misma ranura: ${mates[*]}"
    [ ${#bridges[@]} -gt 0 ] && md "  - Puentes PCI en el grupo (vfio los admite con pcieport): ${bridges[*]}"
    [ ${#others[@]} -gt 0 ] && md "  - Otros dispositivos en el grupo: ${others[*]}"
    md ""
    if [ "$n" -gt 0 ]; then
        md "| Grupo | Tipo | BDF | Clase | Vendor:Device | Driver |"
        md "|---|---|---|---|---|---|"
        local cls ven did drv
        for gid in $gl; do
            gdir="$SYS/kernel/iommu_groups/$gid"
            t="—"; rd "$gdir/type" && t=$RV
            for dev in "$gdir"/devices/*; do
                bdf=${dev##*/}; cls="?"; ven="?"; did="?"
                rd "$SYS/bus/pci/devices/$bdf/class" && { class_name "$RV"; cls="$RV ($REPLY)"; }
                rd "$SYS/bus/pci/devices/$bdf/vendor" && ven=$RV
                rd "$SYS/bus/pci/devices/$bdf/device" && did=$RV
                pci_driver "$SYS/bus/pci/devices/$bdf"; drv=$RV
                md "| $gid | $t | $bdf | $cls | ${ven#0x}:${did#0x} | $drv |"
            done
        done
    fi
}

sec_gpu() {
    local o="" list="" d cls rtx="" slot audio="" r="" parent pb
    for d in "$SYS"/bus/pci/devices/*; do
        rd "$d/class" || continue; cls=$RV
        case $cls in 0x03*) ;; *) continue ;; esac
        pci_obj "$d" 1; ai list "$REPLY"
    done
    arr "$list"; kv o displayDevices "$REPLY"
    if find_rtx; then
        rtx=$RV; slot=${rtx%.*}
        for d in "$SYS"/bus/pci/devices/"$slot".*; do
            rd "$d/class" || continue
            case $RV in 0x0403*) audio=${d##*/} ;; esac
        done
        kvs r gpuBdf "$rtx"
        kva r audioBdf "$audio"
        pci_obj "$SYS/bus/pci/devices/$rtx" 1; kv r gpu "$REPLY"
        if [ -n "$audio" ]; then pci_obj "$SYS/bus/pci/devices/$audio" 1; kv r audio "$REPLY"; else kv r audio null; fi
        # Puente superior (solo si sysfs es real y el dispositivo es un enlace).
        parent=""
        if [ -L "$SYS/bus/pci/devices/$rtx" ]; then
            pb=$(readlink -f "$SYS/bus/pci/devices/$rtx" 2>/dev/null)
            pb=${pb%/*}; parent=${pb##*/}
            case $parent in [0-9a-f][0-9a-f][0-9a-f][0-9a-f]:*) ;; *) parent="" ;; esac
        fi
        if [ -n "$parent" ]; then
            local pbo=""
            kvs pbo bdf "$parent"
            kvf pbo powerState "$pb/power_state"
            kvf pbo runtimeStatus "$pb/power/runtime_status"
            obj "$pbo"; kv r upstreamBridge "$REPLY"
        else
            kv r upstreamBridge null
        fi
        obj "$r"; kv o rtx "$REPLY"
    else
        kv o rtx null
        note "No se ve ninguna GPU NVIDIA en el bus PCI (¿dgpu_disable=1?)."
    fi
    local arm="$SYS/class/firmware-attributes/asus-armoury/attributes"
    kvf o armouryDgpuPowerState "$arm/dgpu_power_state/current_value"
    obj "$o"; emit "$REPLY"

    md "Estado de energía leído antes de cualquier acceso al espacio de configuración PCI."
    md ""
    md "| BDF | Clase | Vendor:Device | Driver | power_state | runtime_status | d3cold_allowed | Grupo IOMMU |"
    md "|---|---|---|---|---|---|---|---|"
    for d in "$SYS"/bus/pci/devices/*; do
        rd "$d/class" || continue; cls=$RV
        case $cls in 0x03*) ;; *) continue ;; esac
        local rows=("${d##*/}")
        class_name "$cls"; rows+=("$cls ($REPLY)")
        local v1="?" v2="?"; rd "$d/vendor" && v1=${RV#0x}; rd "$d/device" && v2=${RV#0x}
        rows+=("$v1:$v2")
        pci_driver "$d"; rows+=("$RV")
        mdv "$d/power_state"; rows+=("$REPLY")
        mdv "$d/power/runtime_status"; rows+=("$REPLY")
        mdv "$d/d3cold_allowed"; rows+=("$REPLY")
        iommu_group_of "$d" "${d##*/}"; rows+=("${RV:-—}")
        md "| ${rows[0]} | ${rows[1]} | ${rows[2]} | ${rows[3]} | ${rows[4]} | ${rows[5]} | ${rows[6]} | ${rows[7]} |"
    done
    md ""
    if [ -n "$rtx" ]; then
        md "- **RTX:** $rtx. **Audio HDA de la RTX:** ${audio:-no encontrado}."
        if [ -n "$audio" ]; then
            mdv "$SYS/bus/pci/devices/$audio/power_state"; local aps=$REPLY
            mdv "$SYS/bus/pci/devices/$audio/power/runtime_status"
            md "- **Audio:** power_state $aps, runtime_status $REPLY."
        fi
        [ -n "$parent" ] && { mdv "$pb/power_state"; md "- **Puente superior $parent:** power_state $REPLY."; }
    else
        md "- **RTX:** no visible en el bus PCI."
    fi
    mdv "$arm/dgpu_power_state/current_value"; md "- **asus-armoury dgpu_power_state:** $REPLY"
}

sec_asus_nb_wmi() {
    local o="" dir="$SYS/devices/platform/asus-nb-wmi" attrs="" mean="" f n v deprecated=() h hw=()
    if [ ! -d "$dir" ]; then
        kv o present false
        obj "$o"; emit "$REPLY"
        md "- asus-nb-wmi **no está presente**."
        return 0
    fi
    kv o present true
    md "| Atributo | Valor | Lectura |"
    md "|---|---|---|"
    for f in "$dir"/*; do
        [ -f "$f" ] || continue
        n=${f##*/}
        skip_name "$n" && continue
        jf "$f"; v=$REPLY
        kv attrs "$n" "$v"
        if rd "$f"; then
            local raw=$RV lg
            legible "$n" "$raw"; lg=$REPLY
            [ -n "$lg" ] && kvs mean "$n" "$lg"
            mdc "$raw"; md "| $n | $REPLY | ${lg:-—} |"
        else
            md "| $n | (no legible) | — |"
        fi
        case $n in
            dgpu_disable|gpu_mux_mode|egpu_enable|egpu_connected|charge_mode|panel_od|mini_led_mode|\
            available_mini_led_mode|boot_sound|mcu_powersave|ppt_*|nv_dynamic_boost|nv_temp_target)
                deprecated+=("$n") ;;
        esac
    done
    obj "$attrs"; kv o attributes "$REPLY"
    obj "$mean"; kv o meanings "$REPLY"
    jlist "${deprecated[@]}"; kv o deprecatedAttributesPresent "$REPLY"
    for h in "$dir"/hwmon/*; do
        rd "$h/name" && hw+=("${h##*/}=$RV")
    done
    jlist "${hw[@]}"; kv o hwmon "$REPLY"
    kvs o debugfsNote "Las lecturas DSTS de /sys/kernel/debug/asus-nb-wmi no se hacen: exigen escribir dev_id antes de leer, y este inventario no escribe."
    obj "$o"; emit "$REPLY"
    md ""
    md "- **Atributos heredados (CONFIG_ASUS_WMI_DEPRECATED_ATTRS) presentes:** ${deprecated[*]:-ninguno}"
    md "- **hwmon bajo asus-nb-wmi:** ${hw[*]:-ninguno}"
    md "- Lecturas DSTS de debugfs (§8 de ghelper-asus-linux.md): **no se hacen**, porque exigen escribir \`dev_id\`."
}

sec_armoury() {
    local o="" base="$SYS/class/firmware-attributes/asus-armoury/attributes" a n top="" all="" cur
    if [ ! -d "$base" ]; then
        kv o present false
        obj "$o"; emit "$REPLY"
        md "- asus-armoury **no está presente** (necesita Linux 6.19 o posterior y el módulo cargado)."
        return 0
    fi
    kv o present true
    md "| Atributo | Actual | Mín | Máx | Valores posibles | Lectura |"
    md "|---|---|---|---|---|---|"
    for a in "$base"/*; do
        n=${a##*/}
        if [ -d "$a" ]; then
            dir_map "$a"; kv all "$n" "$REPLY"
            local c mi ma pv
            mdv "$a/current_value"; c=$REPLY
            mdo "$a/min_value"; mi=$REPLY
            mdo "$a/max_value"; ma=$REPLY
            mdo "$a/possible_values"; pv=$REPLY
            cur=""; rd "$a/current_value" && cur=$RV
            legible "$n" "$cur"
            md "| $n | $c | $mi | $ma | $pv | ${REPLY:-—} |"
        elif [ -f "$a" ]; then
            kvf top "$n" "$a"
            mdv "$a"; local tv=$REPLY; cur=""; rd "$a" && cur=$RV; legible "$n" "$cur"
            md "| $n (global) | $tv | — | — | — | ${REPLY:-—} |"
        fi
    done
    obj "$all"; kv o attributes "$REPLY"
    obj "$top"; kv o global "$REPLY"
    obj "$o"; emit "$REPLY"
    md ""
    md "- Sin entrada DMI para GA403WP, los atributos \`ppt_*\` y \`nv_*\` de armoury no aparecen (ver ghelper-asus-linux.md §5.2)."
}

sec_platform_profile() {
    local o="" p list="" one
    kvf o profile "$SYS/firmware/acpi/platform_profile"
    kvf o choices "$SYS/firmware/acpi/platform_profile_choices"
    for p in "$SYS"/class/platform-profile/*; do
        one=""
        kvs one id "${p##*/}"
        kvf one name "$p/name"
        kvf one profile "$p/profile"
        kvf one choices "$p/choices"
        obj "$one"; ai list "$REPLY"
    done
    arr "$list"; kv o classDevices "$REPLY"
    obj "$o"; emit "$REPLY"
    mdv "$SYS/firmware/acpi/platform_profile"; md "- **platform_profile:** $REPLY"
    mdv "$SYS/firmware/acpi/platform_profile_choices"; md "- **Opciones:** $REPLY"
    for p in "$SYS"/class/platform-profile/*; do
        local nm pr ch
        mdv "$p/name"; nm=$REPLY; mdv "$p/profile"; pr=$REPLY; mdv "$p/choices"; ch=$REPLY
        md "- **${p##*/}** ($nm): $pr; opciones: $ch"
    done
    md "- Correspondencia con G-Helper: quiet ≈ Silent, balanced ≈ Balanced, performance ≈ Turbo (a verificar en HW-5)."
}

HWMON_READ_NAMES=" asus asus_custom_fan_curve k10temp acpitz amdgpu "

sec_hwmon() {
    local o="" list="" h name one devlink
    local wl=${HWMON_READ_NAMES# }; wl=${wl% }
    md "Solo se leen los valores de: ${wl// /, }. De los demás se listan los ficheros, sin leerlos."
    md ""
    md "| hwmon | name | Dispositivo | Ficheros |"
    md "|---|---|---|---|"
    for h in "$SYS"/class/hwmon/*; do
        one=""; name=""
        rd "$h/name" && name=$RV
        kvs one id "${h##*/}"
        kvs one name "$name"
        devlink=""
        if [ -L "$h/device" ]; then devlink=$(basename "$(readlink "$h/device")"); fi
        kva one device "$devlink"
        dir_files "$h"
        jlist "${DIR_FILES[@]}"; kv one files "$REPLY"
        case $HWMON_READ_NAMES in
            *" $name "*) dir_map "$h"; kv one values "$REPLY" ;;
            *) kv one values null ;;
        esac
        obj "$one"; ai list "$REPLY"
        local fl="${DIR_FILES[*]}"
        md "| ${h##*/} | ${name:-—} | ${devlink:-—} | ${fl:-—} |"
    done
    arr "$list"; kv o devices "$REPLY"
    obj "$o"; emit "$REPLY"
}

sec_fan_curves() {
    local o="" h n m label fans="" one pts p t w
    if ! find_hwmon_by_name asus_custom_fan_curve; then
        kv o present false
        obj "$o"; emit "$REPLY"
        md "- No hay hwmon \`asus_custom_fan_curve\`."
        return 0
    fi
    h=$RV
    kv o present true
    kvs o hwmon "${h##*/}"
    md "hwmon \`${h##*/}\`. pwmN_enable: 1 = curva personalizada activa, 2 = automática del firmware. PWM en escala 0–255."
    for n in 1 2 3; do
        case $n in 1) label=cpu ;; 2) label=gpu ;; 3) label=mid ;; esac
        [ -e "$h/pwm${n}_enable" ] || [ -e "$h/pwm${n}_auto_point1_temp" ] || continue
        one=""; pts=""
        kvs one fan "$label"
        kvf one enable "$h/pwm${n}_enable"
        md ""
        mdv "$h/pwm${n}_enable"
        md "**Ventilador $n ($label)**, pwm${n}_enable = $REPLY"
        md ""
        md "| Punto | Temperatura (°C) | PWM |"
        md "|---|---|---|"
        for m in 1 2 3 4 5 6 7 8; do
            jf "$h/pwm${n}_auto_point${m}_temp"; t=$REPLY
            jf "$h/pwm${n}_auto_point${m}_pwm"; w=$REPLY
            ai pts "[$t,$w]"
            local mt mw
            mdv "$h/pwm${n}_auto_point${m}_temp"; mt=$REPLY
            mdv "$h/pwm${n}_auto_point${m}_pwm"; mw=$REPLY
            md "| $m | $mt | $mw |"
        done
        arr "$pts"; kv one points "$REPLY"
        obj "$one"; ai fans "$REPLY"
    done
    arr "$fans"; kv o fans "$REPLY"
    obj "$o"; emit "$REPLY"
}

sec_battery() {
    local o="" bats="" ac="" p type one k fields
    fields="status present technology manufacturer model_name capacity capacity_level energy_now energy_full energy_full_design charge_now charge_full charge_full_design charge_control_end_threshold charge_control_start_threshold charge_behaviour cycle_count power_now current_now voltage_now voltage_min_design"
    for p in "$SYS"/class/power_supply/*; do
        type=""; rd "$p/type" && type=$RV
        case $type in
            Battery)
                one=""
                kvs one name "${p##*/}"
                for k in $fields; do kvf one "$k" "$p/$k"; done
                local ef efd pn health="" watts=""
                ef=""; efd=""; pn=""
                rd "$p/energy_full" && ef=$RV
                rd "$p/energy_full_design" && efd=$RV
                rd "$p/power_now" && pn=$RV
                if [[ $ef =~ ^[0-9]+$ ]] && [[ $efd =~ ^[1-9][0-9]*$ ]]; then
                    health=$(awk -v a="$ef" -v b="$efd" 'BEGIN { printf "%.1f", a * 100 / b }')
                fi
                if [[ $pn =~ ^[0-9]+$ ]]; then
                    watts=$(awk -v a="$pn" 'BEGIN { printf "%.2f", a / 1000000 }')
                fi
                if [ -n "$health" ]; then kv one healthPercent "$health"; else kv one healthPercent null; fi
                if [ -n "$watts" ]; then kv one powerNowW "$watts"; else kv one powerNowW null; fi
                obj "$one"; ai bats "$REPLY"
                md ""
                md "**${p##*/}**"
                md ""
                md "| Campo | Valor |"
                md "|---|---|"
                for k in status capacity energy_full energy_full_design charge_control_end_threshold cycle_count power_now; do
                    mdv "$p/$k"; md "| $k | $REPLY |"
                done
                md "| salud (energy_full / energy_full_design) | ${health:-—} % |"
                md "| power_now en W | ${watts:-—} |"
                md ""
                ;;
            Mains|USB|USB_C|USB_PD)
                one=""
                kvs one name "${p##*/}"
                kvs one type "$type"
                kvf one online "$p/online"
                obj "$one"; ai ac "$REPLY"
                mdv "$p/online"; md "- **${p##*/}** ($type): online = $REPLY"
                ;;
        esac
    done
    arr "$bats"; kv o batteries "$REPLY"
    arr "$ac"; kv o supplies "$REPLY"
    obj "$o"; emit "$REPLY"
    md ""
    md "- serial_number no se lee. Con el cargador conectado, power_now no mide la descarga."
}

sec_kbd_led() {
    local o="" list="" l n one
    md "| LED | brightness | max_brightness |"
    md "|---|---|---|"
    for l in "$SYS"/class/leds/*; do
        n=${l##*/}
        case $n in *kbd_backlight*|asus*|*::kbd*) ;; *) continue ;; esac
        one=""
        kvs one name "$n"
        kvf one brightness "$l/brightness"
        kvf one maxBrightness "$l/max_brightness"
        kvf one brightnessHwChanged "$l/brightness_hw_changed"
        kvf one multiIndex "$l/multi_index"
        kvf one multiIntensity "$l/multi_intensity"
        obj "$one"; ai list "$REPLY"
        local b mb
        mdv "$l/brightness"; b=$REPLY; mdv "$l/max_brightness"; mb=$REPLY
        md "| $n | $b | $mb |"
    done
    arr "$list"; kv o leds "$REPLY"
    obj "$o"; emit "$REPLY"
    [ -n "$list" ] || md "| (ninguno) | — | — |"
    return 0
}

sec_asus_input() {
    local o="" inputs="" usb="" block="" line name="" bus="" phys="" sysp="" handlers="" ev="" one u ven slash=0
    flush_block() {
        if [ -n "$name" ]; then
            local lname=${name,,} lphys=${phys,,}
            case "$lname $lphys $bus" in
                *asus*|*Vendor=0b05*)
                    one=""
                    kvs one name "$name"
                    kvs one id "$bus"
                    kvs one phys "$phys"
                    kvs one sysfs "$sysp"
                    kvs one handlers "$handlers"
                    kvs one ev "$ev"
                    obj "$one"; ai inputs "$REPLY"
                    mdc "$name"; local mn=$REPLY; mdc "$handlers"
                    md "| $mn | $bus | $REPLY |"
                    ;;
            esac
        fi
        name=""; bus=""; phys=""; sysp=""; handlers=""; ev=""
    }
    md "| Dispositivo de entrada | I: | Handlers |"
    md "|---|---|---|"
    if rd "$PROC/bus/input/devices"; then
        block=$RV
        while IFS= read -r line; do
            case $line in
                "I: "*) bus=${line#I: } ;;
                "N: Name="*) name=${line#N: Name=}; name=${name#\"}; name=${name%\"} ;;
                "P: Phys="*) phys=${line#P: Phys=} ;;
                "S: Sysfs="*) sysp=${line#S: Sysfs=} ;;
                "H: Handlers="*) handlers=${line#H: Handlers=} ;;
                "B: EV="*) ev=${line#B: EV=} ;;
                "") flush_block ;;
            esac
        done <<< "$block"
        flush_block
    else
        note "No se pudo leer /proc/bus/input/devices."
    fi
    arr "$inputs"; kv o inputDevices "$REPLY"
    md ""
    md "| USB 0b05 | idProduct | Producto |"
    md "|---|---|---|"
    for u in "$SYS"/bus/usb/devices/*; do
        rd "$u/idVendor" || continue
        ven=$RV
        [ "$ven" = "0b05" ] || continue
        one=""
        kvs one port "${u##*/}"
        kvf one idVendor "$u/idVendor"
        kvf one idProduct "$u/idProduct"
        kvf one product "$u/product"
        kvf one manufacturer "$u/manufacturer"
        kvf one bcdDevice "$u/bcdDevice"
        obj "$one"; ai usb "$REPLY"
        rd "$u/idProduct" && [ "$RV" = "19b6" ] && slash=1
        local ip pr; mdv "$u/idProduct"; ip=$REPLY; mdv "$u/product"; pr=$REPLY
        md "| ${u##*/} | $ip | $pr |"
    done
    arr "$usb"; kv o usbAsus "$REPLY"
    kvb o slash0b05_19b6 "$slash"
    obj "$o"; emit "$REPLY"
    md ""
    md "- **0b05:19b6 (N-KEY / Slash, §8):** $([ "$slash" = 1 ] && echo presente || echo ausente)"
    md "- Los eventos de las teclas Fn se comprueban en HW-4 con \`evtest\`; aquí solo se inventarían los dispositivos. No se recoge el campo Uniq."
}

sec_rapl() {
    local o="" list="" z one
    md "| Zona | name | enabled | Restricciones |"
    md "|---|---|---|---|"
    for z in "$SYS"/class/powercap/*; do
        one=""
        kvs one zone "${z##*/}"
        dir_map "$z"; kv one values "$REPLY"
        obj "$one"; ai list "$REPLY"
        local nm en cs="" f
        mdv "$z/name"; nm=$REPLY; mdv "$z/enabled"; en=$REPLY
        for f in "$z"/constraint_*_name; do rd "$f" && cs+="${f##*/}=$RV "; done
        md "| ${z##*/} | $nm | $en | ${cs:-—} |"
    done
    arr "$list"; kv o zones "$REPLY"
    if [ -z "$list" ]; then kv o present false; else kv o present true; fi
    obj "$o"; emit "$REPLY"
    [ -n "$list" ] || md "| (sin powercap/RAPL) | — | — | — |"
    md ""
    md "- energy_uj suele necesitar root. Un valor suelto solo prueba que el contador existe; el consumo se mide en PWR-1."
}

sec_sleep() {
    local o="" st=""
    kvf o memSleep "$SYS/power/mem_sleep"
    kvf o state "$SYS/power/state"
    kvf o disk "$SYS/power/disk"
    if [ -d "$SYS/power/suspend_stats" ]; then dir_map "$SYS/power/suspend_stats"; st=$REPLY; else st=null; fi
    kv o suspendStats "$st"
    obj "$o"; emit "$REPLY"
    mdv "$SYS/power/mem_sleep"; md "- **mem_sleep:** $REPLY"
    mdv "$SYS/power/state"; md "- **state:** $REPLY"
    mdv "$SYS/power/suspend_stats/success"; md "- **Suspensiones correctas desde el arranque:** $REPLY"
    mdv "$SYS/power/suspend_stats/fail"; md "- **Fallos:** $REPLY"
    mdv "$SYS/power/suspend_stats/last_hw_sleep"; md "- **last_hw_sleep (amd_pmc, µs):** $REPLY"
}

sec_modules() {
    local o="" loaded="" params="" line mname msize mref mdeps mstate one m pd
    md "| Módulo | Usos | Dependientes | Estado |"
    md "|---|---|---|---|"
    if rd "$PROC/modules"; then
        while IFS=' ' read -r mname msize mref mdeps mstate _; do
            case $mname in
                asus*|hid_asus|vfio*|kvm*|nvidia*|nouveau|amdgpu|amd_pmc|platform_profile|firmware_attributes_class|wmi|ryzen_smu|k10temp|intel_rapl*|rapl)
                    one=""
                    kvs one name "$mname"
                    kva one size "$msize"
                    kva one refcount "$mref"
                    kvs one usedBy "${mdeps%,}"
                    kvs one state "$mstate"
                    obj "$one"; ai loaded "$REPLY"
                    md "| $mname | $mref | ${mdeps%,} | $mstate |"
                    ;;
            esac
        done <<< "$RV"
    else
        note "No se pudo leer /proc/modules."
    fi
    arr "$loaded"; kv o loaded "$REPLY"
    for m in kvm_amd kvm vfio vfio_pci vfio_iommu_type1 amd_iommu asus_wmi asus_nb_wmi asus_armoury; do
        pd="$SYS/module/$m/parameters"
        [ -d "$pd" ] || continue
        dir_map "$pd"; kv params "$m" "$REPLY"
    done
    obj "$params"; kv o parameters "$REPLY"
    obj "$o"; emit "$REPLY"
    [ -n "$loaded" ] || md "| (ninguno de interés) | — | — | — |"
    md ""
    for m in kvm_amd vfio_pci vfio_iommu_type1; do
        pd="$SYS/module/$m/parameters"
        [ -d "$pd" ] || continue
        local f s=""
        for f in "$pd"/*; do [ -f "$f" ] && rd "$f" && s+="${f##*/}=$RV "; done
        md "- **Parámetros de $m:** ${s:-—}"
    done
    return 0
}

profile_pairs() {
    local out=""
    if command -v python3 >/dev/null 2>&1; then
        out=$(python3 -I -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
for k, v in d.get("sysfs", {}).items():
    print(f"{k}\t{v}")
' "$1" 2>/dev/null | tr -d '\r') || out=""
    fi
    if [ -z "$out" ]; then
        out=$(sed -n '/"sysfs"[[:space:]]*:/,/}/ s/^[[:space:]]*"\([^"]*\)"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1\t\2/p' "$1" 2>/dev/null)
    fi
    printf '%s\n' "$out"
}

sec_profile_keys() {
    local o="" keys="" key val kind status cur one np=0 na=0 nn=0 model="" board="" pairs
    if [ ! -r "$PROFILE" ]; then
        echo "No se puede leer el perfil de hardware: ${PROFILE##*/}" >&2
        return 1
    fi
    kvs o profile "${PROFILE##*/}"
    if rd "$PROFILE"; then
        model=$(printf '%s\n' "$RV" | sed -n 's/^[[:space:]]*"model"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
    fi
    rd "$SYS/class/dmi/id/board_name" && board=$RV
    kvs o model "$model"
    kvs o boardName "$board"
    if [ -n "$model" ] && [ "$model" = "$board" ]; then kv o boardMatches true; else kv o boardMatches false; fi
    pairs=$(profile_pairs "$PROFILE")
    md "Perfil \`${PROFILE##*/}\` (modelo ${model:-?}); board_name del equipo: ${board:-?}."
    md ""
    md "| Clave | Ruta o valor | Tipo | Estado | Valor actual |"
    md "|---|---|---|---|---|"
    while IFS=$'\t' read -r key val; do
        [ -n "$key" ] || continue
        one=""; cur=""
        kvs one key "$key"
        kvs one value "$val"
        case $key in
            hwmon_*_name)
                kind="nombre de hwmon"
                if find_hwmon_by_name "$val"; then status="presente"; cur="${RV##*/}"; else status="ausente"; fi
                ;;
            *)
                case $val in
                    */*)
                        kind="ruta sysfs"
                        if [ -e "$SYS/$val" ]; then
                            status="presente"
                            if [ -f "$SYS/$val" ]; then
                                if rd "$SYS/$val"; then cur=$RV; else cur="(no legible)"; fi
                            else
                                cur="(carpeta)"
                            fi
                        else
                            status="ausente"
                        fi
                        ;;
                    *) kind="valor"; status="no aplicable" ;;
                esac
                ;;
        esac
        case $status in presente) np=$((np + 1)) ;; ausente) na=$((na + 1)) ;; *) nn=$((nn + 1)) ;; esac
        kvs one kind "$kind"
        kvs one status "$status"
        kva one current "$cur"
        obj "$one"; ai keys "$REPLY"
        local mc; mdc "$cur"; mc=$REPLY; mdc "$val"
        md "| $key | $REPLY | $kind | **$status** | $mc |"
    done <<< "$pairs"
    arr "$keys"; kv o keys "$REPLY"
    local s=""
    kva s present "$np"; kva s absent "$na"; kva s notApplicable "$nn"
    obj "$s"; kv o summary "$REPLY"
    obj "$o"; emit "$REPLY"
    md ""
    md "- **Resumen:** $np presentes, $na ausentes, $nn no aplicables (valores que no son rutas)."
}

sec_boot_disk() {
    local o="" dev="" fstype="" line a b c rest name parent="" removable="" model="" bus="desconocido" real
    if rd "$PROC/mounts"; then
        while IFS=' ' read -r a b c rest; do
            if [ "$b" = "/" ]; then dev=$a; fstype=$c; fi
        done <<< "$RV"
    fi
    case $dev in /dev/*) name=${dev#/dev/} ;; *) name="" ;; esac
    if [ -n "$name" ] && [ -e "$SYS/class/block/$name" ]; then
        if [ -e "$SYS/class/block/$name/partition" ]; then
            parent=$name
            if [ -L "$SYS/class/block/$name" ]; then
                real=$(readlink -f "$SYS/class/block/$name" 2>/dev/null)
                parent=${real%/*}; parent=${parent##*/}
            else
                case $name in
                    nvme*p[0-9]*|mmcblk*p[0-9]*) parent=${name%p[0-9]*} ;;
                    *) parent=${name%%[0-9]*} ;;
                esac
            fi
        else
            parent=$name
        fi
        rd "$SYS/class/block/$parent/removable" && removable=$RV
        rd "$SYS/class/block/$parent/device/model" && model=$RV
        if [ -L "$SYS/class/block/$parent" ]; then
            real=$(readlink -f "$SYS/class/block/$parent" 2>/dev/null)
            case $real in */usb*) bus="usb" ;; */nvme/*) bus="nvme" ;; *) bus="otro" ;; esac
        fi
    fi
    # El nombre de /dev/mapper/* puede llevar un UUID; se resume con hash.
    case $dev in
        /dev/mapper/*|/dev/disk/by-*) hash8 "$dev"; dev="${dev%/*}/<oculto:$REPLY>" ;;
    esac
    kvs o rootDevice "$dev"
    kvs o rootFsType "$fstype"
    kva o disk "$parent"
    kva o removable "$removable"
    kva o model "$model"
    kvs o bus "$bus"
    obj "$o"; emit "$REPLY"
    md "- **Raíz:** ${dev:-?} (${fstype:-?}) en el disco ${parent:-?}, bus: $bus, extraíble: ${removable:-?}, modelo: ${model:-?}."
    md "- No se lee el número de serie del disco. Confirmar el disco con el propietario según TEST_PLAN §9."
}

sec_lspci() {
    local o="" out
    if [ "$TEST_MODE" = 1 ]; then
        kv o ran false
        kvs o reason "modo prueba: no se ejecutan órdenes que lean el sistema real"
        obj "$o"; emit "$REPLY"
        md "- No ejecutado (modo prueba)."
        return 0
    fi
    if ! command -v lspci >/dev/null 2>&1; then
        kv o ran false
        kvs o reason "lspci no está instalado (paquete pciutils)"
        obj "$o"; emit "$REPLY"
        md "- lspci no está instalado."
        return 0
    fi
    # $TMO es «timeout N» o vacío: se parte en palabras a propósito.
    # shellcheck disable=SC2086
    out=$($TMO lspci -nnk 2>&1)
    kv o ran true
    kvs o command "lspci -nnk"
    kvs o output "$out"
    obj "$o"; emit "$REPLY"
    md "Se ejecuta al final: lspci lee el espacio de configuración PCI y podría despertar la dGPU. El estado de energía de la sección GPU se leyó antes."
    md ""
    md '```'
    md "$out"
    md '```'
}

# ---------------------------------------------------------------------------
# Ejecución
# ---------------------------------------------------------------------------
# Orden: la GPU primero, antes de cualquier lectura que pudiera despertarla.
run_section gpu             "GPU"                                   sec_gpu
run_section system          "Sistema"                               sec_system
run_section kernel          "Kernel"                                sec_kernel
run_section cmdline         "Línea de comandos del kernel"          sec_cmdline
run_section secureBoot      "Secure Boot"                           sec_secureboot
run_section iommu           "IOMMU y grupos (P1 / GPU-0)"           sec_iommu
run_section asusNbWmi       "asus-nb-wmi"                           sec_asus_nb_wmi
run_section asusArmoury     "asus-armoury"                          sec_armoury
run_section platformProfile "platform_profile"                      sec_platform_profile
run_section hwmon           "hwmon"                                 sec_hwmon
run_section fanCurves       "Curvas de ventilador (lectura)"        sec_fan_curves
run_section battery         "Batería y alimentación"                sec_battery
run_section keyboardLed     "LED del teclado"                       sec_kbd_led
run_section asusInput       "Dispositivos de entrada ASUS (teclas Fn)" sec_asus_input
run_section rapl            "RAPL / powercap"                       sec_rapl
run_section sleep           "Suspensión"                            sec_sleep
run_section modules         "Módulos ASUS, vfio y relacionados"     sec_modules
run_section profileKeys     "Claves sysfs del perfil de hardware"   sec_profile_keys
run_section bootDisk        "Disco de arranque"                     sec_boot_disk
run_section lspci           "lspci -nnk"                            sec_lspci

# Orden de presentación (la GPU se ejecutó la primera, pero se muestra después del IOMMU).
ORDER=(system kernel cmdline secureBoot iommu gpu asusNbWmi asusArmoury platformProfile hwmon fanCurves battery keyboardLed asusInput rapl sleep modules profileKeys bootDisk lspci)

title_of() {
    local i
    for i in "${!SECTION_IDS[@]}"; do
        if [ "${SECTION_IDS[$i]}" = "$1" ]; then REPLY=${SECTION_TITLES[$i]}; return 0; fi
    done
    REPLY=$1
}

COLLECTED_AT=$(date +%Y-%m-%dT%H:%M:%S%z)
ELEVATED=false
[ "$(id -u 2>/dev/null)" = "0" ] && ELEVATED=true

META=""
kvs META tool "genesis-inventory.sh"
kvs META version "$VERSION"
kvs META collectedAt "$COLLECTED_AT"
kv  META elevated "$ELEVATED"
kvs META bashVersion "$BASH_VERSION"
kv  META readOnly true
kvb META testMode "$TEST_MODE"
kvs META sysfsRoot "$SYS"
kvs META procRoot "$PROC"
obj "$META"; META=$REPLY

NOTES_JSON=""
NOTES_LIST=()
for id in "${ORDER[@]}"; do
    [ -s "$WORK/$id.notes" ] || continue
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        NOTES_LIST+=("$id : $line")
        jstr "$id : $line"; NOTES_JSON+=",$REPLY"
    done < "$WORK/$id.notes"
done
arr "$NOTES_JSON"; NOTES_JSON=$REPLY

# Red de seguridad de privacidad sobre toda la salida: rutas de usuario, MAC y UUID.
scrub() {
    sed -E \
        -e 's#(/home|/media|/run/media|/Users)/[^/"'"'"' <>|]+#\1/<usuario>#g' \
        -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac-oculta>/g' \
        -e 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<uuid-oculto>/g'
}

{
    printf '{"meta":%s' "$META"
    for id in "${ORDER[@]}"; do
        printf ',"%s":' "$id"
        cat "$WORK/$id.json"
    done
    printf ',"notes":%s}\n' "$NOTES_JSON"
} | scrub > "$OUT/inventory.json"

{
    printf '# Inventario Linux del G14 (solo lectura)\n\n'
    printf 'Generado por genesis-inventory.sh v%s el %s. Root: %s. Modo prueba: %s.\n\n' \
        "$VERSION" "$COLLECTED_AT" "$([ "$ELEVATED" = true ] && echo sí || echo no)" "$([ "$TEST_MODE" = 1 ] && echo sí || echo no)"
    printf 'Este informe no cambia nada en el sistema. Alimenta HW-1 y GPU-0 de docs/TEST_PLAN.md.\n\n'
    for id in "${ORDER[@]}"; do
        title_of "$id"
        printf '## %s\n\n' "$REPLY"
        cat "$WORK/$id.md"
        printf '\n'
    done
    if [ ${#NOTES_LIST[@]} -gt 0 ]; then
        printf '## Notas y secciones no disponibles\n\n'
        for line in "${NOTES_LIST[@]}"; do printf -- '- %s\n' "$line"; done
    fi
} | scrub > "$OUT/inventory.md"

echo "Inventario escrito en $OUT/inventory.json y $OUT/inventory.md"
exit 0
