#!/usr/bin/env python3
"""Prepare reviewed, pinned public dependencies in a fresh external build directory.

No source is executed here. Offline supplied archives are supported; --fetch
explicitly downloads only the fixed official URLs and verifies every byte
before extraction. No proprietary game files or private API package.
"""
from __future__ import annotations
import argparse
import collections
import hashlib
import json
import os
import pathlib
import plistlib
import re
import shutil
import sys
import tarfile
import urllib.request

from verify_ios_binary import inspect

LOCK = pathlib.Path(__file__).with_name("ios-native-deps.lock.json")
SHA = re.compile(r"^[0-9a-f]{64}$")
MAX_EXTRACTED = 180_000_000

def safe_relative(name: str) -> pathlib.PurePosixPath:
    p=pathlib.PurePosixPath(name)
    if (not name or name.startswith("/") or "\\" in name or ".." in p.parts
            or any(ord(c)<32 for c in name)):
        raise ValueError("unsafe archive path")
    return p

def validate_file(path: pathlib.Path, size: int, sha: str) -> None:
    if path.stat().st_size != size or not SHA.fullmatch(sha):
        raise ValueError("archive size or digest metadata mismatch: "+path.name)
    h=hashlib.sha256()
    with path.open("rb") as f:
        for b in iter(lambda:f.read(1<<20), b""):h.update(b)
    if h.hexdigest()!=sha:
        raise ValueError("archive SHA256 mismatch: "+path.name)

def fetch(entry: dict, dst: pathlib.Path) -> None:
    url=entry["url"]
    # A committed, fixed manifest. Never take arbitrary URLs from arguments.
    if not (url.startswith("https://codeload.github.com/") or
            url.startswith("https://github.com/KhronosGroup/MoltenVK/releases/download/")):
        raise ValueError("unexpected archive origin")
    h=hashlib.sha256();total=0
    with urllib.request.urlopen(urllib.request.Request(url,headers={
        "User-Agent":"tmli-native-compile-only"}),timeout=60) as src, dst.open("xb") as out:
        while True:
            b=src.read(1<<20)
            if not b:break
            total+=len(b)
            if total > entry["size"]:
                raise ValueError("archive exceeded locked size")
            h.update(b);out.write(b)
    if total!=entry["size"] or h.hexdigest()!=entry["sha256"]:
        raise ValueError("download failed locked digest/size: "+entry["key"])

def extract_source(archive: pathlib.Path, dest: pathlib.Path, key: str) -> int:
    total=0;count=0
    dest.mkdir(parents=True,exist_ok=True)
    with tarfile.open(archive,"r:*") as t:
        roots=set()
        for m in t:
            p=safe_relative(m.name)
            if not p.parts:raise ValueError("empty tar path")
            roots.add(p.parts[0])
            if len(p.parts)==1:
                if not m.isdir():raise ValueError("unexpected archive root entry")
                continue
            rel=pathlib.PurePosixPath(*p.parts[1:])
            out=dest.joinpath(*rel.parts)
            if not out.resolve().is_relative_to(dest.resolve()):
                raise ValueError("path escape")
            if m.isdir():
                out.mkdir(parents=True,exist_ok=True);continue
            # Exact SDL release has two irrelevant Android-project symlinks.
            # No symlink is ever extracted, preserving an isolated tree.
            if m.issym() and key=="sdl2" and str(rel) in {
                    "android-project-ant/AndroidManifest.xml","android-project-ant/src"}:
                continue
            if not m.isfile():raise ValueError("unexpected nonregular tar entry: "+str(rel))
            total+=m.size
            if m.size > 25_000_000 or total > MAX_EXTRACTED:
                raise ValueError("archive extraction bound exceeded")
            out.parent.mkdir(parents=True,exist_ok=True)
            with t.extractfile(m) as f,out.open("xb") as o:shutil.copyfileobj(f,o)
            if m.mode & 0o100:out.chmod(0o700)
            count+=1
        if len(roots)!=1 or count==0:raise ValueError("malformed source archive")
    return count

def extract_molten(archive:pathlib.Path, dest:pathlib.Path, entry:dict) -> dict:
    dest.mkdir()
    static=entry["staticXCFramework"]
    expected_members={
        entry["library"]:"libMoltenVK.a",
        static+"/Info.plist":"Info.plist",
        "MoltenVK/LICENSE":"LICENSE"
    }
    with tarfile.open(archive,"r:*") as t:
        for src,dst in expected_members.items():
            m=t.getmember(src)
            if not m.isfile() or m.size>15_000_000:raise ValueError("invalid MoltenVK member")
            with t.extractfile(m) as f,(dest/dst).open("xb") as out:shutil.copyfileobj(f,out)
    plist=plistlib.loads((dest/"Info.plist").read_bytes())
    avail=plist.get("AvailableLibraries")
    if not isinstance(avail,list) or len(avail)!=1:
        raise ValueError("unexpected XCFramework slice count")
    a=avail[0]
    if (a.get("LibraryIdentifier")!="ios-arm64" or a.get("SupportedPlatform")!="ios"
        or a.get("SupportedPlatformVariant") is not None or a.get("SupportedArchitectures")!=["arm64"]
        or a.get("LibraryPath")!="libMoltenVK.a"):
        raise ValueError("unexpected non-device XCFramework metadata")
    return inspect(dest/"libMoltenVK.a","archive",entry["librarySha256"],15<<16)

def verify_recipe(fna:pathlib.Path, cmake:pathlib.Path) -> dict:
    """Assert the hand-authored target matches the pinned upstream iOS recipe."""
    source=cmake.read_text(encoding="utf-8")
    lists=[]
    for name in ("TMLI_FNA3D_IOS_SOURCES","TMLI_FNA3D_IOS_DEFINES"):
        m=re.search(r"set\("+name+r"\s*(.*?)\)",source,re.S)
        if not m:raise ValueError("missing exact build recipe list")
        lists.append(m.group(1).split())
    sources,defines=lists
    xcode=(fna/"Xcode-iOS/FNA3D.xcodeproj/project.pbxproj").read_text()
    part=xcode.split("/* Begin PBXSourcesBuildPhase section */",1)[1]
    expected=re.findall(r"/\* ([^*]+\.c) in Sources \*/",part.split("runOnlyForDeploymentPostprocessing",1)[0])
    flags=re.search(r"GCC_PREPROCESSOR_DEFINITIONS = \((.*?)\);",xcode,re.S)
    if not flags:raise ValueError("missing upstream Xcode definitions")
    expected_defines=[s.strip().strip(",").strip('"') for s in flags.group(1).splitlines() if s.strip()]
    if (collections.Counter(expected)!=collections.Counter(pathlib.Path(s).name for s in sources)
        or collections.Counter(expected_defines)!=collections.Counter(defines)
        or not all((fna.joinpath(*safe_relative(s).parts)).is_file() for s in sources)):
        raise ValueError("pinned source/define recipe mismatch")
    return {"sourceCount":len(sources),"defineCount":len(defines),"status":"match"}

def prepare(out:pathlib.Path, archive_dir:pathlib.Path|None, do_fetch:bool) -> dict:
    out=out.resolve()
    # Never place third-party source/binaries under the source repository.
    # Determine repo root from committed project layout when available.
    repo=LOCK.parents[2]
    if (repo/"ci"/"public-source-manifest.json").is_file() and out.is_relative_to(repo):
        raise ValueError("dependency output must be outside repository")
    out.mkdir(parents=True,exist_ok=False)
    lock=json.loads(LOCK.read_text(encoding="utf-8"))
    counts={}
    if do_fetch:
        archive_dir=out/"archives"
        archive_dir.mkdir()
    assert archive_dir is not None
    molten=None
    for entry in lock["assets"]:
        p=archive_dir/safe_relative(entry["file"])
        if do_fetch:fetch(entry,p)
        validate_file(p,entry["size"],entry["sha256"])
        dst=out.joinpath(*safe_relative(entry["destination"]).parts)
        if entry["key"]=="moltenvk":molten=extract_molten(p,dst,entry)
        else:counts[entry["key"]]=extract_source(p,dst,entry["key"])
    # Verify critical compile-version and source-mode boundaries.
    fna=(out/"FNA3D/include/FNA3D.h").read_text()
    for name,n in [("MAJOR",23),("MINOR",10),("PATCH",0)]:
        if not re.search(r"#define\s+FNA3D_"+name+r"_VERSION\s+"+str(n)+r"\b",fna):
            raise ValueError("wrong FNA3D source version")
    xcode=(out/"FNA3D/Xcode-iOS/FNA3D.xcodeproj/project.pbxproj").read_text()
    if not all(m in xcode for m in ["FNA3D_DRIVER_VULKAN","SUPPORT_PROFILE_SPIRV=1","SUPPORT_PROFILE_METAL=0"]):
        raise ValueError("unexpected pinned FNA3D iOS backend")
    sdl=(out/"SDL2/include/SDL_version.h").read_text()
    for name,n in [("MAJOR_VERSION",2),("MINOR_VERSION",32),("PATCHLEVEL",10)]:
        if not re.search(r"#define\s+SDL_"+name+r"\s+"+str(n)+r"\b",sdl):
            raise ValueError("wrong SDL source version")
    app=(out/"SDL2/src/video/uikit/SDL_uikitappdelegate.m").read_text()
    win=(out/"SDL2/src/video/uikit/SDL_uikitwindow.m").read_text()
    scene=any(marker in app+win for marker in ["UIScene","UIWindowScene"])
    if scene:raise ValueError("SDL scene marker differs from reviewed source pin")
    return {"status":"dependencies-verified","sourceFiles":counts,"moltenVK":molten,
            "pinnedRecipe":verify_recipe(out/"FNA3D",LOCK.with_name("CMakeLists.txt")),
            "sceneLifecycle":"BLOCKED: pinned SDL2 has no UIScene implementation",
            "iosCompileVerified":False,"iosRunVerified":False,"gameReady":False}

def main()->int:
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out",type=pathlib.Path,required=True,help="fresh external directory")
    g=p.add_mutually_exclusive_group(required=True)
    g.add_argument("--archive-dir",type=pathlib.Path)
    g.add_argument("--fetch",action="store_true")
    a=p.parse_args()
    try:
        print(json.dumps(prepare(a.out,a.archive_dir,a.fetch),indent=2));return 0
    except (OSError,ValueError,KeyError,tarfile.TarError,UnicodeError) as e:
        print(json.dumps({"status":"dependency-rejected","error":str(e),
                          "iosCompileVerified":False,"gameReady":False}))
        return 1
if __name__=="__main__":
    sys.exit(main())
