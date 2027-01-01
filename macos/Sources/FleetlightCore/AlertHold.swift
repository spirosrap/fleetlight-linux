import Foundation

/// How long a problem must last before it alerts. Blips that clear on their own (a dropped connection,
/// a service restarting) are kept quietly instead. The same rule as Fleetlight for Linux 0.18.
public enum AlertHoldSetting {
    public static let choices: [Int] = [0, 60, 180, 300, 600, 900]
    public static let defaultSeconds = 300
    public static let defaultsKey = "alertHoldSeconds"

    public static func normalized(_ value: Int?) -> Int {
        guard let value, choices.contains(value) else { return defaultSeconds }
        return value
    }

    public static func label(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Right away"
        case 60: "1 minute"
        default: "\(seconds / 60) minutes"
        }
    }
}

/// A problem the latest check saw. `key` identifies it across checks ("unreachable", "disk", "service:ssh");
/// `line` says it in words and may change from check to check (a figure moving).
public struct AlertProblem: Equatable, Sendable {
    public let key: String
    public let line: String

    public init(key: String, line: String) {
        self.key = key
        self.line = line
    }

    /// What alerts watch on one machine: being unreachable, a nearly full root disk, services needing attention.
    public static func problems(for snapshot: HostSnapshot) -> [AlertProblem] {
        switch snapshot.state {
        case .unreachable:
            return [AlertProblem(key: unreachableKey, line: snapshot.detail.isEmpty ? "SSH connection unavailable" : snapshot.detail)]
        case .online:
            var result: [AlertProblem] = []
            if let disk = snapshot.diskPercent, disk >= 90 {
                result.append(AlertProblem(key: diskKey, line: "Root disk is \(disk)% used"))
            }
            for service in snapshot.services where service.state.needsAttention {
                result.append(AlertProblem(key: serviceKey(service.kind.rawValue),
                                           line: "\(service.kind.displayName): \(service.detail)"))
            }
            return result
        default:
            return []
        }
    }

    public static let unreachableKey = "unreachable"
    public static let diskKey = "disk"
    public static func serviceKey(_ kind: String) -> String { "service:" + kind }
}

/// A problem seen but not alerting yet, or (for `confirmed`) one that alerts.
public struct HeldProblem: Equatable, Sendable {
    public let key: String
    public let line: String
    public let since: Date

    public init(key: String, line: String, since: Date) {
        self.key = key
        self.line = line
        self.since = since
    }
}

/// A problem that cleared before it alerted.
public struct BriefProblem: Equatable, Sendable {
    public let key: String
    public let line: String
    public let since: Date
    public let until: Date

    public var isUnreachable: Bool { key == AlertProblem.unreachableKey }
    public var title: String { isUnreachable ? "Briefly unreachable" : line }
    public var detail: String { AlertHoldWording.briefDetail(lasted: until.timeIntervalSince(since), unreachable: isUnreachable) }
}

public struct AlertHoldOutcome: Equatable, Sendable {
    /// Problems that reached the delay at this check: alert now.
    public var newlyConfirmed: [HeldProblem] = []
    /// Problems that alerted earlier and are gone now: say they recovered.
    public var clearedConfirmed: [HeldProblem] = []
    /// Problems still inside the delay.
    public var settling: [HeldProblem] = []
    /// Problems that cleared before they alerted.
    public var brief: [BriefProblem] = []
    /// Every problem that alerts now, newly or not.
    public var confirmed: [HeldProblem] = []

    public init() {}
}

/// Holds each machine's new problems back until they have lasted `holdSeconds`.
///
/// The first check of a machine confirms whatever it finds: none of it is new. While a machine cannot be reached
/// (`partial`), the problems it had stay as they were, since nothing is known about them.
public struct AlertHoldTracker: Sendable {
    public var holdSeconds: Int
    private var hosts: [String: [String: Entry]] = [:]

    private struct Entry: Sendable {
        var line: String
        var since: Date
        var confirmed: Bool
    }

    public init(holdSeconds: Int = AlertHoldSetting.defaultSeconds) {
        self.holdSeconds = holdSeconds
    }

    public mutating func observe(hostID: String, problems: [AlertProblem], now: Date, partial: Bool = false) -> AlertHoldOutcome {
        let first = hosts[hostID] == nil
        let known = hosts[hostID] ?? [:]
        var outcome = AlertHoldOutcome()
        var current: [String: Entry] = partial ? known : [:]
        for problem in problems {
            let before = known[problem.key]
            let since = before?.since ?? (first ? now.addingTimeInterval(-Double(holdSeconds)) : now)
            let wasConfirmed = before?.confirmed ?? false
            let confirmed = wasConfirmed || first || now.timeIntervalSince(since) >= Double(holdSeconds)
            current[problem.key] = Entry(line: problem.line, since: since, confirmed: confirmed)
            let held = HeldProblem(key: problem.key, line: problem.line, since: since)
            if confirmed {
                outcome.confirmed.append(held)
                if !wasConfirmed && !first { outcome.newlyConfirmed.append(held) }
            } else {
                outcome.settling.append(held)
            }
        }
        if !partial {
            for (key, entry) in known where current[key] == nil {
                if entry.confirmed {
                    outcome.clearedConfirmed.append(HeldProblem(key: key, line: entry.line, since: entry.since))
                } else {
                    outcome.brief.append(BriefProblem(key: key, line: entry.line, since: entry.since, until: now))
                }
            }
        }
        hosts[hostID] = current
        outcome.settling.sort { $0.since < $1.since }
        outcome.brief.sort { $0.since < $1.since }
        return outcome
    }

    /// Keys of a machine's problems still inside the delay.
    public func settlingKeys(hostID: String) -> Set<String> {
        Set((hosts[hostID] ?? [:]).filter { !$0.value.confirmed }.keys)
    }

    public func settling(hostID: String) -> [HeldProblem] {
        (hosts[hostID] ?? [:]).filter { !$0.value.confirmed }
            .map { HeldProblem(key: $0.key, line: $0.value.line, since: $0.value.since) }
            .sorted { $0.since < $1.since }
    }

    public mutating func forget(keeping hostIDs: Set<String>) {
        hosts = hosts.filter { hostIDs.contains($0.key) }
    }
}

/// The words every Fleetlight uses for problems that are not alerting yet.
public enum AlertHoldWording {
    public static func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        if seconds < 60 { return "under a minute" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    public static func sentence(holdSeconds: Int) -> String? {
        holdSeconds > 0 ? "Fleetlight alerts once a problem lasts \(duration(TimeInterval(holdSeconds)))." : nil
    }

    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public static func retrying(since: Date, timeZone: TimeZone = .current) -> String {
        "Retrying connection · since " + clock(since, timeZone: timeZone)
    }

    /// One muted line for a machine with problems not alerting yet, or nil.
    public static func watching(_ settling: [HeldProblem], now: Date) -> String? {
        let shown = settling.filter { $0.key != AlertProblem.unreachableKey }
        guard let first = shown.min(by: { $0.since < $1.since }) else { return nil }
        let more = shown.count > 1 ? " · \(shown.count - 1) more" : ""
        return "Watching: \(first.line) · for \(duration(now.timeIntervalSince(first.since)))" + more
    }

    public static func briefDetail(lasted: TimeInterval, unreachable: Bool) -> String {
        let head = unreachable
            ? (lasted < 60 ? "Back within a minute" : "Back after " + duration(lasted))
            : (lasted < 60 ? "Cleared within a minute" : "Cleared after " + duration(lasted))
        return head + ", before it alerted"
    }
}
