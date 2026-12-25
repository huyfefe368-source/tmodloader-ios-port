#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
flags=(-std=c11 -O2 -Wall -Wextra -Wpedantic -Werror)
if [[ "${TMLI_SANITIZE:-0}" == 1 ]]; then
  flags+=(-g -fsanitize=address,undefined -fno-omit-frame-pointer)
fi
"${CC:-cc}" "${flags[@]}" -I Sources/CTouchState/include Sources/CTouchState/tmli_touch.c Tests/C/test_touch.c -lm -o "$build/test-touch"
"$build/test-touch"
