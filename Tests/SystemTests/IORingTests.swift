#if compiler(>=6.2) && $Lifetimes
#if os(Linux)

import XCTest
import CSystem // for eventfd and csystem_io_uring_setup
import CSystemIOUring
import Dispatch // for the delayed writer in testBlockingConsumeCompletionsCountsAlreadyConsumed
import Synchronization
#if canImport(Glibc)
import Glibc // for errno
#elseif canImport(Musl)
import Musl  // for errno
#endif

#if SYSTEM_PACKAGE
@testable import SystemPackage
#else
@testable import System
#endif

// Cache `isUringEnabled()`. The probe is complex and the answer doesn't change
// during a test run.
let uringEnabled: Bool = {
    do {
        return try isUringEnabled()
    } catch {
        return false
    }
}()

let failureMessage = "Runtime environment does not support IORing."

func isUringEnabled() throws -> Bool {
    // io_uring is unavailable, too old, or disabled.
    do throws(Errno) {
        _ = try IORing(queueDepth: 1, flags: [])
    } catch {
        switch error {
        case .noFunction, .invalidArgument, .notPermitted, .permissionDenied:
            return false
        default:
            throw error
        }
    }

    // The ideal test uses /proc/sys/kernel/io_uring_disabled (Linux >= 6.6).
    if let fd = try? FileDescriptor.open(
        "/proc/sys/kernel/io_uring_disabled", .readOnly)
    {
        defer { try? fd.close() }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
        defer { buffer.deallocate() }
        let n = try fd.read(into: buffer)
        return n == 1 && (buffer.load(as: UInt8.self) == UInt8(ascii: "0"))
    }

    // Fallback for older kernels: simply attempt io_uring_setup.
    //   - ENOSYS  -> syscall doesn't exist (Linux < 5.1) -> disabled.
    //   - EPERM or EACCES -> treat as disabled
    //   - propagate any other error.
    var params = swift_io_uring_params()
    let raw = csystem_io_uring_setup(1, &params)
    if raw < 0 {
        let err = Errno(rawValue: errno)
        switch err {
        case .noFunction, .notPermitted, .permissionDenied:
            return false
        default:
            throw err
        }
    }
    try? FileDescriptor(rawValue: raw).close()
    return true
}

final class IORingTests: XCTestCase {
    func testIsUringEnabled() throws {
        // If `isUringEnabled()` throws, it is incomplete in some way.
        let enabled = try isUringEnabled()
        if !enabled {
            print("IORing tests will be skipped.")
        }
    }

    func testInit() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        _ = try IORing(queueDepth: 32, flags: [])
    }

    func testNop() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 32, flags: [])
        _ = try ring.submit(linkedRequests: .nop())
        let completion = try ring.blockingConsumeCompletion()
        XCTAssertEqual(completion.result, 0)
    }

    func testOperationProbe() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let ring = try IORing(queueDepth: 1)
        try XCTSkipIf(
            !ring._supportsOperation(SWIFT_IORING_OP_NOP),
            "Kernel < 5.6: probing operations is unsupported."
        )
        XCTAssertTrue(try ring._supportsOperation(SWIFT_IORING_OP_READ))
        XCTAssertFalse(try ring._supportsOperation(swift_io_uring_op(rawValue: 255)))
    }

    func makeHelloWorldFile() throws -> (dir: FileDescriptor, file: FilePath) {
        mkdir("/tmp/IORingTests/", 0o777)
        let path: FilePath = "/tmp/IORingTests/test.txt"
        let fd = try FileDescriptor.open(
            path, 
            .readWrite, 
            options: .create, 
            permissions: .ownerReadWrite
        )
        try fd.writeAll("Hello, World!".utf8)
        try fd.close()
        let parent = try FileDescriptor.open("/tmp/IORingTests/", .readOnly)

        return (parent, path)
    }

    func cleanUpHelloWorldFile(_ parent: FileDescriptor) throws {
        try parent.close()
        rmdir("/tmp/IORingTests/")
    }

    func setupTestRing(depth: Int, fileSlots: Int, buffers: [UnsafeMutableRawBufferPointer]) throws -> IORing {
        var ring: IORing = try IORing(queueDepth: UInt32(depth))
        do {
            _ = try ring.registerFileSlots(count: 1)
        } catch {
            if error == .notSupported {
                throw XCTSkip("Kernel < 5.15: file slots are unsupported.")
            }
            throw error
        }
        _ = try ring.registerBuffers(buffers)
        return ring
    }

    func testWriteImmutableUnregisteredBuffer() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let bytes: [UInt8] = [1, 2, 3]
        try bytes.withUnsafeBytes { buffer in
            var ring = try IORing(queueDepth: 1)
            let (readFD, writeFD) = try FileDescriptor.pipe()
            defer {
                try? readFD.close()
                try? writeFD.close()
            }
            XCTAssertTrue(try ring.submit(linkedRequests: .write(buffer, into: writeFD, context: 42)))
            let completion = try ring.blockingConsumeCompletion(timeout: .seconds(1))
            XCTAssertEqual(completion.context, 42)
            guard completion.result == 3 else {
                XCTFail("Expected three bytes written, got \(completion.result)")
                return
            }
            var received = [UInt8](repeating: 0, count: 3)
            let count = try received.withUnsafeMutableBytes { try readFD.read(into: $0) }
            XCTAssertEqual(count, 3)
            XCTAssertEqual(received, bytes)
        }
    }

    func testUndersizedSubmissionQueue() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring: IORing = try IORing(queueDepth: 1)
        let enqueued = ring.prepare(linkedRequests: .nop(), .nop())
        XCTAssertFalse(enqueued)
    }

    // Exercises opening, reading, closing, registered files, registered buffers, and eventfd
    func testOpenReadAndWriteFixedFile() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let (parent, path) = try makeHelloWorldFile()
        let rawBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 13, alignment: 16)
        var ring = try setupTestRing(depth: 6, fileSlots: 1, buffers: [rawBuffer])
        let eventFD = FileDescriptor(rawValue: eventfd(0, Int32(EFD_SEMAPHORE)))
        try ring.registerEventFD(eventFD)

        //Part 1: read the file we just created, and make sure the eventfd fires
        let enqueued = try ring.submit(linkedRequests:
            .open(path, in: parent, into: ring.registeredFileSlots[0], mode: .readOnly),
            .read(ring.registeredFileSlots[0], into: ring.registeredBuffers[0]),
            .close(ring.registeredFileSlots[0]))
        XCTAssert(enqueued)
        let efdBuf = UnsafeMutableRawBufferPointer.allocate(byteCount: 8, alignment: 0)
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //open
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //read
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //close
        let result = String(decoding: rawBuffer, as: UTF8.self)
        XCTAssertEqual(result, "Hello, World!")

        //Part 2: delete that file, then use the ring to write out a new one
        let rmResult = path.withPlatformString {
            remove($0)
        }
        XCTAssertEqual(rmResult, 0)
        let enqueued2 = try ring.submit(linkedRequests:
            .open(path, in: parent, into: ring.registeredFileSlots[0], mode: .readWrite, options: .create, permissions: .ownerReadWrite),
            .write(ring.registeredBuffers[0], into: ring.registeredFileSlots[0]),
            .close(ring.registeredFileSlots[0]))
        XCTAssert(enqueued2)
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //open
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //write
        _ = try eventFD.read(into: efdBuf)
        _ = try ring.blockingConsumeCompletion() //close
        memset(rawBuffer.baseAddress!, 0, rawBuffer.count)
        //Verify using a non-ring IO method that what we wrote matches our expectations
        let nonRingFD = try FileDescriptor.open(path, .readOnly)
        let bytesRead = try nonRingFD.read(into: rawBuffer)
        XCTAssert(bytesRead == 13)
        let result2 = String(decoding: rawBuffer, as: UTF8.self)
        XCTAssertEqual(result2, "Hello, World!")
        try cleanUpHelloWorldFile(parent)
        efdBuf.deallocate()
        rawBuffer.deallocate()
    }

    // Prior to the fix this is testing, prepare() escaped a pointer obtained
    // inside `path.withPlatformString { ... }` into the SQE and dropped the
    // owning FilePath before submit, so io_uring_enter handed the kernel a
    // dangling pointer. Here we deliberately let the FilePath go out of scope
    // between prepare and submit, then churn the heap to make UAFs observable.
    func testPathBufferLifetimeAcrossPrepareSubmit() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let (parent, _) = try makeHelloWorldFile()
        var ring = try IORing(queueDepth: 6)

        func enqueueOpen() {
            let path: FilePath = "/tmp/IORingTests/test.txt"
            let ok = ring.prepare(request: .open(path, in: parent, mode: .readOnly))
            XCTAssertTrue(ok)
        }
        enqueueOpen()

        var churn: [UnsafeMutableRawBufferPointer] = []
        for _ in 0..<256 {
            let buf = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
            memset(buf.baseAddress!, 0x41, 64)
            churn.append(buf)
        }
        for buf in churn { buf.deallocate() }
        churn.removeAll()

        try ring.submitPreparedRequests()
        let completion = try ring.blockingConsumeCompletion()
        XCTAssertGreaterThanOrEqual(
            completion.result, 0,
            "open should succeed; got \(completion.result)")

        if completion.result >= 0 {
            let fd = FileDescriptor(rawValue: Int32(completion.result))
            try fd.close()
        }
        try cleanUpHelloWorldFile(parent)
    }
  
    func testPathBufferLifetimeAcrossLinkedRequests() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let (parent, _) = try makeHelloWorldFile()
        let rawBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 13, alignment: 16)
        var ring = try setupTestRing(depth: 6, fileSlots: 1, buffers: [rawBuffer])

        func enqueueLinkedReadback() {
            let path: FilePath = "/tmp/IORingTests/test.txt"
            let ok = ring.prepare(linkedRequests:
                .open(path, in: parent, into: ring.registeredFileSlots[0], mode: .readOnly),
                .read(ring.registeredFileSlots[0], into: ring.registeredBuffers[0]),
                .close(ring.registeredFileSlots[0]))
            XCTAssertTrue(ok)
        }
        enqueueLinkedReadback()

        var churn: [UnsafeMutableRawBufferPointer] = []
        for _ in 0..<256 {
            let buf = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
            memset(buf.baseAddress!, 0x41, 64)
            churn.append(buf)
        }
        for buf in churn { buf.deallocate() }

        try ring.submitPreparedRequests()
        _ = try ring.blockingConsumeCompletion() // open
        _ = try ring.blockingConsumeCompletion() // read
        _ = try ring.blockingConsumeCompletion() // close

        let result = String(decoding: rawBuffer, as: UTF8.self)
        XCTAssertEqual(result, "Hello, World!")

        try cleanUpHelloWorldFile(parent)
        rawBuffer.deallocate()
    }

    // Timeout test for `blockingConsumeCompletion(timeout:)`:
    func testBlockingConsumeCompletionWithTimeoutOnIdleRing() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        let ring = try IORing(queueDepth: 4, flags: [])
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        let clock = ContinuousClock()
        let start = clock.now

        var thrown: Errno? = nil
        do throws(Errno) {
            _ = try ring.blockingConsumeCompletion(timeout: .milliseconds(100))
            XCTFail("expected timeout, got a completion on an idle ring")
        } catch {
            thrown = error
        }

        let elapsed = start.duration(to: clock.now)

        XCTAssertEqual(thrown, .timeout)
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(50))
    }

    func testBlockingConsumeCompletionsSendsDone() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(try ring.submit(linkedRequests: .nop()))
        var dones: [Bool] = []
        ring.blockingConsumeCompletions { (completion: consuming IORing.Completion?, error, done) in
            dones.append(done)
        }
        XCTAssertEqual(dones, [false, true])
    }

    func testBlockingConsumeCompletionsKeepsContextOfFailedCompletion() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(try ring.submit(
            linkedRequests: .close(FileDescriptor(rawValue: -1), context: 42)
        ))

        var received: [(context: UInt64?, error: Errno?, done: Bool)] = []
        ring.blockingConsumeCompletions { (completion: consuming IORing.Completion?, error, done) in
            received.append((completion?.context, error, done))
        }

        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received.first?.context, 42)
        XCTAssertEqual(received.first?.error, .badFileDescriptor)
        XCTAssertEqual(received.first?.done, false)
        XCTAssertEqual(received.last?.context, nil)
        XCTAssertEqual(received.last?.error, nil)
        XCTAssertEqual(received.last?.done, true)
    }

    func testBlockingConsumeCompletionReturnsFailedCompletion() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(try ring.submit(
            linkedRequests: .close(FileDescriptor(rawValue: -1), context: 43)
        ))

        let completion = try ring.blockingConsumeCompletion()
        XCTAssertEqual(completion.context, 43)
        XCTAssertEqual(completion.error, .badFileDescriptor)
        XCTAssertEqual(completion.result, -Errno.badFileDescriptor.rawValue)
    }

    func testSubmitAndConsumeCompletionsKeepsContextOfFailedCompletion() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(ring.prepare(request: .close(FileDescriptor(rawValue: -1), context: 44)))

        var received: [(context: UInt64?, error: Errno?, done: Bool)] = []
        ring.submitPreparedRequestsAndConsumeCompletions {
            (completion: consuming IORing.Completion?, error, done) in
            received.append((completion?.context, error, done))
        }

        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(received.first?.context, 44)
        XCTAssertEqual(received.first?.error, .badFileDescriptor)
        XCTAssertEqual(received.first?.done, false)
        XCTAssertEqual(received.last?.context, nil)
        XCTAssertEqual(received.last?.error, nil)
        XCTAssertEqual(received.last?.done, true)
    }

    func testCompletionOfSuccessfulOperationHasNoError() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(try ring.submit(linkedRequests: .nop()))

        let completion = try ring.blockingConsumeCompletion()
        XCTAssertEqual(completion.result, 0)
        XCTAssertNil(completion.error)
    }

    func testRegisterEventFDTwiceThrows() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        let efd = FileDescriptor(rawValue: eventfd(0, Int32(EFD_SEMAPHORE)))
        defer { try? efd.close() }

        try ring.registerEventFD(efd)
        do throws(Errno) {
            try ring.registerEventFD(efd) // second registration -> EBUSY
            XCTFail("expected second registerEventFD to throw")
        } catch {
            XCTAssertEqual(error, .resourceBusy)
        }
    }

    func testSubmitOnDisabledRingThrows() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4, flags: [.startDisabled])

        do throws(Errno) {
            _ = try ring.submit(linkedRequests: .nop())
            XCTFail("expected submit on a disabled ring to throw")
        } catch {
            XCTAssertEqual(error, Errno(rawValue: EBADFD))
        }
    }

    func testPollAddPollIn() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 32, flags: [])

        // This test case requires timeout support
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        // Test POLLIN: Create an eventfd to monitor for read readiness
        let testEventFD = FileDescriptor(rawValue: eventfd(0, 0))
        defer {
            try? testEventFD.close()
        }
        let pollInContext: UInt64 = 42

        // Submit a pollAdd request to monitor for POLLIN events (data available for reading)
        let enqueued = try ring.submit(linkedRequests:
            .pollAdd(testEventFD, events: .readable, isMultiShot: false, context: pollInContext))
        XCTAssert(enqueued)

        // Write to the eventfd to trigger the POLLIN event
        var value: UInt64 = 1
        withUnsafeBytes(of: &value) { bufferPtr in
            _ = try? testEventFD.write(bufferPtr)
        }

        // Consume the completion from the poll operation
        let completion = try ring.blockingConsumeCompletion(
            timeout: .seconds(1)
        )
        XCTAssertEqual(completion.context, pollInContext)
        let readable = Int32(IORing.Request.PollEvents.readable.rawValue)
        XCTAssertNotEqual(
            completion.result & readable, 0, "expected POLLIN in the result mask"
        )
    }

    func testPollAddPollOut() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 32, flags: [])

        // This test case requires timeout support
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        // Test POLLOUT: Create a pipe to monitor for write readiness
        var pipeFDs: [Int32] = [0, 0]
        let pipeResult = pipe(&pipeFDs)
        XCTAssertEqual(pipeResult, 0)
        let writeFD = FileDescriptor(rawValue: pipeFDs[1])
        let readFD = FileDescriptor(rawValue: pipeFDs[0])
        defer {
            try? writeFD.close()
            try? readFD.close()
        }
        let pollOutContext: UInt64 = 43

        // Submit a pollAdd request to monitor for POLLOUT events (ready for writing)
        // Pipes are typically ready for writing when empty
        let enqueuedOut = try ring.submit(linkedRequests:
            .pollAdd(writeFD, events: .writable, isMultiShot: false, context: pollOutContext))
        XCTAssert(enqueuedOut)

        // Consume the completion from the poll operation
        let completionOut = try ring.blockingConsumeCompletion(
            timeout: .seconds(1)
        )
        XCTAssertEqual(completionOut.context, pollOutContext)
        let writable = Int32(IORing.Request.PollEvents.writable.rawValue)
        XCTAssertNotEqual(
            completionOut.result & writable, 0,
            "expected POLLOUT in the result mask"
        )
    }

    // Similar to the multishot example in the documentation for
    // `pollAdd(_:events:isMultiShot:context:)`: arm a multishot poll,
    // then consume completions for as long as they carry `.moreCompletions`.
    func testPollAddMultiShotRearmsAcrossEvents() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 32, flags: [])

        // This test case requires timeout support
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        var pipeFDs: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&pipeFDs), 0)
        let readFD = FileDescriptor(rawValue: pipeFDs[0])
        let writeFD = FileDescriptor(rawValue: pipeFDs[1])
        defer {
            try? readFD.close()
            try? writeFD.close()
        }

        func writeByte() throws {
            var byte: UInt8 = 1
            try withUnsafeBytes(of: &byte) {
                try XCTAssertEqual(writeFD.write($0), 1)
            }
        }

        func readByte() throws {
            var scratch: UInt8 = 0
            try withUnsafeMutableBytes(of: &scratch) {
                try XCTAssertEqual(readFD.read(into: $0), 1)
            }
        }

        let context: UInt64 = 44
        let readable = Int32(IORing.Request.PollEvents.readable.rawValue)

        let pollRequest = IORing.Request.pollAdd(
            readFD, events: .readable, isMultiShot: true, context: context
        )
        let enqueued = try ring.submit(linkedRequests: pollRequest)
        XCTAssert(enqueued)

        try writeByte()
        let first = try ring.blockingConsumeCompletion(timeout: .seconds(1))
        // Kernels before 5.13 reject IORING_POLL_ADD_MULTI
        try XCTSkipIf(
            first.result == -EINVAL,
            "Kernel < 5.13: multishot poll is unsupported."
        )
        XCTAssertEqual(first.context, context)
        XCTAssertNotEqual(
            first.result & readable, 0, "expected POLLIN in the result mask"
        )
        XCTAssert(first.flags.contains(.moreCompletions))

        // Drain the pipe, then any extra completions.
        try readByte()
        while ring.tryConsumeCompletion() != nil {}

        try writeByte()
        // This written byte will only be reported by a re-armed poll.
        let second = try ring.blockingConsumeCompletion(timeout: .seconds(1))
        XCTAssertEqual(second.context, context)
        XCTAssertNotEqual(
            second.result & readable, 0, "expected POLLIN in the result mask"
        )

        // Drain again
        try readByte()
        while ring.tryConsumeCompletion() != nil {}

        // Cancel to end the multishot poll.
        try XCTAssert(
            ring.submit(linkedRequests: .cancel(.all, matchingContext: context))
        )
        var terminal: (result: Int32, flags: IORing.Completion.Flags)? = nil
        var observed: [(context: UInt64, result: Int32, flags: UInt32)] = []
        // The cancel posts a completion of its own under a different context,
        // and the two may land a moment apart, so retry briefly rather than
        // draining exactly once.
        for _ in 0..<100 where terminal == nil {
            while let completion = ring.tryConsumeCompletion() {
                observed.append(
                    (
                        completion.context,
                        completion.result,
                        completion.flags.rawValue
                    )
                )
                if completion.context == context {
                    terminal = (completion.result, completion.flags)
                }
            }
            if terminal == nil { usleep(1000) }
        }
        XCTAssertNotNil(
            terminal,
            "no terminal completion for the cancelled poll; "
                + "completions seen: \(observed)"
        )
        if let terminal {
            XCTAssertEqual(terminal.result, -ECANCELED)
            XCTAssertFalse(
                terminal.flags.contains(.moreCompletions),
                "poll kept its armed state after being cancelled"
            )
        }
    }

    // Collects completions until `count` have arrived or a second passes.
    func collectCompletions(_ ring: borrowing IORing, count: Int) -> [UInt64: Int32] {
        var results: [UInt64: Int32] = [:]
        for _ in 0..<1000 where results.count < count {
            while let completion = ring.tryConsumeCompletion() {
                results[completion.context] = completion.result
            }
            if results.count < count { usleep(1000) }
        }
        return results
    }

    func testCancelAllWithoutKeyCancelsEveryRequest() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let (readFD, writeFD) = try FileDescriptor.pipe()
        defer {
            try? readFD.close()
            try? writeFD.close()
        }
        // Two polls that stay pending: nothing is written to the pipe.
        XCTAssertTrue(ring.prepare(request: .pollAdd(readFD, events: .readable, context: 1)))
        XCTAssertTrue(ring.prepare(request: .pollAdd(readFD, events: .readable, context: 2)))
        try ring.submitPreparedRequests()
        if let early = ring.tryConsumeCompletion() {
            XCTFail("unexpected early completion, context \(early.context)")
        }

        XCTAssertTrue(try ring.submit(linkedRequests: .cancel(.all)))
        // The cancel request posts its own completion with context 0.
        let results = collectCompletions(ring, count: 3)
        XCTAssertEqual(results[1], -ECANCELED, "all completions: \(results)")
        XCTAssertEqual(results[2], -ECANCELED, "all completions: \(results)")
        // The cancel's result is the number canceled.
        XCTAssertGreaterThanOrEqual(results[0] ?? 0, 2, "all completions: \(results)")
    }

    // Without a key, IORING_ASYNC_CANCEL_ANY cancels every pending request, so
    // `.first` behaves like `.all`. This pins that behaviour.
    func testCancelFirstWithoutKeyCancelsEveryRequest() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let (readFD, writeFD) = try FileDescriptor.pipe()
        defer {
            try? readFD.close()
            try? writeFD.close()
        }
        XCTAssertTrue(ring.prepare(request: .pollAdd(readFD, events: .readable, context: 1)))
        XCTAssertTrue(ring.prepare(request: .pollAdd(readFD, events: .readable, context: 2)))
        try ring.submitPreparedRequests()

        XCTAssertTrue(try ring.submit(linkedRequests: .cancel(.first)))
        let results = collectCompletions(ring, count: 3)
        XCTAssertEqual(results[1], -ECANCELED, "all completions: \(results)")
        XCTAssertEqual(results[2], -ECANCELED, "all completions: \(results)")
        XCTAssertGreaterThanOrEqual(results[0] ?? 0, 2, "all completions: \(results)")
    }

    func testCancelByRegisteredFileSlot() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let slots = try ring.registerFileSlots(count: 1)

        let dir = "/tmp/IORingCancelSlot-\(getpid())"
        mkdir(dir, 0o700)
        defer { rmdir(dir) }
        let fifo = FilePath(dir).appending("fifo")
        XCTAssertEqual(mkfifo(fifo.string, 0o600), 0)
        defer { unlink(fifo.string) }
        let dirFD = try FileDescriptor.open(FilePath(dir), .readOnly)
        defer { try? dirFD.close() }

        // A FIFO opened read-write never blocks the open, and a read from it
        // stays pending until someone writes.
        XCTAssertTrue(try ring.submit(linkedRequests:
            .open(fifo, in: dirFD, into: slots[0], mode: .readWrite, context: 1)))
        let opened = try ring.blockingConsumeCompletion(timeout: .seconds(1))
        XCTAssertEqual(opened.context, 1)
        XCTAssertEqual(opened.result, 0)

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1, alignment: 1)
        defer { buffer.deallocate() }
        XCTAssertTrue(try ring.submit(linkedRequests: .read(slots[0], into: buffer, context: 7)))
        if let early = ring.tryConsumeCompletion() {
            XCTFail("unexpected early completion, context \(early.context)")
        }

        XCTAssertTrue(try ring.submit(linkedRequests: .cancel(.first, matching: slots[0])))
        let results = collectCompletions(ring, count: 2)
        XCTAssertEqual(results[0], 0, "cancel should find the read; all completions: \(results)")
        XCTAssertEqual(results[7], -ECANCELED, "all completions: \(results)")

        // Close the slot. A read that is still pending ends when the ring is torn down.
        _ = try? ring.submit(linkedRequests: .close(slots[0], context: 9))
    }

    func testPollHangup() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let (readFD, writeFD) = try FileDescriptor.pipe()
        // The hangup is produced by closing the write end mid-test, so the
        // cleanup below must not close it a second time: the descriptor number
        // may already have been reused elsewhere in the test process.
        var writeEndClosed = false
        defer {
            try? readFD.close()
            if !writeEndClosed { try? writeFD.close() }
        }

        // This test case requires timeout support
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        let request = IORing.Request.pollAdd(
            readFD, events: .readable, isMultiShot: false, context: 97
        )
        let success = try ring.submit(linkedRequests: request)
        XCTAssertEqual(success, true)
        try writeFD.close()
        writeEndClosed = true

        let dt = Duration.seconds(1)
        let completion = try ring.blockingConsumeCompletion(timeout: dt)

        for event in IORing.Request.PollEvents.Event.allCases {
            if completion.result & Int32(event.rawValue) != 0 {
                XCTAssertEqual(event, .hangUp)
                return
            }
        }

        let unexpected = completion.result
        XCTFail("Unexpected poll event: 0x\(String(unexpected, radix: 16))")
    }

    func testPollError() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let (readFD, writeFD) = try FileDescriptor.pipe(options: .nonBlocking)
        // POLLERR is produced by closing the read end mid-test; see the note in
        // `testPollHangup` for why cleanup must not close it twice.
        var readEndClosed = false
        defer {
            if !readEndClosed { try? readFD.close() }
            try? writeFD.close()
        }

        // This test case requires timeout support
        try XCTSkipIf(
            !ring.supportedFeatures.contains(.extendedArguments),
            "Kernel < 5.11: timeouts in io_uring_enter aren't supported."
        )

        let chunk = [UInt8](repeating: 0, count: 4096)
        chunk.withUnsafeBytes {
            // Fill the pipe by writing until an operation fails
            while let written = try? writeFD.write($0), written > 0 {}
        }

        let request = IORing.Request.pollAdd(
            writeFD, events: .writable, isMultiShot: false, context: 98
        )
        let success = try ring.submit(linkedRequests: request)
        XCTAssertEqual(success, true)
        try readFD.close()
        readEndClosed = true

        let dt = Duration.seconds(1)
        let completion = try ring.blockingConsumeCompletion(timeout: dt)
        XCTAssertEqual(completion.context, 98)

        let pollError = IORing.Request.PollEvents.error.rawValue
        let result = completion.result & Int32(pollError)
        if result != pollError {
            XCTFail("expected POLLERR, got 0x\(String(result, radix: 16))")
        }
    }

    // A completion's `result` is two things in one field: a non-negative
    // value is an event mask, and a negative value is a negated errno. The
    // sign is the only thing distinguishing them, so it has to be checked
    // before the value is treated as anything else.
    func testPollAddOnInvalidDescriptor() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)

        let request = IORing.Request.pollAdd(
            FileDescriptor(rawValue: -1), events: .readable,
            isMultiShot: false, context: 99
        )
        let success = try ring.submit(linkedRequests: request)
        XCTAssertEqual(success, true)

        guard let completion = ring.tryConsumeCompletion() else {
            XCTFail("expected a completion for the failed poll")
            return
        }
        XCTAssertEqual(completion.context, 99)

        // A negative value for `result` marks the completion a a failure.
        XCTAssertLessThan(completion.result, 0, "expected a failure")
        // The negative value is the error code multiplied by -1.
        XCTAssertEqual(Errno(rawValue: -completion.result), .badFileDescriptor)

        // A negative result may look like another result code.
        // Checking for the error must happen first.
        let invalidDescriptor = Int32(IORing.Request.PollEvents.invalidDescriptor.rawValue)
        XCTAssertNotEqual(completion.result & invalidDescriptor, 0)
    }

    // `minimumCount` is the total to wait for, so completions that were
    // already in the ring count toward it.
    func testBlockingConsumeCompletionsCountsAlreadyConsumed() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 8)
        let (readFD, writeFD) = try FileDescriptor.pipe()
        defer {
            try? readFD.close()
            try? writeFD.close()
        }
        // The nop completes during submission. The poll completes only when
        // the writer below sends a byte, after the nop has been consumed.
        XCTAssertTrue(ring.prepare(request: .nop()))
        XCTAssertTrue(ring.prepare(
            request: .pollAdd(readFD, events: .readable, context: 2)))
        try ring.submitPreparedRequests()
        let writerDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(200)) {
            _ = try? writeFD.writeAll([1])
            writerDone.signal()
        }

        var contexts: [UInt64] = []
        var errors: [Errno] = []
        let start = ContinuousClock.now
        ring.blockingConsumeCompletions(minimumCount: 2, timeout: .seconds(3)) {
            (completion: consuming IORing.Completion?, error, done) in
            if let completion { contexts.append(completion.context) }
            if let error { errors.append(error) }
        }
        XCTAssertEqual(errors, [], "two operations completed, so there should be no timeout")
        XCTAssertEqual(contexts.sorted(), [0, 2])
        // The poll completes after about 200 ms. Waiting out the 3 s timeout
        // means the call waited for two completions on top of the nop.
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        // Don't let the deferred close race the delayed write.
        writerDone.wait()
    }

    func testNopKeepsContext() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        XCTAssertTrue(try ring.submit(linkedRequests: .nop(context: 42)))
        let completion = try ring.blockingConsumeCompletion(timeout: .seconds(1))
        XCTAssertEqual(completion.result, 0)
        XCTAssertEqual(completion.context, 42)
    }

    func testRegisterAgainAfterUnregister() throws {
        try XCTSkipIf(!uringEnabled, failureMessage)
        var ring = try IORing(queueDepth: 4)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 16)
        defer { buffer.deallocate() }

        XCTAssertEqual(try ring.registerFileSlots(count: 2).count, 2)
        try ring.unregisterFiles()
        XCTAssertTrue(ring.registeredFileSlots.isEmpty)
        XCTAssertEqual(try ring.registerFileSlots(count: 3).count, 3)

        XCTAssertEqual(try ring.registerBuffers(buffer).count, 1)
        try ring.unregisterBuffers()
        XCTAssertTrue(ring.registeredBuffers.isEmpty)
        XCTAssertEqual(try ring.registerBuffers(buffer).count, 1)
    }

    func testRingIndexWraparound() {
        let sqHead = UnsafeMutablePointer<Atomic<UInt32>>.allocate(capacity: 1)
        let sqTail = UnsafeMutablePointer<Atomic<UInt32>>.allocate(capacity: 1)
        let sqFlags = UnsafeMutablePointer<Atomic<UInt32>>.allocate(capacity: 1)
        sqHead.initialize(to: Atomic<UInt32>(UInt32.max))
        sqTail.initialize(to: Atomic<UInt32>(UInt32.max))
        sqFlags.initialize(to: Atomic<UInt32>(0))
        defer {
            sqHead.deinitialize(count: 1)
            sqHead.deallocate()
            sqTail.deinitialize(count: 1)
            sqTail.deallocate()
            sqFlags.deinitialize(count: 1)
            sqFlags.deallocate()
        }

        let array = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 4)
        let sqes = UnsafeMutableBufferPointer<swift_io_uring_sqe>.allocate(capacity: 4)
        defer {
            array.deallocate()
            sqes.deallocate()
        }

        var sqRing = SQRing(
            kernelHead: UnsafePointer(sqHead),
            kernelTail: UnsafePointer(sqTail),
            userTail: UInt32.max,
            ringMask: 3,
            flags: UnsafePointer(sqFlags),
            array: array
        )

        XCTAssertEqual(_getSubmissionQueueCount(ring: sqRing), 0)
        XCTAssertEqual(_getRemainingSubmissionQueueCapacity(ring: sqRing), 4)

        // First entry wraps userTail from UInt32.max to 0 while kernelHead stays at UInt32.max.
        XCTAssertNotNil(_getSubmissionEntry(ring: &sqRing, submissionQueueEntries: sqes))
        XCTAssertEqual(sqRing.userTail, 0)
        XCTAssertEqual(_getSubmissionQueueCount(ring: sqRing), 1)
        XCTAssertEqual(_getRemainingSubmissionQueueCapacity(ring: sqRing), 3)

        // Fill remaining 3 slots across the wraparound boundary, then verify full ring returns nil.
        for expectedTail: UInt32 in 1...3 {
            XCTAssertNotNil(_getSubmissionEntry(ring: &sqRing, submissionQueueEntries: sqes))
            XCTAssertEqual(sqRing.userTail, expectedTail)
        }
        XCTAssertEqual(_getSubmissionQueueCount(ring: sqRing), 4)
        XCTAssertEqual(_getRemainingSubmissionQueueCapacity(ring: sqRing), 0)
        XCTAssertNil(_getSubmissionEntry(ring: &sqRing, submissionQueueEntries: sqes))

        // Verify CQRing unconsumed count across wraparound (head = UInt32.max - 1, tail = 1 => 3 entries).
        let cqHead = UnsafeMutablePointer<Atomic<UInt32>>.allocate(capacity: 1)
        let cqTail = UnsafeMutablePointer<Atomic<UInt32>>.allocate(capacity: 1)
        cqHead.initialize(to: Atomic<UInt32>(UInt32.max - 1))
        cqTail.initialize(to: Atomic<UInt32>(1))
        defer {
            cqHead.deinitialize(count: 1)
            cqHead.deallocate()
            cqTail.deinitialize(count: 1)
            cqTail.deallocate()
        }
        let cqes = UnsafeMutableBufferPointer<swift_io_uring_cqe>.allocate(capacity: 4)
        defer { cqes.deallocate() }
        let cqRing = CQRing(
            kernelHead: UnsafePointer(cqHead),
            kernelTail: UnsafePointer(cqTail),
            ringMask: 3,
            cqes: UnsafeBufferPointer(cqes)
        )
        XCTAssertEqual(_getUnconsumedCompletionCount(ring: cqRing), 3)
    }
}
#endif // os(Linux)
#endif // compiler(>=6.2) && $Lifetimes
