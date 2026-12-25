#!/usr/bin/env bash
# One sequential macOS device-SDK compile/link checkpoint; not app installation.
# Run only on an approved Mac/Xcode or inside the already selected single CI job.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo 'BLOCKED: requires supported macOS/Xcode iPhoneOS SDK.' >&2; exit 2; }
for c in xcodebuild xcrun cmake ninja python3; do
    command -v "$c" >/dev/null || { echo "Missing tool: $c" >&2; exit 2; }
done
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
: "${TMLI_IOS_EVIDENCE_DIR:?Set an absolute fresh evidence path outside the checkout}"
[[ "$TMLI_IOS_EVIDENCE_DIR" == /* ]] || exit 2
# Enforce text-evidence and third-party output outside public source.
python3 - "$root" "$TMLI_IOS_EVIDENCE_DIR" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1]).resolve();out=Path(sys.argv[2]).resolve()
if out.is_relative_to(root):sys.exit("Evidence path must be outside repository")
out.mkdir(parents=True,exist_ok=False)
PY
out="$TMLI_IOS_EVIDENCE_DIR"
parent="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
work="$(mktemp -d "$parent/tmli-ios-native-XXXXXX")"
stage=environment
finish() {
    local rc=$?
    if [[ "$rc" -ne 0 ]]; then
        printf 'BLOCKED/FAILED at %s (exit=%s). iOS native link/run and physical JIT not verified.\n' "$stage" "$rc" > "$out/STATUS.txt"
    fi
    # Only this test's freshly created temporary directory.
    rm -rf "$work"
}
trap finish EXIT
export PYTHONDONTWRITEBYTECODE=1
sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
sdkpath="$(xcrun --sdk iphoneos --show-sdk-path)"
{
    xcodebuild -version
    printf 'iPhoneOS SDK: %s\n' "$sdk"
    xcrun --sdk iphoneos --find clang
    cmake --version
} | tee "$out/environment.txt"
python3 - "$sdk" <<'PY'
import sys
parts=tuple(map(int,sys.argv[1].split(".")))
if parts<(26,5):sys.exit("Selected iOS SDK older than the audited MoltenVK build SDK 26.5")
PY
stage=official-dependency-preparation
if [[ -n "${TMLI_IOS_ARCHIVES:-}" ]]; then
    python3 "$here/prepare_ios_deps.py" --out "$work/deps" \
        --archive-dir "$TMLI_IOS_ARCHIVES" | tee "$out/dependency-verification.json"
elif [[ "${TMLI_FETCH_OFFICIAL:-0}" == 1 ]]; then
    python3 "$here/prepare_ios_deps.py" --out "$work/deps" --fetch \
        | tee "$out/dependency-verification.json"
else
    echo "Supply TMLI_IOS_ARCHIVES or explicitly enable TMLI_FETCH_OFFICIAL=1." >&2
    exit 2
fi
stage=experimental-single-scene-patch
scene="$here/../ios-scene-adapter"
python3 "$scene/apply_scene_patch.py" --source "$work/deps/SDL2" --check-only | tee "$out/scene-patch-check.txt"
python3 "$scene/test_scene_patch.py" "$work/deps/SDL2" 2>&1 | tee "$out/scene-patch-test.txt"
cc -std=c11 -Wall -Wextra -Wpedantic -Werror "$scene/test_scene_state.c" -o "$work/test_scene_state"
"$work/test_scene_state" | tee "$out/scene-state-test.txt"
python3 "$scene/apply_scene_patch.py" --source "$work/deps/SDL2" | tee "$out/scene-patch-apply.txt"
case "${TMLI_BUILD_RENDERER_APP:-0}" in
  0) bundle_flag=OFF ;;
  1) bundle_flag=ON ;;
  *) echo 'TMLI_BUILD_RENDERER_APP must be 0 or 1' >&2; exit 2 ;;
esac
if [[ -n "${TMLI_PROBE_PACKAGE_DIR:-}" && "$bundle_flag" != ON ]]; then
    echo 'RGB package requires the renderer app bundle option.' >&2; exit 2
fi
app_id="${TMLI_PROBE_BUNDLE_ID:-org.tmli.lab.rgbprobe}"
stage=configure-device
cmake -S "$here" -B "$work/build" -G Ninja \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdkpath" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_BUILD_TYPE=Release \
    -DTMLI_BUILD_RENDERER_APP="$bundle_flag" -DTMLI_PROBE_BUNDLE_ID="$app_id" \
    -DTMLI_ENABLE_SDL2_SINGLE_SCENE=ON \
    -DFNA3D_SOURCE="$work/deps/FNA3D" -DSDL2_SOURCE="$work/deps/SDL2" \
    -DMOLTENVK_ARCHIVE="$work/deps/MoltenVK/libMoltenVK.a" \
    -DNATIVE_PROBE_SOURCE="$root/graphics/native-render-probe/native-render-probe.c" \
    2>&1 | tee "$out/configure.log"

stage=compile-device-static-libraries
cmake --build "$work/build" --target tmli_legacy_fna3d --parallel 2 \
    2>&1 | tee "$out/native-static-build.log"
fna="$work/build/libFNA3D-ios-arm64-probe.a"
python3 "$here/verify_ios_binary.py" "$fna" --kind archive \
    | tee "$out/fna-ios-arm64.json"
sdl="$(python3 - "$work/build/sdl2" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1]);matches=[x for x in p.rglob("*.a") if x.name in {"libSDL2.a","libSDL2-static.a"}]
if len(matches)!=1:sys.exit("Expected one SDL2 static archive")
print(matches[0])
PY
)"
python3 "$here/verify_ios_binary.py" "$sdl" --kind archive \
    | tee "$out/sdl-ios-arm64.json"
printf 'Native static device target compilation: PASS; no app run.\n' > "$out/static-stage.txt"

stage=link-device-native-probe
cmake --build "$work/build" --target tmli_ios_renderer_compile_probe --parallel 2 \
    2>&1 | tee "$out/native-link.log"
if [[ "$bundle_flag" == ON ]]; then
    bundle="$work/build/TMLIRGBProbe.app"
    exe="$bundle/TMLIRGBProbe"
else
    exe="$work/build/tmli_ios_renderer_compile_probe"
fi
python3 "$here/verify_ios_binary.py" "$exe" --kind executable \
    | tee "$out/probe-ios-arm64.json"
# Verify the ordinary public Vulkan function survived static linkage.
xcrun nm -gU "$exe" > "$out/public-symbols.txt"
grep -Eq '(^|[[:space:]])_vkGetInstanceProcAddr$' "$out/public-symbols.txt"
# Check the actual Mach-O export trie independently of nm.
xcrun llvm-objdump --macho --exports-trie "$exe" > "$out/native-export-trie.txt"
python3 "$here/verify_managed_exports.py" --nm "$out/public-symbols.txt" \
  --trie "$out/native-export-trie.txt" | tee "$out/fna-managed-export-check.txt"

xcrun otool -L "$exe" | tee "$out/linked-public-dependencies.txt"
python3 - "$out/linked-public-dependencies.txt" <<'PY_CHECK_DEPS'
from pathlib import Path
import sys
lines=Path(sys.argv[1]).read_text().splitlines()[1:]
for line in lines:
    dep=line.strip().split(" (compatibility version",1)[0]
    if not dep:continue
    if not dep.startswith(("/System/Library/Frameworks/","/usr/lib/")):
        sys.exit("Unexpected non-public-system dylib: "+dep)
PY_CHECK_DEPS
# Log the final Mach-O hash. Keep binary packages outside public Git
# and upload only the explicit manual original diagnostic artifact.
shasum -a 256 "$exe" | awk '{print $1}' > "$out/native-probe-sha256.txt"
if [[ "$bundle_flag" == ON ]]; then
    stage=inspect-unsigned-application
    plutil -lint "$bundle/Info.plist"
    python3 "$here/verify_probe_bundle.py" "$bundle" --bundle-id "$app_id" \
        --sha256 "$(cat "$out/native-probe-sha256.txt")" --scene-manifest "$scene/SceneManifest.plist" \
        | tee "$out/native-probe-app.json"
    # Scene class must be inside the linked image, not just mentioned in plist.
    xcrun otool -ov "$exe" > "$work/objc-metadata.txt"
    grep -Fq 'TMLIUIKitSceneDelegate' "$work/objc-metadata.txt"
    # By default only text evidence survives; the explicit package option
    # makes a separate original-probe artifact, never a game or signed app.
    if [[ -n "${TMLI_PROBE_PACKAGE_DIR:-}" ]]; then
        stage=package-unsigned-original-probe
        python3 "$here/package_rgb_probe.py" --bundle "$bundle" --dependencies "$work/deps" \
            --out "$TMLI_PROBE_PACKAGE_DIR" --evidence "$out" --bundle-id "$app_id" \
            --sha256 "$(cat "$out/native-probe-sha256.txt")" \
            --source-commit "${TMLI_PROBE_SOURCE_COMMIT:-${GITHUB_SHA:-}}"  \
            | tee "$out/native-probe-package.json"
    fi
    if [[ -n "${TMLI_PROBE_APP_PARENT:-}" ]]; then
        python3 - "$root" "$out" "$bundle" "$TMLI_PROBE_APP_PARENT" <<'COPY_APP'
from pathlib import Path
import shutil, sys
root, evidence, src = map(lambda x: Path(x).resolve(),sys.argv[1:4])
directory = Path(sys.argv[4])
if not directory.is_absolute():sys.exit("Bundle parent must be absolute")
dest = directory.resolve() / src.name
if dest.is_relative_to(root) or dest.is_relative_to(evidence):
    sys.exit("Never put the bundle in source or public evidence")
dest.parent.mkdir(parents=True, exist_ok=True)
shutil.copytree(src, dest)  # fail if destination already exists
COPY_APP
    fi
fi
stage=complete
cat > "$out/STATUS.txt" <<'EOF'
Native SDL2 + pinned FNA3D Vulkan + public MoltenVK device-target compile and link: PASS.
Executable platform and arch: iOS device arm64 (link evidence only).
No installation, device signing, renderer simulator execution, MoltenVK device rendering, or JIT.
Experimental single-primary UIScene adapter: applied and compiled; actual lifecycle and iOS27 latest-SDK launch NOT VERIFIED.
Terraria, managed engine/mods, launchReady: NOT VERIFIED.
EOF
if [[ "$bundle_flag" == ON ]]; then
    echo 'Unsigned RGB diagnostic app bundle: PASS (packaged only; no device launch).' >> "$out/STATUS.txt"
fi
if [[ -n "${TMLI_PROBE_PACKAGE_DIR:-}" ]]; then
    echo 'Original unsigned IPA container: PASS (license texts and archive checks; requires normal Apple signing, not tested on iPhone).' >> "$out/STATUS.txt"
fi
cat "$out/STATUS.txt"
