import Foundation

/// A local receipt for a specific update on a specific boot. The catalogue's
/// "Action: restart" describes a future requirement, never a completed install.
public struct MacUpdateStage: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case downloading, installing, prepared, restart, failed
    }
    public let boot: UUID
    public let source: String
    public let label: String
    public let phase: Phase
    public let timestamp: Double

    public init(boot: UUID, source: String, label: String, phase: Phase, timestamp: Double = Date().timeIntervalSince1970) {
        self.boot = boot
        self.source = source
        self.label = label
        self.phase = phase
        self.timestamp = timestamp
    }

    public var version: String { String(label.dropFirst(6).prefix { $0 != "-" }) }
    public var title: String { "macOS \(version)" }
    public var working: Bool { phase == .downloading || phase == .installing }
    public var summary: String {
        switch phase {
        case .downloading: "Preparing \(title)…"
        case .installing: "Installing \(title)…"
        case .prepared: "\(title) downloaded"
        case .restart: "Restart to finish \(title)"
        case .failed: "\(title) needs attention"
        }
    }
    public var detail: String {
        switch phase {
        case .downloading: "Downloading and preparing the update in the background."
        case .installing: "Fleetlight will wait for you to approve the restart."
        case .prepared: "Apple may ask for your password on the selected Mac before it can restart."
        case .restart: "Installation succeeded. Save your work before restarting."
        case .failed: "Fleetlight couldn’t verify preparation. Check Software Update or try again."
        }
    }

    public func systemUpdate(checkedAt: Date) -> SystemUpdateInfo {
        SystemUpdateInfo(release: "macOS " + source, state: phase == .restart ? "restart" : "available",
                         automatic: working, installer: "macOS", count: 1, newRelease: title,
                         items: [title], restartRequired: phase == .restart, summary: summary, detail: detail,
                         checkedAt: checkedAt)
    }

    public static func eligible(_ label: String, from source: String) -> Bool {
        guard label.range(of: #"^macOS [0-9]+\.[0-9]+(\.[0-9]+)?-[0-9]+[A-Z][0-9]+\z"#, options: .regularExpression) != nil,
              source.range(of: #"^[0-9]+\.[0-9]+(\.[0-9]+)?\z"#, options: .regularExpression) != nil else { return false }
        let version = String(label.dropFirst(6).prefix { $0 != "-" })
        return source.split(separator: ".").first == version.split(separator: ".").first
            && version.compare(source, options: .numeric) == .orderedDescending
    }

    public static func candidate(in output: String, from source: String) -> String? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        for (line, description) in zip(lines, lines.dropFirst()) where line.hasPrefix("* Label: ") {
            let label = String(line.dropFirst(9))
            let fields = description.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard eligible(label, from: source), fields.contains("Recommended: YES"),
                  fields.contains("Action: restart"), fields.contains("Title: " + String(label.prefix { $0 != "-" })) else { continue }
            return label
        }
        return nil
    }

    public func matches(boot: UUID, source: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        self.boot == boot && self.source == source && Self.eligible(label, from: source)
            && (-60...(working ? 14_400.0 : 604_800.0)).contains(now - timestamp)
    }

    /// Some successful downloads end with only a percentage. Apple's verified
    /// snapshot can confirm the payload, but cannot authorize a restart.
    public struct PreparedUpdate: Sendable {
        public let label: String

        private struct Record: Decodable {
            struct Asset: Decodable {
                let OSVersion: String
                let Build: String
            }
            let bootedBuild: String
            let asset: Asset
            let minor: Bool
            let verified: Bool
            let snapshot: String

            enum CodingKeys: String, CodingKey {
                case bootedBuild = "BootedOSVersion"
                case asset = "update-asset-attributes"
                case minor = "is-minor-os-update"
                case verified = "system-volume-verify-done"
                case snapshot = "verified-snapshot"
            }
        }

        public init?(record: Data, runningBuild: String) {
            guard !runningBuild.isEmpty,
                  let update = try? PropertyListDecoder().decode(Record.self, from: record),
                  update.bootedBuild == runningBuild, update.minor, update.verified,
                  update.snapshot.range(of: #"^com\.apple\.os\.update-[0-9A-Fa-f]+\z"#, options: .regularExpression) != nil,
                  update.asset.Build != runningBuild else { return nil }
            label = "macOS \(update.asset.OSVersion)-\(update.asset.Build)"
        }

        public static func local() -> Self? {
            struct Version: Decodable { let ProductBuildVersion: String }
            let system = URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist")
            let update = URL(fileURLWithPath: "/System/Volumes/Update/Update.plist")
            guard let versionData = try? Data(contentsOf: system),
                  let version = try? PropertyListDecoder().decode(Version.self, from: versionData),
                  let record = try? Data(contentsOf: update) else { return nil }
            return Self(record: record, runningBuild: version.ProductBuildVersion)
        }
    }

    public static func downloaded(_ result: CommandResult, label: String, prepared: PreparedUpdate? = nil) -> Bool {
        guard result.exitCode == 0, !result.timedOut, !result.outputTruncated else { return false }
        let output = result.stdout + "\n" + result.stderr
        let lower = output.lowercased()
        let failures = ["failed", "error:", "cancelled", "canceled", "no such update",
                        "no updates are available", "no new software available"]
        guard !failures.contains(where: lower.contains) else { return false }
        let confirmations = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("Downloaded ") || $0.hasPrefix("Downloaded:") }
        guard !confirmations.isEmpty else { return prepared?.label == label }
        let title = label.prefix { $0 != "-" }
        return confirmations.allSatisfy { $0 == "Downloaded \(title)" || $0 == "Downloaded: \(title)" }
    }

    /// Only called after a successful download. Authorization or a request to
    /// reissue the command with --restart is a handoff to Apple's own UI.
    public static func afterInstall(_ result: CommandResult) -> Phase {
        let output = (result.stdout + "\n" + result.stderr).lowercased()
        guard !result.timedOut, !result.outputTruncated else { return .failed }
        if ["authenticate", "authorization", "--restart", "system settings", "system preferences"].contains(where: output.contains) {
            return .prepared
        }
        guard result.exitCode == 0, !output.contains("failed"), !output.contains("no such update") else {
            return output.contains("password:") ? .prepared : .failed
        }
        if output.contains("please restart your computer") || output.contains("please restart your mac")
            || output.contains("restart is required to complete") { return .restart }
        return .prepared
    }
}
