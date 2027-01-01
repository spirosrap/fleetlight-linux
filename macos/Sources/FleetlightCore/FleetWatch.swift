import Foundation

// What the shared probe (fleetlight-linux's probe.py, run over SSH) reports about a computer, and how the
// Linux app words it: scheduled jobs, crashes since boot, restarts, installs, and the Timeline built from them.
// Ported from fleetlight-linux's jobs.py and timeline.py so both apps say the same thing about the same computer.
// Foundation only: no AppKit, no Darwin, so it is tested on its own.

private func jsonNumber(_ value: Any?) -> Double? {
    switch value {
    case let number as Double: return number.isFinite ? number : nil
    case let number as Int: return Double(number)
    case let number as NSNumber: return number.doubleValue.isFinite ? number.doubleValue : nil
    default: return nil
    }
}

private func jsonText(_ value: Any?) -> String? {
    guard let text = value as? String, !text.isEmpty else { return nil }
    return text
}

// MARK: - Scheduled jobs

/// A backup receipt belongs to its scheduled check. Never substitute the job exit time for a snapshot.
public struct BackupCheck: Codable, Equatable, Sendable {
    public let kind: String
    public let status: String
    public let backupAt: Date?
    public let verifiedAt: Date?
    public let checkedAt: Date?

    public var label: String {
        switch status {
        case "verified": "Verified"
        case "failed": "Check failed"
        case "overdue": "Overdue"
        case "stopped": "Checks stopped"
        case "stale": "Check overdue"
        default: "Unverified"
        }
    }

    init?(_ data: [String: Any]) {
        guard let kind = jsonText(data["kind"]), ["provider", "copy", "source", "archive"].contains(kind) else { return nil }
        self.kind = kind
        func date(_ key: String) -> Date? {
            guard let value = jsonNumber(data[key]), value > 0, value < 253402300800 else { return nil }
            return Date(timeIntervalSince1970: value)
        }
        checkedAt = date("checked")
        backupAt = date("latest")
        if let checkedAt, let verified = date("verified"), verified <= checkedAt, backupAt != nil {
            verifiedAt = verified
        } else {
            verifiedAt = nil
        }
        let state = jsonText(data["status"]) ?? "unknown"
        status = ["failed", "overdue", "stopped", "stale"].contains(state) ? state :
            (state == "verified" && verifiedAt != nil ? "verified" : "unknown")
    }
}

/// One systemd timer's service, or one of a Mac's scheduled launchd agents.
public struct ScheduledJob: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// "system", "user" (systemd) or "launchd".
    public var scope: String
    public var timer: String?
    public var isOwn: Bool
    /// systemd OnCalendar expressions as systemd normalised them.
    public var calendar: [String]
    /// launchd StartCalendarInterval entries.
    public var launchdCalendar: [[String: Int]]
    public var every: Double?
    public var afterStart: Bool
    public var next: Double?
    public var last: Double?
    public var ended: Double?
    public var seconds: Double?
    public var usual: Double?
    public var scheduled: Bool?
    /// When the run in progress started; nil when none is, or when only "running now" is known.
    public var runningSince: Double?
    public var runningNow: Bool
    /// "ok", "failed" or "unknown".
    public var state: String?
    public var exitCode: Int?
    public var exitSignal: String?
    public var result: String?
    public var streak: Int?
    public var streakCapped: Bool
    public var lastSuccess: Double?
    public var backup: BackupCheck?
    public var failingSince: Double?
    public var reason: String?

    public init(
        id: String, name: String, scope: String = "system", timer: String? = nil, isOwn: Bool = false,
        calendar: [String] = [], launchdCalendar: [[String: Int]] = [], every: Double? = nil, afterStart: Bool = false,
        next: Double? = nil, last: Double? = nil, ended: Double? = nil, seconds: Double? = nil, usual: Double? = nil,
        scheduled: Bool? = true, runningSince: Double? = nil, runningNow: Bool = false, state: String? = nil,
        exitCode: Int? = nil, exitSignal: String? = nil, result: String? = nil, streak: Int? = nil,
        streakCapped: Bool = false, lastSuccess: Double? = nil, failingSince: Double? = nil, reason: String? = nil,
        backup: BackupCheck? = nil
    ) {
        self.id = id; self.name = name; self.scope = scope; self.timer = timer; self.isOwn = isOwn
        self.calendar = calendar; self.launchdCalendar = launchdCalendar; self.every = every; self.afterStart = afterStart
        self.next = next; self.last = last; self.ended = ended; self.seconds = seconds; self.usual = usual
        self.scheduled = scheduled; self.runningSince = runningSince; self.runningNow = runningNow; self.state = state
        self.backup = backup
        self.exitCode = exitCode; self.exitSignal = exitSignal; self.result = result; self.streak = streak
        self.streakCapped = streakCapped; self.lastSuccess = lastSuccess; self.failingSince = failingSince; self.reason = reason
    }

    public static func parse(_ object: [String: Any]) -> ScheduledJob? {
        guard let id = jsonText(object["id"]) else { return nil }
        let schedule = object["schedule"] as? [String: Any] ?? [:]
        var calendar: [String] = []
        var launchd: [[String: Int]] = []
        for entry in schedule["calendar"] as? [Any] ?? [] {
            if let text = entry as? String {
                calendar.append(text)
            } else if let fields = entry as? [String: Any] {
                launchd.append(fields.compactMapValues { jsonNumber($0).map { Int($0) } })
            }
        }
        // launchd's "running" is true; systemd's is the start time. A start time is never 1.
        var since: Double?
        var now = false
        if let value = jsonNumber(object["running"]), value > 1 { since = value } else if object["running"] as? Bool == true { now = true }
        var code: Int?
        var signal: String?
        if let text = object["exit"] as? String { signal = text } else if let value = jsonNumber(object["exit"]) { code = Int(value) }
        return ScheduledJob(
            id: id,
            name: jsonText(object["name"]) ?? id,
            scope: jsonText(object["scope"]) ?? "system",
            timer: jsonText(object["timer"]),
            isOwn: object["own"] as? Bool ?? false,
            calendar: calendar,
            launchdCalendar: launchd,
            every: jsonNumber(schedule["every"]),
            afterStart: schedule["after_start"] as? Bool ?? false,
            next: jsonNumber(object["next"]),
            last: jsonNumber(object["last"]),
            ended: jsonNumber(object["ended"]),
            seconds: jsonNumber(object["seconds"]),
            usual: jsonNumber(object["usual"]),
            scheduled: object["scheduled"] as? Bool,
            runningSince: since,
            runningNow: now,
            state: jsonText(object["state"]),
            exitCode: code,
            exitSignal: signal,
            result: jsonText(object["result"]),
            streak: jsonNumber(object["streak"]).map { Int($0) },
            streakCapped: object["streak_capped"] as? Bool ?? false,
            lastSuccess: jsonNumber(object["last_success"]),
            failingSince: jsonNumber(object["failing_since"]),
            reason: jsonText(object["reason"]),
            backup: (object["backup"] as? [String: Any]).flatMap(BackupCheck.init)
        )
    }
}

/// The Linux app's wording of scheduled jobs (fleetlight-linux jobs.py).
public enum JobWording {
    /// A job that runs more often than this alerts only once it has failed twice in a row.
    public static let frequentSeconds: Double = 3600
    /// A failure older than this is listed, not alerted.
    public static let staleFailureSeconds: Double = 7 * 86_400
    /// Jobs that repeat this often are not given a next run.
    public static let constantSeconds: Double = 300
    static let longRunFactor: Double = 3, longRunMargin: Double = 1800
    static let weekdays = ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday", "Fri": "Friday",
                           "Sat": "Saturday", "Sun": "Sunday"]
    static let launchdWeekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    static let results = ["timeout": "timed out", "signal": "was stopped by a signal", "core-dump": "crashed",
                          "watchdog": "stopped responding", "start-limit-hit": "was started too often",
                          "resources": "could not be started", "oom-kill": "ran out of memory"]
    static let maxReason = 200

    /// The job's description; a launchd label loses its reverse-domain prefix.
    public static func title(_ job: ScheduledJob) -> String {
        var name = job.name.isEmpty ? job.id : job.name
        if job.scope == "launchd" {
            let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if parts.count > 2, ["com", "org", "net", "io", "app", "dev", "me", "local"].contains(parts[0]) {
                name = parts[2...].joined(separator: ".")
            }
            return name
        }
        return name.hasSuffix(".service") ? String(name.dropLast(8)) : name
    }

    /// Set up by someone on the computer rather than shipped with the system. Omarchy keeps its own timers in /etc.
    public static func own(_ job: ScheduledJob) -> Bool {
        job.isOwn && !(job.timer ?? "").hasPrefix("omarchy-")
    }

    static func clock(_ hour: Int, _ minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }

    public static func everyText(_ value: Double?) -> String? {
        guard var seconds = value.map({ Int($0) }), seconds > 0 else { return nil }
        if seconds >= 120 && seconds % 60 != 0 {
            // launchd agents often add a few seconds (3623) so that they do not all start at once.
            seconds = Int((Double(seconds) / 60).rounded(.toNearestOrEven)) * 60
        }
        if seconds % 86_400 == 0 {
            let days = seconds / 86_400
            return days == 1 ? "Every day" : days == 7 ? "Every week" : "Every \(days) days"
        }
        if seconds % 3600 == 0 { return seconds == 3600 ? "Every hour" : "Every \(seconds / 3600) h" }
        if seconds % 60 == 0 { return seconds == 60 ? "Every minute" : "Every \(seconds / 60) min" }
        return "Every \(seconds) s"
    }

    static func dayList(_ text: String) -> String {
        if let range = text.range(of: "..") {
            let first = String(text[..<range.lowerBound]), last = String(text[range.upperBound...])
            return (weekdays[first] ?? first) + " to " + (weekdays[last] ?? last)
        }
        let names = text.split(separator: ",").map { (weekdays[String($0)] ?? String($0)) + "s" }
        return names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    public static func ordinal(_ number: Int) -> String {
        let suffix = (10...20).contains(number % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][number % 10] ?? "th"
        return "\(number)\(suffix)"
    }

    private static func lead(_ lead: String, _ when: String) -> String {
        lead + (when.hasPrefix("at") ? " " + when : ", " + when.prefix(1).lowercased() + when.dropFirst())
    }

    private static func matches(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    /// A normalised OnCalendar expression ("*-*-* 03:30:00", "Sun *-*-* 04:30:00") in words; the expression when unusual.
    public static func calendarText(_ expression: String) -> String {
        var text = expression.trimmingCharacters(in: .whitespaces)
        if let zone = try? NSRegularExpression(pattern: "\\s+(UTC|[A-Z][A-Za-z_]+/[A-Za-z_/+-]+)$") {
            text = zone.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        guard let groups = matches("(?:([A-Za-z.,]+) )?(\\*|\\d{4})-(\\*|\\d{2})-(\\*|\\d{2}) ([\\d*,./]+):([\\d*,./]+):(\\d{2})", text) else {
            return expression
        }
        let days = groups[1], year = groups[2], month = groups[3], day = groups[4], hours = groups[5], minutes = groups[6]
        guard year == "*", month == "*" else { return expression }
        if minutes.hasPrefix("*") || minutes.contains("/") || minutes.contains(",") || minutes.contains("..") {
            if let step = matches("(?:\\*|00)/(\\d+)", minutes), hours == "*", days.isEmpty, day == "*", let every = Double(step[1]) {
                return everyText(every * 60) ?? expression
            }
            if minutes == "*", hours == "*", days.isEmpty, day == "*" { return "Every minute" }
            return expression
        }
        guard let minute = Int(minutes) else { return expression }
        let when: String
        if hours == "*" {
            when = String(format: "Hourly at :%02d", minute)
        } else if matches("\\d{2}", hours) != nil, let hour = Int(hours) {
            when = "at " + clock(hour, minute)
        } else if matches("\\d{2}(,\\d{2})+", hours) != nil {
            let times = hours.split(separator: ",").compactMap { Int($0) }.map { clock($0, minute) }
            when = "at " + times.dropLast().joined(separator: ", ") + " and " + times[times.count - 1]
        } else if let range = matches("(\\d{2})\\.\\.(\\d{2})", hours), let first = Int(range[1]), let last = Int(range[2]) {
            when = String(format: "Hourly at :%02d from ", minute) + clock(first, minute) + " to " + clock(last, minute)
        } else {
            return expression
        }
        if day != "*" {
            guard matches("\\d{2}", day) != nil, let number = Int(day) else { return expression }
            return lead("Monthly on the " + ordinal(number), when)
        }
        if !days.isEmpty { return lead(dayList(days), when) }
        return when.hasPrefix("at") ? "Daily " + when : when
    }

    /// One StartCalendarInterval dict in words.
    public static func launchdText(_ entry: [String: Int]) -> String {
        guard let minute = entry["Minute"] else { return "On a calendar schedule" }
        let when = entry["Hour"].map { "at " + clock($0, minute) } ?? String(format: "Hourly at :%02d", minute)
        if let day = entry["Day"] { return lead("Monthly on the " + ordinal(day), when) }
        if let weekday = entry["Weekday"], (0...7).contains(weekday) { return lead(launchdWeekdays[weekday] + "s", when) }
        return when.hasPrefix("at") ? "Daily " + when : when
    }

    public static func scheduleText(_ job: ScheduledJob) -> String {
        var parts: [String] = []
        let texts = job.scope == "launchd" ? job.launchdCalendar.map(launchdText) : job.calendar.map(calendarText)
        for text in texts where !parts.contains(text) { parts.append(text) }
        if let every = everyText(job.every) { parts.append(every) }
        if parts.isEmpty, job.afterStart { parts.append("Once after start-up") }
        if parts.isEmpty { return "On demand" }
        return parts.prefix(2).joined(separator: "; ") + (parts.count > 2 ? " and more" : "")
    }

    public static func formatted(_ moment: Double, _ format: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: Date(timeIntervalSince1970: moment))
    }

    /// "today at 03:43", "yesterday at 03:43", "Sun at 03:43" within the week, "30 Nov" before that; the same ahead.
    public static func whenText(_ moment: Double?, now: Double = Date().timeIntervalSince1970, calendar: Calendar = .current) -> String? {
        guard let moment, moment > 0 else { return nil }
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: moment))
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now))
        let days = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        let stamp = formatted(moment, "HH:mm", calendar)
        switch days {
        case 0: return "today at " + stamp
        case -1: return "yesterday at " + stamp
        case 1: return "tomorrow at " + stamp
        case -6...6: return formatted(moment, "EEE", calendar) + " at " + stamp
        default:
            let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
            return formatted(moment, sameYear ? "d MMM" : "d MMM yyyy", calendar)
        }
    }

    /// A run's length: 4 s, 12 min, 2 h 10 min, 3 d 2 h.
    public static func lengthText(_ value: Double?) -> String? {
        guard let value, value >= 0 else { return nil }
        let seconds = Int(value.rounded(.toNearestOrEven))
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, restMinutes = minutes % 60
        if hours < 24 { return "\(hours) h" + (restMinutes > 0 ? " \(restMinutes) min" : "") }
        return "\(hours / 24) d" + (hours % 24 > 0 ? " \(hours % 24) h" : "")
    }

    public static func running(_ job: ScheduledJob) -> Bool { job.runningSince != nil || job.runningNow }

    /// Running far longer than it usually takes; shown, never alerted.
    public static func runningLong(_ job: ScheduledJob, now: Double) -> Bool {
        guard let since = job.runningSince, let usual = job.usual, usual > 0 else { return false }
        let elapsed = now - since
        return elapsed > usual * longRunFactor && elapsed > usual + longRunMargin
    }

    public static func frequent(_ job: ScheduledJob) -> Bool {
        guard let every = job.every else { return false }
        return every > 0 && every < frequentSeconds
    }

    /// Why a failed job raises no alert, apart from the user's choice; nil when it does.
    public static func unwarned(_ job: ScheduledJob, now: Double) -> String? {
        guard job.state == "failed" else { return nil }
        if job.scheduled == false { return "It is no longer scheduled" }
        if let ended = job.ended ?? job.last, now - ended > staleFailureSeconds {
            return "Not warned about: the failure is more than a week old"
        }
        if frequent(job), let streak = job.streak, streak < 2 { return "Not warned about until it fails twice in a row" }
        // A retry in progress is not a failure yet; jobs that run every few minutes are left out, or they would
        // clear and alert again at every run.
        if running(job) && !frequent(job) { return "Running again after a failed run: a problem again only if this run fails too" }
        return nil
    }

    /// A failed scheduled job is a problem unless it is no longer scheduled, the user said not to warn about it,
    /// the failure is more than a week old, a frequent job has failed only once, or it is running again.
    public static func alerting(_ job: ScheduledJob, quiet: Set<String> = [], now: Double) -> Bool {
        job.state == "failed" && !quiet.contains(job.id) && unwarned(job, now: now) == nil
    }

    /// Worded once per job, so a job that keeps failing is one problem and one notification.
    public static func issue(_ job: ScheduledJob) -> String { "Scheduled job failed: " + title(job) }

    public static func exitText(_ job: ScheduledJob) -> String? {
        if let signal = job.exitSignal {
            return ["SIGSEGV": "crashed (invalid memory access)", "SIGABRT": "stopped itself (abort)",
                    "SIGILL": "crashed (invalid instruction)", "SIGBUS": "crashed (bus error)",
                    "SIGFPE": "crashed (arithmetic error)"][signal] ?? "ended by " + signal
        }
        if let code = job.exitCode, code != 0 { return "exit status \(code)" }
        return job.result.flatMap { results[$0] }
    }

    /// What happened at the last run, in one line.
    public static func outcomeText(_ job: ScheduledJob, now: Double, calendar: Calendar = .current) -> String {
        func when(_ moment: Double?) -> String? { whenText(moment, now: now, calendar: calendar) }
        if job.scheduled == false {
            let lead = job.scope == "launchd" ? "Not loaded" : "Not scheduled: its timer is stopped"
            return lead + (when(job.last).map { " · last ran " + $0 } ?? "")
        }
        if running(job) {
            var text: String
            if let since = job.runningSince {
                text = "Running for " + (lengthText(now - since) ?? "a while") + " (started " + (when(since) ?? "earlier") + ")"
                if let usual = lengthText(job.usual) { text += " · usually takes " + usual }
            } else {
                text = "Running now"
            }
            if job.state == "failed" { text += " · the run before failed" }
            return text
        }
        let ended = when(job.ended ?? job.last)
        switch job.state {
        case "failed":
            var parts = ["Failed " + (ended ?? "at its last run")]
            if let how = exitText(job) { parts[0] += " (" + how + ")" }
            if let streak = job.streak, streak > 1 { parts.append("\(streak)" + (job.streakCapped ? "+" : "") + " runs in a row") }
            if let good = job.lastSuccess {
                parts.append("last good run " + (when(good) ?? ""))
            } else if let streak = job.streak, streak > 1, let since = job.failingSince {
                parts.append("no good run since at least " + (when(since) ?? ""))
            }
            return parts.joined(separator: " · ")
        case "ok":
            if job.scope == "launchd" { return ended.map { "Last wrote its log " + $0 } ?? "Ran without errors" }
            return "Succeeded " + (ended ?? "at its last run") + (lengthText(job.seconds).map { " · took " + $0 } ?? "")
        default:
            let last = when(job.last)
            if job.scope == "launchd" { return last.map { "Last wrote its log " + $0 } ?? "No run recorded" }
            return last.map { "Last ran " + $0 + " · result not recorded" } ?? "No run recorded yet"
        }
    }

    public static func nextText(_ job: ScheduledJob, now: Double, calendar: Calendar = .current) -> String? {
        guard job.scheduled != false, let next = job.next, next > 0 else { return nil }
        if let every = job.every, every > 0, every <= constantSeconds { return nil }
        if next <= now { return "due now" }
        return whenText(next, now: now, calendar: calendar).map { "next " + $0 }
    }

    /// The failure's likely reason, on one line and at most 200 characters.
    public static func reason(_ job: ScheduledJob) -> String? {
        guard job.state == "failed", let raw = job.reason else { return nil }
        let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        if text.count <= maxReason { return text }
        let head = String(text.prefix(maxReason))
        let cut = head.range(of: " ", options: .backwards).map { String(head[..<$0.lowerBound]) } ?? head
        let kept = cut.count > maxReason / 2 ? cut : head
        return kept.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "…"
    }

    /// Shown on a computer's page before the system's own jobs: the user's jobs, and any that failed or runs long.
    public static func notable(_ job: ScheduledJob, now: Double) -> Bool {
        job.backup != nil || own(job) || job.state == "failed" || runningLong(job, now: now)
    }

    public enum Tone: String, Sendable { case warning, accent, good, none }

    public static func tone(_ job: ScheduledJob, quiet: Set<String> = [], now: Double) -> Tone {
        if alerting(job, quiet: quiet, now: now) || runningLong(job, now: now) { return .warning }
        if running(job) { return .accent }
        if let backup = job.backup, backup.status != "verified" { return .none }
        return job.state == "ok" ? .good : .none
    }
}

/// One computer's jobs as the Scheduled jobs page needs them.
public struct JobHost: Sendable {
    public let id: String
    public let name: String
    public let quiet: Set<String>
    public let jobs: [ScheduledJob]
    /// Out of reach or not read this round: its list is shown, but what it says is not news.
    public let stale: Bool

    public init(id: String, name: String, quiet: Set<String>, jobs: [ScheduledJob], stale: Bool) {
        self.id = id; self.name = name; self.quiet = quiet; self.jobs = jobs; self.stale = stale
    }
}

public struct JobRow: Identifiable, Sendable {
    public var id: String { hostID + "\u{1F}" + job.id }
    public let hostID: String
    public let hostName: String
    public let job: ScheduledJob
    public let own: Bool
    public let alerting: Bool
    public let quiet: Bool
    public let running: Bool
    public let long: Bool
    public let stale: Bool
}

public struct JobTable: Sendable {
    public var rows: [JobRow] = []
    public var failed = 0, quiet = 0, ok = 0, unknown = 0, running = 0, long = 0, due = 0, own = 0
    public var computers = 0
    public var next: JobRow?

    public init() {}

    /// Every job on every computer, with counts (fleetlight-linux `jobs.fleet`).
    public init(hosts: [JobHost], now: Double) {
        for host in hosts {
            if !host.jobs.isEmpty { computers += 1 }
            for job in host.jobs {
                let warn = JobWording.alerting(job, quiet: host.quiet, now: now) && !host.stale
                let row = JobRow(
                    hostID: host.id, hostName: host.name, job: job, own: JobWording.own(job), alerting: warn,
                    quiet: job.state == "failed" && !warn, running: !host.stale && JobWording.running(job),
                    long: !host.stale && JobWording.runningLong(job, now: now), stale: host.stale
                )
                rows.append(row)
                own += row.own ? 1 : 0
                if row.alerting { failed += 1 } else if row.quiet { quiet += 1 } else if job.state == "ok" { ok += 1 } else { unknown += 1 }
                running += row.running ? 1 : 0
                long += row.long ? 1 : 0
                if let next = job.next, now <= next, next <= now + 86_400, job.scheduled != false { due += 1 }
            }
        }
        next = rows.filter { $0.own && ($0.job.next ?? 0) > now && $0.job.scheduled != false }
            .min { ($0.job.next ?? 0) < ($1.job.next ?? 0) }
    }

    public var headline: (text: String, attention: Bool) {
        if failed > 0 { return (failed == 1 ? "1 scheduled job is failing" : "\(failed) scheduled jobs are failing", true) }
        if long > 0 {
            return (long == 1 ? "1 job is running much longer than usual" : "\(long) jobs are running much longer than usual", true)
        }
        if rows.isEmpty { return ("No scheduled jobs found", false) }
        return ("Every scheduled job ran well", false)
    }

    /// The sidebar's line under Scheduled jobs.
    public func summary(now: Double, calendar: Calendar = .current) -> String {
        if failed > 0 { return failed == 1 ? "1 failing" : "\(failed) failing" }
        if rows.isEmpty { return "None found yet" }
        if let moment = next?.job.next {
            let soon = moment - now < 20 * 3600
            return "All ran well · next " + JobWording.formatted(moment, soon ? "HH:mm" : "EEE HH:mm", calendar)
        }
        return "All ran well"
    }
}

// MARK: - Crashes

public struct CrashItem: Codable, Equatable, Sendable {
    public var at: Double
    public var name: String
    public var signal: Int?
    public var command: String?
    public var unit: String?

    public init(at: Double, name: String, signal: Int? = nil, command: String? = nil, unit: String? = nil) {
        self.at = at; self.name = name; self.signal = signal; self.command = command; self.unit = unit
    }
}

/// Programs that crashed since the computer started, newest first, and its out-of-memory kills.
public struct CrashSummary: Codable, Equatable, Sendable {
    public var since: Double?
    public var items: [CrashItem]
    public var count: Int
    public var oomKills: Int?

    public init(since: Double?, items: [CrashItem], count: Int, oomKills: Int?) {
        self.since = since; self.items = items; self.count = count; self.oomKills = oomKills
    }

    public static func parse(_ object: [String: Any]?) -> CrashSummary? {
        guard let object else { return nil }
        let items: [CrashItem] = (object["items"] as? [Any] ?? []).compactMap { value in
            guard let item = value as? [String: Any], let at = jsonNumber(item["at"]) else { return nil }
            return CrashItem(at: at, name: jsonText(item["name"]) ?? "A program",
                             signal: jsonNumber(item["signal"]).map { Int($0) },
                             command: jsonText(item["command"]), unit: jsonText(item["unit"]))
        }
        return CrashSummary(since: jsonNumber(object["since"]), items: items,
                            count: jsonNumber(object["count"]).map { Int($0) } ?? items.count,
                            oomKills: jsonNumber(object["oom_kills"]).map { Int($0) })
    }
}

/// Crashes of one program doing one thing.
public struct CrashGroup: Equatable, Sendable, Identifiable {
    public var id: String { name + "\u{1F}" + (command ?? "") }
    public let name: String
    public let command: String?
    public var count: Int
    public var last: Double
    public var times: [Double]
    public var reason: String?
    public var origin: String?
}

/// The Linux app's wording of crashes (fleetlight-linux timeline.py).
public enum CrashWording {
    /// Crashes newer than this count as today's problem.
    public static let window: Double = 86_400
    static let signals = [4: "invalid instruction", 5: "trap", 6: "stopped itself (abort)", 7: "bus error",
                          8: "arithmetic error", 9: "killed", 11: "invalid memory access", 31: "bad system call"]

    public static func reason(signal: Int?) -> String? {
        guard let signal else { return nil }
        return signals[signal] ?? "signal \(signal)"
    }

    /// Where the program was started: a login session, or the service it ran in.
    public static func origin(unit: String?) -> String? {
        guard let unit, !unit.isEmpty else { return nil }
        let range = NSRange(unit.startIndex..., in: unit)
        if let session = try? NSRegularExpression(pattern: "^session-\\w+\\.scope$"), session.firstMatch(in: unit, range: range) != nil {
            return "a login session (terminal or SSH)"
        }
        if let app = try? NSRegularExpression(pattern: "^app-(.+?)(?:@[\\w-]+)?\\.(?:scope|service)$"),
           let match = app.firstMatch(in: unit, range: range), let name = Range(match.range(at: 1), in: unit) {
            return "the desktop (" + unit[name].replacingOccurrences(of: "\\x2d", with: "-") + ")"
        }
        return unit
    }

    /// What the program was running, on one line and short enough to read.
    public static func command(_ raw: String?, limit: Int = 160) -> String? {
        guard let raw else { return nil }
        var text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("$'") && text.hasSuffix("'") && text.count >= 3 {
            text = String(text.dropFirst(2).dropLast())
        } else if text.hasPrefix("$'") {
            text = String(text.dropFirst(2))
        }
        return text.count <= limit ? text : String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Crashes of one program doing one thing, newest first: a shell restart and its crash reporter stay apart.
    public static func groups(_ items: [CrashItem], limit: Int = 6) -> [CrashGroup] {
        var found: [String: CrashGroup] = [:]
        for item in items {
            let shown = command(item.command)
            let key = item.name + "\u{1F}" + (shown ?? "")
            var group = found[key] ?? CrashGroup(name: item.name, command: shown, count: 0, last: 0, times: [], reason: nil, origin: nil)
            group.count += 1
            group.times.append(item.at)
            if item.at >= group.last {
                group.last = item.at
                group.reason = reason(signal: item.signal) ?? group.reason
                group.origin = origin(unit: item.unit) ?? group.origin
            }
            found[key] = group
        }
        return Array(found.values.sorted { $0.last > $1.last }.prefix(limit))
    }

    /// One line under a crashed program: why it stopped, what it was running, where it was started.
    public static func cause(_ group: CrashGroup) -> String {
        [group.reason, group.command != group.name ? group.command : nil, group.origin.map { "from " + $0 }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// A crash written out for pasting somewhere it can be diagnosed.
    public static func report(hostName: String, system: String?, group: CrashGroup, calendar: Calendar = .current) -> String {
        let times = group.times.sorted()
        func stamp(_ moment: Double) -> String { JobWording.formatted(moment, "EEE dd MMM HH:mm", calendar) }
        var lines = [group.name + " crashed on " + hostName + (system.map { " (" + $0 + ")" } ?? "")]
        lines.append("Times: \(group.count), " + (times.count > 1 ? stamp(times[0]) + " to " : "") + stamp(times.last ?? group.last))
        if let reason = group.reason { lines.append("How it stopped: " + reason) }
        if let command = group.command { lines.append("It was running: " + command) }
        if let origin = group.origin { lines.append("Started from: " + origin) }
        lines.append(system == "Darwin" ? "More on that computer: Console › Crash Reports" : "More on that computer: coredumpctl info " + group.name)
        return lines.joined(separator: "\n")
    }

    /// Programs that crashed in the last day and were not dismissed, newest first.
    public static func recent(_ items: [CrashItem], seenUntil: Double = 0, now: Double) -> [CrashGroup] {
        groups(items.filter { now - $0.at <= window && $0.at > seenUntil }, limit: 20)
    }
}

// MARK: - One reading of a computer

/// Linux package changes, as the package manager's log recorded its latest transaction.
public struct PackageActivity: Codable, Equatable, Sendable {
    public var at: Double
    public var changes: [String]
    public var count: Int

    public init(at: Double, changes: [String], count: Int) { self.at = at; self.changes = changes; self.count = count }
}

/// What the shared probe found on one computer.
public struct FleetWatchReading: Codable, Equatable, Sendable {
    public var hostID: String
    public var checkedAt: Double
    public var system: String?
    public var distribution: String?
    public var bootID: String?
    public var uptime: Double?
    /// nil where the computer has no scheduler Fleetlight can ask.
    public var jobs: [ScheduledJob]?
    public var crashes: CrashSummary?
    public var packages: PackageActivity?
    /// Installed versions by the Linux app's kinds: cli, claude, agy, opencode, grok, desktop, grokbot, tailscale.
    public var versions: [String: String]

    public init(hostID: String, checkedAt: Double, system: String? = nil, distribution: String? = nil, bootID: String? = nil,
                uptime: Double? = nil, jobs: [ScheduledJob]? = nil, crashes: CrashSummary? = nil,
                packages: PackageActivity? = nil, versions: [String: String] = [:]) {
        self.hostID = hostID; self.checkedAt = checkedAt; self.system = system; self.distribution = distribution
        self.bootID = bootID; self.uptime = uptime; self.jobs = jobs; self.crashes = crashes; self.packages = packages
        self.versions = versions
    }

    public var systemDisplayName: String? {
        guard system == "Darwin" else { return distribution ?? system }
        guard let distribution, !distribution.isEmpty else { return "macOS" }
        return distribution.hasPrefix("macOS") ? distribution : "macOS " + distribution
    }

    /// When the computer started, from its uptime at the moment of the check.
    public var bootedAt: Double? { uptime.map { checkedAt - $0 } }

    public static let marker = "FLEETLIGHT_V1="

    /// The probe's receipt: the line after the marker, checked against the nonce it was sent.
    public static func parse(output: String, nonce: String, hostID: String) -> FleetWatchReading? {
        guard let line = output.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(marker) }),
              let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(marker.count).utf8)) as? [String: Any],
              object["nonce"] as? String == nonce, jsonNumber(object["schema"]) == 1 else { return nil }
        return parse(object, hostID: hostID)
    }

    public static func parse(_ object: [String: Any], hostID: String) -> FleetWatchReading {
        var versions: [String: String] = [:]
        for (kind, key) in [("cli", "codex"), ("claude", "claude"), ("agy", "agy"), ("opencode", "opencode"), ("grok", "grok")] {
            if let text = jsonText(object[key]) { versions[kind] = text }
        }
        for (kind, key) in [("desktop", "chatgpt"), ("grokbot", "grokbot"), ("tailscale", "tailscale")] {
            if let text = jsonText((object[key] as? [String: Any])?["version"]) { versions[kind] = text }
        }
        var packages: PackageActivity?
        if let activity = object["package_activity"] as? [String: Any], let at = jsonNumber(activity["at"]) {
            let changes = (activity["changes"] as? [Any] ?? []).compactMap { $0 as? String }
            packages = PackageActivity(at: at, changes: changes, count: jsonNumber(activity["count"]).map { Int($0) } ?? changes.count)
        }
        let jobs = (object["scheduled_jobs"] as? [Any]).map { $0.compactMap { ($0 as? [String: Any]).flatMap(ScheduledJob.parse) } }
        return FleetWatchReading(
            hostID: hostID,
            checkedAt: jsonNumber(object["checked_at"]) ?? Date().timeIntervalSince1970,
            system: jsonText(object["os"]),
            distribution: jsonText(object["distribution"]),
            bootID: jsonText(object["boot_id"]),
            uptime: jsonNumber(object["uptime"]),
            jobs: jobs,
            crashes: CrashSummary.parse(object["crashes"] as? [String: Any]),
            packages: packages,
            versions: versions
        )
    }
}

// MARK: - Timeline

public struct TimelineEntry: Codable, Equatable, Sendable, Identifiable {
    public var time: Double
    public var host: String
    /// problem, cleared, crash, install, restart, offline, online
    public var kind: String
    public var title: String
    public var detail: String?
    public var key: String?

    public var id: String { key ?? "\(host)\u{1F}\(kind)\u{1F}\(time)\u{1F}\(title)" }

    public init(time: Double, host: String, kind: String, title: String, detail: String? = nil, key: String? = nil) {
        self.time = time; self.host = host; self.kind = kind; self.title = title; self.detail = detail; self.key = key
    }
}

/// What a computer looked like at its last reading, to tell what changed.
public struct TimelineHostState: Codable, Equatable, Sendable {
    public var bootID: String?
    public var bootedAt: Double?
    public var versions: [String: String] = [:]
    /// Jobs alerting at the last reading: id to the problem's wording.
    public var failingJobs: [String: String] = [:]
    public var oomKills: Int?
    public var packagesAt: Double?

    public init() {}
}

/// Names of programs as the Linux app's Software page and installs use them.
public let softwareNames: [String: String] = [
    "cli": "Codex CLI", "claude": "Claude CLI", "agy": "Antigravity CLI", "opencode": "OpenCode", "grok": "Grok CLI",
    "desktop": "ChatGPT", "grokbot": "Grok Bot", "tailscale": "Tailscale", "system": "Linux packages",
]

/// What happened across the fleet, kept for two weeks (fleetlight-linux timeline.Journal). Outages and
/// problems the Mac app records as incidents are merged in when shown; this keeps what only the shared
/// probe sees: crashes, restarts, installs and failing scheduled jobs.
public struct TimelineJournal: Codable, Equatable, Sendable {
    public static let keep: Double = 14 * 86_400
    public static let limit = 2000

    public var entries: [TimelineEntry] = []
    public var state: [String: TimelineHostState] = [:]

    public init() {}

    private func index(of key: String) -> Int? { entries.lastIndex { $0.key == key } }

    @discardableResult
    public mutating func add(_ when: Double, host: String, kind: String, title: String, detail: String? = nil,
                             key: String? = nil, now: Double) -> Bool {
        if let key, let known = index(of: key) {
            if let detail, detail.count > (entries[known].detail ?? "").count {
                entries[known].detail = String(detail.prefix(400))
            }
            return false
        }
        guard now - when <= Self.keep else { return false }
        entries.append(TimelineEntry(time: when, host: host, kind: kind, title: String(title.prefix(200)),
                                     detail: detail.flatMap { $0.isEmpty ? nil : String($0.prefix(400)) }, key: key))
        return true
    }

    /// Compares one computer's reading with its last one and writes down what changed.
    public mutating func observe(_ reading: FleetWatchReading, quiet: Set<String> = [], now: Double,
                                 calendar: Calendar = .current) {
        let host = reading.hostID
        let known = state[host]
        var next = known ?? TimelineHostState()

        // Restarts: a new boot id on Linux; on a Mac, a start time that moved.
        if let booted = reading.bootedAt {
            let previousBoot = known?.bootedAt
            let changed: Bool
            if let id = reading.bootID {
                changed = known?.bootID.map { $0 != id } ?? false
            } else {
                changed = previousBoot.map { abs($0 - booted) > 120 } ?? false
            }
            if changed {
                let gap = previousBoot.map { booted - $0 }
                add(booted, host: host, kind: "restart", title: "Restarted",
                    detail: gap.flatMap { $0 >= 60 ? "The start before this one was " + Self.duration($0) + " earlier" : nil },
                    key: "restart:\(host):" + (reading.bootID ?? String(Int(booted / 60))), now: now)
            }
            if changed || previousBoot == nil {
                next.bootedAt = booted.rounded()
                next.oomKills = nil
            }
            next.bootID = reading.bootID ?? next.bootID
        }

        // Crashes, each one entry however often it is read again.
        if let crashes = reading.crashes {
            for item in crashes.items {
                let group = CrashGroup(name: item.name, command: CrashWording.command(item.command), count: 1, last: item.at,
                                       times: [item.at], reason: CrashWording.reason(signal: item.signal),
                                       origin: CrashWording.origin(unit: item.unit))
                add(item.at, host: host, kind: "crash", title: item.name + " crashed", detail: CrashWording.cause(group),
                    key: Self.crashKey(host: host, name: item.name, at: item.at, calendar: calendar), now: now)
            }
            if let kills = crashes.oomKills {
                if let before = next.oomKills, kills > before {
                    add(reading.checkedAt, host: host, kind: "crash", title: "Out of memory: a program was killed",
                        detail: kills - before > 1 ? "\(kills - before) programs were killed" : nil,
                        key: "oom:\(host):\(Int(reading.checkedAt))", now: now)
                }
                next.oomKills = kills
            }
        }

        // Installs: the latest package transaction, and programs whose version moved.
        if let packages = reading.packages, packages.at > (known?.packagesAt ?? 0) {
            let shown = packages.changes.prefix(4).map { $0.replacingOccurrences(of: " -> ", with: " → ") }
            let amount = max(packages.count, packages.changes.count)
            add(packages.at, host: host, kind: "install",
                title: amount > 0 ? "\(amount) package\(amount == 1 ? "" : "s") updated" : "Packages updated",
                detail: shown.joined(separator: ", ") + (amount > 4 ? " and \(amount - 4) more" : ""),
                key: "install:\(host):system:\(Int(packages.at))", now: now)
            next.packagesAt = packages.at
        }
        for (kind, version) in reading.versions {
            if let before = known?.versions[kind], before != version, let name = softwareNames[kind] {
                add(reading.checkedAt, host: host, kind: "install", title: "\(name) \(before) → \(version)",
                    key: "install:\(host):\(kind):\(version)", now: now)
            }
            next.versions[kind] = version
        }

        // Scheduled jobs that began or stopped failing.
        if let jobs = reading.jobs {
            var failing: [String: String] = [:]
            for job in jobs where JobWording.alerting(job, quiet: quiet, now: reading.checkedAt) {
                failing[job.id] = JobWording.issue(job)
            }
            if known != nil {
                for (id, line) in failing.sorted(by: { $0.key < $1.key }) where known?.failingJobs[id] == nil {
                    add(reading.checkedAt, host: host, kind: "problem", title: line, now: now)
                }
                for (id, line) in (known?.failingJobs ?? [:]).sorted(by: { $0.key < $1.key }) where failing[id] == nil {
                    add(reading.checkedAt, host: host, kind: "cleared", title: "Cleared: " + line, now: now)
                }
            }
            next.failingJobs = failing
        }
        state[host] = next
    }

    public mutating func trim(known: Set<String>? = nil, now: Double) {
        entries = Array(entries.filter { now - $0.time <= Self.keep && (known?.contains($0.host) ?? true) }
            .sorted { $0.time < $1.time }.suffix(Self.limit))
        if let known { state = state.filter { known.contains($0.key) } }
    }

    /// One crash, the same whether it was read now or before (to the minute).
    public static func crashKey(host: String, name: String, at: Double, calendar: Calendar = .current) -> String {
        "crash:\(host):\(name):" + JobWording.formatted(at, "yyyyMMddHHmm", calendar)
    }

    /// Short idle or streaming duration: 45 s, 12 min, 3 h, 2 d.
    public static func duration(_ value: Double) -> String {
        let seconds = max(0, Int(value))
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        if seconds < 2 * 86_400 { return "\(seconds / 3600) h" }
        return "\(seconds / 86_400) d"
    }
}

/// The Timeline page's grouping and the "while you were away" line (fleetlight-linux timeline.py).
public enum TimelineWording {
    public struct Filter: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let kinds: Set<String>?
    }

    public static let filters = [
        Filter(id: "all", title: "All", kinds: nil),
        Filter(id: "problem", title: "Problems", kinds: ["problem", "cleared", "brief"]),
        Filter(id: "crash", title: "Crashes", kinds: ["crash"]),
        Filter(id: "install", title: "Updates", kinds: ["install"]),
        Filter(id: "restart", title: "Restarts", kinds: ["restart"]),
        Filter(id: "connection", title: "Connection", kinds: ["offline", "online"]),
    ]

    public static func matching(_ entries: [TimelineEntry], filter: String = "all", host: String? = nil, since: Double = 0) -> [TimelineEntry] {
        let kinds = filters.first { $0.id == filter }?.kinds
        return entries.filter { (kinds?.contains($0.kind) ?? true) && (host == nil || $0.host == host) && $0.time >= since }
    }

    public struct Row: Identifiable, Sendable {
        public var id: String { day + "\u{1F}" + kind + "\u{1F}" + title + "\u{1F}" + detail + "\u{1F}" + hosts.joined(separator: ",") }
        public var time: Double
        public var first: Double
        public let kind: String
        public let title: String
        public let detail: String
        public var hosts: [String]
        public var count: Int
        public let day: String
        public var where_: String = ""
        public var times: Int = 1
    }

    /// Rows for the page, newest first. The same thing repeating on one day is one row with a count, and one
    /// release installed on several computers is one row naming them.
    public static func fold(_ entries: [TimelineEntry], names: [String: String], calendar: Calendar = .current) -> [Row] {
        var rows: [Row] = []
        var index: [String: Int] = [:]
        for entry in entries.sorted(by: { $0.time > $1.time }) {
            let day = JobWording.formatted(entry.time, "yyyy-MM-dd", calendar)
            let across = entry.kind == "install"
            // Blips differ in their figures and in how long each lasted: one row per problem and day.
            let key = entry.kind == "brief"
                ? [day, "brief", problemKey(entry.title), entry.host].joined(separator: "\u{1F}")
                : [day, entry.kind, entry.title, entry.detail ?? ""].joined(separator: "\u{1F}") + (across ? "" : "\u{1F}" + entry.host)
            if let found = index[key] {
                rows[found].count += 1
                rows[found].first = min(rows[found].first, entry.time)
                if !rows[found].hosts.contains(entry.host) { rows[found].hosts.append(entry.host) }
            } else {
                index[key] = rows.count
                rows.append(Row(time: entry.time, first: entry.time, kind: entry.kind, title: entry.title,
                                detail: entry.detail ?? "", hosts: [entry.host], count: 1, day: day))
            }
        }
        for position in rows.indices {
            let shown = rows[position].hosts.map { names[$0] ?? $0 }
            rows[position].where_ = shown.prefix(4).joined(separator: ", ") + (shown.count > 4 ? " and \(shown.count - 4) more" : "")
            rows[position].times = rows[position].hosts.count == 1 ? rows[position].count : 1
        }
        return rows
    }

    /// A problem's identity: its wording without the numbers, so a figure moving is not a new problem.
    public static func problemKey(_ line: String) -> String {
        line.replacingOccurrences(of: #"\d+([.,:]\d+)*"#, with: "#", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Title and detail of a folded brief row: the count goes in the detail, not after the figures.
    public static func briefText(_ row: Row) -> (title: String, detail: String) {
        row.times > 1 ? (row.title, "\(row.times) times, each cleared before it alerted") : (row.title, row.detail)
    }

    public static func dayLabel(_ day: String, now: Double = Date().timeIntervalSince1970, calendar: Calendar = .current) -> String {
        if day == JobWording.formatted(now, "yyyy-MM-dd", calendar) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: now)),
           day == JobWording.formatted(yesterday.timeIntervalSince1970, "yyyy-MM-dd", calendar) { return "Yesterday" }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = calendar
        parser.timeZone = calendar.timeZone
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: day) else { return day }
        return JobWording.formatted(date.timeIntervalSince1970 + 12 * 3600, "EEEE d MMMM", calendar)
    }

    /// Rows grouped under their day's name, newest day first.
    public static func days(_ rows: [Row], now: Double = Date().timeIntervalSince1970, calendar: Calendar = .current) -> [(label: String, rows: [Row])] {
        var grouped: [(day: String, rows: [Row])] = []
        for row in rows {
            if grouped.last?.day == row.day { grouped[grouped.count - 1].rows.append(row) } else { grouped.append((row.day, [row])) }
        }
        return grouped.map { (dayLabel($0.day, now: now, calendar: calendar), $0.rows) }
    }

    public static func counts(_ entries: [TimelineEntry], since: Double = 0) -> [String: Int] {
        var found = ["problem": 0, "crash": 0, "install": 0, "restart": 0]
        for entry in entries where entry.time >= since && found[entry.kind] != nil { found[entry.kind, default: 0] += 1 }
        return found
    }

    static func plural(_ amount: Int, _ word: String) -> String {
        "\(amount) \(word)" + (amount == 1 ? "" : word.hasSuffix("sh") ? "es" : "s")
    }

    /// What happened since a moment, in at most four short phrases; empty when nothing did.
    public static func digest(_ entries: [TimelineEntry], since: Double, names: [String: String]) -> [String] {
        let recent = entries.filter { $0.time >= since }.sorted { $0.time < $1.time }
        func whereText(_ kind: String) -> String {
            var hosts: [String] = []
            for entry in recent where entry.kind == kind && !hosts.contains(entry.host) { hosts.append(entry.host) }
            if hosts.count == 1 { return " on " + (names[hosts[0]] ?? hosts[0]) }
            return hosts.isEmpty ? "" : " on \(hosts.count) computers"
        }
        let found = counts(recent)
        var parts: [String] = []
        if let problems = found["problem"], problems > 0 { parts.append(plural(problems, "new problem") + whereText("problem")) }
        if let crashes = found["crash"], crashes > 0 { parts.append(plural(crashes, "crash") + whereText("crash")) }
        if let installs = found["install"], installs > 0 { parts.append(plural(installs, "update") + " installed") }
        if let restarts = found["restart"], restarts > 0 {
            let hosts = recent.filter { $0.kind == "restart" }.map { names[$0.host] ?? $0.host }
            let distinct = Set(hosts)
            parts.append(distinct.count == 1 ? hosts[0] + " restarted" : "\(distinct.count) computers restarted")
        }
        return parts
    }

    /// The sidebar's line under Timeline.
    public static func todaySummary(_ entries: [TimelineEntry], now: Double = Date().timeIntervalSince1970, calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let found = counts(entries, since: start)
        let parts = [("problem", "problem"), ("crash", "crash"), ("install", "update"), ("restart", "restart")]
            .compactMap { kind, word in (found[kind] ?? 0) > 0 ? plural(found[kind] ?? 0, word) : nil }
        return parts.isEmpty ? "Quiet today" : parts.prefix(3).joined(separator: " · ") + " today"
    }
}

// MARK: - Software, as the Fleetlight that runs updates sees it

/// One program on one computer on the Software page: current, ready (on the way), waiting (on its publisher
/// or the computer's packages), stuck (nothing is going to install it), absent, offline or unknown.
public struct SoftwareCell: Equatable, Sendable {
    public let kind: String
    public let name: String
    public let installed: String?
    public let latest: String?
    public let tone: String
    public let detail: String
    public let method: String?
}

public struct SoftwareHostRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let online: Bool
    public let checkedAt: Double?
    public let cells: [String: SoftwareCell]
    /// "macOS 27.3", "Omarchy 4.6.1": the release the computer runs.
    public var release: String? = nil
    /// The System column: what is waiting to be installed on the operating system.
    public var system: SystemUpdateInfo? = nil
}

/// Cells of one tone gathered by program and reason.
public struct SoftwareGroup: Identifiable, Equatable, Sendable {
    public var id: String { name + "\u{1F}" + detail }
    public let name: String
    public let latest: String?
    public let detail: String
    public let hosts: [String]
    public let installed: [String]
}

public struct SoftwareInstall: Identifiable, Equatable, Sendable {
    public var id: String { title + "\u{1F}\(at)" }
    public let at: Double
    public let title: String
    public let hosts: [String]
    public let packages: Int?
}

/// The Software page and automatic-update state from another Fleetlight's phone feed (fleetlight-linux's
/// `software` summary and each computer's `applications`). Only the Fleetlight that installs updates knows
/// whether a release will install itself, so the Mac shows its view rather than guessing.
public struct CompanionSoftware: Equatable, Sendable {
    public static let columns: [(kind: String, title: String)] = [
        ("cli", "Codex"), ("claude", "Claude"), ("agy", "Antigravity"), ("opencode", "OpenCode"), ("grok", "Grok"),
        ("desktop", "ChatGPT"), ("grokbot", "Grok Bot"), ("tailscale", "Tailscale"),
    ]

    public let source: String?
    public let generatedAt: Double?
    public let automaticUpdates: Bool?
    public let headline: String
    public let attention: Bool
    public let counts: [String: Int]
    public let ready: [SoftwareGroup]
    public let stuck: [SoftwareGroup]
    public let waiting: [SoftwareGroup]
    public let recent: [SoftwareInstall]
    public let hosts: [SoftwareHostRow]

    /// Columns for programs somebody has installed.
    public var shownColumns: [(kind: String, title: String)] {
        Self.columns.filter { column in hosts.contains { $0.cells[column.kind].map { $0.installed != nil || $0.tone != "absent" } ?? false } }
    }

    public var summary: String {
        var parts: [String] = []
        if let stuck = counts["stuck"], stuck > 0 { parts.append("\(stuck) not updating") }
        if let ready = counts["ready"], ready > 0 { parts.append("\(ready) on the way") }
        if let waiting = counts["waiting"], waiting > 0 { parts.append("\(waiting) waiting") }
        return parts.prefix(2).joined(separator: " · ").isEmpty ? "All up to date" : parts.prefix(2).joined(separator: " · ")
    }

    /// The companion counts a Mac awaiting local approval as a stuck update.
    /// These Macs have their own controls and status above the table.
    public func separatingMacUpdates(_ stages: [String: MacUpdateStage]) -> CompanionSoftware {
        guard !stages.isEmpty else { return self }
        var adjusted = counts
        let names = Dictionary(grouping: hosts, by: \.name)
        let rows = hosts.map { original -> SoftwareHostRow in
            guard original.online, let stage = stages[original.id], names[original.name]?.count == 1 else { return original }
            var row = original
            if let tone = row.system?.tone, (adjusted[tone] ?? 0) > 0 {
                adjusted[tone, default: 0] -= 1
            }
            row.system = stage.systemUpdate(checkedAt: Date(timeIntervalSince1970: stage.timestamp))
            return row
        }
        func remaining(_ groups: [SoftwareGroup]) -> [SoftwareGroup] {
            groups.compactMap { item in
                guard item.name == "macOS" else { return item }
                let others = item.hosts.filter { name in
                    guard let matches = names[name], matches.count == 1, let row = matches.first else { return true }
                    return !row.online || stages[row.id] == nil
                }
                guard !others.isEmpty else { return nil }
                return SoftwareGroup(name: item.name, latest: item.latest, detail: item.detail, hosts: others, installed: item.installed)
            }
        }
        let title = adjusted["ready", default: 0] + adjusted["waiting", default: 0] + adjusted["stuck", default: 0] > 0
            ? "" : "macOS updates"
        return CompanionSoftware(source: source, generatedAt: generatedAt, automaticUpdates: automaticUpdates,
                                 headline: title, attention: adjusted["stuck", default: 0] > 0, counts: adjusted,
                                 ready: remaining(ready), stuck: remaining(stuck), waiting: remaining(waiting),
                                 recent: recent, hosts: rows)
    }

    /// The updater can keep publishing an old inventory while another download runs.
    /// Keep its release targets and policy. Only a newer observation of the exact
    /// target on the same computer can settle a pending update.
    public func reconciling(with readings: [String: FleetWatchReading], now: Double) -> CompanionSoftware {
        let byName = Dictionary(grouping: hosts, by: \.name)
        var counts = self.counts
        var confirmed: [(host: String, cell: SoftwareCell)] = []
        let rows = hosts.map { row -> SoftwareHostRow in
            // The feed identifies group members by display name, not ID.
            guard row.online, byName[row.name]?.count == 1,
                  let checkedAt = row.checkedAt ?? generatedAt,
                  let reading = readings[row.id], reading.hostID == row.id,
                  reading.checkedAt > checkedAt, reading.checkedAt <= now else { return row }
            var cells = row.cells
            for (kind, cell) in row.cells {
                guard ["stuck", "ready", "waiting"].contains(cell.tone),
                      let count = counts[cell.tone], count > 0,
                      let installed = cell.installed, let target = cell.latest,
                      installed != target, reading.versions[kind] == target else { continue }
                confirmed.append((row.name, cell))
                cells[kind] = SoftwareCell(kind: kind, name: cell.name, installed: target, latest: target,
                                           tone: "current", detail: "Up to date · verified by this Mac", method: cell.method)
                counts[cell.tone] = count - 1
                counts["current", default: 0] += 1
            }
            return SoftwareHostRow(id: row.id, name: row.name, online: row.online, checkedAt: row.checkedAt, cells: cells,
                                   release: row.release, system: row.system)
        }
        guard !confirmed.isEmpty else { return self }

        func remaining(_ groups: [SoftwareGroup], tone: String) -> [SoftwareGroup] {
            groups.compactMap { group in
                let names = group.hosts.filter { name in
                    !confirmed.contains { $0.host == name && $0.cell.name == group.name
                        && $0.cell.latest == group.latest && $0.cell.tone == tone }
                }
                guard names.count != group.hosts.count else { return group }
                guard !names.isEmpty else { return nil }
                let versions = group.installed.filter { version in
                    names.contains { name in
                        byName[name]?.first?.cells.values.contains {
                            $0.name == group.name && $0.tone == tone && $0.installed == version
                        } == true
                    }
                }
                return SoftwareGroup(name: group.name, latest: group.latest, detail: group.detail, hosts: names, installed: versions)
            }
        }
        return CompanionSoftware(source: source, generatedAt: generatedAt, automaticUpdates: automaticUpdates,
                                 headline: "", attention: (counts["stuck"] ?? 0) > 0, counts: counts,
                                 ready: remaining(ready, tone: "ready"), stuck: remaining(stuck, tone: "stuck"),
                                 waiting: remaining(waiting, tone: "waiting"), recent: recent, hosts: rows)
    }

    public static func parse(feed: [String: Any]) -> CompanionSoftware? {
        guard let software = feed["software"] as? [String: Any] else { return nil }
        let observer = feed["observer"] as? [String: Any]
        func groups(_ key: String) -> [SoftwareGroup] {
            (software[key] as? [Any] ?? []).compactMap { value in
                guard let item = value as? [String: Any], let name = jsonText(item["name"]) else { return nil }
                return SoftwareGroup(name: name, latest: jsonText(item["latest"]), detail: jsonText(item["detail"]) ?? "",
                                     hosts: (item["hosts"] as? [Any] ?? []).compactMap { $0 as? String },
                                     installed: (item["installed"] as? [Any] ?? []).compactMap { $0 as? String })
            }
        }
        let recent: [SoftwareInstall] = (software["recent"] as? [Any] ?? []).compactMap { value in
            guard let item = value as? [String: Any], let title = jsonText(item["title"]),
                  let at = AgentQuotaParser.date(fromISO: item["at"]) else { return nil }
            return SoftwareInstall(at: at.timeIntervalSince1970, title: title,
                                   hosts: (item["hosts"] as? [Any] ?? []).compactMap { $0 as? String },
                                   packages: jsonNumber(item["packages"]).map { Int($0) })
        }
        let hosts: [SoftwareHostRow] = (feed["hosts"] as? [Any] ?? []).compactMap { value in
            guard let host = value as? [String: Any], let id = jsonText(host["id"]) else { return nil }
            var cells: [String: SoftwareCell] = [:]
            for entry in host["applications"] as? [Any] ?? [] {
                guard let item = entry as? [String: Any], let kind = jsonText(item["kind"]) else { continue }
                cells[kind] = SoftwareCell(kind: kind, name: jsonText(item["name"]) ?? softwareNames[kind] ?? kind,
                                           installed: jsonText(item["installed"]), latest: jsonText(item["latest"]),
                                           tone: jsonText(item["tone"]) ?? "unknown", detail: jsonText(item["detail"]) ?? "",
                                           method: jsonText(item["method"]))
            }
            let status = jsonText(host["status"]) ?? jsonText(host["state"]) ?? ""
            let system = SystemUpdateInfo.parse(host["systemUpdate"])
            return SoftwareHostRow(id: id, name: jsonText(host["name"]) ?? id,
                                   online: ["online", "attention"].contains(status),
                                   checkedAt: AgentQuotaParser.date(fromISO: host["checkedAt"])?.timeIntervalSince1970, cells: cells,
                                   release: system?.release ?? jsonText(host["operatingSystem"]), system: system)
        }
        var counts: [String: Int] = [:]
        for (key, value) in software["counts"] as? [String: Any] ?? [:] { counts[key] = jsonNumber(value).map { Int($0) } }
        return CompanionSoftware(
            source: jsonText(observer?["name"]) ?? jsonText(observer?["id"]),
            generatedAt: AgentQuotaParser.date(fromISO: feed["generatedAt"])?.timeIntervalSince1970,
            automaticUpdates: feed["automaticUpdates"] as? Bool,
            headline: jsonText(software["headline"]) ?? "",
            attention: jsonText(software["tone"]) == "attention",
            counts: counts, ready: groups("ready"), stuck: groups("stuck"), waiting: groups("waiting"),
            recent: recent, hosts: hosts
        )
    }
}
