# tModLoader iOS — independent portability lab

**Status: experimental foundation, NOT a playable Terraria/tModLoader port.** This project is independent of Re-Logic and the tModLoader team. It does not distribute Terraria, game code, game assets, mods, or licensed redistributables.

[Tiếng Việt](README.vi.md)

Goal: investigate bringing the desktop tModLoader experience to ARM64 iOS with actual managed JIT and a touch-first interface, rather than pretending the mobile Terraria application is equivalent.

## What this repository builds

- An iOS diagnostic application using ordinary Xcode build tooling, with private folder selection and explicit bounded ZIP import (not RAR), local content inspection, and clearly labelled runtime/port state.
- A portable managed runtime probe using an original arithmetic fixture. A desktop success is not evidence of iPhone JIT.
- A touch-input mapping prototype, plus tests.
- [Original native FNA3D render probe](graphics/native-render-probe/README.md): pinned backend delivered real Vulkan frames and exact readback on a Linux software renderer. [iPhoneOS static compile/link checkpoint](graphics/ios-native-compile/README.md) uses fixed official public native dependencies; device rendering is not verified.
- [Private desktop build intake](research/owned-desktop-build.md) for already-owned, versioned local inputs, with all official verification preserved.
- A static managed assembly/ABI diagnostic and documented upstream dependency gates; none supply native JIT or a game engine.
- GitHub Actions for standard simulator/device compilation and host tests. No game files, device signing keys, private capabilities, or credentials are included.

## Upstream target

Terraria 1.4.6.2 is the newest public vanilla release as of 2026-12-25; tModLoader stable is still based on Terraria 1.4.4.9. The upstream team is actively working on [1.4.5](https://github.com/tModLoader/tModLoader/issues/5070) and [1.4.6 updates](https://github.com/tModLoader/tModLoader/issues/5607). The stable reference is a compatibility baseline, not a commitment to staying on that version forever.

## Current hard blocker: managed JIT on physical iPhone

The ordinary Microsoft .NET iOS device runtime uses ahead-of-time compilation and/or interpretation because dynamically generated native code is restricted. A successful Xcode build, simulator run or app installation alone does **not** prove the required native JIT. This project deliberately keeps the actual JIT gate unresolved until a supported runtime can demonstrate native managed code compilation on a physical device; it does not silently accept an interpreter as JIT.

Read the [official .NET runtime guidance](https://learn.microsoft.com/dotnet/maui/deployment/runtimes-compilation) and [Apple's device development and debugging guidance](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).

## Project milestones

| Gate | Required evidence |
|---|---|
| G0 | Clean public source, dependency and ownership audit |
| G1 | Native iOS scaffold builds using GitHub Actions |
| G2 | Physical device runs a supported native managed runtime and proves real JIT (not AOT/interpreter, not simulator) |
| G3 | Compatible authorized desktop Terraria assets/binaries, version and ownership checks retained; FNA/SDL backends compile for iOS |
| G4 | Actual tModLoader reaches the main menu without desktop-only initialization failures |
| G5 | A small permitted test mod loads, runs and survives world/save/reload, with validated runtime detours |
| G6 | Touch input, audio, graphics, storage and sustained performance tested on a physical iPhone |

No later gate can be advertised as complete until the corresponding evidence exists. No proprietary Terraria content is included; obtain the appropriate desktop game files through the legitimate distribution channel and retain all upstream ownership verification. This is a source-only research repository, not an official product.

## References

- [tModLoader upstream](https://github.com/tModLoader/tModLoader) (consult upstream licensing and build instructions)
- [FNA upstream](https://github.com/FNA-XNA/FNA)
- [Apple Xcode Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

See `research/` for detailed feasibility notes and `ci/` for validation.
