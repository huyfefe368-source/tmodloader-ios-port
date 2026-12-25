#!/usr/bin/env bash
set -euo pipefail
: "${SDL2_INCLUDE_DIR:?Supply matching SDL2 2.26+ host headers}"
: "${SDL2_LIBRARY:?Supply matching SDL2 host library}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf -- "$out"' EXIT
"${CC:-cc}" -std=c11 -Wall -Wextra -Wpedantic -Werror \
    -I "$SDL2_INCLUDE_DIR" -I "$here/../Sources/CTouchState/include" \
    "$here/test-sdl-touch-queue.c" "$here/../Sources/CTouchState/tmli_touch.c" \
    "$SDL2_LIBRARY" -lm "-Wl,-rpath,$(dirname "$SDL2_LIBRARY")" -o "$out/test"
SDL_VIDEODRIVER=dummy "$out/test"
