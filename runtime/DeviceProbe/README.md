# iOS managed runtime device diagnostic

An original, minimal .NET 10 UIKit app using the scene lifecycle. It presents
runtime/architecture, both dynamic-code capability flags, and a static arithmetic
sanity test directly on the iPhone/iPad screen. The device build does **not**
contain a dynamic-method emitter. It explicitly reports that the mandatory
native JIT gate remains unmet. It does not open mods or proprietary files, use
private APIs, request special signing permissions, or access a network.

For the documented Intel iOS simulator target only, the source additionally
compiles a fixed arithmetic `DynamicMethod` fixture and executes it only if
the actual process is x64 and both dynamic-code flags are true. ARM64 simulator
and all iOS device builds omit that emitter at compile time. Even a passing
Intel simulator test is labeled simulator-only. The ordinary device arithmetic
only establishes that pre-existing managed code executes.

## Toolchain

Build on macOS with a matching released Xcode + .NET 10 SDK + `ios` workload.
The iOS workload must match Xcode, not merely the .NET SDK major. For example,
Microsoft's [Xcode 27.2 .NET 10 release](https://github.com/dotnet/macios/releases)
announces SDK 10.0.405, iOS workload set 10.0.405.1 and Xcode 27.2
(on macOS 26.6+), the planned optional CI runner pairing. If the selected CI image has an older Xcode, use the specific
compatible SDK/workload in its official release notes rather than forcing
a mismatched Xcode. Do not include developer credentials in a public repository.

For that example **only** (with the matching SDK and Xcode already installed):

```sh
xcodebuild -version
dotnet --version
dotnet workload install ios --version 10.0.405.1
dotnet workload --info
```

From the repository root:

```sh
# Standard ARM64 simulator compile, no physical-device claim:
dotnet build runtime/DeviceProbe/DeviceProbe.csproj -c Release -r iossimulator-arm64 -p:EnableCodeSigning=false

# Standard physical device diagnostic:
# Requires a valid Apple developer signing identity, provisioning, and authorized
# device deployment in Xcode/.NET tooling. Supply those privately on your Mac.
dotnet build runtime/DeviceProbe/DeviceProbe.csproj -c Release -r ios-arm64
```

Use the approved Apple developer deployment process to launch your signed app
on your own device. The screen's **Physical iPhone native JIT verified: NO** and
**Mandatory device JIT release gate: NOT MET** are intentional, not build
errors. A successful compile or simulator execution is not an iPhone test.

This app avoids the legacy AppDelegate-only launcher, because Xcode 27 requires
UIKit scene adoption for apps launched on iOS 27. See
[Microsoft iOS workload/Xcode requirements](https://learn.microsoft.com/dotnet/ios/troubleshooting/xcode-requirement),
[official .NET 10 Apple releases](https://github.com/dotnet/macios/wiki/.NET-10-release-notes),
[Microsoft .NET 10 runtime/compilation behavior](https://learn.microsoft.com/dotnet/maui/deployment/runtimes-compilation?view=net-maui-10.0),
and [Apple scene migration guidance](https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle).

## Status

Original project source and manifest prepared. The current Linux cloud host
does not have the .NET SDK, iOS workload or Xcode. Actual compilation, signing,
simulator launch and physical-device launch are unverified.

## Ordinary managed assembly and native ABI boundary (not a runtime loader)

The app references a separate original `ManagedBoundary` class library at
build time. It exercises one callback across that assembly boundary and an exact
24-byte in-memory stream roundtrip with four primitive values. The iOS host
implements that callback with the public Apple
[CFAbsoluteTimeGetCurrent](https://developer.apple.com/documentation/corefoundation/cfabsolutetimegetcurrent%28%29)
function, via ordinary P/Invoke using Microsoft's documented
[CoreFoundation library constant](https://learn.microsoft.com/dotnet/api/objcruntime.constants.corefoundationlibrary).
It compares the C function's returned time with managed UTC using the same epoch
and displays the compare result, not the actual clock. It must report a distinct
assembly, 4 items, 24 bytes, checksum 3087, stream True and clock True. This is
a prerequisite smoke for static managed dependency calls and a native ABI
boundary, not proof of FNA linkage, actual Terraria, native JIT, arbitrary
assembly loading, runtime hooks, or game saves.

With a .NET 10 SDK, the host-only fixture can be tested independently:
```sh
dotnet run --project runtime/ManagedBoundary.HostTest/ManagedBoundary.HostTest.csproj -c Release
```
The host uses a synthetic callback and rejects invalid callback values; it
does not test the Apple function. The optional CI compile step runs this host
harness on the same runner, then compiles simulator/device targets.
Only an authorized physical iPhone launch establishes device execution.

### Optional managed render host

The standard device build remains unchanged. The grouped graphics build opts
in using `TMLIManagedGpu=true`, `TMLIFnaFramework` (managed-render variant)
and `TMLIProbeFixtureDir`. UIKit is still the sole application/runloop
owner. One CADisplayLink calls an `IManagedFrameClient` with borrowed SDL
window and FNA3D device handles. Only draw while active and drawable; stop the
display link before freeing the client or destroying native resources. The
managed delegate retains the legacy geometry callback; active display ticks
also sample the native bridge, which selects the available public UIKit
geometry API and forwards changed orientation once. Keep the report UIWindow
alive and never show it again after disconnection.
The included original RGB client is only one implementation, not a Terraria
client. It logs exact backbuffer reads, actual drawable dimensions and swap
request count. The report remains in Documents after termination. No assets,
engine, ownership checks, JIT, signing changes or mods are added by this host.

`host-test/frame-client.sh` compiles **the same frame client** using Mono and
the real FNA3D Cdecl exports. Supply paths to a local Linux test window shim
(exporting frame_create, frame_ready and frame_destroy), FNA3D, Mono,
mscorlib, and Mesa Vulkan ICD. Host-side success is not an iPhone result.
The iPhone build requires Xcode + the pinned macios workload. No new device
test is required as part of this source change.
