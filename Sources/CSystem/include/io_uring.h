#pragma once

// Types only: the syscall wrappers need libc headers, so they're in shims.c.

// Preserve the existing support policy independently of the vendored types.
// Builds with headers older than Linux 5.15, or without linux/io_uring.h,
// still throw ENOTSUP when an IORing is initialized.
#if __has_include(<linux/io_uring.h>)
#include <linux/io_uring.h>
#endif
#if __has_include(<linux/io_uring.h>) && defined(IORING_TIMEOUT_BOOTTIME)
#define __SWIFT_IORING_SUPPORTED 1
#else
#define __SWIFT_IORING_SUPPORTED 0
#endif

// Use a consistent UAPI layout even when the system headers are older or absent.
// The vendored identifiers are prefixed so both headers can coexist.
#include "liburing/io_uring.h"
typedef struct swift_io_uring_sqe swift_io_uring_sqe;
