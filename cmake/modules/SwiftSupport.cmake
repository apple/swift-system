#[[
This source file is part of the Swift System open source project

Copyright (c) 2020 Apple Inc. and the Swift System project authors
Licensed under Apache License v2.0 with Runtime Library Exception

See https://swift.org/LICENSE.txt for license information
#]]

# Returns the architecture name in a variable
#
# Usage:
#   get_swift_host_arch(result_var_name)
#
# Sets ${result_var_name} with the converted architecture name derived from
# CMAKE_SYSTEM_PROCESSOR.
function(get_swift_host_arch result_var_name)
  if("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "x86_64")
    set("${result_var_name}" "x86_64" PARENT_SCOPE)
  elseif ("${CMAKE_SYSTEM_PROCESSOR}" MATCHES "AArch64|aarch64|arm64|ARM64")
    if(CMAKE_SYSTEM_NAME MATCHES Darwin)
      set("${result_var_name}" "arm64" PARENT_SCOPE)
    else()
      set("${result_var_name}" "aarch64" PARENT_SCOPE)
    endif()
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "ppc64")
    set("${result_var_name}" "powerpc64" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "ppc64le")
    set("${result_var_name}" "powerpc64le" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "s390x")
    set("${result_var_name}" "s390x" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "armv6l")
    set("${result_var_name}" "armv6" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "armv7l")
    set("${result_var_name}" "armv7" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "armv7-a")
    set("${result_var_name}" "armv7" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "amd64")
    set("${result_var_name}" "x86_64" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "AMD64")
    set("${result_var_name}" "x86_64" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "IA64")
    set("${result_var_name}" "itanium" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "x86")
    set("${result_var_name}" "i686" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "i686")
    set("${result_var_name}" "i686" PARENT_SCOPE)
  elseif("${CMAKE_SYSTEM_PROCESSOR}" STREQUAL "riscv64")
    set("${result_var_name}" "riscv64" PARENT_SCOPE)
  else()
    message(FATAL_ERROR "Unrecognized architecture on host system: ${CMAKE_SYSTEM_PROCESSOR}")
  endif()
endfunction()

# Returns the os name in a variable
#
# Usage:
#   get_swift_host_os(result_var_name)
#
#
# Sets ${result_var_name} to SWIFT_SYSTEM_NAME if it's set, or else to the
# converted OS name derived from CMAKE_SYSTEM_NAME.
function(get_swift_host_os result_var_name)
  if(SWIFT_SYSTEM_NAME)
    set(${result_var_name} ${SWIFT_SYSTEM_NAME} PARENT_SCOPE)
  elseif(CMAKE_SYSTEM_NAME STREQUAL Darwin)
    set(${result_var_name} macosx PARENT_SCOPE)
  else()
    string(TOLOWER ${CMAKE_SYSTEM_NAME} cmake_system_name_lc)
    set(${result_var_name} ${cmake_system_name_lc} PARENT_SCOPE)
  endif()
endfunction()

if(NOT Swift_MODULE_TRIPLE)
  # Attempt to get the module triple from the Swift compiler.
  set(module_triple_command "${CMAKE_Swift_COMPILER}" -print-target-info)
  if(CMAKE_Swift_COMPILER_TARGET)
    list(APPEND module_triple_command -target ${CMAKE_Swift_COMPILER_TARGET})
  endif()
  execute_process(COMMAND ${module_triple_command}
    OUTPUT_VARIABLE target_info_json)
  string(JSON module_triple GET "${target_info_json}" "target" "moduleTriple")

  # Exit now if we failed to infer the triple.
  if(NOT module_triple)
    message(FATAL_ERROR
      "Failed to get module triple from Swift compiler. "
      "Compiler output: ${target_info_json}")
  endif()

  # Cache the module triple for future use.
  set(Swift_MODULE_TRIPLE "${module_triple}" CACHE STRING "swift module triple used for installed swiftmodule and swiftinterface files")
  mark_as_advanced(Swift_MODULE_TRIPLE)
endif()

function(_install_target module)
  get_swift_host_os(swift_os)
  get_target_property(type ${module} TYPE)

  if(type STREQUAL STATIC_LIBRARY)
    set(swift swift_static)
  else()
    set(swift swift)
  endif()

  if(SWIFT_SYSTEM_PRIVATE_MODULE_NAME)
    # Next to the toolchain's runtime libraries, which are always under lib.
    set(libdir lib)
    set(swift ${SWIFT_SYSTEM_PRIVATE_RESOURCE_DIR})
    # Only static clients' clients need the library.
    if(swift STREQUAL swift_static)
      install(TARGETS ${module} ARCHIVE DESTINATION ${libdir}/${swift}/${swift_os})
    endif()
  else()
    set(libdir ${CMAKE_INSTALL_LIBDIR})
    install(TARGETS ${module})
  endif()
  if(type STREQUAL EXECUTABLE)
    return()
  endif()

  get_target_property(module_name ${module} Swift_MODULE_NAME)
  if(NOT module_name)
    set(module_name ${module})
  endif()

  install(FILES $<TARGET_PROPERTY:${module},Swift_MODULE_DIRECTORY>/${module_name}.swiftdoc
    DESTINATION ${libdir}/${swift}/${swift_os}/${module_name}.swiftmodule
    RENAME ${Swift_MODULE_TRIPLE}.swiftdoc)
  install(FILES $<TARGET_PROPERTY:${module},Swift_MODULE_DIRECTORY>/${module_name}.swiftmodule
    DESTINATION ${libdir}/${swift}/${swift_os}/${module_name}.swiftmodule
    RENAME ${Swift_MODULE_TRIPLE}.swiftmodule)
endfunction()

# Copies a C module into ${PROJECT_BINARY_DIR}/include/<private name><module>
# with its module names prefixed, and installs that directory. Sets dir_var to
# the directory.
#
# Usage:
#   _swift_system_private_c_module(module dir_var
#     MODULE_MAP path FILES path...)
function(_swift_system_private_c_module module dir_var)
  cmake_parse_arguments(ARG "" "MODULE_MAP" "FILES" ${ARGN})
  set(name ${SWIFT_SYSTEM_PRIVATE_MODULE_NAME})
  set(dir ${PROJECT_BINARY_DIR}/include/${name}${module})

  foreach(path IN LISTS ARG_FILES)
    get_filename_component(file ${path} NAME)
    configure_file(${path} ${dir}/${file} COPYONLY)
  endforeach()

  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${ARG_MODULE_MAP})
  file(READ ${ARG_MODULE_MAP} contents)
  string(REGEX REPLACE "(^|\n)module " "\\1module ${name}" contents "${contents}")
  file(CONFIGURE OUTPUT ${dir}/module.modulemap CONTENT "${contents}" @ONLY)
  install(DIRECTORY ${dir} DESTINATION lib/${SWIFT_SYSTEM_PRIVATE_RESOURCE_DIR})

  set(${dir_var} ${dir} PARENT_SCOPE)
endfunction()
