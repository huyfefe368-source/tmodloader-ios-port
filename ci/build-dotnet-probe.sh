#!/usr/bin/env bash
# Optional managed simulator and unsigned device-target compile diagnostics.
# Never signs, installs or changes JIT permissions. Uses Microsoft's supported workload.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${RUNNER_TEMP:=${TMPDIR:-/tmp}}"
out="$RUNNER_TEMP/ci-output/dotnet-probe"
mkdir -p "$out"
# This isolated working directory fixes SDK selection even on a runner that also
# contains later .NET SDKs. No repository source or global settings are changed.
selection="$(mktemp -d "$RUNNER_TEMP/tmli-dotnet10-XXXXXX")"
trap 'rm -rf "$selection"' EXIT
cd "$selection"
printf '%s\n' '{"sdk":{"version":"10.0.405","rollForward":"disable"}}' > global.json
if [[ "$(dotnet --version)" != "10.0.405" ]]; then
    echo "Expected SDK 10.0.405 (Xcode 27.2 workload compatibility)." >&2; exit 1
fi
{
  dotnet --version
  xcodebuild -version
  xcrun --sdk iphonesimulator --show-sdk-version
  uname -m
} | tee "$out/environment.txt"
dotnet workload install ios --version 10.0.405.1 2>&1 | tee "$out/workload-install.log"
dotnet workload --info | tee "$out/workload-info.txt"
# Portable static assembly/callback harness; no iOS device execution.
dotnet run --project "$root/runtime/ManagedBoundary.HostTest/ManagedBoundary.HostTest.csproj" -c Release 2>&1 | tee "$out/managed-boundary-host.log"
dotnet build "$root/runtime/DeviceProbe/DeviceProbe.csproj" -c Release \
    -r iossimulator-arm64 -p:EnableCodeSigning=false 2>&1 | tee "$out/build.log"
# Bound product discovery to this project and simulator RID (never select device output).
app="$(python3 - "$root/runtime/DeviceProbe/bin/Release" <<'PY'
from pathlib import Path
import sys
base = Path(sys.argv[1])
found = [p for p in base.glob("net10.0-ios*/iossimulator-arm64/DeviceProbe.app") if p.is_dir()]
if len(found) != 1:
    sys.exit("Expected exactly one freshly compiled simulator DeviceProbe.app")
print(found[0])
PY
)"
exe="$(python3 "$root/ci/verify_product.py" "$app" --platform simulator --kind managed)"
xcrun lipo -archs "$exe" | tee "$out/architectures.txt"
grep -Eq '(^|[[:space:]])arm64([[:space:]]|$)' "$out/architectures.txt"
ditto -c -k --keepParent "$app" "$out/dotnet-simulator-compile-only-app.zip"
unzip -tq "$out/dotnet-simulator-compile-only-app.zip"
( cd "$out"; shasum -a 256 dotnet-simulator-compile-only-app.zip > SHA256SUMS )
echo "Optional managed diagnostic simulator compile: PASS. Physical native JIT, device signing/install, and gameplay: NOT VERIFIED." | tee "$out/STATUS.txt"

# Compile the ordinary managed device target separately. No installable package.
device_out="$out/device"
device_src="$selection/runtime/DeviceProbe"
boundary_src="$selection/runtime/ManagedBoundary"
mkdir -p "$device_out" "$device_src" "$boundary_src"
printf '%s\n' 'Managed ios-arm64 device-target compile: NOT VERIFIED; inspect build log.' > "$device_out/STATUS.txt"
cp "$root/runtime/DeviceProbe/"{DeviceProbe.csproj,Info.plist} "$root/runtime/DeviceProbe/"*.cs "$device_src/"
cp "$root/runtime/ManagedBoundary/"{ManagedBoundary.csproj,ManagedBoundaryProbe.cs} "$boundary_src/"
xcrun --sdk iphoneos --show-sdk-version | tee "$device_out/sdk.txt"
dotnet build "$device_src/DeviceProbe.csproj" -c Release -r ios-arm64 \
  -p:EnableCodeSigning=false -p:BuildIpa=false -p:ArchiveOnBuild=false \
  2>&1 | tee "$device_out/build.log"
app="$(python3 - "$device_src/bin/Release" <<'PYDEVICE'
from pathlib import Path
import sys
base = Path(sys.argv[1])
found = [p for p in base.glob("net10.0-ios*/ios-arm64/DeviceProbe.app") if p.is_dir()]
if len(found) != 1:
    sys.exit("Expected exactly one fresh ios-arm64 DeviceProbe.app")
print(found[0])
PYDEVICE
)"
exe="$(python3 "$root/ci/verify_product.py" "$app" --platform device --kind managed)"
xcrun lipo -archs "$exe" | tee "$device_out/architectures.txt"
[[ "$(cat "$device_out/architectures.txt")" == arm64 ]]
xcrun otool -arch arm64 -l "$exe" > "$device_out/load-commands.txt"
awk '$1=="cmd"{v=($2=="LC_BUILD_VERSION")} v&&$1=="platform"{n++;if($2!="2"&&toupper($2)!="IOS")bad=1;v=0} END{exit !(n==1&&!bad)}' "$device_out/load-commands.txt"
[[ -z "$(find "$selection/runtime" \( -name '*.ipa' -o -name '*.xcarchive' \) -print -quit)" ]]
shasum -a 256 "$exe" | awk '{print $1}' > "$device_out/executable.sha256"
printf '%s\n' 'Managed ios-arm64 device-target compile: PASS (not signed or installed; no native JIT/device/gameplay proof; binary not distributed)' | tee "$device_out/STATUS.txt"
