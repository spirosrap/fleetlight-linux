import Dispatch
import Foundation
import FleetlightCore

private final class ProcessOutputCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let startedAt: Date
    private var stdoutData = Data()
    private var stderrData = Data()
    private var firstOutputMilliseconds: Int?
    private var truncated = false
    /// Bytes kept per stream; nil keeps everything. The pipe is still drained past the
    /// limit so the child never blocks on a full pipe.
    private let limitBytes: Int?

    init(startedAt: Date, limitBytes: Int? = nil) {
        self.startedAt = startedAt
        self.limitBytes = limitBytes.map { max(0, $0) }
    }

    private func append(_ data: Data, to buffer: inout Data) {
        guard let limitBytes else {
            buffer.append(data)
            return
        }
        let room = limitBytes - buffer.count
        if data.count > room { truncated = true }
        if room > 0 { buffer.append(data.prefix(room)) }
    }

    func appendStdout(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        if firstOutputMilliseconds == nil {
            firstOutputMilliseconds = Int(Date().timeIntervalSince(startedAt) * 1_000)
        }
        append(data, to: &stdoutData)
        lock.unlock()
    }

    func appendStderr(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        append(data, to: &stderrData)
        lock.unlock()
    }

    func snapshot() -> (stdout: Data, stderr: Data, firstOutputMilliseconds: Int?, truncated: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (stdoutData, stderrData, firstOutputMilliseconds, truncated)
    }
}

private final class CommandCancellationState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }
}

enum CommandRunner {
    // Process waits are blocking. Keep them off Swift's cooperative executor so
    // concurrent fleet probes cannot starve their own pipe readers or UI tasks.
    private static let executionQueue = DispatchQueue(
        label: "app.fleetlight.command-runner",
        qos: .userInitiated,
        attributes: .concurrent
    )

    static func runBufferedAsync(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> CommandResult {
        await runAsync(executable: executable, arguments: arguments, timeout: timeout)
    }

    static func runAsync(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        outputLimitBytes: Int? = nil
    ) async -> CommandResult {
        let cancellation = CommandCancellationState()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                executionQueue.async {
                    continuation.resume(returning: run(
                        executable: executable,
                        arguments: arguments,
                        timeout: timeout,
                        outputLimitBytes: outputLimitBytes,
                        isCancelled: { cancellation.isCancelled }
                    ))
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    static func runBuffered(executable: String, arguments: [String], timeout: TimeInterval) -> CommandResult {
        run(executable: executable, arguments: arguments, timeout: timeout)
    }

    static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        outputLimitBytes: Int? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil
    ) -> CommandResult {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let startedAt = Date()
        let capture = ProcessOutputCapture(startedAt: startedAt, limitBytes: outputLimitBytes)

        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice
        let terminated = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in terminated.signal() }

        do {
            try process.run()
            // The child owns duplicated write descriptors after launch. Closing the
            // parent's copies lets the asynchronous readers observe EOF reliably,
            // including for very short-lived local probes.
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
        } catch {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: error.localizedDescription,
                elapsedMilliseconds: Int(Date().timeIntervalSince(startedAt) * 1_000),
                timedOut: false
            )
        }

        let readers = DispatchGroup()
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            // Each chunk is autoreleased; without a pool per read a noisy command's
            // discarded output would pile up until the process exits.
            while autoreleasepool(invoking: {
                let data = stdoutPipe.fileHandleForReading.availableData
                guard !data.isEmpty else { return false }
                capture.appendStdout(data)
                return true
            }) {}
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            // Each chunk is autoreleased; without a pool per read a noisy command's
            // discarded output would pile up until the process exits.
            while autoreleasepool(invoking: {
                let data = stderrPipe.fileHandleForReading.availableData
                guard !data.isEmpty else { return false }
                capture.appendStderr(data)
                return true
            }) {}
            readers.leave()
        }

        var timedOut = false
        var cancelled = false
        if let isCancelled {
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else {
                    timedOut = true
                    break
                }
                if terminated.wait(timeout: .now() + min(0.05, remaining)) == .success {
                    break
                }
                if isCancelled() {
                    cancelled = true
                    break
                }
            }
        } else {
            timedOut = terminated.wait(timeout: .now() + timeout) == .timedOut
        }
        if timedOut || cancelled {
            process.terminate()
            if terminated.wait(timeout: .now() + 0.15) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                _ = terminated.wait(timeout: .now() + 1)
            }
        }
        process.waitUntilExit()
        _ = readers.wait(timeout: .now() + 2)

        let output = capture.snapshot()
        return CommandResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: output.stdout, as: UTF8.self),
            stderr: String(decoding: output.stderr, as: UTF8.self),
            elapsedMilliseconds: Int(Date().timeIntervalSince(startedAt) * 1_000),
            firstOutputMilliseconds: output.firstOutputMilliseconds,
            timedOut: timedOut,
            outputTruncated: output.truncated
        )
    }
}
