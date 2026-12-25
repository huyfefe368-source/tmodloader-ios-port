# Real private desktop build intake

This adds a **working local build driver**, not another game/menu mock.
The original public source checkout remains unchanged; no actual Terraria
binary, content, audio, generated source, or licensed mod was accessed.

## Two different inputs

1. If the owner already has a legitimately obtained **official unpacked**
   tModLoader v2026.10.3.1 release, no source-generation step is needed for
   its desktop client. The release includes managed tModLoader and desktop
   runtime dependencies; the separately owned vanilla installation and
   Content are still required. The release check is metadata/shape only,
   not a version, authenticity, ownership, compatible-mod or launch check.
2. A source build requires an existing private upstream checkout at pin
   34c42cdbe34c8f7c4eff72d318710768acd31928, exact initialized submodules
   (including FNA gitlink 2d16be6c66ffa9a157ff1bb50ffe215558b40394), the owner's authorized game installation and an
   independently completed official setup. The official provider at this
   commit expects exact local Windows build inputs named
   Terraria_v1.4.4.9_win.exe and TerrariaServer_v1.4.4.9_win.exe. It can
   retrieve missing files automatically, so this tool **does not run
   setup**, provide ownership material, download anything, or rename
   unrelated binaries to pretend they match. Confirm versions with public
   MSBuild assembly metadata before the desktop build. At this pin the
   upstream provider compares the CLR manifest
   `AssemblyName.GetAssemblyName(...).Version` to 1.4.4.9. The native PE
   resource FileVersion/ProductVersion, embedded text, filename and archive
   name are separate metadata and not substitutes. A CLR version match
   establishes version compatibility only, not authenticity or ownership.

Official references: [player installation](https://github.com/tModLoader/tModLoader/wiki/tModLoader-guide-for-players),
[contributor guide](https://github.com/tModLoader/tModLoader/wiki/tModLoader-guide-for-contributors),
[pinned source provider](https://github.com/tModLoader/tModLoader/blob/v2026.10.3.1/setup/Core/TerrariaDecompileExecutableProvider.cs),
[pinned build workflow](https://github.com/tModLoader/tModLoader/blob/v2026.10.3.1/.github/workflows/build.yml).
No package was fetched here.

## Run privately on an owner-controlled, disconnected desktop

All example paths designate already-existing private local directories.
Do not put them in the public repository or public CI.

```sh
python3 tools/owned_desktop_build.py \
  --owned-game-dir /private/owned-Terraria \
  --release-dir /private/official-tModLoader
```

This merely checks basic local desktop package shape and the net8.0
runtime/dependency manifest. It does not execute the package and always
reports ownership, release-tag, launch and iOS/JIT verification as false.

For a private **source build**, first use upstream's approved setup with
lawfully supplied exact local inputs, not this helper. Do so on the
owner-controlled offline machine so missing assets do not trigger external
downloads. Ensure the generated `src/WorkspaceInfo.targets` points to the
same owned installation and a fresh separate private output path, initially
empty before setup. The official [TargetsFilesUpdater](https://github.com/tModLoader/tModLoader/blob/v2026.10.3.1/setup/Core/TargetsFilesUpdater.cs)
copies tracked `release_extras/tMLMod.targets` into this path during setup.
Preflight and build accept an empty directory or exactly that one regular,
nonlinked file with the canonical text (UTF-8 BOM normalization only). Any
other prior build product, subdirectory, link, or changed target is rejected.
Prepare required .NET 8 SDK and NuGet dependency caches separately.
Stable 1.4.4 uses the now-EOL .NET 8 runtime; this is a reference build,
not a recommendation to ship an unsupported runtime.

Read-only preflight:

```sh
python3 tools/owned_desktop_build.py \
  --owned-game-dir /private/owned-Terraria \
  --source-checkout /private/upstream-tModLoader \
  --private-output /private/fresh-output
```

After reviewing those conditions, the owner may explicitly execute the
private local build:

```sh
python3 tools/owned_desktop_build.py \
  --owned-game-dir /private/owned-Terraria \
  --source-checkout /private/upstream-tModLoader \
  --private-output /private/fresh-output \
  --build --confirm-owned-offline
```

The driver calls the three pinned upstream .NET build projects in order,
using `--no-restore`. Missing local dependencies block the operation.
The offline machine is an explicit user prerequisite; the script does
not alter firewall/network/security settings. It rejects automated CI before reading any privately supplied paths,
overlap with public source, unexpected prior output, mismatched workspace paths,
changed tracked upstream sources and mismatched FNA gitlink. The generated
WorkspaceInfo.targets must match the exact pinned XML namespace and
four-property structure; extra executable MSBuild configuration and property
expressions are rejected. Git HEAD and gitlinks cannot authenticate generated
or untracked source. Use a separate fresh checkout and verified official setup;
this driver is not an authenticity or runtime ownership oracle. The metadata
probe uses standard MSBuild GetAssemblyIdentity without launching the
game: [Microsoft documentation](https://learn.microsoft.com/en-us/visualstudio/msbuild/getassemblyidentity-task).

The output is a **private local developer desktop build**, not an official
stable release identity; version stamps and binary integrity require
upstream runtime testing. The script does not launch, transfer or publish
that output. Use upstream's unchanged supported launcher for the actual
desktop smoke test. A successful build cannot prove the port is playable.

## Integration boundary after desktop reference passes

- [FNA's Apple instructions](https://fna-xna.github.io/docs/appendix/Appendix-C:-FNA-on-Apple-Platforms/) support a .NET iOS application
  with FNA and native SDL/graphics/audio libraries built for the device.
  Use the exact legacy SDL2 ABI audited by this project, not unverified SDL3
  substitutions. Preserve the app's supported scene/window lifecycle.
- [.NET native hosting APIs](https://learn.microsoft.com/en-us/dotnet/core/tutorials/netcore-hosting) are framework-dependent desktop hosting APIs:
  embedding a desktop hostfxr in the Swift shell is not a supported iOS
  managed-JIT strategy.
- The public tML managed entrypoint is
  [Program.LaunchGame](https://docs.tmodloader.net/docs/stable/class_program.html).
  When an authorized device runtime exists, adapt the real platform
  bootstrap and native resolver, then preserve the whole upstream
  launch path including InstallVerifier, MonoMod initialization, content
  loading and mod loading. Do not call an inner game loop directly to
  skip initialization or verification.
- The [Microsoft iOS runtime documentation](https://learn.microsoft.com/en-us/dotnet/maui/macios/interpreter?view=net-maui-10.0)
  distinguishes permitted AOT/interpreted execution from native JIT.
  No compliant JIT capability or linked tModLoader engine has been proven
  on the target iPhone. This driver doesn't change this condition.

## Tests

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -v
```

21 synthetic/mocked tests pass on the VPS, including exact build command
ordering and no-restore flag, no release execution, wrong framework,
wrong workspace path, strict XML shape and expression rejection, FNA nested-tree-vs-gitlink mismatch,
missing versioned files, exact CLR-version metadata command, canonical
setup-target output at preflight and build, rejection of extra/mismatched,
linked, oversized or missing-canonical target files, overlap, CI denied in
all private modes and failed build handling. They do not compile, load or verify any real game.
The VPS lacks the necessary .NET 8 SDK and owner-provided game inputs.
