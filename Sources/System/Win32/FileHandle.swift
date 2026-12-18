//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift System open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift System project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//

#if os(Windows) && ExperimentalWin32HandleOwners

@available(System 199, *)
extension Win32 {
  /// An open file, device, or pipe.
  ///
  /// This type owns its handle. Call ``close()`` to close it and report any
  /// error. Otherwise, `deinit` closes the handle at the end of its scope and
  /// discards the error. Both may trap if unsafe code closed the handle or
  /// marked it `HANDLE_FLAG_PROTECT_FROM_CLOSE`.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen
  @safe
  @available(System 199, *)
  public struct FileHandle: ~Copyable, Sendable {
    @usableFromInline
    internal let _handle: UnsafeFileHandle

    /// Adopts a handle, taking ownership of it.
    ///
    /// - Warning: `handle` must be a synchronous handle that's closed by
    ///   `CloseHandle`. Do not pass:
    ///   - A handle opened with `FILE_FLAG_OVERLAPPED`.
    ///   - A socket, which is overlapped by default and must be closed with
    ///     `closesocket`.
    ///   - A handle you don't own, since `deinit` closes it.
    ///   - A handle with `HANDLE_FLAG_PROTECT_FROM_CLOSE` set, since closing
    ///     it fails.
    @_alwaysEmitIntoClient
    @unsafe
    public init(unsafelyAdopting handle: UnsafeFileHandle) {
      _handle = handle
    }

    /// The underlying handle. Valid only while this value is alive.
    @_alwaysEmitIntoClient
    @unsafe
    public var unsafeHandle: UnsafeFileHandle { _handle }

    /// Gives up ownership and returns the handle.
    ///
    /// The caller becomes responsible for closing it.
    @_alwaysEmitIntoClient
    @unsafe
    public consuming func relinquish() -> UnsafeFileHandle {
      let handle = _handle
      discard self
      return handle
    }

    /// Closes this handle.
    ///
    /// The corresponding C function is `CloseHandle`.
    @_alwaysEmitIntoClient
    public consuming func close() throws(Win32Error) {
      let handle = _handle
      discard self
      try handle._closeOwned()
    }

    @_alwaysEmitIntoClient
    deinit {
      _ = try? _handle._closeOwned()
    }
  }
}

@available(System 199, *)
extension Win32.UnsafeFileHandle {
  @usableFromInline
  @_alwaysEmitIntoClient
  internal func _closeOwned() throws(Win32Error) {
    do {
      try close()
    } catch {
      precondition(
        error != .invalidHandle,
        "Unsafe code closed an owned handle or protected it from closing")
      throw error
    }
  }
}

#endif
