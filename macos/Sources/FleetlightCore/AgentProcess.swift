import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The PATH agent CLIs need when Fleetlight starts them: a menu-bar app inherits launchd's bare one.
public enum AgentEnvironment {
    public static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    public static func path(_ inherited: String? = ProcessInfo.processInfo.environment["PATH"]) -> String {
        [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", inherited ?? "/usr/bin:/bin"].joined(separator: ":")
    }

    public static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = path(environment["PATH"])
        return environment
    }
}

/// One command's exit status and output, with a hard time limit.
public struct ShellCapture: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// `captureOutput: false` sends the child's output to /dev/null, for commands run only for
    /// their side effect. Reading is bounded either way: a grandchild that keeps the pipes open
    /// after the command exits costs the output, never the caller.
    public static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval,
        captureOutput: Bool = true,
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil
    ) -> ShellCapture {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let out = Pipe(), err = Pipe()
        process.standardOutput = captureOutput ? out : FileHandle.nullDevice
        process.standardError = captureOutput ? err : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch {
            return ShellCapture(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }
        let outBuffer = Buffer(), errBuffer = Buffer()
        let group = DispatchGroup()
        if captureOutput {
            // The parent's write ends must close or the readers never see end of file.
            try? out.fileHandleForWriting.close()
            try? err.fileHandleForWriting.close()
            // One thread per stream, so a child filling stderr is not stuck behind stdout.
            for (pipe, buffer) in [(out, outBuffer), (err, errBuffer)] {
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    buffer.set(pipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
            }
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if done.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 2)
            }
        }
        _ = group.wait(timeout: .now() + 2)
        return ShellCapture(
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            stdout: String(decoding: outBuffer.value, as: UTF8.self),
            stderr: String(decoding: errBuffer.value, as: UTF8.self),
            timedOut: timedOut
        )
    }
}

/// Minimal line-delimited JSON-RPC client over a child process's stdio: enough for `codex app-server`
/// and for an Agent Client Protocol server such as `agy acp`.
public final class JSONRPCProcess: @unchecked Sendable {
    public enum Failure: Error { case launch, timeout, exited, malformed }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var pending: [Int: [String: Any]] = [:]
    private let arrived = DispatchSemaphore(value: 0)
    private let versioned: Bool

    /// `versioned` adds `"jsonrpc": "2.0"` to every message, which strict JSON-RPC 2.0 servers require
    /// and Codex's app-server does without.
    public init(
        executable: String,
        arguments: [String],
        environment: [String: String] = AgentEnvironment.environment,
        currentDirectory: URL? = nil,
        versioned: Bool = false
    ) {
        self.versioned = versioned
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.environment = environment
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
    }

    public func start() throws {
        do { try process.run() } catch { throw Failure.launch }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            guard !data.isEmpty else {
                // End of file: the child is gone, so wake any caller instead of letting it wait out its time.
                handle.readabilityHandler = nil
                self.arrived.signal()
                return
            }
            self.lock.lock()
            self.buffer.append(data)
            while let newline = self.buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = self.buffer.subdata(in: self.buffer.startIndex..<newline)
                self.buffer.removeSubrange(self.buffer.startIndex...newline)
                // A message with a method is the server's own request or notification, never a reply,
                // even when its id happens to match one of ours.
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                   object["method"] == nil, let id = object["id"] as? Int {
                    self.pending[id] = object
                }
            }
            self.lock.unlock()
            self.arrived.signal()
        }
    }

    /// Ends the child: asks first, then kills it if it has not gone within `grace` seconds.
    public func stop(grace: TimeInterval = 3) {
        output.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            let killDeadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < killDeadline { usleep(50_000) }
        }
    }

    public func notify(method: String, params: [String: Any]) throws {
        try send(["method": method, "params": params])
    }

    public func call(id: Int, method: String, params: [String: Any]?, timeout: TimeInterval) throws -> [String: Any] {
        var message: [String: Any] = ["id": id, "method": method]
        if let params { message["params"] = params }
        try send(message)
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            let reply = pending.removeValue(forKey: id)
            lock.unlock()
            if let reply {
                if let error = reply["error"], !(error is NSNull) { throw Failure.malformed }
                return reply
            }
            guard process.isRunning else { throw Failure.exited }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw Failure.timeout }
            _ = arrived.wait(timeout: .now() + min(remaining, 0.5))
        }
    }

    private func send(_ message: [String: Any]) throws {
        var message = message
        if versioned { message["jsonrpc"] = "2.0" }
        guard process.isRunning, var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else {
            throw Failure.exited
        }
        data.append(UInt8(ascii: "\n"))
        do { try input.fileHandleForWriting.write(contentsOf: data) } catch { throw Failure.exited }
    }
}

/// Google AI subscription quota through the Antigravity CLI (`agy`), the way fleetlight-linux reads it:
/// `agy usage --json` for the windows, and the tier agy names when it opens an Agent Client Protocol
/// session. agy keeps every session it opens, so the one opened here, which never gets a prompt, is
/// deleted again with agy's own command, by its exact id. Every agy run writes its log to /dev/null,
/// so the user's own agy logs are left as they were.
public enum GoogleAIQuotaReader {
    public static let id = "google"
    public static let name = "Google AI"

    public struct Usage: Sendable {
        public let quota: AgentQuota
        /// Whether agy answered with usage, so the tier is worth asking for.
        public let signedIn: Bool
    }

    public static func executable(home: String = AgentEnvironment.home) -> String? {
        [home + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy", home + "/.local/share/mise/shims/agy", "/usr/bin/agy"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    public static func usage(agy: String, timeout: TimeInterval = 40, checkedAt: Date = Date()) -> Usage {
        let result = ShellCapture.run(agy, ["--log-file", "/dev/null", "usage", "--json"], timeout: timeout,
                                      environment: AgentEnvironment.environment)
        let payload = (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [String: Any]
        let windows = payload.flatMap { ($0["status"] as? String) == "SUCCESS" ? AgentQuotaParser.googleWindows(usage: $0) : nil } ?? []
        guard let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
            let text = (result.stdout + result.stderr).lowercased()
            let signedOut = ["sign in", "signed in", "log in", "login", "auth"].contains { text.contains($0) }
            let detail = result.timedOut ? "Google AI did not answer in time"
                : signedOut ? "Sign in to the Antigravity CLI (agy) to read Google AI quota"
                : "Google AI usage could not be checked"
            return Usage(quota: .unavailable(id: id, name: name, detail: detail, checkedAt: checkedAt), signedIn: false)
        }
        return Usage(quota: AgentQuota(
            id: id, name: name, isAvailable: true,
            remainingPercent: tightest.remainingPercent,
            detail: AgentQuotaParser.describe(windows),
            windows: windows,
            checkedAt: checkedAt
        ), signedIn: true)
    }

    static let sessionPattern = try! NSRegularExpression(pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

    public static func isSessionID(_ text: String) -> Bool {
        sessionPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The subscription name agy reports ("Google AI Pro"), or nil.
    public static func tier(agy: String, timeout: TimeInterval = 40) -> String? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fleetlight-agy-" + UUID().uuidString)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = JSONRPCProcess(executable: agy, arguments: ["--log-file", "/dev/null", "acp"],
                                     currentDirectory: folder, versioned: true)
        var sessionID: String?
        var tier: String?
        do {
            try session.start()
            let deadline = Date().addingTimeInterval(timeout)
            _ = try session.call(id: 1, method: "initialize", params: ["protocolVersion": 1, "clientCapabilities": [String: Any]()],
                                 timeout: max(1, deadline.timeIntervalSinceNow))
            let opened = try session.call(id: 2, method: "session/new", params: ["cwd": folder.path, "mcpServers": [Any]()],
                                          timeout: max(1, deadline.timeIntervalSinceNow))
            let result = opened["result"] as? [String: Any] ?? [:]
            sessionID = result["sessionId"] as? String
            let antigravity = (result["_meta"] as? [String: Any])?["antigravity"] as? [String: Any]
            tier = ((antigravity?["tier"] as? [String: Any])?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let sessionID {
                _ = try? session.call(id: 3, method: "session/close", params: ["sessionId": sessionID], timeout: 5)
            }
        } catch {
            // Whatever was learnt before the failure still counts, and a session that opened is still removed.
        }
        session.stop()
        if let sessionID, isSessionID(sessionID) {
            _ = ShellCapture.run(agy, ["--log-file", "/dev/null", "conversations", "clean", "--yes", sessionID],
                                 timeout: 30, captureOutput: false, environment: AgentEnvironment.environment)
        }
        return tier?.isEmpty == false ? tier : nil
    }
}
