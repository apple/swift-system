/*
 This source file is part of the Swift System open source project

 Copyright (c) 2020 - 2026 Apple Inc. and the Swift System project authors
 Licensed under Apache License v2.0 with Runtime Library Exception

 See https://swift.org/LICENSE.txt for license information
*/

#ifdef __linux__

#include "CSystemShared.h"

// Glibc doesn't export eventfd, which the tests use.
#include <sys/eventfd.h>

// Test-only getters for constants that require _GNU_SOURCE.
unsigned long long _system_get_ST_RDONLY(void)
    CSYSTEM_SYMBOL(_system_get_ST_RDONLY);
unsigned long long _system_get_ST_NOSUID(void)
    CSYSTEM_SYMBOL(_system_get_ST_NOSUID);
unsigned long long _system_get_ST_NODEV(void)
    CSYSTEM_SYMBOL(_system_get_ST_NODEV);
unsigned long long _system_get_ST_NOEXEC(void)
    CSYSTEM_SYMBOL(_system_get_ST_NOEXEC);
unsigned long long _system_get_ST_SYNCHRONOUS(void)
    CSYSTEM_SYMBOL(_system_get_ST_SYNCHRONOUS);
unsigned long long _system_get_ST_MANDLOCK(void)
    CSYSTEM_SYMBOL(_system_get_ST_MANDLOCK);
unsigned long long _system_get_ST_NOATIME(void)
    CSYSTEM_SYMBOL(_system_get_ST_NOATIME);
unsigned long long _system_get_ST_NODIRATIME(void)
    CSYSTEM_SYMBOL(_system_get_ST_NODIRATIME);
unsigned long long _system_get_ST_RELATIME(void)
    CSYSTEM_SYMBOL(_system_get_ST_RELATIME);
unsigned long long _system_get_ST_NOSYMFOLLOW(void)
    CSYSTEM_SYMBOL(_system_get_ST_NOSYMFOLLOW);

#if !defined(__ANDROID__)
#include <stddef.h>
#include "io_uring.h"

// Defined in shims.c, which can include the libc headers they need.
extern int csystem_io_uring_setup(unsigned int entries,
                                  struct swift_io_uring_params *p)
    CSYSTEM_SYMBOL(csystem_io_uring_setup);
extern int csystem_io_uring_enter(int fd, unsigned int to_submit,
                                  unsigned int min_complete,
                                  unsigned int flags, void *sig)
    CSYSTEM_SYMBOL(csystem_io_uring_enter);
extern int csystem_io_uring_enter2(int fd, unsigned int to_submit,
                                   unsigned int min_complete,
                                   unsigned int flags, void *args, size_t sz)
    CSYSTEM_SYMBOL(csystem_io_uring_enter2);
extern int csystem_io_uring_register(int fd, unsigned int opcode, void *arg,
                                     unsigned int nr_args)
    CSYSTEM_SYMBOL(csystem_io_uring_register);
#endif // !defined(__ANDROID__)

#endif // __linux__
