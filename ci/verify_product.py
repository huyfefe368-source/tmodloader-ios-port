#!/usr/bin/env python3
"""Check a freshly compiled app bundle, without installing or signing it."""
import argparse
import os
from pathlib import Path, PurePosixPath
import plistlib
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path)
parser.add_argument("--platform", choices=("device", "simulator"), required=True)
parser.add_argument("--kind", choices=("native", "managed"), default="native")
args = parser.parse_args()
app = args.app.resolve()
try:
    if not app.is_dir() or app.suffix != ".app":
        raise ValueError("expected freshly built .app bundle")
    with (app / "Info.plist").open("rb") as f:
        pl = plistlib.load(f)
    expected = "iPhoneOS" if args.platform == "device" else "iPhoneSimulator"
    if pl.get("CFBundleSupportedPlatforms") != [expected]:
        raise ValueError(f"unexpected CFBundleSupportedPlatforms: {pl.get('CFBundleSupportedPlatforms')!r}; wanted {expected}")
    exe = pl.get("CFBundleExecutable")
    if not isinstance(exe, str) or "/" in exe or "\\" in exe or exe in ("", ".", ".."):
        raise ValueError("invalid CFBundleExecutable")
    binary = app / exe
    if not binary.is_file() or binary.is_symlink() or not os.access(binary, os.X_OK):
        raise ValueError("bundle executable missing or not executable")
    if not pl.get("CFBundleIdentifier"):
        raise ValueError("missing bundle identifier")
    for p in app.rglob("*"):
        rel = p.relative_to(app)
        parts = [x.casefold() for x in rel.parts]
        if p.is_symlink():
            if not p.resolve().is_relative_to(app):
                raise ValueError(f"bundle symlink leaves product: {rel}")
        if "content" in parts or "gameassets" in parts or "terrariaassets" in parts:
            raise ValueError(f"unexpected imported game data directory: {rel}")
        if p.name.casefold() in {"embedded.mobileprovision", "terraria.dll", "terraria.exe",
                                    "terrariaserver.dll", "terrariaserver.exe", "tmodloader.dll"}:
            raise ValueError(f"unexpected game or device-provisioning file: {rel}")
        if p.suffix.casefold() in {".xnb", ".tmod", ".ipa", ".p8", ".p12", ".pem", ".key", ".mobileprovision"}:
            raise ValueError(f"unexpected game or signing material in compiled bundle: {rel}")
        if args.kind == "native" and p.suffix.casefold() in {".exe", ".dll"}:
            raise ValueError(f"unexpected managed/game binary in native scaffold: {rel}")
    # stdout is just the validated app executable's path for the build script.
    print(binary)
except (OSError, ValueError, plistlib.InvalidFileException) as exc:
    print(f"ERROR: compile product validation failed: {exc}", file=sys.stderr)
    sys.exit(1)
