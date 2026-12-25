# Real game startup evidence

This is a diagnostic launcher, not a playable game. No Terraria executable,
generated proprietary source, game content or music is included in this repository.

Initial build baseline: tModLoader v2026.10.3.1
(34c42cdbe34c8f7c4eff72d318710768acd31928), Terraria 1.4.4.9, .NET 8.
The pinned runtime's vanilla installation checks are separate from the build
baseline. A local manifest does not establish compatibility or ownership.

## Required sequence

1. An authorized owner supplies a compatible desktop client and legitimate
   content privately. Follow upstream verification and contributor guide.
2. Use a separate private checkout pinned to the official commit and submodules.
   Keep generated source and proprietary binaries out of public CI/artifacts.
   Upstream CI also identifies an official standalone dedicated server source;
   a server is not the client/game, and its availability has not been rechecked.
3. Confirm desktop startup using upstream's supported launcher.
4. Establish genuine iOS ARM64 managed runtime and native JIT on hardware via
   supported means. An interpreter, unsigned compile or simulator is not JIT
   evidence. Standard iOS runtimes do not establish this required gate.
5. Integrate pinned FNA/SDL native graphics, platform lifecycle, input and
   filesystem; test actual XNB, shaders and audio with authorized local data.
6. Preserve official ownership checks. Record completion of InstallVerifier,
   EngineInit, Main creation, content initialization, and ModContent.Load.
7. Observe an actual menu frame and use Single Player on hardware to open a
   world, move, save, and reload.
8. Test a permitted real mod, touch, sound, performance and memory on hardware.

## References

- https://github.com/tModLoader/tModLoader/wiki/tModLoader-guide-for-contributors
- https://github.com/tModLoader/tModLoader/blob/v2026.10.3.1/.github/workflows/build.yml
- https://github.com/tModLoader/tModLoader/blob/v2026.10.3.1/patches/tModLoader/Terraria/Program.cs.patch
- https://learn.microsoft.com/en-us/dotnet/maui/deployment/runtimes-compilation
- See graphics/legacy-probe/README.md for the exact renderer dependency audit.

No playable iOS port exists in this repository until evidence of the above.
