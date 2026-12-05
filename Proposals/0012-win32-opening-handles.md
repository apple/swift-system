# Opening Files and Directories as `Win32` Handles

* Proposal: [SYS-0012](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0012-win32-opening-handles.md)
* Author: [Jonathan Flat](https://github.com/jrflat)
* Review Manager: TBD
* Status: **Draft**
* Implementation: TBD
* Review: TBD
* Depends on: [SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md), [SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md)

#### Revision history

* **v1** Initial version.
* **v2** Add `Win32.UnsafeDirectoryHandle` and operations for the `Unsafe` handle types.

## Introduction

This proposal adds opening, duplication, reopening, and inheritance control to `Win32.FileHandle` and `Win32.UnsafeFileHandle` ([SYS-0011](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0011-win32-filehandle.md)), as well as new `Win32.DirectoryHandle` and `Win32.UnsafeDirectoryHandle` types for directories.

## Motivation

`Win32.FileHandle` needs a way to be opened, and we should expose `CreateFileW`'s own options so callers can request features like exclusive access, write-through or unbuffered I/O, a security descriptor that grants access to any principal, or metadata-only access.

Callers often need a handle to a directory, too. Windows APIs for enumeration, change notification, and per-directory case sensitivity require one, but System can't open a directory on Windows today. `CreateFileW` needs `FILE_FLAG_BACKUP_SEMANTICS` to open a directory, so we should provide a directory handle type that applies that flag automatically.

Callers may also need to duplicate a handle with a chosen access mask or inheritability, reopen its file with different access or flags, or make an open handle inheritable before spawning a child process. We should provide these operations for file and directory handles.

## Proposed solution

Give `Win32.FileHandle` and `Win32.UnsafeFileHandle` a `CreateFileW` wrapper whose parameters model the C function's arguments. Add `Win32.DirectoryHandle` and `Win32.UnsafeDirectoryHandle` for directories, mirroring the two file handle types. All four types get duplication, reopening, and inheritance members.

```swift
#if os(Windows)
// Open a directory. `FILE_FLAG_BACKUP_SEMANTICS` is applied automatically.
// `dir` has no read or write surface, and closes at the end of this scope.
let dir = try Win32.DirectoryHandle.open("C:\\Users\\me\\Documents")

// Ask for exclusive access (no sharing).
let exclusive = try Win32.FileHandle.open(
  path, access: [.genericRead, .genericWrite], shareMode: []
)
try exclusive.close()

// Open for metadata only. This succeeds where a read open would be denied.
let meta = try Win32.FileHandle.open(path, access: .readAttributes)
try meta.close()

// Create if absent, and find out if the file already existed.
let log = try Win32.FileHandle.openOrCreate(logPath, access: .genericWrite)
if !log.existed { try writeHeader(to: log.handle) }
try log.handle.close()
#endif
```

## Detailed design

Wrapper constants and functions introduced here are `@_alwaysEmitIntoClient`. All APIs carry the availability of the System release that introduces them.

### Opening

```swift
extension Win32.FileHandle {
  /// Opens or creates a file, device, or pipe.
  ///
  /// - Parameters:
  ///   - path: The path to open. Paths longer than `MAX_PATH` are supported.
  ///   - access: The requested access rights. An empty set allows for querying
  ///     metadata when read access could be denied.
  ///   - shareMode: How the file may be shared with other opens while this
  ///     handle is alive. The default is `[.read, .write, .delete]`, matching
  ///     POSIX `open` behavior. `[]` means exclusive access.
  ///   - disposition: Whether to create, open, or truncate.
  ///   - attributes: File attributes to apply when the file is created, or
  ///     when ``Win32/CreationDisposition/createAlways`` overwrites an
  ///     existing file. Otherwise ignored.
  ///   - flags: Caching, semantic, and lifetime flags for this handle.
  ///   - inheritable: Whether child processes created with handle inheritance
  ///     enabled receive a copy of this handle. Applies whether the file is
  ///     created or opened.
  ///   - securityDescriptor: The security descriptor to apply when the file
  ///     is created. Ignored when an existing file is opened.
  ///   - templateFile: A handle whose attributes and extended attributes are
  ///     applied to a newly created file. Must have been opened with
  ///     ``Win32/AccessMask/genericRead`` access. Ignored when an existing
  ///     file is opened.
  ///
  /// Throws ``Win32Error/invalidParameter`` if `flags` contains
  /// `FILE_FLAG_OVERLAPPED`, which ``Win32/FileHandle`` does not support, or
  /// if `attributes` contains a bit that can't be set at creation.
  ///
  /// Opening a directory without ``Win32/FileFlags/backupSemantics`` fails
  /// with ``Win32Error/accessDenied``. To open one, use
  /// ``Win32/DirectoryHandle/open(_:access:shareMode:flags:inheritable:)``.
  ///
  /// The corresponding C function is `CreateFileW`.
  public static func open(
    _ path: FilePath,
    access: Win32.AccessMask,
    shareMode: Win32.ShareMode = [.read, .write, .delete],
    disposition: Win32.CreationDisposition = .openExisting,
    attributes: Win32.FileAttributes = [],
    flags: Win32.FileFlags = [],
    inheritable: Bool = false,
    securityDescriptor: borrowing Win32.SecurityDescriptor? = nil,
    templateFile: borrowing Win32.FileHandle? = nil
  ) throws(Win32Error) -> Win32.FileHandle

  /// The result of ``openOrCreate(_:access:shareMode:overwriteExisting:attributes:flags:inheritable:securityDescriptor:templateFile:)``.
  @frozen
  public struct OpenOrCreateResult: ~Copyable, Sendable {
    /// The open handle.
    public let handle: Win32.FileHandle

    /// Whether the file already existed.
    public let existed: Bool
  }

  /// Opens a file, creating it if it does not exist, and reports whether it
  /// already existed.
  ///
  /// - Parameters:
  ///   - overwriteExisting: Whether to overwrite a file that already exists.
  ///
  /// All other parameters and errors behave as they do on
  /// ``open(_:access:shareMode:disposition:attributes:flags:inheritable:securityDescriptor:templateFile:)``.
  ///
  /// The corresponding C function is `CreateFileW`.
  public static func openOrCreate(
    _ path: FilePath,
    access: Win32.AccessMask,
    shareMode: Win32.ShareMode = [.read, .write, .delete],
    overwriteExisting: Bool = false,
    attributes: Win32.FileAttributes = [],
    flags: Win32.FileFlags = [],
    inheritable: Bool = false,
    securityDescriptor: borrowing Win32.SecurityDescriptor? = nil,
    templateFile: borrowing Win32.FileHandle? = nil
  ) throws(Win32Error) -> OpenOrCreateResult
}
```

`securityDescriptor` and `templateFile` borrow an optional binding. Passing a non-optional variable fails to compile with a request to add `consume`, which would free the descriptor or close the template handle. See **Future directions** for language features that would remove this wrinkle.

`Win32.UnsafeFileHandle` gets the same `open` and `openOrCreate` returning a `Win32.UnsafeFileHandle` or `Win32.UnsafeFileHandle.OpenOrCreateResult`, respectively. Its `templateFile` argument is a copyable `Win32.UnsafeFileHandle?`, and its `OpenOrCreateResult` is copyable and `@unsafe`.

### Opening a directory

```swift
extension Win32 {
  /// An open directory.
  ///
  /// This type owns its handle. Call ``close()`` to close it and report any
  /// error. Otherwise, `deinit` closes the handle at the end of its scope and
  /// discards the error. Both may trap if unsafe code closed the handle or
  /// marked it `HANDLE_FLAG_PROTECT_FROM_CLOSE`.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen @safe
  public struct DirectoryHandle: ~Copyable, Sendable {
    @unsafe
    public init(unsafelyAdopting handle: UnsafeDirectoryHandle)

    @unsafe
    public var unsafeHandle: UnsafeDirectoryHandle { get }

    @unsafe
    public consuming func relinquish() -> UnsafeDirectoryHandle

    public consuming func close() throws(Win32Error)
  }

  /// An open directory.
  ///
  /// - Warning: If you own the handle, call ``close()`` or ``closeAfter(_:)``
  ///   exactly once to avoid leaking it, and don't use any copy afterward.
  ///   Windows reuses handle values, so a stale copy can name a different
  ///   object. Prefer ``Win32/DirectoryHandle`` when its ownership model fits
  ///   your use case.
  ///
  /// The corresponding C type is `HANDLE`.
  @frozen @unsafe
  public struct UnsafeDirectoryHandle: RawRepresentable, Hashable, @unchecked Sendable {
    public let rawValue: HANDLE
    public init?(rawValue: HANDLE)
    public func close() throws(Win32Error)

    public func closeAfter<R: ~Copyable>(
      _ body: () throws(Win32Error) -> R
    ) throws(Win32Error) -> R

    @_disfavoredOverload
    public func closeAfter<R: ~Copyable>(
      _ body: () throws -> R
    ) throws -> R
  }
}

extension Win32.DirectoryHandle {
  /// Opens a directory.
  ///
  /// - Parameters:
  ///   - flags: Caching, semantic, and lifetime flags for this handle. The
  ///     ``Win32/FileFlags/backupSemantics`` flag is added automatically
  ///     (without that flag, `CreateFileW` fails on a directory).
  ///
  /// All other parameters behave as they do on
  /// ``Win32/FileHandle/open(_:access:shareMode:disposition:attributes:flags:inheritable:securityDescriptor:templateFile:)``.
  ///
  /// Throws ``Win32Error/invalidParameter`` if `flags` contains
  /// `FILE_FLAG_OVERLAPPED`, which ``Win32/DirectoryHandle`` does not support,
  /// and ``Win32Error/notADirectory`` if `path` names a file that's not a
  /// directory.
  ///
  /// - Warning: If `flags` contains ``Win32/FileFlags/deleteOnClose`` and
  ///   `path` names a file that's not a directory, the file is deleted when
  ///   this method closes the handle and throws ``Win32Error/notADirectory``.
  ///
  /// The corresponding C function is `CreateFileW`.
  public static func open(
    _ path: FilePath,
    access: Win32.AccessMask = .listDirectory,
    shareMode: Win32.ShareMode = [.read, .write, .delete],
    flags: Win32.FileFlags = [],
    inheritable: Bool = false
  ) throws(Win32Error) -> Win32.DirectoryHandle
}

extension Win32.UnsafeDirectoryHandle {
  public static func open(
    _ path: FilePath,
    access: Win32.AccessMask = .listDirectory,
    shareMode: Win32.ShareMode = [.read, .write, .delete],
    flags: Win32.FileFlags = [],
    inheritable: Bool = false
  ) throws(Win32Error) -> Win32.UnsafeDirectoryHandle
}
```

`Win32.DirectoryHandle` is behind the same experimental trait as `Win32.FileHandle`.

`Win32.DirectoryHandle` has no `disposition`, `attributes`, `securityDescriptor`, or `templateFile` parameter. Creating a directory requires `CreateDirectoryW`, not `CreateFileW`.

### Supporting types for `open`

```swift
extension Win32 {
  @frozen
  public struct AccessMask: OptionSet, Sendable, Hashable, Codable {
    public var rawValue: DWORD
    public init(rawValue: DWORD)

    public static var genericRead: AccessMask { get }
    public static var genericWrite: AccessMask { get }
    public static var genericExecute: AccessMask { get }
    public static var genericAll: AccessMask { get }

    public static var delete: AccessMask { get }
    public static var readControl: AccessMask { get }
    public static var writeDAC: AccessMask { get }
    public static var writeOwner: AccessMask { get }
    public static var synchronize: AccessMask { get }

    public static var readData: AccessMask { get }
    public static var listDirectory: AccessMask { get }
    public static var writeData: AccessMask { get }
    public static var addFile: AccessMask { get }
    public static var appendData: AccessMask { get }
    public static var addSubdirectory: AccessMask { get }
    public static var createPipeInstance: AccessMask { get }
    public static var readExtendedAttributes: AccessMask { get }
    public static var writeExtendedAttributes: AccessMask { get }
    public static var execute: AccessMask { get }
    public static var traverse: AccessMask { get }
    public static var deleteChild: AccessMask { get }
    public static var readAttributes: AccessMask { get }
    public static var writeAttributes: AccessMask { get }

    public static var maximumAllowed: AccessMask { get }
  }
}
```

Some `Win32.AccessMask` members share the same bit value. For instance, `.readData` and `.listDirectory` are different spellings for a file and directory, and both have value `0x1`. Callers should keep this in mind when performing checks like `mask.contains(.listDirectory)`.

```swift
extension Win32 {
  @frozen
  public struct ShareMode: OptionSet, Sendable, Hashable, Codable {
    public var rawValue: DWORD
    public init(rawValue: DWORD)

    public static var read: ShareMode { get }
    public static var write: ShareMode { get }
    public static var delete: ShareMode { get }
  }

  @frozen
  public struct CreationDisposition: RawRepresentable, Sendable, Hashable, Codable {
    public var rawValue: DWORD
    public init(rawValue: DWORD)

    public static var createNew: CreationDisposition { get }
    public static var createAlways: CreationDisposition { get }
    public static var openExisting: CreationDisposition { get }
    public static var openAlways: CreationDisposition { get }
    public static var truncateExisting: CreationDisposition { get }
  }

  @frozen
  public struct FileAttributes: OptionSet, Sendable, Hashable, Codable {
    public var rawValue: DWORD
    public init(rawValue: DWORD)

    public static var normal: FileAttributes { get }
    public static var readOnly: FileAttributes { get }
    public static var hidden: FileAttributes { get }
    public static var system: FileAttributes { get }
    public static var archive: FileAttributes { get }
    public static var temporary: FileAttributes { get }
    public static var offline: FileAttributes { get }
    public static var encrypted: FileAttributes { get }
  }
}
```

Only the subset of `Win32.FileAttributes` above is meaningful at creation time. A future proposal covering file information queries should extend this type to the full set of reported values.

```swift
extension Win32 {
  @frozen
  public struct FileFlags: OptionSet, Sendable, Hashable, Codable {
    public var rawValue: DWORD
    public init(rawValue: DWORD)

    public static var backupSemantics: FileFlags { get }
    public static var noBuffering: FileFlags { get }
    public static var writeThrough: FileFlags { get }
    public static var sequentialScan: FileFlags { get }
    public static var randomAccess: FileFlags { get }
    public static var deleteOnClose: FileFlags { get }
    public static var openReparsePoint: FileFlags { get }
    public static var posixSemantics: FileFlags { get }
    public static var openNoRecall: FileFlags { get }
    public static var sessionAware: FileFlags { get }

    @available(*, unavailable, message: "Overlapped handles are not supported")
    public static var overlapped: FileFlags { get }
  }
}
```

The handle types are always synchronous, so `Win32.FileFlags` vends `.overlapped` as an unavailable member to make the restriction more discoverable. `Win32.FileFlags(rawValue:)` can still carry the bit, so every entry point that takes `flags` rejects it with `.invalidParameter` before calling Win32.

#### `Win32.SecurityDescriptor`

```swift
extension Win32 {
  /// A Windows security descriptor.
  ///
  /// This type owns its storage and releases it with `LocalFree`.
  ///
  /// The corresponding C type is `PSECURITY_DESCRIPTOR`.
  @frozen @safe
  public struct SecurityDescriptor: ~Copyable, Sendable {
    /// Parses a Security Descriptor Definition Language string.
    ///
    /// The corresponding C function is
    /// `ConvertStringSecurityDescriptorToSecurityDescriptorW` with
    /// `SDDL_REVISION_1`.
    public init(sddl: String) throws(Win32Error)

    /// Adopts a descriptor allocated with `LocalAlloc`, taking ownership.
    ///
    /// Returns `nil` if `raw` is `NULL`.
    @unsafe
    public init?(unsafelyAdopting raw: PSECURITY_DESCRIPTOR?)

    /// The raw C pointer. Valid only while this value is alive.
    @unsafe
    public var unsafeRawPointer: PSECURITY_DESCRIPTOR { get }

    /// Gives up ownership and returns the raw pointer.
    ///
    /// The caller becomes responsible for releasing it with `LocalFree`.
    @unsafe
    public consuming func relinquish() -> PSECURITY_DESCRIPTOR
  }
}
```

Unlike the handle owners, `Win32.SecurityDescriptor` is not behind the experimental trait because its `deinit` only frees memory. Security descriptors can be created via SDDL parsing:

```swift
// `sd` is optional so that `open` can borrow it.
let sd: Win32.SecurityDescriptor? = try .init(sddl: "D:P(A;;GA;;;SY)(A;;GA;;;BA)")
let file = try Win32.FileHandle.open(
  path, access: .genericWrite, disposition: .createNew, securityDescriptor: sd
)
```

### Duplication, reopening, and inheritance

```swift
extension Win32.FileHandle {
  /// Duplicates this handle within the current process.
  ///
  /// - Parameters:
  ///   - access: The duplicate's access rights. `nil` requests the same
  ///     rights this handle has.
  ///   - inheritable: Whether child processes created with handle inheritance
  ///     enabled receive a copy of the duplicate.
  ///
  /// The corresponding C function is `DuplicateHandle`.
  public func duplicate(
    access: Win32.AccessMask? = nil,
    inheritable: Bool = false
  ) throws(Win32Error) -> Win32.FileHandle

  /// Reopens this handle's file as a new file object, with its own file
  /// pointer, access rights, share mode, and flags.
  ///
  /// Unlike ``open(_:access:shareMode:disposition:attributes:flags:inheritable:securityDescriptor:templateFile:)``,
  /// this doesn't resolve a path, so it reaches the same file even if that
  /// file was renamed or its path now points somewhere else.
  ///
  /// Like any open, the request must be compatible with the share modes of
  /// the file's other open handles, including this one.
  ///
  /// Throws ``Win32Error/invalidParameter`` if `flags` contains
  /// `FILE_FLAG_OVERLAPPED`.
  ///
  /// The corresponding C function is `ReOpenFile`.
  public func reopen(
    access: Win32.AccessMask,
    shareMode: Win32.ShareMode = [.read, .write, .delete],
    flags: Win32.FileFlags = []
  ) throws(Win32Error) -> Win32.FileHandle

  /// Whether child processes created with handle inheritance enabled receive
  /// a copy of this handle.
  ///
  /// The corresponding C function is `GetHandleInformation` with
  /// `HANDLE_FLAG_INHERIT`.
  public func isInheritable() throws(Win32Error) -> Bool

  /// Sets whether child processes created with handle inheritance enabled
  /// receive a copy of this handle.
  ///
  /// The corresponding C function is `SetHandleInformation` with
  /// `HANDLE_FLAG_INHERIT`.
  public func setInheritable(_ value: Bool) throws(Win32Error)
}
```

`Win32.UnsafeFileHandle`, `Win32.DirectoryHandle`, and `Win32.UnsafeDirectoryHandle` get the same four members. Their `duplicate` and `reopen` return their own type, and the directory handles' `reopen` adds `FILE_FLAG_BACKUP_SEMANTICS`.

## Source compatibility

This proposal is additive and source-compatible with existing code.

## ABI compatibility

This proposal is additive and ABI-compatible with existing code.

## Implications on adoption

Everything here sits behind `#if os(Windows)`, so cross-platform callers must guard their uses.

## Future directions

[SYS-0010](https://github.com/jrflat/swift-system/blob/win32-file-api-proposal-series/Proposals/0010-win32-namespace-and-error.md) lists the rest of this series and the stages that could follow it.

* **Directory operations.** `Win32.DirectoryHandle` would be the entry point for enumeration, change notification, and per-directory case sensitivity. `CreateDirectoryW` could also belong on the type.
* **Named pipes.** `Win32.FileHandle.open` connects to an existing pipe today, but creating one requires `CreateNamedPipeW` or `CreatePipe`. A named-pipe API should also let a client choose an impersonation level, since by default a pipe server can impersonate any client that `open` connects.
* **Security descriptors.** `Win32.SecurityDescriptor` initially covers only SDDL parsing and could be extended: reading a descriptor with `GetSecurityInfo`, applying one with `SetSecurityInfo`, rendering one to SDDL with `ConvertSecurityDescriptorToStringSecurityDescriptorW`, and typed ACL and SID APIs.
* **Borrowing `securityDescriptor` and `templateFile` without an annotation.** `Ref<Win32.SecurityDescriptor>?` and `Ref<Win32.FileHandle>?` ([SE-0519](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0519-ref-mutableref-types.md)) would let callers pass a non-optional value directly like `templateFile: Ref(template)`. `Ref` is available in Swift 6.4, but adopting it requires raising System's minimum toolchain, and its lifetime checking is still maturing.

## Alternatives considered

### Extend `FileDescriptor.OpenOptions` instead

Add the missing `CreateFileW` capabilities, such as share modes and handle flags, to `FileDescriptor.OpenOptions` on Windows.

Rejected because:

* It gives Windows-only meanings to portable `FileDescriptor.OpenOptions` members, on a type documented and used as a cross-platform POSIX file descriptor.
* It leaves out duplication with a chosen access mask, reopening, and changing inheritance, no matter which options are added.

### Enable `FileDescriptor.OpenOptions.directory` on Windows

Lift the `#if !os(Windows)` restriction on `FileDescriptor.OpenOptions.directory` and have it map to `FILE_FLAG_BACKUP_SEMANTICS`, then fail with `ENOTDIR` if the resulting handle lacks `FILE_ATTRIBUTE_DIRECTORY`. Setting the flag on every open could also fix portability more broadly.

Rejected because:

* The POSIX and Windows semantics are inverted. `O_DIRECTORY` restricts an open that POSIX already allows, while `FILE_FLAG_BACKUP_SEMANTICS` allows one `CreateFileW` would otherwise reject. So `FileDescriptor.OpenOptions.directory` would be required to open a directory on Windows but optional on POSIX, and `FileDescriptor.open(someDirectory, .readOnly)` would still fail on Windows.
* Setting the flag on every open would override file security checks for a process that has enabled `SE_BACKUP_NAME` or `SE_RESTORE_NAME`.
* The useful directory operations on Windows require a `HANDLE` anyway.

### One handle type with a `.backupSemantics` flag

Keep a single `Win32.FileHandle` and let callers pass `flags: .backupSemantics` to open a directory. It's one fewer type, and perfectly faithful to `CreateFileW`.

Rejected because:

* A separate type makes the directory use-case reachable without knowing about the flag.
* `Win32.FileHandle` would have a read and write surface that fails at runtime on a directory handle.

### A general `Win32.Handle` protocol

Windows `HANDLE` is polymorphic across object types, so a `~Copyable` protocol with `close()`, `duplicate(access:inheritable:)`, and the inheritance members is tempting.

Rejected for now because:

* It would deduplicate a few members at the cost of a public protocol.
* The lifetime operations may not lift cleanly to a third kind anyway. For instance, a search handle from `FindFirstFileW` closes with `FindClose` rather than `CloseHandle`.
* A protocol can be added later if needed.

### Return a result struct from a single `open`

`open` would return `Win32.FileHandle.OpenOrCreateResult` for every disposition, and `openOrCreate` would not exist, de-duplicating the parameter list and doc comment across two declarations.

Rejected because it makes every caller go through `.handle` when only the few that pass `.openAlways` or `.createAlways` dispositions actually care whether the file existed.

## Appendix

### Swift API to C mappings

| Swift | C |
| --- | --- |
| `Win32.DirectoryHandle` | `HANDLE` |
| `Win32.UnsafeDirectoryHandle` | `HANDLE` |
| `Win32.SecurityDescriptor` | `PSECURITY_DESCRIPTOR` |
| `Win32.SecurityDescriptor.init(sddl:)` | `ConvertStringSecurityDescriptorToSecurityDescriptorW` with `SDDL_REVISION_1` |
| `Win32.SecurityDescriptor.deinit` | `LocalFree` |
| `Win32.FileHandle.open(_:access:shareMode:disposition:attributes:flags:inheritable:securityDescriptor:templateFile:)` | `CreateFileW` |
| `Win32.FileHandle.openOrCreate(_:access:shareMode:overwriteExisting:attributes:flags:inheritable:securityDescriptor:templateFile:)` | `CreateFileW` with `OPEN_ALWAYS`, or `CREATE_ALWAYS` when `overwriteExisting` |
| `Win32.FileHandle.OpenOrCreateResult.existed` | `ERROR_ALREADY_EXISTS` after a successful `OPEN_ALWAYS` or `CREATE_ALWAYS` |
| `Win32.DirectoryHandle.open(_:access:shareMode:flags:inheritable:)` | `CreateFileW` with `FILE_FLAG_BACKUP_SEMANTICS` |
| `Win32.FileHandle.duplicate(access:inheritable:)` | `DuplicateHandle` |
| `Win32.FileHandle.reopen(access:shareMode:flags:)` | `ReOpenFile` |
| `Win32.FileHandle.isInheritable()` | `GetHandleInformation` with `HANDLE_FLAG_INHERIT` |
| `Win32.FileHandle.setInheritable(_:)` | `SetHandleInformation` with `HANDLE_FLAG_INHERIT` |
| `Win32.AccessMask` | `dwDesiredAccess` |
| `Win32.ShareMode` | `dwShareMode` |
| `Win32.CreationDisposition` | `dwCreationDisposition` |
| `Win32.FileFlags` and `Win32.FileAttributes` | `dwFlagsAndAttributes` |
| `inheritable:` and `securityDescriptor:` | `lpSecurityAttributes` (`SECURITY_ATTRIBUTES`) |
| `templateFile:` | `hTemplateFile` |
