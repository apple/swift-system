# Building System as a private module

A toolchain library, such as Foundation, can use System via a private copy built from the same sources. The copy has its own Swift module name, C module names, and C symbol names, so it doesn't conflict with an app's own `SystemPackage` usage. Only the modules in the allowlist can import the private copy's Swift module.

| | Package | Private copy named `<name>` |
|---|---|---|
| Swift module | `SystemPackage` | `<name>` |
| C modules | `CSystem`, `CSystemIOUring`, `CSystemStatFS` | `<name>CSystem`, `<name>CSystemIOUring`, `<name>CSystemStatFS` |
| C symbols | `csystem_strerror_r`, … | `<name>_csystem_strerror_r`, … |

Don't name a copy `System` or `SystemPackage`.

## Building with CMake

```sh
cmake -G Ninja -B build -S . \
  -DSWIFT_SYSTEM_PRIVATE_MODULE_NAME=<name> \
  -DSWIFT_SYSTEM_PRIVATE_MODULE_CLIENTS="ClientA;ClientB"
cmake --build build
cmake --install build --prefix <toolchain>/usr
```

The library is static. A client in the same CMake build, such as one using `FetchContent`, links the `<name>` target. `cmake --install` installs the following into `lib/swift`, or `lib/swift_static` when `BUILD_SHARED_LIBS` is off:

- `<os>/<name>.swiftmodule`, where `<os>` is `SWIFT_SYSTEM_NAME` if it's set, such as `linux-static`.
- `<os>/lib<name>`, which includes the C shims, only when `BUILD_SHARED_LIBS` is off.
- `<name>CSystem` and, on Linux, `<name>CSystemStatFS`: the renamed C modules. The module map in `<name>CSystem` also defines `<name>CSystemIOUring`.

## Building with another build system

To build a copy named `<name>` without this package's CMake:

1. Copy `Sources/CSystem/include` into a directory named `<name>CSystem` and, on Linux, `Sources/CSystemStatFS` into `<name>CSystemStatFS`. In each copied `module.modulemap`, prefix every module name with `<name>`.
2. Add `CSystemSymbolPrefix.h` to `<name>CSystem`:
   ```c
   #define CSYSTEM_SYMBOL_PREFIX <name>_
   ```
3. Compile `Sources/CSystem/shims.c` with `<name>CSystem` on the include path, `-fPIC`, and `-fvisibility=hidden`.
4. Compile the Swift sources in `Sources/System/CMakeLists.txt` with the following:
   ```
   -swift-version 6
   -I <name>CSystem
   -I <name>CSystemStatFS  # Linux only
   <other Swift flags from Sources/System/CMakeLists.txt>
   -static
   -module-name <name>
   -module-link-name <name>
   -module-alias CSystem=<name>CSystem
   -module-alias CSystemIOUring=<name>CSystemIOUring
   -module-alias CSystemStatFS=<name>CSystemStatFS
   -Xfrontend -allowable-client -Xfrontend <client>  # Repeat for each client
   ```
   Archive the objects with `shims.c`'s into a static library, `lib<name>`. `Tests/PrivateModule/build-without-cmake.sh` builds a copy this way for reference.
5. Install the C module directories where clients' compilers look for C modules, such as `lib/swift`.

## Importing the private System copy

`-allowable-client` keeps other modules from importing the copy, but not from loading it. A client built with library evolution can use `internal import` since its clients don't load the copy.

However, a client built without library evolution must use `@_implementationOnly import <name>` and build with `-enable-experimental-feature CheckImplementationOnly` to prevent that load. This means you can't store System types in any struct or enum or `open` class. Use another class, or store the raw value of a type like `FileDescriptor`.

A client built as a static library must also pass `-Xfrontend -public-autolink-library -Xfrontend <name>` (`lib<name>` on Windows) so that its clients link the copy.

## Adding C functions

Declare every function that `shims.c` defines with `CSYSTEM_SYMBOL`:

```c
extern int csystem_example(int value) CSYSTEM_SYMBOL(csystem_example);
```

CI builds a copy both ways and runs `Tests/PrivateModule/check.sh` on each, which fails if a copy defines a symbol without its module name.
