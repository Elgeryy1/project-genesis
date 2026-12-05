#!/usr/bin/env bash
# =============================================================================
# run-fake-tree.sh — Prueba de measure-idle.sh sobre un árbol falso.
#
# Monta en una carpeta temporal un sysfs, un procfs y un /etc mínimos con la
# forma de un GA403WP (valores ficticios) y comprueba:
#   - que termina bien y escribe muestras.csv y contexto.json (JSON válido);
#   - el número de muestras, la potencia por power_now y por corriente × tensión,
#     la memoria usada, el estado de la RTX y Secure Boot;
#   - los avisos de validez (cargador conectado, RTX en D0, sin batería);
#   - que rechaza opciones malas y una carpeta de salida ya usada;
#   - que no aparecen números de serie ni campos privados de os-release;
#   - que no ha modificado ni un byte del árbol falso (solo lectura).
#
# No lee ni toca el sistema real. Funciona en Linux y en Git Bash (Windows).
# Uso: bash tools/benchmarks/linux/tests/run-fake-tree.sh
# =============================================================================
set -u
export LC_ALL=C

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="$HERE/../measure-idle.sh"

PY=""
for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)' >/dev/null 2>&1; then
        PY=$c; break
    fi
done

T=$(mktemp -d) || { echo "No se puede crear la carpeta temporal" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

FALLOS=0
ok()    { printf 'OK     %s\n' "$1"; }
falla() { printf 'FALLA  %s\n' "$1"; FALLOS=$((FALLOS + 1)); }

w() {
    local f=$1; shift
    mkdir -p "$(dirname "$f")"
    printf '%s\n' "$@" > "$f"
}

# arbol RAIZ AC RTX_ESTADO MODO_POTENCIA: crea un árbol completo.
#   MODO_POTENCIA = power_now | corriente | ninguna
arbol() {
    local R=$1 ac=$2 rtx=$3 modo=$4
    local S="$R/sys" P="$R/proc" E="$R/etc"
    w "$S/class/dmi/id/product_serial" "SERIE-SECRETA-123456"
    if [ "$modo" != ninguna ]; then
        w "$S/class/power_supply/BAT0/type" "Battery"
        w "$S/class/power_supply/BAT0/capacity" "80"
        w "$S/class/power_supply/BAT0/energy_now" "53360000"
        w "$S/class/power_supply/BAT0/energy_full" "66700000"
        w "$S/class/power_supply/BAT0/energy_full_design" "73000000"
        w "$S/class/power_supply/BAT0/cycle_count" "41"
        w "$S/class/power_supply/BAT0/serial_number" "BATSERIE999"
        if [ "$modo" = power_now ]; then
            w "$S/class/power_supply/BAT0/power_now" "7520000"
        else
            w "$S/class/power_supply/BAT0/current_now" "470000"
            w "$S/class/power_supply/BAT0/voltage_now" "16000000"
        fi
    fi
    w "$S/class/power_supply/ACAD/type" "Mains"
    w "$S/class/power_supply/ACAD/online" "$ac"
    if [ "$rtx" != fuera ]; then
        w "$S/bus/pci/devices/0000:65:00.0/vendor" "0x1002"
        w "$S/bus/pci/devices/0000:65:00.0/class" "0x030000"
        w "$S/bus/pci/devices/0000:01:00.0/vendor" "0x10de"
        w "$S/bus/pci/devices/0000:01:00.0/class" "0x030000"
        w "$S/bus/pci/devices/0000:01:00.0/power_state" "$rtx"
        w "$S/bus/pci/devices/0000:01:00.0/power/runtime_status" "suspended"
        w "$S/bus/pci/devices/0000:01:00.0/config" "NO-LEER-CONFIG"
    fi
    w "$S/class/firmware-attributes/asus-armoury/attributes/dgpu_disable/current_value" "1"
    w "$S/class/backlight/amdgpu_bl1/brightness" "120"
    w "$S/class/backlight/amdgpu_bl1/max_brightness" "255"
    w "$S/firmware/acpi/platform_profile" "balanced"
    w "$S/firmware/acpi/platform_profile_choices" "quiet balanced performance"
    w "$S/devices/system/cpu/cpu0/cpufreq/energy_performance_preference" "balance_power"
    w "$S/devices/system/cpu/cpu0/cpufreq/scaling_driver" "amd-pstate-epp"
    w "$S/devices/system/cpu/cpu0/cpufreq/scaling_governor" "powersave"
    w "$S/devices/system/cpu/amd_pstate/status" "active"
    w "$S/power/mem_sleep" "[s2idle]"
    w "$S/power/suspend_stats/success" "4"
    w "$S/power/suspend_stats/fail" "0"
    w "$S/kernel/security/lockdown" "none [integrity] confidentiality"
    w "$S/kernel/security/lsm" "lockdown,capability,landlock,yama,apparmor"
    mkdir -p "$S/firmware/efi/efivars"
    printf '\007\000\000\000\001' > "$S/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
    w "$P/stat" \
        "cpu  1000 10 500 80000 200 30 20 0 0 0" \
        "cpu0 100 1 50 8000 20 3 2 0 0 0" \
        "intr 123456 0 9 0" \
        "ctxt 654321" \
        "btime 1764800000"
    w "$P/meminfo" \
        "MemTotal:       32000000 kB" \
        "MemFree:        30000000 kB" \
        "MemAvailable:   31000000 kB"
    w "$P/sys/kernel/osrelease" "7.0.0-15-generic"
    w "$P/uptime" "312.50 3600.00"
    w "$E/os-release" \
        'PRETTY_NAME="Ubuntu 26.04 LTS"' \
        'NAME="Ubuntu"' \
        'VERSION_ID="26.04"' \
        'ID=ubuntu' \
        'HOME_URL="https://usuario-secreto.example/"'
}

huella() {
    (cd "$1" && find sys proc etc -print 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
        if [ -f "$f" ]; then printf 'F %s %s\n' "$f" "$(cksum < "$f")"
        else printf 'D %s\n' "$f"; fi
    done)
}

# ejecuta RAIZ SALIDA ARGS...: ejecuta el script contra el árbol; RC en $RC.
ejecuta() {
    local R=$1 O=$2; shift 2
    GENESIS_SYSFS_ROOT="$R/sys" GENESIS_PROC_ROOT="$R/proc" GENESIS_ETC_ROOT="$R/etc" \
        bash "$SCRIPT" -o "$O" "$@" > "$R.stdout" 2> "$R.stderr"
    RC=$?
}

# py JSON CSV CASO: comprobaciones estructuradas con Python.
py() {
    if [ -z "$PY" ]; then falla "no hay Python 3 para validar la salida"; return; fi
    PYTHONIOENCODING=utf-8 "$PY" -I - "$@" <<'PYEOF'
import csv, json, sys
sys.stdout.reconfigure(encoding="utf-8")
ctx_path, csv_path, caso = sys.argv[1:4]
fallos = 0
def comprueba(c, m):
    global fallos
    print(("OK     " if c else "FALLA  ") + f"[{caso}] {m}")
    if not c:
        fallos += 1
try:
    ctx = json.load(open(ctx_path, encoding="utf-8"))
    comprueba(True, "contexto.json es JSON válido")
except Exception as e:
    comprueba(False, f"contexto.json no es JSON válido: {e}")
    sys.exit(1)
filas = list(csv.DictReader(open(csv_path, encoding="utf-8")))
if caso == "base":
    comprueba(len(filas) == 3 and ctx["muestras"] == 3, "3 muestras con -d 2 -i 1")
    comprueba(all(f["potencia_mw"] == "7520" and f["fuente_potencia"] == "power_now" for f in filas), "potencia por power_now en mW")
    comprueba(filas[0]["mem_usada_kib"] == "1000000", "memoria usada = MemTotal − MemAvailable")
    comprueba(filas[0]["cpu_total"] == "81760" and filas[0]["cpu_inactiva"] == "80200", "contadores de CPU de /proc/stat")
    comprueba(filas[0]["interrupciones"] == "123456" and filas[0]["ctxt"] == "654321", "interrupciones y cambios de contexto")
    comprueba(filas[0]["rtx"] == "D3cold/suspended", "estado de la RTX sin despertarla")
    comprueba(filas[0]["ac"] == "0" and filas[0]["platform_profile"] == "balanced", "cargador y perfil")
    ts = [int(f["t_ms"]) for f in filas]
    comprueba(ts == sorted(ts) and ts[0] >= 0, "marcas de tiempo crecientes")
    comprueba(ctx["valida"] is True and ctx["avisos"] == [], "medición válida y sin avisos")
    comprueba(ctx["distro_id"] == "ubuntu" and ctx["distro_version"] == "26.04", "os-release")
    comprueba(ctx["kernel"] == "7.0.0-15-generic", "kernel")
    comprueba(ctx["secure_boot"] is True, "Secure Boot leído del quinto byte de la variable EFI")
    comprueba(ctx["lockdown"] == "none [integrity] confidentiality", "lockdown")
    comprueba(ctx["epp_cpu0"] == "balance_power" and ctx["amd_pstate"] == "active", "EPP y amd_pstate")
    comprueba(ctx["brillo"] == 120 and ctx["brillo_max"] == 255, "brillo")
    comprueba(ctx["dgpu_disable"] == 1 and ctx["rtx_inicial"] == "D3cold/suspended", "dgpu_disable y RTX")
    comprueba(ctx["bateria_energia_llena_uwh"] == 66700000, "energía llena de la batería")
    comprueba(ctx["suspensiones_fallidas"] == 0, "estadísticas de suspensión")
    comprueba(ctx["modo_prueba"] is True and ctx["systemd_analyze"] is None, "modo prueba sin órdenes externas")
    comprueba(ctx["etiqueta"] == "ubuntu-r1", "etiqueta")
elif caso == "invalida":
    comprueba(len(filas) == 1 and ctx["muestras"] == 1, "una muestra con -n")
    comprueba(filas[0]["potencia_mw"] == "7520" and filas[0]["fuente_potencia"] == "current_x_voltage", "potencia por corriente × tensión")
    comprueba(filas[0]["rtx"] == "D0/suspended", "RTX en D0")
    comprueba(ctx["valida"] is False, "medición marcada como no válida")
    comprueba(any("cargador" in a for a in ctx["avisos"]), "aviso de cargador conectado")
    comprueba(any("RTX" in a for a in ctx["avisos"]), "aviso de RTX en el bus")
elif caso == "sinbateria":
    comprueba(filas[0]["potencia_mw"] == "" and filas[0]["rtx"] == "fuera_del_bus", "sin potencia y RTX fuera del bus")
    comprueba(ctx["valida"] is False and any("batería" in a for a in ctx["avisos"]), "aviso de batería ausente")
    comprueba(ctx["bateria_energia_llena_uwh"] is None and ctx["dgpu_disable"] == 1, "nulos donde no hay datos")
sys.exit(1 if fallos else 0)
PYEOF
    [ $? -eq 0 ] || FALLOS=$((FALLOS + 1))
}

if bash -n "$SCRIPT"; then ok "bash -n measure-idle.sh"; else falla "bash -n measure-idle.sh"; fi

# --- Caso base: batería con power_now, sin cargador, RTX en D3cold ----------
A="$T/a"; arbol "$A" 0 D3cold power_now
ANTES=$(huella "$A")
ejecuta "$A" "$T/sal-a" -d 2 -i 1 -e ubuntu-r1
[ "$RC" -eq 0 ] && ok "[base] termina con código 0" || { falla "[base] código $RC"; cat "$A.stderr"; }
[ -s "$A.stderr" ] && falla "[base] escribe en stderr: $(head -c 300 "$A.stderr")" || ok "[base] sin mensajes en stderr"
py "$T/sal-a/contexto.json" "$T/sal-a/muestras.csv" base
DESPUES=$(huella "$A")
if [ "$ANTES" = "$DESPUES" ]; then ok "[base] el árbol falso no ha cambiado (solo lectura)"; else falla "[base] el árbol falso ha cambiado"; fi
for secreto in SERIE-SECRETA BATSERIE999 usuario-secreto NO-LEER-CONFIG; do
    if grep -q -- "$secreto" "$T/sal-a"/* 2>/dev/null; then falla "[base] la salida contiene «$secreto»"; else ok "[base] la salida no contiene «$secreto»"; fi
done

# --- Carpeta de salida ya usada --------------------------------------------
ejecuta "$A" "$T/sal-a" -n
[ "$RC" -eq 2 ] && ok "rechaza una carpeta de salida que no está vacía" || falla "carpeta usada: código $RC"

# --- Opciones malas ---------------------------------------------------------
for args in "-i 0" "-d abc" "-e mal/etiqueta" "-x"; do
    # shellcheck disable=SC2086
    ejecuta "$A" "$T/sal-mala" $args
    [ "$RC" -eq 2 ] && ok "rechaza «$args»" || falla "«$args»: código $RC"
done
[ -e "$T/sal-mala" ] && falla "crea la carpeta de salida con opciones malas" || ok "no crea nada con opciones malas"

# --- Cargador conectado, RTX en D0, potencia por corriente × tensión --------
B="$T/b"; arbol "$B" 1 D0 corriente
ejecuta "$B" "$T/sal-b" -n
[ "$RC" -eq 0 ] && ok "[invalida] termina con código 0" || falla "[invalida] código $RC"
grep -q "AVISO: El cargador" "$B.stdout" && ok "[invalida] avisa por pantalla" || falla "[invalida] no avisa por pantalla"
py "$T/sal-b/contexto.json" "$T/sal-b/muestras.csv" invalida

# --- Sin batería y RTX fuera del bus ----------------------------------------
C="$T/c"; arbol "$C" 0 fuera ninguna
ejecuta "$C" "$T/sal-c" -n
[ "$RC" -eq 0 ] && ok "[sinbateria] termina con código 0" || falla "[sinbateria] código $RC"
py "$T/sal-c/contexto.json" "$T/sal-c/muestras.csv" sinbateria

# --- La salida la entiende os_compare.py ------------------------------------
if [ -n "$PY" ]; then
    R=$("$PY" -I "$HERE/../../os_compare.py" reposo --descarte 0 --formato json "$T/sal-a" 2>&1)
    if printf '%s' "$R" | "$PY" -I -c 'import json,sys; d=json.load(sys.stdin); p=d["pasadas"][0]; sys.exit(0 if p["potencia_mw"]==7520 and p["valida"] and p["distro"]=="ubuntu" else 1)'; then
        ok "os_compare.py lee la salida de measure-idle.sh"
    else
        falla "os_compare.py no entiende la salida: $(printf '%s' "$R" | head -c 300)"
    fi
fi

echo
if [ "$FALLOS" -eq 0 ]; then
    echo "RESULTADO: todas las comprobaciones pasan."
    exit 0
fi
echo "RESULTADO: $FALLOS comprobación(es) fallan."
exit 1
