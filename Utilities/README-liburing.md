# Vendored io_uring UAPI

`Sources/CSystem/include/io_uring.h`, the only header in the `CSystemIOUring` module, is derived from the io_uring interface in liburing 2.12, commit `e907d6a342e80b70874f93abd440b92b8a40b7bc`:

https://raw.githubusercontent.com/axboe/liburing/e907d6a342e80b70874f93abd440b92b8a40b7bc/src/include/liburing/io_uring.h

The vendored copy keeps upstream's copyright and dual-license SPDX notice. Swift System uses the MIT option, whose text is in `LICENSE-liburing.txt` in the same directory.

To regenerate the derived header, download the original from the URL above (SHA-256 `e8ba98eb8b9d6d554948179fc7eae59ef9b397fcd8a6732181c37ea408175366`) and run:

```sh
python3 Utilities/vendor-liburing.py /path/to/upstream/io_uring.h
```

The script checks the hash and makes only these changes:

- Prefixes identifiers with `swift_` or `SWIFT_` and renames the include guard, so these definitions can't clash with another copy such as `<linux/io_uring.h>` in a different Clang module.
- Replaces the `#include`s with a prefixed `__kernel_timespec` and writes kernel types such as `__u64` as plain C types (`unsigned long long`), so `CSystemIOUring` builds without Linux UAPI headers (as required for the static Linux Swift SDK).
- Adds `#pragma GCC system_header` so builds that pass `-Werror=gnu` (such as the Swift compiler's) accept its zero-length arrays.

`IORing` checks what the running kernel supports, not what the build's Linux headers define. For example, `registerFileSlots(count:)` throws `ENOTSUP` before Linux 5.15. `Sources/CSystem/shims.c` uses `_Static_assert` to check the struct sizes and offsets `IORing` relies on.
