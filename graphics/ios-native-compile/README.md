# Legacy device-target native renderer compile gate

This is a **source-only, sequential iPhoneOS SDK compile/link checkpoint** for
the original native RGB renderer diagnostic in ../native-render-probe. No game
files, mods, emulator, entitlement changes, unofficial SDK, private APIs,
device signing/installation, or app launch. No extra CI job/runner is defined.

## Exact observed dependency facts

- tML stable v2026.10.3.1 pins FNA3D 23.10.0 and SDL2 managed bindings. The
  [pinned FNA3D iOS Xcode project](https://github.com/FNA-XNA/FNA3D/blob/a5b6c07b89fd48cf64e310d86f0be3108e76f21b/Xcode-iOS/FNA3D.xcodeproj/project.pbxproj)
  builds Vulkan only with MojoShader SPIR-V. The CMake target here uses exactly
  those 12 source filenames and 19 defines, checked against committed upstream
  project text during preparation.
- Chosen compile candidate [SDL2 release-2.32.10](https://github.com/libsdl-org/SDL/tree/5d249570393f7a37e037abf22cd6012a4cc56a71)
  stays within the pinned SDL2 ABI. This is not a demonstrated iOS launch pin:
  its [UIKit app delegate](https://github.com/libsdl-org/SDL/blob/5d249570393f7a37e037abf22cd6012a4cc56a71/src/video/uikit/SDL_uikitappdelegate.m)
  and [window implementation](https://github.com/libsdl-org/SDL/blob/5d249570393f7a37e037abf22cd6012a4cc56a71/src/video/uikit/SDL_uikitwindow.m)
  contain no UIScene or UIWindowScene support; the checked SDL2 branch
  e6b2d02cab7a6e0948a607deeb9bcca795cc43f1 has the same absence. Apple's
  [UIKit scene lifecycle documentation](https://developer.apple.com/documentation/uikit/transitioning-to-the-uikit-scene-based-life-cycle)
  states that iOS27 apps built with its latest SDK must adopt UIScene or fail
  to launch. Thus a successful link here cannot be promoted to an app/IPA or
  launch-ready claim. A genuine compatible SDL2 scene lifecycle implementation
  is an experimental source patch included by this compile gate; see
  [single-primary scene adapter](../ios-scene-adapter/README.md).
- Official public [MoltenVK v1.4.2 iOS release](https://github.com/KhronosGroup/MoltenVK/releases/tag/v1.4.2)
  commit db66022459ffb663aa2b50f6b018bc2e124f5edf, release asset
  MoltenVK-ios.tar, was actually retrieved and matched release metadata:
  34,535,424 bytes, SHA-256
  b5d947b1660e6e9fed40b9cd2387e160aaab9e80b775c0cef7e14059405178c1.
  Its static XCFramework plist has **one iOS-device arm64 slice only**, so
  this checkpoint never attempts a simulator link. The public release's
  static libMoltenVK.a is 7,132,224 bytes, SHA-256
  245e7e05926c55ae97ace1b1822190139d87bda5aaefbcfd2f5156e1287f448b.
  Actual archive object inspection found arm64, LC_BUILD_VERSION platform iOS,
  SDK 26.5, minimum 15.0; actual llvm-nm identified public Vulkan exports
  vkGetInstanceProcAddr, vkCreateInstance, vkEnumeratePhysicalDevices,
  vkCreateMetalSurfaceEXT and vkCreateIOSSurfaceMVK. This is packaging/symbol
  evidence, not evidence that old FNA3D functions work on a phone.
- Pinned FNA3D's Vulkan-Headers revision corresponds to API headers 1.2.165.
  Modern MoltenVK implements Vulkan on public Metal; verify old FNA3D's
  actual extension/feature requirements on a lawful device later. Matching
  exported names does not prove API, feature or shader compatibility.
- SDL2's native iOS Vulkan loader looks up vkGetInstanceProcAddr in the
  process and can use a normally linked public MoltenVK archive. CMake
  supplies the ordinary public archive reference/linker export for that
  function and links the system frameworks in the [official MoltenVK native
  integration guide](https://github.com/KhronosGroup/MoltenVK/blob/db66022459ffb663aa2b50f6b018bc2e124f5edf/Docs/MoltenVK_Runtime_UserGuide.md).
  No runtime-loaded external binary, private-api release, signing bypass, or
  non-standard entitlement is used. The narrow compile-only export is for the
  native test; it does not yet expose every FNA3D function to managed P/Invoke.

## Verified without a Mac

1. Fixed official archive acquisition and offline re-preparation both passed,
   with exact SHA-256 and size before extraction. Four source archives contain
   48 (FNA3D), 147 (MojoShader), 41 (Vulkan-Headers), 1757 (SDL2) regular
   files; original dependency prep checks exact source versions and FNA3D
   build recipe. Only the public device static MoltenVK slice, its plist, and
   license are retained from the fifth archive.
2. The new Mach-O/archive inspector independently verified the actual public
   library's arm64 device platform and deployment target, and correctly
   rejected it for a 14.0 target.
3. 8/8 original unit tests passed (binary format, wrong CPU/platform,
   simulator/macOS and mixed archive rejection, SHA/target mismatch,
   bounded extraction/traversal/nonregular entry tests).
4. On Linux, clang -fsyntax-only passed for all 12 exact iOS-recipe C source
   files with the exact 19 build defines and SDL2 2.32.10 headers. This is
   host C/header consistency, not an Apple SDK build or link.
5. The shell build syntax was checked and it correctly refused Linux (exit 2).

There is still **no macOS/Xcode compile result** for this checkpoint. The
separate original native renderer's actual Linux Vulkan present/readback
success is not iPhone/MoltenVK evidence.

## One existing Mac runner or legitimate Mac

Requirements: ordinary Apple Xcode with iPhoneOS SDK >=26.5, CMake >=3.24,
Ninja, Python >=3.10, supported public dependency pins. The selected project
already uses Xcode 27.2 in its optional single job. Use its actual SDK, not
an artificial older SDK version declaration. No Mac is provisioned or job
dispatched by this work.

To run tests:

```sh
(cd graphics/ios-native-compile && PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v)
```

To build on an authorized Mac, choose a **fresh** evidence directory outside
the source checkout. By default dependencies must be supplied locally with
the exact archive filenames/digests in ios-native-deps.lock.json; an explicit
opt-in downloads only the five pinned official archive URLs. All archives,
compiled libraries and Mach-O output are confined to a fresh external
temporary directory, removed at the end; only text evidence is kept.

```sh
# Offline (recommended if reviewed archives already available):
TMLI_IOS_ARCHIVES=/absolute/path/to/verified/archives \
TMLI_IOS_EVIDENCE_DIR="$(mktemp -d)/text-evidence" \
bash graphics/ios-native-compile/build-ios-device.sh

# Or explicit official fixed archive fetch:
TMLI_FETCH_OFFICIAL=1 \
TMLI_IOS_EVIDENCE_DIR="$(mktemp -d)/text-evidence" \
bash graphics/ios-native-compile/build-ios-device.sh
```

Stages: toolchain → verified dependencies → exact native CMake device
configuration → static SDL2/FNA3D compilation → verify every archive member's
actual iOS-device arm64 Mach-O platform → link existing original C RGB probe
with public static MoltenVK → verify executable architecture, platform,
exported public Vulkan symbol, public dynamic dependencies and SHA. A failed
stage exits nonzero and preserves logs; it does not imply subsequent passes.

The existing single macOS CI job now runs this gate sequentially after the
native simulator tests. Pushes use the standard Intel runner with Xcode 26.6;
manual managed-probe requests use Xcode 27.2 and may also request this renderer
gate. Before configuring, the gate verifies and tests the experimental SDL2
scene patch against pristine pinned source, applies it in its disposable work
directory, and sets `TMLI_ENABLE_SDL2_SINGLE_SCENE=ON`. The separate portable
state/pinning tests are included in text evidence. No second job is added.

Do not upload archives, SDKs, game files or compiled binaries from this step.
If it passes, only mark **native device-target compile/link** verified.
Do not set graphicsBridgeReady, runtime/JIT readiness or launchReady;
actual signed iPhone MoltenVK rendering, scene lifecycle behaviour and
full managed engine integration have not been demonstrated.

### Real graphical diagnostic bundle (not a playable game)

`TMLI_BUILD_RENDERER_APP=1` builds the **same native SDL2main/FNA3D/MoltenVK
executable** as a standard, pre-signing `TMLIRGBProbe.app`, with a UIKit
single-scene Info.plist. It contains no game, audio, mods or JIT. The ordinary
hosted push job does NOT sign, upload the app, or launch it. Only its structure,
linked image metadata, scene delegate presence, and SHA-256 are checked there.
The 27 separate Swift simulator XCTest cases do not execute this app.

To prepare a normal developer-signed device run on a Mac with Xcode, the audited
iPhoneOS SDK (26.5 or later), Python 3.10+, CMake and network for official pins:

    TMLI_XCODE_WORK="$HOME/tmp/rgb-probe-device-01" \
    TMLI_PROBE_BUNDLE_ID="com.yourteam.rgbprobe" TMLI_FETCH_OFFICIAL=1 \
    bash graphics/ios-native-compile/prepare-probe-xcode.sh

Choose a fresh work path and your own bundle identifier. Open the printed
project in Xcode, select the probe target and your Apple development team in
Signing & Capabilities, select the connected iPhone as destination, and Run.
Read the original device report/console and observe actual red, green and blue
frames; a linked executable or generated bundle is NOT display proof. Test
rotation, background then foreground, and verify rendering resumes in the same
launch. If a step cannot be verified, report it as untested. A physical test
requires an authorized iPhone and development provisioning; neither is done by CI.

For a pre-signing local bundle without Xcode UI use the existing
`build-ios-device.sh` with `TMLI_BUILD_RENDERER_APP=1` and the usual external
evidence and dependency options. `TMLI_PROBE_APP_PARENT` may name a second
private absolute output directory *outside* source and public evidence. It saves
the verified bundle there and refuses an existing target. If unset, no binary
survives the ordinary temporary build (unless the explicit diagnostic package option below is selected). This route does not sign/install. Do not put
certificates, profiles, private game data or binary packages in the repo.

### Manual original probe package (standard unsigned IPA, separate artifact)

The normal source-only push still uploads **text evidence only**. In a manual
Actions run select `package_native_rgb_probe: true` to build the same diagnostic
and expose a separate short-lived `rgb-probe-arm64-unsigned-not-a-game` artifact
after successful tests. The artifacts contain an unsigned
`TMLIRGBProbe-unsigned.ipa`, README and SHA-256; no game, no private material,
no provisioning, no certificate and no modified entitlements. Installation
requires ordinary Apple development signing/provisioning. Do not interpret
archive validation or a CI PASS as evidence of physical iOS rendering or JIT.
This is not an App Store package or an install-ready game.

The IPA is a conventional ZIP with the audited native executable, plist and
full third-party notices inside `Payload/TMLIRGBProbe.app/`; only these
explicitly permitted files are copied. `ThirdPartyNotices/PROVENANCE.json`
records pinned dependencies, the altered SDL2 scene adapter, notice hashes,
source commit and the unverified device gates. Licenses use exact text bytes
from verified dependency archives plus exact pinned upstream license-only
texts committed under `probe-notices/` with SHA-256 commitments in the
reviewed provenance manifest. The package also cross-checks source-embedded
notices and dependency licenses against the actual verified build inputs. Missing or mismatched
notices cause packaging to fail. No arbitrary downloaded executable is used.
The temporary package output is disjoint from source and text-only evidence.

For a local package on an authorized Mac with the chosen toolchain, opt into
`TMLI_PROBE_PACKAGE_DIR` (a fresh external absolute directory), provide the
40-character source commit as `TMLI_PROBE_SOURCE_COMMIT`, and use
`TMLI_BUILD_RENDERER_APP=1` in the existing build script. All exact license-only texts are already included as reviewed source
documentation; no additional network fetch is needed at package time. For a
signed device run use the ordinary Xcode workflow above, or arrange development
signing with your own authorized Apple team.
