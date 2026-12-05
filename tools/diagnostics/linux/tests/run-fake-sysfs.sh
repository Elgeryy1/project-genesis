#!/usr/bin/env bash
# =============================================================================
# run-fake-sysfs.sh — Prueba de genesis-inventory.sh sobre un árbol falso.
#
# Monta en una carpeta temporal un sysfs, un procfs, un /etc y un /boot
# mínimos con la forma de un GA403WP (los identificadores PCI y los valores son
# ficticios), ejecuta el inventario con GENESIS_SYSFS_ROOT y GENESIS_PROC_ROOT
# apuntando allí y comprueba:
#   - que termina bien y escribe inventory.json (JSON válido) e inventory.md;
#   - que detecta lo esperado (RTX en D3cold, grupo IOMMU aislado, modo estricto,
#     claves del perfil presentes y ausentes, batería, curvas…);
#   - que no aparecen números de serie, UUID, MAC ni rutas de usuario;
#   - que no ha modificado ni un byte del árbol falso (solo lectura).
#
# No lee ni toca el sistema real. Funciona en Linux y en Git Bash (Windows).
# Uso: bash tools/diagnostics/linux/tests/run-fake-sysfs.sh
# Con GENESIS_TEST_KEEP=<carpeta> copia allí inventory.json e inventory.md.
# =============================================================================
set -u
export LC_ALL=C

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="$HERE/../genesis-inventory.sh"
PROFILE="$HERE/../../../../configs/hardware/ga403wp.json"

PY=""
for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)' >/dev/null 2>&1; then
        PY=$c; break
    fi
done

T=$(mktemp -d) || { echo "No se puede crear la carpeta temporal" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
S="$T/sys"; P="$T/proc"; E="$T/etc"; B="$T/boot"; OUT="$T/salida"

FALLOS=0
ok()    { printf 'OK     %s\n' "$1"; }
falla() { printf 'FALLA  %s\n' "$1"; FALLOS=$((FALLOS + 1)); }

# w RUTA CONTENIDO...: crea el fichero con el contenido (una línea por argumento).
w() {
    local f=$1; shift
    mkdir -p "$(dirname "$f")"
    printf '%s\n' "$@" > "$f"
}

# Enlace simbólico si el sistema lo permite (en Git Bash, enlaces nativos).
# Si no se puede, el script usa sus alternativas sin enlaces (uevent, búsqueda).
lnk() {
    MSYS=winsymlinks:nativestrict ln -s "$1" "$2" 2>/dev/null || true
}

# --- DMI ------------------------------------------------------------------
w "$S/class/dmi/id/sys_vendor" "ASUSTeK COMPUTER INC."
w "$S/class/dmi/id/product_name" "ROG Zephyrus G14 GA403WP_GA403WP"
w "$S/class/dmi/id/board_name" "GA403WP"
w "$S/class/dmi/id/bios_version" "GA403WP.312"
w "$S/class/dmi/id/bios_date" "10/01/2025"
w "$S/class/dmi/id/product_serial" "SERIE-SECRETA-123456"
w "$S/class/dmi/id/board_serial" "SERIE-SECRETA-123456"
w "$S/class/dmi/id/product_uuid" "11111111-2222-3333-4444-555555555555"

# --- /etc, /proc, /boot -----------------------------------------------------
w "$E/os-release" 'NAME="Ubuntu"' 'VERSION_ID="26.04"' 'PRETTY_NAME="Ubuntu 26.04 LTS"' 'VERSION_CODENAME=resolute'
w "$P/meminfo" "MemTotal:       32000000 kB" "MemFree:        20000000 kB"
w "$P/cpuinfo" "processor	: 0" "model name	: AMD Ryzen AI 9 HX 370 w/ Radeon 890M" "flags		: fpu vme svm npt" "" \
               "processor	: 1" "model name	: AMD Ryzen AI 9 HX 370 w/ Radeon 890M" "flags		: fpu vme svm npt"
w "$P/sys/kernel/osrelease" "7.0.0-15-generic"
w "$P/sys/kernel/version" "#15-Ubuntu SMP PREEMPT_DYNAMIC"
w "$P/sys/kernel/tainted" "0"
w "$P/cmdline" "BOOT_IMAGE=/boot/vmlinuz-7.0.0-15-generic root=UUID=0a1b2c3d-1111-2222-3333-444455556666 ro quiet amd_iommu=on iommu.strict=1 vfio-pci.ids=10de:2d58,10de:22eb mem_sleep_default=s2idle"
w "$P/modules" \
  "asus_nb_wmi 32768 0 - Live 0x0000000000000000" \
  "asus_wmi 98304 1 asus_nb_wmi, Live 0x0000000000000000" \
  "asus_armoury 40960 0 - Live 0x0000000000000000" \
  "vfio_pci 16384 0 - Live 0x0000000000000000" \
  "vfio 65536 3 vfio_pci,vfio_pci_core,vfio_iommu_type1, Live 0x0000000000000000" \
  "kvm_amd 200704 0 - Live 0x0000000000000000" \
  "ext4 1000000 1 - Live 0x0000000000000000"
w "$P/bus/input/devices" \
  "I: Bus=0019 Vendor=0000 Product=0000 Version=0000" \
  'N: Name="Asus WMI hotkeys"' \
  "P: Phys=asus-nb-wmi/input0" \
  "S: Sysfs=/devices/platform/asus-nb-wmi/input/input12" \
  "U: Uniq=" \
  "H: Handlers=rfkill kbd event10" \
  "B: EV=100013" \
  "" \
  "I: Bus=0003 Vendor=0b05 Product=19b6 Version=0110" \
  'N: Name="ASUSTeK Computer Inc. N-KEY Device"' \
  "P: Phys=usb-0000:65:00.4-3/input0" \
  "S: Sysfs=/devices/pci0000:00/usb1/1-3/input/input5" \
  "U: Uniq=AA:BB:CC:DD:EE:FF" \
  "H: Handlers=sysrq kbd event5" \
  "B: EV=120013" \
  "" \
  "I: Bus=0011 Vendor=0001 Product=0001 Version=ab41" \
  'N: Name="AT Translated Set 2 keyboard"' \
  "P: Phys=isa0060/serio0/input0" \
  "H: Handlers=kbd event2" \
  ""
w "$P/mounts" "/dev/sda2 / ext4 rw,relatime 0 0" "/dev/sda1 /boot/efi vfat rw 0 0" "/dev/sdb1 /media/usuario-secreto/DATOS exfat rw 0 0"
w "$B/config-7.0.0-15-generic" "CONFIG_ASUS_WMI=m" "CONFIG_ASUS_NB_WMI=m" "CONFIG_ASUS_ARMOURY=m" "CONFIG_ASUS_WMI_DEPRECATED_ATTRS=y" \
  "CONFIG_VFIO_PCI=m" "CONFIG_AMD_IOMMU=y" "# CONFIG_IOMMU_DEFAULT_DMA_STRICT is not set" "CONFIG_IOMMU_DEFAULT_DMA_LAZY=y" "CONFIG_OTRA=y"

# --- Secure Boot ------------------------------------------------------------
G="8be4df61-93ca-11d2-aa0d-00e098032b8c"
mkdir -p "$S/firmware/efi/efivars"
printf '\006\000\000\000\001' > "$S/firmware/efi/efivars/SecureBoot-$G"
printf '\006\000\000\000\000' > "$S/firmware/efi/efivars/SetupMode-$G"
w "$S/kernel/security/lockdown" "[none] integrity confidentiality"
w "$S/module/module/parameters/sig_enforce" "Y"

# --- PCI (identificadores ficticios) ----------------------------------------
pci() { # BDF clase vendor device driver power_state runtime_status boot_vga
    local d="$S/bus/pci/devices/$1"
    w "$d/class" "$2"; w "$d/vendor" "$3"; w "$d/device" "$4"
    w "$d/uevent" "DRIVER=$5" "PCI_SLOT_NAME=$1"
    w "$d/power_state" "$6"; w "$d/power/runtime_status" "$7"; w "$d/power/control" "auto"
    w "$d/d3cold_allowed" "1"; w "$d/boot_vga" "$8"; w "$d/subsystem_vendor" "0x1043"; w "$d/subsystem_device" "0x3b44"
    w "$d/config" "NO-LEER-CONFIG"
}
pci 0000:00:00.0 0x060000 0x1022 0x1507 "" D0 active 0
pci 0000:00:01.1 0x060400 0x1022 0x1509 pcieport D0 active 0
pci 0000:01:00.0 0x030000 0x10de 0x2d58 vfio-pci D3cold suspended 0
pci 0000:01:00.1 0x040300 0x10de 0x22eb vfio-pci D3cold suspended 0
pci 0000:65:00.0 0x030000 0x1002 0x150e amdgpu D0 active 1
w "$S/bus/pci/devices/0000:01:00.0/reset_method" "flr bus"
mkdir -p "$S/bus/drivers/vfio-pci"
lnk "../../../bus/drivers/vfio-pci" "$S/bus/pci/devices/0000:01:00.0/driver"

grp() { # id tipo BDF...
    local g="$S/kernel/iommu_groups/$1" b; shift
    w "$g/type" "$1"; shift
    for b in "$@"; do mkdir -p "$g/devices/$b"; done
}
grp 0 DMA 0000:00:00.0
grp 2 DMA 0000:00:01.1
grp 12 DMA 0000:01:00.0 0000:01:00.1
grp 13 DMA 0000:65:00.0
mkdir -p "$S/class/iommu/ivhd0"
w "$S/bus/thunderbolt/devices/domain0/iommu_dma_protection" "1"

# --- ASUS -------------------------------------------------------------------
A="$S/devices/platform/asus-nb-wmi"
w "$A/throttle_thermal_policy" "0"
w "$A/dgpu_disable" "0"
w "$A/gpu_mux_mode" "1"
w "$A/panel_od" "0"
w "$A/uevent" "DRIVER=asus-nb-wmi"
w "$A/modalias" "platform:asus-nb-wmi"
mkdir -p "$A/hwmon/hwmon3"
w "$A/hwmon/hwmon3/name" "asus"

R="$S/class/firmware-attributes/asus-armoury/attributes"
w "$R/pending_reboot" "0"
w "$R/dgpu_disable/current_value" "0"; w "$R/dgpu_disable/possible_values" "0;1"; w "$R/dgpu_disable/type" "enumeration"
w "$R/gpu_mux_mode/current_value" "1"; w "$R/gpu_mux_mode/possible_values" "0;1"; w "$R/gpu_mux_mode/type" "enumeration"
w "$R/dgpu_power_state/current_value" "0"
: > "$R/dgpu_power_state/display_name"   # fichero vacío
# Atributo entero solo para ejercitar min/max (en el GA403WP real no aparece).
w "$R/ppt_pl1_spl/current_value" "45"; w "$R/ppt_pl1_spl/min_value" "15"; w "$R/ppt_pl1_spl/max_value" "80"; w "$R/ppt_pl1_spl/type" "integer"

w "$S/firmware/acpi/platform_profile" "balanced"
w "$S/firmware/acpi/platform_profile_choices" "quiet balanced performance"
w "$S/class/platform-profile/platform-profile-0/name" "asus-wmi"
w "$S/class/platform-profile/platform-profile-0/profile" "balanced"
w "$S/class/platform-profile/platform-profile-0/choices" "quiet balanced performance"

# --- hwmon ------------------------------------------------------------------
H="$S/class/hwmon"
w "$H/hwmon3/name" "asus"
w "$H/hwmon3/fan1_input" "2400"; w "$H/hwmon3/fan2_input" "2300"; w "$H/hwmon3/fan3_input" "0"; w "$H/hwmon3/pwm1_enable" "2"
w "$H/hwmon1/name" "k10temp"; w "$H/hwmon1/temp1_input" "45125"; w "$H/hwmon1/temp1_label" "Tctl"
w "$H/hwmon7/name" "nvme"; w "$H/hwmon7/temp1_input" "39850"
w "$H/hwmon5/name" "asus_custom_fan_curve"
for n in 1 2 3; do
    w "$H/hwmon5/pwm${n}_enable" "2"
    t=30
    for m in 1 2 3 4 5 6 7 8; do
        w "$H/hwmon5/pwm${n}_auto_point${m}_temp" "$t"
        w "$H/hwmon5/pwm${n}_auto_point${m}_pwm" "$(( (m - 1) * 30 + n ))"
        t=$((t + 10))
    done
done

# --- Batería y alimentación -------------------------------------------------
BT="$S/class/power_supply/BAT1"
w "$BT/type" "Battery"; w "$BT/status" "Discharging"; w "$BT/present" "1"; w "$BT/capacity" "87"
w "$BT/energy_now" "58000000"; w "$BT/energy_full" "64000000"; w "$BT/energy_full_design" "73000000"
w "$BT/charge_control_end_threshold" "80"; w "$BT/cycle_count" "42"; w "$BT/power_now" "9500000"
w "$BT/voltage_now" "16200000"; w "$BT/manufacturer" "ASUSTeK"; w "$BT/model_name" "A32-FICTICIO"
w "$BT/serial_number" "BATSERIE999"
w "$S/class/power_supply/ACAD/type" "Mains"; w "$S/class/power_supply/ACAD/online" "0"

w "$S/class/leds/asus::kbd_backlight/brightness" "2"
w "$S/class/leds/asus::kbd_backlight/max_brightness" "3"
w "$S/class/leds/input2::capslock/brightness" "0"

U="$S/bus/usb/devices/1-3"
w "$U/idVendor" "0b05"; w "$U/idProduct" "19b6"; w "$U/product" "N-KEY Device"; w "$U/manufacturer" "ASUSTeK Computer Inc."
w "$U/serial" "USBSERIE777"
w "$S/bus/usb/devices/1-4/idVendor" "8087"; w "$S/bus/usb/devices/1-4/idProduct" "0033"

Z="$S/class/powercap/intel-rapl:0"
w "$Z/name" "package-0"; w "$Z/enabled" "1"; w "$Z/energy_uj" "123456789"
w "$Z/constraint_0_name" "long_term"; w "$Z/constraint_0_power_limit_uw" "54000000"

w "$S/power/mem_sleep" "[s2idle]"
w "$S/power/state" "freeze mem disk"
w "$S/power/suspend_stats/success" "3"; w "$S/power/suspend_stats/fail" "0"; w "$S/power/suspend_stats/last_hw_sleep" "0"

w "$S/module/kvm_amd/parameters/nested" "1"; w "$S/module/kvm_amd/parameters/npt" "1"; w "$S/module/kvm_amd/parameters/avic" "0"
w "$S/module/vfio_pci/parameters/ids" "10de:2d58,10de:22eb"
w "$S/module/vfio_iommu_type1/parameters/allow_unsafe_interrupts" "N"
w "$S/class/misc/kvm/dev" "10:232"

w "$S/class/block/sda2/partition" "2"
w "$S/class/block/sda/removable" "0"
w "$S/class/block/sda/device/model" "SSD EXTERNO FICTICIO"

# --- Huella del árbol antes de ejecutar -------------------------------------
huella() {
    (cd "$T" && find sys proc etc boot -print 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
        if [ -L "$f" ]; then printf 'L %s -> %s\n' "$f" "$(readlink "$f")"
        elif [ -f "$f" ]; then printf 'F %s %s\n' "$f" "$(cksum < "$f")"
        else printf 'D %s\n' "$f"; fi
    done)
}
ANTES=$(huella)

# --- Ejecución --------------------------------------------------------------
if bash -n "$SCRIPT"; then ok "bash -n genesis-inventory.sh"; else falla "bash -n genesis-inventory.sh"; fi

GENESIS_SYSFS_ROOT="$S" GENESIS_PROC_ROOT="$P" GENESIS_ETC_ROOT="$E" GENESIS_BOOT_ROOT="$B" \
    bash "$SCRIPT" -p "$PROFILE" -o "$OUT" > "$T/stdout.txt" 2> "$T/stderr.txt"
RC=$?
if [ "$RC" -eq 0 ]; then ok "el inventario termina con código 0"; else falla "el inventario termina con código $RC"; cat "$T/stderr.txt"; fi
if [ -s "$T/stderr.txt" ]; then falla "el inventario escribe en stderr: $(head -c 300 "$T/stderr.txt")"; else ok "sin mensajes en stderr"; fi
[ -s "$OUT/inventory.json" ] && ok "existe inventory.json" || falla "falta inventory.json"
[ -s "$OUT/inventory.md" ] && ok "existe inventory.md" || falla "falta inventory.md"

DESPUES=$(huella)
if [ "$ANTES" = "$DESPUES" ]; then ok "el árbol falso no ha cambiado (solo lectura)"; else falla "el árbol falso ha cambiado"; diff <(printf '%s\n' "$ANTES") <(printf '%s\n' "$DESPUES") | head -20; fi

# --- Privacidad -------------------------------------------------------------
for secreto in SERIE-SECRETA BATSERIE999 USBSERIE777 0a1b2c3d-1111 11111111-2222 AA:BB:CC:DD:EE:FF usuario-secreto NO-LEER-CONFIG 39850; do
    if grep -q -- "$secreto" "$OUT/inventory.json" "$OUT/inventory.md" 2>/dev/null; then
        falla "la salida contiene «$secreto»"
    else
        ok "la salida no contiene «$secreto»"
    fi
done
if grep -q 'root=UUID=<oculto:[0-9a-f]\{8\}>' "$OUT/inventory.json"; then ok "el UUID de root= se sustituye por un hash corto"; else falla "root=UUID no se ha ocultado con hash"; fi

# --- Contenido (estructurado, con Python) -----------------------------------
if [ -z "$PY" ]; then
    falla "no hay Python 3 para validar el JSON"
else
    PYTHONIOENCODING=utf-8 "$PY" -I - "$OUT/inventory.json" "$PROFILE" <<'PYEOF'
import json, sys

with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
with open(sys.argv[2], encoding="utf-8") as f:
    perfil = json.load(f)

fallos = 0
def comprueba(cond, texto):
    global fallos
    print(("OK     " if cond else "FALLA  ") + texto)
    if not cond:
        fallos += 1

comprueba(True, "inventory.json es JSON válido")
comprueba(d["meta"]["readOnly"] is True and d["meta"]["testMode"] is True, "meta: readOnly y testMode")
secciones = ["system", "kernel", "cmdline", "secureBoot", "iommu", "gpu", "asusNbWmi", "asusArmoury",
             "platformProfile", "hwmon", "fanCurves", "battery", "keyboardLed", "asusInput", "rapl",
             "sleep", "modules", "profileKeys", "bootDisk", "lspci"]
for s in secciones:
    comprueba(s in d and not (isinstance(d[s], dict) and d[s].get("unavailable")), f"sección {s} disponible")

comprueba(d["system"]["dmi"]["board_name"] == "GA403WP", "DMI board_name")
comprueba("product_serial" not in d["system"]["dmi"], "DMI sin número de serie")
comprueba(d["system"]["svmFlag"] is True and d["system"]["kvmDevice"] is True, "svm y /dev/kvm")
comprueba(d["kernel"]["osrelease"] == "7.0.0-15-generic", "versión del kernel")
comprueba(d["kernel"]["config"].get("CONFIG_ASUS_ARMOURY") == "m", "configuración del kernel: ASUS_ARMOURY")
comprueba(d["kernel"]["config"].get("CONFIG_IOMMU_DEFAULT_DMA_STRICT") == "no", "configuración del kernel: opción no activada")
comprueba("iommu.strict=1" in d["cmdline"]["virtualizationFlags"], "cmdline: iommu.strict=1")
comprueba(d["secureBoot"]["secureBoot"] is True and d["secureBoot"]["setupMode"] is False, "Secure Boot activado, sin SetupMode")

io = d["iommu"]
comprueba(io["enabled"] is True and io["groupCount"] == 4, "IOMMU: 4 grupos")
comprueba(io["strict"] is True, "IOMMU: estricto")
comprueba(io["acsOverride"] is False, "IOMMU: sin ACS override")
comprueba(io["p1"]["gpuBdf"] == "0000:01:00.0" and io["p1"]["group"] == 12, "P1: RTX en el grupo 12")
comprueba(io["p1"]["isolated"] is True and io["p1"]["sameSlotFunctions"] == ["0000:01:00.1"], "P1: RTX aislada con su audio")
comprueba(io["p1"]["verdict"].startswith("sí"), "P1: veredicto positivo")
comprueba(io["thunderboltDmaProtection"].get("domain0") == 1, "protección DMA de Thunderbolt/USB4")
g12 = [g for g in io["groups"] if g["id"] == 12][0]
comprueba([x["driver"] for x in g12["devices"]] == ["vfio-pci", "vfio-pci"], "grupo 12: drivers vfio-pci")

gpu = d["gpu"]
comprueba(gpu["rtx"]["gpuBdf"] == "0000:01:00.0" and gpu["rtx"]["audioBdf"] == "0000:01:00.1", "GPU: BDF de la RTX y de su audio")
comprueba(gpu["rtx"]["gpu"]["powerState"] == "D3cold" and gpu["rtx"]["gpu"]["runtimeStatus"] == "suspended", "GPU: power_state y runtime_status")
comprueba(gpu["rtx"]["audio"]["powerState"] == "D3cold", "GPU: power_state del audio")
comprueba(len(gpu["displayDevices"]) == 2, "GPU: dos dispositivos de pantalla")
comprueba(gpu["armouryDgpuPowerState"] == 0, "GPU: dgpu_power_state de armoury")

nb = d["asusNbWmi"]
comprueba(nb["present"] and nb["attributes"]["gpu_mux_mode"] == 1, "asus-nb-wmi: gpu_mux_mode")
comprueba("uevent" not in nb["attributes"] and "modalias" not in nb["attributes"], "asus-nb-wmi: sin uevent ni modalias")
comprueba("Optimus" in nb["meanings"]["gpu_mux_mode"] and "Balanced" in nb["meanings"]["throttle_thermal_policy"], "asus-nb-wmi: valores legibles")

ar = d["asusArmoury"]
comprueba(ar["attributes"]["ppt_pl1_spl"] == {"current_value": 45, "max_value": 80, "min_value": 15, "type": "integer"}, "asus-armoury: current, min y max")
comprueba(ar["attributes"]["dgpu_disable"]["possible_values"] == "0;1", "asus-armoury: possible_values")
comprueba(ar["global"]["pending_reboot"] == 0, "asus-armoury: pending_reboot")
comprueba(ar["attributes"]["dgpu_power_state"]["display_name"] == "", "fichero vacío leído como cadena vacía")

comprueba(d["platformProfile"]["profile"] == "balanced" and "performance" in d["platformProfile"]["choices"], "platform_profile y choices")

hw = {h["name"]: h for h in d["hwmon"]["devices"]}
comprueba(set(hw) >= {"asus", "k10temp", "nvme", "asus_custom_fan_curve"}, "hwmon: nombres")
comprueba(hw["k10temp"]["values"]["temp1_input"] == 45125, "hwmon: k10temp leído (lista blanca)")
comprueba(hw["nvme"]["values"] is None and "temp1_input" in hw["nvme"]["files"], "hwmon: nvme listado sin leer valores")

fc = d["fanCurves"]
comprueba([f["fan"] for f in fc["fans"]] == ["cpu", "gpu", "mid"], "curvas: tres ventiladores")
comprueba(fc["fans"][2]["points"][0] == [30, 3] and fc["fans"][2]["points"][7] == [100, 213], "curvas: puntos del ventilador central")

bat = d["battery"]["batteries"][0]
comprueba(bat["capacity"] == 87 and bat["cycle_count"] == 42 and bat["charge_control_end_threshold"] == 80, "batería: capacity, cycle_count y umbral")
comprueba(bat["powerNowW"] == 9.5 and bat["healthPercent"] == 87.7, "batería: W y salud")
comprueba("serial_number" not in bat, "batería: sin número de serie")
comprueba(d["battery"]["supplies"][0]["online"] == 0, "cargador: online = 0")

comprueba(d["keyboardLed"]["leds"][0]["name"] == "asus::kbd_backlight" and d["keyboardLed"]["leds"][0]["maxBrightness"] == 3, "LED del teclado")
comprueba(len(d["keyboardLed"]["leds"]) == 1, "LED: solo los del teclado ASUS")

ai = d["asusInput"]
comprueba(sorted(x["name"] for x in ai["inputDevices"]) == ["ASUSTeK Computer Inc. N-KEY Device", "Asus WMI hotkeys"], "entrada: dispositivos ASUS")
comprueba(ai["slash0b05_19b6"] is True and len(ai["usbAsus"]) == 1, "USB 0b05:19b6")
comprueba(all("serial" not in u for u in ai["usbAsus"]), "USB: sin número de serie")

comprueba(d["rapl"]["present"] and d["rapl"]["zones"][0]["values"]["name"] == "package-0", "RAPL")
comprueba(d["sleep"]["memSleep"] == "[s2idle]", "mem_sleep")
mods = {m["name"] for m in d["modules"]["loaded"]}
comprueba({"asus_nb_wmi", "asus_wmi", "asus_armoury", "vfio_pci", "vfio", "kvm_amd"} <= mods and "ext4" not in mods, "módulos ASUS y vfio")
comprueba(d["modules"]["parameters"]["vfio_iommu_type1"]["allow_unsafe_interrupts"] == "N", "parámetro allow_unsafe_interrupts")

pk = d["profileKeys"]
estados = {k["key"]: k["status"] for k in pk["keys"]}
comprueba(set(estados) == set(perfil["sysfs"]), "perfil: todas las claves sysfs evaluadas, una por una")
esperado = {
    "platform_profile": "presente", "charge_limit": "presente", "battery_dir": "presente",
    "ac_online": "presente", "dgpu_disable": "presente", "gpu_mux_mode": "presente",
    "spl_w": "ausente", "sppt_w": "ausente", "fppt_w": "ausente",
    "nv_dynamic_boost_w": "ausente", "nv_temp_target_c": "ausente",
    "kbd_backlight": "presente", "hwmon_fan_curve_name": "presente",
    "hwmon_fan_rpm_name": "presente", "hwmon_cpu_temp_name": "presente",
    "fan_curve_temp_scale": "no aplicable",
}
for k, v in esperado.items():
    if k in estados:
        comprueba(estados[k] == v, f"perfil: {k} {v}")
comprueba(pk["boardMatches"] is True, "perfil: el modelo coincide con board_name")
comprueba(pk["summary"]["absent"] == 5, "perfil: resumen de ausentes")

comprueba(d["bootDisk"]["disk"] == "sda" and d["bootDisk"]["rootFsType"] == "ext4", "disco de arranque")
comprueba(d["lspci"]["ran"] is False, "lspci no se ejecuta en modo prueba")
sys.exit(1 if fallos else 0)
PYEOF
    [ $? -eq 0 ] || FALLOS=$((FALLOS + 1))
fi

for titulo in "## IOMMU y grupos (P1 / GPU-0)" "## Claves sysfs del perfil de hardware" "| spl_w |" "**ausente**" "D3cold"; do
    if grep -qF -- "$titulo" "$OUT/inventory.md"; then ok "inventory.md contiene «$titulo»"; else falla "inventory.md no contiene «$titulo»"; fi
done

if [ -n "${GENESIS_TEST_KEEP:-}" ]; then
    mkdir -p "$GENESIS_TEST_KEEP" && cp "$OUT"/inventory.* "$GENESIS_TEST_KEEP"/ && echo "Salida copiada en $GENESIS_TEST_KEEP"
fi

echo
if [ "$FALLOS" -eq 0 ]; then
    echo "RESULTADO: todas las comprobaciones pasan."
    exit 0
fi
echo "RESULTADO: $FALLOS comprobación(es) fallan."
exit 1
