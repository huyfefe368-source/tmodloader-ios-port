#!/usr/bin/env python3
"""Inspect Mach-O device arm64 objects/executables without loading any code."""
from __future__ import annotations
import argparse
import hashlib
import json
import pathlib
import struct
import sys

MAX_SIZE = 96 * 1024 * 1024
MH_MAGIC_64 = b"\xcf\xfa\xed\xfe"
CPU_ARM64 = 0x0100000C
MH_OBJECT = 1
MH_EXECUTE = 2
LC_BUILD_VERSION = 0x32
PLATFORM_IOS = 2

def version(v: int) -> str:
    return f"{v >> 16}.{(v >> 8) & 255}.{v & 255}"

def macho(data: memoryview, filetype: int) -> dict:
    if len(data) < 32 or data[:4].tobytes() != MH_MAGIC_64:
        raise ValueError("not little-endian 64-bit Mach-O")
    _, cpu, subtype, kind, ncmds, cmdbytes, _, _ = struct.unpack_from("<8I", data)
    if cpu != CPU_ARM64 or kind != filetype:
        raise ValueError("wrong CPU or Mach-O file type")
    end = 32 + cmdbytes
    if ncmds > 4096 or end > len(data):
        raise ValueError("invalid load command count or size")
    pos = 32
    found = []
    for _ in range(ncmds):
        if pos + 8 > end:
            raise ValueError("truncated load command")
        cmd, size = struct.unpack_from("<II", data, pos)
        if size < 8 or size % 8 or pos + size > end:
            raise ValueError("invalid load command")
        if cmd == LC_BUILD_VERSION:
            if size < 24:
                raise ValueError("truncated build version")
            platform, minos, sdk, ntools = struct.unpack_from("<4I", data, pos+8)
            if 24 + 8*ntools > size:
                raise ValueError("invalid build tools")
            found.append((platform,minos,sdk))
        pos += size
    if pos != end or len(found) != 1:
        raise ValueError("exactly one LC_BUILD_VERSION required")
    platform,minos,sdk = found[0]
    if platform != PLATFORM_IOS:
        raise ValueError(f"not physical iOS target (platform {platform})")
    return {"arch":"arm64","platform":"ios-device","filetype":kind,
            "minos":version(minos),"sdk":version(sdk),"minosNumber":minos}

def archive(data: memoryview) -> list[dict]:
    if data[:8].tobytes() != b"!<arch>\n":
        raise ValueError("not a static ar archive")
    pos = 8
    output = []
    while pos < len(data):
        if pos + 60 > len(data):
            raise ValueError("truncated ar member header")
        hdr = data[pos:pos+60].tobytes()
        if hdr[58:60] != b"\x60\x0a":
            raise ValueError("invalid ar member trailer")
        name = hdr[:16].decode("ascii").rstrip()
        size_txt = hdr[48:58].decode("ascii").strip()
        if not size_txt.isdigit():
            raise ValueError("invalid ar member size")
        size = int(size_txt)
        begin = pos + 60
        finish = begin + size
        if finish > len(data):
            raise ValueError("truncated ar member")
        body = data[begin:finish]
        if name.startswith("#1/"):
            n = int(name[3:])
            if n <= 0 or n > len(body):
                raise ValueError("invalid BSD extended member name")
            name = body[:n].tobytes().rstrip(b"\0").decode("utf-8")
            body = body[n:]
        # Only archive metadata is skipped. All real members must be matching
        # iOS arm64 Mach-O objects, not simulator, macOS, LLVM IR or foreign binaries.
        if name.rstrip("/") not in {"__.SYMDEF", "__.SYMDEF SORTED",
                                    "__.SYMDEF_64", "__.SYMDEF_64 SORTED", ""} \
                and name not in {"/", "//", "/SYM64/"}:
            result = macho(body, MH_OBJECT)
            result["member"] = name[:150]
            output.append(result)
        pos = finish + (size % 2)
    if pos != len(data) or not output:
        raise ValueError("empty or malformed archive")
    return output

def inspect(path: pathlib.Path, kind: str, expected_sha: str | None,
            max_minos: int) -> dict:
    size = path.stat().st_size
    if not 0 < size <= MAX_SIZE:
        raise ValueError("binary outside inspection size bound")
    raw = path.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if expected_sha is not None and digest.lower() != expected_sha.lower():
        raise ValueError("binary SHA-256 mismatch")
    view = memoryview(raw)
    objects = archive(view) if kind == "archive" else [macho(view, MH_EXECUTE)]
    if any(o["minosNumber"] > max_minos for o in objects):
        raise ValueError("minimum iOS version exceeds selected target")
    # Keep evidence compact even for large SDL2 archives.
    return {"status":"match","kind":kind,"sha256":digest,"sizeBytes":size,
            "arch":"arm64","platform":"ios-device",
            "objectCount":len(objects),
            "minos":sorted({o["minos"] for o in objects}),
            "sdk":sorted({o["sdk"] for o in objects}),
            "actualDeviceRunVerified":False,"gameReady":False}

def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("path", type=pathlib.Path)
    p.add_argument("--kind", choices=["archive","executable"], required=True)
    p.add_argument("--expected-sha256")
    p.add_argument("--max-minos", default="15.0.0")
    a=p.parse_args()
    try:
        parts=list(map(int,a.max_minos.split(".")))
        if not 1 <= len(parts) <= 3 or any(n < 0 or n > 255 for n in parts):
            raise ValueError("invalid minimum iOS version")
        parts += [0]*(3-len(parts))
        max_minos=(parts[0]<<16)|(parts[1]<<8)|parts[2]
        print(json.dumps(inspect(a.path,a.kind,a.expected_sha256,max_minos),indent=2))
        return 0
    except (OSError,ValueError,struct.error,UnicodeError) as e:
        print(json.dumps({"status":"rejected","error":str(e),
                          "actualDeviceRunVerified":False,"gameReady":False}))
        return 1

if __name__=="__main__":
    sys.exit(main())
