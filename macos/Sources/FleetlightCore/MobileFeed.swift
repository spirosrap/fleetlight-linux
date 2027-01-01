import Foundation

public struct MobileFeedObserver: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let appVersion: String
    public let status: String
    public let lastRefreshDurationMilliseconds: Int?

    public init(
        id: String,
        name: String,
        appVersion: String,
        status: String = "reporting",
        lastRefreshDurationMilliseconds: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.appVersion = appVersion
        self.status = status
        self.lastRefreshDurationMilliseconds = lastRefreshDurationMilliseconds
    }
}
public struct MobileFeedSummary: Codable, Equatable, Sendable {
    public let total: Int
    public let online: Int
    public let offline: Int
    public let accessIssues: Int
    public let slowConnections: Int
    public let alerts: Int
    public let updatesAvailable: Int
    public let restartRequired: Int

    public init(
        total: Int,
        online: Int,
        offline: Int,
        accessIssues: Int,
        slowConnections: Int,
        alerts: Int,
        updatesAvailable: Int,
        restartRequired: Int
    ) {
        self.total = total
        self.online = online
        self.offline = offline
        self.accessIssues = accessIssues
        self.slowConnections = slowConnections
        self.alerts = alerts
        self.updatesAvailable = updatesAvailable
        self.restartRequired = restartRequired
    }
}

public struct MobileFeedService: Codable, Equatable, Sendable {
    public let kind: String
    public let name: String
    public let state: String
    public let detail: String

    public init(kind: String, name: String, state: String, detail: String) {
        self.kind = kind
        self.name = name
        self.state = state
        self.detail = detail
    }
}

public struct MobileFeedWarning: Codable, Equatable, Sendable {
    public let kind: String
    public let title: String
    public let detail: String

    public init(kind: String, title: String, detail: String) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

/// The same optional, read-only job summary as the Linux observer. Keep the underlying
/// timer, commands and full journal on the observer.
public struct MobileFeedScheduledJob: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let custom: Bool
    public let scheduled: Bool?
    public let state: String
    public let lastResult: String
    public let alerting: Bool
    public let quiet: Bool
    public let schedule: String
    public let detail: String
    public let reason: String?
    public let lastRunAt: Date?
    public let nextRunAt: Date?
    public let failuresInARow: Int?
    public let lastSuccessAt: Date?
    public let backup: BackupCheck?
    public let runningLong: Bool?

    private init(_ job: ScheduledJob, quietJobs: Set<String>, now: Double) {
        func date(_ seconds: Double?) -> Date? {
            guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
        id = MobileFeedSanitizer.redact(job.id)
        name = MobileFeedSanitizer.redact(JobWording.title(job))
        backup = job.backup
        custom = JobWording.own(job)
        scheduled = job.scheduled
        lastResult = job.state ?? "unknown"
        state = JobWording.running(job) ? "running" : lastResult
        quiet = quietJobs.contains(job.id)
        alerting = JobWording.alerting(job, quiet: quietJobs, now: now)
        schedule = MobileFeedSanitizer.redact(JobWording.scheduleText(job))
        detail = MobileFeedSanitizer.redact(JobWording.outcomeText(job, now: now))
        if let message = JobWording.reason(job) {
            reason = MobileFeedSanitizer.jobReason(message)
        } else if job.state == "failed" && job.result == "dependency" {
            reason = "A required service or mount was unavailable."
        } else {
            reason = nil
        }
        lastRunAt = date(job.last)
        nextRunAt = job.scheduled == false ? nil : date(job.next)
        failuresInARow = job.state == "failed" ? job.streak : nil
        lastSuccessAt = date(job.lastSuccess)
        runningLong = JobWording.runningLong(job, now: now) ? true : nil
    }

    public static func rows(_ jobs: [ScheduledJob], quiet: Set<String>, now: Double) -> [Self] {
        let rows = jobs.filter { JobWording.notable($0, now: now) }
            .map { Self($0, quietJobs: quiet, now: now) }
            .sorted { a, b in
                if a.alerting != b.alerting { return a.alerting }
                if (a.backup != nil) != (b.backup != nil) { return a.backup != nil }
                if (a.state == "running") != (b.state == "running") { return a.state == "running" }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        return Array(rows.prefix(24))
    }
}

public struct MobileFeedHost: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let platform: String
    public let state: String
    public let status: String
    public let detail: String
    public let checkedAt: Date?
    public let issueTypes: [String]
    public let health: Int?
    public let pingMs: Int?
    public let jitterMs: Int?
    public let packetLossPercent: Double?
    public let sshReadyMs: Int?
    public let fullProbeMs: Int?
    public let operatingSystem: String?
    public let bootDescription: String?
    public let diskPercent: Int?
    public let memoryPercent: Int?
    public let loadAverage: Double?
    public let codexCliVersion: String?
    public let claudeCliVersion: String?
    public let cpuCount: Int?
    public let swapPercent: Int?
    public let cpuTemperatureCelsius: Int?
    public let batteryPercent: Int?
    public let batteryState: String?
    public let failedUnitCount: Int?
    public let topProcess: String?
    public let codexDesktopAppPlatform: String?
    public let codexDesktopAppProvider: String?
    public let codexDesktopAppVersion: String?
    public let codexDesktopAppBuild: String?
    public let codexDesktopAppAvailableVersion: String?
    public let codexDesktopAppUpdateAvailable: Bool?
    public let codexDesktopAppState: String?
    public let codexDesktopAppCheckedAt: Date?
    // Legacy aliases retained for older Android clients.
    public let codexMacAppVersion: String?
    public let codexMacAppBuild: String?
    public let fleetlightVersion: String?
    public let isPinned: Bool?
    public let restartRequired: Bool?
    public let services: [MobileFeedService]
    public let warnings: [MobileFeedWarning]
    public let scheduledJobs: [MobileFeedScheduledJob]?
    public let systemUpdate: SystemUpdateInfo?
    /// Problems seen but not alerting yet (Fleetlight 5.9 / Linux 0.18 schema addition).
    public let settling: [MobileFeedSettling]?
    /// Set while the machine is being retried; the rest of the entry is its last check that reached it.
    public let reachability: MobileFeedReachability?

    public init(
        id: String,
        name: String,
        platform: String,
        state: String,
        status: String,
        detail: String,
        checkedAt: Date? = nil,
        issueTypes: [String] = [],
        health: Int? = nil,
        pingMs: Int? = nil,
        jitterMs: Int? = nil,
        packetLossPercent: Double? = nil,
        sshReadyMs: Int? = nil,
        fullProbeMs: Int? = nil,
        operatingSystem: String? = nil,
        bootDescription: String? = nil,
        diskPercent: Int? = nil,
        memoryPercent: Int? = nil,
        loadAverage: Double? = nil,
        codexCliVersion: String? = nil,
        claudeCliVersion: String? = nil,
        cpuCount: Int? = nil,
        swapPercent: Int? = nil,
        cpuTemperatureCelsius: Int? = nil,
        batteryPercent: Int? = nil,
        batteryState: String? = nil,
        failedUnitCount: Int? = nil,
        topProcess: String? = nil,
        codexDesktopAppPlatform: String? = nil,
        codexDesktopAppProvider: String? = nil,
        codexDesktopAppVersion: String? = nil,
        codexDesktopAppBuild: String? = nil,
        codexDesktopAppAvailableVersion: String? = nil,
        codexDesktopAppUpdateAvailable: Bool? = nil,
        codexDesktopAppState: String? = nil,
        codexDesktopAppCheckedAt: Date? = nil,
        codexMacAppVersion: String? = nil,
        codexMacAppBuild: String? = nil,
        fleetlightVersion: String? = nil,
        isPinned: Bool? = nil,
        restartRequired: Bool? = nil,
        services: [MobileFeedService] = [],
        warnings: [MobileFeedWarning] = [],
        scheduledJobs: [MobileFeedScheduledJob]? = nil,
        systemUpdate: SystemUpdateInfo? = nil,
        settling: [MobileFeedSettling]? = nil,
        reachability: MobileFeedReachability? = nil
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.state = state
        self.status = status
        self.detail = detail
        self.checkedAt = checkedAt
        self.issueTypes = issueTypes
        self.health = health
        self.pingMs = pingMs
        self.jitterMs = jitterMs
        self.packetLossPercent = packetLossPercent
        self.sshReadyMs = sshReadyMs
        self.fullProbeMs = fullProbeMs
        self.operatingSystem = operatingSystem
        self.bootDescription = bootDescription
        self.diskPercent = diskPercent
        self.memoryPercent = memoryPercent
        self.loadAverage = loadAverage
        self.codexCliVersion = codexCliVersion
        self.claudeCliVersion = claudeCliVersion
        self.cpuCount = cpuCount
        self.swapPercent = swapPercent
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
        self.batteryPercent = batteryPercent
        self.batteryState = batteryState
        self.failedUnitCount = failedUnitCount
        self.topProcess = topProcess
        self.codexDesktopAppPlatform = codexDesktopAppPlatform
        self.codexDesktopAppProvider = codexDesktopAppProvider
        self.codexDesktopAppVersion = codexDesktopAppVersion
        self.codexDesktopAppBuild = codexDesktopAppBuild
        self.codexDesktopAppAvailableVersion = codexDesktopAppAvailableVersion
        self.codexDesktopAppUpdateAvailable = codexDesktopAppUpdateAvailable
        self.codexDesktopAppState = codexDesktopAppState
        self.codexDesktopAppCheckedAt = codexDesktopAppCheckedAt
        self.codexMacAppVersion = codexMacAppVersion
        self.codexMacAppBuild = codexMacAppBuild
        self.fleetlightVersion = fleetlightVersion
        self.isPinned = isPinned
        self.restartRequired = restartRequired
        self.services = services
        self.warnings = warnings
        self.scheduledJobs = scheduledJobs
        self.systemUpdate = systemUpdate
        self.settling = settling
        self.reachability = reachability
    }
}

public struct MobileFeedLinuxUpdate: Codable, Equatable, Sendable {
    public let hostId: String
    public let hostName: String
    public let state: String
    public let detail: String
    public let packageManager: String?
    public let availableCount: Int
    public let securityCount: Int
    public let snapCount: Int
    public let flatpakCount: Int
    public let restartRequired: Bool
    public let checkedAt: Date?

    public init(
        hostId: String,
        hostName: String,
        state: String,
        detail: String,
        packageManager: String? = nil,
        availableCount: Int = 0,
        securityCount: Int = 0,
        snapCount: Int = 0,
        flatpakCount: Int = 0,
        restartRequired: Bool = false,
        checkedAt: Date? = nil
    ) {
        self.hostId = hostId
        self.hostName = hostName
        self.state = state
        self.detail = detail
        self.packageManager = packageManager
        self.availableCount = availableCount
        self.securityCount = securityCount
        self.snapCount = snapCount
        self.flatpakCount = flatpakCount
        self.restartRequired = restartRequired
        self.checkedAt = checkedAt
    }
}

public struct MobileFeedIncident: Codable, Equatable, Sendable {
    public let id: String
    public let hostId: String
    public let hostName: String
    public let kind: String
    public let severity: String
    public let title: String
    public let detail: String
    public let startedAt: Date

    public init(
        id: String,
        hostId: String,
        hostName: String,
        kind: String,
        severity: String,
        title: String,
        detail: String,
        startedAt: Date
    ) {
        self.id = id
        self.hostId = hostId
        self.hostName = hostName
        self.kind = kind
        self.severity = severity
        self.title = title
        self.detail = detail
        self.startedAt = startedAt
    }
}

public struct MobileFeedMetric: Codable, Equatable, Sendable {
    public let hostId: String
    public let capturedAt: Date
    public let state: String
    public let pingMs: Int?
    public let jitterMs: Int?
    public let packetLossPercent: Double?
    public let sshReadyMs: Int?
    public let fullProbeMs: Int?
    public let diskPercent: Int?
    public let memoryPercent: Int?
    public let loadAverage: Double?

    public init(
        hostId: String,
        capturedAt: Date,
        state: String,
        pingMs: Int? = nil,
        jitterMs: Int? = nil,
        packetLossPercent: Double? = nil,
        sshReadyMs: Int? = nil,
        fullProbeMs: Int? = nil,
        diskPercent: Int? = nil,
        memoryPercent: Int? = nil,
        loadAverage: Double? = nil
    ) {
        self.hostId = hostId
        self.capturedAt = capturedAt
        self.state = state
        self.pingMs = pingMs
        self.jitterMs = jitterMs
        self.packetLossPercent = packetLossPercent
        self.sshReadyMs = sshReadyMs
        self.fullProbeMs = fullProbeMs
        self.diskPercent = diskPercent
        self.memoryPercent = memoryPercent
        self.loadAverage = loadAverage
    }
}

public struct MobileFeedTimingComparison: Codable, Equatable, Sendable {
    public let hostId: String
    public let metric: String
    public let windowHours: Int
    public let currentAverageMs: Int?
    public let currentSampleCount: Int
    public let previousAverageMs: Int?
    public let previousSampleCount: Int
    public let currentCoverageSeconds: TimeInterval?
    public let previousCoverageSeconds: TimeInterval?

    public init(
        hostId: String,
        metric: String,
        windowHours: Int,
        currentAverageMs: Int?,
        currentSampleCount: Int,
        previousAverageMs: Int?,
        previousSampleCount: Int,
        currentCoverageSeconds: TimeInterval? = nil,
        previousCoverageSeconds: TimeInterval? = nil
    ) {
        self.hostId = hostId
        self.metric = metric
        self.windowHours = windowHours
        self.currentAverageMs = currentAverageMs
        self.currentSampleCount = currentSampleCount
        self.previousAverageMs = previousAverageMs
        self.previousSampleCount = previousSampleCount
        self.currentCoverageSeconds = currentCoverageSeconds
        self.previousCoverageSeconds = previousCoverageSeconds
    }
}

/// A problem the observer saw that has not lasted the alert delay yet.
public struct MobileFeedSettling: Codable, Equatable, Sendable {
    public let title: String
    public let since: Date

    public init(title: String, since: Date) {
        self.title = title
        self.since = since
    }
}

/// A machine not reached for less than the alert delay; `state` is "retrying".
public struct MobileFeedReachability: Codable, Equatable, Sendable {
    public let state: String
    public let since: Date
    public let detail: String

    public init(state: String = "retrying", since: Date, detail: String) {
        self.state = state
        self.since = since
        self.detail = detail
    }
}

public struct MobileFeedDocument: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let metricsWindowHours: Int?
    public let metricsSampleIntervalSeconds: Int?
    public let observer: MobileFeedObserver
    public let summary: MobileFeedSummary
    public let hosts: [MobileFeedHost]
    public let linuxUpdates: [MobileFeedLinuxUpdate]
    public let incidents: [MobileFeedIncident]
    public let metrics: [MobileFeedMetric]
    public let timingComparisons: [MobileFeedTimingComparison]?
    /// Remaining Codex and Claude subscription quota as read on the observer (schema addition, optional).
    public let agentQuotas: [AgentQuota]?
    /// Seconds a problem must last before the observer alerts (schema addition, optional; absent = right away).
    public let alertHoldSeconds: Int?

    public init(
        generatedAt: Date = Date(),
        metricsWindowHours: Int? = nil,
        metricsSampleIntervalSeconds: Int? = nil,
        observer: MobileFeedObserver,
        summary: MobileFeedSummary,
        hosts: [MobileFeedHost],
        linuxUpdates: [MobileFeedLinuxUpdate] = [],
        incidents: [MobileFeedIncident] = [],
        metrics: [MobileFeedMetric] = [],
        timingComparisons: [MobileFeedTimingComparison]? = nil,
        agentQuotas: [AgentQuota]? = nil,
        alertHoldSeconds: Int? = nil
    ) {
        schemaVersion = 1
        self.generatedAt = generatedAt
        self.metricsWindowHours = metricsWindowHours
        self.metricsSampleIntervalSeconds = metricsSampleIntervalSeconds
        self.observer = observer
        self.summary = summary
        self.hosts = hosts
        self.linuxUpdates = linuxUpdates
        self.incidents = incidents
        self.metrics = metrics
        self.timingComparisons = timingComparisons
        self.agentQuotas = agentQuotas
        self.alertHoldSeconds = alertHoldSeconds
    }
}

public enum MobileFeedCodec {
    public static func encode(_ document: MobileFeedDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(document)
    }

    public static func decode(_ data: Data) throws -> MobileFeedDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MobileFeedDocument.self, from: data)
    }
}

public enum MobileFeedSanitizer {
    static func jobReason(_ text: String) -> String? {
        // A service's error can quote credentials. Omit such a line altogether.
        let sensitive = #"(?i)authorization|bearer\s|password|passwd|secret|token|api[_-]?key|private key"#
        guard text.range(of: sensitive, options: .regularExpression) == nil else { return nil }
        return redact(text)
    }

    public static func redact(_ value: String) -> String {
        let replacements: [(pattern: String, template: String)] = [
            (#"(?i)https?://[^\s]+"#, "[url]"),
            (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "[address]"),
            (#"(?i)\b(?:[0-9a-f]{1,4}:){2,7}[0-9a-f]{0,4}\b"#, "[address]"),
            (#"(?i)\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}\b"#, "[account]"),
            (#"/(Users|home)/[^/\s]+"#, "/$1/[user]"),
        ]
        return replacements.reduce(value) { result, replacement in
            guard let expression = try? NSRegularExpression(
                pattern: replacement.pattern,
                options: []
            ) else { return result }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            return expression.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: replacement.template
            )
        }
    }
}
