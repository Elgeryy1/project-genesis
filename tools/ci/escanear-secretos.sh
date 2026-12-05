#!/usr/bin/env bash
# =============================================================================
# escanear-secretos.sh — Busca secretos y datos personales en lo que se va a
# subir (Project Genesis: el repositorio es público).
#
# Revisa el diff contra HEAD y los ficheros nuevos sin ignorar. Patrones
# genéricos: tokens de GitHub, OpenAI, AWS, Slack y Google, claves privadas,
# correos (salvo los de noreply y ejemplos), direcciones MAC y rutas de usuario.
#
# Patrones propios del equipo (números de serie, nombres de usuario...): un
# fichero con una expresión regular por línea, FUERA del repositorio público,
# en $GENESIS_PATRONES_PRIVADOS (por defecto .git/genesis-patrones-privados).
#
# Uso: tools/ci/escanear-secretos.sh [RAIZ_DEL_REPO]   → 0 limpio, 1 hallazgos
# =============================================================================
set -uo pipefail
cd "${1:-$(git rev-parse --show-toplevel)}" || exit 2
PRIV=${GENESIS_PATRONES_PRIVADOS:-$(git rev-parse --git-dir)/genesis-patrones-privados}
# El propio escáner (contiene los patrones) no se revisa.
YO=':!tools/ci/escanear-secretos.sh'
D=$( { git diff HEAD -- . "$YO"; git ls-files --others --exclude-standard -z -- . "$YO" | xargs -0 -r cat; } 2>/dev/null )
fallo=0
revisar() {
    local nombre=$1 patron=$2 excluir=${3:-'^$'} r
    r=$(grep -nE -- "$patron" <<<"$D" | grep -vE -- "$excluir" | head -5)
    if [ -n "$r" ]; then echo "== $nombre"; cut -c1-160 <<<"$r"; fallo=1; fi
}
revisar tokens 'ghp_[A-Za-z0-9]{20,}|github_pat_|sk-[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|xox[bp]-[0-9]|BEGIN [A-Z ]*PRIVATE KEY|AIza[0-9A-Za-z_-]{30}'
revisar correos '[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9-]+\.[A-Za-z.]{2,}' 'noreply|example\.(com|org)|@openssh\.com|getty@|@redhat\.com|@gmail\.com>?, https|lkml|patchew'
revisar mac '([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}' '00:00:00:00:00:0|AA:BB:CC:DD:EE:FF'
revisar rutas-de-usuario '/home/[a-z][a-z0-9_-]*/|C:\\+Users\\+[A-Za-z]' '/home/genesis|/home/navegador|Users\\+genesis|Users\\+Public|Users\\+<'
if [ -r "$PRIV" ]; then
    while IFS= read -r p; do
        [ -n "$p" ] && [ "${p#\#}" = "$p" ] && revisar "patrón privado" "$p"
    done < "$PRIV"
fi
[ "$fallo" = 0 ] && echo "escaneo de secretos: limpio"
exit "$fallo"
