import Foundation

// MARK: - Reading a feed

public enum FeedError: Error, Equatable, LocalizedError {
    case unsupportedSchema(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version): return "The observer publishes feed version \(version), which this app does not read"
        case .unreadable: return "The observer's answer is not a Fleetlight feed"
        }
    }
}

public enum FeedReader {
    public static func parse(_ data: Data) throws -> MobileFeed {
        let feed: MobileFeed
        do {
            feed = try JSONDecoder().decode(MobileFeed.self, from: data)
        } catch {
            throw FeedError.unreadable
        }
        guard feed.schemaVersion == 1 else { throw FeedError.unsupportedSchema(feed.schemaVersion) }
        return feed
    }
}

// MARK: - Endpoints

public enum Endpoints {
    public static let maximum = 4

    /// A feed address must be HTTPS, without credentials or a fragment, so nothing private travels in the clear.
    public static func validate(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil, parts.fragment == nil,
              let url = parts.url else { return nil }
        return url
    }

    /// The addresses a `fleetlight://configure?endpoint=…` link proposes; nil when it is not such a link.
    public static func proposed(by link: URL) -> [URL]? {
        guard link.scheme?.lowercased() == "fleetlight", link.host?.lowercased() == "configure",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let found = items.filter { $0.name == "endpoint" }.compactMap { $0.value.flatMap(validate) }
        var unique: [URL] = []
        for url in found where !unique.contains(url) { unique.append(url) }
        return unique.isEmpty ? nil : Array(unique.prefix(maximum))
    }
}

// MARK: - Choosing an observer

/// One endpoint's answer at one refresh.
public struct ObserverAnswer: Sendable {
    public var endpoint: String
    public var feed: MobileFeed
    public init(endpoint: String, feed: MobileFeed) {
        self.endpoint = endpoint
        self.feed = feed
    }
}

public enum ObserverChoice {
    /// An observer stays on screen until it stops answering or falls this far behind the newest one.
    public static let patience: TimeInterval = 150

    /// The answer to show: the one already shown while it keeps up, otherwise the newest.
    public static func choose(current: String?, answers: [ObserverAnswer]) -> ObserverAnswer? {
        guard let newest = answers.max(by: { $0.feed.generatedAt < $1.feed.generatedAt }) else { return nil }
        if let current, let kept = answers.first(where: { $0.endpoint == current }),
           newest.feed.generatedAt.timeIntervalSince(kept.feed.generatedAt) <= patience {
            return kept
        }
        return newest
    }
}

// MARK: - Alerts

/// What is wrong with one computer right now. [keys] identify the problems; [lines] say them.
public struct HostProblems: Sendable, Equatable {
    public var hostId: String
    public var hostName: String
    public var keys: Set<String>
    public var lines: [String]
}

public struct AlertNotice: Sendable, Equatable {
    public var hostId: String
    public var hostName: String
    public var lines: [String]
}

/// One check's outcome: notifications to post, computers whose notification goes away, and the problems to remember.
public struct AlertDecision: Sendable, Equatable {
    public var post: [AlertNotice] = []
    public var cancel: [String] = []
    public var remember: [String: Set<String>]?
}

public enum AlertPolicy {
    /// A feed older than this says nothing about the fleet now, so a check that gets one changes nothing.
    public static let maximumFeedAge: TimeInterval = 600
    static let maximumLines = 3

    /// A problem's identity: its wording without numbers, so "Disk 91% full" and "Disk 92% full" are one problem.
    public static func key(_ line: String) -> String {
        line.replacingOccurrences(of: "[0-9]+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// What a computer's state says is wrong; nil when the feed cannot tell (not checked yet, or a computer that is
    /// often away, such as a laptop asleep): its earlier problems are then neither new nor gone. Only the state and
    /// warnings count: problems still settling and a computer retrying its connection are not problems yet.
    public static func problems(of host: FleetHost) -> HostProblems? {
        let lines: [String]
        switch host.state {
        case .offline:
            guard host.usuallyOnline == true else { return nil }
            lines = ["Offline"]
        case .access:
            guard host.usuallyOnline == true else { return nil }
            lines = ["Cannot be reached for checks"]
        case .unknown:
            return nil
        case .attention:
            let services = host.services.filter { !$0.healthy }.map { service in
                service.detail.map { "\(service.name): \($0)" } ?? "\(service.name) \(service.state.lowercased())"
            }
            let warnings = host.warnings.map { warning in warning.detail.map { "\(warning.title): \($0)" } ?? warning.title }
            var seen = Set<String>()
            let merged = (services + warnings).filter { seen.insert($0).inserted }
            lines = merged.isEmpty ? [host.detail ?? "Needs attention"] : merged
        case .online, .slow:
            lines = []
        }
        return HostProblems(hostId: host.id, hostName: host.name, keys: Set(lines.map(key)), lines: lines)
    }

    public static func current(_ feed: MobileFeed) -> [HostProblems] {
        feed.hosts.compactMap(problems).filter { !$0.lines.isEmpty }
    }

    /// Compares the feed with the problems remembered from the previous check. [previous] is nil on the first check
    /// after alerts were turned on: that check only records what is already wrong.
    public static func decide(previous: [String: Set<String>]?, feed: MobileFeed, now: Date) -> AlertDecision {
        if now.timeIntervalSince(feed.generatedAt) > maximumFeedAge { return AlertDecision(remember: previous) }
        var remembered: [String: Set<String>] = [:]
        var decision = AlertDecision()
        for host in feed.hosts {
            let before = previous?[host.id] ?? []
            guard let found = problems(of: host) else {
                if !before.isEmpty { remembered[host.id] = before }
                continue
            }
            if !found.keys.isEmpty { remembered[host.id] = found.keys }
            guard previous != nil else { continue }
            let fresh = found.keys.subtracting(before)
            if !fresh.isEmpty {
                // The new problems first, so the notification leads with what changed.
                let ordered = found.lines.filter { fresh.contains(key($0)) } + found.lines.filter { !fresh.contains(key($0)) }
                decision.post.append(AlertNotice(hostId: host.id, hostName: host.name, lines: Array(ordered.prefix(maximumLines))))
            } else if found.keys.isEmpty && !before.isEmpty {
                decision.cancel.append(host.id)
            }
        }
        // A computer removed from the fleet takes its notification with it.
        for id in (previous ?? [:]).keys where !feed.hosts.contains(where: { $0.id == id }) {
            decision.cancel.append(id)
        }
        decision.remember = remembered
        return decision
    }
}

// MARK: - The fleet at a glance

public enum FleetFilter: String, CaseIterable, Sendable {
    case all = "All", issues = "Issues", mac = "macOS", linux = "Linux"

    public func includes(_ host: FleetHost) -> Bool {
        switch self {
        case .all: return true
        case .issues: return host.state != .online || !host.issueTypes.isEmpty
        case .mac: return host.isMac
        case .linux: return host.isLinux
        }
    }
}

public enum FleetOverview {
    /// Problems first, then the rest in the observer's order.
    public static func ordered(_ hosts: [FleetHost]) -> [FleetHost] {
        func rank(_ host: FleetHost) -> Int {
            switch host.state {
            case .attention: return 0
            case .offline, .access: return host.usuallyOnline == true ? 1 : 3
            case .slow: return 2
            case .online: return host.issueTypes.isEmpty ? 4 : 2
            case .unknown: return 5
            }
        }
        return hosts.enumerated().sorted { a, b in
            let left = rank(a.element), right = rank(b.element)
            return left == right ? a.offset < b.offset : left < right
        }.map(\.element)
    }

    public static func headline(_ feed: MobileFeed) -> String {
        let problems = AlertPolicy.current(feed).count
        switch problems {
        case 0: return "All healthy"
        case 1: return "1 needs attention"
        default: return "\(problems) need attention"
        }
    }

    public static func onlineCount(_ feed: MobileFeed) -> (online: Int, total: Int) {
        let total = feed.summary.total > 0 ? feed.summary.total : feed.hosts.count
        let online = feed.summary.total > 0 ? feed.summary.online : feed.hosts.filter { $0.state.reachable }.count
        return (online, total)
    }

    /// Each agent's remaining quota on one line, the one closest to running out first.
    public static func quotaLine(_ feed: MobileFeed) -> String? {
        let known = feed.agents.compactMap { agent in agent.remainingPercent.map { (agent.name, $0) } }.sorted { $0.1 < $1.1 }
        guard !known.isEmpty else { return nil }
        return known.map { "\($0.0) \($0.1)%" }.joined(separator: " · ") + " left"
    }

    /// The scheduled jobs that are failing now, across the fleet.
    public static func failingJobs(_ feed: MobileFeed) -> [(host: FleetHost, job: ScheduledJob)] {
        feed.hosts.flatMap { host in host.scheduledJobs.filter(\.alerting).map { (host, $0) } }
    }
}

// MARK: - Events

public enum EventFilter: String, CaseIterable, Sendable {
    case all = "All", problems = "Problems", crashes = "Crashes", installs = "Installs", restarts = "Restarts"

    /// A brief event, a problem that cleared before it alerted, is shown under All only.
    public func includes(_ incident: FleetIncident) -> Bool {
        let kind = incident.kind.lowercased()
        switch self {
        case .all: return true
        case .problems: return !incident.isBrief && !Self.crashKinds.contains(kind) && !Self.installKinds.contains(kind)
            && !Self.restartKinds.contains(kind) && !["info", "ok", "resolved"].contains(incident.severity.lowercased())
        case .crashes: return Self.crashKinds.contains(kind)
        case .installs: return Self.installKinds.contains(kind)
        case .restarts: return Self.restartKinds.contains(kind)
        }
    }

    static let crashKinds: Set<String> = ["crash", "crashed"]
    static let installKinds: Set<String> = ["install", "installed"]
    static let restartKinds: Set<String> = ["restart", "restarted"]
}

public enum EventDays {
    /// Incidents newest first, grouped by calendar day: "Today", "Yesterday", or the date.
    public static func group(_ incidents: [FleetIncident], now: Date = Date(), calendar: Calendar = .current) -> [(day: String, items: [FleetIncident])] {
        let sorted = incidents.sorted { $0.startedAt > $1.startedAt }
        var groups: [(day: String, items: [FleetIncident])] = []
        for incident in sorted {
            let label = Wording.dayLabel(incident.startedAt, now: now, calendar: calendar)
            if groups.last?.day == label {
                groups[groups.count - 1].items.append(incident)
            } else {
                groups.append((label, [incident]))
            }
        }
        return groups
    }
}

// MARK: - Wording

public enum Wording {
    public static func bytes(_ value: Int64?) -> String {
        guard let value, value >= 0 else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var amount = Double(value)
        var index = 0
        while amount >= 1024 && index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        if index == 0 { return "\(value) B" }
        return amount >= 100 ? String(format: "%.0f %@", amount, units[index]) : String(format: "%.1f %@", amount, units[index])
    }

    /// 45 s, 12 min, 3 h 5 min, 2 d 4 h.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours < 24 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
        let days = hours / 24, leftover = hours % 24
        return leftover == 0 ? "\(days) d" : "\(days) d \(leftover) h"
    }

    /// "just now", "4 min ago", "3 h ago", "2 d ago"; "in 5 min" ahead.
    public static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "never" }
        let seconds = now.timeIntervalSince(date)
        if abs(seconds) < 45 { return "just now" }
        return seconds > 0 ? duration(seconds) + " ago" : "in " + duration(-seconds)
    }

    public static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "EEEE d MMMM" : "d MMMM yyyy"
        return formatter.string(from: date)
    }

    public static func clock(_ date: Date?, calendar: Calendar = .current) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    public static func state(_ state: HostState) -> String {
        switch state {
        case .online: return "Online"
        case .slow: return "Slow"
        case .offline: return "Offline"
        case .access: return "No access"
        case .attention: return "Needs attention"
        case .unknown: return "Not checked yet"
        }
    }
}

// MARK: - Widget

/// Everything the home-screen widget shows, worked out from the last feed the phone has.
public struct WidgetSummary: Sendable, Equatable {
    public var title: String
    public var headline: String
    public var attention: Bool
    public var outdated: Bool
    public var problems: [String]
    /// Updates waiting and restarts needed.
    public var notes: [String]
    public var hosts: [WidgetHost]
    public var quota: String?
    public var quotaLow: Bool
    public var busiest: String?
    public var latest: [String]
    public var footer: String

    public struct WidgetHost: Sendable, Equatable, Hashable {
        public var name: String
        /// "good", "attention" or "away".
        public var tone: String

        public init(name: String, tone: String) {
            self.name = name
            self.tone = tone
        }
    }

    public init(title: String, headline: String, attention: Bool, outdated: Bool, problems: [String], notes: [String],
                hosts: [WidgetHost], quota: String?, quotaLow: Bool, busiest: String?, latest: [String], footer: String) {
        self.title = title
        self.headline = headline
        self.attention = attention
        self.outdated = outdated
        self.problems = problems
        self.notes = notes
        self.hosts = hosts
        self.quota = quota
        self.quotaLow = quotaLow
        self.busiest = busiest
        self.latest = latest
        self.footer = footer
    }

    public static let maximumAge: TimeInterval = 30 * 60

    public static let empty = WidgetSummary(title: "Fleetlight", headline: "No feed yet", attention: false, outdated: true,
                                            problems: [], notes: [], hosts: [], quota: nil, quotaLow: false, busiest: nil,
                                            latest: [], footer: "Open Fleetlight to add a feed")

    /// A quota at or below this share left is shown ahead of the list of computers.
    public static let lowQuotaPercent = 20

    public static func from(_ feed: MobileFeed, now: Date = Date(), calendar: Calendar = .current) -> WidgetSummary {
        let problems = AlertPolicy.current(feed)
        let troubled = Set(problems.map(\.hostId))
        let (online, total) = FleetOverview.onlineCount(feed)
        let outdated = now.timeIntervalSince(feed.generatedAt) > maximumAge
        let hosts = feed.hosts.map { host in
            WidgetHost(name: host.name, tone: troubled.contains(host.id) ? "attention" : host.state.reachable ? "good" : "away")
        }
        // Brief events cleared before they alerted: on a widget, without their detail, they would read as problems.
        let recent = feed.incidents.filter { !$0.isBrief && $0.startedAt <= now && now.timeIntervalSince($0.startedAt) <= 7 * 86400 }
            .sorted { $0.startedAt > $1.startedAt }.prefix(4)
            .map { incident -> String in
                let day = calendar.isDate(incident.startedAt, inSameDayAs: now) ? "" : weekday(incident.startedAt, calendar) + " "
                return "\(day)\(Wording.clock(incident.startedAt, calendar: calendar)) · \(incident.hostName) · \(incident.title)"
            }
        var notes: [String] = []
        let updates = feed.summary.updatesAvailable, restarts = feed.summary.restartRequired
        if updates > 0 { notes.append(updates == 1 ? "1 computer has updates ready" : "\(updates) computers have updates ready") }
        if restarts > 0 { notes.append(restarts == 1 ? "1 computer needs a restart" : "\(restarts) computers need a restart") }
        let lowest = feed.agents.compactMap(\.remainingPercent).min()
        let busiest = feed.hosts.filter { $0.state.reachable && $0.cpuPercent != nil }.max { ($0.cpuPercent ?? 0) < ($1.cpuPercent ?? 0) }
            .map { host in "Busiest: \(host.name) · CPU \(host.cpuPercent ?? 0)%" + (host.cpuTemperatureCelsius.map { " · \($0) °C" } ?? "") }
        return WidgetSummary(
            title: "\(online)/\(total) online",
            headline: FleetOverview.headline(feed),
            attention: !problems.isEmpty,
            outdated: outdated,
            problems: problems.map { "\($0.hostName) · \($0.lines.first ?? "Needs attention")" },
            notes: notes,
            hosts: hosts,
            quota: outdated ? nil : FleetOverview.quotaLine(feed),
            quotaLow: !outdated && (lowest.map { $0 <= lowQuotaPercent } ?? false),
            busiest: outdated ? nil : busiest,
            latest: Array(recent),
            footer: outdated ? "Out of date · last update \(Wording.clock(feed.generatedAt, calendar: calendar))"
                : "Updated \(Wording.clock(feed.generatedAt, calendar: calendar)) · \(feed.observer.name)")
    }
}

private func weekday(_ date: Date, _ calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: "en_GB")
    formatter.dateFormat = "EEE"
    return formatter.string(from: date)
}

// MARK: - Widget body

/// One row of the widget's body: a line of text, or computers side by side.
public enum WidgetRow: Sendable, Equatable, Hashable {
    /// "problem", "note", "warning" or "info".
    case line(String, kind: String)
    /// Always one cell per column; nil leaves the column empty.
    case hosts([WidgetSummary.WidgetHost?])
}

extension WidgetSummary {
    /// Lays the body out in the [lines] a widget has room for, [columns] computers to a row. Problems come first, then
    /// what is waiting, the computers by name, quota, the busiest computer and the latest events. When room is short the
    /// first event is kept ahead of the busiest computer, a nearly used-up quota ahead of the list of computers, and
    /// the list is shown whole or not at all.
    public func body(lines: Int, columns: Int) -> [WidgetRow] {
        var room = max(0, lines)
        func take(_ wanted: Int) -> Int {
            let granted = min(max(0, wanted), room)
            room -= granted
            return granted
        }
        let columns = max(1, columns)
        let shownProblems = Array(problems.prefix(take(min(problems.count, 3))))
        let shownNotes = Array(notes.prefix(take(min(notes.count, 2))))
        let urgentQuota = (quota != nil && quotaLow && take(1) == 1) ? quota : nil
        let rows = stride(from: 0, to: hosts.count, by: columns).map { Array(hosts[$0..<min($0 + columns, hosts.count)]) }
        var grid: [[WidgetHost]] = []
        if !rows.isEmpty && rows.count <= room {
            grid = rows
            room -= rows.count
        }
        let shownQuota = urgentQuota ?? ((quota != nil && take(1) == 1) ? quota : nil)
        let firstEvent = Array(latest.prefix(take(min(latest.count, 1))))
        let shownBusiest = (busiest != nil && take(1) == 1) ? busiest : nil
        let events = firstEvent + Array(latest.dropFirst().prefix(take(latest.count - 1)))

        var result: [WidgetRow] = shownProblems.map { .line($0, kind: "problem") } + shownNotes.map { .line($0, kind: "note") }
        for row in grid {
            result.append(.hosts((0..<columns).map { $0 < row.count ? row[$0] : nil }))
        }
        if let shownQuota { result.append(.line(shownQuota, kind: quotaLow ? "warning" : "info")) }
        if let shownBusiest { result.append(.line(shownBusiest, kind: "info")) }
        result += events.map { .line($0, kind: "info") }
        return result
    }
}

