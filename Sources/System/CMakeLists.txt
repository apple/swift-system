#[[
This source file is part of the Swift System open source project

Copyright (c) 2020 - 2026 Apple Inc. and the Swift System project authors
Licensed under Apache License v2.0 with Runtime Library Exception

See https://swift.org/LICENSE.txt for license information
#]]

add_library(SystemPackage
  Errno.swift
  ErrnoWindows.swift
  FileDescriptor.swift
  FileHelpers.swift
  FileOperations.swift
  FilePermissions.swift
  MachPort.swift
  PlatformString.swift
  SystemString.swift
  Util.swift
  Util+StringArray.swift
  UtilConsumers.swift
  WinSDK+Overlay.swift)
set_target_properties(SystemPackage PROPERTIES
  INTERFACE_INCLUDE_DIRECTORIES ${CMAKE_Swift_MODULE_DIRECTORY})

# Availability macro definitions.
# Should stay in sync with the `availability` array in Package.swift,
# matching `sourceAvailability`, which is the minimum Swift availability.
# Availability support for Darwin platforms is omitted.
set(SWIFT_SYSTEM_AVAILABILITY_VERSIONS
  0.0.1 0.0.2 0.0.3
  1.1.0 1.1.1 1.2.0 1.2.1 1.3.0 1.3.1 1.3.2 1.4.0
  1.7.0 1.9.0
  199)
set(SWIFT_SYSTEM_SOURCE_AVAILABILITY
  "macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, visionOS 1.0")
set(SWIFT_SYSTEM_AVAILABILITY_MACRO)
foreach(version IN LISTS SWIFT_SYSTEM_AVAILABILITY_VERSIONS)
  list(APPEND SWIFT_SYSTEM_AVAILABILITY_MACRO
    "SHELL:-enable-experimental-feature \"AvailabilityMacro=System ${version}:${SWIFT_SYSTEM_SOURCE_AVAILABILITY}\"")
endforeach()

target_compile_options(SystemPackage PRIVATE
  -enable-experimental-feature Lifetimes
  ${SWIFT_SYSTEM_AVAILABILITY_MACRO}
  "SHELL:-package-name swift-system")
target_sources(SystemPackage PRIVATE
  FilePath/FilePath.swift
  FilePath/FilePathComponents.swift
  FilePath/FilePathComponentView.swift
  FilePath/FilePathParsing.swift
  FilePath/FilePathString.swift
  FilePath/FilePathSyntax.swift
  FilePath/FilePathTemp.swift
  FilePath/FilePathTempPosix.swift
  FilePath/FilePathTempWindows.swift
  FilePath/FilePathWindows.swift)
target_sources(SystemPackage PRIVATE
  FileSystem/FileFlags.swift
  FileSystem/FileMode.swift
  FileSystem/FileType.swift
  FileSystem/Identifiers.swift
  FileSystem/MountFlags.swift
  FileSystem/Stat.swift
  FileSystem/StatFS.swift)
if(CMAKE_SYSTEM_NAME STREQUAL Linux)
  target_sources(SystemPackage PRIVATE
    IORing/IOCompletion.swift
    IORing/IORequest.swift
    IORing/IORing.swift
    IORing/IORing+Util.swift
    IORing/PollEvents.swift
    IORing/RawIORequest.swift)
endif()
target_sources(SystemPackage PRIVATE
  Internals/Backcompat.swift
  Internals/CInterop.swift
  Internals/Constants.swift
  Internals/Exports.swift
  Internals/Mocking.swift
  Internals/RawBuffer.swift
  Internals/Syscalls.swift
  Internals/WindowsSyscallAdapters.swift)
target_link_libraries(SystemPackage PUBLIC
  CSystem)
if(CMAKE_SYSTEM_NAME STREQUAL Linux)
  target_link_libraries(SystemPackage PUBLIC
    CSystemStatFS)
endif()

set(SWIFT_SYSTEM_APPLE_PLATFORMS "Darwin" "iOS" "watchOS" "tvOS" "visionOS")
if(CMAKE_SYSTEM_NAME IN_LIST SWIFT_SYSTEM_APPLE_PLATFORMS)
  target_compile_definitions(SystemPackage PRIVATE SYSTEM_PACKAGE_DARWIN)
endif()

if(SWIFT_SYSTEM_PRIVATE_MODULE_NAME)
  set(name ${SWIFT_SYSTEM_PRIVATE_MODULE_NAME})
  add_library(${name} ALIAS SystemPackage)
  set_target_properties(SystemPackage PROPERTIES
    Swift_MODULE_NAME ${name}
    OUTPUT_NAME ${name})
  foreach(module CSystem CSystemIOUring CSystemStatFS)
    target_compile_options(SystemPackage PRIVATE
      "SHELL:-module-alias ${module}=${name}${module}")
  endforeach()
  foreach(client IN LISTS SWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS)
    target_compile_options(SystemPackage PRIVATE
      "SHELL:-Xfrontend -allowable-client -Xfrontend ${client}")
  endforeach()
endif()

_install_target(SystemPackage)
set_property(GLOBAL APPEND PROPERTY SWIFT_SYSTEM_EXPORTS SystemPackage)
