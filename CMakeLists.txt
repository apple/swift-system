#[[
This source file is part of the Swift System open source project

Copyright (c) 2020 Apple Inc. and the Swift System project authors
Licensed under Apache License v2.0 with Runtime Library Exception

See https://swift.org/LICENSE.txt for license information
#]]

cmake_minimum_required(VERSION 3.29)
project(SwiftSystem
  LANGUAGES C Swift)

include(GNUInstallDirs)

set(SWIFT_SYSTEM_PRIVATE_MODULE_NAME "" CACHE STRING
  "Build a private copy of System with this module name (see Documentation/PrivateModule.md)")
set(SWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS "" CACHE STRING
  "Modules allowed to import the private copy")
if(SWIFT_SYSTEM_PRIVATE_MODULE_NAME)
  if(SWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS STREQUAL "")
    message(FATAL_ERROR
      "SWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS must include at least one module")
  endif()
  if(SWIFT_SYSTEM_PRIVATE_MODULE_NAME MATCHES "^(System|SystemPackage)$")
    message(FATAL_ERROR
      "SWIFT_SYSTEM_PRIVATE_MODULE_NAME cannot be System or SystemPackage")
  endif()

  # The private copy is always static. BUILD_SHARED_LIBS just determines if
  # it's installed at lib/swift or lib/swift_static.
  if(BUILD_SHARED_LIBS)
    set(SWIFT_SYSTEM_PRIVATE_RESOURCE_DIR swift)
  else()
    set(SWIFT_SYSTEM_PRIVATE_RESOURCE_DIR swift_static)
  endif()
  set(BUILD_SHARED_LIBS NO)
endif()

set(CMAKE_Swift_LANGUAGE_VERSION 6)

list(APPEND CMAKE_MODULE_PATH ${PROJECT_SOURCE_DIR}/cmake/modules)

set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
set(CMAKE_Swift_MODULE_DIRECTORY ${CMAKE_BINARY_DIR}/swift)

include(SwiftSupport)

add_subdirectory(Sources)
add_subdirectory(cmake/modules)
