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

import Testing
import WinSDK

#if SYSTEM_PACKAGE
import SystemPackage
#else
import System
#endif

@available(System 199, *)
private struct Pipe {
  let read: Win32.UnsafeFileHandle
  let write: Win32.UnsafeFileHandle

  init() throws(Win32Error) {
    var read: HANDLE? = nil
    var write: HANDLE? = nil
    guard CreatePipe(&read, &write, nil, 0) else {
      throw Win32Error(GetLastError())
    }
    self.read = Win32.UnsafeFileHandle(read)!
    self.write = Win32.UnsafeFileHandle(write)!
  }

  // Writes fail with `.noDataAvailable` once the read end closes. This checks
  // a close without touching the closed value, which another test's handle
  // may have reused.
  func readEndIsClosed() throws(Win32Error) -> Bool {
    var byte: UInt8 = 0
    var written: DWORD = 0
    if WriteFile(write.rawValue, &byte, 1, &written, nil) { return false }
    let error = Win32Error(GetLastError())
    guard error == .noDataAvailable else { throw error }
    return true
  }

  func setReadEndProtectedFromClose(_ protect: Bool) throws(Win32Error) {
    let flag = DWORD(HANDLE_FLAG_PROTECT_FROM_CLOSE)
    guard SetHandleInformation(read.rawValue, flag, protect ? flag : 0) else {
      throw Win32Error(GetLastError())
    }
  }
}

private struct BodyError: Error {}

// Imported Win32 functions return `HANDLE!`.
private func nullHandle() -> HANDLE! { nil }

@Suite("Win32.UnsafeFileHandle")
private struct UnsafeFileHandleTests {

  @available(System 199, *)
  @Test func rejectsInvalidHandleValue() {
    #expect(Win32.UnsafeFileHandle(rawValue: INVALID_HANDLE_VALUE) == nil)
    #expect(Win32.UnsafeFileHandle(INVALID_HANDLE_VALUE) == nil)
  }

  @available(System 199, *)
  @Test func rejectsNull() {
    let optional: HANDLE? = nil
    #expect(Win32.UnsafeFileHandle(rawValue: optional) == nil)
    #expect(Win32.UnsafeFileHandle(optional) == nil)
    let labeled = Win32.UnsafeFileHandle(rawValue: nullHandle())
    #expect(labeled == nil)
    let unlabeled = Win32.UnsafeFileHandle(nullHandle())
    #expect(unlabeled == nil)
  }

  @available(System 199, *)
  @Test func closeAfterCloses() throws {
    let returns = try Pipe()
    defer { _ = try? returns.write.close() }
    #expect(try returns.read.closeAfter { 42 } == 42)
    #expect(try returns.readEndIsClosed())

    let throwsTyped = try Pipe()
    defer { _ = try? throwsTyped.write.close() }
    #expect(throws: Win32Error.accessDenied) {
      try throwsTyped.read.closeAfter { () throws(Win32Error) in
        throw .accessDenied
      }
    }
    #expect(try throwsTyped.readEndIsClosed())

    let throwsUntyped = try Pipe()
    defer { _ = try? throwsUntyped.write.close() }
    #expect(throws: BodyError.self) {
      try throwsUntyped.read.closeAfter { throw BodyError() }
    }
    #expect(try throwsUntyped.readEndIsClosed())
  }

  @available(System 199, *)
  @Test func closeAfterErrorPrecedence() throws {
    let pipe = try Pipe()
    defer { _ = try? pipe.write.close() }

    // Closing a protected handle fails and leaves it open.
    try pipe.setReadEndProtectedFromClose(true)
    #expect(throws: Win32Error.invalidHandle) {
      try pipe.read.closeAfter { 42 }
    }
    #expect(throws: Win32Error.invalidHandle) {
      try pipe.read.closeAfter { () throws in 42 }
    }
    #expect(throws: Win32Error.accessDenied) {
      try pipe.read.closeAfter { () throws(Win32Error) in
        throw .accessDenied
      }
    }
    #expect(throws: BodyError.self) {
      try pipe.read.closeAfter { throw BodyError() }
    }

    try pipe.setReadEndProtectedFromClose(false)
    try pipe.read.close()
  }
}

#if ExperimentalWin32HandleOwners
@Suite("Win32.FileHandle")
private struct FileHandleTests {

  @available(System 199, *)
  @Test func closeCloses() throws {
    let pipe = try Pipe()
    defer { _ = try? pipe.write.close() }
    try Win32.FileHandle(unsafelyAdopting: pipe.read).close()
    #expect(try pipe.readEndIsClosed())
  }

  @available(System 199, *)
  @Test func deinitCloses() throws {
    let pipe = try Pipe()
    defer { _ = try? pipe.write.close() }
    _ = Win32.FileHandle(unsafelyAdopting: pipe.read)
    #expect(try pipe.readEndIsClosed())
  }

  @available(System 199, *)
  @Test func relinquishLeavesHandleOpen() throws {
    let pipe = try Pipe()
    defer { _ = try? pipe.write.close() }
    let handle = Win32.FileHandle(unsafelyAdopting: pipe.read).relinquish()
    #expect(handle == pipe.read)
    try #require(try !pipe.readEndIsClosed())
    try handle.close()
  }

  @available(System 199, *)
  @Test func closeTrapsOnInvalidHandle() async {
    await #expect(processExitsWith: .failure) {
      let pipe = try Pipe()
      try pipe.setReadEndProtectedFromClose(true)
      try? Win32.FileHandle(unsafelyAdopting: pipe.read).close()
    }
    await #expect(processExitsWith: .failure) {
      let pipe = try Pipe()
      try pipe.setReadEndProtectedFromClose(true)
      _ = Win32.FileHandle(unsafelyAdopting: pipe.read)
    }
  }
}
#endif // ExperimentalWin32HandleOwners

#endif // os(Windows)
