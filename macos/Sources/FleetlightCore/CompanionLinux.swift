import Foundation

// What another Fleetlight (the Linux app, which checks its Linux computers every 15 minutes and installs their
// updates) last found about each computer's system packages and its ChatGPT app, read from its feed.
// This Mac installs nothing on those computers, so while that feed is fresh it shows these readings instead of
// refreshing apt on the same computers itself: two apps refreshing one computer's package lists at once made
// one of them fail on apt's lock, and the Mac's hourly reading went stale between its checks.
// Foundation only, so it is tested on its own.

private func companionNumber(_ value: Any?) -> Int? {
    switch value {
    case let number as Int: return number
    case let number as Double: return number.isFinite ? Int(number) : nil
    case let number as NSNumber: return number.intValue
    default: return nil
    }
}

private func companionText(_ value: Any?) -> String? {
    guard let text = value as? String, !text.isEmpty else { return nil }
    return text
}

public struct CompanionLinuxStatus: Equatable, Sendable {
    /// One computer's system packages, as the other Fleetlight's last check found them.
    public struct Packages: Equatable, Sendable {
        /// "current", "updateAvailable", or "unknown" when that check failed or has not run.
        public let state: String
        public let detail: String
        public let packageManager: String?
        public let availableCount: Int
        public let snapCount: Int
        public let flatpakCount: Int
        public let packages: [String]
        public let restartRequired: Bool
        public let checkedAt: Date?

        public init(state: String, detail: String = "", packageManager: String? = nil, availableCount: Int = 0,
                    snapCount: Int = 0, flatpakCount: Int = 0, packages: [String] = [], restartRequired: Bool = false,
                    checkedAt: Date? = nil) {
            self.state = state
            self.detail = detail
            self.packageManager = packageManager
            self.availableCount = availableCount
            self.snapCount = snapCount
            self.flatpakCount = flatpakCount
            self.packages = packages
            self.restartRequired = restartRequired
            self.checkedAt = checkedAt
        }
    }

    /// One computer's ChatGPT app against its package repository.
    public struct DesktopApp: Equatable, Sendable {
        /// "current", "update-available", "missing" or "unavailable".
        public let state: String
        public let provider: String?
        public let installed: String?
        public let available: String?
        public let checkedAt: Date?

        public init(state: String, provider: String? = nil, installed: String? = nil, available: String? = nil,
                    checkedAt: Date? = nil) {
            self.state = state
            self.provider = provider
            self.installed = installed
            self.available = available
            self.checkedAt = checkedAt
        }
    }

    /// The other Fleetlight publishes every minute; a feed older than this means it has stopped.
    public static let feedMaxAge: TimeInterval = 20 * 60
    /// It checks packages every 15 minutes; a reading this old means its checks stopped for that computer.
    public static let packageMaxAge: TimeInterval = 2 * 3600
    public static let desktopMaxAge: TimeInterval = 3600

    public let source: String?
    public let generatedAt: Date?
    public let packages: [String: Packages]
    public let desktopApps: [String: DesktopApp]

    public init(source: String?, generatedAt: Date?, packages: [String: Packages], desktopApps: [String: DesktopApp]) {
        self.source = source
        self.generatedAt = generatedAt
        self.packages = packages
        self.desktopApps = desktopApps
    }

    public static func parse(feed: [String: Any]) -> CompanionLinuxStatus? {
        let observer = feed["observer"] as? [String: Any]
        var packages: [String: Packages] = [:]
        for value in feed["linuxUpdates"] as? [Any] ?? [] {
            guard let item = value as? [String: Any], let id = companionText(item["hostId"]),
                  let state = companionText(item["state"]) else { continue }
            packages[id] = Packages(
                state: state,
                detail: companionText(item["detail"]) ?? "",
                packageManager: companionText(item["packageManager"]),
                availableCount: max(0, companionNumber(item["availableCount"]) ?? 0),
                snapCount: max(0, companionNumber(item["snapCount"]) ?? 0),
                flatpakCount: max(0, companionNumber(item["flatpakCount"]) ?? 0),
                packages: (item["packages"] as? [Any] ?? []).compactMap { companionText($0) },
                restartRequired: item["restartRequired"] as? Bool ?? false,
                checkedAt: AgentQuotaParser.date(fromISO: item["checkedAt"])
            )
        }
        var desktopApps: [String: DesktopApp] = [:]
        for value in feed["hosts"] as? [Any] ?? [] {
            guard let host = value as? [String: Any], let id = companionText(host["id"]),
                  companionText(host["codexDesktopAppPlatform"]) == "linux",
                  let state = companionText(host["codexDesktopAppState"]) else { continue }
            desktopApps[id] = DesktopApp(
                state: state,
                provider: companionText(host["codexDesktopAppProvider"]),
                installed: companionText(host["codexDesktopAppVersion"]),
                available: companionText(host["codexDesktopAppAvailableVersion"]),
                checkedAt: AgentQuotaParser.date(fromISO: host["codexDesktopAppCheckedAt"])
            )
        }
        guard !packages.isEmpty || !desktopApps.isEmpty else { return nil }
        return CompanionLinuxStatus(
            source: companionText(observer?["name"]) ?? companionText(observer?["id"]),
            generatedAt: AgentQuotaParser.date(fromISO: feed["generatedAt"]),
            packages: packages,
            desktopApps: desktopApps
        )
    }

    /// Whether the feed is recent enough to stand in for this Mac's own checks.
    public func isFresh(now: Date) -> Bool {
        guard let generatedAt else { return false }
        let age = now.timeIntervalSince(generatedAt)
        return age < Self.feedMaxAge && age > -300
    }

    private var checkedBy: String {
        "checked by " + (source.map { $0 + "'s Fleetlight" } ?? "the Linux Fleetlight")
    }

    /// The package snapshot to show for one computer, or nil when the other Fleetlight has nothing usable for it:
    /// never checked, its last check failed, or the reading is too old. Preserve the local distribution and kernel.
    public func packageSnapshot(for hostID: String, previous: LinuxUpdateSnapshot?, now: Date) -> LinuxUpdateSnapshot? {
        guard isFresh(now: now), let reading = packages[hostID], let checkedAt = reading.checkedAt,
              now.timeIntervalSince(checkedAt) < Self.packageMaxAge,
              reading.state == "current" || reading.state == "updateAvailable" else { return nil }
        let available = reading.state == "updateAvailable"
        let snaps = available ? reading.snapCount : 0
        let flatpaks = available ? reading.flatpakCount : 0
        let total = available ? max(1, reading.availableCount) : 0
        let others = max(0, total - snaps - flatpaks)
        let detail: String
        if available {
            let installer = source.map { $0 + "'s Fleetlight" } ?? "The Linux Fleetlight"
            detail = "\(total) update\(total == 1 ? "" : "s") available · \(installer) installs \(total == 1 ? "it" : "them")"
        } else {
            detail = "System packages are current · " + checkedBy
        }
        let manager = previous?.packageManager ?? (reading.packageManager == "omarchy" ? "pacman" : reading.packageManager)
        // A package check can report an outstanding restart even when there are zero updates.
        // Only a live check clears a warning. A delayed feed must not undo a newer verification.
        let pendingRestart = reading.restartRequired && checkedAt > (previous?.restartCheckedAt ?? .distantPast)
            && (-300..<Self.feedMaxAge).contains(now.timeIntervalSince(checkedAt))
        return LinuxUpdateSnapshot(
            state: available ? .updateAvailable : .current,
            distribution: previous?.distribution,
            kernelVersion: previous?.kernelVersion,
            packageManager: manager,
            packageUpdateCount: others,
            securityUpdateCount: 0,
            snapUpdateCount: snaps,
            flatpakUpdateCount: flatpaks,
            availablePackages: available ? reading.packages.map { LinuxPackageUpdate(name: $0) } : [],
            rebootRequired: pendingRestart || previous?.rebootRequired == true,
            restartCheckedAt: pendingRestart ? checkedAt : previous?.restartCheckedAt,
            checkedAt: checkedAt,
            detail: detail
        )
    }

    /// The ChatGPT release check for one Linux computer, or nil when the other Fleetlight has no usable reading.
    public func desktopOutcome(for hostID: String, now: Date) -> CodexDesktopAppReleaseCheckOutcome? {
        guard isFresh(now: now), let reading = desktopApps[hostID], let checkedAt = reading.checkedAt,
              now.timeIntervalSince(checkedAt) < Self.desktopMaxAge,
              let provider = reading.provider.flatMap(CodexDesktopAppUpdateProvider.init(rawValue:)),
              provider.isLinuxPackageProvider else { return nil }
        let status: CodexDesktopAppReleaseCheckStatus
        switch reading.state {
        case "current": status = .current
        case "update-available": status = .updateAvailable
        case "missing": status = .missing
        default: return nil
        }
        return CodexDesktopAppReleaseCheckOutcome(
            status: status,
            platform: .linux,
            provider: provider,
            installedVersion: reading.installed,
            availableVersion: reading.available,
            checkedAt: checkedAt,
            detail: "Repository " + checkedBy
        )
    }
}
