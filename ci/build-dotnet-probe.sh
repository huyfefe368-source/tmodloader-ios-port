#!/usr/bin/env bash
# Optional simulator-only managed diagnostic. Does not compile/install a handset
# .NET app or change any JIT permissions. Uses Microsoft's supported workload.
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
