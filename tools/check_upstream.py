#!/usr/bin/env python3
"""Source-only audit: check an existing authorized upstream tModLoader checkout."""
from __future__ import annotations
import argparse
import json
import pathlib
import subprocess
import sys

LOCK = pathlib.Path(__file__).resolve().parents[1] / "research" / "upstream.lock.json"

# These are source compatibility questions, not a patch or ownership bypass.
CHECKS = [
    ("managed-runtime", "patches/TerrariaNetCore/Configuration.targets.patch", ("net8.0",)),
    ("mod-assembly-loading", "patches/tModLoader/Terraria/ModLoader/Core/AssemblyManager.cs", ("AssemblyLoadContext", "LoadFromStream")),
    ("bootstrap", "patches/tModLoader/Terraria/ModLoader/ModLoader.cs", ("EngineInit",)),
]

def git_head(root: pathlib.Path) -> str:
    p = subprocess.run(["git", "-C", str(root), "rev-parse", "HEAD"], check=True,
                       text=True, capture_output=True, timeout=15)
    return p.stdout.strip()

def audit(root: pathlib.Path, expected: str) -> dict:
    root = root.resolve(strict=True)
    current = git_head(root)
    checks = []
    for name, rel, markers in CHECKS:
        path = root / rel
        # Only read the specifically nominated open-source source files.
        if path.is_file() and not path.is_symlink() and path.stat().st_size <= 4_000_000:
            if not path.resolve().is_relative_to(root):
                checks.append({"name": name, "status": "not-inspected", "path": rel})
                continue
            text = path.read_text(encoding="utf-8", errors="replace")
            missing = [m for m in markers if m not in text]
            checks.append({"name": name, "path": rel, "status": "marker-present" if not missing else "needs-review",
                           "missing": missing})
        else:
            checks.append({"name": name, "path": rel, "status": "needs-review", "missing": list(markers)})
    return {"sourceCommitMatchesPin": current == expected, "checkedCommit": current, "expectedCommit": expected,
            "checks": checks,
            "physicalDeviceJit": "unverified",
            "proprietaryGameAssetsReadOrRequired": False,
            "gamePortReady": False}

def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("checkout", type=pathlib.Path, help="An existing upstream tModLoader Git checkout")
    args = p.parse_args()
    try:
        expected = json.loads(LOCK.read_text())["upstream"]["commit"]
        result = audit(args.checkout, expected)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(json.dumps({"status": "audit-unavailable", "error": type(exc).__name__}))
        return 2
    print(json.dumps(result, indent=2))
    return 0 if result["sourceCommitMatchesPin"] else 1

if __name__ == "__main__":
    sys.exit(main())
