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

#if os(Windows)

import WinSDK

@available(System 199, *)
extension Win32 {
  /// An open file, device, or pipe.
  ///
  /// - Warning: If you own the handle, call ``close()`` or ``closeAfter(_:)``
  ///   exactly once to avoid leaking it, and don't use any copy afterward.
  ///   Prefer ``Win32/FileHandle`` when its ownership model fits your use
  ///   case.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen
  @unsafe
  @available(System 199, *)
  public struct UnsafeFileHandle: RawRepresentable, Hashable, @unchecked Sendable {
    /// The raw C handle.
    @_alwaysEmitIntoClient
    public let rawValue: HANDLE

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    @_alwaysEmitIntoClient
    public init?(rawValue: HANDLE) {
      guard rawValue != INVALID_HANDLE_VALUE else { return nil }
      self.rawValue = rawValue
    }

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `NULL` or `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    @_alwaysEmitIntoClient
    public init?(rawValue: HANDLE?) {
      guard let rawValue else { return nil }
      self.init(rawValue: rawValue)
    }

    /// Wraps a raw C handle without taking ownership of it.
    ///
    /// Returns `nil` if `rawValue` is `NULL` or `INVALID_HANDLE_VALUE`.
    ///
    /// - Warning: `rawValue` must be a synchronous handle. Do not pass a
    ///   handle opened with `FILE_FLAG_OVERLAPPED` or a socket, which is
    ///   overlapped by default.
    @_alwaysEmitIntoClient
    public init?(_ rawValue: HANDLE?) {
      self.init(rawValue: rawValue)
    }
  }
}

@available(System 199, *)
extension Win32.UnsafeFileHandle {
  /// Closes this handle.
  ///
  /// The corresponding C function is `CloseHandle`.
  @_alwaysEmitIntoClient
  public func close() throws(Win32Error) {
    guard CloseHandle(rawValue) else { throw Win32Error(GetLastError()) }
  }

  /// Runs a closure and then closes this handle, even if an error occurs.
  ///
  /// If `body` succeeds but closing fails, the close error is thrown,
  /// discarding the result. If both fail, `body`'s error wins.
  ///
  /// The corresponding C function is `CloseHandle`.
  @_alwaysEmitIntoClient
  public func closeAfter<R: ~Copyable>(
    _ body: () throws(Win32Error) -> R
  ) throws(Win32Error) -> R {
    let result: R
    do {
      result = try body()
    } catch {
      _ = try? close()
      throw error
    }
    try close()
    return result
  }

  @_alwaysEmitIntoClient
  @_disfavoredOverload
  public func closeAfter<R: ~Copyable>(
    _ body: () throws -> R
  ) throws -> R {
    let result: R
    do {
      result = try body()
    } catch {
      _ = try? close()
      throw error
    }
    try close()
    return result
  }
}

#endif
