# Legacy FNA native stack audit and renderer gate

The project lock selects desktop tModLoader `v2026.10.3.1` (34c42cd, base
Terraria 1.4.4.9, net8.0). **This is not the current upstream FNA/SDL3 path.**

## Source-only verification

The hashes in `native-stack.lock.json` were verified against the official
[release](https://github.com/tModLoader/tModLoader/releases/tag/v2026.10.3.1),
[exact tML Git tree](https://api.github.com/repos/tModLoader/tModLoader/git/trees/34c42cdbe34c8f7c4eff72d318710768acd31928),
[exact FNA lib tree](https://api.github.com/repos/tModLoader/FNA/git/trees/401fc6a512d2630002eebbf8692fa3419d51f847),
and [FNA3D tree](https://api.github.com/repos/FNA-XNA/FNA3D/git/trees/a5b6c07b89fd48cf64e310d86f0be3108e76f21b).
Official commits contain managed SDL2 bindings; the native SDL2 and MoltenVK
builds are independent dependencies, not those gitlinks.

Run from a future copy of this project against an **existing, authorized,
fully initialized upstream source checkout** (not this launcher checkout):

```sh
python3 graphics/legacy-probe/check_stack.py /absolute/path/to/upstream-tModLoader
# 0: source match only; 1: mismatch/missing submodule; 2: audit unavailable
(cd graphics/legacy-probe && PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v)
```

The audit reads commit identities, gitlinks, and a bounded allowlist of
committed FNA files. It does not fetch, clone, update submodules, execute source,
read proprietary files, or change checkout state. It rejects paths outside the
provided checkout. It always reports iOS rendering, device JIT and game readiness
as false: a source signature is not a running GPU or runtime test. The separate
unit tests test the auditor against synthetic/mocked checkout state, not real
iPhone rendering.

## Exact platform boundary

- In the [pinned FNA3D 23.10.0 native project](https://github.com/FNA-XNA/FNA3D/blob/a5b6c07b89fd48cf64e310d86f0be3108e76f21b/Xcode-iOS/FNA3D.xcodeproj/project.pbxproj),
  the iOS configuration enables its Vulkan driver and MojoShader's SPIR-V
  profile, not the newer SDL_GPU/Metal driver. FNA3D's pinned Vulkan implementation
  calls SDL2 Vulkan surface/loader APIs. The upstream [pinned header](https://github.com/FNA-XNA/FNA3D/blob/a5b6c07b89fd48cf64e310d86f0be3108e76f21b/include/FNA3D.h)
  establishes the 23.10.0 API; the source requires SDL2 >= 2.26.0.
- Native SDL2 2.28.2 [official tag](https://github.com/libsdl-org/SDL/tree/release-2.28.2)
  was resolved to the recorded commit. It is only a candidate late-2023
  compatibility baseline; not demonstrated to compile or work with Xcode 27/iOS
  27. Its [UIKit Vulkan loader](https://github.com/libsdl-org/SDL/blob/031912c4b6c5db80b443f04aa56fec3e4e645153/src/video/uikit/SDL_uikitvulkan.m)
  looks for the Vulkan loader entry point. Verify public MoltenVK linkage from
  a normal signed bundle; never fetch/execute a library at runtime from elsewhere.
- MoltenVK provides Vulkan calls through public Metal APIs. The [official
  integration guide](https://github.com/KhronosGroup/MoltenVK/blob/main/Docs/MoltenVK_Runtime_UserGuide.md)
  describes normal iOS static or supported framework packaging. Pick and pin a
  released MoltenVK source/library compatible with the intended Xcode SDK and
  SDL2 loader, preserve notices, and record exact device/simulator slices and
  symbol resolution. No compatible build or iOS result has yet been verified.
- Scene lifecycle is a separate blocker with the intended latest SDK:
  candidate SDL2's [UIKit app delegate](https://github.com/libsdl-org/SDL/blob/031912c4b6c5db80b443f04aa56fec3e4e645153/src/video/uikit/SDL_uikitappdelegate.m)
  uses UIApplicationMain and contains no UIScene implementation. Audit/update
  the SDL2 version or upstream-compatible scene lifecycle for current Xcode/iOS
  before attempting launch; see [Apple's scene migration guidance](https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle).
  Do not try to sidestep supported platform rules. The old SDL2-compatible
  library behavior in a newer source release must be checked rather than assumed.
- Newer FNA/SDL3's SDL_GPU Metal path is a separate dependency-migration
  experiment. It must not be swapped into the existing managed SDL2 bindings or
  reported as pinned stable tML compatibility.

## Proposed first real native renderer probe (not yet built)

On the next authorized **Mac/Xcode** development session, use only the pinned
open-source FNA3D/SDL2 stack and an original native sample. This avoids game
assets, .NET or game/mod/JIT requirements. Do not alter the current launcher or
launchReady flag just because this native-only gate passes.

1. Build the pinned FNA3D Vulkan backend for explicit iOS simulator and iPhone
   arm64 targets, matching the chosen SDL2/MoltenVK versions and public linkage.
   Validate archive/platform slices separately, and capture exact build flags,
   logs, linked versions, and provenance. The upstream historical Xcode recipe
   is dated; do not assert it works on the latest Xcode unchanged.
2. On the supported SDL startup/main event thread, initialize SDL video. Call
   FNA3D_PrepareWindowAttributes before creating the SDL window using the
   returned flags; FNA3D_CreateDevice with original RGBA8 color backbuffer and
   no depth buffer/MSAA. Force/select Vulkan explicitly only if the pinned
   source/backend supports it. Verify actual FNA3D_LinkedVersion == 231000,
   SDL2 major/version, non-null device and expected backbuffer size.
3. Clear the backbuffer with a small original color test pattern; present via
   FNA3D_SwapBuffers, verify actual visible color changes and GPU/backend logs.
   In a later stage, use original generated geometry/texture through the
   managed FNA Game/SpriteBatch after its own supported runtime is proven;
   check RGBA channel readback on a bounded target. A successfully completed
   native initialization call is not proof of a drawn frame.
4. Support only the foreground window, suspend rendering on background/focus
   loss, reload/update window/drawable and render geometry on resize, and
   connect the existing touch module's safe-point coordinates to this *same*
   surface. Do not create a second Metal swapchain or renderer over FNA3D.
5. Separately verify an actual signed run on an owned iPhone/iPad. A simulator
   run is simulator evidence, never device GPU or native-JIT evidence. No
   Terraria content, boot, mods, or ownership checks are involved in this probe.

The exact tML-compatible runtime and mandatory physical-device JIT gate are
independent of the graphics gate; a working renderer would solve neither.
