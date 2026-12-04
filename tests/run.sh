#!/bin/bash
# Tests de sd-offload con tarjetas simuladas y diskutil falso.
# Uso: tests/run.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../sd-offload.sh"
export PATH="$HERE/stubs:$PATH"

pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); echo "  ok   $1"; else fail=$((fail+1)); echo "  FAIL $1"; fi; }

setup() {
  T="$(mktemp -d)"
  export SD_OFFLOAD_VOLUMES_DIR="$T/Volumes" SD_OFFLOAD_CONFIG="$T/none" STUB_LOG="$T/diskutil.log"
  mkdir -p "$T/Volumes" "$T/Externo"
  DEST="$T/Externo/Media"
  unset STUB_REMOVABLE STUB_PROTOCOL STUB_DISK_SIZE
}
mkfile() { mkdir -p "$(dirname "$1")"; head -c "${2:-1000}" /dev/urandom > "$1"; touch -d "${3:-2026-11-20 10:00}" "$1"; }
run() { bash "$SCRIPT" --dest "$DEST" "$@" > "$T/out.log" 2>&1; }

make_dji() {
  SD="$T/Volumes/DJI MINI"; export STUB_SD_PATH="$SD"
  mkfile "$SD/DCIM/DJI_001/DJI_20261120100000_0001_D.MP4" 5000
  mkfile "$SD/DCIM/DJI_001/DJI_20261120100000_0001_D.LRF" 800
  mkfile "$SD/DCIM/DJI_001/DJI_20261121090000_0002_D.JPG" 900 "2026-11-21 09:00"
  mkfile "$SD/DCIM/PANORAMA/100_0001/DJI_0001.JPG" 700
  mkfile "$SD/DCIM/DJI_001/._DJI_20261120100000_0001_D.MP4" 10
  mkfile "$SD/MISC/THM/DJI_0001.THM" 50
}
make_insta() {
  SD="$T/Volumes/X4"; export STUB_SD_PATH="$SD"
  mkfile "$SD/DCIM/Camera01/VID_20261120_101010_00_001.insv" 6000
  mkfile "$SD/DCIM/Camera01/LRV_20261120_101010_01_001.lrv" 900
  mkfile "$SD/DCIM/Camera01/IMG_20261120_111111_00_002.insp" 800
  mkfile "$SD/DCIM/fileinfo_list.list" 20
  mkfile "$SD/DCIM/Camera01/VID_20261122_102118_023.mp4" 3000 "2026-11-22 10:21"
  mkfile "$SD/DCIM/Camera01/VID_20261122_102118_023.mp4.thumbnail.bin" 600 "2026-11-22 10:21"
  mkfile "$SD/DCIM/Camera01/VID_20261122_102118_023.mp4.metadata.bin" 12 "2026-11-22 10:21"
  mkfile "$SD/DCIM/Camera01/LRV_20261122_102118_023.lrv" 600 "2026-11-22 10:21"
  mkfile "$SD/DCIM/Camera01/LRV_20261122_102118_023.lrv.thumbnail.bin" 600 "2026-11-22 10:21"
  mkfile "$SD/DCIM/Camera01/LRV_20261122_102118_023.lrv.metadata.bin" 12 "2026-11-22 10:21"
}

echo "1. Tarjeta DJI completa"
setup; make_dji; run -y
check "termina bien"                  "grep -q 'Terminado' '$T/out.log'"
check "MP4 en drone/fecha/DJI_001"    "[ -f '$DEST/drone/2026-11-20/DJI_001/DJI_20261120100000_0001_D.MP4' ]"
check "JPG en su propia fecha"        "[ -f '$DEST/drone/2026-11-21/DJI_001/DJI_20261121090000_0002_D.JPG' ]"
check "panorámica conserva carpeta"   "[ -f '$DEST/drone/2026-11-20/PANORAMA/100_0001/DJI_0001.JPG' ]"
check ".LRF se copia por defecto"     "[ -f '$DEST/drone/2026-11-20/DJI_001/DJI_20261120100000_0001_D.LRF' ]"
check "sin basura ._"                 "! find '$DEST' -name '._*' | grep -q ."
check "MISC no se copia"              "! find '$DEST' -name '*.THM' | grep -q ."
check "no crea carpeta insta"         "[ ! -d '$DEST/insta' ]"
check "contenido idéntico"            "cmp -s '$SD/DCIM/DJI_001/DJI_20261120100000_0001_D.MP4' '$DEST/drone/2026-11-20/DJI_001/DJI_20261120100000_0001_D.MP4'"
check "conserva fecha de modificación" "[ \$(date -r '$DEST/drone/2026-11-20/DJI_001/DJI_20261120100000_0001_D.MP4' +%F) = 2026-11-20 ]"
check "manifiesto escrito"            "ls '$DEST/.sd-offload/'*.tsv >/dev/null 2>&1"
check "formatea exFAT + MBR disk9"    "grep -q 'diskutil eraseDisk ExFAT DJIMINI MBRFormat /dev/disk9' '$STUB_LOG'"
check "expulsa"                       "grep -q 'diskutil eject /dev/disk9' '$STUB_LOG'"

echo "2. Re-ejecución sobre la misma tarjeta no duplica"
run -y --no-format
check "detecta idénticos"             "grep -q 'ya estaba copiado' '$T/out.log'"
check "sin archivos _1"               "! find '$DEST' -name '*_1.*' | grep -q ."

echo "3. Tarjeta Insta360"
setup; make_insta; run -y
check "insv en insta/fecha"           "[ -f '$DEST/insta/2026-11-20/Camera01/VID_20261120_101010_00_001.insv' ]"
check "insp en insta/fecha"           "[ -f '$DEST/insta/2026-11-20/Camera01/IMG_20261120_111111_00_002.insp' ]"
check "NO copia .lrv"                 "! find '$DEST' -iname '*.lrv' | grep -q ."
check "NO copia auxiliares de .lrv"   "! find '$DEST' -iname '*.lrv.*' | grep -q ."
check "NO copia .thumbnail.bin"       "! find '$DEST' -iname '*.thumbnail.bin' | grep -q ."
check "copia mp4 de Ace/Go"           "[ -f '$DEST/insta/2026-11-22/Camera01/VID_20261122_102118_023.mp4' ]"
check "conserva .metadata.bin del mp4" "[ -f '$DEST/insta/2026-11-22/Camera01/VID_20261122_102118_023.mp4.metadata.bin' ]"
check "archivo sin firma va a insta"  "[ -f '$DEST/insta/2026-11-20/fileinfo_list.list' ]"
check "nombre X4"                     "grep -q 'eraseDisk ExFAT X4 MBRFormat' '$STUB_LOG'"

echo "4. --skip-lrf y --fs fat32"
setup; make_dji; run -y --skip-lrf --fs fat32 --label drone1
check "no copia .LRF"                 "! find '$DEST' -iname '*.lrf' | grep -q ."
check "FAT32 con nombre"              "grep -q 'eraseDisk FAT32 DRONE1 MBRFormat' '$STUB_LOG'"

echo "4b. Formato automático según capacidad"
setup; make_dji; export STUB_DISK_SIZE="31.9 GB (31914983424 Bytes)"; run -y
check "DJI ≤32 GB → FAT32"            "grep -q 'eraseDisk FAT32 DJIMINI MBRFormat' '$STUB_LOG'"
setup; make_insta; export STUB_DISK_SIZE="31.9 GB (31914983424 Bytes)"; run -y
check "Insta360 ≤32 GB → exFAT"       "grep -q 'eraseDisk ExFAT X4 MBRFormat' '$STUB_LOG'"

echo "5. Colisión de nombre con contenido distinto"
setup; make_dji
mkfile "$DEST/drone/2026-11-20/PANORAMA/100_0001/DJI_0001.JPG" 700
run -y --no-format
check "renombra a _1"                 "[ -f '$DEST/drone/2026-11-20/PANORAMA/100_0001/DJI_0001_1.JPG' ]"
check "conserva el anterior"          "[ -f '$DEST/drone/2026-11-20/PANORAMA/100_0001/DJI_0001.JPG' ]"

echo "6. Salvaguardas de formateo"
setup; make_dji; export STUB_REMOVABLE=Fixed; run -y
check "rechaza disco no extraíble"    "grep -q 'no figura como medio extraíble' '$T/out.log' && ! grep -q eraseDisk '$STUB_LOG'"
setup; make_dji; export STUB_REMOVABLE=Fixed STUB_PROTOCOL="Secure Digital"; run -y
check "acepta lector SD interno"      "grep -q eraseDisk '$STUB_LOG'"
setup; make_dji; echo "no" | bash "$SCRIPT" --dest "$DEST" > "$T/out.log" 2>&1
check "sin escribir FORMATEAR cancela" "grep -q 'Cancelado' '$T/out.log' && ! grep -q eraseDisk '$STUB_LOG'"

echo "7. Verificación fallida no formatea"
setup; make_dji
# shasum falso que devuelve un hash distinto al leer del destino
mkdir -p "$T/bin"; cat > "$T/bin/shasum" <<EOF
#!/bin/bash
case "\$*" in *"$T/Externo"*) echo "deadbeef  x" ;; *) exec $(command -v shasum) "\$@" ;; esac
EOF
chmod +x "$T/bin/shasum"
PATH="$T/bin:$PATH" run -y
check "detecta checksum distinto"     "grep -q 'Checksum distinto' '$T/out.log'"
check "no formatea"                   "! grep -q eraseDisk '$STUB_LOG'"

echo "8. Dry run y tarjeta mixta ambigua"
setup; make_dji; run -n
check "dry-run no copia"              "[ ! -d '$DEST/drone' ]"
setup; SD="$T/Volumes/MIX"; export STUB_SD_PATH="$SD"
mkfile "$SD/DCIM/DJI_001/DJI_0001.MP4"; mkfile "$SD/DCIM/Camera01/VID_20261120_101010_00_001.insv"; mkfile "$SD/DCIM/raro.bin"
run -y
check "aborta si no puede atribuir"   "grep -q 'No sé a qué carpeta' '$T/out.log' && ! grep -q eraseDisk '$STUB_LOG'"

echo
echo "Resultado: $pass ok, $fail fallidos"
[ $fail -eq 0 ]
