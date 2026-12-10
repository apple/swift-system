#!/bin/bash
#
# This source file is part of the Swift System open source project
#
# Copyright (c) 2026 Apple Inc. and the Swift System project authors
# Licensed under Apache License v2.0 with Runtime Library Exception
#
# See https://swift.org/LICENSE.txt for license information
#
# Checks that, for a private copy of System:
#   1. Every non-weak symbol it defines contains its module name.
#   2. Only allowed clients can import it, and its C modules don't use the
#      package's names.
#   3. A client can import it next to SystemPackage, link both, and run.
#   4. Importing it @_implementationOnly hides it from downstream clients.
#
# Build the copy with BUILD_SHARED_LIBS off (so it installs its library) and
# SWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS=PrivateSystemClient.
#
# Usage: check.sh <copy's install prefix> <copy's module name> <SystemPackage build dir>

set -euo pipefail

if [ $# -ne 3 ]; then
  echo "usage: $0 <install prefix> <module name> <SystemPackage build dir>" >&2
  exit 2
fi
prefix=$1
name=$2
package_build=$(cd "$3" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
swiftc=${SWIFTC:-swiftc}
nm=${NM:-nm}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

library=$(find "$prefix/lib" -path '*/swift_static/*' -name "lib$name.a" | head -n 1)
if [ -z "$library" ]; then
  echo "error: no lib$name.a under $prefix/lib/swift_static" >&2
  exit 1
fi
module_dir=$(dirname "$library")
c_module_dir=$(dirname "$module_dir")

# 1. Symbols. ELF marks weak symbols by type; Mach-O needs --no-weak.
nm_flags="-g --defined-only"
if "$nm" --help 2>&1 | grep -q -e '--no-weak'; then
  nm_flags="$nm_flags --no-weak"
fi
"$nm" $nm_flags "$library" | awk 'NF == 3 && $2 !~ /^[VvWw]$/ { print $3 }' \
  | sort -u > "$work/symbols"
if [ ! -s "$work/symbols" ]; then
  echo "error: $nm found no symbols in $library" >&2
  exit 1
fi
if grep -v -F "$name" "$work/symbols" > "$work/unnamespaced"; then
  echo "error: $library defines symbols without '$name':" >&2
  cat "$work/unnamespaced" >&2
  exit 1
fi
echo "OK: every symbol $(basename "$library") defines contains '$name'"

# 2. Allowed clients and C module names
include_args=(-I "$module_dir" -I "$c_module_dir")
echo "import $name" > "$work/import.swift"
if "$swiftc" -typecheck -module-name NotAllowed "${include_args[@]}" "$work/import.swift" 2> "$work/import.log"; then
  echo "error: module NotAllowed imported $name" >&2
  exit 1
fi
if ! grep -q "doesn't allow importation" "$work/import.log"; then
  cat "$work/import.log" >&2
  exit 1
fi
echo "OK: other modules can't import $name"

map_args=()
for map in "$c_module_dir/$name"*/module.modulemap; do
  map_args+=(-Xcc "-fmodule-map-file=$map")
done
for module in CSystem CSystemIOUring CSystemStatFS; do
  echo "import $module" > "$work/import.swift"
  if "$swiftc" -typecheck "${map_args[@]}" "$work/import.swift" 2> "$work/import.log" \
      || ! grep -q "no such module '$module'" "$work/import.log"; then
    echo "error: importing $module next to $name's C modules didn't fail with 'no such module':" >&2
    cat "$work/import.log" >&2
    exit 1
  fi
done
echo "OK: $name's C modules don't use the package's names"

# 3. Two copies in one executable
cat > "$work/main.swift" <<EOF
import $name
import SystemPackage

func check(_ ok: Bool, _ what: String) {
  if !ok { fatalError("\(what) differs between the copies") }
}

// Uses the strerror_r shim.
check($name.Errno(rawValue: 2).description
  == SystemPackage.Errno(rawValue: 2).description, "Errno.description")

#if !os(Windows)
// Uses the pipe2 and dup3 shims.
@available(macOS 27, *)
func privateRoundTrip() throws -> [UInt8] {
  let (readEnd, writeEnd) = try $name.FileDescriptor.pipe(options: .closeOnExec)
  let copy = try writeEnd.duplicate(
    as: $name.FileDescriptor(rawValue: 200), options: .closeOnExec)
  try writeEnd.close()
  _ = try copy.writeAll([42])
  try copy.close()
  var buffer: [UInt8] = [0]
  _ = try buffer.withUnsafeMutableBytes { try readEnd.read(into: \$0) }
  try readEnd.close()
  return buffer
}

@available(macOS 27, *)
func packageRoundTrip() throws -> [UInt8] {
  let (readEnd, writeEnd) = try SystemPackage.FileDescriptor.pipe(options: .closeOnExec)
  let copy = try writeEnd.duplicate(
    as: SystemPackage.FileDescriptor(rawValue: 201), options: .closeOnExec)
  try writeEnd.close()
  _ = try copy.writeAll([42])
  try copy.close()
  var buffer: [UInt8] = [0]
  _ = try buffer.withUnsafeMutableBytes { try readEnd.read(into: \$0) }
  try readEnd.close()
  return buffer
}

if #available(macOS 27, *) {
  check(try privateRoundTrip() == packageRoundTrip(), "pipe and duplicate")
}
#endif
print("OK: $name and SystemPackage work in one executable")
EOF

include_args+=(-I "$package_build/swift" -I "$root/Sources/CSystem/include")
if [ "$(uname -s)" = Linux ]; then
  include_args+=(-I "$root/Sources/CSystemStatFS")
fi
# Imports autolink their libraries, so both directories must be on the search path.
link_args=(-L "$module_dir" -L "$package_build/lib" "$library")
if [ -f "$package_build/lib/libSystemPackage.a" ]; then
  link_args+=("$package_build/lib/libSystemPackage.a" "$package_build/lib/libCSystem.a")
else
  link_args+=(-lSystemPackage -Xlinker -rpath -Xlinker "$package_build/lib")
fi
"$swiftc" -module-name PrivateSystemClient "$work/main.swift" \
  "${include_args[@]}" "${link_args[@]}" -o "$work/client"
"$work/client"

# 4. Clients of an @_implementationOnly client
cat > "$work/consumer.swift" <<EOF
@_implementationOnly import $name

public func errnoDescription() -> String {
  Errno(rawValue: 2).description
}
EOF
cat > "$work/app.swift" <<'EOF'
import PrivateSystemClient
import CSystem

var buffer = [CChar](repeating: 0, count: 64)
precondition(csystem_strerror_r(2, &buffer, buffer.count) == 0)
precondition(!errnoDescription().isEmpty)
EOF
mkdir "$work/consumer"
"$swiftc" -c -parse-as-library -module-name PrivateSystemClient \
  -enable-experimental-feature CheckImplementationOnly \
  -emit-module -emit-module-path "$work/consumer/PrivateSystemClient.swiftmodule" \
  -I "$module_dir" -I "$c_module_dir" "$work/consumer.swift" -o "$work/consumer.o"
# No search paths for the copy.
"$swiftc" -c -module-name App -I "$work/consumer" -I "$root/Sources/CSystem/include" \
  "$work/app.swift" -o "$work/app.o"
"$nm" -u "$work/app.o" > "$work/app.undefined"
if ! grep -q -E '(^|[[:space:]])_?csystem_strerror_r$' "$work/app.undefined"; then
  echo "error: the client's csystem_strerror_r call doesn't use CSystem's symbol:" >&2
  grep csystem "$work/app.undefined" >&2 || true
  exit 1
fi
"$swiftc" "$work/app.o" "$work/consumer.o" "${link_args[@]}" -o "$work/app"
"$work/app"
echo "OK: clients of an @_implementationOnly client don't see $name"
