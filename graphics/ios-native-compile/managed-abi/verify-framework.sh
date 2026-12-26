#!/usr/bin/env bash
# Inspect Apple's linked image, not a file with a promising extension.
set -euo pipefail
fw="${1:?pass the freshly built FNA3D.framework}"; ev="${2:?existing evidence directory}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; base="$(cd "$here/.." && pwd)"
[[ "$(basename "$fw")" == FNA3D.framework && -d "$ev" ]]
plutil -lint "$fw/Info.plist"
xcrun otool -D "$fw/FNA3D" > "$ev/install-name.txt"
xcrun otool -L "$fw/FNA3D" > "$ev/framework-deps.txt"
xcrun nm -gU "$fw/FNA3D" > "$ev/framework-nm.txt"
xcrun llvm-objdump --macho --exports-trie "$fw/FNA3D" > "$ev/framework-exports.txt"
python3 "$base/verify_managed_exports.py" --nm "$ev/framework-nm.txt" --trie "$ev/framework-exports.txt"
python3 "$here/check-framework.py" "$fw" "$ev/install-name.txt" "$ev/framework-deps.txt" "$ev/framework-nm.txt" "$ev/framework-exports.txt" "${TMLI_MANAGED_GPU:-0}" > "$ev/framework.json"
cat "$ev/framework.json"
