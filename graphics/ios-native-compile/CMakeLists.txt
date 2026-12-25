cmake_minimum_required(VERSION 3.24)

# This target is compile/link evidence only. Never make an .app or launch it.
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
# Official MoltenVK static linking guide's public iOS frameworks.
foreach(framework Metal Foundation QuartzCore CoreGraphics IOSurface UIKit)
  find_library(fw_${framework} NAMES "${framework}" REQUIRED)
  target_link_libraries(tmli_ios_renderer_compile_probe PRIVATE
    "${fw_${framework}}")
endforeach()
