#!/usr/bin/env bash
# Prepare an ordinary Xcode project outside the repository for an owner-controlled Mac.
# Does not sign, access credentials, connect a device, install, or run.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo 'BLOCKED: needs macOS, Xcode, and iPhoneOS SDK.' >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
: "${TMLI_XCODE_WORK:?Set a fresh absolute project path outside the source tree}"
: "${TMLI_PROBE_BUNDLE_ID:?Set your own ordinary app bundle identifier}"
work="$(python3 - "$TMLI_XCODE_WORK" "$root" <<'PY'
from pathlib import Path
import sys
original = Path(sys.argv[1])
if not original.is_absolute(): sys.exit("Need an absolute external path")
work = original.resolve()
if work.is_relative_to(Path(sys.argv[2]).resolve()): sys.exit("Project must be outside the repo")
work.mkdir(parents=True, exist_ok=False)
print(work)
PY
)"
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
python3 - "$sdk" <<'PY'
import sys
if tuple(map(int, sys.argv[1].split("."))) < (26,5): sys.exit("Need SDK 26.5 or later")
PY
export PYTHONDONTWRITEBYTECODE=1
if [[ -n "${TMLI_IOS_ARCHIVES:-}" ]]; then
    python3 "$here/prepare_ios_deps.py" --out "$work/deps" --archive-dir "$TMLI_IOS_ARCHIVES"
elif [[ "${TMLI_FETCH_OFFICIAL:-0}" == 1 ]]; then
    python3 "$here/prepare_ios_deps.py" --out "$work/deps" --fetch
else
    echo 'Provide TMLI_IOS_ARCHIVES or TMLI_FETCH_OFFICIAL=1.' >&2; exit 2
fi
python3 "$here/../ios-scene-adapter/apply_scene_patch.py" --source "$work/deps/SDL2"
cmake -S "$here" -B "$work/project" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$(xcrun --sdk iphoneos --show-sdk-path)" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_CONFIGURATION_TYPES=Release \
  -DTMLI_ENABLE_SDL2_SINGLE_SCENE=ON -DTMLI_BUILD_RENDERER_APP=ON \
  -DTMLI_PROBE_BUNDLE_ID="$TMLI_PROBE_BUNDLE_ID" \
  -DFNA3D_SOURCE="$work/deps/FNA3D" -DSDL2_SOURCE="$work/deps/SDL2" \
  -DMOLTENVK_ARCHIVE="$work/deps/MoltenVK/libMoltenVK.a" \
  -DNATIVE_PROBE_SOURCE="$root/graphics/native-render-probe/native-render-probe.c"
printf 'Project ready: %s\n' "$work/project/TMLILegacyIOSNativeCompile.xcodeproj"
printf 'Open in Xcode, select the RGB probe scheme and your usual Apple development team, then Run on a trusted iPhone. No installation verified by this script.\n'
