# shellcheck shell=bash
# =============================================================================
# lib-ssd.sh — Identidad del SSD externo ROG ESD-S1CL (Project Genesis).
# Lo cargan con «source» install-ubuntu-ssd.sh y preparar-primer-arranque.sh,
# dentro de WSL y con el disco conectado con «wsl --mount --bare».
#
# identificar_ssd: busca el disco por el GUID de su tabla GPT, cada partición
# por su PARTUUID y comprueba tamaños y que la 2 es NTFS. Deja DEV, P1..P4.
# Necesita que el script que lo carga defina parada().
# =============================================================================

PTUUID=86467aac-1553-4f7f-9e28-28eba76153b6
PU1=1844dc85-6b79-440b-bbfe-a286604cbabe
PU2=6be117c0-3be0-40c0-8552-f40fad2a69a6
PU3=21228084-b77c-4dca-88ed-842f86fa427a
PU4=2b7aca62-2e3e-4b99-8be8-b55c14f98f0b
SIZE3=$((1024 * 1024 * 1024))
SIZE4=$((152576 * 1024 * 1024))

identificar_ssd() {
    udevadm settle 2>/dev/null || true
    local cand
    mapfile -t cand < <(lsblk -dn -o NAME,PTUUID | awk -v p="$PTUUID" '$2==p {print "/dev/"$1}')
    [ "${#cand[@]}" -eq 1 ] || parada "esperaba un único disco con la tabla GPT $PTUUID y hay ${#cand[@]}."
    DEV=${cand[0]}
    echo "Disco: $DEV  $(lsblk -dn -o SIZE,MODEL "$DEV")"
    P1=$(_part_de "$PU1"); P2=$(_part_de "$PU2"); P3=$(_part_de "$PU3"); P4=$(_part_de "$PU4")
    [ "$P1" = "${DEV}1" ] && [ "$P2" = "${DEV}2" ] && [ "$P3" = "${DEV}3" ] && [ "$P4" = "${DEV}4" ] ||
        parada "las particiones no coinciden por PARTUUID (1=$P1 2=$P2 3=$P3 4=$P4)."
    [ "$(lsblk -bdn -o SIZE "$P3")" = "$SIZE3" ] || parada "la partición 3 no mide 1 GiB."
    [ "$(lsblk -bdn -o SIZE "$P4")" = "$SIZE4" ] || parada "la partición 4 no mide 149 GiB."
    [ "$(blkid -p -s TYPE -o value "$P2" 2>/dev/null)" = "ntfs" ] || parada "la partición 2 no es NTFS: no es el disco esperado."
    local m
    for m in $(lsblk -ln -o MOUNTPOINTS "$DEV" | grep -v '^$' || true); do parada "hay una partición del disco montada en $m."; done
}

_part_de() { lsblk -ln -o PATH,PARTUUID "$DEV" | awk -v u="$1" '$2==u {print $1}'; }
