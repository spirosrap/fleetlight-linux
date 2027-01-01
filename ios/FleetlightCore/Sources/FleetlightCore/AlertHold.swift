import Foundation

// MARK: - Alerts that wait

// Fleetlight for Linux 0.18 and Fleetlight for Mac 5.9 hold a new problem back until it has lasted the feed's
// alertHoldSeconds. Until then it is "settling" on its computer, a computer that cannot be reached is "retrying" from
// its last good check, and a problem that clears in time becomes a quiet "brief" event. None of them is a problem
// yet: they never alert and never count as one. A feed without them reads as before.

/// A problem the latest check saw that has not lasted the alert hold yet.
public struct SettlingProblem: Decodable, Equatable, Hashable, Sendable {
    public var title: String
    /// When the problem was first seen.
    public var since: Date?

    public init(title: String, since: Date? = nil) {
        self.title = title
        self.since = since
    }

    enum Keys: String, CodingKey { case title, since }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let title = (c.value(.title) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .title, in: c, debugDescription: "A settling problem needs a title")
        }
        self.title = title
        since = c.date(.since)
    }

    /// How long it has been seen by [now]: "seen for 2 min"; nil when the feed does not say since when.
    public func seenFor(at now: Date) -> String? {
        since.map { "seen for " + Wording.span(now.timeIntervalSince($0)) }
    }
}

/// A computer the latest checks could not reach, for less than the alert hold. Only "retrying" exists; a state this
/// app does not know is read as no reachability at all.
public struct HostReachability: Decodable, Equatable, Sendable {
    public enum State: String, Sendable { case retrying }

    public var state: State
    /// When the first failed check happened.
    public var since: Date?
    /// Why it failed, such as "SSH connection unavailable".
    public var detail: String?

    public init(state: State, since: Date? = nil, detail: String? = nil) {
        self.state = state
        self.since = since
        self.detail = detail
    }

    enum Keys: String, CodingKey { case state, since, detail }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let raw = (c.value(.state) as String?)?.trimmingCharacters(in: .whitespaces).lowercased(),
              let state = State(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "Not a reachability state")
        }
        self.state = state
        since = c.date(.since)
        detail = (c.value(.detail) as String?).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
}

extension FleetHost {
    /// Not reached by the latest checks, but not offline yet: the entry is its last good check and keeps its tone.
    public var retrying: Bool { reachability?.state == .retrying && state.reachable }

    /// "Retrying connection · since 18:20" in local time; nil unless retrying.
    public func retryingLine(calendar: Calendar = .current) -> String? {
        guard retrying else { return nil }
        return "Retrying connection" + (reachability?.since.map { " · since " + Wording.clock($0, calendar: calendar) } ?? "")
    }

    /// "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min · 1 more", for the fleet list; nil when
    /// nothing is settling. [now] is the time of the check, the feed's generatedAt.
    public func watchingLine(at now: Date) -> String? {
        guard let first = settling.first else { return nil }
        var parts = ["Watching: " + first.title]
        if let since = first.since { parts.append("for " + Wording.span(now.timeIntervalSince(since))) }
        if settling.count > 1 { parts.append("\(settling.count - 1) more") }
        return parts.joined(separator: " · ")
    }
}

extension MobileFeed {
    /// "Fleetlight alerts once a problem lasts 5 min."; nil when the observer alerts right away or does not say.
    public var holdSentence: String? {
        guard let hold = alertHoldSeconds, hold > 0 else { return nil }
        return "Fleetlight alerts once a problem lasts \(Wording.span(TimeInterval(hold)))."
    }

    /// For the alerts settings: "Alerts wait 5 min before notifying (set in Fleetlight on Desk)" or "Alerts notify
    /// right away"; nil from an observer that does not hold alerts back.
    public var alertHoldLine: String? {
        guard let hold = alertHoldSeconds else { return nil }
        if hold == 0 { return "Alerts notify right away" }
        return "Alerts wait \(Wording.span(TimeInterval(hold))) before notifying (set in Fleetlight on \(observer.name))"
    }
}

extension FleetIncident {
    /// A problem that cleared before it alerted: neither a problem nor a recovery, shown muted and never counted.
    public var isBrief: Bool { kind.lowercased() == "brief" }
}

extension Wording {
    /// "under a minute", "1 min", "12 min", "1 h 5 min": how long a problem has lasted.
    public static func span(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "under a minute" : duration(seconds)
    }
}
