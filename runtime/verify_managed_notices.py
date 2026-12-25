#!/usr/bin/env python3
"""Check immutable .NET10 iOS device redistributable notices and actual build packs."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

MANIFEST_SHA256 = "ccc1ced7bd8a8510723a619eba36977ece4adc8cc6f366395330353c54bd5e54"

def digest(path):
    if not path.is_file() or path.is_symlink() or not 0 < path.stat().st_size <= 2_000_000:
        raise ValueError(f"Expected ordinary notice file: {path.name}")
    return hashlib.sha256(path.read_bytes()).hexdigest()

def check(directory, dotnet_root):
    mf = directory / "provenance.json"
    if digest(mf) != MANIFEST_SHA256:
        raise ValueError("Unreviewed device runtime notice manifest")
    obj = json.loads(mf.read_text(encoding="utf-8"))
    entries = {x["filename"]:x for x in obj["licenses"]}
    if set(x.name for x in directory.iterdir()) != set(entries) | {"provenance.json"}:
        raise ValueError("Unexpected or missing notice file")
    for name, x in entries.items():
        path = directory / name
        if digest(path) != x["sha256"] or path.stat().st_size != x["size"]:
            raise ValueError("Changed or missing redistributable notice: " + name)
    if digest(directory.parents[1] / "LICENSE") != entries["project-MIT.txt"]["sha256"]:
        raise ValueError("Project license changed")
    verified = []
    for pack in obj["packs"]:
        version_root = dotnet_root / "packs" / pack["id"] / pack["version"]
        if not version_root.is_dir():
            raise ValueError("Missing reviewed installed workload pack: " + pack["id"] + " " + pack["version"])
        for member, name in pack["noticeMembers"].items():
            if digest(version_root / member) != entries[name]["sha256"]:
                raise ValueError("Installed pack notice differs: " + pack["id"] + "/" + member)
        verified.append({"id":pack["id"],"version":pack["version"],"noticeMembersChecked":len(pack["noticeMembers"])})
    return {"licenseManifestSha256":MANIFEST_SHA256,"noticeCount":len(entries),"installedPacksChecked":verified,
            "scope":"First-party managed diagnostic and official iOS runtime packs only; not a device execution."}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dotnet-root", required=True, type=Path, help="Actual installation containing workload packs/")
    args=parser.parse_args()
    try: report=check(Path(__file__).resolve().parent / "device-probe-notices",args.dotnet_root.resolve())
    except (ValueError,OSError,KeyError) as error:
        print("Managed package license check failed: "+str(error),file=sys.stderr)
        return 1
    print(json.dumps(report,sort_keys=True))
    return 0

if __name__=="__main__":
    sys.exit(main())
