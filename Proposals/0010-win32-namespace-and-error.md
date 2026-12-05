# A `Win32` Namespace and `Win32Error` for Swift System

* Proposal: [SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md)
* Author: [Jonathan Flat](https://github.com/jrflat)
* Review Manager: TBD
* Status: **Draft**
* Implementation: TBD
* Review: TBD

#### Revision history

* **v1** Initial version.
* **v2** Rename `Win32.Error` to a top-level `Win32Error`. Clarify the synthesized code's bits and how wrappers can throw `.success`. Add `NTStatus` to **Future directions**.
* **v3** Rename constants that share a name with an `Errno` member and declare `~=` on an internal protocol.

## Introduction

System's current file system APIs are POSIX-shaped, and on Windows they are built mostly on the Universal C Runtime's POSIX compatibility layer. That layer is a portability shim, not a model of the operating system. This proposal adds `Win32`, a namespace for Windows-native file system APIs, and `Win32Error`, the error type those APIs report.

It's the foundation for a series of proposals that nest their types in the namespace and throw the error. Each is mostly reviewable on its own, but may depend on others in the series for the final shape:

| API | Proposal |
| --- | --- |
| `Win32` namespace, `Win32Error` | This proposal |
| `Win32.FileHandle`, `Win32.UnsafeFileHandle`, ownership and closing | [SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md) |
| Opening files and directories, duplication, and reopening | [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md) |
| `FileDescriptor` bridging for `Win32` file handles | [SYS-0013](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0013-win32-filedescriptor-bridging.md) |
| Reading, writing, seeking, flushing, and resizing | [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md) |
| `Win32.FileType` | [SYS-0015](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0015-win32-file-type.md) |
| Byte-range locking | [SYS-0016](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0016-win32-byte-range-locking.md) |
| Volume information for a handle | [SYS-0017](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0017-win32-volume-information.md) |
| Final path name for a handle | [SYS-0018](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0018-win32-final-path-name.md) |

See **Future directions** for additional APIs that could follow.

## Motivation

### Windows API layers

Windows exposes file system functionality at several layers, and it matters which one System wraps:

| Layer | Examples | Expose this from System? |
| --- | --- | --- |
| Kernel-mode file system interfaces | IRPs, `FltMgr` minifilters, `FsRtl*` | No. Driver-only. |
| NT Native API (`ntdll.dll`) | `NtCreateFile`, `NtQueryInformationFile` | No. Only partly documented, and not stability-committed. |
| **Win32 base API** | `CreateFileW`, `GetFileInformationByHandleEx` | **Yes** |
| C runtime (UCRT) | `_open_osfhandle`, `_get_osfhandle`, `_read`, `_close` | Yes. This is how `FileDescriptor` works today. |
| Shell, COM, WinRT, .NET | `IFileOperation`, `Windows.Storage` | No. Different app models. |

Win32 is the documented, stable, ABI-committed system interface for desktop Windows, and System already uses it internally. What System lacks is a place to name the Win32 layer in its public APIs.

### System has no home for Windows-native APIs

The library already treats POSIX and Windows file metadata as disjoint surfaces. [SYS-0006](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0006-system-stat.md) implements `Stat` and related types for Unix-like platforms only, where we argue in its **Alternatives considered**:

> Rather than forcing Windows file metadata semantics into a cross-platform `Stat` type, we should instead create Windows-specific types that give developers full access to platform-native file metadata.

Those Windows-specific types need somewhere to live, and it shouldn't be the top level, where the natural names would conflict. System already declares `FileType` and `FileFlags` for other platforms, and a top-level `FileHandle` would collide with Foundation's. System has a shipped precedent for the alternative. `Mach` is a caseless `enum` that serves purely as a namespace for a family of platform-specific types. A `Win32` namespace follows that precedent.

### `Errno` can't express Windows failures

Every Windows failure in System is currently reported as an `Errno`, mapped either by the Microsoft C runtime's `_dosmaperr` table or by System's internal `_mapWindowsErrorToErrno`, which approximates that table with a few additions. The mapping's purpose is to make the POSIX shim behave: when `FileDescriptor.read` fails, something has to go in `errno`, and `_dosmaperr` is what the CRT would have put there. `Errno` is fit for that purpose, but unfit for reporting errors from a Win32-native API.

Many Windows failures have no POSIX analog, such as a sharing violation, a mapped-file conflict, or pending overlapped I/O. `Errno` has no value for them, so the mapping loses that information. It folds the several thousand codes in `winerror.h` onto just 16 `Errno` values, and every code the table doesn't recognize becomes `EINVAL`. This merges Windows failures that need different responses. For example, everything from code 19 through 36 becomes `EACCES`:

| Code | Meaning | Maps to |
| --- | --- | --- |
| `ERROR_NOT_READY` (21) | The device is not ready | `EACCES` |
| `ERROR_CRC` (23) | Cyclic redundancy check failed | `EACCES` |
| `ERROR_WRITE_FAULT` (29) | Write fault on the device | `EACCES` |
| `ERROR_SHARING_VIOLATION` (32) | Another process holds an incompatible open | `EACCES` |
| `ERROR_LOCK_VIOLATION` (33) | A byte-range lock blocked the access | `EACCES` |

A media failure, a device that's not ready, and a sharing violation are three different problems with three different responses, and all of them are indistinguishable from a genuine `ERROR_ACCESS_DENIED`.

The `Errno` mapping also turns a control-flow signal like `ERROR_MORE_DATA` (234) into an ordinary failure (`EINVAL`), so a caller can't write the grow-and-retry loop that Windows' variable-length query APIs require. Similarly, `ERROR_NO_MORE_FILES` (18) ends an enumeration, but it maps to `ENOENT`.

None of this is a defect in the mapping itself. The shim's job is to match what the C runtime does, and it does. The problem is that the destination type can't carry the code Windows reported.

## Proposed solution

Add `Win32`, a namespace available on Windows and scoped to the Win32 layer, and `Win32Error`, the error type for everything in it. `Win32Error` is top-level, like `Errno`. Also provide a public `Errno(approximating: Win32Error)` conversion for callers who want a POSIX approximation (such as a cross-platform library that throws `Errno` on every platform), and document that it's lossy.

```swift
#if os(Windows)
do {
  // `Win32.FileHandle` and `open` are proposed separately, in SYS-0011 and SYS-0012.
  let handle = try Win32.FileHandle.open(path, access: .genericWrite)
  try handle.close()
} catch Win32Error.sharingViolation {
  // Retryable: another process has the file open with an incompatible share mode.
} catch let error {
  print("Open failed: \(error)")                   // Localized system message
  print("Open failed: \(error.debugDescription)")  // ERROR_ACCESS_DENIED (5, 0x5)
  throw Errno(approximating: error)                // An explicitly lossy conversion
}
#endif
```

## Detailed design

Wrapper constants and functions introduced here are `@_alwaysEmitIntoClient`. All APIs carry the availability of the System release that introduces them.

### The `Win32` namespace

```swift
#if os(Windows)
/// A namespace for Win32 APIs on Windows.
///
/// The types and functions nested here wrap the Win32 base API, the
/// documented, ABI-stable system interface for desktop Windows.
@frozen
public enum Win32 {}
#elseif SYSTEM_PACKAGE
@available(*, unavailable, message: "Win32 APIs are only available on Windows.")
public enum Win32 {}  // Each nested type gets an empty stub.

@available(*, unavailable, message: "Win32 APIs are only available on Windows.")
public struct Win32Error: Error {}
#endif
```

### `Win32Error`

```swift
/// A Windows system error code.
///
/// This represents a value reported by `GetLastError`, or a code that
/// System synthesizes. See ``isSynthesized``.
@frozen
public struct Win32Error: RawRepresentable, Error, Sendable, Hashable, Codable {
  /// The raw C error code.
  public let rawValue: DWORD

  /// Creates a strongly-typed error from a raw C error code.
  public init(rawValue: DWORD)

  /// Creates a strongly-typed error from a raw C error code.
  public init(_ rawValue: DWORD)

  /// No error.
  ///
  /// In rare cases, a Win32 function fails while `GetLastError` reports this
  /// code, so a `throws(Win32Error)` API can throw it.
  ///
  /// The corresponding C constant is `ERROR_SUCCESS`.
  public static var success: Win32Error { get }

  // ... the curated set of named codes:

  public static var invalidFunction: Win32Error { get }        // ERROR_INVALID_FUNCTION
  public static var fileNotFound: Win32Error { get }           // ERROR_FILE_NOT_FOUND
  public static var pathNotFound: Win32Error { get }           // ERROR_PATH_NOT_FOUND
  public static var accessDenied: Win32Error { get }           // ERROR_ACCESS_DENIED
  public static var invalidHandle: Win32Error { get }          // ERROR_INVALID_HANDLE
  public static var deviceNotReady: Win32Error { get }         // ERROR_NOT_READY
  public static var cyclicRedundancyCheck: Win32Error { get }  // ERROR_CRC
  public static var writeFault: Win32Error { get }             // ERROR_WRITE_FAULT
  public static var sharingViolation: Win32Error { get }       // ERROR_SHARING_VIOLATION
  public static var lockViolation: Win32Error { get }          // ERROR_LOCK_VIOLATION
  public static var notLocked: Win32Error { get }              // ERROR_NOT_LOCKED
  public static var negativeSeek: Win32Error { get }           // ERROR_NEGATIVE_SEEK
  public static var endOfFile: Win32Error { get }              // ERROR_HANDLE_EOF
  public static var pipeEnded: Win32Error { get }              // ERROR_BROKEN_PIPE
  public static var operationNotSupported: Win32Error { get }  // ERROR_NOT_SUPPORTED
  public static var fileAlreadyExists: Win32Error { get }      // ERROR_FILE_EXISTS
  public static var invalidParameter: Win32Error { get }       // ERROR_INVALID_PARAMETER
  public static var insufficientBuffer: Win32Error { get }     // ERROR_INSUFFICIENT_BUFFER
  public static var invalidName: Win32Error { get }            // ERROR_INVALID_NAME
  public static var badPathName: Win32Error { get }            // ERROR_BAD_PATHNAME
  public static var alreadyExists: Win32Error { get }          // ERROR_ALREADY_EXISTS
  public static var fileSizeLimitExceeded: Win32Error { get }  // ERROR_FILE_TOO_LARGE
  public static var diskFull: Win32Error { get }               // ERROR_DISK_FULL
  public static var pipeBusy: Win32Error { get }               // ERROR_PIPE_BUSY
  public static var pipeClosing: Win32Error { get }            // ERROR_NO_DATA
  public static var pipeNotConnected: Win32Error { get }       // ERROR_PIPE_NOT_CONNECTED
  public static var moreData: Win32Error { get }               // ERROR_MORE_DATA
  public static var notADirectory: Win32Error { get }          // ERROR_DIRECTORY
  public static var operationAborted: Win32Error { get }       // ERROR_OPERATION_ABORTED
  public static var ioPending: Win32Error { get }              // ERROR_IO_PENDING
  public static var userMappedFile: Win32Error { get }         // ERROR_USER_MAPPED_FILE
  public static var cannotResolveFileName: Win32Error { get }  // ERROR_CANT_RESOLVE_FILENAME

  // ... and a code System synthesizes, which Windows never reports:

  /// A transfer stopped because a Win32 function succeeded without moving
  /// any data, such as a `WriteFile` that wrote zero bytes.
  public static var incompleteTransfer: Win32Error { get }     // 0xA0535901

  /// Whether this is a code that System synthesizes instead of one that
  /// Windows reports.
  public var isSynthesized: Bool { get }
}

extension Win32Error: CustomStringConvertible, CustomDebugStringConvertible {
  /// A localized description of the error.
  ///
  /// If Windows doesn't provide a message for the error code, this property
  /// returns ``debugDescription``. For a synthesized code, this property
  /// returns a fixed English message instead.
  ///
  /// The corresponding C function is `FormatMessageW`.
  public var description: String { get }

  /// A locale-independent description of the error, suitable for tests and
  /// structured logs.
  ///
  /// A code with a named constant shows its symbolic name and value, such
  /// as `ERROR_SHARING_VIOLATION (32, 0x20)`. Any other code shows only its
  /// value, such as `(12345, 0x3039)`.
  public var debugDescription: String { get }
}

@usableFromInline
internal protocol _Win32ErrorCode: Error, Equatable {}

extension _Win32ErrorCode {
  public static func ~= (match: Self, error: any Error) -> Bool
}

extension Win32Error: _Win32ErrorCode {}
```

The named constants are not exhaustive. They cover every code that System's Win32 APIs document plus codes that callers commonly branch on. Six constants don't follow their C names because `Errno` already has members with those names. Otherwise, a shorthand pattern like `case .fileExists` on a `Win32Error` would resolve to `Errno`'s member and never match.

The last code is System's own and uses a base of `0xA0535900`. It sets the customer bit (29) and the severity bit (31), so it's a customer-defined failure `HRESULT` rather than a system error code. `isSynthesized` checks for System's base.

System may reuse a Windows code if it accurately describes the condition, even for a check Windows doesn't make itself. For example, a System wrapper throws `.invalidParameter` for an argument it rejects before calling Win32, such as an overlapped flag or a negative offset. System only synthesizes a code when no Windows code fits.

`Win32Error` gets its `~=` from an internal protocol rather than declaring it directly. Otherwise, `Win32Error`'s operator would take over a case like `case .accessDenied` on another error type with an `accessDenied` member, and the case would never match. As a result, `catch .sharingViolation` works when the `do` only throws `Win32Error`, but an untyped `catch` must use `catch Win32Error.sharingViolation`.

### Converting to `Errno`

```swift
extension Errno {
  /// Creates the closest POSIX ``Errno`` for a Windows system error.
  ///
  /// This mapping is lossy. It approximates the C runtime's `_dosmaperr`,
  /// folding Windows' several thousand system error codes onto a small set
  /// of ``Errno`` values. Unrecognized codes become ``Errno/invalidArgument``.
  /// Prefer handling ``Win32Error`` directly.
  public init(approximating error: Win32Error)
}
```

This is the mapping System already uses when a `FileDescriptor` operation calls Win32 directly, so a converted error would match the `Errno` in that case.

## Source compatibility

This proposal is additive and source-compatible with existing code.

## ABI compatibility

This proposal is additive and ABI-compatible with existing code.

## Implications on adoption

The `Win32` namespace and `Win32Error` are only available on Windows, so cross-platform callers must guard their uses. This is intentional so the platform dependency is visible at the use site rather than hidden behind a portable-looking type with unportable behavior.

## Future directions

### Later stages

These stages could follow the proposals in the **Introduction**:

| Future direction | Mentioned in |
| --- | --- |
| Querying file information | Below |
| Setting file information | Below |
| Security descriptors, ACLs, and SIDs | Below, [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md) |
| Directory enumeration, change notification, and creation | [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md) |
| Creating and querying named pipes | [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md), [SYS-0015](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0015-win32-file-type.md) |
| Standard handles and console detection | [SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md), [SYS-0015](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0015-win32-file-type.md) |
| Asynchronous I/O, including scatter/gather | [SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md), [SYS-0014](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0014-win32-file-io.md) |
| Volume queries by path, including free space | [SYS-0017](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0017-win32-volume-information.md) |
| `DeviceIoControl` and `FSCTL` codes | [SYS-0018](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0018-win32-final-path-name.md) |
| Portable metadata over `Stat` and the Win32 types | [SYS-0006](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0006-system-stat.md), [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md), [SYS-0017](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0017-win32-volume-information.md) |

**Querying file information.** `GetFileInformationByHandle` and `GetFileInformationByHandleEx` provide file metadata on Windows: attributes, file identifiers, alignment, compression, remote protocol details, alternate data streams, and directory enumeration. A future proposal should nest those information classes and their associated types in `Win32`.

**Setting file information.** `SetFileInformationByHandle` is the natural companion and reaches semantics that have no `FileDescriptor` spelling at all, such as `FILE_DISPOSITION_POSIX_SEMANTICS` and `FILE_RENAME_POSIX_SEMANTICS`. It should follow once the query side has settled the shape of the information-class types.

**Security descriptors.** `GetSecurityInfo`, `SetSecurityInfo`, ACLs, and SIDs reach beyond the file system. They're the Windows analog of `FilePermissions` and `UserID`, and are large enough to be their own effort. That effort would build on the `Win32.SecurityDescriptor` that [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md) introduces.

### `HResult` and `NTStatus`

Some Win32 functions (the `PathCch*` family in particular) report an `HRESULT` rather than a system error code. System will eventually need a public story for this, most likely a minimal `HResult` wrapper with a `var win32Error: Win32Error?` that extracts the code only when the facility is `FACILITY_WIN32`.

Similarly, a minimal `NTStatus` wrapper over `NTSTATUS` would serve callers of `Nt*` functions, without System wrapping the NT Native API itself.

None of the proposals in this series need either type, so they're left out for now.

## Alternatives considered

### Throw `Errno` from Win32 APIs too

Report failures from the new Win32 APIs as `Errno`, converting through the existing mapping table. This would be consistent with the rest of System and would avoid leaving Windows with two error types.

Rejected for the reasons in **`Errno` can't express Windows failures**.

### Extend `_mapWindowsErrorToErrno` instead of adding a type

Give the mapping table more entries and finer distinctions, so that `Errno` remains System's only error type on every platform.

Rejected because:

* A better table still couldn't express the failures that `Errno` has no values for, as **`Errno` can't express Windows failures** describes.
* Changing the table would change the `errno` values that existing `FileDescriptor` operations report, which would be a breaking behavior change. The shim should keep matching the C runtime.

### No namespace, prefixed top-level names

Spell the types `Win32FileHandle`, `Win32FileType`, and so on, with no enclosing type.

Rejected because:

* A namespace is the canonical way to organize and document which of Windows' several overlapping API layers is being wrapped.
* `Mach` and `Mach.Port` already provide precedent in System.

### Nest the error type as `Win32.Error`

Declare the error type in the namespace with the rest of the series, so every Win32 API is under one name.

Rejected because:

* Error domains can be useful as top-level types, even when their APIs are namespaced. `Win32Error` is generally useful outside the `Win32` namespace, and it aligns with other top-level errors (`POSIXError`, `MachError`, `Errno`).
* Future `NTStatus` and `HResult` types would fit in with their peers.
* A nested `Error` shadows `Swift.Error` in every `extension Win32 { }`, including clients' extensions.

### Declare `~=` directly on `Win32Error`

Declare `~=` on `Win32Error`, like `Errno`, so that a shorthand pattern such as `.accessDenied` also works in an untyped `catch`.

Rejected because the compiler would also consider `Win32Error`'s operator for shorthand patterns on other error types:

* `case .fileExists` on an `Errno` would be ambiguous whenever `Win32Error` has a member with the same name.
* `case .accessDenied` on an `Equatable` error without its own `~=` would resolve to `Win32Error.accessDenied` and never match.

### A separate `Win32System` module

Vend the Windows APIs from their own module instead of a namespace, possibly alongside a `POSIXSystem` module for System's Unix-only types.

Rejected because Swift modules don't namespace their top-level names. A top-level `FileHandle` would clash with Foundation's, so the module would still need the `Win32` namespace, or prefixed names. Whether that namespace lives in its own module is a packaging choice that doesn't change these APIs.

### Name the namespace `Windows`

Name the namespace for the platform rather than the API layer. This may be safer if System later wraps something that's not Win32.

Rejected because:

* It's more vague and reads as a synonym for `os(Windows)`.
* The APIs it would future-proof against (the NT Native API, the Shell, WinRT) are explicitly excluded from this proposal.

### Expose a `CInterop.DWORD` typealias

Spell raw Win32 values through `CInterop`, so that `Win32Error.rawValue` would be a `CInterop.DWORD`. This would match how `UserID` stores a `CInterop.UserID`.

Rejected because:

* `CInterop` aliases C types whose definitions vary by platform, such as `mode_t` and `uid_t`. `DWORD` has one definition, and every API that uses it is Windows-only.
* `Mach`, the precedent for this namespace, spells Darwin's types directly, such as `mach_port_name_t`.
* Code that reads or passes a raw value is calling Win32 functions, so it already imports `WinSDK`.

### Name the error type `Win32ErrorCode`

`Win32ErrorCode` is more literal, since Windows calls these "system error codes".

Rejected because it's verbose and breaks the convention Foundation and other Swift projects follow, where error types are named like `POSIXError` and `URLError`, and `Code` names their nested code types.

### An `enum` with cases instead of a `struct`

Give `Win32Error` a case per named code, making a `switch` over it exhaustive.

Rejected because an `enum` can't represent a code the library has not enumerated, and the Windows error space is open-ended.

### A public `Win32Error.current`

A `GetLastError` wrapper, with a setter for `SetLastError`, would let callers read and clear the last error themselves.

Rejected because:

* Such an accessor can't be made correct by construction. Swift may insert an ARC release between the failing call and the read, and the caller's own intervening work could clobber the value, too. `Errno.current` is internal for the same reason.
* Callers using raw Win32 functions already have `GetLastError` and `SetLastError`, and can wrap a result with `Win32Error.init(_:)`.

### Synthesize a code instead of throwing `.success`

When a Win32 function fails but `GetLastError` reports `ERROR_SUCCESS`, throw a synthesized code, so that a logged error doesn't read "The operation completed successfully."

Rejected because it trades fidelity for a friendlier log line. When a call fails, the thrown error is the code `GetLastError` reports, even if it's `ERROR_SUCCESS`. System only synthesizes a code for a call that _succeeds_ without doing what was asked, and only when no Windows code fits, for example:

```c
if (!SomeWin32Function(...)) {
  // Failed: throw the code from GetLastError(), even ERROR_SUCCESS.
}
if (WriteFile(handle, buffer, remaining, &written, NULL) && written == 0) {
  // Succeeded without writing anything: throw .incompleteTransfer (synthesized).
}
```

On top of this, a misleading "successful" `description` can only come from a failure that reports `ERROR_SUCCESS`, which is rare. `debugDescription` also identifies it more clearly as `ERROR_SUCCESS (0, 0x0)`.

## Appendix

### Swift API to C mappings

| Swift | C |
| --- | --- |
| `Win32Error` | `DWORD` system error code |
| `Win32Error.description` | `FormatMessageW` |
| `Errno.init(approximating:)` | `_dosmaperr` (as `_mapWindowsErrorToErrno`) |
