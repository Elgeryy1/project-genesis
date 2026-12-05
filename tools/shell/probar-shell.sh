#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# probar-shell.sh — Prueba de genesis-shell y genesis-sesion sin pantalla (backend headless de
# wlroots) [SIMULADO]: un «Windows» falso que se apaga con el código 3.
# Comprueba que el shell arranca el lanzador y Windows, que se cierra cuando
# Windows se apaga y que sale con el código de Windows (lo que necesita
# genesis-sesion para decidir entre apagar el equipo o avisar de un error).
# No toca la sesión gráfica real: todo va en un XDG_RUNTIME_DIR temporal.
set -uo pipefail
command -v sway >/dev/null || { echo "probar-shell: falta sway (se omite)"; exit 0; }
SHELL_BIN=${1:-$(dirname "$0")/genesis-shell}
T=$(mktemp -d); chmod 700 "$T"
trap 'pkill -f "$T/lanzador" 2>/dev/null; rm -rf "$T"' EXIT
cat > "$T/windows" <<'F'
#!/bin/sh
echo "genesis-windows (falso): modo de gráficos: virtual"
sleep 2
exit 3
F
cat > "$T/lanzador" <<F
#!/bin/sh
echo "\$*" > "$T/lanzador-args"
exec sleep 60
F
chmod +x "$T/windows" "$T/lanzador"
fallos=0
comprobar() {   # comprobar DESCRIPCIÓN ORDEN...
    local d=$1; shift
    if "$@"; then echo "[OK ] $d"; else echo "[FALLO] $d"; fallos=$((fallos + 1)); fi
}
t0=$(date +%s)
env -u WAYLAND_DISPLAY -u DISPLAY -u SWAYSOCK XDG_RUNTIME_DIR="$T" \
    WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
    GENESIS_SHELL_WINDOWS="$T/windows" GENESIS_SHELL_LANZADOR="$T/lanzador" \
    GENESIS_SHELL_LOG="$T/sesion.log" GENESIS_LOG_DIR="$T/registros" \
    timeout 60 "$SHELL_BIN"
rc=$?
t=$(( $(date +%s) - t0 ))
comprobar "sale con el código de Windows (3), no con el de sway: $rc en ${t} s" test "$rc" = 3
comprobar "la salida de Windows va al registro de la sesión" grep -q 'modo de gráficos: virtual' "$T/sesion.log"
comprobar "arranca genesis-lanzador con el IPC del shell" grep -q -- "--shell-ipc $T/genesis-shell/ipc.sock" "$T/lanzador-args"
comprobar "se cierra solo cuando Windows se apaga (menos de 30 s)" test "$t" -lt 30

# genesis-sesion con genesis-shell: Windows se apaga bien (0) → «apagaría el
# equipo»; con error (3) → aviso y registros. El apagado real se sustituye.
SESION=$(dirname "$0")/../install/vm/genesis-sesion
sesion() {   # sesion CÓDIGO_DE_WINDOWS
    sed -i "s/^exit [0-9]*/exit $1/" "$T/windows"
    env -u WAYLAND_DISPLAY -u DISPLAY -u SWAYSOCK HOME="$T/casa" XDG_RUNTIME_DIR="$T" TERM=dumb \
        WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman GENESIS_VM_GPU_FORZADO=virtual \
        GENESIS_SHELL_WINDOWS="$T/windows" GENESIS_SHELL_LANZADOR="$T/lanzador" \
        GENESIS_SESION_SHELL="$SHELL_BIN" GENESIS_SESION_APAGAR="echo APAGARIA-EL-EQUIPO" \
        timeout 90 bash "$SESION" 2>&1
}
mkdir -p "$T/casa"
salida=$(sesion 0)
comprobar "genesis-sesion abre genesis-shell en modo virtual" grep -rq "compositor: genesis-shell" "$T/casa/.local/state/genesis"
comprobar "Windows apagado bien → genesis-sesion apagaría el equipo" grep -q APAGARIA-EL-EQUIPO <<< "$salida"
salida=$(sesion 3)
con_error() { [[ $salida == *"código 3"* && $salida != *APAGARIA* ]]; }
comprobar "Windows con error → aviso con el código y sin apagar" con_error
# Con ~/.genesis-sin-shell, cage. Uno falso delante en el PATH: nunca se
# arranca la VM de Windows de verdad.
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" > "%s/cage-args"\nexit 3\n' "$T" > "$T/bin/cage"; chmod +x "$T/bin/cage"
touch "$T/casa/.genesis-sin-shell"
PATH="$T/bin:$PATH" sesion 3 > /dev/null
comprobar "con ~/.genesis-sin-shell vuelve a cage" grep -q "genesis-windows" "$T/cage-args"
rm -f "$T/casa/.genesis-sin-shell"

if [ "$fallos" = 0 ]; then
    echo "probar-shell: todo bien [SIMULADO, backend headless]"
else
    echo "--- registro:"; tail -20 "$T/sesion.log"
fi
exit "$fallos"
