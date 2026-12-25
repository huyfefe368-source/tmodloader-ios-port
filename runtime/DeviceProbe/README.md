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
