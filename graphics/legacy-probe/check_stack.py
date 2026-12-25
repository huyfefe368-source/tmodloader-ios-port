#!/usr/bin/env python3
"""Read-only pin and source audit of an existing authorized tML checkout.
No fetch/clone, no submodule update, no game content or credentials accessed.
Exit 0 only for fully initialized correctly pinned source stack, not iOS compatibility.
"""
from __future__ import annotations
import argparse
import json
import pathlib
import re
import subprocess
import sys

LOCK = pathlib.Path(__file__).with_name("native-stack.lock.json")
SHA = re.compile(r"^[0-9a-f]{40}$")
# Probe only specifically nominated open-source FNA/SDL metadata, not game code.
CHECKS = [
    ("FNA", "FNA.Core.csproj",
     ("<TargetFrameworks>net8.0</TargetFrameworks>", "SDL2_FNAPlatform.cs"), ()),
    ("FNA", ".gitmodules", ("lib/SDL2-CS", "lib/FNA3D"), ()),
    ("FNA/lib/FNA3D", "include/FNA3D.h",
     (r"#define\s+FNA3D_MAJOR_VERSION\s+23",
      r"#define\s+FNA3D_MINOR_VERSION\s+10",
      r"#define\s+FNA3D_PATCH_VERSION\s+0"), ()),
    ("FNA/lib/FNA3D", "src/FNA3D.c",
     ("SDL_VERSION_ATLEAST(2, 26, 0)", "FNA3D_DRIVER_VULKAN"), ()),
    ("FNA/lib/FNA3D", "Xcode-iOS/FNA3D.xcodeproj/project.pbxproj",
     ("FNA3D_DRIVER_VULKAN", "SUPPORT_PROFILE_SPIRV=1", "SUPPORT_PROFILE_METAL=0"),
     ("FNA3D_DRIVER_SDL,", "FNA3D_DRIVER_OPENGL,")),
    ("FNA/lib/FNA3D", "src/FNA3D_Driver_Vulkan.c",
     ("SDL_Vulkan_LoadLibrary", "SDL_Vulkan_CreateSurface"), ()),
    ("FNA/lib/FNA3D/Vulkan-Headers", "include/vulkan/vulkan_core.h",
     ("#define VK_HEADER_VERSION 165", "VK_MAKE_VERSION(1, 2, VK_HEADER_VERSION)"), ())
]

def relpath(value: str) -> pathlib.PurePosixPath:
    p = pathlib.PurePosixPath(value)
    if p.is_absolute() or ".." in p.parts:
        raise ValueError("Unsafe relative path in lock")
    return p

def child(root: pathlib.Path, rel: str) -> pathlib.Path:
    p = root.joinpath(*relpath(rel).parts).resolve()
    if not p.is_relative_to(root):
        raise ValueError("Submodule path resolves outside checkout")
    return p

def git(repo: pathlib.Path, *args: str) -> str:
    p = subprocess.run(["git", "-C", str(repo), *args],
        check=True, capture_output=True, text=True, timeout=15,
        env={"PATH": __import__("os").environ.get("PATH", "/usr/bin:/bin"),
             "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"})
    return p.stdout.strip()

def head(repo: pathlib.Path) -> str | None:
    # git -C empty subdirectory would otherwise discover the parent repo.
    if not (repo / ".git").exists():
        return None
    return git(repo, "rev-parse", "--verify", "HEAD")

def gitlink(repo: pathlib.Path, path: str) -> str | None:
    out = git(repo, "ls-tree", "HEAD", "--", str(relpath(path)))
    # ls-tree path is controlled by the committed manifest (never instructions).
    if not out or "\n" in out or "\t" not in out:
        return None
    meta, found = out.split("\t", 1)
    parts = meta.split()
    if len(parts) != 3 or parts[:2] != ["160000", "commit"] or found != path:
        return None
    return parts[2] if SHA.fullmatch(parts[2]) else None

def source_blob(repo: pathlib.Path, rel: str) -> str:
    # Read committed bytes only (working tree may be stale/dirty).
    name = "HEAD:" + str(relpath(rel))
    size = int(git(repo, "cat-file", "-s", name))
    if not 0 < size <= 2_000_000:
        raise ValueError("Source marker blob size outside expected range")
    return git(repo, "show", name)

def marker(text: str, spec: str) -> bool:
    return bool(re.search(spec, text)) if spec.startswith(r"#define\s") else spec in text

def audit(root: pathlib.Path, lock: dict) -> dict:
    root = root.resolve(strict=True)
    expected = lock["upstream"]["commit"]
    links = lock["gitlinks"]
    if not SHA.fullmatch(expected) or any(not SHA.fullmatch(row["commit"]) for row in links):
        raise ValueError("Invalid pinned commit")
    root_head = head(root)
    repos: dict[str, pathlib.Path] = {"": root}
    heads: dict[str, str | None] = {"": root_head}
    gitlinks = []
    for row in links:
        path, parent, linkname, commit = row["path"], row["parent"], row["gitlink"], row["commit"]
        expected_path = str(relpath(parent) / relpath(linkname))
        if path != expected_path or parent not in repos or path in repos:
            raise ValueError("Invalid submodule topology")
        p = child(root, path)
        repos[path] = p
        actual_link = gitlink(repos[parent], linkname) if heads[parent] else None
        actual_head = head(p)
        heads[path] = actual_head
        gitlinks.append({
            "path": path, "expected": commit, "treeGitlink": actual_link,
            "treeMatches": actual_link == commit, "checkedOutCommit": actual_head,
            "checkoutMatches": actual_head == commit,
            "status": "match" if actual_link == commit and actual_head == commit
                else "not-initialized" if actual_head is None else "mismatch"
        })
    markers = []
    for repo, rel, wanted, forbidden in CHECKS:
        if not heads.get(repo):
            markers.append({"repo": repo, "path": rel, "status": "not-initialized"})
            continue
        try:
            text = source_blob(repos[repo], rel)
            missing = [m for m in wanted if not marker(text, m)]
            unexpected = [m for m in forbidden if marker(text, m)]
            markers.append({"repo": repo, "path": rel,
                "status": "match" if not missing and not unexpected else "needs-review",
                "missing": missing, "unexpected": unexpected})
        except (OSError, ValueError, subprocess.SubprocessError):
            markers.append({"repo": repo, "path": rel, "status": "not-inspected"})
    source_ok = (root_head == expected and all(g["status"] == "match" for g in gitlinks)
                 and all(m["status"] == "match" for m in markers))
    return {
        "sourcePinMatches": source_ok,
        "checkedUpstreamCommit": root_head,
        "expectedUpstreamCommit": expected,
        "gitlinks": gitlinks,
        "markers": markers,
        "iosGraphicsReady": False,
        "deviceJitVerified": False,
        "gamePortReady": False,
        "scope": "source-only audit; not a renderer run"
    }

def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("checkout", type=pathlib.Path)
    args = p.parse_args()
    try:
        result = audit(args.checkout, json.loads(LOCK.read_text(encoding="utf-8")))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(json.dumps({"status": "unavailable", "error": type(exc).__name__,
                          "iosGraphicsReady": False, "deviceJitVerified": False}))
        return 2
    print(json.dumps(result, indent=2))
    return 0 if result["sourcePinMatches"] else 1

if __name__ == "__main__":
    sys.exit(main())
