cmake_minimum_required(VERSION 3.24)

# The optional bundle uses the same linked RGB probe, not a game.
if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
  message(FATAL_ERROR "Device-target iOS SDK only")
endif()
if(NOT CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
  message(FATAL_ERROR "Use exactly arm64 (the official public MoltenVK static slice)")
endif()
if(NOT CMAKE_OSX_SYSROOT MATCHES "[Ii][Pp]hone[Oo][Ss]")
  message(FATAL_ERROR "Use iphoneos, not simulator/macOS SDK")
endif()
if(NOT CMAKE_OSX_DEPLOYMENT_TARGET STREQUAL "15.0")
  message(FATAL_ERROR "Use the audited deployment target 15.0")
endif()

project(TMLILegacyIOSNativeCompile LANGUAGES C CXX OBJC)

foreach(var FNA3D_SOURCE SDL2_SOURCE MOLTENVK_ARCHIVE NATIVE_PROBE_SOURCE)
  if(NOT IS_ABSOLUTE "${${var}}" OR NOT EXISTS "${${var}}")
    message(FATAL_ERROR "Supply a verified absolute path for ${var}")
  endif()
endforeach()

# Match the stable tML SDL2 ABI; use only the Vulkan surface for this probe.
set(SDL_SHARED OFF CACHE BOOL "" FORCE)
set(SDL_STATIC ON CACHE BOOL "" FORCE)
set(SDL_TEST OFF CACHE BOOL "" FORCE)
set(SDL_TESTS OFF CACHE BOOL "" FORCE)
set(SDL2_DISABLE_SDL2MAIN OFF CACHE BOOL "" FORCE)
set(SDL_OPENGL OFF CACHE BOOL "" FORCE)
set(SDL_OPENGLES OFF CACHE BOOL "" FORCE)
set(SDL_VULKAN ON CACHE BOOL "" FORCE)
set(SDL_METAL ON CACHE BOOL "" FORCE)
add_subdirectory("${SDL2_SOURCE}" "${CMAKE_CURRENT_BINARY_DIR}/sdl2" EXCLUDE_FROM_ALL)
if(NOT TARGET SDL2::SDL2-static OR NOT TARGET SDL2::SDL2main)
  message(FATAL_ERROR "Reviewed SDL2 static targets missing")
endif()

option(TMLI_ENABLE_SDL2_SINGLE_SCENE "Compile the experimental SDL2 scene adapter" OFF)
if(TMLI_ENABLE_SDL2_SINGLE_SCENE)
  target_compile_definitions(SDL2-static PRIVATE TMLI_SDL2_SINGLE_SCENE=1)
endif()

# Exact source list of FNA3D's pinned Xcode-iOS target (not current FNA3D
# main and not the desktop CMake's OpenGL/D3D backends).
set(TMLI_FNA3D_IOS_SOURCES
  src/FNA3D_Memory.c
  MojoShader/profiles/mojoshader_profile_spirv.c
  MojoShader/profiles/mojoshader_profile_common.c
  src/FNA3D_Driver_Vulkan.c
  MojoShader/mojoshader.c
  MojoShader/mojoshader_effects.c
  src/FNA3D_CommandBuffer.c
  MojoShader/mojoshader_vulkan.c
  src/FNA3D.c
  MojoShader/mojoshader_common.c
  src/FNA3D_PipelineCache.c
  src/FNA3D_Image.c
)
set(TMLI_FNA3D_IOS_DEFINES
  FNA3D_DRIVER_VULKAN
  MOJOSHADER_NO_VERSION_INCLUDE
  MOJOSHADER_USE_SDL_STDLIB
  MOJOSHADER_EFFECT_SUPPORT
  MOJOSHADER_DEPTH_CLIPPING
  MOJOSHADER_FLIP_RENDERTARGET
  MOJOSHADER_XNA4_VERTEX_TEXTURES
  COMPILER_SUPPORT=0
  SUPPORT_PROFILE_ARB1=0
  SUPPORT_PROFILE_ARB1_NV=0
  SUPPORT_PROFILE_BYTECODE=0
  SUPPORT_PROFILE_D3D=0
  SUPPORT_PROFILE_GLSPIRV=0
  SUPPORT_PROFILE_METAL=0
  SUPPORT_PROFILE_SPIRV=1
  SUPPORT_PROFILE_HLSL=0
  SUPPORT_PROFILE_GLSL=0
  SUPPORT_PROFILE_GLSL120=0
  SUPPORT_PROFILE_GLSLES=0
)
set(native_sources "")
foreach(file IN LISTS TMLI_FNA3D_IOS_SOURCES)
  list(APPEND native_sources "${FNA3D_SOURCE}/${file}")
endforeach()
add_library(tmli_legacy_fna3d STATIC ${native_sources})
set_target_properties(tmli_legacy_fna3d PROPERTIES OUTPUT_NAME "FNA3D-ios-arm64-probe"
    C_STANDARD 11 C_EXTENSIONS ON)
target_compile_definitions(tmli_legacy_fna3d PRIVATE ${TMLI_FNA3D_IOS_DEFINES})
target_include_directories(tmli_legacy_fna3d PUBLIC "${FNA3D_SOURCE}/include"
  PRIVATE "${FNA3D_SOURCE}/src" "${FNA3D_SOURCE}/MojoShader"
          "${FNA3D_SOURCE}/Vulkan-Headers/include")
target_link_libraries(tmli_legacy_fna3d PUBLIC SDL2::SDL2-static)

# Ordinary public static linking. SDL's own iOS Vulkan loader looks for this
# exported public entrypoint. The explicit link reference keeps the verified
# archive's ordinary Vulkan entrypoint in the Mach-O; no runtime code loading
# outside the signed app, special entitlements or platform workarounds.
add_executable(tmli_ios_renderer_compile_probe "${NATIVE_PROBE_SOURCE}")
target_sources(tmli_ios_renderer_compile_probe PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/../Sources/CTouchState/tmli_touch.c"
    "${CMAKE_CURRENT_LIST_DIR}/../native-render-probe/ios-safe-insets.m")
target_include_directories(tmli_ios_renderer_compile_probe PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/../Sources/CTouchState/include")
set_target_properties(tmli_ios_renderer_compile_probe PROPERTIES
    MACOSX_BUNDLE FALSE LINKER_LANGUAGE CXX C_STANDARD 11 C_EXTENSIONS OFF)
target_compile_options(tmli_ios_renderer_compile_probe PRIVATE
    -Wall -Wextra -Wpedantic -Werror)
target_link_libraries(tmli_ios_renderer_compile_probe PRIVATE
  SDL2::SDL2main tmli_legacy_fna3d SDL2::SDL2-static "${MOLTENVK_ARCHIVE}")
target_link_options(tmli_ios_renderer_compile_probe PRIVATE
  "LINKER:-ObjC"
  "LINKER:-u,_vkGetInstanceProcAddr"
  "LINKER:-exported_symbol,_vkGetInstanceProcAddr")
# Retain and export each native symbol requested by pinned managed FNA.
file(STRINGS "${CMAKE_CURRENT_LIST_DIR}/fna-managed-exports.txt" TMLI_FNA_IMPORTS)
list(LENGTH TMLI_FNA_IMPORTS TMLI_FNA_IMPORT_COUNT)
if(NOT TMLI_FNA_IMPORT_COUNT EQUAL 81)
  message(FATAL_ERROR "Incorrect pinned managed FNA symbol count")
endif()
foreach(symbol IN LISTS TMLI_FNA_IMPORTS)
  if(NOT symbol MATCHES "^FNA3D_[A-Za-z0-9_]+$")
    message(FATAL_ERROR "Invalid managed FNA export name")
  endif()
  target_link_options(tmli_ios_renderer_compile_probe PRIVATE
    "LINKER:-u,_${symbol}" "LINKER:-exported_symbol,_${symbol}")
endforeach()

# Official MoltenVK static linking guide's public iOS frameworks.
foreach(framework Metal Foundation QuartzCore CoreGraphics IOSurface UIKit)
  find_library(fw_${framework} NAMES "${framework}" REQUIRED)
  target_link_libraries(tmli_ios_renderer_compile_probe PRIVATE
    "${fw_${framework}}")
endforeach()

# Package only the existing SDL_main diagnostic. Do not substitute a second
# entry point, an app host pretending to render, or any external assets.
option(TMLI_BUILD_RENDERER_APP "Emit device RGB probe as a standard app bundle" OFF)
set(TMLI_PROBE_BUNDLE_ID "org.tmli.lab.rgbprobe" CACHE STRING "Device probe bundle ID")
if(TMLI_BUILD_RENDERER_APP)
  if(NOT TMLI_ENABLE_SDL2_SINGLE_SCENE)
    message(FATAL_ERROR "The device probe requires the single-scene SDL2 adapter")
  endif()
  if(NOT TMLI_PROBE_BUNDLE_ID MATCHES "^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$")
    message(FATAL_ERROR "Invalid probe bundle ID")
  endif()
  target_compile_definitions(tmli_ios_renderer_compile_probe PRIVATE TMLI_DEVICE_PROBE_APP=1)
  target_sources(tmli_ios_renderer_compile_probe PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/ProbeResult.m")
  set_source_files_properties(ProbeResult.m PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
  target_include_directories(tmli_ios_renderer_compile_probe PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
  set_target_properties(tmli_ios_renderer_compile_probe PROPERTIES
    MACOSX_BUNDLE TRUE
    OUTPUT_NAME TMLIRGBProbe
    MACOSX_BUNDLE_GUI_IDENTIFIER "${TMLI_PROBE_BUNDLE_ID}"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/RGBProbe-Info.plist.in"
    XCODE_GENERATE_SCHEME TRUE
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${TMLI_PROBE_BUNDLE_ID}"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1")
endif()

include("${CMAKE_CURRENT_LIST_DIR}/managed-abi/Framework.cmake")
