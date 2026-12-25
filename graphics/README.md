# Graphics & touch feasibility — independent iOS prototype

**Status:** original, self-contained input library, not an iOS Terraria client.
No game executable, copyrighted Terraria images/music, downloaded mod, emulator,
security workaround, or third-party binary is included. Nothing here changes
another app's input or Apple security policy.

## What is actually implemented

- Portable C11 library `CTouchState` with ABI version 1, opaque state, 16-contact
  bounded table, no allocation on input events, one joystick and one world
  pointer, four abstract action buttons, independent device/finger ownership.
- Analog radial dead zone (18%), digital movement directions at threshold .35,
  simultaneous movement and action presses, ownership until release.
- Pressed/released edges accumulate between updates: even a fast touch down/up
  has both edges. Duplicate events and second fingers on the same action cannot
  release another held action. Repeated transitions of one action inside a single
  update coalesce; this is not a complete ordered motion/tap queue.
- Screen geometry in points, separate logical render aspect-fit rectangle,
  clipped safe-area overlay, correct inverse pointer transform. Starts in bars
  or unsafe regions are ignored; captured aim may clamp to edges. This matters
  when a Retina drawable has 2x or 3x more pixels than touch coordinate points.
- Rotation/resize cancels captures and emits releases; unchanged metrics do
  not cancel. Deactivation clears stale unconsumed presses. No re-capture on
  stale motion after resize.
- Thin Swift `TouchState` API and optional `UIKitTouchAdapter` (conditional
  compilation on UIKit). The latter is an adapter; not an app or renderer.

### Structure

```
graphics/
  Package.swift
  Sources/CTouchState/include/tmli_touch.h
  Sources/CTouchState/tmli_touch.c
  Sources/TouchState/TouchState.swift
  Sources/TouchState/UIKitTouchAdapter.swift
  Tests/C/test_touch.c
  Tests/TouchStateTests/TouchStateTests.swift
  test-host.sh
```

### Verification and use

From the project root:

```sh
bash graphics/test-host.sh
# Optional sanitizer test on compatible Clang/GCC host
TMLI_SANITIZE=1 bash graphics/test-host.sh
# On a Mac with Swift toolchain:
swift test --package-path graphics
```

Actual Linux x86_64 verification: 8/8 C test groups, both normal and
ASan+UBSan (LeakSanitizer disabled for sandbox ptrace); includes 100,000 mixed
deterministic events, 7 viewport sizes, safe-area bounds, diagonal normalization,
multitouch ownership, duplicate contact, quick taps, out-of-bounds, resize,
pointer, invalid values, cancellation. No Swift compiler/Xcode available here;
the Swift wrapper, XCTest suite and UIKit adapter require a Mac build. Neither
FNA/Metal nor an iPhone binary has been built or tested.

Minimal Swift host example, on a single event/update queue:

```swift
import TouchState

guard let input = TouchState() else { fatalError("No input state") }
input.configure(TouchMetrics(viewWidth: 844, viewHeight: 390,
    logicalWidth: 1280, logicalHeight: 720, safeLeft: 44, safeRight: 44,
    safeBottom: 21))
if let button = input.circle(.attack) {
    input.begin(finger: 1, at: button.center)
    input.end(finger: 1)
}
let frame = input.consume()  // .attack appears in pressed AND released
```

UIKit host: enable `isMultipleTouchEnabled` on *your own view*, call adapter's
`configure(view:logicalSize:)` after layout, forward `touchesBegan/Moved/Ended/
Cancelled`; call `cancelAll()` on app resign-active or view dismissal. Draw the
returned control circles in the **same coordinate space**. Consume once per
game update; never use both UIKit and SDL touch feeds for one contact. Movement
Y is up, pointer Y down. Accessibility, rebind UI, text entry, gesture
customization, vibration, controller/input merge and actual game bindings remain
future work.

## Upstream findings (official sources)

1. **FNA native iOS exists, but tModLoader iOS does not.** The [official FNA
   Apple-platform appendix](https://fna-xna.github.io/docs/appendix/Appendix-C:-FNA-on-Apple-Platforms/)
   describes Mac/Xcode, .NET iOS workloads, native static FNA-related libraries,
   SDL startup and background-safe draw behavior. It is an excellent starting
   point for a small, original XNA-style test app. It does not promise a desktop
   game's compatibility. The [official tModLoader repository](https://github.com/tModLoader/tModLoader)
   uses an FNA submodule; the observed 1.4.5 branch pointed to 48d5138 and the
   README cautions that branch code can be ahead of release. The maintainer's
   [crossplay/platform update](https://github.com/tModLoader/tModLoader/issues/5607)
   states that tModLoader is desktop-only. Pin the exact legally obtained
   release first, then use that release's FNA and native libraries.
2. **Backend version mismatch is a blocker.** Current [FNA3D source
   repository](https://github.com/FNA-XNA/FNA3D) uses SDL >=3.2 and has Xcode
   build support. [FNA graphics configuration](https://fna-xna.github.io/docs/7:-FNA-Environment-Variables/)
   describes FNA3D's SDL_GPU, D3D11 and OpenGL backends. [SDL's GPU API](https://wiki.libsdl.org/SDL3/CategoryGPU)
   includes Metal for supported Apple devices, including iOS. Older tML/FNA
   versions may use SDL2 and another renderer; never substitute just one
   newer dylib or package from another release. Verify actual arm64-iOS
   (not arm64-macOS / arm64 simulator) library slices and symbols. The
   [SDL3 iOS build notes](https://wiki.libsdl.org/SDL3/README-ios) document its
   Xcode integration and proper executable startup. Use a single owner for
   the drawable/swap chain (FNA/SDL), not an independent Metal loop over it.
3. **Shaders need compatibility testing.** FNA3D handles XNA Effect through
   MojoShader; not every mod shader or render-target feature is inherently
   supported on each backend. For context, a [reported tML 1.4.5-dev shader
   issue](https://github.com/tModLoader/tModLoader/issues/5162), closed as a
   duplicate, describes effects working under 1.4.4 but failing in the newer
   SDL_GPU pipeline on Windows. This is a risk signal, not proof of an
   iPhone failure or a presently unresolved iOS bug. Test representative
   original effects and renderer features before claiming any mod support.
4. **Retina & touch coordinate spaces.** [SDL WindowSize](https://wiki.libsdl.org/SDL3/SDL_GetWindowSize),
   [drawable pixels](https://wiki.libsdl.org/SDL3/SDL_GetWindowSizeInPixels),
   [safe area](https://wiki.libsdl.org/SDL3/SDL_GetWindowSafeArea) and [touch
   event](https://wiki.libsdl.org/SDL3/SDL_TouchFingerEvent) explicitly distinguish
   these concepts. For SDL3 integration: read window size and safe area on its
   main thread; convert safe rect into insets and choose matching logical
   backbuffer/aspect fit. Touch events normalized to the window should be
   multiplied by view-point width/height just once using `tmli_input_window_point`.
   Track both device and finger IDs. Forward native touch downs, motions, ups
   and cancellation as supported by the **pinned** SDL version. Read docs for
   [mouse-touch separation](https://wiki.libsdl.org/SDL3/SDL_HINT_TOUCH_MOUSE_EVENTS)
   and [mouse generating touch](https://wiki.libsdl.org/SDL3/SDL_HINT_MOUSE_TOUCH_EVENTS).
   Disable synthetic duplicates (or filter them explicitly) before exposing
   world pointer/actions; do not feed the same physical touch twice.
   Cancel contacts on actual focus/background loss, adjust geometry on
   window/safe-area changes, resize render targets on pixel-size change.
   Do not use GPU pixel size for touch hits.
5. **Texture/thermal cost.** FNA's Apple appendix notes that the Apple-mobile
   texture path cannot rely on DXT; fallback decoding costs CPU/memory.
   A 2048x2048 RGBA8 texture is 16 MiB without mipmaps; an entire atlas/mod
   collection grows quickly. Test texture import formats using original or
   explicitly authorized assets; measure release/purge behavior, draw batching
   and actual-device memory/thermal pressure. No proprietary textures are
   included or reconstructed here.
6. **Runtime remains separate from drawing.** The [Microsoft iOS interpreter
   documentation](https://learn.microsoft.com/dotnet/maui/macios/interpreter)
   and [NativeAOT limits](https://learn.microsoft.com/dotnet/core/deploying/native-aot/)
   explain why desktop dynamically generated code and dynamic assembly loading
   cannot simply be assumed to work on iOS, and why AOT+interpreter support has
   tradeoffs. Do not treat a working Metal window as proof that tML or arbitrary
   mods can load. Use supported signing and build tooling; no JIT entitlement,
   code-signing or sandbox circumvention.

## Concrete next gates (not completed here)

| Gate | Evidence required before progression |
|---|---|
| G0: pinned native stack | Record exact tML release, FNA/SDL/FNA3D commit and license manifest; confirm lawful user-owned desktop game files separately. |
| G1: original graphics on iPhone | Mac/Xcode .NET iOS or native prototype; FNA boot, SDL/Metal device initialized, SpriteBatch original geometric sprites, native arm64 device run under ordinary signing. Capture backend log. |
| G2: mobile input | Link this core into the same app; overlay circles correspond to real hit regions, simultaneous joystick+attack/jump, aim and world pointer, focus/rotation/resume; test actual small iPhone & iPad. Use only one input feed. |
| G3: rendering parity | RenderTargets, blending, clipping/scissor, texture sampling, transforms, representative original Effect shaders, portrait/landscape/Retina resize. Background without drawing or stale GPU resource reuse. |
| G4: measured performance | Device frame-time median and p95, thermal/memory over 15 min, no regressions from resize and app suspension. Start logical 60-update cadence, render-quality options independent of input/simulation; choose exact resolution based on measured devices. |
| G5: game integration | Separate owned runtime/loader work proves permitted, lawful content and compatible code execution. Only then verify an actual game build and one known compatible mod. |

A remote play client or a genuinely ported limited, precompiled-mod edition would
be distinct alternatives; neither implies broad arbitrary desktop mod support.
