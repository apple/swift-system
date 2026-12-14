#!/bin/bash
#
# This source file is part of the Swift System open source project
#
# Copyright (c) 2026 Apple Inc. and the Swift System project authors
# Licensed under Apache License v2.0 with Runtime Library Exception
#
# See https://swift.org/LICENSE.txt for license information
#
# Builds a private copy of System by following "Building with another build
# system" in Documentation/PrivateModule.md, and installs it as the CMake build
# does with BUILD_SHARED_LIBS off.
#
# Usage: build-without-cmake.sh <install prefix> <module name> <client>...

set -euo pipefail

if [ $# -lt 3 ]; then
  echo "usage: $0 <install prefix> <module name> <client>..." >&2
  exit 2
fi
prefix=$1
name=$2
shift 2
root=$(cd "$(dirname "$0")/../.." && pwd)
cc=${CC:-clang}
swiftc=${SWIFTC:-swiftc}
system=$(uname -s)
c_module_dir=$prefix/lib/swift_static
module_dir=$c_module_dir/$(echo "$system" | tr '[:upper:]' '[:lower:]')
c_system=$c_module_dir/${name}CSystem
if [ -e "$c_system" ]; then
  echo "error: $c_system already exists" >&2
  exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 1. C modules
mkdir -p "$module_dir"
cp -R "$root/Sources/CSystem/include" "$c_system"
include_args=(-I "$c_system")
if [ "$system" = Linux ]; then
  cp -R "$root/Sources/CSystemStatFS" "$c_module_dir/${name}CSystemStatFS"
  include_args+=(-I "$c_module_dir/${name}CSystemStatFS")
fi
for map in "$c_module_dir/$name"*/module.modulemap; do
  sed "s/^module /module $name/" "$map" > "$work/module.modulemap"
  mv "$work/module.modulemap" "$map"
done

# 2. Symbol prefix
echo "#define CSYSTEM_SYMBOL_PREFIX ${name}_" > "$c_system/CSystemSymbolPrefix.h"

# 3. C shims
"$cc" -c -O2 -fPIC -fvisibility=hidden -I "$c_system" \
  "$root/Sources/CSystem/shims.c" -o "$work/shims.o"

# 4. Swift, with the flags from Sources/System/CMakeLists.txt and the doc
cmake_lists=$root/Sources/System/CMakeLists.txt
versions=$(sed -n '/^set(SWIFT_SYSTEM_AVAILABILITY_VERSIONS$/,/)$/p' "$cmake_lists" \
  | sed -e 1d -e 's/)$//')
availability=$(sed -n '/^set(SWIFT_SYSTEM_SOURCE_AVAILABILITY$/{n;s/^ *"\(.*\)")$/\1/p;}' \
  "$cmake_lists")
if [ -z "$versions" ] || [ -z "$availability" ]; then
  echo "error: can't read the availability macros in $cmake_lists" >&2
  exit 1
fi
flags=(-enable-experimental-feature Lifetimes -package-name swift-system)
for version in $versions; do
  flags+=(-enable-experimental-feature "AvailabilityMacro=System $version:$availability")
done
if [ "$system" = Darwin ]; then
  flags+=(-D SYSTEM_PACKAGE_DARWIN)
fi
flags+=(-static -module-name "$name" -module-link-name "$name")
for module in CSystem CSystemIOUring CSystemStatFS; do
  flags+=(-module-alias "$module=$name$module")
done
for client in "$@"; do
  flags+=(-Xfrontend -allowable-client -Xfrontend "$client")
done

# IORing's files are empty except on Linux.
sources=()
while IFS= read -r source; do
  sources+=("$source")
done < <(find "$root/Sources/System" -name '*.swift' | sort)

"$swiftc" -emit-library -parse-as-library -swift-version 6 -O -wmo \
  "${flags[@]}" "${include_args[@]}" "${sources[@]}" "$work/shims.o" \
  -emit-module -emit-module-path "$module_dir/$name.swiftmodule" \
  -o "$module_dir/lib$name.a"
echo "OK: built $module_dir/lib$name.a"
