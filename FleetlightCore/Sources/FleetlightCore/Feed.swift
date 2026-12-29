import Foundation

// The Fleetlight mobile feed, schema 1, as Fleetlight for Linux and the Mac observer publish it.
// Every field beyond the first version is optional: an older observer leaves it out, and an unknown field is ignored.

public enum HostState: String, Sendable, CaseIterable {
    case online, slow, offline, access, attention, unknown

    public init(raw: String?) {
        switch raw?.lowercased() {
        case "online", "healthy", "current", "ready", "ok": self = .online
        case "slow", "degraded", "warning": self = .slow
        case "offline", "unreachable", "down": self = .offline
        case "access", "accessissue", "access-issue": self = .access
        case "attention", "failed", "error", "critical": self = .attention
        default: self = .unknown
        }
    }

    /// Reachable now: the computer answered the last check.
    public var reachable: Bool { self == .online || self == .slow || self == .attention }
}

public struct MobileFeed: Decodable, Sendable {
    public var schemaVersion: Int
    public var generatedAt: Date
    public var observer: FeedObserver
    public var summary: FleetSummary
    public var hosts: [FleetHost]
    public var linuxUpdates: [LinuxUpdate]
    public var incidents: [FleetIncident]
    public var metrics: [HostMetric]
    public var agents: [AgentQuota]
    public var sites: [WatchedSite]
    public var software: SoftwareSummary?
    public var jobs: [RunningJob]
    public var automaticUpdates: Bool?
    public var checkIntervalSeconds: Int?
    public var metricsWindowHours: Int?
    /// How long a new problem must last before the observer alerts for it (Linux 0.18 and Mac 5.9 or newer); nil from
    /// an older observer, which alerts right away.
    public var alertHoldSeconds: Int?

    enum Keys: String, CodingKey {
        case schemaVersion, generatedAt, observer, summary, hosts, linuxUpdates, incidents, metrics, agents, sites, software,
             jobs, automaticUpdates, checkIntervalSeconds, metricsWindowHours, alertHoldSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard let generated = c.date(.generatedAt) else {
            throw DecodingError.dataCorruptedError(forKey: .generatedAt, in: c, debugDescription: "generatedAt is missing")
        }
        generatedAt = generated
        observer = c.value(.observer) ?? FeedObserver()
        summary = c.value(.summary) ?? FleetSummary()
        hosts = c.list(.hosts)
        linuxUpdates = c.list(.linuxUpdates)
        incidents = c.list(.incidents)
        metrics = c.list(.metrics)
        agents = c.list(.agents)
        sites = c.list(.sites)
        software = c.value(.software)
        jobs = c.list(.jobs)
        automaticUpdates = c.value(.automaticUpdates)
        checkIntervalSeconds = c.value(.checkIntervalSeconds)
        metricsWindowHours = c.value(.metricsWindowHours)
        alertHoldSeconds = (c.value(.alertHoldSeconds) as Int?).flatMap { $0 >= 0 ? $0 : nil }
    }

    public func host(_ id: String) -> FleetHost? { hosts.first { $0.id == id } }
}

public struct FeedObserver: Decodable, Sendable {
    public var id: String = ""
    public var name: String = "Observer"
    public var appVersion: String?
    public var status: String?
    public var lastRefreshDurationMilliseconds: Int?

    public init() {}
    enum Keys: String, CodingKey { case id, name, appVersion, status, lastRefreshDurationMilliseconds }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = c.value(.id) ?? ""
        name = c.value(.name) ?? "Observer"
        appVersion = c.value(.appVersion)
        status = c.value(.status)
        lastRefreshDurationMilliseconds = c.value(.lastRefreshDurationMilliseconds)
    }
}

public struct FleetSummary: Decodable, Sendable {
    public var total = 0, online = 0, offline = 0, accessIssues = 0, slowConnections = 0, alerts = 0
    public var updatesAvailable = 0, restartRequired = 0

    public init() {}
    enum Keys: String, CodingKey { case total, online, offline, accessIssues, slowConnections, alerts, updatesAvailable, restartRequired }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        total = c.value(.total) ?? 0
        online = c.value(.online) ?? 0
        offline = c.value(.offline) ?? 0
        accessIssues = c.value(.accessIssues) ?? 0
        slowConnections = c.value(.slowConnections) ?? 0
        alerts = c.value(.alerts) ?? 0
        updatesAvailable = c.value(.updatesAvailable) ?? 0
        restartRequired = c.value(.restartRequired) ?? 0
    }
}

public struct FleetHost: Decodable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var platform: String
    public var state: HostState
    public var status: String
    public var detail: String?
    public var checkedAt: Date?
    public var issueTypes: [String]
    public var health: Int?
    public var usuallyOnline: Bool?
    public var operatingSystem: String?
    public var kernel: String?
    public var architecture: String?
    public var bootDescription: String?
    public var uptimeSeconds: Int?
    public var cpuCount: Int?
    public var cpuPercent: Int?
    public var loadAverage: Double?
    public var memoryPercent: Int?
    public var memoryUsedBytes: Int64?
    public var memoryTotalBytes: Int64?
    public var diskPercent: Int?
    public var diskFreeBytes: Int64?
    public var diskTotalBytes: Int64?
    public var swapPercent: Int?
    public var swapUsedBytes: Int64?
    public var swapTotalBytes: Int64?
    public var cpuTemperatureCelsius: Int?
    public var batteryPercent: Int?
    public var batteryState: String?
    public var batteryTemperatureCelsius: Int?
    public var fan: String?
    public var networkInterface: String?
    public var networkWireless: Bool?
    public var fullProbeMs: Int?
    public var topProcess: String?
    public var restartRequired: Bool?
    public var fleetlightVersion: String?
    public var codexCliVersion: String?
    public var claudeCliVersion: String?
    public var failedUnitCount: Int?
    public var failedUnits: [String]
    public var services: [HostService]
    public var warnings: [HostWarning]
    public var presence: HostPresence?
    public var pressure: [PressureRow]
    public var storage: [StorageVolume]
    public var topCpu: [ProgramUse]
    public var topMemory: [ProgramUse]
    public var stability: HostStability?
    public var applications: [HostApplication]
    public var scheduledJobs: [ScheduledJob]
    /// The operating system release and what is waiting to be installed on it (Linux 0.17 and Mac 5.7 or newer).
    public var systemUpdate: SystemUpdate?
    /// Problems the latest check saw that have not lasted the observer's alert hold yet; never alerted for.
    public var settling: [SettlingProblem]
    /// Set while the computer could not be reached for less than the alert hold; the rest of the entry is then its
    /// last good check.
    public var reachability: HostReachability?
    /// Share of checks that reached the computer in each hour of the last day; nil where nothing was checked.
    public var availability: [Double?]

    enum Keys: String, CodingKey {
        case id, name, platform, state, status, detail, checkedAt, issueTypes, health, usuallyOnline, operatingSystem, kernel,
             architecture, bootDescription, uptimeSeconds, cpuCount, cpuPercent, loadAverage, memoryPercent, memoryUsedBytes,
             memoryTotalBytes, diskPercent, diskFreeBytes, diskTotalBytes, swapPercent, swapUsedBytes, swapTotalBytes,
             cpuTemperatureCelsius, batteryPercent, batteryState, batteryTemperatureCelsius, fan, networkInterface,
             networkWireless, fullProbeMs, topProcess, restartRequired, fleetlightVersion, codexCliVersion, claudeCliVersion,
             failedUnitCount, failedUnits, services, warnings, presence, pressure, storage, topCpu, topMemory, stability,
             applications, scheduledJobs, systemUpdate, settling, reachability, availability
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.value(.name) ?? id
        platform = c.value(.platform) ?? "Unknown"
        let rawState: String? = c.value(.state)
        state = HostState(raw: rawState ?? c.value(.status))
        status = c.value(.status) ?? rawState ?? "unknown"
        detail = c.value(.detail)
        checkedAt = c.date(.checkedAt)
        issueTypes = c.list(.issueTypes)
        health = c.value(.health)
        usuallyOnline = c.value(.usuallyOnline)
        operatingSystem = c.value(.operatingSystem)
        kernel = c.value(.kernel)
        architecture = c.value(.architecture)
        bootDescription = c.value(.bootDescription)
        uptimeSeconds = c.value(.uptimeSeconds)
        cpuCount = c.value(.cpuCount)
        cpuPercent = c.value(.cpuPercent)
        loadAverage = c.value(.loadAverage)
        memoryPercent = c.value(.memoryPercent)
        memoryUsedBytes = c.value(.memoryUsedBytes)
        memoryTotalBytes = c.value(.memoryTotalBytes)
        diskPercent = c.value(.diskPercent)
        diskFreeBytes = c.value(.diskFreeBytes)
        diskTotalBytes = c.value(.diskTotalBytes)
        swapPercent = c.value(.swapPercent)
        swapUsedBytes = c.value(.swapUsedBytes)
        swapTotalBytes = c.value(.swapTotalBytes)
        cpuTemperatureCelsius = c.value(.cpuTemperatureCelsius)
        batteryPercent = c.value(.batteryPercent)
        batteryState = c.value(.batteryState)
        batteryTemperatureCelsius = c.value(.batteryTemperatureCelsius)
        fan = c.value(.fan)
        networkInterface = c.value(.networkInterface)
        networkWireless = c.value(.networkWireless)
        fullProbeMs = c.value(.fullProbeMs)
        topProcess = c.value(.topProcess)
        restartRequired = c.value(.restartRequired)
        fleetlightVersion = c.value(.fleetlightVersion)
        codexCliVersion = c.value(.codexCliVersion)
        claudeCliVersion = c.value(.claudeCliVersion)
        failedUnitCount = c.value(.failedUnitCount)
        failedUnits = c.list(.failedUnits)
        services = c.list(.services)
        warnings = c.list(.warnings)
        presence = c.value(.presence)
        pressure = c.list(.pressure)
        storage = c.list(.storage)
        topCpu = c.list(.topCpu)
        topMemory = c.list(.topMemory)
        stability = c.value(.stability)
        applications = c.list(.applications)
        scheduledJobs = c.list(.scheduledJobs)
        systemUpdate = c.value(.systemUpdate)
        settling = c.list(.settling)
        reachability = c.value(.reachability)
        availability = (try? c.decodeIfPresent([Double?].self, forKey: .availability)) ?? []
    }

    public var isLinux: Bool { platform.lowercased() == "linux" }
    public var isMac: Bool { ["darwin", "macos", "mac"].contains(platform.lowercased()) }
}

public struct HostService: Decodable, Sendable, Hashable {
    public var kind: String?
    public var name: String
    public var state: String
    public var detail: String?

    enum Keys: String, CodingKey { case kind, name, state, detail }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = c.value(.kind)
        name = c.value(.name) ?? "Service"
        state = c.value(.state) ?? "unknown"
        detail = c.value(.detail)
    }

    public static let healthyStates: Set<String> = ["running", "active", "ok", "online", "healthy", "up", "enabled", "unsupported"]
    public var healthy: Bool { Self.healthyStates.contains(state.trimmingCharacters(in: .whitespaces).lowercased()) }
}

public struct HostWarning: Decodable, Sendable, Hashable {
    public var kind: String?
    public var title: String
    public var detail: String?

    enum Keys: String, CodingKey { case kind, title, detail }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = c.value(.kind)
        title = c.value(.title) ?? "Needs attention"
        detail = c.value(.detail)
    }
}

public struct HostPresence: Decodable, Sendable {
    public var summary: String?
    public var inUse: Bool
    public var rows: [PresenceRow]

    enum Keys: String, CodingKey { case summary, inUse, rows }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        summary = c.value(.summary)
        inUse = c.value(.inUse) ?? false
        rows = c.list(.rows)
    }
}

public struct PresenceRow: Decodable, Sendable, Hashable {
    public var title: String
    public var detail: String?
    public var active: Bool

    enum Keys: String, CodingKey { case title, detail, active }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        title = c.value(.title) ?? ""
        detail = c.value(.detail)
        active = c.value(.active) ?? false
    }
}

public struct PressureRow: Decodable, Sendable, Hashable {
    public var name: String
    public var percent: Double?
    public var level: String
    public var detail: String?

    enum Keys: String, CodingKey { case name, percent, level, detail }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? ""
        percent = c.value(.percent)
        level = c.value(.level) ?? "ok"
        detail = c.value(.detail)
    }
}

public struct StorageVolume: Decodable, Sendable, Hashable {
    public var mount: String
    public var percent: Int?
    public var freeBytes: Int64?
    public var totalBytes: Int64?
    public var memory: Bool

    enum Keys: String, CodingKey { case mount, percent, freeBytes, totalBytes, memory }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        mount = c.value(.mount) ?? "?"
        percent = c.value(.percent)
        freeBytes = c.value(.freeBytes)
        totalBytes = c.value(.totalBytes)
        memory = c.value(.memory) ?? false
    }
}

public struct ProgramUse: Decodable, Sendable, Hashable {
    public var name: String
    public var percent: Int?
    public var bytes: Int64?
    public var count: Int?

    enum Keys: String, CodingKey { case name, percent, bytes, count }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? "?"
        percent = c.value(.percent)
        bytes = c.value(.bytes)
        count = c.value(.count)
    }
}

public struct CrashedProgram: Decodable, Sendable, Hashable {
    public var name: String
    public var count: Int
    public var lastAt: Date?
    public var command: String?
    public var origin: String?
    public var reason: String?

    enum Keys: String, CodingKey { case name, count, lastAt, command, origin, reason }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? "?"
        count = c.value(.count) ?? 1
        lastAt = c.date(.lastAt)
        command = c.value(.command)
        origin = c.value(.origin)
        reason = c.value(.reason)
    }
}

public struct HostStability: Decodable, Sendable {
    public var since: Date?
    public var crashCount: Int?
    public var crashes: [CrashedProgram]
    public var crashAlert: Bool
    public var oomKills: Int?
    public var loggedErrors: Int?
    public var loggedErrorsCapped: Bool
    public var loggedErrorSources: String?

    enum Keys: String, CodingKey { case since, crashCount, crashes, crashAlert, oomKills, loggedErrors, loggedErrorsCapped, loggedErrorSources }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        since = c.date(.since)
        crashCount = c.value(.crashCount)
        crashes = c.list(.crashes)
        crashAlert = c.value(.crashAlert) ?? false
        oomKills = c.value(.oomKills)
        loggedErrors = c.value(.loggedErrors)
        loggedErrorsCapped = c.value(.loggedErrorsCapped) ?? false
        loggedErrorSources = c.value(.loggedErrorSources)
    }
}

/// One program on one computer. [tone] is the observer's verdict: "current", "ready" (an update is on its way),
/// "waiting" (released, not yet offered here), "stuck" (nothing will install it), "absent" or "unknown".
public struct HostApplication: Decodable, Sendable, Hashable {
    public var kind: String?
    public var name: String
    public var installed: String?
    public var latest: String?
    public var tone: String
    public var detail: String?
    public var method: String?

    enum Keys: String, CodingKey { case kind, name, installed, latest, tone, detail, method }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = c.value(.kind)
        name = c.value(.name) ?? "?"
        installed = c.value(.installed)
        latest = c.value(.latest)
        tone = c.value(.tone) ?? "unknown"
        detail = c.value(.detail)
        method = c.value(.method)
    }
}

/// The snapshot date belongs to the backup. Checking it again never changes that date.
public struct BackupCheck: Decodable, Sendable, Hashable {
    public var kind: String
    public var status: String
    public var backupAt: Date?
    public var checkedAt: Date?
    public var verifiedAt: Date?

    enum Keys: String, CodingKey { case kind, status, backupAt, checkedAt, verifiedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(String.self, forKey: .kind)
        guard ["provider", "copy", "archive", "source"].contains(kind) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown backup kind")
        }
        status = c.value(.status) ?? "unknown"
        backupAt = c.date(.backupAt)
        checkedAt = c.date(.checkedAt)
        if let checkedAt, let date = c.date(.verifiedAt), date <= checkedAt, backupAt != nil {
            verifiedAt = date
        }
        if status == "verified" && verifiedAt == nil { status = "unknown" }
    }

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
}

/// A timer or scheduled agent (Fleetlight for Linux 0.15 or newer).
public struct ScheduledJob: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// "ok", "failed", "running" or "unknown".
    public var state: String
    public var lastResult: String
    public var alerting: Bool
    public var quiet: Bool
    public var schedule: String?
    public var detail: String?
    public var reason: String?
    public var lastRunAt: Date?
    public var nextRunAt: Date?
    public var failuresInARow: Int?
    public var lastSuccessAt: Date?
    public var runningLong: Bool
    public var backup: BackupCheck?

    enum Keys: String, CodingKey {
        case id, name, state, lastResult, alerting, quiet, schedule, detail, reason, lastRunAt, nextRunAt, failuresInARow,
             lastSuccessAt, runningLong, backup
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = c.value(.id) ?? UUID().uuidString
        name = c.value(.name) ?? id
        state = c.value(.state) ?? "unknown"
        lastResult = c.value(.lastResult) ?? state
        alerting = c.value(.alerting) ?? false
        quiet = c.value(.quiet) ?? false
        schedule = c.value(.schedule)
        detail = c.value(.detail)
        reason = c.value(.reason)
        lastRunAt = c.date(.lastRunAt)
        nextRunAt = c.date(.nextRunAt)
        failuresInARow = c.value(.failuresInARow)
        lastSuccessAt = c.date(.lastSuccessAt)
        runningLong = c.value(.runningLong) ?? false
        backup = c.value(.backup)
    }
}

public struct HeldPackage: Decodable, Sendable, Hashable {
    public var change: String
    public var reason: String?

    enum Keys: String, CodingKey { case change, reason }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        change = c.value(.change) ?? "?"
        reason = c.value(.reason)
    }
}

public struct LinuxUpdate: Decodable, Sendable, Identifiable {
    public var hostId: String
    public var hostName: String
    public var state: String
    public var detail: String?
    public var packageManager: String?
    public var availableCount: Int
    public var securityCount: Int
    public var restartRequired: Bool
    public var restartDetail: String?
    public var checkedAt: Date?
    public var packages: [String]
    public var held: [HeldPackage]
    public var id: String { hostId }

    enum Keys: String, CodingKey {
        case hostId, hostName, state, detail, packageManager, availableCount, securityCount, restartRequired, restartDetail,
             checkedAt, packages, held
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        hostId = c.value(.hostId) ?? ""
        hostName = c.value(.hostName) ?? hostId
        state = c.value(.state) ?? "unknown"
        detail = c.value(.detail)
        packageManager = c.value(.packageManager)
        availableCount = c.value(.availableCount) ?? 0
        securityCount = c.value(.securityCount) ?? 0
        restartRequired = c.value(.restartRequired) ?? false
        restartDetail = c.value(.restartDetail)
        checkedAt = c.date(.checkedAt)
        packages = c.list(.packages)
        held = c.list(.held)
    }

    public var pending: Bool { availableCount > 0 || ["available", "protected"].contains(state.lowercased()) }
}

public struct FleetIncident: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var hostId: String
    public var hostName: String
    public var kind: String
    public var severity: String
    public var title: String
    public var detail: String?
    public var startedAt: Date

    enum Keys: String, CodingKey { case id, hostId, hostName, kind, severity, title, detail, startedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        hostId = c.value(.hostId) ?? ""
        hostName = c.value(.hostName) ?? hostId
        kind = c.value(.kind) ?? "event"
        severity = c.value(.severity) ?? "info"
        title = c.value(.title) ?? "Event"
        detail = c.value(.detail)
        startedAt = c.date(.startedAt) ?? .distantPast
        id = c.value(.id) ?? "\(hostId)-\(startedAt.timeIntervalSince1970)-\(title)"
    }
}

public struct HostMetric: Decodable, Sendable {
    public var hostId: String
    public var capturedAt: Date
    public var state: String?
    public var memoryPercent: Double?
    public var diskPercent: Double?
    public var loadAverage: Double?
    public var fullProbeMs: Double?

    enum Keys: String, CodingKey { case hostId, capturedAt, state, memoryPercent, diskPercent, loadAverage, fullProbeMs }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        hostId = c.value(.hostId) ?? ""
        capturedAt = c.date(.capturedAt) ?? .distantPast
        state = c.value(.state)
        memoryPercent = c.value(.memoryPercent)
        diskPercent = c.value(.diskPercent)
        loadAverage = c.value(.loadAverage)
        fullProbeMs = c.value(.fullProbeMs)
    }
}

public struct QuotaWindow: Decodable, Sendable, Hashable {
    public var label: String
    public var remainingPercent: Int?
    public var resetAt: Date?

    enum Keys: String, CodingKey { case label, remainingPercent, resetAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        label = c.value(.label) ?? "window"
        remainingPercent = c.value(.remainingPercent)
        resetAt = c.date(.resetAt)
    }
}

public struct AgentQuota: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var state: String
    public var plan: String?
    public var remainingPercent: Int?
    public var detail: String?
    public var stale: String?
    public var renewalAt: Date?
    public var windows: [QuotaWindow]

    enum Keys: String, CodingKey { case id, name, state, plan, remainingPercent, detail, stale, renewalAt, windows }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? "Agent"
        id = c.value(.id) ?? name
        state = c.value(.state) ?? "unknown"
        plan = c.value(.plan)
        remainingPercent = c.value(.remainingPercent)
        detail = c.value(.detail)
        stale = c.value(.stale)
        renewalAt = c.date(.renewalAt)
        windows = c.list(.windows)
    }
}

public struct WatchedSite: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var state: String
    public var detail: String?
    public var issues: [String]
    public var checkedAt: Date?

    enum Keys: String, CodingKey { case id, name, state, detail, issues, checkedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? "Website"
        id = c.value(.id) ?? name
        state = c.value(.state) ?? "unknown"
        detail = c.value(.detail)
        issues = c.list(.issues)
        checkedAt = c.date(.checkedAt)
    }
}

public struct SoftwareGroup: Decodable, Sendable, Hashable {
    public var name: String
    public var latest: String?
    public var detail: String?
    public var reason: String?
    public var hosts: [String]
    public var installed: [String]

    enum Keys: String, CodingKey { case name, latest, detail, reason, hosts, installed }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = c.value(.name) ?? "?"
        latest = c.value(.latest)
        detail = c.value(.detail)
        reason = c.value(.reason)
        hosts = c.list(.hosts)
        installed = c.list(.installed)
    }
}

public struct RecentInstall: Decodable, Sendable, Hashable {
    public var title: String
    public var hosts: [String]
    public var at: Date?
    public var packages: Int?

    enum Keys: String, CodingKey { case title, hosts, at, packages }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        title = c.value(.title) ?? "?"
        hosts = c.list(.hosts)
        at = c.date(.at)
        packages = c.value(.packages)
    }
}

public struct SoftwareSummary: Decodable, Sendable {
    public var headline: String
    public var tone: String
    public var summary: String?
    public var current = 0, ready = 0, waiting = 0, stuck = 0
    public var stuckGroups: [SoftwareGroup]
    public var readyGroups: [SoftwareGroup]
    public var waitingGroups: [SoftwareGroup]
    public var recent: [RecentInstall]

    enum Keys: String, CodingKey { case headline, tone, summary, counts, stuck, ready, waiting, recent }
    enum CountKeys: String, CodingKey { case current, ready, waiting, stuck }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        headline = c.value(.headline) ?? "Software"
        tone = c.value(.tone) ?? "ok"
        summary = c.value(.summary)
        if let counts = try? c.nestedContainer(keyedBy: CountKeys.self, forKey: .counts) {
            current = counts.value(.current) ?? 0
            ready = counts.value(.ready) ?? 0
            waiting = counts.value(.waiting) ?? 0
            stuck = counts.value(.stuck) ?? 0
        }
        stuckGroups = c.list(.stuck)
        readyGroups = c.list(.ready)
        waitingGroups = c.list(.waiting)
        recent = c.list(.recent)
    }
}

/// An update or restart the observer is carrying out right now.
public struct RunningJob: Decodable, Sendable, Hashable {
    public var hostId: String
    public var hostName: String
    public var kind: String
    public var name: String
    public var phase: String?
    public var startedAt: Date?

    enum Keys: String, CodingKey { case hostId, hostName, kind, name, phase, startedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        hostId = c.value(.hostId) ?? ""
        hostName = c.value(.hostName) ?? hostId
        kind = c.value(.kind) ?? ""
        name = c.value(.name) ?? "software"
        phase = c.value(.phase)
        startedAt = c.date(.startedAt)
    }
}

// MARK: - Lenient decoding

extension KeyedDecodingContainer {
    /// The value when present and of the right type; nil otherwise. A field of an unexpected type is not an error.
    func value<T: Decodable>(_ key: Key) -> T? {
        if let found = try? decodeIfPresent(T.self, forKey: key) { return found }
        // Whole numbers sometimes arrive as decimals and the other way round.
        if T.self == Int.self, let number = try? decodeIfPresent(Double.self, forKey: key), number.isFinite {
            return Int(number.rounded()) as? T
        }
        if T.self == Int64.self, let number = try? decodeIfPresent(Double.self, forKey: key), number.isFinite {
            return Int64(number.rounded()) as? T
        }
        return nil
    }

    /// A list whose unreadable items are skipped rather than failing the whole feed.
    func list<T: Decodable>(_ key: Key) -> [T] {
        guard var items = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var result: [T] = []
        while !items.isAtEnd {
            if let item = try? items.decode(T.self) {
                result.append(item)
            } else if (try? items.decode(Skip.self)) == nil {
                break
            }
        }
        return result
    }

    func date(_ key: Key) -> Date? {
        guard let text = try? decodeIfPresent(String.self, forKey: key) else { return nil }
        return FeedDate.parse(text)
    }
}

/// Decodes anything, so a list can step past an item it cannot read.
private struct Skip: Decodable {
    init(from decoder: Decoder) throws {}
}

public enum FeedDate {
    public static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
