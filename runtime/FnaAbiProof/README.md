# Managed FNA3D ABI follow-on (not a game)

The previously tested native RGB diagnostic and a .NET UIKit host are two
separate executables. An exported function in the first process cannot be
called via `__Internal` in the second. The baseline .NET/IL diagnostic does
not include this follow-on or require these native dependencies.

This independent candidate compiles a **separate embedded framework** with
the same pinned complete SDL2/FNA3D/MoltenVK build configuration. It does
not start SDL, load game data, initialize graphics, alter the OS or implement
JIT. No second application entrypoint or SDL2main is linked. All real
FNA3D entry points are retained/exported by their ordinary names. The
version function is from the original pinned source, not reimplemented.

`FnaImageBoundary.Run(record)` calls four real C functions from managed code:
version, native PNG encoding, image decoding, and native deallocation.
It verifies actual native-to-managed stream callbacks, a PNG signature, exact
2×2 dimensions, and the sixteen original RGBA bytes. This is deliberately
an in-memory CPU texture-data test, not another RGB display or GPU test.

## Existing Linux implementation test

Point `LD_LIBRARY_PATH` at the pinned **full native** Linux FNA3D 23.10.0
build and run `dotnet run -c Release --project FnaAbiProof.Host.csproj`
(net10), or compile the same two sources with Mono mcs. An actual Linux
run under Ubuntu Mono 6.8 gave version 231000, native PNG 86 bytes, one
write callback, one positive read callback, exact 16/16 bytes. The Linux
run does not prove the .NET iOS ABI, code signing, or unsigned package.

## Opt-in device framework integration

1. Prepare the exact source pins in a disposable directory using the
   existing iOS native compile recipe. In the same iPhoneOS CMake
   configuration (not the simulator) additionally set
   `-DTMLI_BUILD_MANAGED_FNA_FRAMEWORK=ON`. Do not substitute a previously
   linked executable or copy a version-function implementation.
2. Build `tmli_managed_fna_framework` and run
   `graphics/ios-native-compile/managed-abi/verify-framework.sh` on the
   actual `FNA3D.framework`. This checks arm64/device, dylib install name,
   framework metadata, the 81 native imports in both symbol table and
   export trie, public OS dependencies, and no exported app main.
3. Supply `-p:TMLIFnaFramework=/absolute/path/to/FNA3D.framework` and the
   normal verified `TMLIProbeFixtureDir` on the separate Release ios-arm64
   build. The DeviceProbe project imports FnaAbiProof.targets only when a
   framework is specified. The standard .NET NativeReference embeds it.
   There is one UIKit application entry and no `SDL_main` or `SDL_Init`.
   The combined report includes managed startup and the original IL fixture,
   and flushes FNA stage checkpoints into Files next to its on-screen result.
   The build does not run or sign the device app.
4. Inspect the new bundle, including `Frameworks/FNA3D.framework`, and
   verify its embedded Mach-O and licenses before distribution. Include
   the existing thirty-seven graphics notices and the separate managed
   runtime notices. The baseline managed package does not allow this new
   native framework. A separate package audit and ordinary development
   signing of app **and framework** are required. No signing identity is
   supplied here; source/host tests aren't a signed iPhone run.
5. On real hardware open the app once and save the latest
   `managed-fna-<UUID>.txt` from Files. A combined pass requires
   `FINAL MANAGED FNA ABI PASS`, version 231000, actual positive native
   PNG callbacks in both directions, 16/16 matching RGBA bytes, and native
   buffer release. The separate `FINAL MANAGED FIXTURE PASS` is not enough. Even that result
   will not prove managed FNA device creation, SDL window ownership, mod
   loader operation, JIT, game entitlement or playable Terraria. The future
   renderer must integrate SDL's window with the single actual UIKit scene;
   a successful PNG callback has not addressed lifecycle ownership.

Official references: Microsoft .NET iOS [build items / NativeReference](https://learn.microsoft.com/en-us/dotnet/ios/building-apps/build-items#nativereference),
[iOS AOT callback declaration](https://learn.microsoft.com/en-us/dotnet/api/objcruntime.monopinvokecallbackattribute), and the exact
[FNA3D_Image.h](https://github.com/FNA-XNA/FNA3D/blob/a5b6c07b89fd48cf64e310d86f0be3108e76f21b/include/FNA3D_Image.h)
and [version declaration](https://github.com/FNA-XNA/FNA3D/blob/a5b6c07b89fd48cf64e310d86f0be3108e76f21b/include/FNA3D.h).
