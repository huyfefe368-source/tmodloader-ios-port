#!/usr/bin/env bash
# Native scaffold compile only. No provisioning, signing, install, JIT test or IPA.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
target="${1:-}"
case "$target" in
  simulator) sdk=iphonesimulator; destination='generic/platform=iOS Simulator' ;;
  device) sdk=iphoneos; destination='generic/platform=iOS' ;;
  *) echo "Usage: bash ci/build-ios.sh simulator|device" >&2; exit 2 ;;
esac
: "${RUNNER_TEMP:=${TMPDIR:-/tmp}}"
out="$RUNNER_TEMP/ci-output/$target"
derived="$(mktemp -d "$RUNNER_TEMP/tmli-$target-XXXXXX")"
mkdir -p "$out"
trap 'rm -rf "$derived"' EXIT
project="$(python3 -c 'import json;print(json.load(open("ci/public-source-manifest.json"))["xcode"]["project"])')"
scheme="$(python3 -c 'import json;print(json.load(open("ci/public-source-manifest.json"))["xcode"]["scheme"])')"
product="$(python3 -c 'import json;print(json.load(open("ci/public-source-manifest.json"))["xcode"]["product"])')"
if ! command -v xcodebuild >/dev/null; then echo "Xcode is required." >&2; exit 1; fi
if [[ -n "${DEVELOPER_DIR:-}" && ! -d "$DEVELOPER_DIR" ]]; then
  echo "Required Xcode developer directory missing: $DEVELOPER_DIR" >&2; exit 1
fi
{
  echo "Native iOS portability scaffold: $target compile-only."
  echo "Not a playable port, not a signed installable app, no physical-device JIT certification."
  xcodebuild -version
  xcrun --sdk "$sdk" --show-sdk-version
  uname -m
} | tee "$out/environment.txt"
xcodebuild -project "$project" -scheme "$scheme" -configuration Debug \
    -sdk "$sdk" -destination "$destination" -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO build 2>&1 | tee "$out/build.log"
app="$derived/Build/Products/Debug-$sdk/$product"
exe="$(python3 ci/verify_product.py "$app" --platform "$target")"
xcrun lipo -archs "$exe" | tee "$out/architectures.txt"
# An iPhone device binary must remain ARM64 even on an Intel build host.
# An executable simulator build must include the host architecture.
required_arch=arm64
if [[ "$target" == simulator ]]; then required_arch="$(uname -m)"; fi
case "$required_arch" in arm64|x86_64) ;; *) echo "Unexpected host architecture" >&2; exit 1 ;; esac
if ! grep -Eq "(^|[[:space:]])$required_arch([[:space:]]|$)" "$out/architectures.txt"; then
  echo "Expected $required_arch for the $target compile product." >&2; exit 1
fi
# Standard archive (preserves bundle structure), intentionally NOT an IPA.
# Never attempt to install this generic unsigned device product.
zip="$out/$target-compile-only-app.zip"
ditto -c -k --keepParent "$app" "$zip"
unzip -tq "$zip"
( cd "$out"; shasum -a 256 "$target-compile-only-app.zip" > SHA256SUMS )
cat > "$out/STATUS.txt" <<STATUS
Native Swift scaffold compile: PASS ($target)
Archive: $target-compile-only-app.zip
Device installation/signing: NOT VERIFIED / NOT AUTHORIZED
Native managed JIT on physical iPhone: NOT VERIFIED
Terraria/tModLoader gameplay: NOT INCLUDED, NOT VERIFIED
STATUS
cat "$out/STATUS.txt"
