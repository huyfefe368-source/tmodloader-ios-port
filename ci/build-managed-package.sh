#!/usr/bin/env bash
# Only our original source and the supported, pinned .NET iOS workload.
# Does not sign, install, change entitlements or grant executable memory.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${RUNNER_TEMP:?Requires a GitHub macOS runner scratch directory}"
: "${GITHUB_SHA:?Requires current workflow source revision}"
[[ "$GITHUB_SHA" == "$(git -C "$root" rev-parse HEAD)" ]]
[[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch ]]
work="$(mktemp -d "$RUNNER_TEMP/tmli-managed-pkg-XXXXXX")"
ev="$RUNNER_TEMP/ci-output/managed-device-package"
mkdir -p "$ev"
cd "$work"
printf '%s\n' '{"sdk":{"version":"10.0.302","rollForward":"disable"}}' > global.json
[[ "$(dotnet --version)" == 10.0.302 ]]
# Intel hosted Mac, cross-compiling for the same ios-arm64 iPhone.
# Require the vendor-matched SDK/workload/Xcode pair; never suppress its Xcode check.
[[ "$(uname -s)" == Darwin && "$(uname -m)" == x86_64 ]]
xcodebuild -version | tee "$ev/xcode.txt"
grep -Fxq 'Xcode 26.6' "$ev/xcode.txt"
xcrun --sdk iphoneos --show-sdk-version | tee "$ev/iphoneos-sdk.txt"
grep -Fxq '26.5' "$ev/iphoneos-sdk.txt"
dotnet workload install ios --version 10.0.302.0 2>&1 | tee "$ev/workload-install.log"
dotnet workload --info | tee "$ev/workload-info.txt"
sdk_root="$(python3 -c 'import os,shutil;print(os.path.dirname(os.path.realpath(shutil.which("dotnet"))))')"
# Export just the committed original projects (no bin/obj, other working files, secrets or game).
git -C "$root" archive "$GITHUB_SHA" runtime/DeviceProbe runtime/ManagedBoundary runtime/FixtureOriginal runtime/FixtureHost | tar x -C "$work"
dotnet build runtime/FixtureOriginal/FixtureOriginal.csproj -c Release -o "$work/fixture-build"
mkdir "$work/fixture-res"
cp "$work/fixture-build/Tmli.OriginalFixture.dll" "$work/fixture-res/managed-fixture.ilbin"
shasum -a 256 "$work/fixture-res/managed-fixture.ilbin" | awk '{print $1}' > "$work/fixture-res/managed-fixture.sha256"
dotnet run --project runtime/FixtureHost/FixtureHost.csproj -c Release -- "$work/fixture-res" | tee "$ev/fixture-host.txt"
dotnet build runtime/DeviceProbe/DeviceProbe.csproj -c Release -r ios-arm64 \
  -p:TMLIProbeFixtureDir="$work/fixture-res" -p:EnableCodeSigning=false \
  -p:BuildIpa=false -p:ArchiveOnBuild=false 2>&1 | tee "$ev/device-build.log"
apps=("$work"/runtime/DeviceProbe/bin/Release/net10.0-ios*/ios-arm64/DeviceProbe.app)
[[ ${#apps[@]} == 1 && -d "${apps[0]}" ]]
app="${apps[0]}"
exe="$(python3 "$root/ci/verify_product.py" "$app" --platform device --kind managed)"
xcrun otool -L "$exe" | tee "$ev/native-dependencies.txt"
python3 "$root/runtime/verify_managed_notices.py" --dotnet-root "$sdk_root" | tee "$ev/license-pack-provenance.json"
python3 "$root/ci/package_managed_probe.py" --app "$app" --fixture "$work/fixture-res/managed-fixture.ilbin" \
  --notice-dir "$root/runtime/device-probe-notices" --commit "$GITHUB_SHA" --out "$RUNNER_TEMP/managed-probe-artifact" | tee "$ev/package.json"
