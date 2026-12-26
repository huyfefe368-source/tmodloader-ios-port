# External managed scene window host

Experimental, opt-in, source-only. This is not FNA's managed Game class,
an XNA game bootstrap, input mapping, JIT, Terraria or tModLoader.

The normal image ABI job uses a pristine SDL and no scene/window shim.
Only the GPU diagnostic sets `TMLI_MANAGED_GPU=1` in both build and post-embed
verification. It patches a freshly verified SDL2 2.32.10 copy and statically
links it, FNA3D 23.10.0 and MoltenVK into **one** device FNA3D.framework.
No SDL2main. The managed scene owns UIKit, CADisplayLink and the report
window, not a second UIApplicationMain. No private code or special signing.

Main-thread contract:
1. Attach the real active UIWindowScene via TMLI_ManagedSceneAttach. Do not
   pass arbitrary pointers. Create the SDL window and FNA3D device once with
   TMLI_FrameCreate(out window,out device). A failed call returns null outputs;
   it releases resources acquired during that attempt.
2. A single tick calls TMLI_FrameReady(active): negative error, zero paused
   or zero drawable, one ready. TMLI_FrameDrawable(out pixelWidth,out
   pixelHeight) queries the live SDL Vulkan drawable and returns zero on
   successful query. This is not the fixed 320x180 backbuffer. C# calls the
   genuine FNA3D functions for clear, presentation and readback directly.
   No hidden native loop. A nonzero API readback is not proof of visibility.
3. On scene changes pause/resume and forward phase changes through the
   native state guard. Sample geometry on active frames as well as the legacy
   UIKit callback; the bridge forwards each changed orientation once. While
   inactive do not call the GPU. SDL's recursive UIKit pump and
   notification observer are disabled; this fixture does not handle
   app-level low-memory/termination notifications. Scene disconnection is
   separate. The noninteractive fixture peeks for SDL quit events only; a
   future engine must own the input queue, dispatch touch, and handle those
   application-level events explicitly.
4. Invalidate the display link, release real FNA device then SDL window using
   TMLI_FrameDestroy(), then detach the active scene. TMLI_FrameLastError()
   is a copy of the first native failure (copy the C string on the main
   thread). Keep report output for partial, paused and failed runs.

The post-link/embedded check requires 81 pinned FNA3D function names, the
Vulkan loader, and exactly nine local TMLI bridge symbols in both nm and the
real dyld exports trie. GPU build evidence also records actual compile
commands checked for the scene/window/Vulkan source files and digests of
translation units and bridge source. They prove build inputs, not device
execution, surface recovery, touch, mod support or visibility.
