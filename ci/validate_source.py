#!/usr/bin/env python3
"""Fail-closed public source/manifest review for the independent iOS lab.

Not a license oracle or secret scanner. It never downloads or executes input,
does not inspect the contents of blocked credential files, and cannot prove
iPhone-native JIT, device installation, or Terraria ownership.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

MANIFEST = "ci/public-source-manifest.json"
MAX_BYTES = 8 * 1024 * 1024
FORBIDDEN_SUFFIXES = {
    ".ipa", ".app", ".xcarchive", ".dmg", ".exe", ".dll", ".so", ".dylib",
    ".a", ".lib", ".o", ".obj", ".framework", ".xcframework", ".tmod", ".xnb",
    ".p8", ".p12", ".pfx", ".mobileprovision", ".provisionprofile", ".cer",
    ".crt", ".der", ".key", ".pem", ".jks", ".keystore", ".entitlements",
    ".zip", ".7z", ".rar", ".tar", ".gz", ".tgz", ".bz2", ".xz", ".bin", ".pyc", ".pyo",
}
FORBIDDEN_PARTS = {"content", "terrariaassets", "gameassets", "_codesignature", "xcuserdata", "__pycache__"}
FORBIDDEN_NAMES = {
    "id_rsa", "id_ed25519", "credentials.json", "secrets.json",
    "google-services.json", "googleservice-info.plist", "embedded.mobileprovision",
    ".ds_store",
}
RESOURCE_SUFFIXES = {
    ".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".ico", ".icns", ".heic",
    ".tif", ".tiff", ".bmp", ".wav", ".mp3", ".ogg", ".m4a", ".aiff", ".caf",
    ".mp4", ".mov", ".mkv", ".ttf", ".otf", ".woff", ".woff2", ".pdf",
}
LICENSES = {"MIT", "CC0-1.0", "CC-BY-4.0", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "OFL-1.1"}
EXPECTED_POLICY = {
    "kind": "source-only-portability-scaffold",
    "playableTerrariaPort": False,
    "physicalDeviceJitVerified": False,
    "deviceSignedForInstallation": False,
    "includesTerrariaBinariesOrAssets": False,
}
UPSTREAM_POLICY = {
    "redistributeTerraria": False,
    "retainUpstreamOwnershipChecks": True,
    "mandatoryPhysicalDeviceJit": True,
    "acceptAotOrInterpreterAsJit": False,
    "deviceJitEvidence": "unverified",
    "automatedPublicCIContainsGameAssets": False,
}
SKIP_LOCAL_DIRS = {".git", ".build", "DerivedData", "bin", "obj", "artifacts", "__pycache__", ".pytest_cache"}
OPAQUE_MAGIC = (
    b"\x7fELF", b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf",
    b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce", b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca", b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca",
    b"PK\x03\x04", b"PK\x05\x06", b"\x1f\x8b", b"7z\xbc\xaf\x27\x1c",
    b"Rar!\x1a\x07",
)


def safe_rel(value):
    if not isinstance(value, str) or not value or "\\" in value or any(ord(c) < 32 for c in value):
        return None
    p = PurePosixPath(value)
    if p.is_absolute() or any(x in ("", ".", "..") for x in value.split("/")) or p.as_posix() != value:
        return None
    return p


def git_files(root: Path):
    """Only tracked paths, including ignored files accidentally force-added."""
    top = subprocess.run(["git", "-C", str(root), "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True, check=False)
    if top.returncode or Path(top.stdout.strip()).resolve() != root.resolve():
        raise ValueError("--tracked requires a Git checkout whose root is --root")
    data = subprocess.check_output(["git", "-C", str(root), "ls-files", "--stage", "-z"])
    rows = []
    for record in data.split(b"\0"):
        if not record:
            continue
        meta, path = record.split(b"\t", 1)
        mode, _hash, stage = meta.decode("ascii").split()
        rows.append((os.fsdecode(path), mode, stage))
    return rows


def local_files(root: Path):
    rows = []
    for directory, dirs, files in os.walk(root, followlinks=False):
        here = Path(directory)
        for name in dirs[:]:
            p = here / name
            if p.is_symlink():
                rows.append((p.relative_to(root).as_posix(), "120000", "0"))
                dirs.remove(name)
            elif name in SKIP_LOCAL_DIRS:
                dirs.remove(name)
        for name in files:
            p = here / name
            rows.append((p.relative_to(root).as_posix(), "120000" if p.is_symlink() else "100644", "0"))
    return rows


def forbidden(name):
    p = PurePosixPath(name)
    parts = [part.casefold() for part in p.parts]
    if any(part in FORBIDDEN_PARTS for part in parts):
        return "game-data, device-signing or Xcode user directory"
    if any(PurePosixPath(part).suffix in FORBIDDEN_SUFFIXES for part in parts):
        return "compiled/game/archive/signing file type is not permitted in source-only repository"
    if any(part in FORBIDDEN_NAMES or part == ".env" or part.startswith(".env.") for part in parts):
        return "credential/personal signing data filename is not permitted"
    return None


def json_file(path):
    def unique(pairs):
        d = {}
        for k, v in pairs:
            if k in d:
                raise ValueError(f"duplicate JSON key {k!r}")
            d[k] = v
        return d
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def validate(root: Path, tracked: bool):
    errors = []
    checked = set()
    folded = set()
    resources = set()
    root = root.resolve()
    try:
        rows = git_files(root) if tracked else local_files(root)
    except (OSError, subprocess.CalledProcessError, ValueError) as exc:
        return [str(exc)], 0, 0

    all_names = {r[0] for r in rows}
    for name, mode, stage in rows:
        p = safe_rel(name)
        if p is None:
            errors.append(f"{name!r}: invalid relative source path")
            continue
        if stage != "0" or mode not in {"100644", "100755"}:
            errors.append(f"{name}: unmerged/symlink/submodule/nonregular content is not allowed")
            continue
        if name.casefold() in folded:
            errors.append(f"{name}: case-insensitive duplicate path (breaks macOS checkout)")
            continue
        folded.add(name.casefold())
        issue = forbidden(name)
        if issue:
            errors.append(f"{name}: {issue}; remove it from the public source")
            continue  # in particular, never open files resembling credentials
        f = root / p
        if f.is_symlink() or not f.is_file() or not f.resolve().is_relative_to(root):
            errors.append(f"{name}: missing or nonregular file inside source checkout")
            continue
        if any((root / PurePosixPath(*p.parts[:i])).is_symlink() for i in range(1, len(p.parts))):
            errors.append(f"{name}: symlinked directory is not permitted")
            continue
        try:
            if f.stat().st_size > MAX_BYTES:
                errors.append(f"{name}: source-only file exceeds 8 MiB; review provenance, not a public build payload")
                continue
            with f.open("rb") as stream:
                prefix = stream.read(8)
            if prefix.startswith(OPAQUE_MAGIC):
                errors.append(f"{name}: archive/executable binary signature is not permitted")
                continue
            checked.add(name)
            if p.suffix.casefold() in RESOURCE_SUFFIXES:
                resources.add(name)
            if p.suffix.casefold() == ".plist":
                with f.open("rb") as stream:
                    plistlib.load(stream)
            if p.name == "Contents.json" and any(s.casefold().endswith(".xcassets") for s in p.parts):
                obj = json_file(f)
                if not isinstance(obj, dict):
                    raise ValueError("asset catalog Contents.json is not an object")
                for value in obj.values():
                    if not isinstance(value, list):
                        continue
                    for item in value:
                        if not isinstance(item, dict) or "filename" not in item:
                            continue
                        raw = item["filename"]
                        if not isinstance(raw, str) or safe_rel(raw) is None or "/" in raw:
                            errors.append(f"{name}: asset catalog reference must be a single local filename")
                            continue
                        target = (p.parent / raw).as_posix()
                        if target not in all_names:
                            errors.append(f"{name}: missing source asset {target}")
        except (OSError, ValueError, plistlib.InvalidFileException) as exc:
            errors.append(f"{name}: unreadable or invalid source metadata ({type(exc).__name__})")

    def require_file(name, label):
        p = safe_rel(name)
        if p is None:
            errors.append(f"{label}: invalid relative path {name!r}")
            return None
        if name not in checked:
            errors.append(f"{label}: required validated source file missing: {name}")
            return None
        return root / p

    file = require_file(MANIFEST, "source manifest")
    if file is None:
        return errors, len(checked), len(resources)
    try:
        m = json_file(file)
    except (OSError, ValueError) as exc:
        errors.append(f"{MANIFEST}: invalid JSON ({exc})")
        return errors, len(checked), len(resources)
    if not isinstance(m, dict):
        return errors + [f"{MANIFEST}: expected a JSON object"], len(checked), len(resources)
    if set(m) != {"schemaVersion", "xcode", "upstreamLock", "artifactPolicy", "resources"} or type(m.get("schemaVersion")) is not int or m.get("schemaVersion") != 1:
        errors.append(f"{MANIFEST}: unexpected schema; expected schemaVersion=1 and documented fields")
    policy = m.get("artifactPolicy")
    if not isinstance(policy, dict) or set(policy) != set(EXPECTED_POLICY) or any(
        type(policy.get(k)) is not type(v) or policy.get(k) != v for k, v in EXPECTED_POLICY.items()
    ):
        errors.append(f"{MANIFEST}: artifact policy must explicitly deny playable-port, physical-device JIT, device signing and game-assets claims")
    x = m.get("xcode")
    if not isinstance(x, dict) or set(x) != {"project", "scheme", "product", "testTarget"}:
        errors.append(f"{MANIFEST}: xcode must define project, scheme, product and testTarget")
    else:
        project = safe_rel(x["project"])
        scheme = x["scheme"]
        product = x["product"]
        target = x["testTarget"]
        safe_name = lambda v: isinstance(v, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", v) is not None
        if project is None or project.suffix != ".xcodeproj":
            errors.append(f"{MANIFEST}: xcode.project must point to a repository .xcodeproj")
        elif not safe_name(scheme):
            errors.append(f"{MANIFEST}: invalid xcode scheme name")
        else:
            require_file((project / "project.pbxproj").as_posix(), "Xcode project")
            sc = require_file((project / "xcshareddata" / "xcschemes" / f"{scheme}.xcscheme").as_posix(), "shared Xcode scheme")
            if sc:
                try:
                    tree = ET.parse(sc).getroot()
                    if tree.tag != "Scheme" or tree.find("BuildAction") is None:
                        errors.append(f"{sc.relative_to(root)}: shared scheme lacks BuildAction")
                    if safe_name(target):
                        refs = tree.findall(".//TestAction//BuildableReference")
                        if not any(r.get("BlueprintName") == target for r in refs):
                            errors.append(f"{sc.relative_to(root)}: shared scheme lacks XCTest target {target}")
                except (ET.ParseError, OSError):
                    errors.append(f"{sc.relative_to(root)}: invalid shared scheme XML")
        if not isinstance(product, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*\.app", product):
            errors.append(f"{MANIFEST}: xcode.product must be an app bundle basename")
        if not safe_name(target):
            errors.append(f"{MANIFEST}: invalid XCTest target name")
        if not any(n.startswith("app/") and n.endswith(".swift") for n in checked):
            errors.append("app/: missing Swift source files")

    lock = require_file(m.get("upstreamLock"), "upstream lock")
    if lock:
        try:
            obj = json_file(lock)
            upstream = obj.get("upstream", {})
            if obj.get("schemaVersion") != 1 or upstream.get("repository") != "https://github.com/tModLoader/tModLoader":
                raise ValueError("unexpected lock schema or upstream repository")
            if not isinstance(upstream.get("commit"), str) or not re.fullmatch("[0-9a-f]{40}", upstream["commit"]):
                raise ValueError("missing immutable 40-hex upstream commit")
            if not isinstance(upstream.get("releaseTag"), str) or not upstream["releaseTag"].startswith("v"):
                raise ValueError("missing upstream release tag")
            pol = obj.get("policy", {})
            if any(type(pol.get(k)) is not type(v) or pol.get(k) != v for k, v in UPSTREAM_POLICY.items()):
                raise ValueError("upstream policy does not retain ownership checks and unresolved actual device-JIT gate")
        except (OSError, ValueError, AttributeError) as exc:
            errors.append(f"{lock.relative_to(root)}: {exc}")

    declared = set()
    entries = m.get("resources")
    if not isinstance(entries, list):
        errors.append(f"{MANIFEST}: resources must be an array (empty is valid for source-only UI)")
    else:
        for i, entry in enumerate(entries):
            label = f"{MANIFEST}: resources[{i}]"
            if not isinstance(entry, dict) or set(entry) != {"path", "sha256", "license", "origin"}:
                errors.append(f"{label}: declare exactly path, sha256, license and origin")
                continue
            name = entry["path"]
            f = require_file(name, label)
            if not f:
                continue
            if name in declared:
                errors.append(f"{label}: duplicate resource {name}")
                continue
            declared.add(name)
            if name not in resources:
                errors.append(f"{label}: {name} is not a supported resource file")
            if not isinstance(entry["license"], str) or entry["license"] not in LICENSES:
                errors.append(f"{label}: {name} license is not an approved explicit redistributable license")
            if not isinstance(entry["origin"], str) or not entry["origin"].strip():
                errors.append(f"{label}: document the origin of {name}")
            sha = entry["sha256"]
            if not isinstance(sha, str) or not re.fullmatch("[0-9a-f]{64}", sha) or digest(f) != sha:
                errors.append(f"{label}: {name} SHA-256 mismatch; verify original bytes and provenance")
        for name in sorted(resources - declared):
            errors.append(f"{name}: unlisted media/font/data resource; document provenance and checksum in {MANIFEST} or remove")
    return errors, len(checked), len(resources)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--tracked", action="store_true", help="validate every tracked file; requires Git checkout root")
    args = parser.parse_args()
    errors, count, resources = validate(args.root, args.tracked)
    if errors:
        for e in errors:
            print(f"ERROR: {e}", file=sys.stderr)
        print(f"Source validation failed: {len(errors)} problem(s). No build certification.", file=sys.stderr)
        return 1
    print(f"Public source validation passed: {count} files, {resources} declared media resources.")
    print("Scope: source/manifest hygiene only; no license, device installation or JIT certification.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
