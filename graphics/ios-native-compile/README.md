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
  is a separate required engineering change.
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

A later integration into the **existing** single CI job could add one
manual-off-by-default workflow_dispatch boolean, compile_native_renderer_ios,
and extend the existing runner choice to select its supported Xcode 27 runner
for this optional request. Add one sequential step **after** earlier tests
and before current evidence upload; do NOT create a second job or dispatch
while another job is active. Example step only (not an active workflow):

```yaml
- name: Optional native FNA3D iPhoneOS device compile/link (not device run)
  if: ${{ !cancelled() && github.event_name == 'workflow_dispatch' && inputs.compile_native_renderer_ios }}
  env:
    DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer
    TMLI_FETCH_OFFICIAL: '1'
    TMLI_IOS_EVIDENCE_DIR: ${{ runner.temp }}/ci-output/native-renderer-ios
  run: bash graphics/ios-native-compile/build-ios-device.sh
```

Do not upload archives, SDKs, game files or compiled binaries from this step.
If it passes, only mark **native device-target compile/link** verified.
Do not set graphicsBridgeReady, runtime/JIT readiness or launchReady;
actual signed iPhone MoltenVK rendering, scene lifecycle migration and
full managed engine integration have not been demonstrated.
