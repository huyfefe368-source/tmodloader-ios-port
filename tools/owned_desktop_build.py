#!/usr/bin/env python3
"""Private, local-only desktop baseline build for the pinned tML source.

Never downloads, unpacks, copies, launches, signs or uploads game files. It
does not run upstream setup (which can retrieve missing binaries). Run only
with your own legitimately supplied desktop installation, an independently
prepared private checkout, restored dependencies and a disconnected build
machine. Metadata/path checks are not ownership or playable-iOS evidence.
"""
from __future__ import annotations
import argparse
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

PIN = "34c42cdbe34c8f7c4eff72d318710768acd31928"
# Exact gitlink in the pinned parent commit; not the nested FNA lib tree.
FNA_PIN = "2d16be6c66ffa9a157ff1bb50ffe215558b40394"
TAG = "v2026.10.3.1"
GAME_VERSION = "1.4.4.9"
PROJECTS = (
    "tModCodeAssist/tModCodeAssist/tModCodeAssist.csproj",
    "tModCodeAssist/tModCodeAssist.CodeFixes/tModCodeAssist.CodeFixes.csproj",
    "src/tModLoader/Terraria/Terraria.csproj",
)
VERSIONED_FILES = (
    "Terraria_v1.4.4.9_win.exe", "TerrariaServer_v1.4.4.9_win.exe",
)
PUBLIC_ROOT = Path(__file__).resolve().parent.parent
IDENTITY_PROJECT = Path(__file__).resolve().with_name("verify_owned_identity.proj")
SETUP_OUTPUT_NAME = "tMLMod.targets"
SETUP_OUTPUT_SOURCE = "patches/tModLoader/Terraria/release_extras/tMLMod.targets"
SETUP_OUTPUT_MAX_BYTES = 1_048_576
WORKSPACE_NS = "http://schemas.microsoft.com/developer/msbuild/2003"
WORKSPACE_FIELDS = {"BranchName", "CommitSHA", "TerrariaSteamPath", "tModLoaderSteamPath"}
CI_VARIABLES = ("CI", "GITHUB_ACTIONS", "GITLAB_CI", "TF_BUILD",
                "BUILD_BUILDID", "JENKINS_URL", "TEAMCITY_VERSION", "BUILDKITE", "CIRCLECI")



class Blocked(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise Blocked(reason)


def directory(value):
    p = Path(value).resolve(strict=True)
    require(p.is_dir(), "Expected an existing directory.")
    # Avoid ambiguous MSBuild item/property metacharacters. Spaces are fine.
    require(not re.search(r'[;@$%*?"\'\r\n<>|]', str(p)),
            "Unsupported path characters. Use an ordinary local directory.")
    return p


def nested_file(root, rel, directory=False):
    p = root
    for part in Path(rel).parts:
        require(part not in ("..", ".", ""), "Invalid relative path.")
        p = p / part
        require(not p.is_symlink(), "Symbolic link not accepted: " + rel)
    require(p.is_dir() if directory else p.is_file() and p.stat().st_size > 0,
            "Missing local input: " + rel)
    return p


def disjoint(*paths):
    for i, left in enumerate(paths):
        for right in paths[i + 1:]:
            require(not (left == right or left in right.parents or right in left.parents),
                    "Input, output, private checkout and public source must be separate.")


def bounded_text(path, maximum):
    require(path.stat().st_size <= maximum, "Oversize metadata: " + path.name)
    return path.read_text(encoding="utf-8-sig")


def owned_game(game):
    nested_file(game, "Terraria.exe")
    nested_file(game, "Content/Images", directory=True)


def source_inputs(game):
    owned_game(game)
    for name in VERSIONED_FILES:
        nested_file(game, name)
    # The official pinned provider may download missing server code and
    # framework references. This helper never invokes that provider/setup.


def run_metadata(command, cwd, env=None):
    result = subprocess.run(command, cwd=cwd, check=True, text=True,
                            capture_output=True, timeout=30, env=env)
    return result.stdout.rstrip("\r\n")


def check_checkout(checkout):
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0")
    def git(*args):
        return run_metadata(["git", "-C", str(checkout), *args], checkout, env)
    require(Path(git("rev-parse", "--show-toplevel")).resolve() == checkout,
            "Input must be the root of the private upstream checkout.")
    require(git("rev-parse", "HEAD") == PIN, "Upstream commit differs from pin.")
    require(not git("status", "--porcelain", "--untracked-files=no"),
            "Tracked source is modified. Use an unchanged baseline checkout.")
    lines = git("submodule", "status", "--recursive").splitlines()
    require(bool(lines) and all(line.startswith(" ") for line in lines),
            "Submodule not initialized or differs from its gitlink.")
    rows = [line.strip().split() for line in lines]
    require(any(len(row) >= 2 and row[0] == FNA_PIN and row[1] == "FNA"
                for row in rows), "Pinned FNA submodule missing.")
    nested_file(checkout, "FNA/FNA.Core.csproj")


def read_workspace_values(text):
    # Pinned WorkspaceInfo.cs emits a single MSBuild property group with
    # four text fields. Treat even a locally generated .targets file as
    # executable build configuration: reject everything else before build.
    require("<!DOCTYPE" not in text.upper() and "<!ENTITY" not in text.upper()
            and "<![CDATA[" not in text, "Unsupported workspace XML declarations.")
    body = re.sub(r"^<\?xml\s+[^?]*\?>", "", text, count=1)
    require("<?" not in body, "Unsupported workspace processing instruction.")
    parser = ET.iterparse(io.StringIO(text), events=("start-ns", "end"))
    namespaces = [value for event, value in parser if event == "start-ns"]
    node = parser.root
    def tag(name):
        return "{" + WORKSPACE_NS + "}" + name
    def blank(value):
        return value is None or not value.strip()
    require(namespaces == [("", WORKSPACE_NS)] and node.tag == tag("Project")
            and node.attrib == {"ToolsVersion": "14.0"}
            and blank(node.text) and blank(node.tail) and len(node) == 1,
            "Unexpected WorkspaceInfo Project structure.")
    group = node[0]
    require(group.tag == tag("PropertyGroup") and not group.attrib
            and blank(group.text) and blank(group.tail)
            and len(group) == len(WORKSPACE_FIELDS),
            "Unexpected WorkspaceInfo PropertyGroup structure.")
    values = {}
    for item in group:
        name = item.tag.removeprefix("{" + WORKSPACE_NS + "}")
        value = item.text
        require(item.tag == tag(name) and name in WORKSPACE_FIELDS
                and name not in values and not item.attrib and len(item) == 0
                and blank(item.tail) and isinstance(value, str) and bool(value)
                and value.strip() == value and not re.search(r'[;@$%*?"\'\r\n<>|]|[\x00-\x1f]', value),
                "Unexpected WorkspaceInfo property or expression.")
        values[name] = value
    require(set(values) == WORKSPACE_FIELDS, "WorkspaceInfo properties incomplete.")
    require(re.fullmatch(r"[\w./-]{1,256}", values["BranchName"]) is not None,
            "Unsupported workspace branch name.")
    return values


def verify_workspace(checkout, game, output):
    path = nested_file(checkout, "src/WorkspaceInfo.targets")
    values = read_workspace_values(bounded_text(path, 65_536))
    require(values["CommitSHA"] == PIN, "Workspace generated for another commit.")
    require(Path(values["TerrariaSteamPath"]).is_absolute() and
            Path(values["TerrariaSteamPath"]).resolve(strict=True) == game,
            "Upstream workspace uses a different owned installation.")
    require(Path(values["tModLoaderSteamPath"]).is_absolute() and
            Path(values["tModLoaderSteamPath"]).resolve(strict=True) == output,
            "Upstream workspace output is not the requested private directory.")
    for rel in PROJECTS:
        nested_file(checkout, rel)
        nested_file(checkout, str(Path(rel).parent / "obj/project.assets.json"))


def package_files(root):
    nested_file(root, "tModLoader.dll")
    deps = nested_file(root, "tModLoader.deps.json")
    config = nested_file(root, "tModLoader.runtimeconfig.json")
    nested_file(root, "Libraries/Native", directory=True)
    obj = json.loads(bounded_text(config, 65_536))
    runtime = obj.get("runtimeOptions", {}) if isinstance(obj, dict) else {}
    require(isinstance(runtime, dict) and runtime.get("tfm") == "net8.0",
            "Managed runtime target is not net8.0.")
    deps_obj = json.loads(bounded_text(deps, 8_388_608))
    info = deps_obj.get("runtimeTarget", {}) if isinstance(deps_obj, dict) else {}
    target = info.get("name", "") if isinstance(info, dict) else ""
    require(isinstance(target, str) and ".NETCoreApp,Version=v8.0" in target,
            "Managed dependency manifest is not the pinned framework.")
    return {"desktopPackageShape": "present", "targetFramework": "net8.0"}


def dotnet_sdk(checkout):
    dotnet = shutil.which("dotnet")
    require(bool(dotnet), ".NET SDK not available.")
    version = run_metadata([dotnet, "--version"], checkout)
    require(bool(re.fullmatch(r"8\.0\.\d+(?:[-.\w]+)?", version)),
            "Pinned desktop baseline requires a local .NET 8 SDK.")
    return dotnet, version


def verify_versions(dotnet, game):
    # Upstream TryCheckVersion reads the CLR assembly manifest version with
    # AssemblyName.GetAssemblyName, not FileVersion/ProductVersion resources.
    # Standard MSBuild metadata operation only. Never loads or runs Terraria.
    for name in VERSIONED_FILES:
        path = nested_file(game, name)
        run_metadata([dotnet, "msbuild", str(IDENTITY_PROJECT), "-nologo",
                      "-v:q", "-t:VerifyIdentity", "-p:InputFile=" + str(path),
                      "-p:ExpectedVersion=" + GAME_VERSION], PUBLIC_ROOT)


def require_private_environment():
    require(not any(os.environ.get(name, "").strip().lower() not in ("", "0", "false", "no", "off")
                    for name in CI_VARIABLES),
            "Never process game inputs in automated CI.")


def verify_fresh_output(checkout, output):
    # Official TargetsFilesUpdater.Listen writes this one tracked text file
    # when setup assigns WorkspaceInfo's tModLoaderSteamPath. A successful
    # setup therefore need not leave an entirely empty output directory.
    # The pinned tracked checkout is verified by report() before this check.
    entries = list(output.iterdir())
    if not entries:
        return
    require(len(entries) == 1 and entries[0].name == SETUP_OUTPUT_NAME,
            "Private output must be fresh except for the official setup targets file.")
    candidate = nested_file(output, SETUP_OUTPUT_NAME)
    require(candidate.stat().st_nlink == 1,
            "Private setup targets file cannot be hard-linked.")
    canonical = nested_file(checkout, SETUP_OUTPUT_SOURCE)

    def same_text(path):
        # Match upstream ReadAllText -> WriteAllText: UTF-8 BOM may be
        # normalized, but line endings and all other text must be exact.
        # Bound every read; do not parse or execute the targets file.
        with path.open("rb") as stream:
            data = stream.read(SETUP_OUTPUT_MAX_BYTES + 1)
        require(len(data) <= SETUP_OUTPUT_MAX_BYTES,
                "Oversize official setup targets file.")
        return data.decode("utf-8-sig")

    require(same_text(candidate) == same_text(canonical),
            "Private output setup targets differ from the pinned canonical text.")


def private_build(checkout, game, output, dotnet):
    require_private_environment()
    verify_fresh_output(checkout, output)
    verify_versions(dotnet, game)
    for rel in PROJECTS:
        # No implicit NuGet restore; missing cache is a real blocker.
        subprocess.run([dotnet, "build", str(checkout / rel), "-c", "Release",
                        "--no-restore"], cwd=checkout, check=True, timeout=1200)
    return package_files(output)


def report(args):
    require_private_environment()
    game = directory(args.owned_game_dir)
    result = {"upstreamReferenceTag": TAG, "ownershipVerified": False,
              "releaseTagVerified": False, "iosJitVerified": False,
              "iosPlayable": False, "desktopLaunchVerified": False}
    if args.release_dir:
        require(not args.build and not args.private_output,
                "Release check is read-only; no build/output arguments.")
        release = directory(args.release_dir)
        disjoint(PUBLIC_ROOT, game, release)
        owned_game(game)
        result.update(package_files(release))
        result["status"] = "desktop-release-shape-only"
        return result
    require(args.private_output, "Private source mode requires --private-output.")
    checkout = directory(args.source_checkout)
    output = directory(args.private_output)
    disjoint(PUBLIC_ROOT, game, checkout, output)
    source_inputs(game)
    check_checkout(checkout)
    verify_fresh_output(checkout, output)
    # Do not run setup in this helper. It can remove generated source, derive
    # ownership material and retrieve missing files. The owner must complete
    # the upstream supported setup in their own offline private environment.
    verify_workspace(checkout, game, output)
    dotnet, sdk = dotnet_sdk(checkout)
    result["localSdk"] = sdk
    if not args.build:
        verify_versions(dotnet, game)
        result["status"] = "desktop-build-preflight"
        return result
    require(args.confirm_owned_offline, "Explicit confirmation required for a local private build.")
    result.update(private_build(checkout, game, output, dotnet))
    result["status"] = "desktop-build-completed-not-launched"
    return result


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--owned-game-dir", required=True)
    m = p.add_mutually_exclusive_group(required=True)
    m.add_argument("--release-dir", help="Already obtained, unpacked local release; no download.")
    m.add_argument("--source-checkout", help="Already generated exact private upstream checkout.")
    p.add_argument("--private-output")
    p.add_argument("--build", action="store_true", help="Run local no-restore desktop build.")
    p.add_argument("--confirm-owned-offline", action="store_true",
                   help="Confirm owned files, private checkout and offline machine.")
    try:
        result = report(p.parse_args(argv))
    except (Blocked, OSError, ValueError, ET.ParseError, subprocess.SubprocessError) as exc:
        reason = str(exc) if isinstance(exc, Blocked) else type(exc).__name__
        print(json.dumps({"status": "blocked", "reason": reason,
                          "ownershipVerified": False, "iosPlayable": False}))
        return 2
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
