#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

dotnet build "$root/RuntimeProbe.csproj" --configuration Release --nologo --output "$scratch/out"
dll="$scratch/out/RuntimeProbe.dll"

# Test native dynamic code on the ordinary desktop runtime only.
dotnet "$dll" --require-jit | tee "$scratch/positive.json"
python3 - "$scratch/positive.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    r = json.load(f)
assert r["scope"] == "desktop-host-only", r
assert r["isDynamicCodeSupported"] is True, r
assert r["isDynamicCodeCompiled"] is True, r
assert r["probeStatus"] == "passed", r
assert r["fixtureResults"] == [13, -5, 7], r
assert r["hostJitProbePassed"] is True, r
assert r["iosDeviceJitVerified"] is False, r
PY

# Test the fail-closed branch with Microsoft's documented feature opt-out,
# in a disposable runtime configuration. This disables dynamic-code support;
# it does not change the machine or grant any permission.
python3 - "$scratch/out/RuntimeProbe.runtimeconfig.json" "$scratch/disabled.runtimeconfig.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    config = json.load(f)
config["runtimeOptions"].setdefault("configProperties", {})[
    "System.Runtime.CompilerServices.RuntimeFeature.IsDynamicCodeSupported"
] = False
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(config, f)
PY
set +e
dotnet exec --runtimeconfig "$scratch/disabled.runtimeconfig.json" "$dll" --require-jit > "$scratch/negative.json"
rc=$?
set -e
cat "$scratch/negative.json"
if [[ "$rc" -ne 2 ]]; then
    echo "Expected exit 2 when runtime dynamic-code support is disabled; got $rc" >&2
    exit 1
fi
python3 - "$scratch/negative.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    r = json.load(f)
assert r["isDynamicCodeSupported"] is False, r
assert r["probeStatus"] == "skipped-dynamic-code-unavailable", r
assert r["fixtureResults"] is None, r
assert r["hostJitProbePassed"] is False, r
assert r["iosDeviceJitVerified"] is False, r
PY

echo "Desktop runtime smoke passed (including no-dynamic-code fail-closed path)."
