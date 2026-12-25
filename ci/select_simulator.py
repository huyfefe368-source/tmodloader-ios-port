#!/usr/bin/env python3
"""Read `xcrun simctl list devices available -j` JSON from stdin; choose an available iPhone on the newest installed iOS runtime (>=16)."""
import json
import re
import sys

try:
    devices = json.load(sys.stdin)["devices"]
    matching = []
    for runtime, entries in devices.items():
        version = re.search(r"\.iOS-(\d+)(?:-(\d+))?(?:-(\d+))?$", runtime)
        if not version:
            continue
        key = tuple(int(v or 0) for v in version.groups())
        if key < (16, 0, 0):
            continue
        for d in entries:
            if d.get("isAvailable") is True and d.get("name", "").startswith("iPhone") and re.fullmatch(
                "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", d.get("udid", "")
            ):
                matching.append((key, d))
    if not matching:
        raise ValueError("No available iPhone simulator running iOS 16 or later. Inspect runner image/runtime; no fake test success.")
    matching.sort(key=lambda x: (tuple(-v for v in x[0]), x[1]["name"] != "iPhone 17", x[1]["name"], x[1]["udid"]))
    print(matching[0][1]["udid"])
except (ValueError, KeyError, TypeError) as exc:
    print(f"ERROR: simulator selection: {exc}", file=sys.stderr)
    sys.exit(1)
