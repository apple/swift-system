/*
 This source file is part of the Swift System open source project

 Copyright (c) 2024 Apple Inc. and the Swift System project authors
 Licensed under Apache License v2.0 with Runtime Library Exception

 See https://swift.org/LICENSE.txt for license information
*/

import XCTest

#if SYSTEM_PACKAGE
@testable import SystemPackage
#else
@testable import System
#endif

final class TemporaryPathTest: XCTestCase {
  func testUnique() throws {
    try withTemporaryFilePath(basename: "test") { path in
      let strPath = String(decoding: path)
      XCTAssert(strPath.contains("test"))
      try withTemporaryFilePath(basename: "test") { path2 in
        let strPath2 = String(decoding: path2)
        XCTAssertNotEqual(strPath, strPath2)
      }
    }
  }

  func testCleanup() throws {
    var thePath: FilePath? = nil

    try withTemporaryFilePath(basename: "test") { path in
      thePath = path.appending("foo.txt")
      let fd = try FileDescriptor.open(thePath!, .readWrite,
                                       options: [.create, .truncate],
                                       permissions: .ownerReadWrite)
      _ = try fd.closeAfter {
        try fd.writeAll("Hello World".utf8)
      }
    }

    XCTAssertThrowsError(try FileDescriptor.open(thePath!, .readOnly)) {
      error in

      XCTAssertEqual(error as! Errno, Errno.noSuchFileOrDirectory)
    }
  }

  func testCleanupNestedDirectories() throws {
    var rootDir: FilePath? = nil
    var nestedFile: FilePath? = nil

    try withTemporaryFilePath(basename: "test-nested") { path in
      rootDir = path
      let subDir = path.appending("sub")
      let deepDir = subDir.appending("deep")
      subDir.withPlatformString {
        XCTAssertEqual(system_mkdir($0, 0o700), 0)
      }
      deepDir.withPlatformString {
        XCTAssertEqual(system_mkdir($0, 0o700), 0)
      }

      for filePath in [
        path.appending("file.txt"),
        subDir.appending("file.txt"),
        deepDir.appending("nested.txt"),
      ] {
        let fd = try FileDescriptor.open(
          filePath, .readWrite,
          options: [.create, .truncate],
          permissions: .ownerReadWrite
        )
        _ = try fd.closeAfter {
          try fd.writeAll("Hello".utf8)
        }
      }
      nestedFile = deepDir.appending("nested.txt")
    }

    XCTAssertThrowsError(try FileDescriptor.open(nestedFile!, .readOnly)) { error in
      XCTAssertEqual(error as! Errno, Errno.noSuchFileOrDirectory)
    }
    #if !os(Windows)
    XCTAssertThrowsError(try FileDescriptor.open(rootDir!, .readOnly, options: .directory)) { error in
      XCTAssertEqual(error as! Errno, Errno.noSuchFileOrDirectory)
    }
    #endif
  }
}
