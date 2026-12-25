# Native FNA3D renderer capability probe (original, no game)

This is a small **real native** graphics diagnostic for the exact legacy FNA3D
23.10.0 renderer. It opens an SDL2 Vulkan surface, builds a 320×180 RGBA
backbuffer, presents red/green/blue frames, and reads back the center pixel
after each color's final present. A failed device, wrong native ABI/version,
backend mismatch, failed/incorrect readback, or FNA3D error causes nonzero exit.
No fallback to OpenGL. No Terraria, copyrighted game assets, managed loader,
mods, network, game logic, JIT, platform bypass or app installation.

## Build on Linux (caller supplies the open-source dependencies)

Use the exact source pin in [native-stack.lock.json](../legacy-probe/native-stack.lock.json). The committed source-only audit is
[../legacy-probe/check_stack.py](../legacy-probe/check_stack.py).
This diagnostic does not download dependencies. Obtain/review authorized
official open-source source and preserve notices. Provide SDL2 2.26+ and the
matching headers and pinned FNA3D with its pinned MojoShader / Vulkan-Headers
submodules. An SDL3 or modern FNA3D build is intentionally rejected.

Example to build caller-provided FNA3D source on Linux, using an already
installed SDL2 host library and matching headers:

```sh
cmake -S "$FNA3D_CHECKOUT" -B "$FNA3D_BUILD" \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
  -DSDL2_INCLUDE_DIRS="$SDL2_HEADERS" -DSDL2_LIBRARIES="$SDL2_LIB"
cmake --build "$FNA3D_BUILD" --parallel 2
```

From repository root, use absolute paths for the four existing dependency
locations and a separate output directory. This compiles original probe source
against caller-supplied reviewed libraries, not a test double:

```sh
FNA3D_INCLUDE_DIR="$FNA3D_CHECKOUT/include" \
FNA3D_LIBRARY="$FNA3D_BUILD/libFNA3D.so" \
SDL2_INCLUDE_DIR="$SDL2_HEADERS" SDL2_LIBRARY="$SDL2_LIB" \
OUT_DIR="$PROBE_BUILD" bash graphics/native-render-probe/build-host.sh

"$PROBE_BUILD/native-render-probe" --help
(cd "$PROBE_BUILD" && ./native-render-probe --phase-frames 30)
```

Run locally only with working Vulkan/desktop environment. On a Linux
headless test host with Mesa's installed software Vulkan ICD (adjust path
to actual host, not arbitrary external library), Xvfb, xauth, xwininfo,
ImageMagick import, and Python3:

```sh
PROBE_BINARY="$PROBE_BUILD/native-render-probe" \
VULKAN_ICD_JSON=/usr/share/vulkan/icd.d/lvp_icd.json \
bash graphics/native-render-probe/test-visible-host.sh
```

The visibility test creates its own temporary Xvfb display and captures only
the original diagnostic window's center pixel; it never inspects an existing
desktop. Success requires sample exit zero plus all three actual visible RGB
values. The renderer's own FNA3D readback is an additional independent check.
No existing process outside this test is terminated. Nothing is persisted to
a user's existing home directory by the visibility harness.

## Observed host evidence

On a Linux x86_64 VPS, actual official pinned native sources were locally
compiled without modifications. Build-only temporary source archives/binaries
were never added to this repository:

| Dependency | Observed exact source |
|---|---|
| FNA3D 23.10.0 | a5b6c07b89fd48cf64e310d86f0be3108e76f21b |
| MojoShader | 5c5cf69f4737b394147095b7d97400c8c744e124 |
| Vulkan-Headers | 85470b32ad5d0d7d67fdf411b6e7b502c09c9c52 |
| SDL2 2.30.0 **host** headers | release-2.30.0 = 859844eae358447be8d66e6da59b6fb3df0ed778 |
| SDL2 **host** runtime | installed Linux shared library, runtime reports 2.30.0 |

The source archive digests from that specific acquisition (not a guarantee of
future archive container-byte stability) were FNA3D
e67c8db1274702609b92a9f8ca00e8d9bd5995cbdee3e255d7434d9521ffa3e1,
MojoShader 7c174a99b9419f31f81a3510eefa3141bf96b7e4116fbe74969ec6d145aafa9e,
Vulkan-Headers a574cabbf572ed5534fd73550f054dc2546d095c36b73e7a30a59721cfea2194,
SDL source archive 750da7568827352ecede4cd080445cffd42f76daf794519ed84675b59f9b3c39.
SDL2 2.30.0 here is only the independently observed **Linux host** version,
not a claim that the native iOS dependency has been selected/validated.

Strict original C compilation passed (-std=c11 -Wall -Wextra -Wpedantic
-Werror). Upstream FNA3D built with its own source CMake flags. Actual native
Linux Xvfb/Mesa **software Vulkan** reported:

```
SDL=2.30.0 FNA3D=231000
FNA3D Driver: Vulkan
Vulkan Device: llvmpipe (LLVM 20.1.2, 256 bits)
Vulkan Driver: llvmpipe Mesa 25.2.8-0ubuntu0.24.04.4
window_points=320x180 drawable_pixels=320x180 backbuffer=320x180
readback red   actual=255,0,0,255 PASS
readback green actual=0,255,0,255 PASS
readback blue  actual=0,0,255,255 PASS
NATIVE_RENDER_PROBE PASS backend=Vulkan presents=270 readbacks=3/3 errors=0
Visible window colors: #000000, #0000FF, #00FF00, #FF0000
HOST_PRESENTATION_WITNESS PASS (private Xvfb, not an iPhone)
```

The black value is initial window exposure; the three expected color values
were all observed. FNA3D reported a normal RGBA8-to-BGRA8 swapchain swizzle;
exact readback *and visible colors* still passed. A second independent host
compile/run used 12 presents and passed 3/3 readbacks, zero errors.
CLI invalid phase values failed without opening a rendering window. This is
a capability check, **not device performance or 3D benchmark evidence**.

Important pinned backend detail: `FNA3D_SwapBuffers` needs the actual SDL
window argument here. Passing null produced an invalid-window Vulkan surface
failure on this backend; the sample passes the actual window.

## Future iOS SDK path (not yet tested)

The selected stable tML dependency chain is older SDL2 + Vulkan-on-Metal,
not SDL3/SDL_GPU. Refer to the pinned FNA3D Xcode-iOS project and
[Khronos MoltenVK integration guide](https://github.com/KhronosGroup/MoltenVK/blob/main/Docs/MoltenVK_Runtime_UserGuide.md).
On a legitimate Mac/Xcode environment, supply source-built, correctly pinned
SDL2, FNA3D and supported MoltenVK libraries for the intended Apple SDK:
separate arm64 iPhone and arm64 simulator slices, regular Apple toolchain and
signing. Verify public framework/static linkage and loader symbol resolution.
No arbitrary runtime library loading from downloaded files.

A first **compile-only** SDK checkpoint for this exact original sample
(where headers and chosen SDK match the reviewed dependencies) can be done
with ordinary Xcode compiler commands:

```sh
xcrun --sdk iphoneos clang -std=c11 -arch arm64 \
  -miphoneos-version-min=15.0 -I "$SDL2_HEADERS" \
  -I "$FNA3D_CHECKOUT/include" -fsyntax-only \
  graphics/native-render-probe/native-render-probe.c
```

A compile-only check does **not** link or start the app. The caller must
supply the real SDL2 UIKit main/scene integration and correctly packaged
FNA3D/MoltenVK. The historical candidate SDL2's missing modern UIScene
support is a separately documented startup gate. Do not blindly reuse old
SDL2 startup against the newest SDK or change platform security settings.
The sample uses the standard SDL public C main path and no second renderer.
No iOS build, MoltenVK device, simulator, native JIT, Terraria or mod support
has been verified. Passing the Linux host probe must not change
graphicsBridgeReady/launchReady in the launcher.

### SDL2 touch diagnostic (not in-game controls)
The owned SDL window's event pump now forwards its own SDL_FINGERDOWN,
SDL_FINGERMOTION and SDL_FINGERUP events into the same portable touch-state
implementation used by the separate Swift UI tests. The renderer consumes one
snapshot per event/render tick. It does not inject keyboard/mouse events, run a
game, or draw a control overlay. Diagnostic aim coordinates are window points,
not the FNA backbuffer; a future game must supply its actual viewport and bind
abstract actions. UIKit safe insets come from the actual UIWindow reported by
SDL's public syswm API. No simultaneous UIKit touch recognizer is installed.

The local SDL event queue test deliberately creates events only inside a dummy
test window. With SDL2_INCLUDE_DIR and SDL2_LIBRARY set as for the host build,
run `bash graphics/native-render-probe/test-sdl-touch-queue.sh`. This covers
simultaneous touches from multiple devices, movement, short taps, coordinate
transform, cancellation, foreground/focus recovery and rejection of synthetic
mouse touches/wrong-window events. It is not proof of physical touch dispatch,
Apple safe-area behaviour, gameplay or JIT.
