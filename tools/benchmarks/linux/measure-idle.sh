#!/usr/bin/env bash
# =============================================================================
# measure-idle.sh — Medición de SOLO LECTURA del consumo y la actividad en
# reposo del ASUS ROG Zephyrus G14 GA403WP bajo Linux (Project Genesis).
#
# Alimenta PWR-1, PWR-2 y las medidas de suspensión de docs/TEST_PLAN.md. Toma una muestra cada INTERVALO segundos durante
# DURACIÓN segundos y guarda los contadores en bruto; los cálculos (medias,
# tasas) los hace tools/benchmarks/os_compare.py.
#
# SOLO LEE. No escribe en sysfs, procfs ni efivars, no cambia el perfil de
# energía, el brillo ni la GPU, no carga módulos y no escribe fuera de la
# carpeta de salida. De la RTX solo lee power_state y runtime_status (no
# despiertan el dispositivo); nunca su espacio de configuración PCI.
#
# Privacidad: no recoge números de serie, UUID, MAC, nombre del equipo ni
# nombres de usuario. Del os-release solo guarda ID, VERSION_ID y PRETTY_NAME.
#
# Uso:
#   bash measure-idle.sh [-d SEGUNDOS] [-i SEGUNDOS] [-n] [-e ETIQUETA] [-o CARPETA]
#
# Salida en CARPETA (por defecto ./genesis-idle-<fecha>-<etiqueta>):
#   muestras.csv   una fila por muestra, contadores en bruto
#   contexto.json  sistema, kernel, perfil de energía, EPP, brillo, RTX,
#                  Secure Boot, memoria al empezar y avisos de validez
#
# Variables de entorno (para pruebas sobre un árbol falso):
#   GENESIS_SYSFS_ROOT  raíz de sysfs   (por defecto /sys)
#   GENESIS_PROC_ROOT   raíz de procfs  (por defecto /proc)
#   GENESIS_ETC_ROOT    raíz de /etc    (por defecto /etc; solo os-release)
# Si se cambia la raíz de sysfs o de procfs, el script entra en «modo prueba» y
# no ejecuta órdenes externas que lean el sistema real (systemd-analyze,
# systemctl).
# =============================================================================

set -u
shopt -s nullglob
export LC_ALL=C

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ] ||
   { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 3 ]; }; then
    echo "measure-idle.sh necesita bash 4.3 o posterior." >&2
    exit 2
fi

VERSION="0.1.0"

SYS="${GENESIS_SYSFS_ROOT:-/sys}"
PROC="${GENESIS_PROC_ROOT:-/proc}"
ETC="${GENESIS_ETC_ROOT:-/etc}"
[ "$SYS" = "/" ] || SYS="${SYS%/}"
[ "$PROC" = "/" ] || PROC="${PROC%/}"

TEST_MODE=0
if [ "$SYS" != "/sys" ] || [ "$PROC" != "/proc" ]; then TEST_MODE=1; fi

DURACION=1800
INTERVALO=5
UNA=0
ETIQUETA="sin-etiqueta"
OUT=""

uso() {
    cat <<'EOF'
Uso: measure-idle.sh [-d SEGUNDOS] [-i SEGUNDOS] [-n] [-e ETIQUETA] [-o CARPETA]

Mide en reposo, sin cambiar nada, el consumo de la batería, la CPU, las
interrupciones y la memoria. Desconecte el cargador antes de empezar.

  -d SEGUNDOS   Duración total (por defecto 1800).
  -i SEGUNDOS   Intervalo entre muestras (por defecto 5).
  -n            Una sola muestra (antes y después de suspender, OS-1e).
  -e ETIQUETA   Etiqueta de la pasada, p. ej. ubuntu-r1 (letras, números, . _ -).
  -o CARPETA    Carpeta de salida (por defecto ./genesis-idle-<fecha>-<etiqueta>).
  -h            Muestra esta ayuda.
EOF
}

es_entero() { [[ $1 =~ ^[0-9]{1,9}$ ]]; }

while [ $# -gt 0 ]; do
    case $1 in
        -d) if ! { [ $# -ge 2 ] && es_entero "$2"; }; then echo "-d necesita un número de segundos" >&2; exit 2; fi
            DURACION=$((10#$2)); shift 2 ;;
        -i) if ! { [ $# -ge 2 ] && es_entero "$2" && [ $((10#$2)) -ge 1 ]; }; then echo "-i necesita un número de segundos ≥ 1" >&2; exit 2; fi
            INTERVALO=$((10#$2)); shift 2 ;;
        -n) UNA=1; shift ;;
        -e) if ! { [ $# -ge 2 ] && [[ $2 =~ ^[A-Za-z0-9._-]{1,64}$ ]]; }; then echo "-e necesita una etiqueta de letras, números, . _ o - (máx. 64)" >&2; exit 2; fi
            ETIQUETA=$2; shift 2 ;;
        -o) [ $# -ge 2 ] || { echo "-o necesita una carpeta" >&2; exit 2; }
            OUT=$2; shift 2 ;;
        -h|--help) uso; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; uso >&2; exit 2 ;;
    esac
done
[ "$UNA" = 1 ] && DURACION=0

[ -n "$OUT" ] || OUT="./genesis-idle-$(date -u +%Y%m%dT%H%M%SZ)-$ETIQUETA"
if [ -e "$OUT" ] && [ -n "$(ls -A "$OUT" 2>/dev/null)" ]; then
    echo "La carpeta de salida ya existe y no está vacía: $OUT" >&2
    exit 2
fi
mkdir -p "$OUT" || { echo "No se puede crear $OUT" >&2; exit 1; }

# --- Lectura y JSON ----------------------------------------------------------

# rd RUTA -> RV. 0 si se leyó, 1 si no existe o no se pudo leer.
rd() {
    RV=""
    [ -f "$1" ] && [ -r "$1" ] || return 1
    IFS= read -r -d '' RV 2>/dev/null < "$1"
    RV=${RV//[$'\001'-$'\010'$'\013'$'\014'$'\016'-$'\037']/}
    while [ "${RV%$'\n'}" != "$RV" ]; do RV=${RV%$'\n'}; done
    return 0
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
jauto() {
    if [[ $1 =~ ^-?(0|[1-9][0-9]{0,17})$ ]]; then REPLY=$1; else jstr "$1"; fi
}
# Valor JSON de un fichero: número, cadena o null.
jf() { if rd "$1"; then jauto "$RV"; else REPLY=null; fi; }

J=""
kv()  { jstr "$1"; J+=",$REPLY:$2"; }
kvs() { local k=$1; jstr "$2"; kv "$k" "$REPLY"; }
kvf() { local k=$1; jf "$2"; kv "$k" "$REPLY"; }

# --- Localización de dispositivos -------------------------------------------

BAT=""; AC=""
for ps in "$SYS"/class/power_supply/*; do
    rd "$ps/type" || continue
    case $RV in
        Battery) [ -z "$BAT" ] && BAT=$ps ;;
        Mains)   [ -z "$AC" ] && AC=$ps ;;
    esac
done

# RTX: dispositivo PCI de NVIDIA (0x10de) con clase de pantalla (0x03xxxx).
RTX=""
for d in "$SYS"/bus/pci/devices/*; do
    rd "$d/vendor" || continue
    [ "$RV" = "0x10de" ] || continue
    rd "$d/class" || continue
    case $RV in 0x03*) RTX=$d; break ;; esac
done

BACKLIGHT=""
for b in "$SYS"/class/backlight/*; do BACKLIGHT=$b; break; done

DGPU_DISABLE=""
for c in "$SYS/class/firmware-attributes/asus-armoury/attributes/dgpu_disable/current_value" \
         "$SYS/devices/platform/asus-nb-wmi/dgpu_disable"; do
    if [ -f "$c" ]; then DGPU_DISABLE=$c; break; fi
done

# --- Una muestra -------------------------------------------------------------

# Potencia instantánea en mW y su fuente: power_now (µW) o current_now (µA) ×
# voltage_now (µV). Vacía si no hay batería legible.
potencia() {
    P_MW=""; P_SRC=""
    [ -n "$BAT" ] || return
    if rd "$BAT/power_now" && [[ $RV =~ ^[0-9]{1,12}$ ]]; then
        P_MW=$((10#$RV / 1000)); P_SRC="power_now"; return
    fi
    local i v
    rd "$BAT/current_now" && [[ $RV =~ ^[0-9]{1,10}$ ]] || return
    i=$((10#$RV))
    rd "$BAT/voltage_now" && [[ $RV =~ ^[0-9]{1,9}$ ]] || return
    v=$((10#$RV))
    P_MW=$(( i * v / 1000000000 )); P_SRC="current_x_voltage"
}

valor() { if rd "$1"; then REPLY=$RV; else REPLY=""; fi; }

estado_rtx() {
    if [ -z "$RTX" ]; then REPLY="fuera_del_bus"; return; fi
    local ps rs
    valor "$RTX/power_state"; ps=${REPLY:-?}
    valor "$RTX/power/runtime_status"; rs=${REPLY:-?}
    REPLY="$ps/$rs"
}

stat_proc() {
    CPU_TOTAL=""; CPU_INACT=""; INTR=""; CTXT=""
    local linea campos
    [ -r "$PROC/stat" ] || return
    while IFS= read -r linea; do
        case $linea in
            "cpu "*)
                read -r -a campos <<< "${linea#cpu }"
                local t=0 k
                for k in 0 1 2 3 4 5 6 7; do
                    [[ ${campos[$k]:-0} =~ ^[0-9]+$ ]] && t=$((t + 10#${campos[$k]:-0}))
                done
                CPU_TOTAL=$t
                CPU_INACT=$(( 10#${campos[3]:-0} + 10#${campos[4]:-0} )) ;;
            "intr "*) read -r -a campos <<< "${linea#intr }"; INTR=${campos[0]} ;;
            "ctxt "*) CTXT=${linea#ctxt } ;;
        esac
    done < "$PROC/stat"
}

meminfo() {
    MEM_TOTAL=""; MEM_DISP=""
    local k v resto
    [ -r "$PROC/meminfo" ] || return
    while read -r k v _; do
        case $k in
            MemTotal:) MEM_TOTAL=$v ;;
            MemAvailable:) MEM_DISP=$v ;;
        esac
    done < "$PROC/meminfo"
}

ahora_ms() {
    local n
    n=$(date +%s%N 2>/dev/null)
    if [[ $n =~ ^[0-9]{13,}$ ]]; then REPLY=$(( n / 1000000 )); else REPLY=$(( $(date +%s) * 1000 )); fi
}

CSV="$OUT/muestras.csv"
echo "t_ms,potencia_mw,fuente_potencia,capacidad_pct,energia_uwh,ac,cpu_total,cpu_inactiva,interrupciones,ctxt,mem_total_kib,mem_disponible_kib,mem_usada_kib,rtx,platform_profile" > "$CSV"

AVISOS=()
muestra() {
    local t=$1 cap en ac rtx pp usada=""
    potencia
    valor "$BAT/capacity"; cap=$REPLY
    valor "$BAT/energy_now"; en=$REPLY
    valor "$AC/online"; ac=$REPLY
    stat_proc
    meminfo
    [ -n "$MEM_TOTAL" ] && [ -n "$MEM_DISP" ] && usada=$((MEM_TOTAL - MEM_DISP))
    estado_rtx; rtx=$REPLY
    valor "$SYS/firmware/acpi/platform_profile"; pp=$REPLY
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$t" "$P_MW" "$P_SRC" "$cap" "$en" "$ac" "$CPU_TOTAL" "$CPU_INACT" \
        "$INTR" "$CTXT" "$MEM_TOTAL" "$MEM_DISP" "$usada" "$rtx" "$pp" >> "$CSV"
    [ "$ac" = 1 ] && AC_VISTO=1
    [ -z "$P_MW" ] && SIN_POTENCIA=1
    case $rtx in fuera_del_bus|D3cold/*) ;; *) RTX_DESPIERTA=1 ;; esac
    [ "$pp" != "$PP_INICIAL" ] && PERFIL_CAMBIA=1
}

# --- Contexto ----------------------------------------------------------------

J=""
kvs version "$VERSION"
kvs etiqueta "$ETIQUETA"
kvs inicio_utc "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
kv duracion_s "$DURACION"
kv intervalo_s "$INTERVALO"
if [ "$TEST_MODE" = 1 ]; then kv modo_prueba true; else kv modo_prueba false; fi

OSR_ID=""; OSR_VER=""; OSR_NAME=""
if [ -r "$ETC/os-release" ]; then
    while IFS='=' read -r k v; do
        v=${v#\"}; v=${v%\"}
        case $k in
            ID) OSR_ID=$v ;;
            VERSION_ID) OSR_VER=$v ;;
            PRETTY_NAME) OSR_NAME=$v ;;
        esac
    done < "$ETC/os-release"
fi
kvs distro_id "$OSR_ID"
kvs distro_version "$OSR_VER"
kvs distro_nombre "$OSR_NAME"
kvf kernel "$PROC/sys/kernel/osrelease"
kvf uptime "$PROC/uptime"

kvf platform_profile "$SYS/firmware/acpi/platform_profile"
kvf platform_profile_opciones "$SYS/firmware/acpi/platform_profile_choices"
kvf epp_cpu0 "$SYS/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
kvf scaling_driver "$SYS/devices/system/cpu/cpu0/cpufreq/scaling_driver"
kvf governor "$SYS/devices/system/cpu/cpu0/cpufreq/scaling_governor"
kvf amd_pstate "$SYS/devices/system/cpu/amd_pstate/status"
kvf mem_sleep "$SYS/power/mem_sleep"
kvf suspensiones_ok "$SYS/power/suspend_stats/success"
kvf suspensiones_fallidas "$SYS/power/suspend_stats/fail"

if [ -n "$BACKLIGHT" ]; then
    kvf brillo "$BACKLIGHT/brightness"
    kvf brillo_max "$BACKLIGHT/max_brightness"
else
    kv brillo null; kv brillo_max null
fi
if [ -n "$DGPU_DISABLE" ]; then kvf dgpu_disable "$DGPU_DISABLE"; else kv dgpu_disable null; fi
estado_rtx; kvs rtx_inicial "$REPLY"

if [ -n "$BAT" ]; then
    kvf bateria_energia_llena_uwh "$BAT/energy_full"
    kvf bateria_energia_diseno_uwh "$BAT/energy_full_design"
    kvf bateria_ciclos "$BAT/cycle_count"
else
    kv bateria_energia_llena_uwh null; kv bateria_energia_diseno_uwh null; kv bateria_ciclos null
fi

SB=""
GUID="8be4df61-93ca-11d2-aa0d-00e098032b8c"
if [ -r "$SYS/firmware/efi/efivars/SecureBoot-$GUID" ]; then
    SB=$(od -An -tu1 -j4 -N1 "$SYS/firmware/efi/efivars/SecureBoot-$GUID" 2>/dev/null | tr -d ' \n')
fi
case $SB in 1) kv secure_boot true ;; 0) kv secure_boot false ;; *) kv secure_boot null ;; esac
kvf lockdown "$SYS/kernel/security/lockdown"
kvf lsm "$SYS/kernel/security/lsm"

if [ "$TEST_MODE" = 0 ] && command -v systemd-analyze >/dev/null 2>&1; then
    kvs systemd_analyze "$(timeout 20 systemd-analyze 2>&1 | head -n 3)"
else
    kv systemd_analyze null
fi
SERV=""
if [ "$TEST_MODE" = 0 ] && command -v systemctl >/dev/null 2>&1; then
    for s in libvirtd virtqemud power-profiles-daemon tuned tuned-ppd; do
        SERV+="$s=$(systemctl is-active "$s" 2>/dev/null | head -n 1) "
    done
    kvs servicios "${SERV% }"
else
    kv servicios null
fi

# --- Medición ----------------------------------------------------------------

valor "$SYS/firmware/acpi/platform_profile"; PP_INICIAL=$REPLY
AC_VISTO=0; SIN_POTENCIA=0; RTX_DESPIERTA=0; PERFIL_CAMBIA=0
[ -z "$BAT" ] && AVISOS+=("No hay batería: no se puede medir el consumo.")

ahora_ms; T0=$REPLY
N=0
while :; do
    ahora_ms; muestra $((REPLY - T0)); N=$((N + 1))
    [ "$UNA" = 1 ] && break
    [ $((N * INTERVALO)) -gt "$DURACION" ] && break
    # Espera hasta la siguiente marca, sin acumular el retraso de cada muestra.
    ahora_ms
    espera=$(( T0 + N * INTERVALO * 1000 - REPLY ))
    if [ "$espera" -gt 0 ]; then
        sleep "$((espera / 1000)).$(printf '%03d' $((espera % 1000)))"
    fi
done

[ "$AC_VISTO" = 1 ] && AVISOS+=("El cargador estuvo conectado: la medición de consumo no vale.")
[ "$SIN_POTENCIA" = 1 ] && AVISOS+=("Alguna muestra no tiene potencia legible.")
[ "$RTX_DESPIERTA" = 1 ] && AVISOS+=("La RTX estuvo en el bus fuera de D3cold.")
[ "$PERFIL_CAMBIA" = 1 ] && AVISOS+=("platform_profile cambió durante la medición.")

kv muestras "$N"
L=""
for a in "${AVISOS[@]}"; do jstr "$a"; L+=",$REPLY"; done
kv avisos "[${L#,}]"
if [ "${#AVISOS[@]}" -eq 0 ]; then kv valida true; else kv valida false; fi

printf '{%s}\n' "${J#,}" > "$OUT/contexto.json"

echo "Medición terminada: $N muestra(s) en $OUT"
for a in "${AVISOS[@]}"; do echo "AVISO: $a"; done
exit 0
