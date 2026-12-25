#!/usr/bin/env bash
# XCTest on a supported hosted simulator; never treats it as iPhone JIT proof.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
: "${RUNNER_TEMP:=${TMPDIR:-/tmp}}"
out="$RUNNER_TEMP/ci-output/xctest"
derived="$(mktemp -d "$RUNNER_TEMP/tmli-xctest-XXXXXX")"
mkdir -p "$out"
project="$(python3 -c 'import json;print(json.load(open("ci/public-source-manifest.json"))["xcode"]["project"])')"
scheme="$(python3 -c 'import json;print(json.load(open("ci/public-source-manifest.json"))["xcode"]["scheme"])')"
xcodebuild -version | tee "$out/xcode.txt"
xcrun simctl list devices available -j > "$out/simulators.json"
id="$(python3 ci/select_simulator.py < "$out/simulators.json")"
# Shutdown only the disposable selected CI simulator, never delete devices.
trap 'xcrun simctl shutdown "$id" >/dev/null 2>&1 || :; rm -rf "$derived"' EXIT
xcodebuild test -project "$project" -scheme "$scheme" -configuration Debug \
    -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$derived" \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$out/test.log"
echo "Simulator XCTest passed. Physical iOS native JIT, installation and gameplay remain unverified." | tee "$out/STATUS.txt"
