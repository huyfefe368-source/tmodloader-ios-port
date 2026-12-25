"""Validate a *pre-signing* compact iPhone RGB app directory, not launch."""
import argparse
import json
import os
import pathlib
import plistlib
import stat
import sys
import verify_ios_binary as v


def validate(bundle, app_id, reference, manifest_path):
    if bundle.is_symlink() or not bundle.is_dir() or bundle.name != "TMLIRGBProbe.app":
        raise ValueError("expected regular TMLIRGBProbe.app directory")
    files = {p.name for p in bundle.iterdir()}
    if not {"Info.plist", "TMLIRGBProbe"} <= files or files - {"Info.plist", "TMLIRGBProbe", "PkgInfo"}:
        raise ValueError("unexpected/missing pre-signing probe payload")
    for p in bundle.iterdir():
        if p.is_symlink() or not stat.S_ISREG(p.stat().st_mode):
            raise ValueError("invalid bundle member")
    with (bundle / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    with manifest_path.open("rb") as stream:
        manifest = plistlib.load(stream)["UIApplicationSceneManifest"]
    if (info.get("CFBundleIdentifier") != app_id or info.get("CFBundleExecutable") != "TMLIRGBProbe"
        or info.get("CFBundlePackageType") != "APPL" or info.get("UIApplicationSceneManifest") != manifest
        or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"] or info.get("UIDeviceFamily") != [1]
        or info.get("LSRequiresIPhoneOS") is not True or info.get("MinimumOSVersion") != "15.0"
        or info.get("UILaunchScreen") != {}
        or set(info.get("UISupportedInterfaceOrientations", [])) != {
            "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}):
        raise ValueError("incorrect device bundle metadata or scene configuration")
    exe = bundle / info["CFBundleExecutable"]
    if not os.access(exe, os.X_OK):
        raise ValueError("bundle executable has no execute permission")
    meta = v.inspect(exe, "executable", reference, 15 << 16)
    return {"status":"valid_pre_signing_bundle", "bundleIdentifier":app_id, "executable":meta,
            "deviceRunVerified":False, "graphicsPresentationVerified":False,
            "jitVerified":False,"gameReady":False}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("bundle", type=pathlib.Path)
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--sha256", required=True)
    p.add_argument("--scene-manifest", required=True, type=pathlib.Path)
    args = p.parse_args()
    try:
        print(json.dumps(validate(args.bundle,args.bundle_id,args.sha256,args.scene_manifest),indent=2))
    except (OSError, ValueError, plistlib.InvalidFileException) as e:
        print("Bundle rejected:", e, file=sys.stderr); sys.exit(1)
