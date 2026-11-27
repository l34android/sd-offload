#!/bin/bash
# Instala sd-offload en ~/.local/bin, crea la configuración y deja un
# lanzador "SD Offload.command" en el Escritorio.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR="$HOME/.local/bin"
CONF_DIR="$HOME/.config/sd-offload"
CONF="$CONF_DIR/config"

mkdir -p "$BIN_DIR" "$CONF_DIR"
install -m 0755 "$HERE/sd-offload.sh" "$BIN_DIR/sd-offload"
echo "✔ Instalado en $BIN_DIR/sd-offload"

if [ ! -f "$CONF" ]; then
  echo
  echo "Discos montados en /Volumes:"
  ls -1 /Volumes | sed 's/^/   /'
  echo
  read -r -p "Carpeta destino en el disco externo (p.ej. /Volumes/EXTERNO/Media): " dest
  read -r -p "¿Excluir también los .LRF de DJI (proxies de baja resolución)? [s/N]: " lrf
  case "$lrf" in s|S|si|sí|y|Y) skip=1 ;; *) skip=0 ;; esac
  cat > "$CONF" <<EOF
# Configuración de sd-offload
DEST="$dest"
SKIP_LRF=$skip     # 1 = no copiar .LRF de DJI
FS="auto"          # auto (exFAT Insta360; DJI: FAT32 ≤32 GB, exFAT >32 GB) | exfat | fat32
LABEL=""           # vacío = conservar el nombre actual de la SD
EOF
  echo "✔ Configuración guardada en $CONF"
else
  echo "• Ya existe $CONF (no se modifica)"
fi

if [ -d "$HOME/Desktop" ]; then
  install -m 0755 "$HERE/SD Offload.command" "$HOME/Desktop/SD Offload.command"
  xattr -d com.apple.quarantine "$HOME/Desktop/SD Offload.command" 2>/dev/null || true
  echo "✔ Lanzador en el Escritorio: SD Offload.command"
fi

case ":$PATH:" in *":$BIN_DIR:"*) ;; *)
  echo
  echo "Agregá $BIN_DIR al PATH para usar 'sd-offload' desde la terminal:"
  echo "   echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" ;;
esac
