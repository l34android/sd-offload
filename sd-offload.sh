#!/bin/bash
#
# sd-offload — Descarga una tarjeta SD de DJI / Insta360 a un disco externo,
# verifica cada archivo con SHA-256 y, sólo si todo está OK, formatea la SD.
#
#   drone/AAAA-MM-DD/...   todo lo capturado por DJI
#   insta/AAAA-MM-DD/...   todo lo capturado por Insta360 (sin los .LRV)
#
# Compatible con el bash 3.2 que trae macOS. Sin dependencias externas.
#
set -uo pipefail

VERSION="1.1.0"
PROG="sd-offload"

# ---------------------------------------------------------------- defaults ---
VOLUMES_DIR="${SD_OFFLOAD_VOLUMES_DIR:-/Volumes}"
CONFIG_FILE="${SD_OFFLOAD_CONFIG:-$HOME/.config/sd-offload/config}"

DEST=""          # carpeta raíz en el disco externo (p.ej. /Volumes/EXTERNO/Media)
SOURCE=""        # punto de montaje de la SD (autodetectado si queda vacío)
SKIP_LRF=0       # 1 = no copiar tampoco los .LRF (proxies de baja resolución de DJI)
COPY_ALL=0       # 1 = copiar toda la tarjeta, no sólo DCIM/
FS="auto"        # auto | exfat | fat32
LABEL=""         # nombre del volumen tras formatear (vacío = conservar el actual)
FORMAT=1         # 0 = no formatear
EJECT=1          # 0 = no expulsar al final
ASSUME_YES=0     # 1 = no pedir confirmación escrita antes de formatear
DRY_RUN=0        # 1 = sólo mostrar qué haría

# shellcheck disable=SC1090
[ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"

# ----------------------------------------------------------------- output ----
if [ -t 1 ]; then
  C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_B=$'\033[1m'; C_0=$'\033[0m'
else
  C_R=""; C_G=""; C_Y=""; C_B=""; C_0=""
fi
info() { printf '%s\n' "$*"; }
step() { printf '\n%s==> %s%s\n' "$C_B" "$*" "$C_0"; }
ok()   { printf '%s✔ %s%s\n' "$C_G" "$*" "$C_0"; }
warn() { printf '%s⚠ %s%s\n' "$C_Y" "$*" "$C_0" >&2; }
die()  { printf '%s✘ %s%s\n' "$C_R" "$*" "$C_0" >&2; notify "Error: $*"; exit 1; }

notify() {
  command -v osascript >/dev/null 2>&1 || return 0
  local msg=${1//\"/\'}
  osascript -e "display notification \"$msg\" with title \"SD Offload\"" >/dev/null 2>&1 || true
}

usage() {
  cat <<EOF
$PROG $VERSION — descarga SD de DJI / Insta360 a un disco externo.

Uso: $PROG [opciones]

  -d, --dest RUTA     Carpeta destino en el disco externo (o DEST= en la config)
  -s, --source RUTA   Volumen de la SD (por defecto se autodetecta en $VOLUMES_DIR)
      --skip-lrf      No copiar los .LRF de DJI (proxies, como los .LRV de Insta360)
      --all           Copiar toda la tarjeta, no sólo la carpeta DCIM
      --fs TIPO       Sistema de archivos: auto (defecto) | exfat | fat32
                      auto = exFAT para Insta360; para DJI FAT32 si la SD es ≤ 32 GB, si no exFAT
      --label NOMBRE  Nombre del volumen tras formatear (defecto: el actual)
      --no-format     Copiar y verificar, pero no formatear
      --no-eject      No expulsar la SD al terminar
  -y, --yes           No pedir confirmación escrita antes de formatear
  -n, --dry-run       Mostrar qué se copiaría, sin copiar ni formatear
  -h, --help          Esta ayuda
  -V, --version       Versión

Config: $CONFIG_FILE (variables DEST, SKIP_LRF, FS, LABEL, ...)
EOF
}

# ------------------------------------------------------------------- args ----
while [ $# -gt 0 ]; do
  case "$1" in
    -d|--dest)    [ $# -ge 2 ] || die "Falta la ruta para $1"; DEST="$2"; shift ;;
    -s|--source)  [ $# -ge 2 ] || die "Falta la ruta para $1"; SOURCE="$2"; shift ;;
    --skip-lrf)   SKIP_LRF=1 ;;
    --all)        COPY_ALL=1 ;;
    --fs)         [ $# -ge 2 ] || die "Falta el tipo para $1"; FS="$2"; shift ;;
    --label)      [ $# -ge 2 ] || die "Falta el nombre para $1"; LABEL="$2"; shift ;;
    --no-format)  FORMAT=0 ;;
    --no-eject)   EJECT=0 ;;
    -y|--yes)     ASSUME_YES=1 ;;
    -n|--dry-run) DRY_RUN=1 ;;
    -h|--help)    usage; exit 0 ;;
    -V|--version) echo "$PROG $VERSION"; exit 0 ;;
    *)            usage >&2; die "Opción desconocida: $1" ;;
  esac
  shift
done

case "$FS" in auto|exfat|fat32) ;; *) die "--fs debe ser auto, exfat o fat32 (recibido: $FS)" ;; esac

# ---------------------------------------------------------------- helpers ----
IS_MAC=0; [ "$(uname -s)" = "Darwin" ] && IS_MAC=1

if command -v shasum >/dev/null 2>&1; then HASH_CMD="shasum -a 256"
elif command -v sha256sum >/dev/null 2>&1; then HASH_CMD="sha256sum"
else die "No encuentro shasum ni sha256sum"; fi

lower()     { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
file_size() { if [ $IS_MAC = 1 ]; then stat -f %z "$1"; else stat -c %s "$1"; fi; }
file_day()  { if [ $IS_MAC = 1 ]; then stat -f %Sm -t %Y-%m-%d "$1"; else date -r "$1" +%Y-%m-%d; fi; }
hash_file() { $HASH_CMD "$1" | awk '{print $1}'; }

human() {
  awk -v b="$1" 'BEGIN { split("B KB MB GB TB", u, " "); i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i] }'
}

# Punto de montaje del volumen que contiene $1 (soporta espacios en el nombre).
mount_point_of() {
  df -P "$1" 2>/dev/null | awk 'NR == 2 { for (i = 6; i <= NF; i++) printf "%s%s", $i, (i < NF ? " " : "") }'
}

# Valor de un campo de `diskutil info`, p.ej. diskutil_field "$info" "Part of Whole"
diskutil_field() {
  printf '%s\n' "$1" | awk -v k="$2:" '{
    line = $0; sub(/^[ \t]+/, "", line)
    if (index(line, k) == 1) { sub(/^[^:]*:[ \t]*/, "", line); print line; exit } }'
}

# Clasifica un archivo por su ruta relativa: drone | insta | unknown
classify() {
  local p name ext
  p="/$(lower "$1")"
  name="${p##*/}"
  ext="${name##*.}"
  case "$ext" in insv|insp|lrv) echo insta; return ;; esac
  case "$p" in */camera0[0-9]/*|*insta360*) echo insta; return ;; esac
  case "$name" in dji_*) echo drone; return ;; esac
  case "$p" in
    */dji_[0-9][0-9][0-9]/*|*/[0-9][0-9][0-9]media/*|*/panorama/*|*/hyperlapse/*) echo drone; return ;;
  esac
  case "$name" in
    vid_[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_*|img_[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_*|pro_*)
      echo insta; return ;;
  esac
  echo unknown
}

# Devuelve el motivo si el archivo se excluye; vacío si se copia.
exclude_reason() {
  local name; name="$(lower "${1##*/}")"
  case "$name" in
    ._*|.ds_store) echo "basura de macOS"; return ;;
    *.lrv|*.lrv.*) echo "vista previa Insta360 (.LRV y sus auxiliares)"; return ;;
    *.thumbnail.bin) echo "miniatura Insta360 (.thumbnail.bin)"; return ;;
    *.lrf)         [ "$SKIP_LRF" = 1 ] && { echo "proxy DJI (.LRF)"; return; } ;;
  esac
}

# --------------------------------------------------------- 1. detectar SD ----
step "Detectando tarjeta SD"

[ -n "$DEST" ] || die "No hay destino. Usá --dest /Volumes/TuDisco/Carpeta o definí DEST en $CONFIG_FILE"
DEST="${DEST%/}"

DEST_VOL=""
if [ -d "$DEST" ]; then
  DEST_VOL="$(mount_point_of "$DEST")"
else
  # La carpeta no existe aún: exigimos que al menos el volumen esté montado.
  parent="$DEST"
  while [ ! -d "$parent" ]; do parent="$(dirname "$parent")"; done
  [ "$parent" = "/" ] || [ "$parent" = "$VOLUMES_DIR" ] && \
    die "El disco destino no está conectado: $DEST"
  DEST_VOL="$(mount_point_of "$parent")"
fi

if [ -z "$SOURCE" ]; then
  candidates=()
  for v in "$VOLUMES_DIR"/*; do
    [ -d "$v/DCIM" ] || continue
    [ "$v" = "$DEST_VOL" ] && continue               # el disco destino nunca es la SD
    case "$DEST/" in "$v"/*) continue ;; esac
    candidates+=("$v")
  done
  if [ ${#candidates[@]} -eq 0 ]; then
    die "No encontré ninguna tarjeta con carpeta DCIM en $VOLUMES_DIR"
  elif [ ${#candidates[@]} -gt 1 ]; then
    warn "Hay varias tarjetas conectadas:"; printf '   %s\n' "${candidates[@]}" >&2
    die "Elegí una con --source"
  fi
  SOURCE="${candidates[0]}"
fi
SOURCE="${SOURCE%/}"
[ -d "$SOURCE" ] || die "No existe el volumen de origen: $SOURCE"
case "$DEST/" in "$SOURCE"/*) die "El destino está dentro de la propia SD. Abortando." ;; esac

if [ "$COPY_ALL" = 1 ]; then SCAN_ROOT="$SOURCE"; else SCAN_ROOT="$SOURCE/DCIM"; fi
[ -d "$SCAN_ROOT" ] || die "No existe $SCAN_ROOT"

info "Origen:  $SOURCE"
info "Destino: $DEST"

cd / || die "No puedo cambiar al directorio raíz"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sd-offload.XXXXXX")" || die "No pude crear carpeta temporal"
trap 'rm -rf "$WORK"' EXIT
PLAN="$WORK/plan.tsv"; MANIFEST="$WORK/manifest.tsv"; : > "$PLAN"; : > "$MANIFEST"

# ------------------------------------------------------- 2. inventario -------
step "Analizando archivos"

n_drone=0; n_insta=0; n_unknown=0; n_excl=0; bytes_total=0
excl_summary=""

list_files() {
  find "$1" \( -name '.Spotlight-V100' -o -name '.Trashes' -o -name '.fseventsd' \
              -o -name '.TemporaryItems' -o -name 'System Volume Information' \) -prune \
         -o -type f -print0
}

while IFS= read -r -d '' f; do
  rel="${f#"$SCAN_ROOT"/}"
  reason="$(exclude_reason "$rel")"
  if [ -n "$reason" ]; then
    n_excl=$((n_excl + 1)); excl_summary="$excl_summary$reason"$'\n'; continue
  fi
  type="$(classify "$rel")"
  size="$(file_size "$f")" || die "No pude leer $f"
  day="$(file_day "$f")"
  printf '%s\t%s\t%s\t%s\t%s\n' "$type" "$size" "$day" "$rel" "$f" >> "$PLAN"
  bytes_total=$((bytes_total + size))
  case "$type" in drone) n_drone=$((n_drone+1)) ;; insta) n_insta=$((n_insta+1)) ;; *) n_unknown=$((n_unknown+1)) ;; esac
done < <(list_files "$SCAN_ROOT")

n_total=$((n_drone + n_insta + n_unknown))

# Los archivos sin firma clara van con el tipo dominante de la tarjeta.
if [ $n_unknown -gt 0 ]; then
  if [ $n_drone -gt 0 ] && [ $n_insta -eq 0 ]; then fallback=drone
  elif [ $n_insta -gt 0 ] && [ $n_drone -eq 0 ]; then fallback=insta
  else
    warn "Archivos que no puedo atribuir a DJI ni a Insta360:"
    awk -F'\t' '$1 == "unknown" { print "   " $4 }' "$PLAN" | head -20 >&2
    die "No sé a qué carpeta van. Revisá la tarjeta manualmente."
  fi
  awk -F'\t' -v OFS='\t' -v fb="$fallback" '$1 == "unknown" { $1 = fb } { print }' "$PLAN" > "$PLAN.tmp" && mv "$PLAN.tmp" "$PLAN"
  warn "$n_unknown archivo(s) sin firma clara → se asignan a '$fallback'"
  if [ "$fallback" = drone ]; then n_drone=$((n_drone + n_unknown)); else n_insta=$((n_insta + n_unknown)); fi
fi

if   [ $n_drone -ge $n_insta ]; then CARD_TYPE=drone; else CARD_TYPE=insta; fi

info "DJI (drone):      $n_drone archivo(s)"
info "Insta360 (insta): $n_insta archivo(s)"
info "Total a copiar:   $n_total archivo(s), $(human $bytes_total)"
if [ $n_excl -gt 0 ]; then
  info "Excluidos:        $n_excl archivo(s)"
  printf '%s' "$excl_summary" | sort | uniq -c | awk '{ c = $1; $1 = ""; printf "   %4d ×%s\n", c, $0 }'
fi
[ "$COPY_ALL" = 1 ] || info "(Sólo se copia DCIM/; MISC, LOG y demás se ignoran. Usá --all para copiar todo.)"

[ $n_total -gt 0 ] || die "No hay nada para copiar en $SCAN_ROOT"

if [ "$DRY_RUN" = 1 ]; then
  step "Simulación: así quedaría"
  awk -F'\t' -v d="$DEST" '{ print "   " d "/" $1 "/" $3 "/" $4 }' "$PLAN" | head -50
  [ $n_total -gt 50 ] && info "   … y $((n_total - 50)) más"
  exit 0
fi

mkdir -p "$DEST" || die "No pude crear $DEST"
avail_kb="$(df -Pk "$DEST" | awk 'NR == 2 { print $4 }')"
if [ -n "$avail_kb" ] && [ $((avail_kb * 1024)) -lt "$bytes_total" ]; then
  die "Espacio insuficiente en el destino: hay $(human $((avail_kb * 1024))), se necesitan $(human $bytes_total)"
fi

# ------------------------------------------------------------ 3. copia -------
step "Copiando"

i=0; n_copied=0; n_existing=0; n_renamed=0
while IFS=$'\t' read -r type size day rel src; do
  i=$((i + 1))
  rel_dir="$(dirname "$rel")"
  dest_dir="$DEST/$type/$day"; [ "$rel_dir" = "." ] || dest_dir="$dest_dir/$rel_dir"
  name="${rel##*/}"
  dest="$dest_dir/$name"
  mkdir -p "$dest_dir" || die "No pude crear $dest_dir"

  printf '[%d/%d] %-5s %s (%s)\n' "$i" "$n_total" "$type" "$rel" "$(human "$size")"

  # ¿Ya existe? Si es idéntico, no se vuelve a copiar; si no, se renombra.
  if [ -e "$dest" ]; then
    if [ "$(file_size "$dest")" = "$size" ]; then
      src_hash="$(hash_file "$src")" || die "Error leyendo $src"
      if [ "$(hash_file "$dest")" = "$src_hash" ]; then
        printf '%s\t%s\t%s\t%s\n' "$src_hash" "$size" "$src" "$dest" >> "$MANIFEST"
        info "        ya estaba copiado (idéntico)"
        n_existing=$((n_existing + 1)); continue
      fi
    fi
    base="${name%.*}"; ext=""; [ "$base" != "$name" ] && ext=".${name##*.}"
    k=1; while [ -e "$dest_dir/${base}_$k$ext" ]; do k=$((k + 1)); done
    dest="$dest_dir/${base}_$k$ext"
    warn "        existe otro archivo con el mismo nombre → ${dest##*/}"
    n_renamed=$((n_renamed + 1))
  fi

  # Una sola lectura de la SD: se copia y se calcula el hash del origen a la vez.
  tmp="$dest.sdoffload-part"
  src_hash="$(set -o pipefail; tee "$tmp" < "$src" | $HASH_CMD | awk '{print $1}')" \
    || { rm -f "$tmp"; die "Falló la copia de $src"; }
  touch -r "$src" "$tmp" 2>/dev/null || true
  mv "$tmp" "$dest" || die "No pude finalizar $dest"
  printf '%s\t%s\t%s\t%s\n' "$src_hash" "$size" "$src" "$dest" >> "$MANIFEST"
  n_copied=$((n_copied + 1))
done < "$PLAN"

sync

# ------------------------------------------------------- 4. verificación -----
step "Verificando"

n_ok=0; n_bad=0
while IFS=$'\t' read -r src_hash size src dest; do
  if [ ! -f "$dest" ]; then
    warn "Falta: $dest"; n_bad=$((n_bad + 1)); continue
  fi
  if [ "$(file_size "$dest")" != "$size" ] || [ "$(file_size "$src")" != "$size" ]; then
    warn "Tamaño distinto: $dest"; n_bad=$((n_bad + 1)); continue
  fi
  if [ "$(hash_file "$dest")" != "$src_hash" ]; then
    warn "Checksum distinto: $dest"; n_bad=$((n_bad + 1)); continue
  fi
  n_ok=$((n_ok + 1))
done < "$MANIFEST"

# Re-inventario: nada nuevo ni faltante respecto de lo planificado.
n_now=0
while IFS= read -r -d '' f; do
  [ -n "$(exclude_reason "${f#"$SCAN_ROOT"/}")" ] || n_now=$((n_now + 1))
done < <(list_files "$SCAN_ROOT")

# Registro permanente en el disco externo
LOG_DIR="$DEST/.sd-offload"; mkdir -p "$LOG_DIR"
stamp="$(date +%Y%m%d-%H%M%S)"
vol_name="$(basename "$SOURCE")"
{
  printf '# sd-offload %s — %s — origen: %s\n' "$VERSION" "$stamp" "$SOURCE"
  printf '# sha256\tbytes\torigen\tdestino\n'
  cat "$MANIFEST"
} > "$LOG_DIR/$stamp-$vol_name.tsv"

info "Verificados: $n_ok/$n_total  (copiados $n_copied, ya existentes $n_existing, renombrados $n_renamed)"
if [ $n_bad -gt 0 ] || [ $n_ok -ne $n_total ] || [ $n_now -ne $n_total ]; then
  [ $n_now -ne $n_total ] && warn "La tarjeta tiene ahora $n_now archivos y se planificaron $n_total"
  die "La verificación falló. La SD NO se formatea. Manifiesto: $LOG_DIR/$stamp-$vol_name.tsv"
fi
ok "Todos los archivos están en el disco externo y coinciden byte a byte (SHA-256)."
info "Manifiesto: $LOG_DIR/$stamp-$vol_name.tsv"

if [ "$FORMAT" = 0 ]; then
  notify "Copia verificada: $n_total archivos. SD sin formatear."
  ok "Listo (sin formatear, por --no-format)."
  exit 0
fi

# ------------------------------------------------------------ 5. formato -----
step "Formateando la SD"

command -v diskutil >/dev/null 2>&1 || die "diskutil no está disponible (¿no es macOS?)"

sd_info="$(diskutil info "$SOURCE")" || die "diskutil no reconoce $SOURCE"
WHOLE="$(diskutil_field "$sd_info" "Part of Whole")"
PROTOCOL="$(diskutil_field "$sd_info" "Protocol")"
REMOVABLE="$(diskutil_field "$sd_info" "Removable Media")"
DISK_SIZE="$(diskutil_field "$sd_info" "Disk Size")"
MEDIA_NAME="$(diskutil_field "$sd_info" "Device / Media Name")"

[ -n "$WHOLE" ] || die "No pude determinar el disco físico de $SOURCE"

# Salvaguardas: nunca el disco de arranque, nunca el destino, sólo medios extraíbles.
boot_whole="$(diskutil_field "$(diskutil info / 2>/dev/null)" "Part of Whole")"
dest_whole="$(diskutil_field "$(diskutil info "$DEST_VOL" 2>/dev/null)" "Part of Whole")"
[ "$WHOLE" != "$boot_whole" ] || die "Salvaguarda: $WHOLE es el disco de arranque. No formateo."
[ "$WHOLE" != "$dest_whole" ] || die "Salvaguarda: $WHOLE es el disco destino. No formateo."
case "$PROTOCOL" in
  *"Secure Digital"*) ;;
  *) [ "$REMOVABLE" = "Removable" ] || \
       die "Salvaguarda: $WHOLE no figura como medio extraíble (Protocol: $PROTOCOL, Removable Media: $REMOVABLE). No formateo." ;;
esac

# Nombre del volumen: el indicado, o el actual saneado (máx. 11 caracteres FAT/exFAT).
if [ -z "$LABEL" ]; then
  LABEL="$(printf '%s' "$vol_name" | tr '[:lower:]' '[:upper:]' | tr -cd 'A-Z0-9_-' | cut -c1-11)"
  if [ -z "$LABEL" ] || [ "$LABEL" = "UNTITLED" ] || [ "$LABEL" = "NO_NAME" ]; then
    [ "$CARD_TYPE" = drone ] && LABEL="DJI" || LABEL="INSTA360"
  fi
fi
LABEL="$(printf '%s' "$LABEL" | cut -c1-11)"

# Sistema de archivos según fabricante:
#   Insta360 → exFAT siempre.   DJI → FAT32 si la tarjeta es ≤ 32 GB (SDHC), exFAT si es mayor (SDXC).
DISK_BYTES="$(printf '%s' "$DISK_SIZE" | sed -n 's/.*(\([0-9][0-9]*\) Bytes).*/\1/p')"
if [ "$FS" = auto ]; then
  FS=exfat
  if [ "$CARD_TYPE" = drone ] && [ -n "$DISK_BYTES" ] && [ "$DISK_BYTES" -le 34359738368 ]; then FS=fat32; fi
fi
if [ "$FS" = fat32 ]; then
  FS_DU="FAT32"; LABEL="$(printf '%s' "$LABEL" | tr '[:lower:]' '[:upper:]')"   # FAT32 sólo admite mayúsculas
else
  FS_DU="ExFAT"
fi

info "Disco:        /dev/$WHOLE — $MEDIA_NAME — $DISK_SIZE"
info "Formato:      $FS_DU, esquema MBR, nombre \"$LABEL\""
diskutil list "/dev/$WHOLE" 2>/dev/null | sed 's/^/   /'

if [ "$ASSUME_YES" != 1 ]; then
  printf '\n%sSe borrará TODO el contenido de /dev/%s.%s\n' "$C_R" "$WHOLE" "$C_0"
  printf 'Escribí FORMATEAR para continuar: '
  read -r answer || answer=""
  [ "$answer" = "FORMATEAR" ] || { warn "Cancelado. La SD queda intacta (la copia ya está verificada)."; exit 0; }
fi

diskutil unmountDisk "/dev/$WHOLE" >/dev/null || die "No pude desmontar /dev/$WHOLE (¿algún programa la está usando?)"
diskutil eraseDisk "$FS_DU" "$LABEL" MBRFormat "/dev/$WHOLE" || die "Falló el formateo de /dev/$WHOLE"
ok "SD formateada en $FS_DU (MBR) como \"$LABEL\""

if [ "$EJECT" = 1 ]; then
  if diskutil eject "/dev/$WHOLE" >/dev/null; then ok "SD expulsada. Ya podés sacarla."
  else warn "No pude expulsarla; hacelo desde Finder."; fi
fi

notify "Listo: $n_total archivos copiados y verificados. SD formateada."
ok "Terminado."
