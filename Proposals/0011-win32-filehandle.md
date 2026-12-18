# Noncopyable `Win32.FileHandle` and Copyable `Win32.UnsafeFileHandle`

* Proposal: [SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md)
* Author: [Jonathan Flat](https://github.com/jrflat)
* Review Manager: TBD
* Status: **Draft**
* Implementation: TBD
* Review: TBD
* Depends on: [SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md)

#### Revision history

* **v1** Initial version.
* **v2** Add `Win32.UnsafeFileHandle`, put `Win32.FileHandle` behind an experimental trait, and always trap on `.invalidHandle`.

## Introduction

This proposal adds `Win32.FileHandle`, a noncopyable wrapper that owns a synchronous (non-overlapped) Windows `HANDLE`, and `Win32.UnsafeFileHandle`, a copyable wrapper that doesn't take ownership. `Win32.FileHandle` is behind an experimental package trait until the open questions about its `deinit` and `~Deinitable` are settled. `Win32.UnsafeFileHandle` is not experimental and does not require the trait. This proposal builds on the `Win32` namespace and `Win32Error` introduced in [SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md). Opening a handle is proposed in [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md), and bridging with `FileDescriptor` in [SYS-0013](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0013-win32-filedescriptor-bridging.md).

## Motivation

### Canonical Windows handle operations

A `HANDLE` is Windows' canonical representation of an open file, and the Win32 APIs in this series need a type for it. `FileDescriptor` is a POSIX abstraction, and on Windows it's a C runtime file descriptor layered over the handle. That works for a POSIX shim, but it has drawbacks. The CRT descriptor carries state of its own, including a translation mode. In text mode, the runtime rewrites bytes in transit, expanding `\n` to `\r\n` on write and collapsing it on read. Anything built on a descriptor inherits a translation setting that is invisible in System's APIs.

The descriptor also leaks Windows semantics into portable-looking APIs: `FileDescriptor.read(fromAbsoluteOffset:into:)` moves the file pointer on Windows, unlike POSIX `pread` (see [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md)).

### Noncopyable lifetime safety

With a copyable type like `FileDescriptor`, a stale copy (closed elsewhere) can lead to I/O on the wrong file. We should pursue an owning, noncopyable type for Windows handles, which turns double-close and use-after-close into compile errors.

However, some handle usage can't be represented by a noncopyable owner, such as a handle someone else owns, so we should also provide a copyable type for these use cases. This prevents code from needing to call Win32 with the raw `HANDLE`.

## Proposed solution

Add `Win32.FileHandle`, a noncopyable type that owns its handle and closes it with a `consuming func close()`.

```swift
#if os(Windows)
// `open` is proposed separately, in SYS-0012.
let file = try Win32.FileHandle.open(path, access: .genericRead)
try parse(file)   // Borrows `file`. If this throws, `deinit` closes it.
try file.close()  // Consumes `file` and reports any error.
try file.close()  // error: 'file' consumed more than once
#endif
```

Add `Win32.UnsafeFileHandle`, a copyable wrapper that leaves closing the handle to the caller. It has the same operations as `Win32.FileHandle`.

```swift
#if os(Windows)
let file = try Win32.UnsafeFileHandle.open(path, access: .genericRead)
try file.closeAfter {
  try parse(file)  // If this throws, `closeAfter` still closes `file`.
}
try file.close()   // Compiles, but throws `.invalidHandle` or closes
                   // another handle that reused the value.
#endif
```

## Detailed design

Wrapper constants and functions introduced here are `@_alwaysEmitIntoClient`. All APIs carry the availability of the System release that introduces them.

### `Win32.FileHandle`

```swift
extension Win32 {
  /// An open file, device, or pipe.
  ///
  /// This type owns its handle. Call ``close()`` to close it and report any
  /// error. Otherwise, `deinit` closes the handle at the end of its scope and
  /// discards the error. Both may trap if unsafe code closed the handle or
  /// marked it `HANDLE_FLAG_PROTECT_FROM_CLOSE`.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen @safe
  public struct FileHandle: ~Copyable, Sendable {
    /// Adopts a handle, taking ownership of it.
    ///
    /// - Warning: `handle` must be a synchronous handle that's closed by
    ///   `CloseHandle`. Do not pass:
    ///   - A handle opened with `FILE_FLAG_OVERLAPPED`.
    ///   - A socket, which is overlapped by default and must be closed with `closesocket`.
    ///   - A handle you don't own, since `deinit` closes it.
    ///   - A handle with `HANDLE_FLAG_PROTECT_FROM_CLOSE` set, since closing it fails.
    @unsafe
    public init(unsafelyAdopting handle: UnsafeFileHandle)

    /// The underlying handle. Valid only while this value is alive.
    @unsafe
    public var unsafeHandle: UnsafeFileHandle { get }

    /// Gives up ownership and returns the handle.
    ///
    /// The caller becomes responsible for closing it.
    @unsafe
    public consuming func relinquish() -> UnsafeFileHandle

    /// Closes this handle.
    ///
    /// The corresponding C function is `CloseHandle`.
    public consuming func close() throws(Win32Error)
  }
}
```

#### Experimental trait

`Win32.FileHandle` is behind an experimental package trait, tentatively named `ExperimentalWin32HandleOwners`, while we consider the future of owned handles and descriptors in System. This includes resolving the [close vs. trap in `deinit` debate](https://forums.swift.org/t/90120) and seeing if `~Deinitable` types will be supported, which would make a forgotten `close()` a compile error. Experimentation and client usage will help us make the right choice. For now, closing in `deinit` is chosen for the reasons listed in the **A `deinit` that traps instead of closing** alternative.

#### Lifetime and error handling

Every handle gets one `CloseHandle` call, from an explicit `close()` or from `deinit`. Closing in `deinit` prevents a throw between an open and close from leaking the handle.

`CloseHandle`'s documentation doesn't list failure conditions, but `NtClose` documents error statuses for 1) an invalid handle and 2) a handle that's protected from closing. Testing shows `CloseHandle` reports `.invalidHandle` for both cases. `Win32.FileHandle`'s ownership prevents this failure unless unsafe code closed the handle or set its protect-from-close flag. Therefore, `close()` and `deinit` trap if `CloseHandle` fails with `.invalidHandle`. (Note this can't catch cases where Windows has already reused the `HANDLE` value.)

`CloseHandle` doesn't wait for the cache manager to write cached data to the device, so `close()` can't report such a failure. A client must call `flush()` ([SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md)) before closing if a write-back failure needs to be surfaced.

`unsafeHandle` and `relinquish()` are `@unsafe` escape hatches from the ownership model. `unsafeHandle.rawValue` may be used with Win32 functions that borrow a handle and have no System wrapper yet.

### `Win32.UnsafeFileHandle`

```swift
extension Win32 {
  /// An open file, device, or pipe.
  ///
  /// - Warning: If you own the handle, call ``close()`` or ``closeAfter(_:)``
  ///   exactly once to avoid leaking it, and don't use any copy afterward.
  ///   Prefer ``Win32/FileHandle`` when its ownership model fits your use
  ///   case.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen @unsafe
  public struct UnsafeFileHandle: RawRepresentable, Hashable, @unchecked Sendable {
    /// The raw C handle.
    public let rawValue: HANDLE

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    public init?(rawValue: HANDLE)

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `NULL` or `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    public init?(rawValue: HANDLE?)

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `NULL` or `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    public init?(_ rawValue: HANDLE?)

    /// Closes this handle.
    ///
    /// The corresponding C function is `CloseHandle`.
    public func close() throws(Win32Error)

    /// Runs a closure and then closes this handle, even if an error occurs.
    ///
    /// If `body` succeeds but closing fails, the close error is thrown,
    /// discarding the result. If both fail, `body`'s error wins.
    ///
    /// The corresponding C function is `CloseHandle`.
    public func closeAfter<R: ~Copyable>(
      _ body: () throws(Win32Error) -> R
    ) throws(Win32Error) -> R

    @_disfavoredOverload
    public func closeAfter<R: ~Copyable>(
      _ body: () throws -> R
    ) throws -> R
  }
}
```

The handle operations in later proposals are declared on both types.

`Win32.UnsafeFileHandle` is memory-unsafe because if you mishandle its lifetime, you could be using a copy (or a safe `Win32.FileHandle`) that now points to an overlapped handle. That then makes all of the read and write operations in [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md) memory-unsafe since they can return while the kernel is still accessing the buffer. The type is therefore `@unsafe`, just like calling Win32 with a `HANDLE` directly. Its `close()` does not trap on `.invalidHandle` since a copyable type can't rule out a double close.

#### Two invalid sentinels

`CreateFileW` reports failure as `INVALID_HANDLE_VALUE` (`(HANDLE)-1`), while most other handle-producing functions report failure as `NULL`. The initializers reject both. The `HANDLE?` overloads support Win32 functions that return `NULL` but import as returning `HANDLE!`, which would otherwise trap when unwrapped.

> Note: The C runtime has a third sentinel, `_NO_CONSOLE_FILENO` (`(intptr_t)-2`). This is a CRT convention rather than a Win32 one, so it's filtered by `FileDescriptor.with(Unsafe)Win32HandleIfAvailable(_:)` in [SYS-0013](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0013-win32-filedescriptor-bridging.md) instead.

### Synchronous handles only

The synchronous I/O in [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md) is not memory-safe on an overlapped handle: a transfer can report itself complete, or fail with `ERROR_IO_PENDING`, while the kernel is still writing into the span's memory.

Therefore, the file handle types must never be overlapped. [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md) rejects `FILE_FLAG_OVERLAPPED` on open, and [SYS-0013](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0013-win32-filedescriptor-bridging.md)'s `FileDescriptor` bridging does not lend a handle if it's overlapped. A future asynchronous handle API should apply the flag implicitly like `Win32.DirectoryHandle` ([SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md)) does with `FILE_FLAG_BACKUP_SEMANTICS`.

`init(unsafelyAdopting:)` and `Win32.UnsafeFileHandle`'s initializers do not check for the overlapped flag. They're `@unsafe` because the caller vouches that the handle is valid and synchronous (and owned in the case of adoption). The safe `FileDescriptor.with(Unsafe)Win32HandleIfAvailable(_:)` makes the check. Code that uses overlapped handles should keep them as `HANDLE` until an asynchronous type exists.

### Conformances

The handle types conform to `Sendable`. Windows permits concurrent use of one handle from multiple threads (though it serializes I/O on a synchronous handle). `Win32.UnsafeFileHandle` is also `Hashable`. `Hashable` may be revisited for `Win32.FileHandle` when noncopyable hashed collections are more widely available.

## Source compatibility

This proposal is additive and source-compatible with existing code.

## ABI compatibility

This proposal is additive and ABI-compatible with existing code.

## Implications on adoption

`Win32.FileHandle` and `Win32.UnsafeFileHandle` sit behind `#if os(Windows)`, so cross-platform callers must guard their uses. `Win32.FileHandle` also requires the experimental trait, and so does every API in this series that uses it. Those APIs may change or be removed in any release until the trait is removed.

## Future directions

[SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md) lists the rest of this series and the stages that could follow it.

* **Asynchronous I/O.** An overlapped handle could get its own type as **Synchronous handles only** describes, with async versions of the I/O in [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md).
* **A borrowed handle type.** A copyable, nonescapable handle view would let an API accept any handle kind, and could safely represent handles no Swift value owns. Owners could lend one through a closure, like `withBorrowedHandle(_:)`. A `borrowedHandle` property is blocked as of Swift 6.4, since an owned `let handle` that has been viewed can't be consumed with `handle.close()` afterward, even after the view's last use.
* **Opt-in close checking.** If Swift adds must-consume types, a wrapper could make a forgotten `close()` a compile error. Until then, an application that wants every close to be explicit can wrap `Win32.FileHandle` in a type whose `deinit` traps.

## Alternatives considered

### Build on `FileDescriptor` instead

Add the Win32 operations in this series to `FileDescriptor` on Windows, recovering the handle internally, so System keeps one file type.

Rejected because:

* It would keep the descriptor's copyable model.
* Every operation would bypass the descriptor's translation mode, disagreeing with `FileDescriptor.read(into:)` on a text-mode descriptor.
* It can't fix the `pread` deviation, where matching POSIX semantics would take three calls (seek, read, restore) and not be atomic against other users of the handle.

### Only a copyable type

Leave out `Win32.FileHandle` and make `Win32.UnsafeFileHandle` the only handle type, as `FileDescriptor` is today. This matches System's current style and avoids declaring every operation twice.

Rejected because double close, use after close, and leaks all stay expressible. The primary type should offer lifetime safety. `Win32.FileHandle` is behind the experimental trait only until its `deinit` design is settled, not because the copyable type is enough.

### A `class` with a closing `deinit`

Make `Win32.FileHandle` a `class` whose `deinit` closes the handle, preventing leaks without a noncopyable type.

Rejected because:

* It adds ARC and an allocation to a type that is morally a machine word. A `~Copyable` struct prevents leaks with neither cost.
* Every copy of the reference gains the ability to close.

### A `deinit` that traps instead of closing

As prior art, NIO's `SystemFileHandle` calls `fatalError` if it's dropped while open, and [SE-0528](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0528-noncopyable-continuation.md)'s `Continuation` traps if it's deinitialized without being resumed. A trap forces the programmer to choose where the handle closes.

Rejected because:

* Unlike the cases above, `Win32.FileHandle.deinit` can close the handle correctly since `CloseHandle` is synchronous, and a trap in `deinit` wouldn't prevent bugs in safe code. NIO's `deinit` can't await its `async` `close()`, and `Continuation.deinit` has no result to resume with, so their traps turn a silent leak or hang into a crash.
* A trapping `deinit` would make the client close the handle on every error path in the scope. Since `defer` can't consume a noncopyable value, the owner would need a `do`/`catch` that closes the handle and rethrows, or an `Optional` that `defer` can `take()`. Otherwise, a throw between the open and close would abort the process before any caller could catch it. An application could choose that `fatalError` policy using a wrapper type, but a low-level library like System should not impose it.
* An owner that needs a precise close point can still call `close()`.
* `deinit` discards errors, but they're errors a caller can't reasonably recover from. Every known `CloseHandle` failure is an ownership violation that already traps (see **Lifetime and error handling**).
* Some owners wouldn't be able to close a trapping handle without wrapping it. A class or an `InlineArray` would need an `Optional`, since neither can consume a stored handle. A handle shared with a task group's children would need a box such as `Mutex`, since a value they capture can't be consumed afterward.

### Scoped `withOpen` and `closeAfter` entry points

`withOpen(path, access:...) { file in }` and a `consuming func closeAfter(_:)` on `Win32.FileHandle` would make the close impossible to forget, as `FileDescriptor.closeAfter(_:)` does today.

Rejected because:

* Noncopyable ownership already guarantees that, so the scoped forms only add more API surface (a `withOpen` per opening function in [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md), each restating its parameters and doc comment).
* Typed throws would then double that surface with the overload pattern. Separate statements already give each call its own error type.

`Win32.UnsafeFileHandle` still gets `closeAfter(_:)`, like `FileDescriptor.closeAfter(_:)`, since a copyable type has no ownership to guarantee the close.

## Appendix

### Swift API to C mappings

| Swift | C |
| --- | --- |
| `Win32.FileHandle` | `HANDLE` |
| `Win32.FileHandle.close()` | `CloseHandle` |
| `Win32.FileHandle.deinit` | `CloseHandle`, error discarded |
| `Win32.FileHandle.relinquish()` | none; gives up ownership of the `HANDLE` |
| `Win32.UnsafeFileHandle` | `HANDLE` |
| `Win32.UnsafeFileHandle.close()` | `CloseHandle` |
| `Win32.UnsafeFileHandle.closeAfter(_:)` | `CloseHandle` after `body` returns or throws |

Testing was performed on an ARM64 Windows 11 VM (build 22631).
