#[[
This source file is part of the Swift System open source project

Copyright (c) 2020 - 2026 Apple Inc. and the Swift System project authors
Licensed under Apache License v2.0 with Runtime Library Exception

See https://swift.org/LICENSE.txt for license information
#]]

set(files
  include/CSystemLinux.h
  include/CSystemShared.h
  include/CSystemWASI.h
  include/io_uring.h
  include/LICENSE-liburing.txt)

if(SWIFT_SYSTEM_PRIVATE_MODULE_NAME)
  _swift_system_private_c_module(CSystem dir
    MODULE_MAP ${CMAKE_CURRENT_SOURCE_DIR}/include/module.modulemap
    FILES ${files})
  file(CONFIGURE OUTPUT ${dir}/CSystemSymbolPrefix.h
    CONTENT "#define CSYSTEM_SYMBOL_PREFIX @SWIFT_SYSTEM_PRIVATE_MODULE_NAME@_\n"
    @ONLY)

  add_library(CSystem OBJECT shims.c)
  set_target_properties(CSystem PROPERTIES
    POSITION_INDEPENDENT_CODE YES
    C_VISIBILITY_PRESET hidden)
  target_include_directories(CSystem PUBLIC "$<BUILD_INTERFACE:${dir}>")
else()
  add_library(CSystem STATIC shims.c)
  target_include_directories(CSystem PUBLIC
    "$<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>"
    $<INSTALL_INTERFACE:include/CSystem>)

  install(FILES ${files} include/module.modulemap
    DESTINATION include/CSystem)
endif()
set_property(GLOBAL APPEND PROPERTY SWIFT_SYSTEM_EXPORTS CSystem)
