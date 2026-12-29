#!/bin/sh
# Copia este pacote para as skills do Claude Code. Chamado pelo Instalar.ps1.
set -eu
[ -d "$HOME/.claude" ] || exit 3
[ "${1:-}" = --tem-claude ] && exit 0
origem=$(cd "$(dirname "$0")/.." && pwd -P)
destino="$HOME/.claude/skills/ajuste-docker-wsl"
if [ -d "$destino" ]; then
  [ "$origem" = "$(cd "$destino" && pwd -P)" ] && { echo "A skill ja esta sendo usada desta pasta."; exit 0; }
  # Fora de skills/, para o Claude nao carregar a copia antiga.
  antiga="$HOME/.claude/skills-backup/ajuste-docker-wsl-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$HOME/.claude/skills-backup"
  mv "$destino" "$antiga"
  echo "Versao anterior guardada em $antiga"
fi
mkdir -p "$destino"
cp -R "$origem/." "$destino/"
find "$destino" -type f -exec chmod 644 {} +
chmod 755 "$destino"/scripts/*.sh
echo "Skill instalada em $destino"
