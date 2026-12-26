# Included at the end of the existing audited iPhoneOS-only CMake project.
# OFF by default. This build does not sign or install any code.
option(TMLI_BUILD_MANAGED_FNA_FRAMEWORK "Build optional FNA3D managed ABI fixture" OFF)
if(TMLI_BUILD_MANAGED_FNA_FRAMEWORK)
  add_library(tmli_managed_fna_framework SHARED EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/framework-anchor.c")
  set_target_properties(tmli_managed_fna_framework PROPERTIES
    OUTPUT_NAME FNA3D FRAMEWORK TRUE
    MACOSX_FRAMEWORK_INFO_PLIST "${CMAKE_CURRENT_LIST_DIR}/Framework-Info.plist.in"
    MACOSX_FRAMEWORK_IDENTIFIER org.tmli.lab.fna3d.framework
    MACOSX_FRAMEWORK_BUNDLE_VERSION 1
    MACOSX_FRAMEWORK_SHORT_VERSION_STRING "23.10.0"
    LINKER_LANGUAGE CXX MACOSX_RPATH TRUE
    INSTALL_NAME_DIR "@rpath" BUILD_WITH_INSTALL_NAME_DIR TRUE)
  # Do NOT link SDL2main or an existing app executable. The managed device
  # host owns the single UIKit entrypoint; PNG/ABI tests never SDL_Init.
  target_link_libraries(tmli_managed_fna_framework PRIVATE
    tmli_legacy_fna3d SDL2::SDL2-static "${MOLTENVK_ARCHIVE}")
  foreach(fw Metal Foundation QuartzCore CoreGraphics IOSurface UIKit)
    target_link_libraries(tmli_managed_fna_framework PRIVATE "${fw_${fw}}")
  endforeach()
  target_link_options(tmli_managed_fna_framework PRIVATE "LINKER:-ObjC")
  foreach(symbol IN ITEMS ${TMLI_FNA_IMPORTS} vkGetInstanceProcAddr)
    target_link_options(tmli_managed_fna_framework PRIVATE
      "LINKER:-u,_${symbol}" "LINKER:-exported_symbol,_${symbol}")
  endforeach()
endif()
