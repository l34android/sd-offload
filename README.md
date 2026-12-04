# sd-offload

Descarga una tarjeta SD de **DJI** o **Insta360** a un disco externo en macOS,
verifica cada archivo con SHA-256 y, **sólo si todo coincide**, formatea la SD
con el sistema de archivos que pide cada equipo.

```
/Volumes/EXTERNO/Media/
├── drone/
│   ├── 2026-11-20/DJI_001/DJI_20261120100000_0001_D.MP4
│   └── 2026-11-20/PANORAMA/100_0001/DJI_0001.JPG
├── insta/
│   └── 2026-11-20/Camera01/VID_20261120_101010_00_001.insv
└── .sd-offload/            ← manifiestos SHA-256 de cada descarga
```

## Qué hace

1. **Detecta la SD**: busca en `/Volumes` un volumen con carpeta `DCIM` que no sea el disco destino.
2. **Clasifica** cada archivo:
   - `drone/` → nombres `DJI_*`, carpetas `DJI_001`, `100MEDIA`, `PANORAMA`, `HYPERLAPSE`.
   - `insta/` → extensiones `.insv` / `.insp`, carpetas `Camera01`, nombres `VID_AAAAMMDD_…` / `IMG_AAAAMMDD_…`.
   - Si un archivo no tiene firma clara, va con el tipo del resto de la tarjeta. Si la tarjeta mezcla ambos y hay archivos ambiguos, se detiene.
3. **Excluye** los `.LRV` (vistas previas de Insta360) junto con sus auxiliares (`*.lrv.*`), las miniaturas `*.thumbnail.bin` y la basura de macOS (`._*`, `.DS_Store`, `.Spotlight-V100`…). Con `--skip-lrf` excluye también los `.LRF` de DJI, que son el equivalente.
4. **Copia** a `<tipo>/<fecha de captura>/<ruta original dentro de DCIM>`, conservando la fecha de modificación. Lee la SD una sola vez: el hash se calcula mientras copia.
   - Si el archivo ya estaba copiado e idéntico, no lo duplica, así que podés correrlo dos veces sin problema.
   - Si existe otro distinto con el mismo nombre, guarda el nuevo como `_1`, `_2`…
5. **Verifica**: que cada archivo exista en el destino, que el tamaño coincida y que el SHA-256 del destino sea igual al del origen. También vuelve a contar la SD para confirmar que no falta nada.
6. **Formatea** (sólo si la verificación dio 100 %):
   - Insta360 → **exFAT** (lo exige Insta360 para X3/X4/X5).
   - DJI → **FAT32** si la tarjeta es ≤ 32 GB, **exFAT** si es mayor (recomendación de DJI).
   - Siempre con esquema de particiones **MBR**: las cámaras no leen GPT.
   - Mantiene el nombre del volumen (máx. 11 caracteres).
   - Pide que escribas `FORMATEAR` antes de borrar, y después expulsa la tarjeta.

### Salvaguardas antes de formatear
- Nunca formatea el disco de arranque ni el disco destino.
- Sólo formatea medios extraíbles (`Removable Media: Removable`) o lectores SD (`Protocol: Secure Digital`).
- Si algo falla en la copia o la verificación, la SD queda intacta.

## Instalación

```bash
git clone <este repo> && cd sd-offload
./install.sh
```

`install.sh` copia el comando a `~/.local/bin/sd-offload`, te pregunta la carpeta
destino y deja **`SD Offload.command`** en el Escritorio: con doble clic abre
Terminal y hace todo el proceso.

## Uso

```bash
sd-offload                       # usa la config: detecta la SD, copia, verifica, formatea
sd-offload -n                    # simulación: muestra qué copiaría
sd-offload --no-format           # copia y verifica, sin formatear
sd-offload -d /Volumes/T7/Media  # destino puntual
sd-offload -s "/Volumes/DJI MINI" --skip-lrf
```

| Opción | Descripción |
|---|---|
| `-d, --dest RUTA` | Carpeta destino en el disco externo |
| `-s, --source RUTA` | Volumen de la SD (autodetectado si hay uno solo) |
| `--skip-lrf` | No copiar los `.LRF` de DJI |
| `--all` | Copiar toda la tarjeta, no sólo `DCIM/` |
| `--fs auto\|exfat\|fat32` | Sistema de archivos al formatear (defecto `auto`) |
| `--label NOMBRE` | Nombre del volumen tras formatear |
| `--no-format` / `--no-eject` | Saltear el formateo / la expulsión |
| `-y, --yes` | No pedir la confirmación escrita (cuidado) |
| `-n, --dry-run` | Sólo mostrar |

Configuración en `~/.config/sd-offload/config`:

```bash
DEST="/Volumes/EXTERNO/Media"
SKIP_LRF=0
FS="auto"
LABEL=""
```

## Notas
- Sólo copia `DCIM/` por defecto. `MISC/` (miniaturas `.THM`, índices) y los logs de la cámara se regeneran solos.
- Los fabricantes recomiendan formatear en el propio equipo. El formato que hace este script cumple sus especificaciones. Si algún día la cámara se queja, formateala una vez desde DJI Fly o la app de Insta360.
- La verificación lee el destino justo después de escribir, así que puede salir del caché de macOS. Para una verificación en frío, ejecutá `sudo purge` antes o desconectá y reconectá el disco y corré `--no-format` de nuevo.
- Funciona con el bash 3.2 que trae macOS. No tiene dependencias.

## Tests

```bash
tests/run.sh
```

Simula tarjetas DJI e Insta360 con un `diskutil` falso y cubre la clasificación, la exclusión de LRV, la re-ejecución, las colisiones, el formato automático, las salvaguardas y una verificación fallida.
