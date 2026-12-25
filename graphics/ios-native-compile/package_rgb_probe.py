#!/usr/bin/env python3
"""Package the original, already-linked ARM64 RGB diagnostic, never a game.

Run only after the native binary and scene gates. This emits a standard
pre-signing Payload/...app container. It does not sign/install/launch it,
grant entitlements or prove rendering on a device.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import stat
import sys
import zipfile

from verify_probe_bundle import validate

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[1]
NAME = "TMLIRGBProbe"
PACKAGE = NAME + "-unsigned.ipa"
BASE = "Payload/" + NAME + ".app/"
NOTICE = BASE + "ThirdPartyNotices/"
DIRECTORIES = ("Payload/", BASE, NOTICE)
MAX_NOTICE_BYTES = 2_000_000
NOTICE_MANIFEST_SHA = "e4330a9feecf0ca6a12562c105a44f26f13a548a62b8bc9063b92a3c6c16812f"
NOTICE_COUNT = 37
MAX_EXECUTABLE_BYTES = 45_000_000
FILENAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\.(txt|md)\Z")
DIGEST = re.compile(r"[0-9a-f]{64}\Z")
COMMIT = re.compile(r"[0-9a-f]{40}\Z")

README = """TMLI original native RGB graphics diagnostic — NOT Terraria or tModLoader.

This archive contains one iPhoneOS ARM64 app, targeting iOS 15 or later.
It requires ordinary Apple development signing, a compatible iPhone and
normal development provisioning before device installation. The archive
does not contain a development signing identity, provisioning profile or
any entitlement modifications. No special installation method is promised.
It is not an install-ready game, and no iPhone rendering or JIT is verified.

The original RGB diagnostic intentionally shows red, green and blue phases,
then an on-device readback report. Record the visible colors, rotation and
background/foreground behaviour separately. The report alone cannot prove
that the colors reached the display. A red FAIL or missing report is not a
pass. Third-party full license and provenance texts accompany the app at
Payload/TMLIRGBProbe.app/ThirdPartyNotices.

Use the repository's documented prepare-probe-xcode.sh workflow on a trusted
Mac with Xcode and your own Apple development team for an ordinary signed
device test. For this pre-signing container an authorized signer must sign
the app before installing; changing the bundle ID may require matching
ordinary development provisioning. No game executable, assets or mods
are included. The ZIP/IPA contents are verified, not a device run.
"""


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def relative_file(root: pathlib.Path, path: str, maximum: int) -> bytes:
    """Read an explicit regular member under a trusted external directory."""
    rel = pathlib.PurePosixPath(path)
    if (rel.is_absolute() or not rel.parts or rel.as_posix() != path
            or any(part in {".",".."} or "\\" in part for part in rel.parts)):
        raise ValueError("unsafe source member")
    current = root.resolve()
    for part in rel.parts:
        current = current / part
        if current.is_symlink():
            raise ValueError("symlink in package input path")
    st = current.stat()
    if not stat.S_ISREG(st.st_mode) or not 0 < st.st_size <= maximum:
        raise ValueError("package input is nonregular or outside size bound")
    data = current.read_bytes()
    if len(data) != st.st_size:
        raise ValueError("changed package input size")
    return data


def notices(dependencies: pathlib.Path, repository: pathlib.Path) -> tuple[dict[str,bytes],dict,bytes]:
    """Review handoff contains license-only data, never executable code.

    Check exact manifest commitment and every text's bytes. Cross-check
    dependency and embedded notices against the actual verified build sources.
    Additional static MoltenVK dependencies' pinned upstream notices have
    been audited and included verbatim; no additional download at package time.
    """
    notice_root=repository/"graphics/ios-native-compile/probe-notices"
    manifest_raw=relative_file(notice_root,"provenance.json",MAX_NOTICE_BYTES)
    if sha(manifest_raw) != NOTICE_MANIFEST_SHA:
        raise ValueError("license provenance manifest SHA-256 mismatch")
    lock=json.loads(manifest_raw)
    if len(lock["licenses"]) != NOTICE_COUNT:
        raise ValueError("wrong notice inventory count")
    result={}
    for item in lock["licenses"]:
        name=item["filename"]
        if not FILENAME.fullmatch(name) or name in result or not DIGEST.fullmatch(item["sha256"]):
            raise ValueError("invalid/duplicate notice commitment")
        raw=relative_file(notice_root,name,MAX_NOTICE_BYTES)
        if len(raw)!=item["size"] or sha(raw)!=item["sha256"]:
            raise ValueError("notice hash or size mismatch: "+name)
        if b"\x00" in raw:
            raise ValueError("nontext notice")
        raw.decode("utf-8")
        source=item["source"]
        if m := re.search(r"local original project (\S+) at [0-9a-f]{40}$",source):
            if raw != relative_file(repository,m.group(1),MAX_NOTICE_BYTES):
                raise ValueError("original license differs from reviewed input: "+name)
        elif m := re.search(r"verified dependency input: (\S+) \(archive SHA256 [0-9a-f]{64}\)$",source):
            if raw != relative_file(dependencies,m.group(1),MAX_NOTICE_BYTES):
                raise ValueError("dependency license differs from built pin: "+name)
        elif m := re.search(r"exact header license block (\S+);",source):
            if raw not in relative_file(dependencies,m.group(1),MAX_NOTICE_BYTES):
                raise ValueError("license block missing from built pin: "+name)
        elif not re.fullmatch(r"https://raw\.githubusercontent\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[0-9a-f]{40}/[A-Za-z0-9_./-]+",source):
            raise ValueError("unrecognized license provenance: "+name)
        result[name]=raw
    if {p.name for p in notice_root.iterdir()}!={*result,"provenance.json"}:
        raise ValueError("unexpected notice directory member")
    return result,lock,manifest_raw


def zip_info(name: str, mode: int) -> zipfile.ZipInfo:
    entry = zipfile.ZipInfo(name, date_time=(1980,1,1,0,0,0))
    entry.create_system = 3
    entry.external_attr = ((stat.S_IFDIR if name.endswith("/") else stat.S_IFREG) | mode) << 16
    if name.endswith("/"):
        entry.external_attr |= 0x10
    entry.compress_type = zipfile.ZIP_DEFLATED
    return entry


def verify_archive(archive: pathlib.Path, entries: dict[str,tuple[bytes,int]]) -> None:
    with zipfile.ZipFile(archive) as z:
        if len(z.namelist()) != len(entries) or set(z.namelist()) != set(entries):
            raise ValueError("unexpected or duplicate IPA contents")
        if z.testzip() is not None:
            raise ValueError("IPA corrupt")
        for name,(raw,mode) in entries.items():
            info = z.getinfo(name)
            actual_mode = info.external_attr >> 16
            kind=stat.S_IFDIR if name.endswith("/") else stat.S_IFREG
            if info.create_system != 3 or actual_mode != kind | mode or info.file_size != len(raw):
                raise ValueError("incorrect IPA member type, mode or size")
            if sha(z.read(name)) != sha(raw):
                raise ValueError("IPA member hash mismatch")


def package(bundle: pathlib.Path, dependencies: pathlib.Path, out: pathlib.Path,
            app_id: str, expected_sha: str, source_commit: str,
            *, repository: pathlib.Path=REPO,
            evidence:pathlib.Path|None=None) -> dict:
    if not DIGEST.fullmatch(expected_sha) or not COMMIT.fullmatch(source_commit):
        raise ValueError("expected exact executable SHA-256 and source commit")
    if not out.is_absolute() or out.resolve().is_relative_to(repository.resolve()):
        raise ValueError("fresh package directory must be absolute and outside source")
    if evidence is not None and out.resolve().is_relative_to(evidence.resolve()):
        raise ValueError("package must not be in text-only evidence")
    cfg = repository / "graphics/ios-native-compile"
    manifest = repository / "graphics/ios-scene-adapter/SceneManifest.plist"
    validated=validate(bundle,app_id,expected_sha,manifest)
    raw_notices,license_lock,manifest_raw=notices(dependencies,repository)
    dep_lock=json.loads((cfg/"ios-native-deps.lock.json").read_text(encoding="utf-8"))
    # Keep all official pin commitments, the license text commitments and
    # the SDL2 alteration attribution together with the binary package.
    provenance = {"sourceCommit":source_commit,"bundle":validated,
        "description":"Independent original diagnostic, not a game.",
        "modifications":"SDL2 2.32.10 was altered with the original single-primary-scene adapter; it is not an unmodified upstream build.",
        "dependencyPins":dep_lock["assets"],"licenseManifestSha256":sha(manifest_raw),
        "licenseTexts":license_lock["licenses"],
        "developmentSigningVerified":False,"deviceRunVerified":False,
        "deviceJitVerified":False,"gameReady":False}
    entries={name:(b"",0o755) for name in DIRECTORIES}
    for p in sorted(bundle.iterdir()):
        data=relative_file(bundle,p.name,MAX_EXECUTABLE_BYTES if p.name==NAME else MAX_NOTICE_BYTES)
        entries[BASE+p.name]=(data,0o755 if p.name==NAME else 0o644)
    if sha(entries[BASE+NAME][0]) != expected_sha:
        raise ValueError("bundle executable changed after verification")
    for name,raw in raw_notices.items():
        entries[NOTICE+name]=(raw,0o644)
    entries[NOTICE+"LICENSE-PROVENANCE.json"]=(manifest_raw,0o644)
    entries[NOTICE+"PROVENANCE.json"]=(json.dumps(provenance,indent=2,sort_keys=True).encode()+b"\n",0o644)
    entries[NOTICE+"README.txt"]=(README.encode(),0o644)
    out.mkdir(parents=True,exist_ok=False)
    archive=out/PACKAGE
    with zipfile.ZipFile(archive,"x",compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
        for name,(data,mode) in sorted(entries.items()):
            z.writestr(zip_info(name,mode),data)
    verify_archive(archive,entries)
    digest=sha(archive.read_bytes())
    (out/"README.txt").write_text(README,encoding="utf-8")
    (out/"SHA256SUMS.txt").write_text(digest+"  "+PACKAGE+"\n",encoding="ascii")
    return {"status":"verified_pre_signing_archive","filename":PACKAGE,
        "sha256":digest,"bytes":archive.stat().st_size,"entryCount":len(entries),
        "licenseTextCount":len(raw_notices),"appExecutableSha256":expected_sha,
        "developmentSigningVerified":False,"deviceRunVerified":False,
        "deviceJitVerified":False,"gameReady":False}


def main()->int:
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ("bundle","dependencies","out","evidence"):
        p.add_argument("--"+arg,type=pathlib.Path,required=True)
    p.add_argument("--bundle-id",required=True)
    p.add_argument("--sha256",required=True)
    p.add_argument("--source-commit",required=True)
    a=p.parse_args()
    try:
        print(json.dumps(package(a.bundle,a.dependencies,a.out,a.bundle_id,a.sha256,
              a.source_commit,evidence=a.evidence),indent=2))
        return 0
    except (OSError,ValueError,KeyError,UnicodeError,zipfile.BadZipFile) as e:
        print("RGB probe package rejected:",e,file=sys.stderr)
        return 1


if __name__=="__main__":
    sys.exit(main())
