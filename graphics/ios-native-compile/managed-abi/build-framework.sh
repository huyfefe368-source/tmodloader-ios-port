#!/usr/bin/env bash
# Build the genuine pinned FNA3D ABI as a device framework. The managed app owns UIKit.
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: build-framework.sh ABSOLUTE_FRESH_WORK ABSOLUTE_FRESH_EVIDENCE' >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo 'Requires macOS with the supported Xcode and iPhoneOS SDK.' >&2; exit 2; }
for c in xcodebuild xcrun cmake ninja python3; do command -v "$c" >/dev/null; done
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base="$(cd "$here/.." && pwd)"
root="$(cd "$base/../.." && pwd)"
work="$1"; ev="$2"
export PYTHONDONTWRITEBYTECODE=1
python3 - "$root" "$work" "$ev" <<'PY'
from pathlib import Path
import sys
root, work, evidence=map(Path,sys.argv[1:4]); resolved={x:x.resolve() for x in (root,work,evidence)}
for p in (work,evidence):
    if not p.is_absolute() or p.is_symlink() or p.exists(): sys.exit('Expected a fresh absolute directory')
a,b,c=resolved[root],resolved[work],resolved[evidence]
if any(x.is_relative_to(y) or y.is_relative_to(x) for x,y in ((a,b),(a,c),(b,c))):
    sys.exit('Source, evidence and work trees must be separate')
work.mkdir(parents=True); evidence.mkdir(parents=True)
PY
xcodebuild -version | tee "$ev/xcode.txt"; grep -Fxq 'Xcode 26.6' "$ev/xcode.txt"
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"; [[ "$sdk" == 26.5 ]]
sdkpath="$(xcrun --sdk iphoneos --show-sdk-path)"
if [[ -n "${TMLI_IOS_ARCHIVES:-}" ]]; then
    python3 "$base/prepare_ios_deps.py" --out "$work/deps" --archive-dir "$TMLI_IOS_ARCHIVES" | tee "$ev/dependencies.json"
elif [[ "${TMLI_FETCH_OFFICIAL:-0}" == 1 ]]; then
    python3 "$base/prepare_ios_deps.py" --out "$work/deps" --fetch | tee "$ev/dependencies.json"
else
    echo 'Supply TMLI_IOS_ARCHIVES or opt in to the locked public dependencies.' >&2; exit 2
fi
# Baseline ABI builds must keep SDL pristine. GPU mode modifies only a
# fresh digest-checked dependency checkout, never the runner's installed SDK.
case "${TMLI_MANAGED_GPU:-0}" in
  0) gpu=OFF ;;
  1) gpu=ON
     python3 "$root/graphics/ios-scene-adapter/apply_scene_patch.py" --source "$work/deps/SDL2" --managed-scene | tee "$ev/scene-patch.log"
     ;;
  *) echo 'TMLI_MANAGED_GPU must be exactly 0 or 1' >&2; exit 2 ;;
esac
cmake -S "$base" -B "$work/build" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdkpath" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_BUILD_TYPE=Release \
  -DTMLI_BUILD_MANAGED_FNA_FRAMEWORK=ON -DTMLI_BUILD_RENDERER_APP=OFF \
  -DTMLI_ENABLE_SDL2_SINGLE_SCENE="$gpu" -DTMLI_MANAGED_GPU="$gpu" \
  -DFNA3D_SOURCE="$work/deps/FNA3D" -DSDL2_SOURCE="$work/deps/SDL2" \
  -DMOLTENVK_ARCHIVE="$work/deps/MoltenVK/libMoltenVK.a" \
  -DNATIVE_PROBE_SOURCE="$root/graphics/native-render-probe/native-render-probe.c" \
  2>&1 | tee "$ev/configure.log"
if [[ "$gpu" == ON ]]; then
    python3 "$here/check-gpu-inputs.py" "$root" "$work" > "$ev/gpu-source-provenance.json"
fi
cmake --build "$work/build" --target tmli_managed_fna_framework --parallel 2 2>&1 | tee "$ev/framework-build.log"
# ditto preserves bundle member modes, copy ONLY the device dynamic framework.
ditto "$work/build/FNA3D.framework" "$work/FNA3D.framework"
bash "$here/verify-framework.sh" "$work/FNA3D.framework" "$ev"
printf '%s\n' 'Native device framework compiled and inspected. No device run, JIT, or game tested.'
