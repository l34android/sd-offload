#!/bin/bash
# Doble clic en Finder: abre Terminal y descarga la SD conectada.
# Usa la configuración de ~/.config/sd-offload/config (creada por install.sh).
HERE="$(cd "$(dirname "$0")" && pwd)"
if command -v sd-offload >/dev/null 2>&1; then CMD="sd-offload"
elif [ -x "$HOME/.local/bin/sd-offload" ]; then CMD="$HOME/.local/bin/sd-offload"
else CMD="$HERE/sd-offload.sh"; fi

"$CMD" "$@"
rc=$?
echo
read -r -p "Presioná Enter para cerrar esta ventana…" _
exit $rc
