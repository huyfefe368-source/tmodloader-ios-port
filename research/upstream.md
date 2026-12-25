# Upstream compatibility audit

Verified against the published stable release [v2026.10.3.1](https://github.com/tModLoader/tModLoader/releases/tag/v2026.10.3.1) (commit `34c42cdbe34c8f7c4eff72d318710768acd31928`), based on Terraria 1.4.4.9. Stable uses [net8.0 and AnyCPU](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/TerrariaNetCore/Configuration.targets.patch), which is not equivalent to iOS ARM64 support. .NET 8 [ended support on November 10, 2026](https://learn.microsoft.com/en-us/lifecycle/products/microsoft-net-and-net-core); a supported iOS runtime must be evaluated separately, including the newer upstream 1.4.5 branch's .NET 10 changes.

## Copyright and ownership

tModLoader's [MIT license](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/LICENSE) covers the upstream patches, not the proprietary Terraria game. See [terms](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/TERMS_OF_USE.md) and [official contributor guide](https://github.com/tModLoader/tModLoader/wiki/tModLoader-guide-for-contributors). The stable build requires owner-provided legitimate Terraria_1.4.4.9.exe and TerrariaServer_1.4.4.9.exe; upstream's current [runtime InstallVerifier](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/ModLoader/Engine/InstallVerifier.cs) separately verifies the desktop vanilla 1.4.5.8 installation. The [content manager](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/Main.TML.cs) requires authorized Content. Do not distribute these inputs or derived vanilla source. This research does not change verification or pretend a mobile purchase proves desktop ownership.

## Startup path and blockers

1. Desktop shell scripts launch `dotnet tModLoader.dll`.
2. [MonoLaunch](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/MonoLaunch.cs.patch) calls [Program.LaunchGame](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/Program.cs.patch), parses arguments and initializes platform services.
3. InstallVerifier and [ModLoader.EngineInit](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/ModLoader/ModLoader.cs) precede the actual game menu. EngineInit initializes MonoMod hooks before loading any user mod.
4. [AssemblyManager](https://raw.githubusercontent.com/tModLoader/tModLoader/v2026.10.3.1/patches/tModLoader/Terraria/ModLoader/Core/AssemblyManager.cs) uses collectible AssemblyLoadContext, DLL/PDB streams and internal runtime integration. ModCompile uses Roslyn and .NET 8 references. RuntimeDetour 25.3.2 and FNA/SDL native library dependencies must be compatible on the chosen runtime.

| Subsystem | Necessary adaptation |
|---|---|
| Entry point | Apple lifecycle and main-thread game loop; not shell launch |
| Platform services | Explicit iOS backend for ReLogic rather than Linux default; isolate filesystem and unsupported desktop APIs |
| Graphics | Pin compatible FNA/SDL version and compile iOS ABI native dependencies; stable SDL2 cannot simply use an unrelated newer SDL3 build |
| Audio/save | App-private paths, background state and resume, interruption handling |
| Steam services | Only implement genuinely supported capabilities; retain ownership verification and don't substitute false results |
| Dynamic mods | Verify actual managed JIT, collectible loading, runtime detours, dependencies and mod reload on physical device |

[FNA iOS documentation](https://fna-xna.github.io/docs/appendix/Appendix-C:-FNA-on-Apple-Platforms/) describes a native iOS path for FNA; this does not establish compatibility with stock tModLoader. Standard .NET iOS builds do not provide device native JIT, and AOT/interpreter is not the mandatory JIT result. A successful desktop probe is not a physical-device result.

The source-only audit helper `python3 tools/check_upstream.py /path/to/authorized/tModLoader-checkout` reads selected public patch files and reports the pinned commit and source markers. A marker is an inspection aid, not a compatibility test. It never reads game assets or confirms that a game port is runnable.
