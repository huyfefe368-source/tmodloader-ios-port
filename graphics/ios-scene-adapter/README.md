# Experimental SDL2 single-primary scene adapter

**Source patch and portable state tests, not a working iOS game.**
This opt-in adaptation targets the audited SDL2 release-2.32.10 commit
`5d249570393f7a37e037abf22cd6012a4cc56a71`, unchanged SDL2 public ABI, ordinary
UIKit public APIs, iPhoneOS SDK >= 26.0, deployment target iOS >= 15.0, one
primary application scene. No custom entitlements, private APIs, outside
sandbox access, runtime restrictions bypass, protected game assets, or binaries.

The older pinned SDL2 UIKit driver starts SDL_main in UIApplication's legacy
launch callback and creates its windows with initWithFrame:, without any
UIWindowScene. Apple requires scene lifecycle for apps built with the latest
SDK on iOS 27. SDL3 has scene support but using SDL3 binaries would change the
stable tML/FNA/SDL2 interop ABI. This adapter is deliberately narrow: it
continues to run the pinned SDL2 entrypoint and initializes its actual UIWindow
only after UIKit connects and activates the primary scene. The temporary black
scene window is just a boot host; it is replaced by SDL's real window or removed
if SDL_main returns before displaying. It is not a game or a renderer.

## Integration into the existing single-runner native device compile

1. On the selected runner, use the existing `prepare_ios_deps.py` unmodified
   to verify SDL2 release tar hash and prepare the *pristine disposable* source
   under `"$work/deps/SDL2"`. Do not patch a committed, shared or cached
   checkout. Then run:

```sh
python3 "$here/../ios-scene-adapter/apply_scene_patch.py" \
  --source "$work/deps/SDL2" --check-only
python3 "$here/../ios-scene-adapter/test_scene_patch.py" "$work/deps/SDL2"
cc -std=c11 -Wall -Wextra -Wpedantic -Werror \
  "$here/../ios-scene-adapter/test_scene_state.c" -o "$work/test_scene_state"
"$work/test_scene_state"
python3 "$here/../ios-scene-adapter/apply_scene_patch.py" --source "$work/deps/SDL2"
```

The patch helper guards six upstream file SHA-256s and exact anchors before
writing, rejects already patched/mismatched inputs, and preserves original
SDL license notices. It adds three private source includes. No upstream SDL
source is redistributed by this handoff.

2. In the existing CMake file after `add_subdirectory(SDL2...)` and target
   checks, add precisely this optional target-only definition:

```cmake
option(TMLI_ENABLE_SDL2_SINGLE_SCENE "Compile the experimental SDL2 scene adapter" OFF)
if(TMLI_ENABLE_SDL2_SINGLE_SCENE)
  target_compile_definitions(SDL2-static PRIVATE TMLI_SDL2_SINGLE_SCENE=1)
endif()
```

Configure the same device-SDK compile job with
`-DTMLI_ENABLE_SDL2_SINGLE_SCENE=ON`. The pinned SDL2 CMake target already
enables Objective-C ARC. Keep the existing ordinary MoltenVK/SDL2/FNA3D
static link flags and native probe source. This is a *compile/link gate only*;
never infer runtime launch from its success. A non-opt-in build retains
legacy behaviour. Do not claim the existing prepare script's pristine-SDL
absence check proves the patched variant lacks scenes.

3. When a separately reviewed real native probe app integrates the executable
   with its own standard Info.plist, merge the single top-level
   `UIApplicationSceneManifest` dictionary from `SceneManifest.plist`.
   Do not replace the rest of the plist. No scene storyboard or Swift module
   prefix. Use an ordinary launch screen, view-controller-based status bar,
   and supported interface orientations. Preserve the SDL2main entrypoint,
   no alternate fake game view. This source-only stage does **not** make an
   .app, IPA, sign, install or run.

4. Required next actual device acceptance: ordinary signed app cold-starts
   through scene delegate; SDL_main entered exactly once; original FNA3D
   Vulkan RGB probe opens a real scene window and presents/readbacks; on
   foreground/background/foreground and orientation changes delivers SDL
   lifecycle/resize events and presents again without detached window or
   duplicate main. Touch input remains the existing SDL UIKit implementation.
   Report OS/SDK/device, probe readback, visible color frames, and lifecycle
   logs. A successful iPhoneOS link is only a prerequisite.

## Design limits

- One application-role primary scene; no multiple windows, external displays,
  CarPlay, scene state restoration, Catalyst or tvOS. Scene disconnect after
  main starts issues a normal SDL_QUIT and will not invoke main twice. The
  patch does not promise reconnect/restart of a disconnected scene.
- SDL2's main starts on first scene active; a canceled/deferred activation
  waits for reactivation. Scene lifecycle replaces process active/resign/
  background/foreground notifications; process memory and termination
  notifications stay. Normal SDL lifecycle callbacks are reused.
- On iOS 26+ the primary scene's effectiveGeometry and public
  didUpdateEffectiveGeometry callback are used, with iOS 15-25's public
  coordinateSpace/interfaceOrientation and legacy geometry callback fallback.
  UIKit view-controller layout remains the actual resize-event source; no
  fake size, no scene-orientation forcing. Physical screen-mode changes
  unsupported. Full iPad window resizing and swapchain recreation remain
  device acceptance work, not a tested feature.
- No scene URL/open-context routing, drag/drop expansion, special keyboard
  APIs, or new renderer. Existing app delegate legacy URL callbacks remain
  but scene-based launch URL import needs separate work if used.
- Out of scope: managed runtime boot on a physical iPhone, tModLoader
  installation/mod loading, Terraria content, audio, input/graphics device
  verification, Vulkan portability/runtime errors, app signing/distribution.
- The portable Linux tests exercise state graph and exact source patching only.
  UIKit Objective-C compilation, Info.plist integration, actual lifecycle,
  working swapchain and device presentation are unverified. Compile with the
  actual Apple SDK before attempting a public-API app launch.

## Verified local checks

```sh
cc -std=c11 -Wall -Wextra -Wpedantic -Werror -O2 test_scene_state.c -o test_scene_state
./test_scene_state
cc -std=c11 -Wall -Wextra -Wpedantic -Werror -fsanitize=undefined -O1 test_scene_state.c -o test_scene_state_ubsan
./test_scene_state_ubsan
python3 test_scene_patch.py /absolute/path/to/pristine/SDL2
```

Four explicit C sequences plus every reachable state/event edge (104), normal
and UBSan builds passed. Five Python tests on exact prepared SDL source passed:
apply/check/no writes, mismatched source refusal, conflicting new file refusal,
single-scene manifest, source contract. These tests require no Apple SDK.

## Official references and notices

- SDL2 exact pin:
  https://github.com/libsdl-org/SDL/tree/5d249570393f7a37e037abf22cd6012a4cc56a71
- SDL3 upstream scene implementation for design comparison only:
  https://github.com/libsdl-org/SDL/commit/b46e26e65aac8f7d5b5c83d43ea99a507c093930
- Apple's migration requirement:
  https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle
- UIKit effective geometry:
  https://developer.apple.com/documentation/uikit/uiwindowscene/effectivegeometry
- Public Objective-C callback and Metal geometry:
  https://developer.apple.com/documentation/metal/managing-your-metal-app-window-in-ipados
- SDL2 copyright/license notices remain in the exact upstream input. New
  adapter and state logic are original and provided under the zlib license
  in LICENSE.txt. Modified upstream files are expressly marked. No claim of
  SDL upstream approval.

## Optional managed-owned scene (frame host only)

For an already-running .NET UIKit application, start with a **fresh** pinned
SDL source and pass `--managed-scene` to the patch helper (including when
running `--check-only`). Compile SDL2-static with **both**
`TMLI_SDL2_SINGLE_SCENE=1` and `TMLI_SDL2_MANAGED_SCENE=1`. This alternate
tree omits the SDL application bootstrap and both native delegate classes:
SDL_UIKitRunApp returns an error. Do **not** merge SceneManifest.plist into
this app. Its existing managed delegate and run loop retain ownership.

All four C functions take a borrowed, live UIWindowScene.Handle on the main
thread. Keep the managed scene and its report window alive. Attach only once
in a foreground-active application scene before initializing SDL video.
Forward phase changes for that scene only. Sample geometry on active display
ticks and the legacy geometry callback; the native bridge forwards changed
orientation once and selects the current geometry API for that OS. Render on
display ticks while active. At completion or scene disconnect, stop the display link,
dispose FNA3D, destroy the SDL window, shut down SDL video, then detach. The
managed host re-keys its own report window if the scene is still connected.

- `int TMLI_ManagedSceneAttach(void *scene)`: 0 on success.
- `int TMLI_ManagedScenePhase(void *scene, int event)`: events 1 resign,
  2 entered background, 3 entering foreground, 4 active. Returns 1 if active,
  0 if paused, <0 on invalid owner, thread or input.
- `int TMLI_ManagedSceneGeometry(void *scene)`: 0 on success.
- `int TMLI_ManagedSceneDetach(void *scene)`: 0 on success; rejects an active
  SDL video device. The SDL window and viewport are not the managed report window.

This is a public-API scene bridge, not a game, native JIT, or display witness.
