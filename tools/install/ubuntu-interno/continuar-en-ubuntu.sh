#!/usr/bin/env bash
# =============================================================================
# continuar-en-ubuntu.sh — Deja el Ubuntu Desktop del disco interno del G14 listo para seguir
# con Project Genesis y Claude Code (ver docs/CONTINUAR-EN-UBUNTU.md).
#
# Uso, como tu usuario (pide la contraseña de sudo cuando hace falta):
#   bash /media/$USER/SANDISK/genesis/continuar-en-ubuntu.sh
#
# Qué hace (se puede repetir sin problema):
#   1. Instala git, curl, gh, nvme-cli, smartmontools y efibootmgr desde los repositorios de Ubuntu.
#   2. Reloj del equipo en hora local, como lo usa Windows (no toca Windows).
#   3. Menú de arranque (GRUB) visible 5 s, con Ubuntu por defecto y Windows en la lista.
#   4. Instala Claude Code con su instalador oficial.
#   5. Inicia sesión en GitHub (en el navegador) y clona el repositorio en ~/project-genesis.
#   6. Copia la memoria de Claude que había en Windows (carpeta claude/ junto a este script).
# No toca el firmware, OpenCore, Windows ni otros discos.
# =============================================================================
set -euo pipefail
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=Elgeryy1/project-genesis
DESTINO=$HOME/project-genesis
paso() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

paso "1/6 Paquetes básicos"
sudo apt-get update
sudo apt-get install -y git curl gh nvme-cli smartmontools efibootmgr

paso "2/6 Reloj en hora local (igual que Windows)"
sudo timedatectl set-local-rtc 1 --adjust-system-clock
timedatectl | grep -E 'Local time|RTC in local'

paso "3/6 Menú de arranque visible 5 s, con Windows"
G=/etc/default/grub
sudo cp -n "$G" "$G.antes-genesis"
pon() { # pon CLAVE VALOR en /etc/default/grub
  if grep -q "^#\?$1=" "$G"; then sudo sed -i "s|^#\?$1=.*|$1=$2|" "$G"; else echo "$1=$2" | sudo tee -a "$G" >/dev/null; fi
}
pon GRUB_DEFAULT 0
pon GRUB_TIMEOUT_STYLE menu
pon GRUB_TIMEOUT 5
pon GRUB_DISABLE_OS_PROBER false
sudo update-grub 2>&1 | grep -iE 'windows|found|done|hecho' || true
grep -q -i windows /boot/grub/grub.cfg && echo "  Windows está en el menú." || echo "  AVISO: no veo Windows en el menú de GRUB."

paso "4/6 Claude Code"
if command -v claude >/dev/null || [ -x "$HOME/.local/bin/claude" ]; then
  echo "  Ya está instalado."
else
  curl -fsSL https://claude.ai/install.sh | bash
fi
export PATH="$HOME/.local/bin:$PATH"

paso "5/6 GitHub y repositorio"
gh auth status >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web
gh auth setup-git
if [ -d "$DESTINO/.git" ]; then git -C "$DESTINO" pull --ff-only; else gh repo clone "$REPO" "$DESTINO"; fi

paso "6/6 Memoria de Claude traída de Windows"
if [ -d "$AQUI/claude" ]; then
  PROY=$(printf '%s' "$DESTINO" | sed 's/[^a-zA-Z0-9]/-/g')
  mkdir -p "$HOME/.claude/projects/$PROY/memory"
  cp -n "$AQUI/claude/memory/"*.md "$HOME/.claude/projects/$PROY/memory/" 2>/dev/null || true
  [ -f "$HOME/.claude/CLAUDE.md" ] || cp "$AQUI/claude/CLAUDE.md" "$HOME/.claude/CLAUDE.md" 2>/dev/null || true
  echo "  Copiada en ~/.claude/projects/$PROY/memory"
else
  echo "  No hay carpeta claude/ junto al script: me la salto."
fi

paso "Listo"
echo "Ahora:  cd ~/project-genesis && claude"
echo "Y escribe:  Lee docs/CONTINUAR-EN-UBUNTU.md y sigue"
