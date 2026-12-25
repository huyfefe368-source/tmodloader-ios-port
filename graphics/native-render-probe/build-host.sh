#!/usr/bin/env bash
# Compile only against caller-supplied, reviewed SDL2/FNA3D host libraries.
# Does not fetch dependencies, change settings, compile proprietary content,
# use another app's input, or claim iOS compatibility.
set -euo pipefail
: "${FNA3D_INCLUDE_DIR:?Path to pinned FNA3D include directory}"
: "${FNA3D_LIBRARY:?Path to caller-built FNA3D 23.10.0 host library}"
: "${SDL2_INCLUDE_DIR:?Path to matching SDL2 >= 2.26 include directory}"
: "${SDL2_LIBRARY:?Path to caller-provided SDL2 host library}"
: "${OUT_DIR:?Explicit output directory}"
for p in "$FNA3D_INCLUDE_DIR/FNA3D.h" "$FNA3D_LIBRARY" "$SDL2_INCLUDE_DIR/SDL.h" "$SDL2_LIBRARY"; do
    [[ -f "$p" ]] || { printf 'Missing dependency: %s\n' "$p" >&2; exit 2; }
done
for v in FNA3D_INCLUDE_DIR FNA3D_LIBRARY SDL2_INCLUDE_DIR SDL2_LIBRARY OUT_DIR; do
    [[ "${!v}" == /* ]] || { printf 'Use absolute paths for %s\n' "$v" >&2; exit 2; }
done
[[ "$(uname -s)" == Linux ]] || { echo 'This host build script is Linux-only; see README.' >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$OUT_DIR"
fp="$(dirname "$FNA3D_LIBRARY")";sp="$(dirname "$SDL2_LIBRARY")"
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror \
    -I "$SDL2_INCLUDE_DIR" -I "$FNA3D_INCLUDE_DIR" \
    "$here/native-render-probe.c" -I "$here/../Sources/CTouchState/include" \
    "$here/../Sources/CTouchState/tmli_touch.c" -lm "$FNA3D_LIBRARY" "$SDL2_LIBRARY" \
    "-Wl,-rpath,$fp" "-Wl,-rpath,$sp" -o "$OUT_DIR/native-render-probe"
printf 'Host probe compiled: %s\n' "$OUT_DIR/native-render-probe"
