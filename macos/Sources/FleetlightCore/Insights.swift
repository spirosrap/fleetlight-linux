import Foundation

// MARK: - Uptime

public enum UptimeBucketState: String, Equatable, Sendable {
    case noData
    case up
    case degraded
    case down
}

/// One fixed slice of the uptime window with the checks that landed in it.
public struct UptimeBucket: Identifiable, Equatable, Sendable {
    public let start: Date
    public let end: Date
    public let sampleCount: Int
    public let onlineCount: Int

    public var id: Date { start }

    public init(start: Date, end: Date, sampleCount: Int, onlineCount: Int) {
        self.start = start
        self.end = end
        self.sampleCount = sampleCount
        self.onlineCount = onlineCount
    }

    public var state: UptimeBucketState {
        guard sampleCount > 0 else { return .noData }
        if onlineCount == sampleCount { return .up }
        return onlineCount == 0 ? .down : .degraded
    }

    public var availabilityPercent: Double? {
        guard sampleCount > 0 else { return nil }
        return Double(onlineCount) * 100 / Double(sampleCount)
    }
}

/// A run of consecutive failed checks. `end` is nil while the machine is still down.
public struct OutageInterval: Identifiable, Equatable, Sendable {
    public let start: Date
    public let end: Date?
    public let failedCheckCount: Int
    public let detail: String?

    public var id: Date { start }

    public init(start: Date, end: Date?, failedCheckCount: Int, detail: String? = nil) {
        self.start = start
        self.end = end
        self.failedCheckCount = failedCheckCount
        self.detail = detail
    }

    public var isOngoing: Bool { end == nil }

    public func duration(now: Date) -> TimeInterval {
        max(0, (end ?? now).timeIntervalSince(start))
    }
}

public struct UptimeReport: Equatable, Sendable {
    public let buckets: [UptimeBucket]
    public let sampleCount: Int
    public let availabilityPercent: Double?
    /// Outages confirmed by at least two consecutive failed checks, oldest first.
    public let outages: [OutageInterval]
    /// Single failed checks that recovered on the very next check.
    public let blipCount: Int
    public let totalDowntime: TimeInterval
    public let longestOutage: TimeInterval?
    /// Hours of the window actually covered by checks.
    public let coveredHours: Double

    public var hasData: Bool { sampleCount > 0 }
}

public enum UptimeAnalyzer {
    /// `samples` must be sorted by timestamp. Only online and unreachable checks count;
    /// in-progress states are ignored so a refresh in flight never reads as downtime.
    public static func report(
        samples: [MetricSample],
        windowHours: Double,
        bucketCount: Int,
        now: Date,
        maximumGap: TimeInterval
    ) -> UptimeReport {
        let bucketCount = max(1, bucketCount)
        let windowSeconds = max(60, windowHours * 3_600)
        let windowStart = now.addingTimeInterval(-windowSeconds)
        let bucketSeconds = windowSeconds / Double(bucketCount)

        var totals = [Int](repeating: 0, count: bucketCount)
        var online = [Int](repeating: 0, count: bucketCount)
        var outages: [OutageInterval] = []
        var blipCount = 0
        var sampleCount = 0
        var onlineCount = 0
        var coveredSeconds: TimeInterval = 0

        var runStart: Date?
        var runLast: Date?
        var runCount = 0
        var runDetail: String?
        var previousTimestamp: Date?

        // `recovered` is true only when a successful check ended the run. One failed check
        // that is still the latest, or that monitoring stopped after, is not yet a blip.
        func closeRun(end: Date?, recovered: Bool) {
            guard let start = runStart else { return }
            if runCount >= 2 {
                outages.append(OutageInterval(start: start, end: end, failedCheckCount: runCount, detail: runDetail))
            } else if recovered {
                blipCount += 1
            }
            runStart = nil
            runLast = nil
            runCount = 0
            runDetail = nil
        }

        for sample in samples {
            guard sample.timestamp >= windowStart, sample.timestamp <= now else { continue }
            guard sample.state == .online || sample.state == .unreachable else { continue }

            let offset = sample.timestamp.timeIntervalSince(windowStart)
            let index = min(bucketCount - 1, max(0, Int(offset / bucketSeconds)))
            totals[index] += 1
            sampleCount += 1

            if let previousTimestamp {
                let gap = sample.timestamp.timeIntervalSince(previousTimestamp)
                if gap > 0, gap <= maximumGap {
                    coveredSeconds += gap
                } else if gap > maximumGap, runStart != nil {
                    // Monitoring stopped mid-outage; the outage is only known up to the last check.
                    closeRun(end: runLast, recovered: false)
                }
            }
            previousTimestamp = sample.timestamp

            if sample.state == .online {
                online[index] += 1
                onlineCount += 1
                closeRun(end: sample.timestamp, recovered: true)
            } else {
                if runStart == nil {
                    runStart = sample.timestamp
                    runDetail = sample.detail
                }
                runLast = sample.timestamp
                runCount += 1
            }
        }

        if runStart != nil {
            let stillCurrent = runLast.map { now.timeIntervalSince($0) <= maximumGap } ?? false
            closeRun(end: stillCurrent ? nil : runLast, recovered: false)
        }

        let buckets = (0..<bucketCount).map { index in
            UptimeBucket(
                start: windowStart.addingTimeInterval(Double(index) * bucketSeconds),
                end: windowStart.addingTimeInterval(Double(index + 1) * bucketSeconds),
                sampleCount: totals[index],
                onlineCount: online[index]
            )
        }
        let durations = outages.map { $0.duration(now: now) }
        return UptimeReport(
            buckets: buckets,
            sampleCount: sampleCount,
            availabilityPercent: sampleCount > 0 ? Double(onlineCount) * 100 / Double(sampleCount) : nil,
            outages: outages,
            blipCount: blipCount,
            totalDowntime: durations.reduce(0, +),
            longestOutage: durations.max(),
            coveredHours: coveredSeconds / 3_600
        )
    }

    public static func availabilityLabel(_ percent: Double?) -> String {
        guard let percent else { return "No data" }
        if percent >= 100 { return "100%" }
        if percent >= 99.995 { return "99.99%" }
        return String(format: percent >= 99 ? "%.2f%%" : "%.1f%%", percent)
    }

    public static func durationLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(max(total, 0)) sec" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours < 24 {
            return remainingMinutes == 0 ? "\(hours) h" : "\(hours) h \(remainingMinutes) min"
        }
        let days = hours / 24
        let remainingHours = hours % 24
        return remainingHours == 0 ? "\(days) d" : "\(days) d \(remainingHours) h"
    }
}

/// Tells a machine's own outage apart from one where the observer lost its network:
/// when most other machines fail at the same moment, the common cause is this Mac.
public enum OutageCorrelation {
    public static func overlaps(_ left: OutageInterval, _ right: OutageInterval, now: Date) -> Bool {
        left.start <= (right.end ?? now) && right.start <= (left.end ?? now)
    }

    /// How many of the other machines had an outage overlapping this one.
    public static func overlappingMachineCount(
        _ outage: OutageInterval,
        others: [[OutageInterval]],
        now: Date
    ) -> Int {
        others.filter { outages in outages.contains { overlaps(outage, $0, now: now) } }.count
    }

    /// Fleet-wide means at least two other machines exist and half or more of them failed too.
    public static func isFleetWide(overlapping: Int, otherMachineCount: Int) -> Bool {
        otherMachineCount >= 2 && overlapping * 2 >= otherMachineCount
    }
}

public enum UptimeReportBuilder {
    public static func build(
        rows: [(name: String, report: UptimeReport)],
        windowLabel: String,
        observer: String,
        version: String,
        now: Date
    ) -> String {
        var lines = [
            "Fleetlight uptime report — \(windowLabel)",
            "Observer: \(observer) · \(version) · \(ISO8601DateFormatter().string(from: now))",
            "",
        ]
        for row in rows {
            let report = row.report
            guard report.hasData else {
                lines.append("\(row.name): no checks recorded")
                continue
            }
            var parts = [
                UptimeAnalyzer.availabilityLabel(report.availabilityPercent),
                "\(report.sampleCount) checks",
                "\(report.outages.count) outage\(report.outages.count == 1 ? "" : "s")",
            ]
            if report.totalDowntime > 0 {
                parts.append("down \(UptimeAnalyzer.durationLabel(report.totalDowntime))")
            }
            if let longest = report.longestOutage, longest > 0 {
                parts.append("longest \(UptimeAnalyzer.durationLabel(longest))")
            }
            if report.blipCount > 0 {
                parts.append("\(report.blipCount) single-check blip\(report.blipCount == 1 ? "" : "s")")
            }
            lines.append("\(row.name): \(parts.joined(separator: " · "))")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Disk forecast

public enum DiskTrend: String, Equatable, Sendable {
    case filling
    case stable
    case shrinking
}

public struct DiskForecast: Equatable, Sendable {
    public let currentPercent: Int
    public let growthPercentPerDay: Double
    /// Days until the root disk reaches 100% at the fitted rate; nil when not filling.
    public let daysUntilFull: Double?
    public let sampleCount: Int
    public let spanHours: Double

    public var trend: DiskTrend {
        if daysUntilFull != nil { return .filling }
        return growthPercentPerDay < -ResourceForecaster.stableGrowthPerDay ? .shrinking : .stable
    }

    /// True when the disk is projected to fill within the given number of days.
    public func isUrgent(withinDays days: Double = 14) -> Bool {
        guard let daysUntilFull else { return false }
        return daysUntilFull <= days
    }

    public var summary: String {
        let rate = String(format: "%+.1f%%/day", growthPercentPerDay)
        guard let daysUntilFull else {
            return trend == .shrinking ? "Usage is shrinking (\(rate))" : "Stable (\(rate))"
        }
        if daysUntilFull < 1 { return "Full within a day (\(rate))" }
        if daysUntilFull < 2 { return "Full in about a day (\(rate))" }
        if daysUntilFull < 60 { return "Full in about \(Int(daysUntilFull.rounded())) days (\(rate))" }
        return "Full in about \(Int((daysUntilFull / 30).rounded())) months (\(rate))"
    }
}

public enum ResourceForecaster {
    public static let stableGrowthPerDay = 0.05
    public static let horizonDays = 365.0

    /// Least-squares fit of root-disk usage over time. Returns nil until there is
    /// enough history to say anything honest.
    public static func diskForecast(
        samples: [MetricSample],
        minimumSpanHours: Double = 6,
        minimumSamples: Int = 12
    ) -> DiskForecast? {
        let points: [(day: Double, percent: Double)] = samples.compactMap { sample in
            guard sample.state == .online, let disk = sample.diskPercent, (0...100).contains(disk) else { return nil }
            return (sample.timestamp.timeIntervalSinceReferenceDate / 86_400, Double(disk))
        }
        guard points.count >= minimumSamples,
              let first = points.first, let last = points.last else { return nil }
        let spanHours = (last.day - first.day) * 24
        guard spanHours >= minimumSpanHours else { return nil }

        let count = Double(points.count)
        let meanDay = points.reduce(0) { $0 + $1.day } / count
        let meanPercent = points.reduce(0) { $0 + $1.percent } / count
        var covariance = 0.0
        var variance = 0.0
        for point in points {
            covariance += (point.day - meanDay) * (point.percent - meanPercent)
            variance += (point.day - meanDay) * (point.day - meanDay)
        }
        guard variance > 0 else { return nil }
        let slope = covariance / variance
        let current = Int(last.percent)

        var daysUntilFull: Double?
        if slope > stableGrowthPerDay {
            let remaining = max(0, 100 - last.percent) / slope
            if remaining <= horizonDays { daysUntilFull = remaining }
        }
        return DiskForecast(
            currentPercent: current,
            growthPercentPerDay: slope,
            daysUntilFull: daysUntilFull,
            sampleCount: points.count,
            spanHours: spanHours
        )
    }
}

// MARK: - Alert muting

public struct AlertSnooze: Codable, Equatable, Sendable {
    public let hostID: String
    /// nil mutes until the user turns alerts back on.
    public let until: Date?
    public let createdAt: Date

    public init(hostID: String, until: Date?, createdAt: Date) {
        self.hostID = hostID
        self.until = until
        self.createdAt = createdAt
    }
}

public enum AlertSnoozeDuration: String, CaseIterable, Identifiable, Sendable {
    case oneHour
    case fourHours
    case untilTomorrow
    case indefinitely

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oneHour: "For 1 Hour"
        case .fourHours: "For 4 Hours"
        case .untilTomorrow: "Until Tomorrow Morning"
        case .indefinitely: "Until I Turn It Back On"
        }
    }

    public func expiry(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3_600)
        case .fourHours:
            return now.addingTimeInterval(4 * 3_600)
        case .untilTomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(byAdding: .hour, value: 8, to: tomorrow) ?? now.addingTimeInterval(24 * 3_600)
        case .indefinitely:
            return nil
        }
    }
}

public enum AlertSnoozePolicy {
    public static func isActive(_ snooze: AlertSnooze?, now: Date) -> Bool {
        guard let snooze else { return false }
        guard let until = snooze.until else { return true }
        return until > now
    }

    public static func pruned(
        _ snoozes: [String: AlertSnooze],
        knownHostIDs: Set<String>,
        now: Date
    ) -> [String: AlertSnooze] {
        snoozes.filter { knownHostIDs.contains($0.key) && isActive($0.value, now: now) }
    }

    public static func label(for snooze: AlertSnooze, now: Date, calendar: Calendar = .current) -> String {
        guard let until = snooze.until else { return "Alerts muted" }
        let remaining = until.timeIntervalSince(now)
        if remaining <= 0 { return "Mute expired" }
        if remaining < 3_600 {
            return "Muted for \(max(1, Int((remaining / 60).rounded(.up)))) min"
        }
        if calendar.isDate(until, inSameDayAs: now) || remaining < 6 * 3_600 {
            let hours = remaining / 3_600
            return hours < 1.5 ? "Muted for 1 h" : "Muted for \(Int(hours.rounded())) h"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE HH:mm"
        return "Muted until \(formatter.string(from: until))"
    }
}

/// Keeps a mute from swallowing a problem for good. Alerts fire once, on the change, so a
/// problem that starts during a mute is remembered and reported when the mute ends if it is
/// still there, and a recovery is only announced when its problem was.
public enum MutedAlertPolicy {
    public enum Disposition: Equatable, Sendable {
        case send
        case suppress
    }

    /// The problem a notification event opens or closes; nil for events that are neither.
    public static func problem(forEvent event: String) -> (key: String, isRecovery: Bool)? {
        switch event {
        case "host-unreachable", "monitoring-access-failed": return (hostKey, false)
        case "host-recovered", "monitoring-access-restored": return (hostKey, true)
        case "disk-warning": return (diskKey, false)
        default: break
        }
        guard event.hasPrefix("service-") else { return nil }
        for (suffix, isRecovery) in [("-attention", false), ("-recovered", true)] where event.hasSuffix(suffix) {
            let key = String(event.dropLast(suffix.count))
            return key.count > "service-".count ? (key, isRecovery) : nil
        }
        return nil
    }

    public static let hostKey = "host"
    public static let diskKey = "disk"

    public static func serviceKey(_ kind: String) -> String { "service-\(kind)" }

    /// `remembered` holds the problems this machine's mute has hidden so far.
    public static func disposition(
        event: String,
        isMuted: Bool,
        remembered: inout Set<String>
    ) -> Disposition {
        let problem = problem(forEvent: event)
        if isMuted {
            if let problem {
                if problem.isRecovery { remembered.remove(problem.key) } else { remembered.insert(problem.key) }
            }
            return .suppress
        }
        guard let problem else { return .send }
        // The mute ended before its summary went out: a recovery for a problem nobody
        // heard about stays quiet, and a fresh alert replaces the remembered one.
        let wasHidden = remembered.remove(problem.key) != nil
        return problem.isRecovery && wasHidden ? .suppress : .send
    }
}

// MARK: - Fleet commands

public struct FleetCommandSnippet: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let command: String
    public let systemImage: String

    public init(id: String, title: String, command: String, systemImage: String = "terminal") {
        self.id = id
        self.title = title
        self.command = command
        self.systemImage = systemImage
    }
}

public enum FleetCommandLibrary {
    /// Read-only commands that work on both macOS and Linux fleet members.
    public static let builtIn: [FleetCommandSnippet] = [
        FleetCommandSnippet(id: "uptime", title: "Uptime and load", command: "uptime", systemImage: "clock"),
        FleetCommandSnippet(id: "disk", title: "Disk usage", command: "df -h /", systemImage: "internaldrive"),
        FleetCommandSnippet(
            id: "memory",
            title: "Memory",
            command: "if command -v free >/dev/null 2>&1; then free -h; else vm_stat | head -8; fi",
            systemImage: "memorychip"
        ),
        FleetCommandSnippet(
            id: "top-cpu",
            title: "Busiest processes",
            command: "if [ \"$(uname)\" = Darwin ]; then ps -Ao pcpu,pmem,comm -r | head -8; else ps -eo pcpu,pmem,comm --sort=-pcpu | head -8; fi",
            systemImage: "cpu"
        ),
        FleetCommandSnippet(id: "kernel", title: "Kernel and architecture", command: "uname -srm", systemImage: "gearshape.2"),
        FleetCommandSnippet(
            id: "failed-units",
            title: "Failed systemd units",
            command: "if command -v systemctl >/dev/null 2>&1; then systemctl --failed --no-pager --no-legend; echo \"$(systemctl --failed --no-legend | wc -l | tr -d ' ') failed\"; else echo 'systemd is not available'; fi",
            systemImage: "exclamationmark.triangle"
        ),
        FleetCommandSnippet(
            id: "ports",
            title: "Listening TCP ports",
            command: "if [ \"$(uname)\" = Darwin ]; then lsof -nP -iTCP -sTCP:LISTEN | head -25; else ss -tln | head -25; fi",
            systemImage: "network"
        ),
        FleetCommandSnippet(id: "users", title: "Logged-in users", command: "who", systemImage: "person.2"),
        FleetCommandSnippet(
            id: "docker",
            title: "Docker containers",
            command: "if command -v docker >/dev/null 2>&1; then docker ps --format 'table {{.Names}}\\t{{.Status}}\\t{{.Image}}'; else echo 'Docker is not installed'; fi",
            systemImage: "shippingbox"
        ),
        FleetCommandSnippet(
            id: "tailscale",
            title: "Tailscale peers",
            command: "if command -v tailscale >/dev/null 2>&1; then tailscale status | head -20; else echo 'The tailscale CLI is not on PATH'; fi",
            systemImage: "point.3.connected.trianglepath.dotted"
        ),
        FleetCommandSnippet(
            id: "home-usage",
            title: "Largest folders in home",
            command: "du -sh \"$HOME\"/* 2>/dev/null | sort -rh | head -10",
            systemImage: "folder"
        ),
    ]
}

public enum FleetCommandRisk: Equatable, Sendable {
    case normal
    /// Uses elevated privileges; shown as a caution, still confirmed.
    case elevated(String)
    /// Can delete data or take a machine down; always confirmed with the reason.
    case destructive(String)

    public var requiresConfirmation: Bool { self != .normal }

    public var reason: String? {
        switch self {
        case .normal: nil
        case let .elevated(reason), let .destructive(reason): reason
        }
    }
}

public enum FleetCommandOutcome: Equatable, Sendable {
    case succeeded
    case failed(exitCode: Int32)
    case timedOut
    case cancelled
    case connectionFailed

    public var isSuccess: Bool { self == .succeeded }

    public var label: String {
        switch self {
        case .succeeded: "Exit 0"
        case let .failed(exitCode): "Exit \(exitCode)"
        case .timedOut: "Timed out"
        case .cancelled: "Cancelled"
        case .connectionFailed: "SSH failed"
        }
    }
}

public enum FleetCommandPolicy {
    public static let maximumCommandLength = 4_000
    public static let maximumOutputBytes = 256 * 1_024

    /// Trims the command and rejects input that cannot be sent as one remote shell line.
    public static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumCommandLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        return trimmed
    }

    private static let destructivePatterns: [(pattern: String, reason: String)] = [
        (#"\brm\s+(-[a-zA-Z]*\s+)*-[a-zA-Z]*[rRf]"#, "deletes files recursively or without asking"),
        (#"\b(mkfs(\.\w+)?|wipefs|fdisk|parted)\b"#, "rewrites disks or filesystems"),
        (#"\bdd\b[^|;&]*\bof="#, "writes raw data to a device or file"),
        (#"(?<![\w./-])(shutdown|reboot|poweroff|halt)(?![\w./-])|\binit\s+[06]\b|\bsystemctl\s+(reboot|poweroff|halt|suspend|hibernate)\b"#,
         "shuts down, suspends or restarts the machine"),
        (#"\bsystemctl\s+(stop|disable|mask|kill)\b|\blaunchctl\s+(bootout|unload|remove|disable)\b"#, "stops or disables a service"),
        (#"(?<![\w./-])(kill|pkill|killall)(?![\w./-])"#, "terminates processes"),
        (#"\b(apt|apt-get)\s+(-\S+\s+)*(remove|purge|autoremove)\b|\bpacman\s+-R|\b(dnf|yum|zypper)\s+(-\S+\s+)*(remove|erase)\b|\bbrew\s+uninstall\b"#,
         "removes installed packages"),
        (#">\s*/dev/(sd|nvme|disk|hd|vd)"#, "writes directly to a disk device"),
        (#":\(\)\s*\{"#, "looks like a fork bomb"),
        (#"\b(chmod|chown)\s+(-[a-zA-Z]*\s+)*-[a-zA-Z]*R"#, "changes permissions or ownership recursively"),
        (#"\bgit\s+(reset\s+--hard|clean\s+-[a-zA-Z]*f|push\s+(-\S+\s+)*(--force|-f)\b)"#, "discards or overwrites git work"),
        (#"(?<![\w./-])(truncate|shred)(?![\w./-])"#, "destroys file contents"),
    ]

    public static func risk(of command: String) -> FleetCommandRisk {
        let range = NSRange(command.startIndex..., in: command)
        for entry in destructivePatterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern) else { continue }
            if regex.firstMatch(in: command, range: range) != nil {
                return .destructive("This command \(entry.reason).")
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"\b(sudo|doas|pkexec)\b|\bsu\s+-"#),
           regex.firstMatch(in: command, range: range) != nil {
            return .elevated("This command asks for administrator privileges.")
        }
        return .normal
    }

    public static func outcome(for result: CommandResult, isLocal: Bool, cancelled: Bool = false) -> FleetCommandOutcome {
        if cancelled { return .cancelled }
        if result.timedOut { return .timedOut }
        if result.exitCode == 0 { return .succeeded }
        // OpenSSH reserves 255 for its own failures, so a remote 255 is reported as a connection problem.
        if !isLocal, result.exitCode == 255 { return .connectionFailed }
        return .failed(exitCode: result.exitCode)
    }

    /// Joins stdout and stderr the way a terminal would show them and caps the size.
    public static func combinedOutput(
        stdout: String,
        stderr: String,
        limitBytes: Int = maximumOutputBytes
    ) -> (text: String, truncated: Bool) {
        var text = stdout
        let errors = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !errors.isEmpty {
            if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
            text += errors
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        while text.hasSuffix("\n") { text.removeLast() }
        guard text.utf8.count > limitBytes else { return (text, false) }
        var kept = ""
        var bytes = 0
        for character in text {
            let size = String(character).utf8.count
            if bytes + size > limitBytes { break }
            kept.append(character)
            bytes += size
        }
        return (kept, true)
    }

    /// Most recent first, without duplicates.
    public static func history(adding command: String, to history: [String], limit: Int = 30) -> [String] {
        var updated = history.filter { $0 != command }
        updated.insert(command, at: 0)
        return Array(updated.prefix(max(1, limit)))
    }

    public static func report(
        command: String,
        results: [(name: String, outcome: String, milliseconds: Int?, output: String)],
        observer: String,
        startedAt: Date
    ) -> String {
        var lines = [
            "Fleetlight fleet command",
            "$ \(command)",
            "From \(observer) · \(ISO8601DateFormatter().string(from: startedAt))",
        ]
        for result in results {
            let timing = result.milliseconds.map { " · \($0) ms" } ?? ""
            lines.append("")
            lines.append("── \(result.name) · \(result.outcome)\(timing)")
            lines.append(result.output.isEmpty ? "(no output)" : result.output)
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Fuzzy matching

public enum FuzzyMatcher {
    /// Subsequence match, case-insensitive. Higher is better; nil means no match.
    /// Rewards matches at the start, at word starts, and in consecutive runs.
    public static func score(query: String, candidate: String) -> Int? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let haystack = Array(candidate.lowercased())
        guard needle.count <= haystack.count else { return nil }

        var score = 0
        var needleIndex = 0
        var previousMatch = -2
        for (index, character) in haystack.enumerated() where needleIndex < needle.count {
            guard character == needle[needleIndex] else { continue }
            var points = 1
            if index == 0 {
                points += 8
            } else if !(haystack[index - 1].isLetter || haystack[index - 1].isNumber) {
                points += 5
            }
            if index == previousMatch + 1 { points += 4 }
            score += points
            previousMatch = index
            needleIndex += 1
        }
        guard needleIndex == needle.count else { return nil }
        if haystack.count == needle.count { score += 10 }
        return score - min(haystack.count, 40) / 8
    }

    public static func ranked<Item>(
        _ items: [Item],
        query: String,
        text: (Item) -> String
    ) -> [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return items }
        return items.enumerated()
            .compactMap { offset, item -> (Int, Int, Item)? in
                guard let score = score(query: trimmed, candidate: text(item)) else { return nil }
                return (score, offset, item)
            }
            .sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }
            .map(\.2)
    }
}
