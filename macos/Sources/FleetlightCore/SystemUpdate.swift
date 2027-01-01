import Foundation

/// A computer's operating system release and what is waiting to be installed on it.
///
/// Fleetlight for Linux 0.17 publishes one per computer as `systemUpdate`, Macs included: it asks each Mac's
/// Software Update hourly. This Mac reads it from that feed, falls back to its own readings, and republishes it
/// in its own feed for the phones. `state` is current, available, restart, blocked or unknown; `automatic` says
/// whether something installs it without anyone (Fleetlight for Linux packages, macOS itself for a Mac set to
/// install macOS updates automatically).
public struct SystemUpdateInfo: Codable, Equatable, Sendable {
    public var release: String?
    public var state: String
    public var automatic: Bool?
    public var installer: String?
    public var count: Int?
    public var newRelease: String?
    public var items: [String]?
    public var restartRequired: Bool?
    public var summary: String
    public var detail: String?
    public var checkedAt: Date?

    public init(
        release: String?,
        state: String,
        automatic: Bool? = nil,
        installer: String? = nil,
        count: Int? = nil,
        newRelease: String? = nil,
        items: [String]? = nil,
        restartRequired: Bool? = nil,
        summary: String,
        detail: String? = nil,
        checkedAt: Date? = nil
    ) {
        self.release = release
        self.state = state
        self.automatic = automatic
        self.installer = installer
        self.count = count
        self.newRelease = newRelease
        self.items = items
        self.restartRequired = restartRequired
        self.summary = summary
        self.detail = detail
        self.checkedAt = checkedAt
    }

    public static let states: Set<String> = ["current", "available", "restart", "blocked", "unknown"]

    public static func parse(_ value: Any?) -> SystemUpdateInfo? {
        guard let item = value as? [String: Any], let state = text(item["state"]), states.contains(state) else { return nil }
        let items = (item["items"] as? [Any])?.compactMap { text($0) }
        return SystemUpdateInfo(
            release: text(item["release"]),
            state: state,
            automatic: item["automatic"] as? Bool,
            installer: text(item["installer"]),
            count: (item["count"] as? NSNumber)?.intValue,
            newRelease: text(item["newRelease"]),
            items: items?.isEmpty == false ? items : nil,
            restartRequired: item["restartRequired"] as? Bool,
            summary: text(item["summary"]) ?? defaultSummary(state),
            detail: text(item["detail"]),
            checkedAt: AgentQuotaParser.date(fromISO: item["checkedAt"])
        )
    }

    /// The Software table's tone: current, ready (installs by itself), stuck (needs someone) or unknown.
    public var tone: String {
        switch state {
        case "current": "current"
        case "available": automatic == true ? "ready" : "stuck"
        case "restart": "ready"
        case "blocked": "stuck"
        default: "unknown"
        }
    }

    /// Short text for a table cell.
    public var cellText: String {
        switch state {
        case "current": "Current"
        case "available": newRelease ?? count.map { $0 == 1 ? "1 update" : "\($0) updates" } ?? "Updates"
        case "restart": "Restart"
        case "blocked": "Blocked"
        default: "…"
        }
    }

    public var needsInstall: Bool { ["available", "restart", "blocked"].contains(state) }

    /// This Mac's own Software Update reading for another Mac, used when no Linux feed has one.
    public static func mac(release: String?, status: MacSoftwareUpdateStatus?, checkedAt: Date?) -> SystemUpdateInfo? {
        guard let status else { return nil }
        switch status {
        case .checking:
            return nil
        case .current:
            return SystemUpdateInfo(release: release, state: "current", summary: "Up to date",
                                    detail: (release.map { $0 + " · " } ?? "") + "Software Update has nothing to install",
                                    checkedAt: checkedAt)
        case let .available(labels):
            let what = labels.count == 1 ? "1 update" : "\(labels.count) updates"
            return SystemUpdateInfo(release: release, state: "available", count: labels.count,
                                    items: Array(labels.prefix(8)), summary: what + " in Software Update",
                                    detail: labels.prefix(3).joined(separator: ", "), checkedAt: checkedAt)
        case let .failed(reason):
            return SystemUpdateInfo(release: release, state: "unknown", summary: "Check failed", detail: reason, checkedAt: checkedAt)
        }
    }

    /// This Mac's own Linux package reading, used when no Linux feed has one.
    public static func linux(release: String?, snapshot: LinuxUpdateSnapshot, restartRequired: Bool) -> SystemUpdateInfo? {
        switch snapshot.state {
        case .current where restartRequired:
            return SystemUpdateInfo(release: release, state: "restart", automatic: false, restartRequired: true,
                                    summary: "Restart to finish updating", detail: snapshot.detail, checkedAt: snapshot.checkedAt)
        case .current:
            return SystemUpdateInfo(release: release, state: "current", summary: "Up to date", detail: snapshot.detail,
                                    checkedAt: snapshot.checkedAt)
        case .updateAvailable:
            let count = snapshot.totalUpdateCount
            return SystemUpdateInfo(release: release, state: "available", count: count > 0 ? count : nil,
                                    restartRequired: restartRequired ? true : nil,
                                    summary: (count == 1 ? "1 update" : "\(count) updates") + " ready",
                                    detail: snapshot.detail, checkedAt: snapshot.checkedAt)
        case .failed, .notChecked:
            return SystemUpdateInfo(release: release, state: "unknown",
                                    summary: snapshot.state == .failed ? "Check failed" : "Not checked yet",
                                    detail: snapshot.detail.isEmpty ? nil : snapshot.detail, checkedAt: snapshot.checkedAt)
        case .checking, .offline, .unsupported:
            return nil
        }
    }

    private static func defaultSummary(_ state: String) -> String {
        switch state {
        case "current": "Up to date"
        case "available": "Updates available"
        case "restart": "Restart to finish updating"
        case "blocked": "Cannot be updated"
        default: "Not checked yet"
        }
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
