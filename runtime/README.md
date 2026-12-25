# Managed runtime compatibility baseline (not an iOS game port)

This dependency-free, original C# console diagnostic targets the .NET 8 API. It
reports the desktop OS/runtime and process architecture, checks both
`RuntimeFeature.IsDynamicCodeSupported` and `IsDynamicCodeCompiled`, then builds
the fixed arithmetic fixture `f(x)=3*x+7` using the ordinary, public
`DynamicMethod` API only on a supported desktop runtime. It validates three
answers, never accepts assemblies or executable input, and does not access game
files, network, private platform APIs or change platform permissions.

## Run

From the repository root on a **desktop** with a .NET 8 SDK:

```sh
dotnet run --project runtime/RuntimeProbe.csproj --configuration Release -- --require-jit
```

The output is JSON. The strict switch requires both feature flags and successful
fixture execution; it returns 0 on pass, 1 for a fixture failure, 2 if execution
was skipped because the required feature is unavailable/out of scope, and 64
for invalid arguments. Without the strict switch, an unsupported platform
reports the skipped status with exit 0, but a failed attempted fixture still
returns 1. `iosDeviceJitVerified` is always false.

For Linux/macOS CI with .NET 8 and Python 3:

```sh
bash runtime/check-host.sh
```

The smoke script verifies both an actual ordinary desktop dynamic-method result
and a fail-closed negative test with dynamic-code support disabled in a temporary
runtime configuration, as documented by Microsoft. This negative test checks
the diagnostic's guard; it is not an iOS emulator or device test. There are no
external NuGet package dependencies. The normal host run does not prove
dynamic assembly loading, mod reloads, runtime detours, graphics, Terraria
compatibility, or JIT on iOS. Do not link this desktop diagnostic into an iOS
application to work around device restrictions.

## Upstream managed-runtime dependencies

Review of tModLoader's public stable source (not a copied or distributed game):

| Upstream area | Relevant behavior | Port gate |
| --- | --- | --- |
| [AssemblyManager.cs](https://github.com/tModLoader/tModLoader/blob/stable/patches/tModLoader/Terraria/ModLoader/Core/AssemblyManager.cs) | Per-mod collectible assembly contexts, byte-stream DLL loading, dependency/metadata resolution and eager method preparation | Actual mod loading and unloading require runtime support beyond a generated arithmetic method. |
| [ModCompile.cs](https://github.com/tModLoader/tModLoader/blob/stable/patches/tModLoader/Terraria/ModLoader/Core/ModCompile.cs) | Roslyn compiles C# source against .NET 8 reference assemblies and emits PE/PDB | Compiling C# into IL does not establish that an iOS device can execute generated native code. |
| [ModLoader.cs](https://github.com/tModLoader/tModLoader/blob/stable/patches/tModLoader/Terraria/ModLoader/ModLoader.cs) | Resolves enabled mods in order, instantiates them, loads content and cleans up on reload | Compatibility needs the complete lifecycle, not just startup. |
| [Terraria.csproj.patch](https://github.com/tModLoader/tModLoader/blob/stable/patches/tModLoader/Terraria/Terraria.csproj.patch) | References FNA, ReLogic, TerrariaHooks, MonoMod.RuntimeDetour, Steamworks and reflection metadata support | Graphics/native dependencies, desktop services and hooks are each separate compatibility gates. |

Pin a researched upstream commit before a reproducible integration build; the
stable-branch links above are references, not a pinned dependency declaration.
This project ships no Terraria or tModLoader binaries/assets.

## Device boundary

The officially supported .NET device runtime on iOS uses ahead-of-time
compilation and may use an interpreter for supported managed features. Neither
is proof of native JIT. Standard iOS device restrictions prevent dynamically
generated native code. An interpreter, a successful iOS build, a simulator
result, or a successful desktop CI job must not be labeled as native iPhone JIT.
NativeAOT also lacks general runtime-loaded assembly and Reflection.Emit support.

The strict requirement to execute native JIT on the actual iPhone is therefore
**not satisfied by this prototype**. Treat device capability as an unverified/
unsupported release gate, without attempting to bypass platform restrictions.

Primary references:
- [Microsoft: .NET runtimes and compilation](https://learn.microsoft.com/dotnet/maui/deployment/runtimes-compilation)
- [Microsoft: iOS interpreter and AOT restrictions](https://learn.microsoft.com/dotnet/maui/macios/interpreter)
- [Microsoft: Native AOT limitations](https://learn.microsoft.com/dotnet/core/deploying/native-aot/)
- [RuntimeFeature.IsDynamicCodeSupported](https://learn.microsoft.com/dotnet/api/system.runtime.compilerservices.runtimefeature.isdynamiccodesupported)
- [RuntimeFeature.IsDynamicCodeCompiled](https://learn.microsoft.com/dotnet/api/system.runtime.compilerservices.runtimefeature.isdynamiccodecompiled)
- [Microsoft: dynamic-code opt-out for testing](https://learn.microsoft.com/dotnet/core/runtime-config/compilation#dynamic-code)

## Verification status

Source and static checks prepared. The current local cloud host has no installed
.NET SDK/compiler, so compilation/execution are not yet verified in this workspace.
A successful future CI run would establish desktop fixture behavior only.

The separate [iOS UIKit DeviceProbe](DeviceProbe/README.md) reports the actual
device runtime flags without treating a build or simulator as physical JIT.
