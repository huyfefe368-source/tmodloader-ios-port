#!/usr/bin/env python3
"""Read `xcrun simctl list devices available -j` JSON from stdin; choose an iPhone on iOS 27.2."""
import json
import re
import sys

try:
    devices = json.load(sys.stdin)["devices"]
    matching = []
    for runtime, entries in devices.items():
        if not runtime.endswith(".iOS-27-2"):
            continue
        for d in entries:
            if d.get("isAvailable") is True and d.get("name", "").startswith("iPhone") and re.fullmatch(
                "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", d.get("udid", "")
            ):
                matching.append(d)
    if not matching:
        raise ValueError("No available iPhone simulator running iOS 27.2. Inspect runner image/runtime; no fake test success.")
    matching.sort(key=lambda d: (d["name"] != "iPhone 17", d["name"], d["udid"]))
    print(matching[0]["udid"])
except (ValueError, KeyError, TypeError) as exc:
    print(f"ERROR: simulator selection: {exc}", file=sys.stderr)
    sys.exit(1)
