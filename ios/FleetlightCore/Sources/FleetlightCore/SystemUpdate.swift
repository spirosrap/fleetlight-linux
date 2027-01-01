import Foundation

// MARK: - A computer's operating system

/// How a computer's system update is drawn: current (nothing to install), ready (on its way, or a restart finishes it),
/// needsYou (waiting for someone, or nothing can install it) and unknown (not checked, or the check failed).
public enum SystemUpdateTone: String, Sendable, Equatable {
    case current, ready, needsYou, unknown
}

/// The operating system release a computer runs and whether it has something to install (Fleetlight for Linux 0.17
/// and Fleetlight for Mac 5.7 or newer). [state] is "current", "available", "restart", "blocked" or "unknown".
public struct SystemUpdate: Decodable, Equatable, Sendable {
    public static let states: Set<String> = ["current", "available", "restart", "blocked", "unknown"]

    /// The release the computer runs, such as "macOS 27.3" or "Omarchy 4.6.1".
    public var release: String?
    public var state: String
    /// Something installs it without anyone: Fleetlight for Linux, or macOS itself. Only meaningful while available.
    public var automatic: Bool
    /// Who installs it when automatic: "macOS" or "Fleetlight".
    public var installer: String?
    /// Updates waiting: packages on Linux, Software Update items on a Mac.
    public var count: Int?
    /// A new release among the waiting updates, when known.
    public var newRelease: String?
    public var items: [String]
    /// On a Mac, installing it restarts the Mac; on Linux, the computer needs a restart.
    public var restartRequired: Bool
    public var summary: String
    public var detail: String?
    public var checkedAt: Date?

    public init(release: String? = nil, state: String, automatic: Bool = false, installer: String? = nil, count: Int? = nil,
                newRelease: String? = nil, items: [String] = [], restartRequired: Bool = false, summary: String? = nil,
                detail: String? = nil, checkedAt: Date? = nil) {
        let known = state.trimmingCharacters(in: .whitespaces).lowercased()
        self.state = Self.states.contains(known) ? known : "unknown"
        self.release = release.flatMap(Self.text)
        self.automatic = automatic
        self.installer = installer.flatMap(Self.text)
        self.count = count.flatMap { $0 > 0 ? $0 : nil }
        self.newRelease = newRelease.flatMap(Self.text)
        self.items = items.compactMap(Self.text)
        self.restartRequired = restartRequired
        self.detail = detail.flatMap(Self.text)
        self.checkedAt = checkedAt
        self.summary = ""
        self.summary = summary.flatMap(Self.text) ?? fallbackSummary
    }

    enum Keys: String, CodingKey {
        case release, state, automatic, installer, count, newRelease, items, restartRequired, summary, detail, checkedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(release: c.value(.release), state: c.value(.state) ?? "unknown", automatic: c.value(.automatic) ?? false,
                  installer: c.value(.installer), count: c.value(.count), newRelease: c.value(.newRelease), items: c.list(.items),
                  restartRequired: c.value(.restartRequired) ?? false, summary: c.value(.summary), detail: c.value(.detail),
                  checkedAt: c.date(.checkedAt))
    }

    private static func text(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The summary an observer would have sent, for one that left it out.
    private var fallbackSummary: String {
        switch state {
        case "current": return "Up to date"
        case "available": return automatic ? "\(label) ready" : "\(label) waiting"
        case "restart": return "Restart to finish updating"
        case "blocked": return "Cannot be updated"
        default: return "Not checked yet"
        }
    }

    /// Something to install or to finish installing: updates waiting, a restart, or an install that cannot update.
    public var needsInstall: Bool { ["available", "restart", "blocked"].contains(state) }

    public var tone: SystemUpdateTone {
        switch state {
        case "current": return .current
        case "available": return automatic ? .ready : .needsYou
        case "restart": return .ready
        case "blocked": return .needsYou
        default: return .unknown
        }
    }

    /// What is waiting, in a word or two: the new release or "2 updates", "Up to date", "Restart" or "Blocked";
    /// the observer's summary when the state is not known.
    public var label: String {
        switch state {
        case "current": return "Up to date"
        case "available": return newRelease ?? count.map { $0 == 1 ? "1 update" : "\($0) updates" } ?? "Updates"
        case "restart": return "Restart"
        case "blocked": return "Blocked"
        default: return summary
        }
    }

    /// The state for a list row: "Up to date", "Omarchy 4.7.0 ready", "macOS 27.3.1 needs you", "Restart to finish",
    /// "Cannot be updated"; the observer's summary when the state is not known.
    public var status: String {
        switch state {
        case "current": return "Up to date"
        case "available":
            if automatic { return "\(label) ready" }
            let several = newRelease == nil && count != 1
            return "\(label) \(several ? "need" : "needs") you"
        case "restart": return "Restart to finish"
        case "blocked": return "Cannot be updated"
        default: return summary
        }
    }

    /// Who installs it: "macOS installs it", "Fleetlight installs it", "Installs automatically", "You install it in
    /// Software Update"; nil when there is nothing to install.
    public func installerLine(mac: Bool) -> String? {
        switch state {
        case "available":
            if automatic { return installer.map { "\($0) installs it" } ?? "Installs automatically" }
            return mac ? "You install it in Software Update" : "You install it"
        case "restart": return "A restart finishes it"
        case "blocked": return "Nothing can install it now"
        default: return nil
        }
    }

    /// One more line for a list of computers: why, when it cannot be updated or is not known; who installs it otherwise.
    public func note(mac: Bool) -> String? {
        if state == "blocked" || state == "unknown" { return detail ?? installerLine(mac: mac) }
        return installerLine(mac: mac)
    }

    /// "Installing it restarts the Mac" or "Restart needed"; nil when no restart is due or the state already says so.
    public func restartLine(mac: Bool) -> String? {
        guard restartRequired, state != "restart" else { return nil }
        return mac && state == "available" ? "Installing it restarts the Mac" : "Restart needed"
    }
}

extension FleetHost {
    /// The release the computer runs: the system update's when there is one, otherwise the operating system as given.
    public var systemRelease: String? { systemUpdate?.release ?? operatingSystem }

    /// Updates waiting for the operating system, a restart to finish them, or an install that cannot update.
    public var needsSystemInstall: Bool { systemUpdate?.needsInstall ?? false }

    /// "macOS 27.3 · Up to date", for the fleet list; nil without a system update.
    public var systemLine: String? {
        guard let update = systemUpdate else { return nil }
        return [systemRelease, update.status].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - The fleet's operating systems

public enum SystemUpdates {
    /// The computers with a system update, the ones with something to install first: those that need someone, then
    /// restarts, then installs on their way, then the ones not known and those up to date, in the observer's order within.
    public static func ordered(_ hosts: [FleetHost]) -> [FleetHost] {
        func rank(_ update: SystemUpdate) -> Int {
            switch (update.state, update.tone) {
            case (_, .needsYou): return 0
            case ("restart", _): return 1
            case (_, .ready): return 2
            case (_, .unknown): return 3
            default: return 4
            }
        }
        let listed = hosts.enumerated().compactMap { item in item.element.systemUpdate.map { (item.offset, item.element, rank($0)) } }
        return listed.sorted { $0.2 == $1.2 ? $0.0 < $1.0 : $0.2 < $1.2 }.map(\.1)
    }

    /// "All computers up to date", "2 computers need a system install"; nil when no computer reports its system.
    public static func headline(_ hosts: [FleetHost]) -> String? {
        let updates = hosts.compactMap(\.systemUpdate)
        guard !updates.isEmpty else { return nil }
        let pending = updates.filter(\.needsInstall).count
        if pending > 0 { return pending == 1 ? "1 computer needs a system install" : "\(pending) computers need a system install" }
        let current = updates.filter { $0.state == "current" }.count
        if current == updates.count { return updates.count == 1 ? "Up to date" : "All computers up to date" }
        return current == 0 ? "Not known yet" : "Nothing to install"
    }

    /// "1 installs itself · 1 needs you · 2 up to date"; nil when the headline says it all.
    public static func breakdown(_ hosts: [FleetHost]) -> String? {
        let updates = hosts.compactMap(\.systemUpdate)
        let itself = updates.filter { $0.state == "available" && $0.automatic }.count
        let restart = updates.filter { $0.state == "restart" }.count
        let you = updates.filter { $0.tone == .needsYou }.count
        let current = updates.filter { $0.state == "current" }.count
        let unknown = updates.filter { $0.tone == .unknown }.count
        // Every computer up to date, or every one not known: the headline says so already.
        let kinds = [itself, restart, you, current, unknown].filter { $0 > 0 }.count
        guard itself + restart + you > 0 || kinds > 1 else { return nil }
        var parts: [String] = []
        if itself > 0 { parts.append(itself == 1 ? "1 installs itself" : "\(itself) install themselves") }
        if restart > 0 { parts.append(restart == 1 ? "1 needs a restart" : "\(restart) need a restart") }
        if you > 0 { parts.append(you == 1 ? "1 needs you" : "\(you) need you") }
        if current > 0 { parts.append("\(current) up to date") }
        if unknown > 0 { parts.append("\(unknown) unknown") }
        return parts.joined(separator: " · ")
    }

    /// The fleet's tone: needsYou when any computer waits for someone, ready while installs are on their way,
    /// current when every computer is up to date, unknown otherwise.
    public static func tone(_ hosts: [FleetHost]) -> SystemUpdateTone {
        let updates = hosts.compactMap(\.systemUpdate)
        if updates.contains(where: { $0.tone == .needsYou }) { return .needsYou }
        if updates.contains(where: \.needsInstall) { return .ready }
        if updates.isEmpty || updates.contains(where: { $0.tone == .unknown }) { return .unknown }
        return .current
    }
}
