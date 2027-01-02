import AppKit
import Darwin
import Dispatch
import Foundation
import FleetlightCore
import ServiceManagement
import UniformTypeIdentifiers

private enum LaunchAtLoginAgentError: LocalizedError {
    case unavailable
    case bootstrapFailed
    case disableFailed
    case enableFailed

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Fleetlight is not running from an application bundle"
        case .bootstrapFailed:
            "The startup agent could not be loaded"
        case .disableFailed:
            "The previous startup agent could not be unloaded"
        case .enableFailed:
            "The startup agent could not be enabled"
        }
    }
}

private enum LaunchAtLoginAgentController {
    private static let launchAgentsDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents", isDirectory: true)

    static var isInstalled: Bool {
        guard let specification = specification else { return false }
        return FileManager.default.fileExists(atPath: agentURL(for: specification).path)
    }

    static var isActive: Bool {
        guard let specification else { return false }
        return isInstalled && isLoaded(serviceTarget: serviceTarget(for: specification))
    }

    @discardableResult
    static func reconcile(enabled: Bool) throws -> Bool {
        guard let specification else { throw LaunchAtLoginAgentError.unavailable }
        let url = agentURL(for: specification)
        let domain = "gui/\(getuid())"
        let serviceTarget = serviceTarget(for: specification)

        if !enabled {
            if isLoaded(serviceTarget: serviceTarget) {
                let status = runLaunchctl(["bootout", serviceTarget])
                guard status == 0 || !isLoaded(serviceTarget: serviceTarget) else {
                    throw LaunchAtLoginAgentError.disableFailed
                }
            }
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return false
        }

        try FileManager.default.createDirectory(
            at: launchAgentsDirectory,
            withIntermediateDirectories: true
        )
        let propertyList: [String: Any] = [
            "Label": specification.label,
            "ProgramArguments": specification.programArguments,
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: propertyList,
            format: .xml,
            options: 0
        )
        let definitionChanged = (try? Data(contentsOf: url)) != data
        if definitionChanged, isLoaded(serviceTarget: serviceTarget) {
            let status = runLaunchctl(["bootout", serviceTarget])
            guard status == 0 || !isLoaded(serviceTarget: serviceTarget) else {
                throw LaunchAtLoginAgentError.disableFailed
            }
        }
        if definitionChanged {
            try data.write(to: url, options: .atomic)
        }

        guard runLaunchctl(["enable", serviceTarget]) == 0 else {
            throw LaunchAtLoginAgentError.enableFailed
        }

        if !isLoaded(serviceTarget: serviceTarget) {
            let status = runLaunchctl(["bootstrap", domain, url.path])
            guard status == 0 || isLoaded(serviceTarget: serviceTarget) else {
                throw LaunchAtLoginAgentError.bootstrapFailed
            }
        }
        guard isActive else {
            throw LaunchAtLoginAgentError.bootstrapFailed
        }
        return true
    }

    private static var specification: LaunchAtLoginAgentSpecification? {
        LaunchAtLoginAgentPolicy.specification(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            applicationPath: Bundle.main.bundleURL.path
        )
    }

    private static func agentURL(
        for specification: LaunchAtLoginAgentSpecification
    ) -> URL {
        launchAgentsDirectory.appendingPathComponent("\(specification.label).plist")
    }

    private static func serviceTarget(
        for specification: LaunchAtLoginAgentSpecification
    ) -> String {
        "gui/\(getuid())/\(specification.label)"
    }

    private static func isLoaded(serviceTarget: String) -> Bool {
        runLaunchctl(["print", serviceTarget]) == 0
    }

    @discardableResult
    private static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}

private struct HistoryWindowCacheKey: Hashable {
    let hostID: String
    let hours: Double
}

private struct TrendSampleCacheKey: Hashable {
    let hostID: String
    let hours: Double
    let maxPoints: Int
}

private struct HistoryPeriodComparisonCacheKey: Hashable {
    let hostID: String
    let hours: Double
    let metric: String
    let endAt: Date
}

private struct DesktopAppReleaseCheckTarget: Sendable {
    let host: FleetHost
    let routeAlias: String?
}

@MainActor
final class FleetModel: ObservableObject {
    @Published private(set) var hosts: [FleetHost]
    @Published private(set) var snapshots: [String: HostSnapshot]
    @Published private(set) var historyRevision = 0
    private(set) var lastPrimaryRefreshDurationMilliseconds: Int?
    @Published private(set) var lastRefreshDurationMilliseconds: Int?
    @Published private(set) var incidents: [IncidentEvent] = []
    @Published private(set) var activeIncidents: [IncidentEvent] = []
    @Published private(set) var routeTests: [String: [RouteProbeResult]] = [:]
    @Published private(set) var refreshingHostIDs: Set<String> = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isRefreshQueued = false
    @Published private(set) var isValidatingRoutes = false
    @Published private(set) var codexUpdates: [String: HostCodexUpdateProgress] = [:]
    @Published private(set) var isUpdatingCodex = false
    @Published private(set) var codexDesktopAppUpdates: [String: HostCodexUpdateProgress] = [:]
    @Published private(set) var isUpdatingCodexDesktopApps = false
    @Published private(set) var isUpdatingAllCodex = false
    @Published private(set) var codexUpdateCompletedCount = 0
    @Published private(set) var codexUpdateTotalCount = 0
    @Published private(set) var macUpdateStages: [String: MacUpdateStage] = [:]
    @Published private(set) var finishingMacUpdates: Set<String> = []
    private var macUpdateChecks: Set<String> = []
    @Published private(set) var macSoftwareUpdates: [String: (status: MacSoftwareUpdateStatus, checkedAt: Date)] = [:]
    @Published private(set) var linuxUpdateSnapshots: [String: LinuxUpdateSnapshot] = LinuxUpdateStore.loadSnapshots()
    @Published private(set) var observerStatusOutcomes: [String: ObserverStatusFetchOutcome] = [:]
    @Published private(set) var isCheckingObserverConsistency = false
    @Published private(set) var linuxUpdates: [String: HostLinuxUpdateProgress] = [:]
    @Published private(set) var isCheckingLinuxUpdates = false
    @Published private(set) var isCheckingLinuxRestartRequirements = false
    @Published private(set) var isUpdatingLinux = false
    @Published private(set) var linuxUpdateCompletedCount = 0
    @Published private(set) var linuxUpdateTotalCount = 0
    @Published private(set) var linuxRestarts: [String: HostLinuxRestartProgress] = [:]
    @Published private(set) var isRestartingLinux = false
    @Published private(set) var linuxRestartCompletedCount = 0
    @Published private(set) var linuxRestartTotalCount = 0
    @Published private(set) var latestCodexVersion: String?
    @Published private(set) var isCheckingCodexRelease = false
    @Published private(set) var codexReleaseCheckFailed = false
    @Published private(set) var latestCodexDesktopAppRelease: CodexDesktopAppRelease?
    @Published private(set) var isCheckingCodexDesktopAppRelease = false
    @Published private(set) var codexDesktopAppReleaseCheckFailed = false
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var hiddenHostIDs: Set<String>
    @Published var refreshInterval: TimeInterval
    @Published var fleetStatusFilter: FleetStatusFilter
    @Published private(set) var pinnedHostIDs: Set<String>
    @Published private(set) var fleetSortMode: FleetSortMode
    @Published var launchAtLogin = LaunchAtLoginPolicy.desiredEnabled(
        storedPreference: UserDefaults.standard.object(forKey: "launchAtLoginDesired") as? Bool
    )
    @Published private(set) var launchAtLoginStatusText = "Checking…"
    @Published private(set) var launchAtLoginRequiresApproval = false
    @Published private(set) var launchAtLoginFallbackActive = false
    @Published var notificationsEnabled: Bool
    /// Seconds a new problem must last before it notifies or turns the menu-bar dots amber (AlertHoldSetting).
    @Published private(set) var alertHoldSeconds: Int = AlertHoldSetting.normalized(
        UserDefaults.standard.object(forKey: AlertHoldSetting.defaultsKey) as? Int
    )
    /// Each machine's problems still inside the alert delay, for the panel, the dashboard and the phone feed.
    @Published private(set) var settlingProblems: [String: [HeldProblem]] = [:]
    @Published var codexUpdateAlertsEnabled: Bool
    @Published private(set) var performanceThresholds: PerformanceThresholds
    @Published private(set) var mobileControlPairedDeviceCount = 0
    @Published private(set) var mobileControlCommandAuthorityEnabled = UserDefaults.standard.bool(
        forKey: "mobileControlCommandAuthorityEnabled"
    )
    @Published private(set) var mobileControlJobJournalAvailable = true
    @Published private(set) var mobileControlPairingDisplay: MobileControlPairingDisplay?
    @Published private(set) var localUpdateAudit: MobileControlCheck?
    @Published var notice: String?
    @Published private(set) var alertSnoozes: [String: AlertSnooze] = [:]
    let insightsCache = FleetInsightsCache()

    private(set) var fleetConfiguration: FleetConfiguration
    private var started = false
    private var pollTask: Task<Void, Never>?
    private var observerHeartbeatTask: Task<Void, Never>?
    private var routeValidationTask: Task<Void, Never>?
    private var queuedRefreshTask: Task<Void, Never>?
    private var mobileControlPairingExpiryTask: Task<Void, Never>?
    private var mobileControlCredentialCountTask: Task<Void, Never>?
    private var refreshRequestQueue = RefreshRequestQueue()
    private var linuxRefreshDeferralDepth = 0
    /// 1 while a machine is being retried, 2 once its outage alerted (or was already open at launch).
    private var failureCounts: [String: Int] = [:]
    private var alertHold = AlertHoldTracker()
    /// Each machine's last check that reached it: what the phone feed shows while it is being retried.
    private var lastOnlineSnapshots: [String: HostSnapshot] = [:]
    /// Problems each machine's mute has hidden, reported when the mute ends if still present.
    private var mutedAlertProblems: [String: Set<String>] = [:]
    private var performanceFailureCounts: [String: Int] = [:]
    private var historySamplesByHost: [String: [MetricSample]] = [:]
    private var historyWindowCache: [HistoryWindowCacheKey: [MetricSample]] = [:]
    private var historySummaryCache: [HistoryWindowCacheKey: HistorySummary] = [:]
    private var trendSampleCache: [TrendSampleCacheKey: [MetricSample]] = [:]
    private var historyPeriodComparisonCache: [HistoryPeriodComparisonCacheKey: FleetTimingPeriodComparison] = [:]
    private var nextHistoryPruneAt = Date.distantPast

    var historyReferenceTime: Date {
        let now = Date()
        let newestSampleAt = historySamplesByHost.values.compactMap { $0.last?.timestamp }.max()
        return FleetHistoryReferenceTimeResolver.resolve(
            lastRefresh: lastRefresh,
            newestSampleAt: newestSampleAt,
            now: now
        )
    }
    private var lastFreshSSHValidationAt: Date?
    private var activeIncidentState = ActiveIncidentState()
    private var codexUpdateBatch: PersistedCodexUpdateBatch?
    private var linuxUpdateBatch: PersistedLinuxUpdateBatch?
    private var lastObserverConsistencyDetail: String?
    private var observerStatusCheckedAt: Date?
    private var codexReleaseCheckedAt: Date?
    private var codexDesktopAppReleaseCheckedAt: Date?
    private var mobileControlPairingChallenge: MobileControlPairingChallenge?
    private var mobileControlJobs: [MobileControlJob] = []
    private var mobileControlActiveJobID: UUID?
    private var mobileControlChecks: [MobileControlCheck] = []
    private var mobileControlActiveCheckID: UUID?
    private var mobileControlCheckJournalAvailable = true
    private var retiredMachineIDs: Set<String>

    private static let codexReleaseCheckInterval: TimeInterval = 15 * 60
    private static let linuxUpdateCheckInterval: TimeInterval = 60 * 60
    private static let fleetDefinitionFollowInterval: TimeInterval = 5 * 60
    private var lastFleetDefinitionFollowAt: Date?
    private var lastFleetDefinitionFollowDetail: String?
    private var lastAutomaticLinuxUpdateCheckAt: Date?
    /// Linux computers whose package status and ChatGPT check this round come from the companion Fleetlight's feed.
    private var companionLinuxCoverage: (packages: Set<String>, desktop: Set<String>) = ([], [])
    private static let failedCodexReleaseRetryInterval: TimeInterval = 5 * 60
    private static let freshSSHValidationInterval: TimeInterval = 10 * 60
    private static let failedLinuxUpdateRecheckInterval: TimeInterval = 15 * 60

    init() {
        let storedRetiredIDs = Set(UserDefaults.standard.stringArray(forKey: "retiredMachineIDs") ?? [])
        retiredMachineIDs = storedRetiredIDs
        let configurationResult = FleetConfigurationStore.loadOrCreate()
        let retiredIDsInFile = Set(configurationResult.configuration.hosts.map(\.id))
            .intersection(storedRetiredIDs)
        let filteredConfiguration = FleetConfiguration(
            version: configurationResult.configuration.version,
            hosts: configurationResult.configuration.hosts.filter { !storedRetiredIDs.contains($0.id) },
            primaryObserverID: configurationResult.configuration.primaryObserverID
        )
        let safeConfiguration: FleetConfiguration
        if filteredConfiguration.validationErrors.isEmpty {
            safeConfiguration = filteredConfiguration
        } else {
            safeConfiguration = FleetConfiguration(
                hosts: FleetConfiguration.default.hosts.filter { !storedRetiredIDs.contains($0.id) }
            )
        }
        fleetConfiguration = safeConfiguration
        let resolvedHosts = FleetHost.resolvingLocalHost(in: safeConfiguration.hosts)
        hosts = resolvedHosts
        snapshots = Dictionary(uniqueKeysWithValues: resolvedHosts.map { ($0.id, HostSnapshot()) })
        let mobileControlJournal = MobileControlJobStore.load()
        mobileControlJobs = mobileControlJournal.jobs
        mobileControlJobJournalAvailable = mobileControlJournal.isAvailable
        let mobileControlCheckJournal = MobileControlCheckStore.load()
        mobileControlChecks = mobileControlCheckJournal.checks
        mobileControlCheckJournalAvailable = mobileControlCheckJournal.isAvailable
        if !mobileControlJournal.isAvailable {
            mobileControlCommandAuthorityEnabled = false
            UserDefaults.standard.set(false, forKey: "mobileControlCommandAuthorityEnabled")
        }
        hiddenHostIDs = Set(UserDefaults.standard.stringArray(forKey: "hiddenHostIDs") ?? [])
        let configuredInterval = UserDefaults.standard.double(forKey: "refreshInterval")
        refreshInterval = configuredInterval >= 30 ? configuredInterval : 60
        fleetStatusFilter = UserDefaults.standard.string(forKey: "fleetStatusFilter")
            .flatMap(FleetStatusFilter.init(rawValue:))
            ?? (UserDefaults.standard.bool(forKey: "attentionOnly") ? .attention : .all)
        pinnedHostIDs = Set(UserDefaults.standard.stringArray(forKey: "pinnedHostIDs") ?? [])
        fleetSortMode = UserDefaults.standard.string(forKey: "fleetSortMode")
            .flatMap(FleetSortMode.init(rawValue:))
            ?? .priority
        let fleetNotificationsEnabled = UserDefaults.standard.bool(forKey: "notificationsEnabled")
        notificationsEnabled = fleetNotificationsEnabled
        codexUpdateAlertsEnabled = (UserDefaults.standard.object(forKey: "codexUpdateAlertsEnabled") as? Bool)
            ?? fleetNotificationsEnabled
        performanceThresholds = UserDefaults.standard.data(forKey: "performanceThresholds")
            .flatMap { try? JSONDecoder().decode(PerformanceThresholds.self, from: $0) }
            ?? .default
        latestCodexVersion = UserDefaults.standard.string(forKey: "latestCodexVersion")
        codexReleaseCheckedAt = UserDefaults.standard.object(forKey: "codexReleaseCheckedAt") as? Date
        codexReleaseCheckFailed = UserDefaults.standard.bool(forKey: "codexReleaseCheckFailed")
        if let version = UserDefaults.standard.string(forKey: "latestCodexDesktopAppVersion"),
           let build = UserDefaults.standard.string(forKey: "latestCodexDesktopAppBuild") {
            latestCodexDesktopAppRelease = CodexDesktopAppRelease(version: version, build: build)
        }
        codexDesktopAppReleaseCheckedAt = UserDefaults.standard.object(forKey: "codexDesktopAppReleaseCheckedAt") as? Date
        codexDesktopAppReleaseCheckFailed = UserDefaults.standard.bool(forKey: "codexDesktopAppReleaseCheckFailed")
        let configuredHostIDs = Set(resolvedHosts.map(\.id))
        hiddenHostIDs.formIntersection(configuredHostIDs)
        pinnedHostIDs.formIntersection(configuredHostIDs)
        let retainedLinuxSnapshots = linuxUpdateSnapshots.filter { configuredHostIDs.contains($0.key) }
        if retainedLinuxSnapshots.count != linuxUpdateSnapshots.count {
            linuxUpdateSnapshots = retainedLinuxSnapshots
            LinuxUpdateStore.saveSnapshots(retainedLinuxSnapshots)
        }
        UserDefaults.standard.set(Array(hiddenHostIDs).sorted(), forKey: "hiddenHostIDs")
        UserDefaults.standard.set(Array(pinnedHostIDs).sorted(), forKey: "pinnedHostIDs")
        let retiredNotice = retiredIDsInFile.isEmpty
            ? nil
            : "Ignored retired machine IDs in fleet.json: \(retiredIDsInFile.sorted().joined(separator: ", "))"
        notice = [configurationResult.notice, retiredNotice]
            .compactMap { $0 }
            .joined(separator: " ")
        if notice?.isEmpty == true { notice = nil }
        alertSnoozes = AlertSnoozePolicy.pruned(
            UserDefaults.standard.data(forKey: "alertSnoozes")
                .flatMap { try? JSONDecoder().decode([String: AlertSnooze].self, from: $0) } ?? [:],
            knownHostIDs: configuredHostIDs,
            now: Date()
        )
        restoreCodexUpdateBatch()
        restoreLinuxUpdateBatch()
        reconcileInterruptedMobileControlJobs()
        reconcileInterruptedMobileControlChecks()
    }

    deinit {
        pollTask?.cancel()
        observerHeartbeatTask?.cancel()
        routeValidationTask?.cancel()
        queuedRefreshTask?.cancel()
        mobileControlPairingExpiryTask?.cancel()
        mobileControlCredentialCountTask?.cancel()
    }

    var attentionSummary: FleetAttentionSummary {
        FleetAttentionAnalyzer.summarize(
            hosts: visibleHosts,
            snapshots: snapshots,
            thresholds: performanceThresholds,
            settling: settlingKeys
        )
    }

    /// Problem keys per machine that have not lasted the alert delay yet.
    var settlingKeys: [String: Set<String>] {
        settlingProblems.mapValues { Set($0.map(\.key)) }
    }

    /// One muted line for a machine whose trouble is not alerting yet: being retried, or problems settling.
    func holdNote(for hostID: String, now: Date = Date()) -> String? {
        guard let settling = settlingProblems[hostID], !settling.isEmpty else { return nil }
        if let away = settling.first(where: { $0.key == AlertProblem.unreachableKey }) {
            return AlertHoldWording.retrying(since: away.since)
        }
        return AlertHoldWording.watching(settling, now: now)
    }

    func setAlertHoldSeconds(_ seconds: Int) {
        guard AlertHoldSetting.choices.contains(seconds) else { return }
        alertHoldSeconds = seconds
        alertHold.holdSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: AlertHoldSetting.defaultsKey)
        notice = seconds == 0 ? "Problems alert right away" : "Problems alert once they last \(AlertHoldSetting.label(seconds).lowercased())"
    }

    var attentionCount: Int {
        attentionSummary.uniqueAttentionCount
    }

    /// The menu-bar icon leaves out machines whose alerts are muted, so planned
    /// maintenance does not keep the status item lit. The panel still lists them.
    var menuAttentionSummary: FleetAttentionSummary {
        let now = Date()
        return FleetAttentionAnalyzer.summarize(
            hosts: visibleHosts.filter { !AlertSnoozePolicy.isActive(alertSnoozes[$0.id], now: now) },
            snapshots: snapshots,
            thresholds: performanceThresholds,
            settling: settlingKeys
        )
    }

    var menuStatusText: String? {
        menuAttentionSummary.compactDescription
    }

    var onlineCount: Int {
        attentionSummary.onlineCount
    }

    var unreachableCount: Int {
        attentionSummary.unreachableCount
    }

    var accessIssueCount: Int {
        attentionSummary.monitoringAccessIssueCount
    }

    var slowConnectionCount: Int {
        attentionSummary.performanceWarningCount
    }

    var serviceOrResourceAlertCount: Int {
        attentionSummary.serviceOrResourceAlertCount
    }

    var codexUpdateAvailableHosts: [FleetHost] {
        CodexUpdatePlanner.availableHosts(
            hosts: hosts,
            snapshots: snapshots,
            latestVersion: latestCodexVersion
        )
    }

    var codexDesktopAppHosts: [FleetHost] {
        hosts.filter(\.supportsCodexDesktopApp)
    }

    private var macOSCodexDesktopAppHosts: [FleetHost] {
        codexDesktopAppHosts.filter { $0.codexDesktopAppPlatform == .macOS }
    }

    private var codexDesktopAppReleaseSourcesReady: Bool {
        codexDesktopAppReleaseSummary.unavailableCount == 0
            && (macOSCodexDesktopAppHosts.isEmpty || latestCodexDesktopAppRelease != nil)
    }

    var codexDesktopAppSummary: CodexDesktopAppSummary {
        CodexDesktopAppReportBuilder.summarize(hosts: codexDesktopAppHosts, snapshots: snapshots)
    }

    var codexDesktopAppReleaseSummary: CodexDesktopAppReleaseSummary {
        CodexDesktopAppReleaseChecker.summarize(
            hosts: codexDesktopAppHosts,
            snapshots: snapshots,
            latestRelease: codexDesktopAppReleaseCheckFailed ? nil : latestCodexDesktopAppRelease
        )
    }

    var codexDesktopAppUpdateAvailableHosts: [FleetHost] {
        codexDesktopAppHosts.filter { host in
            codexDesktopAppReleaseState(for: host) == .updateAvailable
        }
    }

    func codexDesktopAppReleaseState(for host: FleetHost) -> CodexDesktopAppReleaseState {
        CodexDesktopAppReleaseChecker.state(
            host: host,
            snapshot: snapshots[host.id] ?? HostSnapshot(),
            latestRelease: codexDesktopAppReleaseCheckFailed ? nil : latestCodexDesktopAppRelease
        )
    }

    func codexDesktopAppUsesPacman(on hosts: [FleetHost]) -> Bool {
        hosts.contains { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            return CodexDesktopAppReleaseChecker.provider(for: host, snapshot: snapshot) == .linuxPacman
        }
    }

    private func codexDesktopAppUpdateAvailability(for host: FleetHost) -> Bool? {
        guard host.supportsCodexDesktopApp else { return nil }
        switch codexDesktopAppReleaseState(for: host) {
        case .current: return false
        case .updateAvailable: return true
        case .offline, .missing, .unavailable: return nil
        }
    }

    private func codexDesktopAppStateWireValue(for host: FleetHost) -> String? {
        guard host.supportsCodexDesktopApp else { return nil }
        switch codexDesktopAppReleaseState(for: host) {
        case .current: return "current"
        case .updateAvailable: return "update-available"
        case .offline: return "offline"
        case .missing: return "missing"
        case .unavailable: return "unavailable"
        }
    }

    var codexDesktopAppVerifiedCount: Int {
        codexDesktopAppUpdates.values.filter { $0.phase == .succeeded }.count
    }

    var codexDesktopAppProblemCount: Int {
        codexDesktopAppUpdates.values.filter { $0.phase == .offline || $0.phase == .failed }.count
    }

    var codexUpdateAvailableCount: Int {
        codexUpdateAvailableHosts.count
    }

    var codexUpdateCenterSummary: CodexUpdateCenterSummary {
        CodexUpdateCenterSummary(
            cliUpdateCount: codexUpdateAvailableCount,
            desktopAppUpdateCount: codexDesktopAppReleaseSummary.updateAvailableCount
        )
    }

    var isAnyCodexUpdateRunning: Bool {
        isUpdatingCodex || isUpdatingCodexDesktopApps || isUpdatingAllCodex
    }

    var linuxUpdateHosts: [FleetHost] {
        hosts.filter { host in
            host.supportsLinuxUpdates
                || snapshots[host.id]?.operatingSystem == "Linux"
                || linuxUpdateSnapshots[host.id] != nil
        }
    }

    /// A computer's release and what waits to be installed on its operating system: the Linux Fleetlight's reading
    /// while its feed is fresh (it checks every computer, Macs included), otherwise this Mac's own.
    func systemUpdate(for host: FleetHost) -> SystemUpdateInfo? {
        let snapshot = snapshots[host.id] ?? HostSnapshot()
        let release = snapshot.operatingSystemRelease
        if snapshot.state == .online, snapshot.operatingSystem == "Darwin", let stage = macUpdateStages[host.id] {
            return stage.systemUpdate(checkedAt: Date(timeIntervalSince1970: stage.timestamp))
        }
        if let companion = AgentQuotaStore.shared.companionSoftware, let generatedAt = companion.generatedAt,
           (-300..<CompanionLinuxStatus.feedMaxAge).contains(Date().timeIntervalSince1970 - generatedAt),
           let row = companion.hosts.first(where: { $0.id == host.id }), var system = row.system {
            if system.release == nil { system.release = release }
            return system
        }
        guard snapshot.state == .online else { return nil }
        switch snapshot.operatingSystem {
        case "Darwin":
            let reading = macSoftwareUpdates[host.id]
            return SystemUpdateInfo.mac(release: release, status: reading?.status, checkedAt: reading?.checkedAt)
        case "Linux":
            let presentation = linuxUpdatePresentation(for: host)
            return SystemUpdateInfo.linux(release: release, snapshot: presentation.packageSnapshot,
                                          restartRequired: presentation.canRestart)
        default:
            return nil
        }
    }

    func linuxUpdatePresentation(for host: FleetHost) -> LinuxUpdatePresentation {
        LinuxUpdatePresentationResolver.resolve(
            hostSnapshot: snapshots[host.id],
            packageSnapshot: linuxUpdateSnapshots[host.id] ?? LinuxUpdateSnapshot()
        )
    }

    private var effectiveLinuxUpdateSnapshots: [String: LinuxUpdateSnapshot] {
        Dictionary(uniqueKeysWithValues: linuxUpdateHosts.map { host in
            (host.id, linuxUpdatePresentation(for: host).effectiveSnapshot)
        })
    }

    var linuxUpdateSummary: LinuxUpdateSummary {
        LinuxUpdateAnalyzer.summarize(hosts: linuxUpdateHosts, snapshots: effectiveLinuxUpdateSnapshots)
    }

    var linuxUpdateAvailableHosts: [FleetHost] {
        linuxUpdateHosts.filter { linuxUpdatePresentation(for: $0).canUpdate }
    }

    var linuxRestartRequiredHosts: [FleetHost] {
        linuxUpdateHosts.filter { linuxUpdatePresentation(for: $0).canRestart }
    }

    var linuxRestartVerificationSummary: LinuxRestartVerificationSummary {
        linuxRestartVerificationSummary(at: Date())
    }

    private func linuxRestartVerificationSummary(at now: Date) -> LinuxRestartVerificationSummary {
        LinuxRestartVerificationAnalyzer.summarize(
            hosts: linuxUpdateHosts,
            snapshots: linuxUpdateSnapshots,
            now: now,
            freshnessInterval: max(5 * 60, refreshInterval * 2.5)
        )
    }

    var linuxRestartVerificationStatusText: String {
        if isCheckingLinuxRestartRequirements { return "Verifying restart status…" }
        let summary = linuxRestartVerificationSummary
        var parts: [String] = []
        if summary.requiredCount > 0 {
            parts.append("\(summary.requiredCount) required")
        }
        if summary.recentCount > 0 {
            parts.append("\(summary.recentCount) recent")
        }
        if summary.staleCount > 0 {
            parts.append("\(summary.staleCount) stale")
        }
        if summary.unverifiedCount > 0 {
            parts.append("\(summary.unverifiedCount) unverified")
        }
        return parts.isEmpty ? "No restart verification yet" : "Restart status · " + parts.joined(separator: " · ")
    }

    var observerHosts: [FleetHost] {
        hosts.filter(\.isFleetlightObserver)
    }

    var observerConsistencySummary: ObserverConsistencySummary {
        ObserverConsistencyAnalyzer.summarize(
            expectedObserverIDs: observerHosts.map(\.id),
            outcomes: observerStatusOutcomes,
            freshnessInterval: observerFreshnessInterval
        )
    }

    private var observerFreshnessInterval: TimeInterval {
        max(5 * 60, refreshInterval * 2.5)
    }

    private var observerMaintenanceActivity: ObserverMaintenanceActivity? {
        if isUpdatingLinux { return .updatingLinux }
        if isRestartingLinux { return .restartingLinux }
        if isCheckingLinuxUpdates { return .checkingLinuxUpdates }
        if isCheckingLinuxRestartRequirements { return .verifyingLinuxRestarts }
        return nil
    }

    private var isAnyUpdateOperationRunningExceptMobileControl: Bool {
        isLocalUpdateAuditRunning || isValidatingRoutes || isAnyCodexUpdateRunning || isCheckingCodexRelease || isCheckingCodexDesktopAppRelease || isCheckingLinuxUpdates || isCheckingLinuxRestartRequirements || isCheckingObserverConsistency || isUpdatingLinux || isRestartingLinux
    }

    private var isCodexUpdateExecutionBlocked: Bool {
        mobileControlActiveCheckID != nil
            || isLocalUpdateAuditRunning
            || isValidatingRoutes
            || isCheckingCodexRelease
            || isCheckingCodexDesktopAppRelease
            || isCheckingLinuxUpdates
            || isCheckingLinuxRestartRequirements
            || isCheckingObserverConsistency
            || isUpdatingLinux
            || isRestartingLinux
    }

    var isAnyUpdateOperationRunning: Bool {
        isRefreshQueued
            || mobileControlActiveJobID != nil
            || mobileControlActiveCheckID != nil
            || isLocalUpdateAuditRunning
            || isAnyUpdateOperationRunningExceptMobileControl
    }

    var isCheckingAllUpdates: Bool {
        isLocalUpdateAuditRunning || mobileControlActiveCheckID != nil
    }

    private var isLocalUpdateAuditRunning: Bool {
        localUpdateAudit.map { !$0.state.isTerminal } == true
    }

    private var isLinuxRefreshBlocked: Bool {
        linuxRefreshDeferralDepth > 0 || isCheckingLinuxUpdates || isCheckingLinuxRestartRequirements || isUpdatingLinux || isRestartingLinux
    }

    var isManualRefreshDisabled: Bool {
        isRefreshQueued
            || mobileControlActiveJobID != nil
            || mobileControlActiveCheckID != nil
            || isLocalUpdateAuditRunning
            || isAnyCodexUpdateRunning
            || isCheckingObserverConsistency
            || isCheckingCodexRelease
            || isCheckingCodexDesktopAppRelease
            || (!isLinuxRefreshBlocked && (isRefreshing || isValidatingRoutes || !refreshingHostIDs.isEmpty))
    }

    var localUpdateAuditStatusText: String? {
        guard let audit = localUpdateAudit else { return nil }
        if !audit.state.isTerminal {
            return audit.detail
        }
        switch audit.state {
        case .succeeded: return "All checks completed"
        case .partial: return "Some checks couldn’t complete"
        case .failed: return "No checks completed"
        case .queued, .running: return audit.detail
        }
    }

    var localUpdateAuditStatusLabel: String {
        guard let audit = localUpdateAudit else { return "" }
        let timestamp = audit.finishedAt?.formatted(date: .omitted, time: .shortened)
        switch audit.state {
        case .queued: return "Queued"
        case .running: return "Checking"
        case .partial:
            return timestamp.map { "Checked with gaps · \($0)" } ?? "Checked with gaps"
        case .succeeded, .failed:
            return timestamp.map { "Checked \($0)" } ?? "Checked"
        }
    }

    var codexUpdateCenterStatusText: String {
        if isUpdatingAllCodex { return "Updating CLI first, then desktop apps" }
        if isCheckingAllUpdates { return "Checking installed versions, release feeds, and Linux packages…" }
        if isCheckingCodexRelease || isCheckingCodexDesktopAppRelease {
            return "Checking CLI and desktop app releases…"
        }
        if codexUpdateCenterSummary.totalUpdateCount > 0 {
            return codexUpdateCenterSummary.detail + " available"
        }
        if codexReleaseCheckFailed && codexDesktopAppReleaseCheckFailed {
            return "Both release feeds are unavailable"
        }
        if codexReleaseCheckFailed || codexDesktopAppReleaseCheckFailed {
            return "No known updates · one release feed unavailable"
        }
        let desktopCheckProblemCount = codexDesktopAppReleaseSummary.unavailableCount
        if desktopCheckProblemCount > 0 {
            return "\(desktopCheckProblemCount) desktop app\(desktopCheckProblemCount == 1 ? " needs" : "s need") a fresh check"
        }
        if codexDesktopAppReleaseSummary.missingCount > 0 {
            let count = codexDesktopAppReleaseSummary.missingCount
            return "\(count) desktop app\(count == 1 ? " is" : "s are") not installed"
        }
        if latestCodexVersion != nil, codexDesktopAppReleaseSourcesReady, hasCheckedUpdateTarget {
            return "No updates on checked machines"
        }
        return "Run a fresh read-only update check"
    }

    var codexFleetVersionSummary: CodexFleetVersionSummary {
        CodexFleetVersionAnalyzer.summarize(
            hosts: hosts,
            snapshots: snapshots,
            latestVersion: latestCodexVersion
        )
    }

    func codexFleetVersionState(for host: FleetHost) -> CodexFleetVersionState {
        CodexFleetVersionAnalyzer.state(
            snapshot: snapshots[host.id] ?? HostSnapshot(),
            latestVersion: latestCodexVersion
        )
    }

    var hasComparableOnlineCodexMachine: Bool {
        hosts.contains { host in
            let snapshot = snapshots[host.id]
            return snapshot?.state == .online
                && snapshot?.codexVersion != nil
                && snapshot?.codexVersion != "Not installed"
                && snapshot?.codexVersion != "Unavailable"
        }
    }

    var hasCheckedUpdateTarget: Bool {
        hasComparableOnlineCodexMachine
            || codexDesktopAppReleaseSummary.currentCount > 0
            || codexDesktopAppReleaseSummary.updateAvailableCount > 0
            || codexDesktopAppReleaseSummary.missingCount > 0
    }

    var onlineCodexMachinesAreCurrent: Bool {
        latestCodexVersion != nil
            && !codexReleaseCheckFailed
            && hasComparableOnlineCodexMachine
            && codexUpdateAvailableHosts.isEmpty
    }

    var codexReleaseSummary: String? {
        if let latestCodexVersion {
            if codexUpdateAvailableCount > 0 {
                let qualifier = codexReleaseCheckFailed ? "last known latest" : "latest"
                return "\(codexUpdateAvailableCount) update\(codexUpdateAvailableCount == 1 ? "" : "s") available · \(qualifier) \(latestCodexVersion)"
            }
            if codexReleaseCheckFailed {
                return hasComparableOnlineCodexMachine
                    ? "No known updates · last known latest \(latestCodexVersion)"
                    : "Last known Codex \(latestCodexVersion)"
            }
            return hasComparableOnlineCodexMachine
                ? "Online machines current · latest \(latestCodexVersion)"
                : "Latest Codex \(latestCodexVersion)"
        }
        if isCheckingCodexRelease { return "Checking latest Codex…" }
        if codexReleaseCheckFailed { return "Latest Codex version unavailable" }
        return nil
    }

    var codexReleaseFreshnessText: String {
        ReleaseCheckFreshness.label(
            checkedAt: codexReleaseCheckedAt,
            failed: codexReleaseCheckFailed
        )
    }

    var codexDesktopAppReleaseFreshnessText: String {
        ReleaseCheckFreshness.label(
            checkedAt: codexDesktopAppReleaseCheckedAt,
            failed: codexDesktopAppReleaseCheckFailed
        )
    }

    var codexAvailableUpdateConfirmationText: String {
        let count = codexUpdateAvailableCount
        let target = count == 1 ? "the outdated online machine" : "\(count) outdated online machines"
        if let latestCodexVersion {
            return "Update Codex on \(target) to \(latestCodexVersion)?"
        }
        return "Update Codex on \(target)?"
    }

    var codexAllUpdateConfirmationText: String {
        let target = hosts.count == 1 ? "this machine" : "all \(hosts.count) machines"
        return "Update Codex on \(target)? Offline machines cannot complete until they are reachable."
    }

    var codexUpdateVerifiedCount: Int {
        codexUpdates.values.filter { $0.phase == .succeeded }.count
    }

    var codexUpdateOfflineCount: Int {
        codexUpdates.values.filter { $0.phase == .offline }.count
    }

    var codexUpdateFailedCount: Int {
        codexUpdates.values.filter { $0.phase == .failed }.count
    }

    var codexUpdateProblemCount: Int {
        codexUpdateOfflineCount + codexUpdateFailedCount
    }

    var codexUpdateRetryReadyHosts: [FleetHost] {
        let onlineHostIDs = Set(hosts.compactMap { host in
            snapshots[host.id]?.state == .online ? host.id : nil
        })
        let retryHostIDs = CodexUpdateRecoveryPlanner.retryHostIDs(
            orderedHostIDs: codexUpdateBatch?.targetHostIDs ?? hosts.map(\.id),
            problemHostIDs: codexUpdateProblemHostIDs,
            onlineHostIDs: onlineHostIDs
        )
        let hostsByID = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        return retryHostIDs.compactMap { hostsByID[$0] }
    }

    var codexUpdateRetryReadyCount: Int {
        codexUpdateRetryReadyHosts.count
    }

    var codexUpdateOutcomeSummary: String? {
        guard !codexUpdates.isEmpty else { return nil }
        let incomplete = codexUpdates.values.filter { !$0.phase.isTerminal }.count
        return CodexUpdateResultPresentation.summary(
            verifiedCount: codexUpdateVerifiedCount,
            offlineCount: codexUpdateOfflineCount,
            failedCount: codexUpdateFailedCount,
            pendingCount: incomplete,
            finishedAt: codexUpdateBatch?.finishedAt
        )
    }

    var codexUpdateResultIsHistorical: Bool {
        codexUpdateBatch?.finishedAt != nil && !isUpdatingCodex
    }

    var codexUpdateOutcomeHelp: String {
        let timestamp = codexUpdateBatch?.finishedAt?.formatted(date: .abbreviated, time: .shortened)
            ?? "an earlier session"
        return "Saved operation result from \(timestamp). Current and Update Available badges come from live probes. Clear Result removes only this saved operation history."
    }

    var codexRetryConfirmationText: String {
        let ready = codexUpdateRetryReadyCount
        let target = ready == 1 ? "the reachable problem machine" : "\(ready) reachable problem machines"
        let remaining = max(0, codexUpdateProblemCount - ready)
        let suffix = remaining == 0
            ? ""
            : " \(remaining) machine\(remaining == 1 ? " is" : "s are") still unreachable and will remain listed."
        return "Retry Codex on \(target)?\(suffix)"
    }

    private var codexUpdateProblemHostIDs: Set<String> {
        Set(codexUpdates.compactMap { entry in
            switch entry.value.phase {
            case .offline, .failed:
                entry.key
            case .notAttempted, .updating, .succeeded:
                nil
            }
        })
    }

    var attentionDescription: String {
        var parts: [String] = []
        if unreachableCount > 0 {
            parts.append("\(unreachableCount) can’t connect")
        }
        if accessIssueCount > 0 {
            parts.append("\(accessIssueCount) access issue\(accessIssueCount == 1 ? "" : "s")")
        }
        if slowConnectionCount > 0 {
            parts.append("\(slowConnectionCount) slow")
        }
        if serviceOrResourceAlertCount > 0 {
            parts.append("\(serviceOrResourceAlertCount) service/resource alert\(serviceOrResourceAlertCount == 1 ? "" : "s")")
        }
        let restarts = attentionSummary.restartCount
        if restarts > 0 { parts.append("\(restarts) restart\(restarts == 1 ? "" : "s") required") }
        return parts.isEmpty ? "All visible machines are healthy" : parts.joined(separator: " · ")
    }

    var visibleHosts: [FleetHost] {
        hosts.filter { !hiddenHostIDs.contains($0.id) }
    }

    var displayedHosts: [FleetHost] {
        let filteredHosts = visibleHosts.filter { host in
            FleetAttentionAnalyzer.matches(
                snapshot: snapshots[host.id] ?? HostSnapshot(),
                thresholds: performanceThresholds,
                filter: fleetStatusFilter
            )
        }
        return FleetHostSorter.sort(
            hosts: filteredHosts,
            snapshots: snapshots,
            thresholds: performanceThresholds,
            pinnedHostIDs: pinnedHostIDs,
            mode: fleetSortMode
        )
    }

    var refreshIntervalLabel: String {
        switch Int(refreshInterval) {
        case 30: "30 sec"
        case 60: "1 min"
        case 120: "2 min"
        case 300: "5 min"
        default: "\(Int(refreshInterval)) sec"
        }
    }

    var refreshProgressLabel: String {
        let completed = max(0, hosts.count - refreshingHostIDs.count)
        return completed == 0
            ? "Starting fast refresh…"
            : "Refreshing · \(completed)/\(hosts.count) machines ready"
    }

    var lastRefreshDurationLabel: String? {
        guard let milliseconds = lastRefreshDurationMilliseconds else { return nil }
        return milliseconds >= 1_000
            ? String(format: "%.1f s", Double(milliseconds) / 1_000)
            : "\(milliseconds) ms"
    }

    func start() async {
        guard !started else { return }
        started = true
        MobileFeedHTTPServer.shared.start(
            controlHandler: { [weak self] request in
                guard let self else {
                    return MobileControlHTTPResponse(
                        statusCode: 503,
                        reason: "Service Unavailable",
                        body: Data(#"{"schemaVersion":1,"error":{"code":"controller-unavailable","message":"Fleetlight is unavailable"}}"#.utf8)
                    )
                }
                return await self.handleMobileControlHTTPRequest(request)
            },
            localPairingHandler: { [weak self] request in
                guard let self else {
                    return MobileControlHTTPResponse(
                        statusCode: 503,
                        reason: "Service Unavailable",
                        body: Data(#"{"schemaVersion":1,"error":{"code":"controller-unavailable","message":"Fleetlight is unavailable"}}"#.utf8)
                    )
                }
                return await self.handleLocalMobilePairingStartRequest(request)
            }
        )
        mobileControlCredentialCountTask = Task { @MainActor [weak self] in
            let count = await Task.detached(priority: .utility) {
                MobileControlCredentialStore.shared.count()
            }.value
            guard !Task.isCancelled else { return }
            self?.mobileControlPairedDeviceCount = count
        }
        scheduleObserverHeartbeat()
        DashboardWindowPresenter.shared.registerScriptingHook(model: self)
        AgentQuotaStore.shared.start()
        FleetWatchStore.shared.start(model: self)
        let startupStartedAt = DispatchTime.now().uptimeNanoseconds
        reconcileLaunchAtLoginOnStartup()
        let historyIndexTask = Task.detached(priority: .utility) {
            let samples = await MetricHistoryStore.shared.recent(hours: 7 * 24)
            return HistoryIndexBuilder.build(samples: samples)
        }
        async let loadedIncidents = IncidentStore.shared.recent(limit: 500)
        incidents = await loadedIncidents
        let incidentsReadyMilliseconds = Self.elapsedMilliseconds(since: startupStartedAt)
        let configuredHostIDs = Set(hosts.map(\.id))
        activeIncidentState = ActiveIncidentState(
            events: incidents.filter { configuredHostIDs.contains($0.hostID) }
        )
        activeIncidents = activeIncidentState.activeEvents
        for hostID in activeIncidentState.hostDownHostIDs {
            failureCounts[hostID] = 2
        }
        for hostID in activeIncidentState.performanceWarningHostIDs {
            performanceFailureCounts[hostID] = 2
        }
        let refreshTask = Task { await refreshAll() }
        mergeHistoryIndex(await historyIndexTask.value)
        let historyReadyMilliseconds = Self.elapsedMilliseconds(since: startupStartedAt)
        _ = await refreshTask.value
        // Linux package candidates need a release check after a cold start;
        // the lightweight host probe alone cannot establish update status.
        if !isAnyUpdateOperationRunning,
           codexDesktopAppHosts.contains(where: { $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true }) {
            await checkCodexDesktopAppReleaseNow()
        }
        await ActivityLogger.shared.append(
            event: "startup-performance",
            detail: "incidents=\(incidentsReadyMilliseconds)ms; history=\(historyReadyMilliseconds)ms; refresh=\(lastRefreshDurationMilliseconds ?? 0)ms; total=\(Self.elapsedMilliseconds(since: startupStartedAt))ms"
        )
        if let batch = codexUpdateBatch, batch.finishedAt == nil {
            await resumeCodexUpdateBatch()
        }
        if let batch = linuxUpdateBatch, batch.finishedAt == nil {
            await resumeLinuxUpdateBatch()
        }
        if !isAnyUpdateOperationRunning { schedulePolling() }
    }

    func requestRefreshAll() async {
        let releaseCheckInProgress = isCheckingCodexRelease || isCheckingCodexDesktopAppRelease
        guard mobileControlActiveJobID == nil else {
            notice = "Wait for the Android-requested fleet operation to finish"
            return
        }
        guard !isAnyCodexUpdateRunning, !isCheckingObserverConsistency else {
            notice = "Wait for the current fleet operation to finish"
            return
        }
        if !isLinuxRefreshBlocked, !isCheckingAllUpdates, !releaseCheckInProgress,
           isRefreshing || isValidatingRoutes || !refreshingHostIDs.isEmpty {
            notice = "A fleet refresh is already running"
            return
        }

        switch refreshRequestQueue.request(
            isBlocked: isLinuxRefreshBlocked || isCheckingAllUpdates || releaseCheckInProgress
        ) {
        case .startNow:
            isRefreshQueued = refreshRequestQueue.isQueued
            _ = await refreshAll()
        case .queued:
            isRefreshQueued = true
            notice = "Refresh queued · it will run automatically after the current check finishes"
            await ActivityLogger.shared.append(
                event: "refresh-queued",
                detail: "Waiting for the current read-only check or Linux maintenance to finish"
            )
        case .alreadyQueued:
            isRefreshQueued = true
            notice = "Refresh is already queued after Linux work"
        }
    }

    private func beginLinuxRefreshDeferral() {
        linuxRefreshDeferralDepth += 1
    }

    private func endLinuxRefreshDeferral() {
        guard linuxRefreshDeferralDepth > 0 else { return }
        linuxRefreshDeferralDepth -= 1
        guard linuxRefreshDeferralDepth == 0 else { return }

        if refreshRequestQueue.isQueued {
            scheduleQueuedRefreshIfNeeded()
        } else if started {
            schedulePolling()
        }
    }

    private func scheduleQueuedRefreshIfNeeded() {
        guard refreshRequestQueue.isQueued, queuedRefreshTask == nil else { return }
        queuedRefreshTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.queuedRefreshTask = nil
            await self.runQueuedRefreshIfReady()
        }
    }

    private func runQueuedRefreshIfReady() async {
        let isBlocked = isCheckingAllUpdates
            || mobileControlActiveJobID != nil
            || isAnyCodexUpdateRunning
            || isCheckingObserverConsistency
            || isCheckingCodexRelease
            || isCheckingCodexDesktopAppRelease
            || isLinuxRefreshBlocked
            || isRefreshing
            || isValidatingRoutes
            || !refreshingHostIDs.isEmpty
        guard refreshRequestQueue.takeIfReady(isBlocked: isBlocked) else {
            isRefreshQueued = refreshRequestQueue.isQueued
            return
        }

        isRefreshQueued = false
        notice = "Running queued fleet refresh…"
        let startedLogTask = Task {
            await ActivityLogger.shared.append(
                event: "queued-refresh-started",
                detail: "Linux maintenance finished"
            )
        }
        let didRefresh = await refreshAll()
        await startedLogTask.value

        if didRefresh {
            await ActivityLogger.shared.append(
                event: "queued-refresh-completed",
                detail: "All machines rechecked"
            )
            notice = "Queued refresh completed · all machines rechecked"
        } else {
            _ = refreshRequestQueue.request(isBlocked: true)
            isRefreshQueued = true
            notice = "Refresh remains queued · waiting for the current operation"
        }

        if started { schedulePolling() }
    }

    @discardableResult
    func refreshAll(
        forceReleaseChecks: Bool = false,
        mobileControlCheckID: UUID? = nil,
        publishFeed: Bool = true,
        allowingCodexUpdateOperation: Bool = false
    ) async -> Bool {
        guard mobileControlActiveCheckID == nil || mobileControlActiveCheckID == mobileControlCheckID,
              (mobileControlActiveJobID == nil || allowingCodexUpdateOperation),
              (!isLocalUpdateAuditRunning || !publishFeed),
              !isCheckingCodexRelease,
              !isCheckingCodexDesktopAppRelease,
              (allowingCodexUpdateOperation || !isAnyCodexUpdateRunning),
              !isCheckingObserverConsistency,
              !isRefreshing,
              !isValidatingRoutes,
              refreshingHostIDs.isEmpty,
              !isLinuxRefreshBlocked else { return false }
        let refreshStartedAt = DispatchTime.now().uptimeNanoseconds
        isRefreshing = true
        notice = nil

        let releaseRetryInterval = codexReleaseCheckFailed
            ? Self.failedCodexReleaseRetryInterval
            : Self.codexReleaseCheckInterval
        let shouldCheckCodexRelease = forceReleaseChecks || (codexReleaseCheckedAt.map {
            Date().timeIntervalSince($0) >= releaseRetryInterval
        } ?? true)
        let codexReleaseTask: Task<String?, Never>?
        if shouldCheckCodexRelease {
            isCheckingCodexRelease = true
            codexReleaseTask = Task { await Self.fetchLatestCodexRelease() }
        } else {
            codexReleaseTask = nil
        }

        let appReleaseRetryInterval = codexDesktopAppReleaseCheckFailed
            ? Self.failedCodexReleaseRetryInterval
            : Self.codexReleaseCheckInterval
        let shouldCheckAppRelease = !macOSCodexDesktopAppHosts.isEmpty && (forceReleaseChecks || (codexDesktopAppReleaseCheckedAt.map {
            Date().timeIntervalSince($0) >= appReleaseRetryInterval
        } ?? true))
        // Linux package candidates are not part of the lightweight host probe.
        // Recheck them on the release cadence so normal refreshes do not retain
        // a stale candidate until somebody explicitly runs Check All.
        updateCompanionLinuxCoverage()
        let linuxDesktopAppReleaseHosts = codexDesktopAppHosts.filter {
            $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true
                && (forceReleaseChecks || !companionLinuxCoverage.desktop.contains($0.id))
        }
        let shouldCheckLinuxDesktopAppRelease = !linuxDesktopAppReleaseHosts.isEmpty && (
            forceReleaseChecks || linuxDesktopAppReleaseHosts.contains { host in
                guard let checkedAt = snapshots[host.id]?.codexDesktopAppReleaseCheckedAt else { return true }
                return Date().timeIntervalSince(checkedAt) >= Self.codexReleaseCheckInterval
            }
        )
        let appReleaseTask: Task<String?, Never>?
        if shouldCheckAppRelease || shouldCheckLinuxDesktopAppRelease {
            isCheckingCodexDesktopAppRelease = true
        }
        if shouldCheckAppRelease {
            appReleaseTask = Task { await Self.fetchLatestCodexDesktopAppRelease() }
        } else {
            appReleaseTask = nil
            if macOSCodexDesktopAppHosts.isEmpty {
                codexDesktopAppReleaseCheckFailed = false
                UserDefaults.standard.set(false, forKey: "codexDesktopAppReleaseCheckFailed")
            }
        }

        let previousSnapshots = snapshots
        let hostsByID = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        let isInitialRefresh = lastRefresh == nil
        let hasRemoteRoutes = hosts.contains { !$0.isLocal && !$0.routes.isEmpty }
        let shouldValidateFreshSSH = hasRemoteRoutes && (lastFreshSSHValidationAt.map {
            Date().timeIntervalSince($0) >= Self.freshSSHValidationInterval
        } ?? false)
        refreshingHostIDs = Set(hosts.map(\.id))
        var probeLogEntries: [ActivityLogEntry] = []
        var pendingTransitions: [(FleetHost, HostSnapshot?, HostSnapshot)] = []
        var firstHostReadyMilliseconds: Int?

        await withTaskGroup(of: (String, HostSnapshot).self) { group in
            for host in hosts {
                group.addTask {
                    let snapshot = await Self.probe(host: host)
                    return (host.id, snapshot)
                }
            }

            for await (alias, probedSnapshot) in group {
                guard let host = hostsByID[alias] else { continue }
                let previous = previousSnapshots[alias]
                let snapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
                    probed: probedSnapshot,
                    previous: previous
                )
                snapshots[alias] = snapshot
                scheduleMacSoftwareUpdateCheck(for: host)
                refreshingHostIDs.remove(alias)
                if firstHostReadyMilliseconds == nil {
                    firstHostReadyMilliseconds = Self.elapsedMilliseconds(since: refreshStartedAt)
                }
                pendingTransitions.append((host, previous, snapshot))
                probeLogEntries.append(probeLogEntry(hostID: alias, snapshot: snapshot))
            }
        }
        refreshingHostIDs.removeAll()
        if lastFreshSSHValidationAt == nil {
            lastFreshSSHValidationAt = Date()
        }
        lastPrimaryRefreshDurationMilliseconds = Self.elapsedMilliseconds(since: refreshStartedAt)
        for (host, previous, current) in pendingTransitions {
            await handleTransitions(
                host: host,
                previous: previous,
                current: current,
                isInitialRefresh: isInitialRefresh
            )
        }
        await ActivityLogger.shared.append(probeLogEntries)

        await reconcileLinuxRestartRequirementsFromProbes()
        await revalidateFailedLinuxUpdateProgress()
        await revalidateRecoveredLinuxUpdateHosts()
        await refreshObserverConsistency()

        if let codexReleaseTask {
            applyCodexReleaseResult(await codexReleaseTask.value)
        }
        await applyCompanionLinuxStatus()
        if shouldCheckLinuxDesktopAppRelease {
            _ = await refreshLinuxCodexDesktopAppReleaseChecksAfterLinuxMetadata(
                startedAt: Date(),
                excluding: forceReleaseChecks ? [] : companionLinuxCoverage.desktop
            )
        }
        if let appReleaseTask {
            applyCodexDesktopAppReleaseResult(await appReleaseTask.value)
        } else if shouldCheckLinuxDesktopAppRelease {
            isCheckingCodexDesktopAppRelease = false
        }
        await reconcileCodexUpdateFailuresVerifiedCurrent()
        await reconcileCodexUpdateResultSuperseded()
        await postCodexUpdateAlertsIfNeeded()
        let historyBatch = await MetricHistoryStore.shared.append(snapshots: snapshots)
        appendHistoryBatch(historyBatch)
        lastRefresh = Date()
        lastRefreshDurationMilliseconds = Self.elapsedMilliseconds(since: refreshStartedAt)
        if publishFeed { publishMobileFeed() }
        isRefreshing = false
        let coldValidationStarted = shouldValidateFreshSSH && startFreshSSHValidation()
        scheduleAutomaticLinuxUpdateCheckIfNeeded()
        followPrimaryFleetDefinitionIfNeeded()
        await ActivityLogger.shared.append(
            event: "refresh-performance",
            detail: "first=\(firstHostReadyMilliseconds ?? 0)ms; primary=\(lastPrimaryRefreshDurationMilliseconds ?? 0)ms; total=\(lastRefreshDurationMilliseconds ?? 0)ms; hosts=\(hosts.count); coldValidationStarted=\(coldValidationStarted)"
        )
        scheduleQueuedRefreshIfNeeded()
        return true
    }

    /// Linux package status used to refresh only on demand, so the mobile feed could carry
    /// counts that were weeks old. Re-run the read-only check about once an hour, after a
    /// fleet refresh, whenever any Linux machine's package data is older than that.
    private func scheduleAutomaticLinuxUpdateCheckIfNeeded() {
        // Computers the companion Fleetlight checks every 15 minutes are not refreshed from here as well.
        let targets = linuxUpdateHosts.filter { !companionLinuxCoverage.packages.contains($0.id) }
        guard !targets.isEmpty,
              started,
              mobileControlActiveCheckID == nil,
              mobileControlActiveJobID == nil,
              !isAnyUpdateOperationRunning,
              !isValidatingRoutes else { return }
        if let lastAttempt = lastAutomaticLinuxUpdateCheckAt,
           Date().timeIntervalSince(lastAttempt) < Self.linuxUpdateCheckInterval {
            return
        }
        let stale = targets.contains { host in
            guard let checkedAt = linuxUpdateSnapshots[host.id]?.checkedAt else { return true }
            return Date().timeIntervalSince(checkedAt) >= Self.linuxUpdateCheckInterval
        }
        guard stale else { return }
        lastAutomaticLinuxUpdateCheckAt = Date()
        let targetIDs = Set(targets.map(\.id))
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.checkLinuxUpdates(onlyHostIDs: targetIDs)
            await ActivityLogger.shared.append(
                event: "linux-update-auto-check",
                detail: LinuxUpdateSummaryText.checkCompletion(for: self.linuxUpdateSummary)
            )
        }
    }


    // MARK: - Following a primary observer's fleet definition

    /// The observer whose fleet.json this Mac copies, when fleet.json names a primary and it is
    /// not this Mac. Primaries and single-observer fleets return nil.
    var followedPrimaryObserver: FleetHost? {
        guard let primaryID = fleetConfiguration.primaryObserverID,
              let primary = hosts.first(where: { $0.id == primaryID }),
              !primary.isLocal else { return nil }
        return primary
    }

    private func followedFleetDefinitionEditFailure() -> String? {
        guard let primary = followedPrimaryObserver else { return nil }
        return machineConfigurationFailure(
            "This Mac follows \(primary.displayName)'s machine list; change machines on \(primary.displayName) and they will be copied here"
        )
    }

    /// Two observers that each keep a hand-edited fleet.json drift apart (2026-10-09: one still
    /// watched Docker and Samba on a machine the other had trimmed, so the phone showed an alert
    /// that depended on which observer answered first). A secondary now copies the primary's
    /// fleet.json over SSH every few minutes, so there is exactly one place to edit machines.
    private func followPrimaryFleetDefinitionIfNeeded() {
        guard let primary = followedPrimaryObserver,
              started,
              mobileControlActiveCheckID == nil,
              mobileControlActiveJobID == nil else { return }
        if let lastAttempt = lastFleetDefinitionFollowAt,
           Date().timeIntervalSince(lastAttempt) < Self.fleetDefinitionFollowInterval {
            return
        }
        lastFleetDefinitionFollowAt = Date()
        let routeAlias = snapshots[primary.id]?.routeAlias ?? primary.routes.first?.alias
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Self.fetchFleetDefinition(host: primary, routeAlias: routeAlias)
            await self.applyFollowedFleetDefinition(result, from: primary)
        }
    }

    nonisolated private static func fetchFleetDefinition(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        guard let routeAlias else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        let command = "cat \"$HOME/Library/Application Support/Fleetlight/fleet.json\""
        return await CommandRunner.runAsync(
            executable: "/usr/bin/ssh",
            arguments: SSHCommandArguments.build(
                routeAlias: routeAlias,
                command: command,
                connectTimeout: 5,
                serverAliveInterval: 15,
                serverAliveCountMax: 2
            ),
            timeout: 20
        )
    }

    private func applyFollowedFleetDefinition(_ result: CommandResult, from primary: FleetHost) async {
        func report(_ detail: String, event: String = "fleet-definition-follow") async {
            guard detail != lastFleetDefinitionFollowDetail else { return }
            lastFleetDefinitionFollowDetail = detail
            await ActivityLogger.shared.append(event: event, host: primary.id, detail: detail)
        }
        guard result.exitCode == 0, !result.timedOut else {
            let reason = result.timedOut ? "timed out" : result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            await report("fetch failed: \(String(reason.prefix(160)))", event: "fleet-definition-follow-failed")
            return
        }
        guard let data = result.stdout.data(using: .utf8), !data.isEmpty, data.count <= 256 * 1024,
              let fetched = try? JSONDecoder().decode(FleetConfiguration.self, from: data) else {
            await report("primary fleet.json could not be decoded", event: "fleet-definition-follow-failed")
            return
        }
        let errors = fetched.validationErrors
        guard errors.isEmpty else {
            await report("primary fleet.json is invalid: \(errors.joined(separator: "; "))", event: "fleet-definition-follow-failed")
            return
        }
        guard fetched.primaryObserverID == primary.id else {
            await report("primary fleet.json does not name \(primary.id) as primary; not following", event: "fleet-definition-follow-failed")
            return
        }
        guard let localID = hosts.first(where: \.isLocal)?.id,
              fetched.hosts.contains(where: { $0.id == localID }) else {
            await report("primary fleet.json no longer lists this Mac; not following", event: "fleet-definition-follow-failed")
            return
        }
        guard fetched != fleetConfiguration else {
            await report("in sync · \(fetched.hosts.count) machines")
            return
        }
        guard canModifyMachineConfiguration else { return } // picked up on a later cycle
        let reused = Set(fetched.hosts.map(\.id)).intersection(retiredMachineIDs)
        if !reused.isEmpty {
            // The primary re-added these deliberately; their retained history stays attached.
            retiredMachineIDs.subtract(reused)
            UserDefaults.standard.set(Array(retiredMachineIDs).sorted(), forKey: "retiredMachineIDs")
        }
        let changes = Self.describeFleetDefinitionChanges(from: fleetConfiguration, to: fetched)
        if let failure = saveAndApplyFleetConfiguration(fetched, successNotice: "Followed \(primary.displayName): \(changes)") {
            await report("apply failed: \(failure)", event: "fleet-definition-follow-failed")
        } else {
            await report("applied: \(changes)", event: "fleet-definition-followed")
        }
    }

    nonisolated private static func describeFleetDefinitionChanges(
        from previous: FleetConfiguration,
        to next: FleetConfiguration
    ) -> String {
        let previousByID = Dictionary(uniqueKeysWithValues: previous.hosts.map { ($0.id, $0) })
        let nextByID = Dictionary(uniqueKeysWithValues: next.hosts.map { ($0.id, $0) })
        let added = next.hosts.filter { previousByID[$0.id] == nil }.map(\.displayName)
        let removed = previous.hosts.filter { nextByID[$0.id] == nil }.map(\.displayName)
        let changed = next.hosts.filter { host in
            guard let before = previousByID[host.id] else { return false }
            return before != host
        }.map(\.displayName)
        var parts: [String] = []
        if !added.isEmpty { parts.append("added \(added.joined(separator: ", "))") }
        if !removed.isEmpty { parts.append("removed \(removed.joined(separator: ", "))") }
        if !changed.isEmpty { parts.append("updated \(changed.joined(separator: ", "))") }
        if previous.primaryObserverID != next.primaryObserverID { parts.append("primary observer changed") }
        let kept = Set(previousByID.keys).intersection(nextByID.keys)
        if previous.hosts.map(\.id).filter(kept.contains) != next.hosts.map(\.id).filter(kept.contains) {
            parts.append("new machine order")
        }
        return parts.isEmpty ? "no machine changes" : parts.joined(separator: "; ")
    }

    /// The machine's configured name for everything published to the phone. The Mac UI relabels
    /// its own machine "This Mac", which on a phone reading two observers meant two different
    /// machines both called "This Mac".
    private func feedDisplayName(for host: FleetHost) -> String {
        fleetConfiguration.hosts.first(where: { $0.id == host.id })?.displayName ?? host.displayName
    }

    @discardableResult
    private func startFreshSSHValidation() -> Bool {
        guard !isValidatingRoutes, !isAnyUpdateOperationRunning else { return false }
        let targets = hosts.filter { !$0.isLocal && !$0.routes.isEmpty }
        guard !targets.isEmpty else { return false }

        isValidatingRoutes = true
        lastFreshSSHValidationAt = Date()
        routeValidationTask = Task { [weak self] in
            let results = await Self.validateFreshSSHRoutes(hosts: targets)
            guard let self else { return }
            guard !Task.isCancelled else {
                self.isValidatingRoutes = false
                self.lastFreshSSHValidationAt = .distantPast
                self.routeValidationTask = nil
                self.scheduleQueuedRefreshIfNeeded()
                return
            }

            let entries = results.map { hostID, snapshot in
                ActivityLogEntry(
                    event: snapshot.state == .online ? "ssh-cold-validation" : "ssh-cold-validation-failed",
                    host: hostID,
                    detail: snapshot.state == .online
                        ? "Verified fresh via \(snapshot.routeName ?? "configured route") in \(snapshot.probeDurationMilliseconds ?? 0) ms"
                        : snapshot.detail
                )
            }
            await ActivityLogger.shared.append(entries)
            self.isValidatingRoutes = false
            self.routeValidationTask = nil
            self.scheduleQueuedRefreshIfNeeded()
        }
        return true
    }

    nonisolated private static func validateFreshSSHRoutes(
        hosts: [FleetHost]
    ) async -> [(String, HostSnapshot)] {
        await withTaskGroup(
            of: (String, HostSnapshot).self,
            returning: [(String, HostSnapshot)].self
        ) { group in
            for host in hosts {
                group.addTask {
                    var retiredEveryRoute = true
                    for route in host.routes {
                        guard !Task.isCancelled else { break }
                        guard let arguments = SSHMultiplexing.retireArguments(routeAlias: route.alias) else {
                            retiredEveryRoute = false
                            continue
                        }
                        let retirement = await CommandRunner.runBufferedAsync(
                            executable: "/usr/bin/ssh",
                            arguments: arguments,
                            timeout: 2
                        )
                        if !SSHMultiplexing.retirementSucceeded(retirement) {
                            retiredEveryRoute = false
                        }
                    }
                    guard !Task.isCancelled else {
                        return (host.id, HostSnapshot(state: .checking, detail: "Validation cancelled"))
                    }
                    return (
                        host.id,
                        await probeRoutes(
                            host: host,
                            includeServices: false,
                            multiplex: retiredEveryRoute
                        )
                    )
                }
            }

            var results: [(String, HostSnapshot)] = []
            results.reserveCapacity(hosts.count)
            for await result in group where result.1.state != .checking {
                results.append(result)
            }
            return results
        }
    }

    private func reconcileLinuxRestartRequirementsFromProbes() async {
        let results = linuxUpdateHosts.compactMap { host -> (String, Bool, Date)? in
            guard let snapshot = snapshots[host.id],
                  snapshot.state == .online,
                  let rebootRequired = snapshot.linuxRestartRequired else { return nil }
            return (host.id, rebootRequired, snapshot.checkedAt ?? Date())
        }
        await applyLinuxRestartRequirements(results)
    }

    private func verifyLinuxRestartRequirementsRemotely() async {
        let targets = linuxUpdateHosts.filter {
            snapshots[$0.id]?.state == .online
        }
        guard !targets.isEmpty else { return }

        let results = await withTaskGroup(
            of: (String, LinuxRestartRequirementOutcome, Date).self,
            returning: [(String, LinuxRestartRequirementOutcome, Date)].self
        ) { group in
            for host in targets {
                let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                group.addTask {
                    let result = await Self.runLinuxRestartRequirementCheck(host: host, routeAlias: routeAlias)
                    return (host.id, LinuxRestartRequirementParser.outcome(from: result), Date())
                }
            }

            var values: [(String, LinuxRestartRequirementOutcome, Date)] = []
            for await value in group {
                values.append(value)
            }
            return values
        }

        let verified = results.compactMap { hostID, outcome, checkedAt -> (String, Bool, Date)? in
            switch outcome.status {
            case .required: (hostID, true, checkedAt)
            case .notRequired: (hostID, false, checkedAt)
            case .offline, .unsupported, .failed: nil
            }
        }
        await applyLinuxRestartRequirements(verified)
    }

    private func applyLinuxRestartRequirements(_ results: [(String, Bool, Date)]) async {
        reconcileClearedRestartDetails()
        guard !results.isEmpty else { return }

        var reconciledSnapshots = linuxUpdateSnapshots
        var clearedHostIDs: Set<String> = []
        var snapshotsChanged = false
        for (hostID, rebootRequired, restartCheckedAt) in results {
            let cached = reconciledSnapshots[hostID] ?? LinuxUpdateSnapshot()
            guard restartCheckedAt >= (cached.restartCheckedAt ?? .distantPast) else { continue }
            if snapshots[hostID]?.state == .online, snapshots[hostID]?.linuxRestartRequired != rebootRequired {
                snapshots[hostID]?.linuxRestartRequired = rebootRequired
            }
            let updated = cached.replacingRebootRequired(rebootRequired, checkedAt: restartCheckedAt)
            if updated != cached {
                reconciledSnapshots[hostID] = updated
                snapshotsChanged = true
            }

            guard cached.rebootRequired != rebootRequired else { continue }
            if rebootRequired {
                await ActivityLogger.shared.append(
                    event: "linux-restart-requirement-detected",
                    host: hostID,
                    detail: "Live check confirms a restart is required"
                )
            } else {
                clearedHostIDs.insert(hostID)
                await ActivityLogger.shared.append(
                    event: "linux-restart-requirement-cleared",
                    host: hostID,
                    detail: "Live check confirms a restart is no longer required"
                )
            }
        }
        if snapshotsChanged {
            linuxUpdateSnapshots = reconciledSnapshots
            LinuxUpdateStore.saveSnapshots(reconciledSnapshots)
        }
        if !clearedHostIDs.isEmpty {
            reconcileClearedRestartDetails(for: clearedHostIDs)
        }
    }

    @discardableResult
    private func publishLocalObserverStatus(at publishedAt: Date = Date()) -> FleetHost? {
        guard let localObserver = observerHosts.first(where: \.isLocal) else { return nil }
        let verification = linuxRestartVerificationSummary(at: publishedAt)
        let localSnapshot = ObserverStatusSnapshot(
            generatedAt: publishedAt,
            appVersion: FleetlightVersion.currentDisplayLabel,
            linuxHostCount: linuxUpdateHosts.count,
            restartRequiredCount: verification.requiredCount,
            recentVerificationCount: verification.recentCount,
            staleVerificationCount: verification.staleCount,
            unverifiedCount: verification.unverifiedCount,
            maintenanceActivity: observerMaintenanceActivity
        )
        let didSave = ObserverStatusStore.save(localSnapshot)

        var outcomes = observerStatusOutcomes
        outcomes[localObserver.id] = didSave
            ? ObserverStatusFetchOutcome(
                state: .available,
                snapshot: localSnapshot,
                detail: "Local observer status published"
            )
            : ObserverStatusFetchOutcome(
                state: .invalid,
                detail: "Local observer status could not be saved"
            )
        observerStatusOutcomes = outcomes
        return localObserver
    }

    private func scheduleObserverHeartbeat() {
        guard observerHeartbeatTask == nil else { return }
        publishLocalObserverStatus()
        observerHeartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(ObserverStatusRefreshPolicy.heartbeatInterval))
                } catch {
                    return
                }
                guard let self else { return }
                self.publishLocalObserverStatus()
            }
        }
    }

    private func refreshObserverConsistency(forceRemoteFetch: Bool = false) async {
        guard publishLocalObserverStatus() != nil else { return }
        let cachedOutcomes = observerStatusOutcomes
        let remoteObservers = observerHosts.filter { !$0.isLocal }
        let observerCacheInterval = ObserverStatusRefreshPolicy.remoteCacheInterval(
            expectedCount: observerHosts.count,
            outcomes: Dictionary(uniqueKeysWithValues: observerHosts.compactMap { host in
                cachedOutcomes[host.id].map { (host.id, $0) }
            }),
            now: Date(),
            freshnessInterval: observerFreshnessInterval
        )
        let remoteStatusIsDue = forceRemoteFetch
            || observerStatusCheckedAt.map { Date().timeIntervalSince($0) >= observerCacheInterval } != false
            || remoteObservers.contains { cachedOutcomes[$0.id] == nil }
        var remoteResults: [String: ObserverStatusFetchOutcome] = [:]
        if remoteStatusIsDue {
            await withTaskGroup(of: (String, ObserverStatusFetchOutcome).self) { group in
                for host in remoteObservers {
                    let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                    group.addTask {
                        let result = await Self.runObserverStatusCheck(host: host, routeAlias: routeAlias)
                        return (host.id, ObserverStatusParser.outcome(from: result))
                    }
                }
                for await (hostID, outcome) in group {
                    remoteResults[hostID] = outcome
                }
            }
            observerStatusCheckedAt = Date()
        }
        if !remoteResults.isEmpty {
            var mergedOutcomes = observerStatusOutcomes
            for (hostID, outcome) in remoteResults {
                mergedOutcomes[hostID] = outcome
            }
            observerStatusOutcomes = mergedOutcomes
        }

        let summary = observerConsistencySummary
        if summary.detail != lastObserverConsistencyDetail {
            await ActivityLogger.shared.append(
                event: "observer-consistency",
                detail: "state=\(summary.state.rawValue); available=\(summary.availableCount)/\(summary.expectedCount); \(summary.detail)"
            )
            lastObserverConsistencyDetail = summary.detail
        }
    }

    /// The Linux Fleetlight's readings, while its feed is fresh enough to stand in for this Mac's own checks.
    private var freshCompanionLinux: CompanionLinuxStatus? {
        guard let status = AgentQuotaStore.shared.companionLinux, status.isFresh(now: Date()) else { return nil }
        return status
    }

    /// Which Linux computers the companion Fleetlight has a usable reading for right now. Those are not
    /// checked from this Mac automatically; a computer it has no fresh reading for still is.
    private func updateCompanionLinuxCoverage() {
        guard let companion = freshCompanionLinux else {
            companionLinuxCoverage = ([], [])
            return
        }
        let now = Date()
        let packages = linuxUpdateHosts.filter {
            companion.packageSnapshot(for: $0.id, previous: linuxUpdateSnapshots[$0.id], now: now) != nil
        }
        let desktop = codexDesktopAppHosts.filter {
            $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true
                && companion.desktopOutcome(for: $0.id, now: now) != nil
        }
        companionLinuxCoverage = (Set(packages.map(\.id)), Set(desktop.map(\.id)))
    }

    /// Shows the companion Fleetlight's package and ChatGPT readings where they are newer than this Mac's own,
    /// or where this Mac's own last check failed.
    private func applyCompanionLinuxStatus() async {
        updateCompanionLinuxCoverage()
        guard let companion = freshCompanionLinux else { return }
        let now = Date()
        if !isCheckingLinuxUpdates, !isUpdatingLinux, !isRestartingLinux {
            var changed = Set<String>()
            for host in linuxUpdateHosts {
                let previous = linuxUpdateSnapshots[host.id]
                guard previous?.state != .checking, previous?.state != .offline,
                      let snapshot = companion.packageSnapshot(for: host.id, previous: previous, now: now),
                      snapshot != previous else { continue }
                let newer = (snapshot.checkedAt ?? .distantPast) > (previous?.checkedAt ?? .distantPast)
                let mineFailed = previous == nil || previous?.state == .failed || previous?.state == .notChecked
                guard newer || mineFailed else { continue }
                linuxUpdateSnapshots[host.id] = snapshot
                if snapshot.rebootRequired, snapshots[host.id]?.state == .online,
                   (snapshot.restartCheckedAt ?? .distantPast) > (snapshots[host.id]?.checkedAt ?? .distantPast) {
                    snapshots[host.id]?.linuxRestartRequired = true
                }
                changed.insert(host.id)
            }
            if !changed.isEmpty {
                LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
                await reconcileLinuxUpdateFailuresVerifiedCurrent(for: changed)
                await ActivityLogger.shared.append(
                    event: "linux-update-companion",
                    detail: "\(changed.count) computer\(changed.count == 1 ? "" : "s") from \(companion.source ?? "the companion feed")"
                )
            }
        }
        guard !isAnyCodexUpdateRunning else { return }
        var outcomes: [String: CodexDesktopAppReleaseCheckOutcome] = [:]
        for host in codexDesktopAppHosts where host.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true {
            guard let outcome = companion.desktopOutcome(for: host.id, now: now),
                  outcome.checkedAt > (snapshots[host.id]?.codexDesktopAppReleaseCheckedAt ?? .distantPast) else { continue }
            outcomes[host.id] = outcome
        }
        if !outcomes.isEmpty {
            await applyLinuxCodexDesktopAppReleaseCheckOutcomes(outcomes)
        }
    }

    private func revalidateRecoveredLinuxUpdateHosts() async {
        let targets = LinuxUpdateRecoveryPlanner.hostsToRecheck(
            hosts: linuxUpdateHosts.filter { !companionLinuxCoverage.packages.contains($0.id) },
            hostSnapshots: snapshots,
            updateSnapshots: linuxUpdateSnapshots
        )
        guard !targets.isEmpty else { return }

        for host in targets {
            let previous = linuxUpdateSnapshots[host.id] ?? LinuxUpdateSnapshot()
            linuxUpdateSnapshots[host.id] = LinuxUpdateSnapshot(
                state: .checking,
                distribution: previous.distribution,
                kernelVersion: previous.kernelVersion,
                packageManager: previous.packageManager,
                packageUpdateCount: previous.packageUpdateCount,
                securityUpdateCount: previous.securityUpdateCount,
                snapUpdateCount: previous.snapUpdateCount,
                flatpakUpdateCount: previous.flatpakUpdateCount,
                availablePackages: previous.availablePackages,
                rebootRequired: previous.rebootRequired,
                restartCheckedAt: previous.restartCheckedAt,
                checkedAt: previous.checkedAt,
                detail: "Machine is online · rechecking cached package status…"
            )
        }

        await withTaskGroup(of: (String, LinuxUpdateSnapshot).self) { group in
            for host in targets {
                let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                group.addTask {
                    let result = await Self.runLinuxUpdateRecoveryCheck(host: host, routeAlias: routeAlias)
                    return (host.id, LinuxUpdateCheckParser.snapshot(from: result))
                }
            }
            for await (hostID, snapshot) in group {
                linuxUpdateSnapshots[hostID] = snapshot
                await ActivityLogger.shared.append(
                    event: "linux-update-recovery-checked",
                    host: hostID,
                    detail: snapshot.detail
                )
            }
        }

        LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
        reconcileClearedRestartDetails()
    }

    private func revalidateFailedLinuxUpdateProgress() async {
        guard !isAnyUpdateOperationRunning,
              linuxUpdateBatch?.finishedAt != nil else { return }

        let retryCutoff = Date().addingTimeInterval(-Self.failedLinuxUpdateRecheckInterval)
        let targets = linuxUpdateHosts.filter { host in
            guard snapshots[host.id]?.state == .online,
                  let progress = linuxUpdates[host.id],
                  progress.phase == .failed || progress.phase == .offline else { return false }
            guard let checkedAt = linuxUpdateSnapshots[host.id]?.checkedAt else { return true }
            return checkedAt <= retryCutoff
        }
        guard !targets.isEmpty else { return }

        await withTaskGroup(of: (String, LinuxUpdateSnapshot).self) { group in
            for host in targets {
                let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                group.addTask {
                    let result = await Self.runLinuxUpdateCheck(host: host, routeAlias: routeAlias)
                    return (host.id, LinuxUpdateCheckParser.snapshot(from: result))
                }
            }
            for await (hostID, snapshot) in group {
                linuxUpdateSnapshots[hostID] = snapshot
                await ActivityLogger.shared.append(
                    event: "linux-update-failure-rechecked",
                    host: hostID,
                    detail: snapshot.detail
                )
            }
        }

        LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
        reconcileClearedRestartDetails()
        await reconcileLinuxUpdateFailuresVerifiedCurrent(for: Set(targets.map(\.id)))
    }

    private func reconcileLinuxUpdateFailuresVerifiedCurrent(for checkedHostIDs: Set<String>) async {
        guard !checkedHostIDs.isEmpty, !linuxUpdates.isEmpty else { return }

        var reconciledUpdates = linuxUpdates
        var reconciled: [(hostID: String, detail: String)] = []
        for hostID in checkedHostIDs {
            guard let progress = linuxUpdates[hostID],
                  progress.phase == .failed || progress.phase == .offline,
                  let snapshot = linuxUpdateSnapshots[hostID],
                  snapshot.state == .current,
                  snapshot.packageManager == "apt",
                  let checkedAt = snapshot.checkedAt else { continue }
            if let batch = linuxUpdateBatch,
               batch.targetHostIDs.contains(hostID),
               checkedAt < batch.startedAt {
                continue
            }

            let detail = linuxUpdateReconciliationDetail(for: snapshot)
            reconciledUpdates[hostID] = HostLinuxUpdateProgress(phase: .succeeded, detail: detail)
            reconciled.append((hostID, detail))
        }

        guard !reconciled.isEmpty else { return }
        linuxUpdates = reconciledUpdates
        linuxUpdateCompletedCount = reconciledUpdates.values.filter { $0.phase.isTerminal }.count
        persistLinuxUpdateBatch()
        for result in reconciled {
            await ActivityLogger.shared.append(
                event: "linux-update-failure-reconciled",
                host: result.hostID,
                detail: result.detail
            )
        }
    }

    private func linuxUpdateReconciliationDetail(for snapshot: LinuxUpdateSnapshot) -> String {
        snapshot.rebootRequired
            ? "Verified current after prior update failure · restart required"
            : "Verified current after prior update failure"
    }

    @discardableResult
    private func publishMobileFeed() -> Bool {
        let feedHosts = visibleHosts
        let hostsByID = Dictionary(uniqueKeysWithValues: feedHosts.map { ($0.id, $0) })
        let linuxPresentationsByID = Dictionary(uniqueKeysWithValues: feedHosts.compactMap { host in
            host.supportsLinuxUpdates ? (host.id, linuxUpdatePresentation(for: host)) : nil
        })

        let watch = FleetWatchStore.shared
        let feedTime = Date()
        let mobileHosts = feedHosts.map { host -> MobileFeedHost in
            let held = settlingProblems[host.id] ?? []
            let away = held.first { $0.key == AlertProblem.unreachableKey }
            // Being retried: the phone sees the last check that reached the machine, marked as retried.
            let snapshot = (away != nil ? lastOnlineSnapshots[host.id] : nil) ?? snapshots[host.id] ?? HostSnapshot()
            let heldKeys = Set(held.map(\.key))
            let connection = FleetConnectionClassifier.status(for: snapshot)
            let linuxPresentation = linuxPresentationsByID[host.id]
            let warnings = PerformanceEvaluator.warnings(
                snapshot: snapshot,
                thresholds: performanceThresholds
            )
            let jobs = watch.isStale(host.id, now: feedTime) ? [] : MobileFeedScheduledJob.rows(
                watch.readings[host.id]?.jobs ?? [], quiet: watch.quiet(host.id), now: feedTime.timeIntervalSince1970
            )
            let jobWarnings = jobs.filter(\.alerting).map {
                MobileFeedWarning(kind: "alert", title: "Scheduled job failed: " + $0.name, detail: "")
            }
            let hasAlerts = !jobWarnings.isEmpty
                || AlertProblem.problems(for: snapshot).contains { !heldKeys.contains($0.key) }
            var issueTypes: [String] = []
            switch connection {
            case .offline: issueTypes.append("offline")
            case .accessIssue: issueTypes.append("access")
            case .pending, .online: break
            }
            if !warnings.isEmpty { issueTypes.append("slow") }
            if hasAlerts { issueTypes.append("alerts") }
            if linuxPresentation?.canRestart == true { issueTypes.append("restart") }
            if linuxPresentation?.canUpdate == true { issueTypes.append("updates") }

            let state: String
            switch connection {
            case .offline: state = "offline"
            case .accessIssue: state = "access"
            case .pending: state = "unknown"
            case .online where hasAlerts: state = "attention"
            case .online where !warnings.isEmpty: state = "slow"
            case .online: state = "online"
            }

            let availability = historySummary(for: host.id).availabilityPercent
            let fleetlightVersion = host.isLocal && host.supportsCodexDesktopApp
                ? FleetlightVersion.currentDisplayLabel
                : observerStatusOutcomes[host.id]?.snapshot?.appVersion
            let desktopAppPlatform = snapshot.codexDesktopAppPlatform ?? host.codexDesktopAppPlatform
            let desktopAppProvider = snapshot.codexDesktopAppUpdateProvider
            let desktopAppAvailableVersion = CodexDesktopAppReleaseChecker.availableVersion(
                for: host,
                snapshot: snapshot,
                latestRelease: codexDesktopAppReleaseCheckFailed ? nil : latestCodexDesktopAppRelease
            )
            let desktopAppUpdateAvailable = codexDesktopAppUpdateAvailability(for: host)
            let isMacDesktopApp = desktopAppPlatform == .macOS
            return MobileFeedHost(
                id: host.id,
                name: feedDisplayName(for: host),
                platform: snapshot.operatingSystem ?? desktopAppPlatform?.displayName ?? "Unknown",
                state: state,
                status: state,
                detail: MobileFeedSanitizer.redact(snapshot.detail),
                checkedAt: snapshot.checkedAt,
                issueTypes: issueTypes,
                health: HealthScorer.score(
                    snapshot: snapshot,
                    availability: availability,
                    thresholds: performanceThresholds
                ),
                pingMs: snapshot.pingMilliseconds,
                jitterMs: snapshot.pingJitterMilliseconds,
                packetLossPercent: snapshot.packetLossPercent,
                sshReadyMs: snapshot.connectionReadyMilliseconds,
                fullProbeMs: snapshot.probeDurationMilliseconds,
                operatingSystem: snapshot.operatingSystemRelease ?? snapshot.operatingSystem,
                bootDescription: snapshot.bootDescription,
                diskPercent: snapshot.diskPercent,
                memoryPercent: snapshot.memoryPercent,
                loadAverage: snapshot.loadAverage,
                codexCliVersion: snapshot.codexVersion,
                claudeCliVersion: snapshot.claudeVersion,
                cpuCount: snapshot.cpuCount,
                swapPercent: snapshot.swapPercent,
                cpuTemperatureCelsius: snapshot.cpuTemperatureCelsius,
                batteryPercent: snapshot.batteryPercent,
                batteryState: snapshot.batteryState,
                failedUnitCount: snapshot.failedUnitCount,
                topProcess: MobileFeedSanitizer.redact(snapshot.topProcess ?? "").isEmpty ? nil : snapshot.topProcess,
                codexDesktopAppPlatform: desktopAppPlatform?.rawValue,
                codexDesktopAppProvider: desktopAppProvider?.rawValue,
                codexDesktopAppVersion: snapshot.codexDesktopAppVersion,
                codexDesktopAppBuild: snapshot.codexDesktopAppBuild,
                codexDesktopAppAvailableVersion: desktopAppAvailableVersion,
                codexDesktopAppUpdateAvailable: desktopAppUpdateAvailable,
                codexDesktopAppState: codexDesktopAppStateWireValue(for: host),
                codexDesktopAppCheckedAt: snapshot.codexDesktopAppReleaseCheckedAt,
                codexMacAppVersion: isMacDesktopApp ? snapshot.codexDesktopAppVersion : nil,
                codexMacAppBuild: isMacDesktopApp ? snapshot.codexDesktopAppBuild : nil,
                fleetlightVersion: fleetlightVersion,
                isPinned: pinnedHostIDs.contains(host.id),
                restartRequired: linuxPresentation?.canRestart ?? snapshot.linuxRestartRequired,
                services: snapshot.services.map {
                    MobileFeedService(
                        kind: $0.kind.rawValue,
                        name: $0.kind.displayName,
                        state: $0.state.rawValue,
                        detail: MobileFeedSanitizer.redact($0.detail)
                    )
                },
                warnings: warnings.map {
                    MobileFeedWarning(
                        kind: $0.kind.rawValue,
                        title: $0.kind.displayName,
                        detail: MobileFeedSanitizer.redact($0.detail)
                    )
                } + jobWarnings,
                scheduledJobs: jobs.isEmpty ? nil : jobs,
                systemUpdate: systemUpdate(for: host),
                settling: {
                    let items = held.filter { $0.key != AlertProblem.unreachableKey }
                        .map { MobileFeedSettling(title: MobileFeedSanitizer.redact($0.line), since: $0.since) }
                    return items.isEmpty ? nil : items
                }(),
                reachability: away.flatMap { item in
                    lastOnlineSnapshots[host.id] == nil ? nil
                        : MobileFeedReachability(since: item.since, detail: MobileFeedSanitizer.redact(item.line))
                }
            )
        }

        let linuxUpdates = feedHosts.compactMap { host -> MobileFeedLinuxUpdate? in
            guard host.supportsLinuxUpdates else { return nil }
            let presentation = linuxPresentationsByID[host.id]
                ?? linuxUpdatePresentation(for: host)
            let snapshot = presentation.packageSnapshot
            return MobileFeedLinuxUpdate(
                hostId: host.id,
                hostName: feedDisplayName(for: host),
                state: presentation.wireState,
                detail: MobileFeedSanitizer.redact(presentation.displayDetail),
                packageManager: snapshot.packageManager,
                availableCount: presentation.activeUpdateCount,
                securityCount: snapshot.securityUpdateCount,
                snapCount: snapshot.snapUpdateCount,
                flatpakCount: snapshot.flatpakUpdateCount,
                restartRequired: presentation.canRestart,
                checkedAt: snapshot.checkedAt
            )
        }

        let feedHostIDs = Set(feedHosts.map(\.id))
        let recentIncidents = Array(incidents.lazy
            .filter { feedHostIDs.contains($0.hostID) }
            .prefix(30)
            .map { incident in
                let severity: String
                switch incident.kind {
                case .hostDown, .serviceAttention, .diskWarning, .wakeUnverified, .performanceAttention:
                    severity = "warning"
                case .hostRecovered, .serviceRecovered, .routeChanged, .wakeVerified, .performanceRecovered, .brief:
                    severity = "info"
                }
                return MobileFeedIncident(
                    id: incident.id.uuidString,
                    hostId: incident.hostID,
                    hostName: hostsByID[incident.hostID].map { self.feedDisplayName(for: $0) } ?? incident.hostID,
                    kind: incident.kind.rawValue,
                    severity: severity,
                    title: incident.title,
                    detail: MobileFeedSanitizer.redact(incident.detail),
                    startedAt: incident.timestamp
                )
            })

        let metrics = feedHosts.flatMap { host in
            chartSamples(for: host.id, hours: 24, maxPoints: 48).map { sample in
                MobileFeedMetric(
                    hostId: host.id,
                    capturedAt: sample.timestamp,
                    state: sample.state.rawValue,
                    pingMs: sample.pingMilliseconds,
                    jitterMs: sample.pingJitterMilliseconds,
                    packetLossPercent: sample.packetLossPercent,
                    sshReadyMs: sample.connectionReadyMilliseconds,
                    fullProbeMs: sample.effectiveProbeDurationMilliseconds,
                    diskPercent: sample.diskPercent,
                    memoryPercent: sample.memoryPercent,
                    loadAverage: sample.loadAverage
                )
            }
        }

        let comparisonEndAt = historyReferenceTime
        let comparisonWindows = [1, 6, 24]
        let mobileMetricName: (FleetTimingMetric) -> String = { metric in
            switch metric {
            case .ping: "ping"
            case .connectionReady: "sshReady"
            case .checks: "checks"
            case .fullProbe: "fullProbe"
            }
        }
        let timingComparisons = feedHosts.filter { !$0.isLocal }.flatMap { host in
            comparisonWindows.flatMap { hours in
                FleetTimingMetric.allCases.map { metric in
                    let comparison = timingPeriodComparison(
                        for: host.id,
                        hours: Double(hours),
                        metric: metric,
                        endAt: comparisonEndAt
                    )
                    return MobileFeedTimingComparison(
                        hostId: host.id,
                        metric: mobileMetricName(metric),
                        windowHours: hours,
                        currentAverageMs: comparison.current.averageMilliseconds,
                        currentSampleCount: comparison.current.sampleCount,
                        previousAverageMs: comparison.previous.averageMilliseconds,
                        previousSampleCount: comparison.previous.sampleCount,
                        currentCoverageSeconds: comparison.current.coverageDurationSeconds,
                        previousCoverageSeconds: comparison.previous.coverageDurationSeconds
                    )
                }
            }
        }

        let document = MobileFeedDocument(
            generatedAt: Date(),
            metricsWindowHours: 24,
            metricsSampleIntervalSeconds: max(Int(refreshInterval.rounded()), 30 * 60),
            observer: MobileFeedObserver(
                id: FleetObserver.currentDisplayName.lowercased(),
                name: FleetObserver.currentDisplayName,
                appVersion: FleetlightVersion.currentDisplayLabel,
                lastRefreshDurationMilliseconds: lastRefreshDurationMilliseconds
            ),
            summary: MobileFeedSummary(
                total: feedHosts.count,
                online: onlineCount,
                offline: unreachableCount,
                accessIssues: accessIssueCount,
                slowConnections: slowConnectionCount,
                alerts: mobileHosts.filter { $0.issueTypes.contains("alerts") }.count,
                updatesAvailable: linuxUpdates.filter { $0.availableCount > 0 }.count,
                restartRequired: linuxUpdates.filter(\.restartRequired).count
            ),
            hosts: mobileHosts,
            linuxUpdates: linuxUpdates,
            incidents: recentIncidents,
            metrics: metrics,
            timingComparisons: timingComparisons,
            agentQuotas: AgentQuotaStore.shared.quotas,
            alertHoldSeconds: alertHoldSeconds
        )
        return MobileFeedStore.save(document)
    }


    func checkObserverConsistencyNow() async {
        guard !isAnyUpdateOperationRunning, !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current operation to finish"
            return
        }
        guard !observerHosts.isEmpty else {
            notice = "No Mac observers are configured"
            return
        }

        pollTask?.cancel()
        isCheckingObserverConsistency = true
        await ActivityLogger.shared.append(
            event: "observer-consistency-check-started",
            detail: "expected=\(observerHosts.count)"
        )
        await refreshObserverConsistency(forceRemoteFetch: true)
        let summary = observerConsistencySummary
        await ActivityLogger.shared.append(
            event: "observer-consistency-check-finished",
            detail: "state=\(summary.state.rawValue); available=\(summary.availableCount)/\(summary.expectedCount)"
        )
        isCheckingObserverConsistency = false
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
        notice = summary.detail
    }

    func verifyLinuxRestartRequirementsNow() async {
        guard !isAnyUpdateOperationRunning else {
            notice = "Wait for the current update operation to finish"
            return
        }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }
        guard !linuxUpdateHosts.isEmpty else {
            notice = "No Linux machines are configured"
            return
        }

        pollTask?.cancel()
        beginLinuxRefreshDeferral()
        isCheckingLinuxRestartRequirements = true
        publishLocalObserverStatus()
        defer {
            isCheckingLinuxRestartRequirements = false
            publishLocalObserverStatus()
            endLinuxRefreshDeferral()
        }
        notice = "Verifying Linux restart status…"
        await ActivityLogger.shared.append(
            event: "linux-restart-requirement-check-started",
            detail: "targets=\(linuxUpdateHosts.count)"
        )
        await verifyLinuxRestartRequirementsRemotely()
        await refreshObserverConsistency(forceRemoteFetch: true)
        let summary = linuxRestartVerificationSummary
        await ActivityLogger.shared.append(
            event: "linux-restart-requirement-check-finished",
            detail: "required=\(summary.requiredCount); recent=\(summary.recentCount); stale=\(summary.staleCount); unverified=\(summary.unverifiedCount)"
        )
        notice = linuxRestartVerificationStatusText
    }

    private func reconcileClearedRestartDetails(for scopedHostIDs: Set<String>? = nil) {
        var clearedHostIDs = Set(linuxUpdateSnapshots.compactMap { hostID, snapshot in
            snapshot.rebootRequired ? nil : hostID
        })
        if let scopedHostIDs {
            clearedHostIDs.formIntersection(scopedHostIDs)
        }
        guard !clearedHostIDs.isEmpty else { return }

        var reconciledUpdates = linuxUpdates
        var updatesChanged = false
        for hostID in clearedHostIDs {
            guard let progress = reconciledUpdates[hostID], progress.phase == .succeeded else { continue }
            let detail = LinuxRestartDetailReconciler.clearingRestartRequirement(from: progress.detail)
            guard detail != progress.detail else { continue }
            reconciledUpdates[hostID] = HostLinuxUpdateProgress(phase: progress.phase, detail: detail)
            updatesChanged = true
        }
        if updatesChanged {
            linuxUpdates = reconciledUpdates
            if var batch = linuxUpdateBatch {
                batch.progress = reconciledUpdates
                linuxUpdateBatch = batch
                LinuxUpdateStore.saveBatch(batch)
            }
        }

        var reconciledRestarts = linuxRestarts
        var restartsChanged = false
        for hostID in clearedHostIDs {
            guard let progress = reconciledRestarts[hostID], progress.phase == .succeeded else { continue }
            let detail = LinuxRestartDetailReconciler.clearingRestartRequirement(from: progress.detail)
            guard detail != progress.detail else { continue }
            reconciledRestarts[hostID] = HostLinuxRestartProgress(phase: progress.phase, detail: detail)
            restartsChanged = true
        }
        if restartsChanged {
            linuxRestarts = reconciledRestarts
        }
    }

    private func applyCodexReleaseResult(_ registryJSON: String?) {
        let checkedAt = Date()
        codexReleaseCheckedAt = checkedAt
        UserDefaults.standard.set(checkedAt, forKey: "codexReleaseCheckedAt")
        isCheckingCodexRelease = false

        guard let registryJSON,
              let version = CodexReleaseChecker.latestVersion(fromRegistryJSON: registryJSON) else {
            codexReleaseCheckFailed = true
            UserDefaults.standard.set(true, forKey: "codexReleaseCheckFailed")
            return
        }
        latestCodexVersion = version
        codexReleaseCheckFailed = false
        UserDefaults.standard.set(version, forKey: "latestCodexVersion")
        UserDefaults.standard.set(false, forKey: "codexReleaseCheckFailed")
    }

    func checkCodexReleaseNow() async {
        guard !isCheckingCodexRelease else { return }
        guard !isAnyUpdateOperationRunning, !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet operation to finish"
            return
        }
        pollTask?.cancel()
        pollTask = nil
        defer {
            scheduleQueuedRefreshIfNeeded()
            if started { schedulePolling() }
        }
        isCheckingCodexRelease = true
        notice = nil
        applyCodexReleaseResult(await Self.fetchLatestCodexRelease())
        await reconcileCodexUpdateFailuresVerifiedCurrent()
        await reconcileCodexUpdateResultSuperseded()
        await postCodexUpdateAlertsIfNeeded()
        _ = publishMobileFeed()
        if codexReleaseCheckFailed {
            notice = "Couldn’t check the latest Codex version"
        } else if let latestCodexVersion {
            notice = "Latest stable Codex is \(latestCodexVersion)"
        }
    }

    private func applyCodexDesktopAppReleaseResult(_ appcastXML: String?) {
        let checkedAt = Date()
        codexDesktopAppReleaseCheckedAt = checkedAt
        UserDefaults.standard.set(checkedAt, forKey: "codexDesktopAppReleaseCheckedAt")
        isCheckingCodexDesktopAppRelease = false
        for host in macOSCodexDesktopAppHosts {
            snapshots[host.id]?.codexDesktopAppReleaseCheckedAt = checkedAt
        }

        guard let appcastXML,
              let release = CodexDesktopAppReleaseChecker.latestRelease(fromAppcastXML: appcastXML) else {
            codexDesktopAppReleaseCheckFailed = true
            UserDefaults.standard.set(true, forKey: "codexDesktopAppReleaseCheckFailed")
            return
        }
        latestCodexDesktopAppRelease = release
        codexDesktopAppReleaseCheckFailed = false
        UserDefaults.standard.set(release.version, forKey: "latestCodexDesktopAppVersion")
        UserDefaults.standard.set(release.build, forKey: "latestCodexDesktopAppBuild")
        UserDefaults.standard.set(false, forKey: "codexDesktopAppReleaseCheckFailed")
    }

    private func applyLinuxCodexDesktopAppReleaseCheckOutcomes(
        _ outcomes: [String: CodexDesktopAppReleaseCheckOutcome]
    ) async {
        for (hostID, outcome) in outcomes {
            guard let host = hosts.first(where: { $0.id == hostID }) else { continue }
            var snapshot = snapshots[hostID] ?? HostSnapshot()
            snapshot.codexDesktopAppPlatform = outcome.platform ?? host.codexDesktopAppPlatform
            snapshot.codexDesktopAppReleaseCheckedAt = outcome.checkedAt
            if outcome.status != .offline {
                snapshot.codexDesktopAppUpdateProvider = outcome.provider
            }

            let event: String
            switch outcome.status {
            case .current:
                if let installedVersion = outcome.installedVersion {
                    snapshot.codexDesktopAppVersion = installedVersion
                }
                if let installedBuild = outcome.installedBuild {
                    snapshot.codexDesktopAppBuild = installedBuild
                }
                snapshot.codexDesktopAppAvailableVersion = outcome.availableVersion
                snapshot.codexDesktopAppUpdateAvailable = false
                event = "codex-app-release-current"
            case .updateAvailable:
                if let installedVersion = outcome.installedVersion {
                    snapshot.codexDesktopAppVersion = installedVersion
                }
                if let installedBuild = outcome.installedBuild {
                    snapshot.codexDesktopAppBuild = installedBuild
                }
                snapshot.codexDesktopAppAvailableVersion = outcome.availableVersion
                snapshot.codexDesktopAppUpdateAvailable = true
                event = "codex-app-release-available"
            case .missing:
                snapshot.codexDesktopAppVersion = nil
                snapshot.codexDesktopAppBuild = nil
                snapshot.codexDesktopAppAvailableVersion = nil
                snapshot.codexDesktopAppUpdateAvailable = false
                event = "codex-app-release-missing"
            case .offline:
                snapshot.codexDesktopAppAvailableVersion = nil
                snapshot.codexDesktopAppUpdateAvailable = nil
                event = "codex-app-release-offline"
            case .unsupported, .failed:
                if let installedVersion = outcome.installedVersion {
                    snapshot.codexDesktopAppVersion = installedVersion
                }
                if let installedBuild = outcome.installedBuild {
                    snapshot.codexDesktopAppBuild = installedBuild
                }
                snapshot.codexDesktopAppAvailableVersion = nil
                snapshot.codexDesktopAppUpdateAvailable = nil
                event = "codex-app-release-failed"
            }
            snapshots[hostID] = snapshot
            await ActivityLogger.shared.append(event: event, host: hostID, detail: outcome.detail)
        }
    }

    private func refreshLinuxCodexDesktopAppReleaseChecksAfterLinuxMetadata(
        startedAt: Date,
        excluding excludedHostIDs: Set<String> = []
    ) async -> [String: CodexDesktopAppReleaseCheckOutcome] {
        let targets = codexDesktopAppHosts
            .filter { $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true && !excludedHostIDs.contains($0.id) }
            .map { host in
                DesktopAppReleaseCheckTarget(
                    host: host,
                    routeAlias: snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                )
            }
        var cachedTargets: [DesktopAppReleaseCheckTarget] = []
        var refreshTargets: [DesktopAppReleaseCheckTarget] = []
        var outcomes: [String: CodexDesktopAppReleaseCheckOutcome] = [:]

        for target in targets {
            let linuxSnapshot = linuxUpdateSnapshots[target.host.id]
            let checkedFreshly = linuxSnapshot?.checkedAt.map { $0 >= startedAt } == true
            switch (checkedFreshly, linuxSnapshot?.state) {
            case (true, .current), (true, .updateAvailable):
                cachedTargets.append(target)
            case (true, .offline):
                outcomes[target.host.id] = CodexDesktopAppReleaseCheckOutcome(
                    status: .offline,
                    platform: .linux,
                    checkedAt: Date(),
                    detail: "Offline — Linux package metadata could not be refreshed"
                )
            default:
                refreshTargets.append(target)
            }
        }

        async let cachedOutcomes = Self.runLinuxCodexDesktopAppReleaseChecks(
            targets: cachedTargets,
            refreshMetadata: false
        )
        async let refreshedOutcomes = Self.runLinuxCodexDesktopAppReleaseChecks(
            targets: refreshTargets,
            refreshMetadata: true
        )
        outcomes.merge(await cachedOutcomes) { _, latest in latest }
        outcomes.merge(await refreshedOutcomes) { _, latest in latest }
        await applyLinuxCodexDesktopAppReleaseCheckOutcomes(outcomes)
        return outcomes
    }

    func checkCodexDesktopAppReleaseNow() async {
        guard !isCheckingCodexDesktopAppRelease else { return }
        guard !isAnyUpdateOperationRunning, !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet operation to finish"
            return
        }
        guard !codexDesktopAppHosts.isEmpty else {
            notice = "No ChatGPT desktop app machines are configured"
            return
        }
        pollTask?.cancel()
        pollTask = nil
        defer {
            scheduleQueuedRefreshIfNeeded()
            if started { schedulePolling() }
        }
        isCheckingCodexDesktopAppRelease = true
        notice = nil
        let targets = codexDesktopAppHosts
            .filter { $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true }
            .map { host in
                DesktopAppReleaseCheckTarget(
                    host: host,
                    routeAlias: snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                )
            }
        let hasMacApps = !macOSCodexDesktopAppHosts.isEmpty
        let appReleaseTask: Task<String?, Never>? = hasMacApps
            ? Task { await Self.fetchLatestCodexDesktopAppRelease() }
            : nil
        let linuxReleaseTask = Task {
            await Self.runLinuxCodexDesktopAppReleaseChecks(targets: targets)
        }
        let linuxOutcomes = await linuxReleaseTask.value
        await applyLinuxCodexDesktopAppReleaseCheckOutcomes(linuxOutcomes)
        if let appReleaseTask {
            applyCodexDesktopAppReleaseResult(await appReleaseTask.value)
        } else {
            isCheckingCodexDesktopAppRelease = false
            codexDesktopAppReleaseCheckFailed = false
            UserDefaults.standard.set(false, forKey: "codexDesktopAppReleaseCheckFailed")
        }
        await postCodexUpdateAlertsIfNeeded()
        _ = publishMobileFeed()
        let linuxFailureCount = linuxOutcomes.values.filter { !$0.succeeded }.count
        if hasMacApps, codexDesktopAppReleaseCheckFailed, linuxFailureCount > 0 {
            notice = "macOS feed failed · \(linuxFailureCount) Linux machine\(linuxFailureCount == 1 ? "" : "s") couldn’t be checked"
        } else if hasMacApps, codexDesktopAppReleaseCheckFailed {
            notice = "Couldn’t check the macOS desktop app feed"
        } else if linuxFailureCount > 0 {
            let prefix = hasMacApps ? "macOS feed checked · " : ""
            notice = "\(prefix)\(linuxFailureCount) Linux machine\(linuxFailureCount == 1 ? "" : "s") couldn’t be checked"
        } else if !linuxOutcomes.isEmpty || latestCodexDesktopAppRelease != nil {
            if codexDesktopAppReleaseSummary.updateAvailableCount > 0 {
                notice = "ChatGPT desktop app updates are available"
            } else if codexDesktopAppReleaseSummary.missingCount > 0 {
                let count = codexDesktopAppReleaseSummary.missingCount
                notice = "ChatGPT is not installed on \(count) configured machine\(count == 1 ? "" : "s")"
            } else {
                notice = "Configured ChatGPT desktop apps are current"
            }
        }
    }

    func checkAllUpdatesNow() async {
        guard !isCheckingCodexRelease, !isCheckingCodexDesktopAppRelease else { return }
        guard !isRefreshing, refreshingHostIDs.isEmpty, !isAnyUpdateOperationRunning else {
            notice = "Wait for the current fleet operation to finish"
            return
        }

        pollTask?.cancel()
        pollTask = nil
        let startedAt = Date()
        var audit = MobileControlCheck(
            requestId: UUID(),
            state: .running,
            phase: "fleet",
            detail: "Refreshing installed versions and release feeds",
            startedAt: startedAt,
            completed: 0,
            total: MobileControlCheckProgressPlan.total,
            progress: MobileControlCheckProgressPlan.initialItems()
        )
        applyReadOnlyUpdateAuditProgress(
            to: &audit,
            stepID: "fleet",
            state: "running",
            detail: "Refreshing installed versions and release feeds"
        )
        localUpdateAudit = audit
        notice = "Running a fresh read-only update check…"
        await ActivityLogger.shared.append(event: "local-update-check-started")

        let completion = await runReadOnlyUpdateAudit(
            startedAt: startedAt,
            mobileControlCheckID: nil
        ) { [weak self] stepID, state, detail in
            guard let self, var current = self.localUpdateAudit else { return false }
            self.applyReadOnlyUpdateAuditProgress(
                to: &current,
                stepID: stepID,
                state: state,
                detail: detail
            )
            self.localUpdateAudit = current
            return true
        } ?? MobileControlCheckCompletion(
            successfulSources: 0,
            failedSources: 1,
            feedPublished: false
        )

        if var finished = localUpdateAudit {
            finished.state = completion.state
            finished.phase = "complete"
            finished.detail = MobileFeedSanitizer.redact(completion.detail)
            finished.finishedAt = Date()
            finished.completed = MobileControlCheckProgressPlan.completedCount(finished.progress)
            localUpdateAudit = finished
        }
        notice = completion.detail
        await ActivityLogger.shared.append(
            event: "local-update-check-finished",
            detail: "state=\(completion.state.rawValue)"
        )
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
    }

    func updateAllAvailableCodex() async {
        guard !isAnyUpdateOperationRunning else { return }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }

        let cliTargets = codexUpdateAvailableHosts
        let desktopTargets = codexDesktopAppUpdateAvailableHosts
        let total = cliTargets.count + desktopTargets.count
        guard total > 0 else {
            notice = "No Codex updates are available"
            return
        }

        isUpdatingAllCodex = true
        defer {
            isUpdatingAllCodex = false
            scheduleQueuedRefreshIfNeeded()
        }
        await ActivityLogger.shared.append(
            event: "codex-update-center-started",
            detail: "cli=\(cliTargets.count); desktop-app=\(desktopTargets.count)"
        )

        if !cliTargets.isEmpty {
            await performCodexUpdates(on: cliTargets)
        }
        guard !Task.isCancelled else { return }
        if !desktopTargets.isEmpty {
            await performCodexDesktopAppUpdates(on: desktopTargets)
        }

        let cliVerified = cliTargets.filter { codexUpdates[$0.id]?.phase == .succeeded }.count
        let desktopVerified = desktopTargets.filter { codexDesktopAppUpdates[$0.id]?.phase == .succeeded }.count
        let verified = cliVerified + desktopVerified
        let problems = total - verified
        await ActivityLogger.shared.append(
            event: "codex-update-center-finished",
            detail: "verified=\(verified); attention=\(problems)"
        )
        notice = problems == 0
            ? "All \(verified) available Codex update\(verified == 1 ? "" : "s") verified"
            : "Codex Update Center: \(verified) verified · \(problems) need attention"
    }

    // Each enrolled Mac owns its download. Observers can read the receipt but
    // cannot start a background install or supply a command through that file.
    private static let stageFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Fleetlight/mac-update-stage.json")

    private struct MacUpdateContext {
        let boot: UUID
        let source: String
        let manualRestart: Bool
        let busy: Bool
        let stage: MacUpdateStage?
    }

    private func macUpdateContext(_ host: FleetHost) async -> MacUpdateContext? {
        guard let snapshot = snapshots[host.id], snapshot.state == .online,
              snapshot.operatingSystem == "Darwin" else { return nil }
        let result = await Self.runHostCommand(#"""
            /usr/sbin/sysctl -n kern.bootsessionuuid
            /usr/bin/sw_vers -productVersion
            /usr/bin/defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null || echo unknown
            if /usr/bin/pgrep -x softwareupdate >/dev/null; then echo busy; else echo idle; fi
            file="$HOME/Library/Application Support/Fleetlight/mac-update-stage.json"
            if [ -f "$file" ]; then /usr/bin/head -c 1024 "$file"; fi
            """#, host: host, routeAlias: snapshot.routeAlias, timeout: 15)
        guard self.host(id: host.id) == host, result.exitCode == 0, !result.timedOut, !result.outputTruncated else { return nil }
        let lines = result.stdout.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count >= 4, let boot = UUID(uuidString: lines[0]) else { return nil }
        let file = lines.count == 5 ? try? JSONDecoder().decode(MacUpdateStage.self, from: Data(lines[4].utf8)) : nil
        let busy = lines[3] == "busy"
        let stage = file.flatMap { receipt -> MacUpdateStage? in
            guard receipt.matches(boot: boot, source: lines[1]),
                  !receipt.working || busy || Date().timeIntervalSince1970 - receipt.timestamp < 90 else { return nil }
            return receipt
        }
        return MacUpdateContext(boot: boot, source: lines[1], manualRestart: lines[2] == "0", busy: busy, stage: stage)
    }

    private func scheduleMacSoftwareUpdateCheck(for host: FleetHost) {
        guard snapshots[host.id]?.operatingSystem == "Darwin",
              snapshots[host.id]?.state == .online else { return }
        Task { await checkMacSoftwareUpdates(on: host, automatic: true) }
    }

    func checkMacSoftwareUpdates(on host: FleetHost, automatic: Bool = false) async {
        guard self.host(id: host.id) == host, macUpdateChecks.insert(host.id).inserted else { return }
        defer { macUpdateChecks.remove(host.id) }
        guard let context = await macUpdateContext(host),
              let snapshot = snapshots[host.id], snapshot.state == .online else {
            macUpdateStages[host.id] = nil
            return
        }
        macUpdateStages[host.id] = context.stage
        guard !context.busy, context.stage?.working != true else { return }
        if context.stage?.phase == .restart { return }
        // Only the preparing Mac retries a failed download. A remote observer
        // leaves the original failure and its manual recovery action visible.
        if !host.isLocal, context.stage != nil { return }
        if automatic, let last = macSoftwareUpdates[host.id],
           Date().timeIntervalSince(last.checkedAt) < last.status.recheckInterval { return }
        macSoftwareUpdates[host.id] = (.checking, Date())
        let result = await Self.runHostCommand(
            "LC_ALL=C LANG=C /usr/sbin/softwareupdate --list",
            host: host, routeAlias: snapshot.routeAlias, timeout: 180
        )
        guard self.host(id: host.id) == host else { return }
        let status = MacSoftwareUpdateStatus(result: result)
        macSoftwareUpdates[host.id] = (status, Date())
        guard case let .available(labels) = status else {
            if status == .current { clearMacStage(host) }
            return
        }
        if let previous = context.stage {
            if labels.contains(previous.label) && (previous.phase == .prepared ||
                (automatic && Date().timeIntervalSince1970 - previous.timestamp < 3600)) { return }
            clearMacStage(host)
        }
        guard host.isLocal, UserDefaults.standard.bool(forKey: "prepareMacUpdates"),
              context.manualRestart,
              let label = MacUpdateStage.candidate(in: result.stdout, from: context.source) else { return }
        await prepareMacUpdate(host, context: context, label: label)
    }

    private func clearMacStage(_ host: FleetHost) {
        macUpdateStages[host.id] = nil
        if host.isLocal { try? FileManager.default.removeItem(at: Self.stageFile) }
    }

    private func prepareMacUpdate(_ host: FleetHost, context: MacUpdateContext, label: String) async {
        guard host.isLocal, MacUpdateStage.eligible(label, from: context.source) else { return }
        func publish(_ phase: MacUpdateStage.Phase) {
            let stage = MacUpdateStage(boot: context.boot, source: context.source, label: label, phase: phase)
            macUpdateStages[host.id] = stage
            do {
                try JSONEncoder().encode(stage).write(to: Self.stageFile, options: .atomic)
            } catch {
                notice = "Couldn’t save this Mac’s update status for other observers."
            }
        }
        publish(.downloading)
        let download = await CommandRunner.runAsync(
            executable: "/usr/bin/sudo", arguments: ["-n", "/usr/sbin/softwareupdate", "--download", label],
            timeout: 10_800, outputLimitBytes: 1_048_576
        )
        guard MacUpdateStage.downloaded(download, label: label, prepared: .local()) else {
            publish(.failed)
            return
        }
        guard let latest = await macUpdateContext(host), latest.boot == context.boot,
              latest.source == context.source, latest.manualRestart, !latest.busy,
              !Task.isCancelled, self.host(id: host.id) == host,
              UserDefaults.standard.bool(forKey: "prepareMacUpdates") else {
            publish(.prepared)
            return
        }
        publish(.installing)
        let install = await CommandRunner.runAsync(
            executable: "/usr/bin/sudo", arguments: ["-n", "/usr/sbin/softwareupdate", "--install", label],
            timeout: 10_800, outputLimitBytes: 1_048_576
        )
        publish(MacUpdateStage.afterInstall(install))
    }

    /// Only an explicit confirmation can reach this path. Pin it to the host,
    /// boot and receipt the user saw, and check again on the target.
    func finishMacUpdate(on host: FleetHost, confirmed: MacUpdateStage) async -> String {
        guard self.host(id: host.id) == host, macUpdateStages[host.id] == confirmed,
              confirmed.phase == .restart || confirmed.phase == .prepared,
              finishingMacUpdates.insert(host.id).inserted else { return "Check this Mac’s update status again." }
        defer { finishingMacUpdates.remove(host.id) }
        guard let current = await macUpdateContext(host), current.stage == confirmed, !current.busy,
              let snapshot = snapshots[host.id], snapshot.state == .online else {
            return "The update or Mac changed. Refresh before continuing."
        }
        if confirmed.phase == .prepared {
            return await openSoftwareUpdate(on: host)
        }
        let command = #"""
            test "$(/usr/sbin/sysctl -n kern.bootsessionuuid)" = "\#(confirmed.boot.uuidString)" || exit 1
            /usr/bin/osascript -e 'tell application "System Events" to restart'
            """#
        let result = await Self.runHostCommand(command, host: host, routeAlias: snapshot.routeAlias, timeout: 30)
        return result.exitCode == 0 && !result.timedOut
            ? "Restart requested on \(host.displayName)."
            : "Couldn’t confirm the restart. Check \(host.displayName) before trying again."
    }

    /// Apple handles authentication, update selection and any restart in the target Mac's GUI.
    func openSoftwareUpdate(on host: FleetHost) async -> String {
        guard self.host(id: host.id) == host,
              let snapshot = snapshots[host.id], snapshot.state == .online, snapshot.operatingSystem == "Darwin",
              (macUpdateStages[host.id]?.phase == .prepared || macUpdateStages[host.id]?.phase == .failed || macSoftwareUpdates[host.id]?.status.hasOffer == true) else {
            return "Check for available updates on \(host.displayName) again."
        }
        let result = await Self.runHostCommand(
            "/usr/bin/open 'x-apple.systempreferences:com.apple.Software-Update-Settings.extension'",
            host: host, routeAlias: snapshot.routeAlias, timeout: 20
        )
        return result.exitCode == 0 && !result.timedOut
            ? "Continue in Software Update on \(host.displayName)."
            : "Couldn’t open Software Update on \(host.displayName). Check that a user is signed in there."
    }

    func checkLinuxUpdates(mobileControlCheckID: UUID? = nil, onlyHostIDs: Set<String>? = nil) async {
        guard self.mobileControlActiveCheckID == nil || self.mobileControlActiveCheckID == mobileControlCheckID,
              !isCheckingLinuxUpdates,
              !isCheckingLinuxRestartRequirements,
              !isUpdatingLinux,
              !isRestartingLinux,
              !isCheckingCodexRelease,
              !isCheckingCodexDesktopAppRelease,
              !isAnyCodexUpdateRunning else { return }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }
        let targets = linuxUpdateHosts.filter { onlyHostIDs?.contains($0.id) ?? true }
        guard !targets.isEmpty else {
            notice = "No Linux update machines are configured"
            return
        }

        pollTask?.cancel()
        beginLinuxRefreshDeferral()
        isCheckingLinuxUpdates = true
        publishLocalObserverStatus()
        defer {
            isCheckingLinuxUpdates = false
            publishLocalObserverStatus()
            endLinuxRefreshDeferral()
        }
        notice = "Checking Linux updates on \(targets.count) machine\(targets.count == 1 ? "" : "s")…"
        for host in targets {
            let previous = linuxUpdateSnapshots[host.id]
            linuxUpdateSnapshots[host.id] = LinuxUpdateSnapshot(
                state: .checking,
                distribution: previous?.distribution,
                kernelVersion: previous?.kernelVersion,
                packageManager: previous?.packageManager,
                packageUpdateCount: previous?.packageUpdateCount ?? 0,
                securityUpdateCount: previous?.securityUpdateCount ?? 0,
                snapUpdateCount: previous?.snapUpdateCount ?? 0,
                flatpakUpdateCount: previous?.flatpakUpdateCount ?? 0,
                availablePackages: previous?.availablePackages ?? [],
                rebootRequired: previous?.rebootRequired ?? false,
                restartCheckedAt: previous?.restartCheckedAt,
                checkedAt: previous?.checkedAt,
                detail: "Refreshing package metadata…"
            )
        }

        var retryHostIDs = Set<String>()
        await withTaskGroup(of: (String, LinuxUpdateSnapshot).self) { group in
            for host in targets {
                let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                group.addTask {
                    let result = await Self.runLinuxUpdateCheck(host: host, routeAlias: routeAlias)
                    return (host.id, LinuxUpdateCheckParser.snapshot(from: result))
                }
            }
            for await (hostID, snapshot) in group {
                linuxUpdateSnapshots[hostID] = snapshot
                if LinuxUpdateCheckRetryPolicy.shouldRetry(state: snapshot.state) {
                    retryHostIDs.insert(hostID)
                    continue
                }
                await ActivityLogger.shared.append(
                    event: "linux-update-checked",
                    host: hostID,
                    detail: snapshot.detail
                )
            }
        }

        if !retryHostIDs.isEmpty {
            for hostID in retryHostIDs {
                let previous = linuxUpdateSnapshots[hostID] ?? LinuxUpdateSnapshot()
                linuxUpdateSnapshots[hostID] = LinuxUpdateSnapshot(
                    state: .checking,
                    distribution: previous.distribution,
                    kernelVersion: previous.kernelVersion,
                    packageManager: previous.packageManager,
                    packageUpdateCount: previous.packageUpdateCount,
                    securityUpdateCount: previous.securityUpdateCount,
                    snapUpdateCount: previous.snapUpdateCount,
                    flatpakUpdateCount: previous.flatpakUpdateCount,
                    availablePackages: previous.availablePackages,
                    rebootRequired: previous.rebootRequired,
                    restartCheckedAt: previous.restartCheckedAt,
                    checkedAt: previous.checkedAt,
                    detail: "Transient check failed · retrying once…"
                )
            }

            let retryTargets = targets.filter { retryHostIDs.contains($0.id) }
            await withTaskGroup(of: (String, LinuxUpdateSnapshot).self) { group in
                for host in retryTargets {
                    let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
                    group.addTask {
                        let result = await Self.runLinuxUpdateCheck(host: host, routeAlias: routeAlias)
                        return (host.id, LinuxUpdateCheckParser.snapshot(from: result))
                    }
                }
                for await (hostID, snapshot) in group {
                    linuxUpdateSnapshots[hostID] = snapshot
                    await ActivityLogger.shared.append(
                        event: "linux-update-checked",
                        host: hostID,
                        detail: "retry=1; \(snapshot.detail)"
                    )
                }
            }
        }

        LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
        reconcileClearedRestartDetails()
        await reconcileLinuxUpdateFailuresVerifiedCurrent(for: Set(targets.map(\.id)))
        let summary = linuxUpdateSummary
        notice = LinuxUpdateSummaryText.checkCompletion(for: summary)
    }

    func updateLinux(on host: FleetHost) async {
        guard linuxUpdateHosts.contains(where: { $0.id == host.id }) else {
            notice = "Linux updates are not enabled for \(host.displayName)"
            return
        }
        let presentation = linuxUpdatePresentation(for: host)
        guard presentation.canUpdate else {
            notice = "Linux update not started for \(host.displayName) · \(presentation.displayDetail)"
            return
        }
        await performLinuxUpdates(on: [host])
    }

    func updateLinuxOnAvailableHosts() async {
        beginLinuxRefreshDeferral()
        defer { endLinuxRefreshDeferral() }

        if linuxUpdateHosts.contains(where: {
            let state = linuxUpdateSnapshots[$0.id]?.state ?? .notChecked
            return state == .notChecked || state == .failed
        }) {
            await checkLinuxUpdates()
        }
        let targets = linuxUpdateAvailableHosts
        guard !targets.isEmpty else {
            notice = LinuxUpdateSummaryText.noAvailableAction(for: linuxUpdateSummary)
            return
        }
        await performLinuxUpdates(on: targets)
    }

    private func resumeLinuxUpdateBatch() async {
        guard let batch = linuxUpdateBatch, batch.finishedAt == nil else { return }
        let targets = batch.targetHostIDs.compactMap { hostID in
            linuxUpdateHosts.first { $0.id == hostID }
        }
        await performLinuxUpdates(on: targets, resuming: true)
    }

    private func performLinuxUpdates(on targets: [FleetHost], resuming: Bool = false) async {
        guard mobileControlActiveCheckID == nil,
              !isUpdatingLinux,
              !isAnyUpdateOperationRunningExceptMobileControl,
              !isRefreshQueued else { return }
        guard resuming || !targets.isEmpty else { return }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }

        pollTask?.cancel()
        beginLinuxRefreshDeferral()
        isUpdatingLinux = true
        publishLocalObserverStatus()
        defer {
            isUpdatingLinux = false
            publishLocalObserverStatus()
            endLinuxRefreshDeferral()
        }
        if resuming, let batch = linuxUpdateBatch {
            linuxUpdateTotalCount = batch.targetHostIDs.count
            linuxUpdateCompletedCount = batch.progress.values.filter { $0.phase.isTerminal }.count
            let remaining = max(0, linuxUpdateTotalCount - linuxUpdateCompletedCount)
            notice = "Resuming Linux updates on \(remaining) machine\(remaining == 1 ? "" : "s")"
        } else {
            linuxUpdateTotalCount = targets.count
            linuxUpdateCompletedCount = 0
            linuxUpdates = Dictionary(uniqueKeysWithValues: targets.map {
                ($0.id, HostLinuxUpdateProgress(phase: .notAttempted, detail: "Waiting"))
            })
            linuxUpdateBatch = PersistedLinuxUpdateBatch(
                targetHostIDs: targets.map(\.id),
                progress: linuxUpdates
            )
            persistLinuxUpdateBatch()
            notice = targets.count == 1
                ? "Updating Linux on \(targets[0].displayName)"
                : "Updating Linux sequentially on \(targets.count) machines"
            if let batch = linuxUpdateBatch {
                await ActivityLogger.shared.append(
                    event: "linux-update-started",
                    detail: "batch=\(batch.id.uuidString); targets=\(targets.count)"
                )
            }
        }

        for host in targets {
            guard !(linuxUpdates[host.id]?.phase.isTerminal ?? false) else { continue }
            linuxUpdates[host.id] = HostLinuxUpdateProgress(
                phase: .updating,
                detail: "Updating system, Snap, and Flatpak packages…"
            )
            persistLinuxUpdateBatch()

            let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
            let updateResult = await Self.runLinuxUpdate(host: host, routeAlias: routeAlias)
            let outcome = LinuxUpdateParser.outcome(from: updateResult)
            var phase: HostLinuxUpdatePhase
            var detail = outcome.detail
            var event: String

            switch outcome.status {
            case .succeeded:
                let verificationResult = await Self.runLinuxUpdateCheck(host: host, routeAlias: routeAlias)
                let verified = LinuxUpdateCheckParser.snapshot(from: verificationResult)
                linuxUpdateSnapshots[host.id] = verified
                LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
                switch verified.state {
                case .current:
                    phase = .succeeded
                    detail = verified.rebootRequired || outcome.rebootRequired
                        ? "Verified current · restart required"
                        : "Verified current"
                    event = "linux-update-succeeded"
                case .updateAvailable:
                    phase = .succeeded
                    detail = "Update completed · \(verified.totalUpdateCount) still available"
                    if verified.rebootRequired || outcome.rebootRequired {
                        detail += " · restart required"
                    }
                    event = "linux-update-partial"
                case .offline:
                    phase = .offline
                    detail = "Update ran, but verification could not reconnect"
                    event = "linux-update-verification-offline"
                case .notChecked, .checking, .unsupported, .failed:
                    phase = .failed
                    detail = "Update ran, but verification failed: \(verified.detail)"
                    event = "linux-update-verification-failed"
                }
            case .offline:
                phase = .offline
                event = "linux-update-offline"
            case .failed:
                phase = .failed
                event = "linux-update-failed"
                let recoveryResult = await Self.runLinuxUpdateCheck(host: host, routeAlias: routeAlias)
                let recoverySnapshot = LinuxUpdateCheckParser.snapshot(from: recoveryResult)
                linuxUpdateSnapshots[host.id] = recoverySnapshot
                LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
                await ActivityLogger.shared.append(
                    event: "linux-update-post-failure-checked",
                    host: host.id,
                    detail: recoverySnapshot.detail
                )
                if recoverySnapshot.state == .current,
                   recoverySnapshot.packageManager == "apt" {
                    phase = .succeeded
                    detail = linuxUpdateReconciliationDetail(for: recoverySnapshot)
                    event = "linux-update-failure-reconciled"
                }
            }

            linuxUpdates[host.id] = HostLinuxUpdateProgress(phase: phase, detail: detail)
            linuxUpdateCompletedCount += 1
            persistLinuxUpdateBatch()
            await ActivityLogger.shared.append(event: event, host: host.id, detail: detail)
        }

        if var batch = linuxUpdateBatch {
            batch.finishedAt = Date()
            batch.progress = linuxUpdates
            linuxUpdateBatch = batch
            persistLinuxUpdateBatch()
        }

        let succeeded = linuxUpdates.values.filter { $0.phase == .succeeded }.count
        let offline = linuxUpdates.values.filter { $0.phase == .offline }.count
        let failed = linuxUpdates.values.filter { $0.phase == .failed }.count
        await ActivityLogger.shared.append(
            event: "linux-update-finished",
            detail: "verified=\(succeeded); offline=\(offline); failed=\(failed)"
        )

        notice = offline == 0 && failed == 0
            ? "Linux updates verified on \(succeeded) machine\(succeeded == 1 ? "" : "s")"
            : "Linux update: \(succeeded) verified · \(offline) offline · \(failed) failed"
    }

    private func restoreLinuxUpdateBatch() {
        guard var batch = LinuxUpdateStore.loadBatch() else { return }
        let knownHostIDs = Set(hosts.map(\.id))
        guard Set(batch.targetHostIDs).isSubset(of: knownHostIDs) else {
            LinuxUpdateStore.clearBatch()
            return
        }
        for hostID in batch.targetHostIDs {
            if batch.progress[hostID]?.phase == .updating {
                batch.progress[hostID] = HostLinuxUpdateProgress(
                    phase: .notAttempted,
                    detail: "Not completed — retrying after restart"
                )
            } else if batch.progress[hostID] == nil {
                batch.progress[hostID] = HostLinuxUpdateProgress(
                    phase: .notAttempted,
                    detail: "Not attempted yet"
                )
            }
        }
        linuxUpdateBatch = batch
        linuxUpdates = batch.progress
        linuxUpdateTotalCount = batch.targetHostIDs.count
        linuxUpdateCompletedCount = batch.progress.values.filter { $0.phase.isTerminal }.count
        reconcileClearedRestartDetails()
        if let reconciledBatch = linuxUpdateBatch {
            LinuxUpdateStore.saveBatch(reconciledBatch)
        }
    }

    private func persistLinuxUpdateBatch() {
        guard var batch = linuxUpdateBatch else { return }
        batch.progress = linuxUpdates
        linuxUpdateBatch = batch
        LinuxUpdateStore.saveBatch(batch)
    }

    func restartLinux(on host: FleetHost) async {
        await restartLinux(on: host, mobileControlJobID: nil)
    }

    private func restartLinux(on host: FleetHost, mobileControlJobID: UUID?) async {
        let presentation = linuxUpdatePresentation(for: host)
        guard presentation.canRestart else {
            notice = "Linux restart not started for \(host.displayName) · \(presentation.displayDetail)"
            return
        }
        await performLinuxRestarts(on: [host], mobileControlJobID: mobileControlJobID)
    }

    func restartLinuxOnRequiredHosts() async {
        let targets = linuxRestartRequiredHosts
        guard !targets.isEmpty else {
            notice = "No Linux machines currently require a restart"
            return
        }
        await performLinuxRestarts(on: targets, mobileControlJobID: nil)
    }

    private func performLinuxRestarts(on targets: [FleetHost], mobileControlJobID: UUID?) async {
        guard mobileControlActiveJobID == mobileControlJobID,
              mobileControlActiveCheckID == nil,
              !isAnyUpdateOperationRunningExceptMobileControl,
              !targets.isEmpty else { return }
        pollTask?.cancel()
        beginLinuxRefreshDeferral()
        isRestartingLinux = true
        publishLocalObserverStatus()
        defer {
            isRestartingLinux = false
            publishLocalObserverStatus()
            endLinuxRefreshDeferral()
        }
        if isRefreshing {
            notice = "Finishing the current fleet check before restarting…"
            let refreshDeadline = Date().addingTimeInterval(30)
            while isRefreshing, Date() < refreshDeadline {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !isRefreshing else {
                notice = "The fleet check is still running · try Restart again"
                return
            }
        }
        linuxRestartTotalCount = targets.count
        linuxRestartCompletedCount = 0
        linuxRestarts = Dictionary(uniqueKeysWithValues: targets.map {
            ($0.id, HostLinuxRestartProgress(phase: .waiting, detail: "Waiting"))
        })
        notice = targets.count == 1
            ? "Restarting \(targets[0].displayName)"
            : "Restarting Linux sequentially on \(targets.count) machines"
        await ActivityLogger.shared.append(
            event: "linux-restart-started",
            detail: "targets=\(targets.count)"
        )

        for host in targets {
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .issuing,
                detail: "Issuing confirmed restart…"
            )
            let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
            let commandResult = await Self.runLinuxRestart(host: host, routeAlias: routeAlias)
            let outcome = LinuxRestartParser.outcome(from: commandResult)
            var finalPhase: HostLinuxRestartPhase
            var finalDetail: String
            var event: String

            switch outcome.status {
            case .scheduled:
                linuxRestarts[host.id] = HostLinuxRestartProgress(
                    phase: .waitingForOffline,
                    detail: "Restart issued · waiting for shutdown…"
                )
                await ActivityLogger.shared.append(
                    event: "linux-restart-issued",
                    host: host.id,
                    detail: outcome.bootDescriptionBeforeRestart.map { "boot-before=\($0)" } ?? "boot-before=unknown"
                )

                let previousBoot = outcome.bootDescriptionBeforeRestart ?? snapshots[host.id]?.bootDescription
                var sawOffline = false
                var restartedSnapshot: HostSnapshot?

                let restartDeadline = Date().addingTimeInterval(5 * 60)
                while Date() < restartDeadline {
                    try? await Task.sleep(for: .seconds(4))
                    let candidate = await Self.probe(host: host)
                    if candidate.state == .online {
                        let bootChanged = previousBoot != nil
                            && candidate.bootDescription != nil
                            && candidate.bootDescription != previousBoot
                        if sawOffline || bootChanged {
                            restartedSnapshot = candidate
                            break
                        }
                    } else {
                        sawOffline = true
                        linuxRestarts[host.id] = HostLinuxRestartProgress(
                            phase: .waitingForOnline,
                            detail: "Shutdown observed · waiting for SSH to return…"
                        )
                    }
                }

                if let restartedSnapshot {
                    snapshots[host.id] = restartedSnapshot
                    linuxRestarts[host.id] = HostLinuxRestartProgress(
                        phase: .verifying,
                        detail: "Restart verified · rechecking Linux status…"
                    )
                    let verificationResult = await Self.runLinuxUpdateCheck(host: host, routeAlias: restartedSnapshot.routeAlias ?? routeAlias)
                    let verified = LinuxUpdateCheckParser.snapshot(from: verificationResult)
                    if MobileControlLinuxRestartPreflight.postflightIsVerified(verified.state) {
                        linuxUpdateSnapshots[host.id] = verified
                        LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)
                        finalDetail = verified.rebootRequired
                            ? "Restart verified · Linux still requests another restart"
                            : "Restart verified · machine is back online"
                        finalPhase = .succeeded
                        event = verified.rebootRequired
                            ? "linux-restart-still-required"
                            : "linux-restart-verified"
                    } else {
                        finalPhase = .failed
                        finalDetail = "Restart occurred, but Linux status verification failed"
                        event = "linux-restart-status-check-failed"
                    }
                } else if sawOffline {
                    finalPhase = .offline
                    finalDetail = "Restart issued, but the machine did not return within 5 minutes"
                    event = "linux-restart-return-timeout"
                } else {
                    finalPhase = .failed
                    finalDetail = "Restart issued, but shutdown could not be verified within 5 minutes"
                    event = "linux-restart-unverified"
                }
            case .offline:
                finalPhase = .offline
                finalDetail = outcome.detail
                event = "linux-restart-offline"
            case .failed:
                finalPhase = .failed
                finalDetail = outcome.detail
                event = "linux-restart-failed"
            }

            linuxRestarts[host.id] = HostLinuxRestartProgress(phase: finalPhase, detail: finalDetail)
            linuxRestartCompletedCount += 1
            await ActivityLogger.shared.append(event: event, host: host.id, detail: finalDetail)
        }

        let succeeded = linuxRestarts.values.filter { $0.phase == .succeeded }.count
        let offline = linuxRestarts.values.filter { $0.phase == .offline }.count
        let failed = linuxRestarts.values.filter { $0.phase == .failed }.count
        await ActivityLogger.shared.append(
            event: "linux-restart-finished",
            detail: "verified=\(succeeded); offline=\(offline); failed=\(failed)"
        )
        notice = offline == 0 && failed == 0
            ? "Linux restart verified on \(succeeded) machine\(succeeded == 1 ? "" : "s")"
            : "Linux restart: \(succeeded) verified · \(offline) offline · \(failed) failed"
    }


    func updateCodexOnAvailableHosts() async {
        let targets = codexUpdateAvailableHosts
        guard !targets.isEmpty else {
            notice = "No outdated online machines were found"
            return
        }
        await performCodexUpdates(on: targets)
    }

    func updateCodexOnAllHosts() async {
        await performCodexUpdates(on: hosts)
    }

    func retryReadyCodexUpdates() async {
        let targets = codexUpdateRetryReadyHosts
        guard !targets.isEmpty else {
            notice = codexUpdateProblemCount > 0
                ? "Problem machines are still offline — refresh after they reconnect"
                : "No Codex update problems need a retry"
            return
        }
        await performCodexUpdates(on: targets, preservingProgress: true)
    }

    func updateCodex(on host: FleetHost) async {
        await performCodexUpdates(on: [host])
    }

    func updateCodexDesktopAppsOnAllHosts() async {
        await performCodexDesktopAppUpdates(on: codexDesktopAppHosts)
    }

    func updateCodexDesktopAppsOnAvailableHosts() async {
        let targets = codexDesktopAppUpdateAvailableHosts
        guard !targets.isEmpty else {
            notice = "No ChatGPT desktop app updates are available"
            return
        }
        await performCodexDesktopAppUpdates(on: targets)
    }

    func updateCodexDesktopApp(on host: FleetHost) async {
        guard host.supportsCodexDesktopApp else {
            notice = "ChatGPT desktop app updates are not enabled for \(host.displayName)"
            return
        }
        await performCodexDesktopAppUpdates(on: [host])
    }

    private func performCodexDesktopAppUpdates(on targets: [FleetHost]) async {
        guard !isCodexUpdateExecutionBlocked,
              !isUpdatingCodexDesktopApps,
              !isUpdatingCodex,
              !isRefreshQueued else { return }
        guard !targets.isEmpty else {
            notice = "No ChatGPT desktop app machines are configured"
            return
        }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }

        pollTask?.cancel()
        isUpdatingCodexDesktopApps = true
        codexDesktopAppUpdates = Dictionary(uniqueKeysWithValues: targets.map {
            ($0.id, HostCodexUpdateProgress(phase: .notAttempted, detail: "Waiting to check"))
        })
        notice = targets.count == 1
            ? "Checking the ChatGPT desktop app on \(targets[0].displayName)"
            : "Checking and updating ChatGPT on \(targets.count) machines sequentially"

        for host in targets {
            codexDesktopAppUpdates[host.id] = HostCodexUpdateProgress(
                phase: .updating,
                detail: "Checking the verified update provider…"
            )
            let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
            let result = await Self.runCodexDesktopAppUpdate(
                host: host, routeAlias: routeAlias, systemUpgrade: codexDesktopAppUsesPacman(on: [host])
            )
            let outcome = CodexDesktopAppUpdateParser.outcome(from: result)
            let phase: HostCodexUpdatePhase
            let event: String
            switch outcome.status {
            case .current:
                phase = .succeeded
                event = "codex-app-current"
            case .updated:
                phase = .succeeded
                event = "codex-app-updated"
            case .offline:
                phase = .offline
                event = "codex-app-update-offline"
            case .failed:
                phase = .failed
                event = "codex-app-update-failed"
            }
            codexDesktopAppUpdates[host.id] = HostCodexUpdateProgress(
                phase: phase,
                detail: outcome.detail
            )
            snapshots[host.id]?.codexDesktopAppReleaseCheckedAt = Date()
            if let version = outcome.activeVersion {
                snapshots[host.id]?.codexDesktopAppVersion = version
            }
            if let build = outcome.activeBuild {
                snapshots[host.id]?.codexDesktopAppBuild = build
            }
            if let platform = outcome.platform {
                snapshots[host.id]?.codexDesktopAppPlatform = platform
            }
            if host.codexDesktopAppPlatform == .linux {
                if outcome.status != .offline {
                    snapshots[host.id]?.codexDesktopAppUpdateProvider = outcome.provider
                }
                snapshots[host.id]?.codexDesktopAppAvailableVersion = outcome.availableVersion
                snapshots[host.id]?.codexDesktopAppUpdateAvailable = outcome.succeeded ? false : nil
            } else {
                if let provider = outcome.provider {
                    snapshots[host.id]?.codexDesktopAppUpdateProvider = provider
                }
                if let availableVersion = outcome.availableVersion {
                    snapshots[host.id]?.codexDesktopAppAvailableVersion = availableVersion
                }
                if outcome.succeeded {
                    snapshots[host.id]?.codexDesktopAppUpdateAvailable = false
                }
            }
            await ActivityLogger.shared.append(event: event, host: host.id, detail: outcome.detail)
        }

        for host in targets where codexDesktopAppUpdates[host.id]?.phase != .offline {
            await refresh(host, allowingUpdateOperation: true)
        }
        _ = publishMobileFeed()
        let verified = codexDesktopAppVerifiedCount
        let problems = codexDesktopAppProblemCount
        isUpdatingCodexDesktopApps = false
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
        notice = problems == 0
            ? "ChatGPT app check completed on \(verified) machine\(verified == 1 ? "" : "s")"
            : "ChatGPT app check: \(verified) verified · \(problems) need attention"
    }

    private func resumeCodexUpdateBatch() async {
        guard let batch = codexUpdateBatch, batch.finishedAt == nil else { return }
        let targets = batch.targetHostIDs.compactMap { hostID in
            hosts.first { $0.id == hostID }
        }
        await performCodexUpdates(on: targets, resuming: true)
    }

    private func performCodexUpdates(
        on targets: [FleetHost],
        resuming: Bool = false,
        preservingProgress: Bool = false
    ) async {
        guard !isCodexUpdateExecutionBlocked,
              !isUpdatingCodex,
              !isUpdatingCodexDesktopApps,
              !isRefreshQueued else { return }
        guard resuming || !targets.isEmpty else { return }
        guard !isRefreshing, refreshingHostIDs.isEmpty else {
            notice = "Wait for the current fleet check to finish"
            return
        }

        pollTask?.cancel()
        isUpdatingCodex = true
        if resuming, let batch = codexUpdateBatch {
            codexUpdateTotalCount = batch.targetHostIDs.count
            codexUpdateCompletedCount = batch.progress.values.filter { $0.phase.isTerminal }.count
            let remaining = max(0, codexUpdateTotalCount - codexUpdateCompletedCount)
            notice = "Resuming Codex update on \(remaining) machine\(remaining == 1 ? "" : "s")"
            await ActivityLogger.shared.append(
                event: "codex-update-resumed",
                detail: "batch=\(batch.id.uuidString); remaining=\(remaining)"
            )
        } else if preservingProgress {
            let knownHostIDs = Set(hosts.map(\.id))
            var retainedHostIDs = (codexUpdateBatch?.targetHostIDs ?? [])
                .filter { knownHostIDs.contains($0) }
            for host in hosts where codexUpdates[host.id] != nil && !retainedHostIDs.contains(host.id) {
                retainedHostIDs.append(host.id)
            }
            for host in targets where !retainedHostIDs.contains(host.id) {
                retainedHostIDs.append(host.id)
            }

            var retainedProgress = Dictionary(uniqueKeysWithValues: retainedHostIDs.compactMap { hostID in
                codexUpdates[hostID].map { (hostID, $0) }
            })
            for host in targets {
                retainedProgress[host.id] = HostCodexUpdateProgress(
                    phase: .notAttempted,
                    detail: "Ready to retry"
                )
            }
            codexUpdates = retainedProgress
            codexUpdateTotalCount = retainedHostIDs.count
            codexUpdateCompletedCount = retainedProgress.values.filter { $0.phase.isTerminal }.count
            codexUpdateBatch = PersistedCodexUpdateBatch(
                targetHostIDs: retainedHostIDs,
                progress: retainedProgress
            )
            persistCodexUpdateBatch()
            notice = targets.count == 1
                ? "Retrying Codex on \(targets[0].displayName)"
                : "Retrying Codex on \(targets.count) reachable machines"
            if let batch = codexUpdateBatch {
                await ActivityLogger.shared.append(
                    event: "codex-update-retry-started",
                    detail: "batch=\(batch.id.uuidString); targets=\(targets.count); retained=\(retainedHostIDs.count)"
                )
            }
        } else {
            codexUpdateCompletedCount = 0
            codexUpdateTotalCount = targets.count
            codexUpdates = Dictionary(uniqueKeysWithValues: targets.map {
                ($0.id, HostCodexUpdateProgress(phase: .notAttempted, detail: "Not attempted yet"))
            })
            codexUpdateBatch = PersistedCodexUpdateBatch(
                targetHostIDs: targets.map(\.id),
                progress: codexUpdates
            )
            persistCodexUpdateBatch()
            notice = targets.count == 1
                ? "Preparing Codex update for \(targets[0].displayName)"
                : "Updating Codex sequentially on \(targets.count) machines"
            if let batch = codexUpdateBatch {
                await ActivityLogger.shared.append(
                    event: "codex-update-started",
                    detail: "batch=\(batch.id.uuidString); targets=\(targets.count)"
                )
            }
        }

        for host in targets {
            guard !(codexUpdates[host.id]?.phase.isTerminal ?? false) else { continue }
            codexUpdates[host.id] = HostCodexUpdateProgress(
                phase: .updating,
                detail: "Updating Codex…"
            )
            persistCodexUpdateBatch()
            let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
            let result = await Self.runCodexUpdate(host: host, routeAlias: routeAlias)
            let outcome = CodexUpdateParser.outcome(from: result)
            let phase: HostCodexUpdatePhase
            let event: String
            switch outcome.status {
            case .succeeded:
                phase = .succeeded
                event = "codex-update-succeeded"
            case .offline:
                phase = .offline
                event = "codex-update-offline"
            case .failed:
                phase = .failed
                event = "codex-update-failed"
            }
            codexUpdates[host.id] = HostCodexUpdateProgress(
                phase: phase,
                detail: outcome.detail
            )
            codexUpdateCompletedCount += 1
            persistCodexUpdateBatch()
            await ActivityLogger.shared.append(
                event: event,
                host: host.id,
                detail: outcome.detail
            )
        }

        if var batch = codexUpdateBatch {
            batch.finishedAt = Date()
            batch.progress = codexUpdates
            codexUpdateBatch = batch
            persistCodexUpdateBatch()
        }

        let succeeded = codexUpdates.values.filter { $0.phase == .succeeded }.count
        let offline = codexUpdates.values.filter { $0.phase == .offline }.count
        let failed = codexUpdates.values.filter { $0.phase == .failed }.count
        let notAttempted = codexUpdates.values.filter { !$0.phase.isTerminal }.count
        await ActivityLogger.shared.append(
            event: "codex-update-finished",
            detail: "verified=\(succeeded); offline=\(offline); failed=\(failed); not-attempted=\(notAttempted)"
        )

        if targets.count == 1, let host = targets.first {
            await refresh(host, allowingUpdateOperation: true)
        } else {
            _ = await refreshAll(allowingCodexUpdateOperation: true)
        }

        isUpdatingCodex = false
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
        notice = offline == 0 && failed == 0 && notAttempted == 0
            ? "Codex update verified on \(succeeded) machine\(succeeded == 1 ? "" : "s")"
            : codexUpdateSummary(
                succeeded: succeeded,
                offline: offline,
                failed: failed,
                notAttempted: notAttempted
            )
    }

    private func restoreCodexUpdateBatch() {
        guard var batch = CodexUpdateBatchStore.load() else { return }
        let knownHostIDs = Set(hosts.map(\.id))
        guard Set(batch.targetHostIDs).isSubset(of: knownHostIDs) else {
            CodexUpdateBatchStore.clear()
            return
        }
        for hostID in batch.targetHostIDs {
            if batch.progress[hostID]?.phase == .updating {
                batch.progress[hostID] = HostCodexUpdateProgress(
                    phase: .notAttempted,
                    detail: "Not completed — retrying after restart"
                )
            } else if batch.progress[hostID] == nil {
                batch.progress[hostID] = HostCodexUpdateProgress(
                    phase: .notAttempted,
                    detail: "Not attempted yet"
                )
            }
        }
        codexUpdateBatch = batch
        codexUpdates = batch.progress
        codexUpdateTotalCount = batch.targetHostIDs.count
        codexUpdateCompletedCount = batch.progress.values.filter { $0.phase.isTerminal }.count
        CodexUpdateBatchStore.save(batch)
    }

    private func reconcileCodexUpdateFailuresVerifiedCurrent() async {
        guard !codexUpdates.isEmpty else { return }

        var reconciledUpdates = codexUpdates
        var reconciled: [(hostID: String, detail: String)] = []
        for (hostID, progress) in codexUpdates {
            guard progress.phase == .failed || progress.phase == .offline,
                  let snapshot = snapshots[hostID],
                  let detail = CodexUpdateFailureReconciler.verifiedCurrentDetail(
                    installedVersion: snapshot.codexVersion,
                    latestVersion: latestCodexVersion,
                    isOnline: snapshot.state == .online,
                    releaseCheckFailed: codexReleaseCheckFailed
                  ) else { continue }
            reconciledUpdates[hostID] = HostCodexUpdateProgress(phase: .succeeded, detail: detail)
            reconciled.append((hostID, detail))
        }

        guard !reconciled.isEmpty else { return }
        codexUpdates = reconciledUpdates
        codexUpdateCompletedCount = reconciledUpdates.values.filter { $0.phase.isTerminal }.count
        persistCodexUpdateBatch()
        for result in reconciled {
            await ActivityLogger.shared.append(
                event: "codex-update-failure-reconciled",
                host: result.hostID,
                detail: result.detail
            )
        }
    }

    /// Saved results whose hosts now run a newer Codex than the result recorded are rewritten to the
    /// live version; once every target host has moved past the result, the result is dropped outright.
    private func reconcileCodexUpdateResultSuperseded() async {
        guard let batch = codexUpdateBatch, batch.finishedAt != nil, !isUpdatingCodex, !codexUpdates.isEmpty else { return }

        var reconciledUpdates = codexUpdates
        var superseded: [(hostID: String, detail: String)] = []
        for (hostID, progress) in codexUpdates {
            guard progress.phase == .succeeded,
                  let snapshot = snapshots[hostID],
                  snapshot.state == .online,
                  let installedVersion = snapshot.codexVersion,
                  CodexUpdateResultReconciler.isSuperseded(detail: progress.detail, installedVersion: installedVersion)
            else { continue }
            let detail = CodexUpdateResultReconciler.supersededDetail(installedVersion: installedVersion)
            reconciledUpdates[hostID] = HostCodexUpdateProgress(phase: .succeeded, detail: detail)
            superseded.append((hostID, detail))
        }
        guard !superseded.isEmpty else { return }

        let everyHostMovedOn = batch.targetHostIDs.allSatisfy { hostID in
            reconciledUpdates[hostID].map { CodexUpdateResultReconciler.isSupersededDetail($0.detail) } ?? false
        }
        if everyHostMovedOn {
            codexUpdateBatch = nil
            codexUpdates = [:]
            codexUpdateCompletedCount = 0
            codexUpdateTotalCount = 0
            CodexUpdateBatchStore.clear()
            await ActivityLogger.shared.append(
                event: "codex-update-result-superseded",
                detail: "Every machine now runs a newer Codex than the saved result from \(batch.finishedAt?.formatted(date: .abbreviated, time: .shortened) ?? "an earlier session"); result cleared"
            )
            return
        }

        codexUpdates = reconciledUpdates
        persistCodexUpdateBatch()
        for result in superseded {
            await ActivityLogger.shared.append(event: "codex-update-result-superseded", host: result.hostID, detail: result.detail)
        }
    }

    private func persistCodexUpdateBatch() {
        guard var batch = codexUpdateBatch else { return }
        batch.progress = codexUpdates
        codexUpdateBatch = batch
        CodexUpdateBatchStore.save(batch)
    }

    func clearCodexUpdateResult() async {
        guard !isUpdatingCodex, codexUpdateBatch?.finishedAt != nil else { return }
        codexUpdateBatch = nil
        codexUpdates = [:]
        codexUpdateCompletedCount = 0
        codexUpdateTotalCount = 0
        CodexUpdateBatchStore.clear()
        notice = "Cleared the previous Codex operation result"
        await ActivityLogger.shared.append(event: "codex-update-result-cleared")
    }

    func beginMobileControlPairing() -> MobileControlPairingDisplay {
        mobileControlPairingExpiryTask?.cancel()
        let now = Date()
        let expiresAt = now.addingTimeInterval(2 * 60)
        guard let code = try? MobileControlCrypto.randomPairingCode() else {
            mobileControlPairingChallenge = nil
            let unavailable = MobileControlPairingDisplay(code: "Unavailable", expiresAt: now)
            mobileControlPairingDisplay = unavailable
            notice = "Could not create a secure mobile pairing code"
            return unavailable
        }

        let display = MobileControlPairingDisplay(code: code, expiresAt: expiresAt)
        mobileControlPairingChallenge = MobileControlPairingChallenge(
            codeHash: MobileControlCrypto.hash(code),
            expiresAt: expiresAt,
            failedAttempts: 0
        )
        mobileControlPairingDisplay = display
        mobileControlPairingExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2 * 60))
            guard let self, !Task.isCancelled,
                  self.mobileControlPairingChallenge?.expiresAt == expiresAt else { return }
            self.clearMobileControlPairingChallenge()
        }
        notice = "Mobile pairing code expires in 2 minutes"
        return display
    }

    func revokeMobileControlDevices() {
        do {
            try MobileControlCredentialStore.shared.revokeAll()
            mobileControlPairedDeviceCount = 0
            clearMobileControlPairingChallenge()
            notice = "Revoked all mobile control devices"
            Task { await ActivityLogger.shared.append(event: "mobile-control-devices-revoked") }
        } catch {
            notice = "Could not revoke mobile control devices"
        }
    }

    func setMobileControlCommandAuthorityEnabled(_ enabled: Bool) {
        guard !enabled || mobileControlJobJournalAvailable else {
            notice = "Mobile control is unavailable because its request journal could not be read"
            return
        }
        guard mobileControlCommandAuthorityEnabled != enabled else { return }
        mobileControlCommandAuthorityEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "mobileControlCommandAuthorityEnabled")
        if !enabled { clearMobileControlPairingChallenge() }
        notice = enabled
            ? "This Mac can accept authenticated mobile update commands"
            : "Mobile update commands are disabled on this Mac"
        Task {
            await ActivityLogger.shared.append(
                event: "mobile-control-authority-changed",
                detail: enabled ? "enabled" : "disabled"
            )
        }
    }

    private func clearMobileControlPairingChallenge() {
        mobileControlPairingExpiryTask?.cancel()
        mobileControlPairingExpiryTask = nil
        mobileControlPairingChallenge = nil
        mobileControlPairingDisplay = nil
    }

    private func consumeMobileControlPairingCode(_ candidate: String, now: Date = Date()) throws {
        guard var challenge = mobileControlPairingChallenge else {
            throw MobileControlPairingValidationError.unavailable
        }
        guard now < challenge.expiresAt else {
            clearMobileControlPairingChallenge()
            throw MobileControlPairingValidationError.expired
        }
        guard challenge.failedAttempts < 5 else {
            clearMobileControlPairingChallenge()
            throw MobileControlPairingValidationError.rateLimited
        }

        let matches = MobileControlCrypto.constantTimeEqual(
            MobileControlCrypto.hash(candidate),
            challenge.codeHash
        )
        guard matches else {
            challenge.failedAttempts += 1
            if challenge.failedAttempts >= 5 {
                clearMobileControlPairingChallenge()
                throw MobileControlPairingValidationError.rateLimited
            }
            mobileControlPairingChallenge = challenge
            throw MobileControlPairingValidationError.invalid
        }
        clearMobileControlPairingChallenge()
    }

    private func reconcileInterruptedMobileControlJobs() {
        guard mobileControlJobJournalAvailable else { return }
        var changed = false
        for index in mobileControlJobs.indices where !mobileControlJobs[index].state.isTerminal {
            var job = mobileControlJobs[index]
            job.state = .failed
            job.finishedAt = Date()
            job.progress = job.targetHostIds.map { hostID in
                MobileControlHostProgress(
                    hostId: hostID,
                    phase: "failed",
                    detail: MobileControlInterruption.detail(for: job.action)
                )
            }
            job.completed = job.total
            mobileControlJobs[index] = job
            changed = true
        }
        if changed, !MobileControlJobStore.save(mobileControlJobs) {
            markMobileControlJournalUnavailable()
        }
    }

    private func reconcileInterruptedMobileControlChecks() {
        guard mobileControlCheckJournalAvailable else { return }
        var changed = false
        for index in mobileControlChecks.indices where !mobileControlChecks[index].state.isTerminal {
            mobileControlChecks[index].state = .failed
            failIncompleteReadOnlyUpdateAuditProgress(
                to: &mobileControlChecks[index],
                detail: MobileControlCheckInterruption.detail
            )
            mobileControlChecks[index].phase = "complete"
            mobileControlChecks[index].detail = MobileControlCheckInterruption.detail
            mobileControlChecks[index].finishedAt = Date()
            changed = true
        }
        if changed {
            mobileControlChecks = MobileControlCheckRetention.retained(mobileControlChecks)
            if !MobileControlCheckStore.save(mobileControlChecks) {
                markMobileControlCheckJournalUnavailable()
            }
        }
    }

    func handleLocalMobilePairingStartRequest(
        _ request: MobileControlHTTPRequest
    ) async -> MobileControlHTTPResponse {
        let path = request.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.path
        guard path == "/pairing/start" else {
            return mobileControlError(status: 404, reason: "Not Found", code: "not-found", message: "Route not found")
        }
        guard request.method == "POST" else {
            return mobileControlError(status: 405, reason: "Method Not Allowed", code: "method-not-allowed", message: "POST is required")
        }
        guard mobileControlCommandAuthorityEnabled else {
            return mobileControlError(status: 403, reason: "Forbidden", code: "control-disabled", message: "Mobile command authority is disabled")
        }
        guard UserDefaults.standard.bool(forKey: "mobileControlLocalPairingAdminEnabled") else {
            return mobileControlError(status: 403, reason: "Forbidden", code: "local-pairing-disabled", message: "Local administrative pairing is not armed")
        }
        // This endpoint is an explicit one-shot administrative escape hatch.
        // Consume the opt-in before generating or returning a code.
        UserDefaults.standard.set(false, forKey: "mobileControlLocalPairingAdminEnabled")
        return mobileControlJSONResponse(beginMobileControlPairing(), status: 200, reason: "OK")
    }

    func handleMobileControlHTTPRequest(
        _ request: MobileControlHTTPRequest
    ) async -> MobileControlHTTPResponse {
        let canonicalPath = mobileControlCanonicalPath(request.path)
        guard canonicalPath != nil else {
            return mobileControlError(status: 404, reason: "Not Found", code: "not-found", message: "Route not found")
        }
        guard mobileControlCommandAuthorityEnabled else {
            return mobileControlError(status: 403, reason: "Forbidden", code: "control-disabled", message: "Mobile command authority is disabled")
        }
        guard let path = canonicalPath else {
            return mobileControlError(status: 404, reason: "Not Found", code: "not-found", message: "Route not found")
        }

        if path == "/control/v1/pair" {
            return await handleMobileControlPair(request)
        }

        guard let credential = authenticatedMobileControlCredential(for: request) else {
            return mobileControlError(status: 401, reason: "Unauthorized", code: "invalid-credential", message: "A valid paired-device credential is required")
        }

        switch (request.method, path) {
        case ("GET", "/control/v1/status"):
            return mobileControlJSONResponse(mobileControlStatus(), status: 200, reason: "OK")
        case ("POST", "/control/v1/checks"):
            return await handleMobileControlCheckCreation(request, credential: credential)
        case ("GET", let checkPath) where checkPath.hasPrefix("/control/v1/checks/"):
            guard let checkID = MobileControlCheckRoute.checkID(fromCanonicalPath: checkPath),
                  let check = mobileControlChecks.first(where: { $0.id == checkID }) else {
                return mobileControlError(status: 404, reason: "Not Found", code: "check-not-found", message: "Update check not found")
            }
            return mobileControlJSONResponse(mobileControlCheckSnapshot(check), status: 200, reason: "OK")
        case ("POST", "/control/v1/jobs"):
            return await handleMobileControlJobCreation(request, credential: credential)
        case ("GET", let jobPath) where jobPath.hasPrefix("/control/v1/jobs/by-request/"):
            let rawID = String(jobPath.dropFirst("/control/v1/jobs/by-request/".count))
            guard let requestID = UUID(uuidString: rawID),
                  let job = mobileControlJobs.first(where: { $0.requestId == requestID }) else {
                return mobileControlError(status: 404, reason: "Not Found", code: "job-not-found", message: "No job exists for that request ID")
            }
            return mobileControlJSONResponse(mobileControlJobSnapshot(job), status: 200, reason: "OK")
        case ("GET", let jobPath) where jobPath.hasPrefix("/control/v1/jobs/"):
            let rawID = String(jobPath.dropFirst("/control/v1/jobs/".count))
            guard let jobID = UUID(uuidString: rawID),
                  let job = mobileControlJobs.first(where: { $0.id == jobID }) else {
                return mobileControlError(status: 404, reason: "Not Found", code: "job-not-found", message: "Job not found")
            }
            return mobileControlJSONResponse(mobileControlJobSnapshot(job), status: 200, reason: "OK")
        default:
            return mobileControlError(status: 404, reason: "Not Found", code: "not-found", message: "Route not found")
        }
    }

    private func handleMobileControlPair(
        _ request: MobileControlHTTPRequest
    ) async -> MobileControlHTTPResponse {
        guard request.method == "POST" else {
            return mobileControlError(status: 405, reason: "Method Not Allowed", code: "method-not-allowed", message: "POST is required")
        }
        guard let tailscaleLogin = normalizedTailscaleLogin(request.header("Tailscale-User-Login")) else {
            return mobileControlError(status: 403, reason: "Forbidden", code: "identity-missing", message: "A Tailscale user identity is required")
        }
        guard mobileControlRequestHasJSONContentType(request) else {
            return mobileControlError(status: 415, reason: "Unsupported Media Type", code: "json-required", message: "Content-Type must be application/json")
        }

        let decoder = mobileControlJSONDecoder()
        guard let pairRequest = try? decoder.decode(MobileControlPairRequest.self, from: request.body),
              pairRequest.code.count == 8,
              pairRequest.code.allSatisfy(\.isNumber),
              isValidMobileControlDeviceID(pairRequest.deviceId),
              let deviceName = normalizedMobileControlDeviceName(pairRequest.deviceName) else {
            return mobileControlError(status: 400, reason: "Bad Request", code: "invalid-pair-request", message: "Pairing request fields are invalid")
        }

        do {
            try consumeMobileControlPairingCode(pairRequest.code)
        } catch MobileControlPairingValidationError.expired {
            return mobileControlError(status: 410, reason: "Gone", code: "pairing-expired", message: "The pairing code expired")
        } catch MobileControlPairingValidationError.rateLimited {
            return mobileControlError(status: 429, reason: "Too Many Requests", code: "pairing-rate-limited", message: "Too many pairing attempts; create a new code")
        } catch MobileControlPairingValidationError.invalid {
            return mobileControlError(status: 401, reason: "Unauthorized", code: "pairing-invalid", message: "The pairing code is invalid")
        } catch {
            return mobileControlError(status: 410, reason: "Gone", code: "pairing-unavailable", message: "Create a new pairing code on the controller")
        }

        let pairedAt = Date()
        do {
            let token = try MobileControlCredentialStore.shared.issue(
                deviceId: pairRequest.deviceId,
                deviceName: deviceName,
                tailscaleLogin: tailscaleLogin,
                pairedAt: pairedAt
            )
            mobileControlPairedDeviceCount = MobileControlCredentialStore.shared.count()
            await ActivityLogger.shared.append(
                event: "mobile-control-device-paired",
                detail: "device=\(MobileFeedSanitizer.redact(deviceName))"
            )
            return mobileControlJSONResponse(
                MobileControlPairResponse(
                    deviceId: pairRequest.deviceId,
                    token: token,
                    controllerId: mobileControlControllerID,
                    controllerName: FleetObserver.currentDisplayName,
                    pairedAt: pairedAt
                ),
                status: 201,
                reason: "Created"
            )
        } catch {
            return mobileControlError(status: 500, reason: "Internal Server Error", code: "credential-store-failed", message: "Could not save the paired-device credential")
        }
    }

    private func handleMobileControlJobCreation(
        _ request: MobileControlHTTPRequest,
        credential: MobileControlPairedCredential
    ) async -> MobileControlHTTPResponse {
        guard mobileControlRequestHasJSONContentType(request) else {
            return mobileControlError(status: 415, reason: "Unsupported Media Type", code: "json-required", message: "Content-Type must be application/json")
        }
        guard let jobRequest = try? mobileControlJSONDecoder().decode(MobileControlJobRequest.self, from: request.body) else {
            return mobileControlError(status: 400, reason: "Bad Request", code: "invalid-job-request", message: "The job request is invalid")
        }
        guard let idempotencyKey = request.header("Idempotency-Key"),
              UUID(uuidString: idempotencyKey) == jobRequest.requestId else {
            return mobileControlError(status: 400, reason: "Bad Request", code: "idempotency-key-mismatch", message: "Idempotency-Key must match requestId")
        }

        if mobileControlChecks.contains(where: { $0.requestId == jobRequest.requestId }) {
            return mobileControlError(status: 409, reason: "Conflict", code: "request-id-conflict", message: "That request ID was already used for an update check")
        }

        if let existing = mobileControlJobs.first(where: { $0.requestId == jobRequest.requestId }) {
            guard existing.action == jobRequest.action,
                  existing.targetHostIds == jobRequest.targetHostIds else {
                await ActivityLogger.shared.append(
                    event: "mobile-control-job-rejected",
                    detail: "request=conflicting-replay"
                )
                return mobileControlError(status: 409, reason: "Conflict", code: "request-id-conflict", message: "That request ID was already used with a different operation")
            }
            return mobileControlJSONResponse(mobileControlJobSnapshot(existing), status: 200, reason: "OK")
        }

        guard mobileControlJobJournalAvailable else {
            return mobileControlError(status: 503, reason: "Service Unavailable", code: "job-journal-unavailable", message: "The request journal is unavailable; no operation was started")
        }
        guard mobileControlActiveJobID == nil,
              !isRefreshing,
              !isValidatingRoutes,
              refreshingHostIDs.isEmpty,
              !isAnyUpdateOperationRunning,
              !isCheckingCodexRelease,
              !isCheckingCodexDesktopAppRelease else {
            return mobileControlError(status: 409, reason: "Conflict", code: "controller-busy", message: "Another fleet operation is already running")
        }

        let targetResult = mobileControlTargets(for: jobRequest)
        guard case let .success(targets) = targetResult else {
            let detail: String
            if case let .failure(error) = targetResult { detail = error.localizedDescription } else { detail = "Targets are not eligible" }
            await ActivityLogger.shared.append(
                event: "mobile-control-job-rejected",
                detail: "action=\(jobRequest.action.rawValue); targets=\(jobRequest.targetHostIds.count)"
            )
            return mobileControlError(status: 422, reason: "Unprocessable Content", code: "targets-not-eligible", message: detail)
        }

        let job = MobileControlJob(
            requestId: jobRequest.requestId,
            action: jobRequest.action,
            targetHostIds: targets.map(\.id),
            progress: targets.map {
                MobileControlHostProgress(hostId: $0.id, phase: "queued", detail: "Waiting")
            }
        )
        var updatedJobs = mobileControlJobs
        updatedJobs.insert(job, at: 0)
        do {
            try MobileControlJobStore.saveDurably(updatedJobs)
        } catch {
            markMobileControlJournalUnavailable()
            await ActivityLogger.shared.append(
                event: "mobile-control-job-rejected",
                detail: "action=\(job.action.rawValue); reason=journal-write-failed"
            )
            return mobileControlError(status: 503, reason: "Service Unavailable", code: "job-journal-unavailable", message: "The request journal could not be saved; no operation was started")
        }
        mobileControlJobs = updatedJobs
        mobileControlActiveJobID = job.id
        await ActivityLogger.shared.append(
            event: "mobile-control-job-accepted",
            detail: "job=\(job.id.uuidString); action=\(job.action.rawValue); targets=\(job.total); device=\(MobileFeedSanitizer.redact(credential.deviceName))"
        )
        Task { @MainActor [weak self] in
            await self?.runMobileControlJob(job.id, targets: targets)
        }
        return mobileControlJSONResponse(job, status: 202, reason: "Accepted")
    }

    private func handleMobileControlCheckCreation(
        _ request: MobileControlHTTPRequest,
        credential: MobileControlPairedCredential
    ) async -> MobileControlHTTPResponse {
        guard mobileControlRequestHasJSONContentType(request) else {
            return mobileControlError(status: 415, reason: "Unsupported Media Type", code: "json-required", message: "Content-Type must be application/json")
        }
        guard let checkRequest = try? mobileControlJSONDecoder().decode(
            MobileControlCheckRequest.self,
            from: request.body
        ) else {
            return mobileControlError(status: 400, reason: "Bad Request", code: "invalid-check-request", message: "The update check request is invalid")
        }
        guard MobileControlCheckPolicy.idempotencyKeyMatches(
            requestId: checkRequest.requestId,
            header: request.header("Idempotency-Key")
        ) else {
            return mobileControlError(status: 400, reason: "Bad Request", code: "idempotency-key-mismatch", message: "Idempotency-Key must match requestId")
        }

        if mobileControlJobs.contains(where: { $0.requestId == checkRequest.requestId }) {
            return mobileControlError(status: 409, reason: "Conflict", code: "request-id-conflict", message: "That request ID was already used for a maintenance job")
        }

        let existing = mobileControlChecks.first(where: { $0.requestId == checkRequest.requestId })
        guard existing != nil || mobileControlCheckJournalAvailable else {
            return mobileControlError(status: 503, reason: "Service Unavailable", code: "check-journal-unavailable", message: "The update-check journal is unavailable; no check was started")
        }
        let controllerBusy = mobileControlActiveJobID != nil
            || mobileControlActiveCheckID != nil
            || isLocalUpdateAuditRunning
            || isRefreshing
            || isValidatingRoutes
            || !refreshingHostIDs.isEmpty
            || isAnyUpdateOperationRunningExceptMobileControl
            || isCheckingCodexRelease
            || isCheckingCodexDesktopAppRelease
        switch MobileControlCheckPolicy.acceptance(
            hasExistingRequest: existing != nil,
            controllerBusy: controllerBusy
        ) {
        case .replay:
            guard let existing else {
                return mobileControlError(status: 500, reason: "Internal Server Error", code: "check-state-invalid", message: "The update check state is unavailable")
            }
            return mobileControlJSONResponse(mobileControlCheckSnapshot(existing), status: 200, reason: "OK")
        case .busy:
            return mobileControlError(status: 409, reason: "Conflict", code: "controller-busy", message: "Another fleet operation is already running")
        case .accept:
            break
        }

        let check = MobileControlCheck(
            requestId: checkRequest.requestId,
            completed: 0,
            total: MobileControlCheckProgressPlan.total,
            progress: MobileControlCheckProgressPlan.initialItems()
        )
        var updatedChecks = mobileControlChecks
        updatedChecks.insert(check, at: 0)
        updatedChecks = MobileControlCheckRetention.retained(updatedChecks)
        do {
            try MobileControlCheckStore.saveDurably(updatedChecks)
        } catch {
            markMobileControlCheckJournalUnavailable()
            return mobileControlError(status: 503, reason: "Service Unavailable", code: "check-journal-unavailable", message: "The update-check journal could not be saved; no check was started")
        }
        mobileControlChecks = updatedChecks
        mobileControlActiveCheckID = check.id
        await ActivityLogger.shared.append(
            event: "mobile-control-check-accepted",
            detail: "check=\(check.id.uuidString); device=\(MobileFeedSanitizer.redact(credential.deviceName))"
        )
        Task { @MainActor [weak self] in
            await self?.runMobileControlCheck(check.id)
        }
        return mobileControlJSONResponse(check, status: 202, reason: "Accepted")
    }

    private func runMobileControlCheck(_ checkID: UUID) async {
        guard mobileControlActiveCheckID == checkID else { return }
        pollTask?.cancel()
        pollTask = nil
        let checkStartedAt = Date()
        guard updateMobileControlCheck(
            checkID,
            state: .running,
            phase: "fleet",
            detail: "Refreshing installed versions and release feeds",
            stepState: "running",
            startedAt: checkStartedAt
        ) else {
            abandonMobileControlCheck(checkID)
            return
        }

        let auditCompletion = await runReadOnlyUpdateAudit(
            startedAt: checkStartedAt,
            mobileControlCheckID: checkID,
            progress: { [weak self] stepID, stepState, detail in
                guard let self, self.mobileControlActiveCheckID == checkID else { return false }
                return self.updateMobileControlCheck(
                    checkID,
                    state: .running,
                    phase: stepID,
                    detail: detail,
                    stepState: stepState
                )
            }
        )
        guard let completion = auditCompletion else {
            abandonMobileControlCheck(checkID)
            return
        }
        guard mobileControlActiveCheckID == checkID else { return }
        finishMobileControlCheck(checkID, state: completion.state, detail: completion.detail)
    }

    private func runReadOnlyUpdateAudit(
        startedAt: Date,
        mobileControlCheckID: UUID?,
        progress: (_ stepID: String, _ state: String, _ detail: String) -> Bool
    ) async -> MobileControlCheckCompletion? {
        pollTask?.cancel()
        pollTask = nil
        guard progress("fleet", "running", "Refreshing installed versions and release feeds") else {
            return nil
        }

        let refreshed = await refreshAll(
            forceReleaseChecks: true,
            mobileControlCheckID: mobileControlCheckID,
            publishFeed: false
        )
        guard refreshed else {
            guard progress("fleet", "failed", "The fresh fleet probe could not start"),
                  progress("linux", "failed", "Not run because the fleet probe failed"),
                  progress("publishing", "failed", "No fresh result was available to publish") else {
                return nil
            }
            return MobileControlCheckCompletion(
                successfulSources: 0,
                failedSources: max(
                    1,
                    visibleHosts.count
                        + linuxUpdateHosts.count
                        + codexDesktopAppHosts.filter { $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true }.count
                        + 1
                        + (macOSCodexDesktopAppHosts.isEmpty ? 0 : 1)
                ),
                feedPublished: false
            )
        }

        let freshHostCount = visibleHosts.filter { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            return MobileControlCheckFreshness.hostSucceeded(
                state: snapshot.state,
                checkedAt: snapshot.checkedAt,
                checkStartedAt: startedAt
            )
        }.count
        let fleetFailureCount = max(0, visibleHosts.count - freshHostCount)
        var releaseResults = [
            MobileControlCheckFreshness.releaseSucceeded(
                failed: codexReleaseCheckFailed,
                checkedAt: codexReleaseCheckedAt,
                checkStartedAt: startedAt
            )
        ]
        if !macOSCodexDesktopAppHosts.isEmpty {
            releaseResults.append(MobileControlCheckFreshness.releaseSucceeded(
                failed: codexDesktopAppReleaseCheckFailed,
                checkedAt: codexDesktopAppReleaseCheckedAt,
                checkStartedAt: startedAt
            ))
        }
        let releaseSuccessCount = releaseResults.filter { $0 }.count
        let releaseFailureCount = releaseResults.count - releaseSuccessCount
        let fleetSuccessCount = freshHostCount + releaseSuccessCount
        let combinedFleetFailures = fleetFailureCount + releaseFailureCount
        guard progress(
            "fleet",
            readOnlyUpdateAuditStepState(successful: fleetSuccessCount, failed: combinedFleetFailures),
            combinedFleetFailures == 0
                ? "Installed versions and release feeds are fresh"
                : "\(combinedFleetFailures) installed-version or release source\(combinedFleetFailures == 1 ? "" : "s") unavailable"
        ) else { return nil }

        guard progress("linux", "running", "Refreshing Linux package metadata") else { return nil }
        await checkLinuxUpdates(mobileControlCheckID: mobileControlCheckID)
        let desktopOutcomes = await refreshLinuxCodexDesktopAppReleaseChecksAfterLinuxMetadata(
            startedAt: startedAt
        )

        let linuxTargets = linuxUpdateHosts
        let linuxSuccessCount = linuxTargets.filter { host in
            let snapshot = linuxUpdateSnapshots[host.id]
            return MobileControlCheckFreshness.linuxSucceeded(
                state: snapshot?.state,
                checkedAt: snapshot?.checkedAt,
                checkStartedAt: startedAt
            )
        }.count
        let linuxFailureCount = max(0, linuxTargets.count - linuxSuccessCount)
        let desktopTargetCount = codexDesktopAppHosts.filter {
            $0.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true
        }.count
        let desktopSuccessCount = desktopOutcomes.values.filter {
            $0.succeeded && $0.checkedAt >= startedAt
        }.count
        let desktopFailureCount = max(0, desktopTargetCount - desktopSuccessCount)
        let combinedLinuxSuccessCount = linuxSuccessCount + desktopSuccessCount
        let combinedLinuxFailureCount = linuxFailureCount + desktopFailureCount
        let combinedLinuxTargetCount = linuxTargets.count + desktopTargetCount
        let linuxStepState = combinedLinuxTargetCount == 0
            ? "succeeded"
            : readOnlyUpdateAuditStepState(
                successful: combinedLinuxSuccessCount,
                failed: combinedLinuxFailureCount
            )
        let linuxDetail: String
        if combinedLinuxTargetCount == 0 {
            linuxDetail = "No Linux package or desktop-app sources are configured"
        } else if combinedLinuxFailureCount == 0 {
            linuxDetail = "Linux packages \(linuxSuccessCount)/\(linuxTargets.count) · ChatGPT \(desktopSuccessCount)/\(desktopTargetCount)"
        } else {
            linuxDetail = "Linux packages \(linuxSuccessCount)/\(linuxTargets.count) · ChatGPT \(desktopSuccessCount)/\(desktopTargetCount) · \(combinedLinuxFailureCount) unavailable"
        }
        guard progress("linux", linuxStepState, linuxDetail),
              progress("publishing", "running", "Publishing the refreshed mobile feed") else {
            return nil
        }

        let feedPublished = publishMobileFeed()
        guard progress(
            "publishing",
            feedPublished ? "succeeded" : "failed",
            feedPublished ? "Published fresh update status" : "The fresh mobile feed could not be published"
        ) else { return nil }

        return MobileControlCheckCompletion(
            successfulSources: fleetSuccessCount + combinedLinuxSuccessCount,
            failedSources: combinedFleetFailures + combinedLinuxFailureCount,
            feedPublished: feedPublished
        )
    }

    private func readOnlyUpdateAuditStepState(successful: Int, failed: Int) -> String {
        if failed == 0 { return "succeeded" }
        return successful > 0 ? "partial" : "failed"
    }

    private func applyReadOnlyUpdateAuditProgress(
        to check: inout MobileControlCheck,
        stepID: String,
        state: String,
        detail: String
    ) {
        check.phase = stepID
        check.detail = MobileFeedSanitizer.redact(detail)
        check.progress = MobileControlCheckProgressPlan.updating(
            check.progress,
            stepID: stepID,
            state: state,
            detail: detail
        )
        check.total = MobileControlCheckProgressPlan.total
        check.completed = MobileControlCheckProgressPlan.completedCount(check.progress)
    }

    private func failIncompleteReadOnlyUpdateAuditProgress(
        to check: inout MobileControlCheck,
        detail: String
    ) {
        let items = MobileControlCheckProgressPlan.failingIncomplete(
            check.progress,
            detail: detail
        )
        check.progress = items
        check.total = MobileControlCheckProgressPlan.total
        check.completed = MobileControlCheckProgressPlan.completedCount(items)
    }

    @discardableResult
    private func updateMobileControlCheck(
        _ checkID: UUID,
        state: MobileControlJobState,
        phase: String,
        detail: String,
        stepState: String? = nil,
        startedAt: Date? = nil
    ) -> Bool {
        guard let index = mobileControlChecks.firstIndex(where: { $0.id == checkID }) else { return false }
        mobileControlChecks[index].state = state
        mobileControlChecks[index].phase = phase
        mobileControlChecks[index].detail = MobileFeedSanitizer.redact(detail)
        if let stepState {
            applyReadOnlyUpdateAuditProgress(
                to: &mobileControlChecks[index],
                stepID: phase,
                state: stepState,
                detail: detail
            )
        }
        if let startedAt { mobileControlChecks[index].startedAt = startedAt }
        if !MobileControlCheckStore.save(mobileControlChecks) {
            markMobileControlCheckJournalUnavailable()
            return false
        }
        return true
    }

    private func abandonMobileControlCheck(_ checkID: UUID) {
        guard mobileControlActiveCheckID == checkID else { return }
        if let index = mobileControlChecks.firstIndex(where: { $0.id == checkID }) {
            mobileControlChecks[index].state = .failed
            failIncompleteReadOnlyUpdateAuditProgress(
                to: &mobileControlChecks[index],
                detail: "Update check stopped because its recovery journal became unavailable"
            )
            mobileControlChecks[index].phase = "complete"
            mobileControlChecks[index].detail = "Update check stopped because its recovery journal became unavailable"
            mobileControlChecks[index].finishedAt = Date()
        }
        mobileControlActiveCheckID = nil
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
    }

    private func finishMobileControlCheck(
        _ checkID: UUID,
        state: MobileControlJobState,
        detail: String
    ) {
        guard let index = mobileControlChecks.firstIndex(where: { $0.id == checkID }) else { return }
        mobileControlChecks[index].state = state
        mobileControlChecks[index].phase = "complete"
        mobileControlChecks[index].detail = MobileFeedSanitizer.redact(detail)
        mobileControlChecks[index].finishedAt = Date()
        mobileControlChecks[index].completed = MobileControlCheckProgressPlan.completedCount(
            mobileControlChecks[index].progress
        )
        mobileControlActiveCheckID = nil
        let check = mobileControlChecks[index]
        mobileControlChecks = MobileControlCheckRetention.retained(mobileControlChecks)
        if !MobileControlCheckStore.save(mobileControlChecks) {
            markMobileControlCheckJournalUnavailable()
        }
        Task {
            await ActivityLogger.shared.append(
                event: "mobile-control-check-finished",
                detail: "check=\(check.id.uuidString); state=\(check.state.rawValue)"
            )
        }
        scheduleQueuedRefreshIfNeeded()
        if started { schedulePolling() }
    }

    private func mobileControlCheckSnapshot(_ check: MobileControlCheck) -> MobileControlCheck {
        var sanitized = check
        sanitized.detail = MobileFeedSanitizer.redact(check.detail)
        sanitized.progress = MobileControlCheckProgressPlan.normalized(check.progress)
        sanitized.total = check.total == nil ? nil : MobileControlCheckProgressPlan.total
        sanitized.completed = MobileControlCheckProgressPlan.boundedCompleted(check.completed)
        return sanitized
    }

    private struct MobileControlTargetError: LocalizedError {
        let errorDescription: String?
    }

    private func mobileControlTargets(
        for request: MobileControlJobRequest
    ) -> Result<[FleetHost], MobileControlTargetError> {
        guard MobileControlActionPolicy.acceptsTargetCount(
            action: request.action,
            count: request.targetHostIds.count
        ) else {
            let detail = request.action == .restartLinux
                ? "Choose exactly one Linux machine to restart"
                : "Choose one or more fleet machines"
            return .failure(MobileControlTargetError(errorDescription: detail))
        }
        guard !request.targetHostIds.isEmpty,
              request.targetHostIds.count <= visibleHosts.count,
              Set(request.targetHostIds).count == request.targetHostIds.count else {
            return .failure(MobileControlTargetError(errorDescription: "Choose one or more unique fleet machines"))
        }
        let hostsByID = Dictionary(uniqueKeysWithValues: visibleHosts.map { ($0.id, $0) })
        let targets = request.targetHostIds.compactMap { hostsByID[$0] }
        guard targets.count == request.targetHostIds.count else {
            return .failure(MobileControlTargetError(errorDescription: "One or more machines are not configured"))
        }

        for host in targets {
            let supportsLinuxMaintenance = linuxUpdateHosts.contains(where: { $0.id == host.id })
            let linuxPresentation = linuxUpdatePresentation(for: host)
            let eligible = MobileControlActionPolicy.isEligible(
                action: request.action,
                hostIsOnline: snapshots[host.id]?.state == .online,
                supportsCodexDesktopApp: host.supportsCodexDesktopApp,
                supportsLinuxUpdates: supportsLinuxMaintenance,
                codexCliUpdateAvailable: codexFleetVersionState(for: host) == .updateAvailable,
                codexMacAppUpdateAvailable: codexDesktopAppUpdateAvailableHosts.contains(where: { $0.id == host.id }),
                linuxUpdateAvailable: supportsLinuxMaintenance && linuxPresentation.canUpdate,
                restartRequired: supportsLinuxMaintenance && linuxPresentation.canRestart
            )
            guard eligible else {
                return .failure(MobileControlTargetError(
                    errorDescription: "\(host.displayName) is not currently eligible for \(request.action.rawValue)"
                ))
            }
        }
        return .success(targets)
    }

    private func runMobileControlJob(_ jobID: UUID, targets: [FleetHost]) async {
        guard let index = mobileControlJobs.firstIndex(where: { $0.id == jobID }),
              mobileControlActiveJobID == jobID else { return }
        mobileControlJobs[index].state = .running
        let startedAt = Date()
        mobileControlJobs[index].startedAt = startedAt
        mobileControlJobs[index].progress = targets.map {
            MobileControlHostProgress(hostId: $0.id, phase: "queued", detail: "Waiting")
        }
        if !MobileControlJobStore.save(mobileControlJobs) { markMobileControlJournalUnavailable() }
        let action = mobileControlJobs[index].action

        let monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                self.syncMobileControlJobProgress(jobID)
            }
        }

        switch action {
        case .refreshHosts:
            await refreshHostsFromMobileControl(targets, jobID: jobID, startedAt: startedAt)
        case .codexCLI:
            await performCodexUpdates(on: targets)
        case .codexMacApp:
            await performCodexDesktopAppUpdates(on: targets)
        case .linuxOS:
            await performLinuxUpdates(on: targets)
        case .restartLinux:
            if let target = targets.first {
                await restartLinuxFromMobileControl(on: target, jobID: jobID)
            }
        }

        monitor.cancel()
        _ = await monitor.result
        finishMobileControlJob(jobID)
    }

    private func refreshHostsFromMobileControl(
        _ targets: [FleetHost],
        jobID: UUID,
        startedAt: Date
    ) async {
        pollTask?.cancel()
        pollTask = nil
        let targetIDs = Set(targets.map(\.id))
        let hostsByID = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        let previousSnapshots = snapshots
        var refreshedSnapshots: [String: HostSnapshot] = [:]

        refreshingHostIDs.formUnion(targetIDs)
        defer {
            refreshingHostIDs.subtract(targetIDs)
            scheduleQueuedRefreshIfNeeded()
            if started { schedulePolling() }
        }
        for host in targets {
            updateMobileControlRefreshProgress(
                jobID,
                MobileControlHostProgress(hostId: host.id, phase: "running", detail: "Running fresh health probe")
            )
        }

        await withTaskGroup(of: (String, HostSnapshot).self) { group in
            for host in targets {
                group.addTask {
                    (host.id, await Self.probe(host: host))
                }
            }

            for await (hostID, probedSnapshot) in group {
                guard mobileControlActiveJobID == jobID,
                      let host = hostsByID[hostID] else { continue }
                let snapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
                    probed: probedSnapshot,
                    previous: previousSnapshots[hostID]
                )
                refreshedSnapshots[hostID] = snapshot
                snapshots[hostID] = snapshot
                refreshingHostIDs.remove(hostID)
                await handleTransitions(
                    host: host,
                    previous: previousSnapshots[hostID],
                    current: snapshot,
                    isInitialRefresh: false
                )
                if host.supportsLinuxUpdates,
                   snapshot.state == .online,
                   let rebootRequired = snapshot.linuxRestartRequired {
                    await applyLinuxRestartRequirements([
                        (host.id, rebootRequired, snapshot.checkedAt ?? Date())
                    ])
                }
                await logProbe(hostID: hostID, snapshot: snapshot)
                updateMobileControlRefreshProgress(
                    jobID,
                    MobileControlRefreshProgress.completed(
                        hostId: hostID,
                        state: snapshot.state,
                        checkedAt: snapshot.checkedAt,
                        startedAt: startedAt
                    )
                )
            }
        }

        if !refreshedSnapshots.isEmpty {
            let historyBatch = await MetricHistoryStore.shared.append(snapshots: refreshedSnapshots)
            appendHistoryBatch(historyBatch)
        }
        let feedPublished = refreshedSnapshots.count == targets.count && publishMobileFeed()
        if !feedPublished {
            for host in targets {
                updateMobileControlRefreshProgress(
                    jobID,
                    MobileControlRefreshProgress.publicationFailed(hostId: host.id)
                )
            }
            notice = "Fresh probes completed, but the mobile feed could not be published"
        } else {
            notice = "Rechecked \(targets.count) machine\(targets.count == 1 ? "" : "s") from Android"
        }
    }

    private func updateMobileControlRefreshProgress(
        _ jobID: UUID,
        _ progress: MobileControlHostProgress
    ) {
        guard let jobIndex = mobileControlJobs.firstIndex(where: { $0.id == jobID }),
              mobileControlJobs[jobIndex].action == .refreshHosts,
              let progressIndex = mobileControlJobs[jobIndex].progress.firstIndex(where: {
                  $0.hostId == progress.hostId
              }) else { return }
        mobileControlJobs[jobIndex].progress[progressIndex] = MobileControlProgressMapper.map(
            hostId: progress.hostId,
            phase: progress.phase,
            detail: progress.detail
        )
        mobileControlJobs[jobIndex].completed = mobileControlJobs[jobIndex].progress
            .filter(MobileControlProgressMapper.isTerminal).count
        if !MobileControlJobStore.save(mobileControlJobs) { markMobileControlJournalUnavailable() }
    }

    private func restartLinuxFromMobileControl(on host: FleetHost, jobID: UUID) async {
        linuxRestarts[host.id] = HostLinuxRestartProgress(
            phase: .verifying,
            detail: "Verifying live restart requirement…"
        )
        guard snapshots[host.id]?.state == .online else {
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .offline,
                detail: "Restart not issued — machine is no longer online"
            )
            return
        }

        let routeAlias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias
        let result = await Self.runLinuxRestartRequirementCheck(host: host, routeAlias: routeAlias)
        let outcome = LinuxRestartRequirementParser.outcome(from: result)
        let checkedAt = Date()

        switch MobileControlLinuxRestartPreflight.decision(for: outcome.status) {
        case .proceed:
            await applyLinuxRestartRequirements([(host.id, true, checkedAt)])
            guard snapshots[host.id]?.state == .online else {
                linuxRestarts[host.id] = HostLinuxRestartProgress(
                    phase: .offline,
                    detail: "Restart not issued — machine went offline during verification"
                )
                return
            }
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .issuing,
                detail: "Live requirement verified · preparing confirmed restart…"
            )
            syncMobileControlJobProgress(jobID)
            guard mobileControlJobJournalAvailable else {
                linuxRestarts[host.id] = HostLinuxRestartProgress(
                    phase: .failed,
                    detail: "Restart not issued — request journal is unavailable"
                )
                return
            }
            await restartLinux(on: host, mobileControlJobID: jobID)
        case .skipNoLongerRequired:
            await applyLinuxRestartRequirements([(host.id, false, checkedAt)])
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .succeeded,
                detail: "Restart skipped — live check confirms it is no longer required"
            )
        case .failOffline:
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .offline,
                detail: "Restart not issued — machine is offline"
            )
        case .failVerification:
            linuxRestarts[host.id] = HostLinuxRestartProgress(
                phase: .failed,
                detail: "Restart not issued — \(outcome.detail)"
            )
        }
    }

    private func syncMobileControlJobProgress(_ jobID: UUID) {
        guard let index = mobileControlJobs.firstIndex(where: { $0.id == jobID }) else { return }
        let job = mobileControlJobs[index]
        guard !job.state.isTerminal else { return }
        let progress = job.targetHostIds.map { hostID -> MobileControlHostProgress in
            switch job.action {
            case .refreshHosts:
                let value = job.progress.first(where: { $0.hostId == hostID })
                return MobileControlProgressMapper.map(
                    hostId: hostID,
                    phase: value?.phase,
                    detail: value?.detail
                )
            case .codexCLI:
                let value = codexUpdates[hostID]
                return MobileControlProgressMapper.map(hostId: hostID, phase: value?.phase.rawValue, detail: value?.detail)
            case .codexMacApp:
                let value = codexDesktopAppUpdates[hostID]
                return MobileControlProgressMapper.map(hostId: hostID, phase: value?.phase.rawValue, detail: value?.detail)
            case .linuxOS:
                let value = linuxUpdates[hostID]
                return MobileControlProgressMapper.map(hostId: hostID, phase: value?.phase.rawValue, detail: value?.detail)
            case .restartLinux:
                let value = linuxRestarts[hostID]
                return MobileControlProgressMapper.map(hostId: hostID, phase: value?.phase.rawValue, detail: value?.detail)
            }
        }
        let completed = progress.filter(MobileControlProgressMapper.isTerminal).count
        guard progress != mobileControlJobs[index].progress
                || completed != mobileControlJobs[index].completed else { return }
        mobileControlJobs[index].progress = progress
        mobileControlJobs[index].completed = completed
        if !MobileControlJobStore.save(mobileControlJobs) { markMobileControlJournalUnavailable() }
    }

    private func finishMobileControlJob(_ jobID: UUID) {
        syncMobileControlJobProgress(jobID)
        guard let index = mobileControlJobs.firstIndex(where: { $0.id == jobID }) else { return }
        var job = mobileControlJobs[index]
        job.progress = job.progress.map { value in
            guard MobileControlProgressMapper.isTerminal(value) else {
                return MobileControlHostProgress(
                    hostId: value.hostId,
                    phase: "failed",
                    detail: "Operation did not complete"
                )
            }
            return value
        }
        let succeeded = job.progress.filter { $0.phase == "succeeded" }.count
        job.completed = job.total
        job.finishedAt = Date()
        if succeeded == job.total {
            job.state = .succeeded
        } else if succeeded > 0 {
            job.state = .partial
        } else {
            job.state = .failed
        }
        mobileControlJobs[index] = job
        mobileControlActiveJobID = nil
        scheduleQueuedRefreshIfNeeded()
        if !MobileControlJobStore.save(mobileControlJobs) { markMobileControlJournalUnavailable() }
        Task {
            await ActivityLogger.shared.append(
                event: "mobile-control-job-finished",
                detail: "job=\(job.id.uuidString); state=\(job.state.rawValue); completed=\(job.completed)"
            )
        }
    }

    private func mobileControlJobSnapshot(_ job: MobileControlJob) -> MobileControlJob {
        if job.id == mobileControlActiveJobID {
            syncMobileControlJobProgress(job.id)
            return mobileControlJobs.first(where: { $0.id == job.id }) ?? job
        }
        var sanitized = job
        sanitized.progress = job.progress.map {
            MobileControlHostProgress(
                hostId: $0.hostId,
                phase: $0.phase,
                detail: MobileFeedSanitizer.redact($0.detail)
            )
        }
        return sanitized
    }

    private func mobileControlStatus() -> MobileControlStatus {
        if let mobileControlActiveJobID { syncMobileControlJobProgress(mobileControlActiveJobID) }
        let cliAvailable = Set(codexUpdateAvailableHosts.map(\.id))
        let appAvailable = Set(codexDesktopAppUpdateAvailableHosts.map(\.id))
        let linuxAvailable = Set(linuxUpdateAvailableHosts.map(\.id))
        let linuxMaintenanceHosts = Set(linuxUpdateHosts.map(\.id))
        let capabilities = visibleHosts.map { host -> MobileControlHostCapability in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            let supportsLinuxMaintenance = linuxMaintenanceHosts.contains(host.id)
            let linuxUpdateAvailable = supportsLinuxMaintenance && linuxAvailable.contains(host.id)
            let restartRequired = supportsLinuxMaintenance
                && linuxUpdatePresentation(for: host).canRestart
            let desktopAppPlatform = snapshot.codexDesktopAppPlatform ?? host.codexDesktopAppPlatform
            let desktopAppProvider = snapshot.codexDesktopAppUpdateProvider
            let desktopAppAvailableVersion = CodexDesktopAppReleaseChecker.availableVersion(
                for: host,
                snapshot: snapshot,
                latestRelease: codexDesktopAppReleaseCheckFailed ? nil : latestCodexDesktopAppRelease
            )
            let actions = MobileControlAction.allCases.filter {
                MobileControlActionPolicy.isSupported(
                    action: $0,
                    hostIsOnline: snapshot.state == .online,
                    supportsCodexDesktopApp: host.supportsCodexDesktopApp,
                    supportsLinuxUpdates: supportsLinuxMaintenance
                )
            }
            return MobileControlHostCapability(
                hostId: host.id,
                hostName: feedDisplayName(for: host),
                state: snapshot.state.rawValue,
                actions: actions,
                codexCliUpdateAvailable: cliAvailable.contains(host.id),
                codexMacAppUpdateAvailable: appAvailable.contains(host.id),
                linuxUpdateAvailable: linuxUpdateAvailable,
                restartRequired: restartRequired,
                linuxCheckedAt: supportsLinuxMaintenance ? linuxUpdateSnapshots[host.id]?.checkedAt : nil,
                codexDesktopAppPlatform: desktopAppPlatform?.rawValue,
                codexDesktopAppProvider: desktopAppProvider?.rawValue,
                codexDesktopAppVersion: snapshot.codexDesktopAppVersion,
                codexDesktopAppAvailableVersion: desktopAppAvailableVersion,
                codexDesktopAppUpdateAvailable: codexDesktopAppUpdateAvailability(for: host),
                codexDesktopAppState: codexDesktopAppStateWireValue(for: host),
                codexDesktopAppCheckedAt: snapshot.codexDesktopAppReleaseCheckedAt
            )
        }
        let recentJobs = Array(mobileControlJobs.sorted { $0.createdAt > $1.createdAt }.prefix(20)).map(mobileControlJobSnapshot)
        let desktopCheckDates = codexDesktopAppHosts.compactMap {
            snapshots[$0.id]?.codexDesktopAppReleaseCheckedAt
        }
        let genericDesktopAppCheckedAt = desktopCheckDates.count == codexDesktopAppHosts.count
            ? desktopCheckDates.min()
            : nil
        let genericDesktopAppCheckFailed = (!macOSCodexDesktopAppHosts.isEmpty && codexDesktopAppReleaseCheckFailed)
            || codexDesktopAppReleaseSummary.offlineCount > 0
            || codexDesktopAppReleaseSummary.unavailableCount > 0
        let configuredMacRelease = macOSCodexDesktopAppHosts.isEmpty ? nil : latestCodexDesktopAppRelease
        let configuredMacCheckedAt = macOSCodexDesktopAppHosts.isEmpty ? nil : codexDesktopAppReleaseCheckedAt
        return MobileControlStatus(
            controllerId: mobileControlControllerID,
            controllerName: FleetObserver.currentDisplayName,
            appVersion: FleetlightVersion.currentDisplayLabel,
            commandAuthorityEnabled: mobileControlCommandAuthorityEnabled,
            jobJournalAvailable: mobileControlJobJournalAvailable,
            pairedDeviceCount: mobileControlPairedDeviceCount,
            busy: isAnyUpdateOperationRunning
                || isRefreshing
                || isValidatingRoutes
                || !refreshingHostIDs.isEmpty,
            activeJobId: mobileControlActiveJobID,
            checkingUpdates: mobileControlActiveCheckID != nil,
            activeCheckId: mobileControlActiveCheckID,
            latestCodexCliVersion: latestCodexVersion,
            codexCliCheckedAt: codexReleaseCheckedAt,
            codexCliCheckFailed: codexReleaseCheckFailed,
            latestCodexMacAppVersion: configuredMacRelease?.version,
            latestCodexMacAppBuild: configuredMacRelease?.build,
            codexMacAppCheckedAt: configuredMacCheckedAt,
            codexMacAppCheckFailed: !macOSCodexDesktopAppHosts.isEmpty && codexDesktopAppReleaseCheckFailed,
            latestCodexDesktopAppVersion: configuredMacRelease?.version,
            latestCodexDesktopAppBuild: configuredMacRelease?.build,
            codexDesktopAppCheckedAt: genericDesktopAppCheckedAt,
            codexDesktopAppCheckFailed: genericDesktopAppCheckFailed,
            capabilities: capabilities,
            recentJobs: recentJobs
        )
    }

    private var mobileControlControllerID: String {
        FleetObserver.currentDisplayName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
    }

    private func markMobileControlJournalUnavailable() {
        guard mobileControlJobJournalAvailable else { return }
        mobileControlJobJournalAvailable = false
        mobileControlCommandAuthorityEnabled = false
        UserDefaults.standard.set(false, forKey: "mobileControlCommandAuthorityEnabled")
        clearMobileControlPairingChallenge()
        notice = "Mobile control request journal is unavailable; new jobs are disabled"
        Task {
            await ActivityLogger.shared.append(
                event: "mobile-control-journal-failed",
                detail: "New mobile jobs disabled"
            )
        }
    }

    private func markMobileControlCheckJournalUnavailable() {
        guard mobileControlCheckJournalAvailable else { return }
        mobileControlCheckJournalAvailable = false
        notice = "Mobile update-check history is unavailable; new remote checks are disabled"
        Task {
            await ActivityLogger.shared.append(
                event: "mobile-control-check-journal-failed",
                detail: "New mobile update checks disabled"
            )
        }
    }

    private func authenticatedMobileControlCredential(
        for request: MobileControlHTTPRequest
    ) -> MobileControlPairedCredential? {
        guard let login = normalizedTailscaleLogin(request.header("Tailscale-User-Login")),
              let credential = MobileControlCredentialStore.shared.authenticate(
                authorizationHeader: request.header("Authorization")
              ),
              credential.tailscaleLogin.caseInsensitiveCompare(login) == .orderedSame else { return nil }
        return credential
    }

    private func normalizedTailscaleLogin(_ value: String?) -> String? {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty,
              normalized.utf8.count <= 320,
              !normalized.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return normalized
    }

    private func normalizedMobileControlDeviceName(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              normalized.utf8.count <= 80,
              !normalized.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return normalized
    }

    private func isValidMobileControlDeviceID(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 128 else { return false }
        return value.range(of: #"^[A-Za-z0-9._:-]+$"#, options: .regularExpression) != nil
    }

    private func mobileControlRequestHasJSONContentType(_ request: MobileControlHTTPRequest) -> Bool {
        request.header("Content-Type")?
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "application/json"
    }

    private func mobileControlCanonicalPath(_ rawPath: String) -> String? {
        guard !rawPath.contains("?") else { return nil }
        let path = rawPath
        if path == "/control/v1" || path.hasPrefix("/control/v1/") { return path }
        if path == "/fleetlight/control/v1" { return "/control/v1" }
        if path.hasPrefix("/fleetlight/control/v1/") {
            return String(path.dropFirst("/fleetlight".count))
        }
        return nil
    }

    private func mobileControlJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private func mobileControlJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func mobileControlJSONResponse<Value: Encodable>(
        _ value: Value,
        status: Int,
        reason: String
    ) -> MobileControlHTTPResponse {
        guard let data = try? mobileControlJSONEncoder().encode(value) else {
            return MobileControlHTTPResponse(
                statusCode: 500,
                reason: "Internal Server Error",
                body: Data(#"{"schemaVersion":1,"error":{"code":"encoding-failed","message":"Response encoding failed"}}"#.utf8)
            )
        }
        return MobileControlHTTPResponse(statusCode: status, reason: reason, body: data)
    }

    private func mobileControlError(
        status: Int,
        reason: String,
        code: String,
        message: String
    ) -> MobileControlHTTPResponse {
        mobileControlJSONResponse(
            MobileControlAPIErrorBody(code: code, message: MobileFeedSanitizer.redact(message)),
            status: status,
            reason: reason
        )
    }

    private func codexUpdateSummary(
        succeeded: Int,
        offline: Int,
        failed: Int,
        notAttempted: Int
    ) -> String {
        var parts = ["\(succeeded) verified"]
        if offline > 0 { parts.append("\(offline) offline") }
        if failed > 0 { parts.append("\(failed) failed") }
        if notAttempted > 0 { parts.append("\(notAttempted) not attempted") }
        return "Codex update: " + parts.joined(separator: " · ")
    }

    func setRefreshInterval(_ interval: TimeInterval) {
        guard [30.0, 60.0, 120.0, 300.0].contains(interval) else { return }
        refreshInterval = interval
        UserDefaults.standard.set(interval, forKey: "refreshInterval")
        notice = "Refresh interval set to \(refreshIntervalLabel)"
        if started { schedulePolling() }
    }

    var canModifyMachineConfiguration: Bool {
        !isRefreshing
            && refreshingHostIDs.isEmpty
            && !isValidatingRoutes
            && !isAnyUpdateOperationRunning
    }

    func configuredHost(id: String) -> FleetHost? {
        fleetConfiguration.hosts.first { $0.id == id }
    }

    @discardableResult
    func addMachine(_ host: FleetHost) -> String? {
        if let failure = followedFleetDefinitionEditFailure() { return failure }
        guard !retiredMachineIDs.contains(host.id) else {
            return machineConfigurationFailure(
                "Machine ID \(host.id) belongs to retained history from a removed machine. Choose a new stable ID."
            )
        }
        guard fleetConfiguration.hosts.allSatisfy({ $0.id != host.id }) else {
            return machineConfigurationFailure("A machine with ID \(host.id) already exists")
        }
        let updated = FleetConfiguration(
            version: fleetConfiguration.version,
            hosts: fleetConfiguration.hosts + [host],
            primaryObserverID: fleetConfiguration.primaryObserverID
        )
        return saveAndApplyFleetConfiguration(
            updated,
            successNotice: "Added \(host.displayName)"
        )
    }

    @discardableResult
    func updateMachine(_ host: FleetHost) -> String? {
        if let failure = followedFleetDefinitionEditFailure() { return failure }
        guard let index = fleetConfiguration.hosts.firstIndex(where: { $0.id == host.id }) else {
            return machineConfigurationFailure("Machine \(host.id) is no longer configured")
        }
        guard hosts.first(where: { $0.id == host.id })?.isLocal != true else {
            return machineConfigurationFailure("This observer’s local machine configuration is protected")
        }
        var configuredHosts = fleetConfiguration.hosts
        configuredHosts[index] = host
        let updated = FleetConfiguration(
            version: fleetConfiguration.version,
            hosts: configuredHosts,
            primaryObserverID: fleetConfiguration.primaryObserverID
        )
        return saveAndApplyFleetConfiguration(
            updated,
            successNotice: "Updated \(host.displayName)"
        )
    }

    @discardableResult
    func removeMachine(id: String) -> String? {
        if let failure = followedFleetDefinitionEditFailure() { return failure }
        guard let configured = configuredHost(id: id) else {
            return machineConfigurationFailure("Machine \(id) is no longer configured")
        }
        if hosts.first(where: { $0.id == id })?.isLocal == true {
            return machineConfigurationFailure("The Mac running Fleetlight cannot remove itself")
        }
        let updated = FleetConfiguration(
            version: fleetConfiguration.version,
            hosts: fleetConfiguration.hosts.filter { $0.id != id },
            primaryObserverID: fleetConfiguration.primaryObserverID
        )
        let result = saveAndApplyFleetConfiguration(
            updated,
            successNotice: "Removed \(configured.displayName)"
        )
        if result == nil {
            retiredMachineIDs.insert(id)
            UserDefaults.standard.set(Array(retiredMachineIDs).sorted(), forKey: "retiredMachineIDs")
        }
        return result
    }

    /// Whether the dashboard sidebar lets machines be dragged into a new order. A Mac that follows
    /// a primary observer takes its order from the primary's fleet.json, so it cannot.
    var canReorderMachines: Bool { followedPrimaryObserver == nil }

    /// Puts one machine just before or just after another and saves the order in fleet.json, as
    /// the Linux app does when a computer is dragged in its sidebar. Only the order changes, so
    /// unlike other machine edits this does not wait for a refresh and nothing is checked again.
    @discardableResult
    func moveMachine(id: String, beside target: String, after: Bool) -> String? {
        guard id != target else { return nil }
        if let failure = followedFleetDefinitionEditFailure() { return failure }
        guard let updated = fleetConfiguration.movingHost(id: id, beside: target, after: after) else {
            return machineConfigurationFailure("That machine is no longer configured")
        }
        guard updated != fleetConfiguration else { return nil }
        do {
            try FleetConfigurationStore.save(updated)
        } catch {
            return machineConfigurationFailure("The new machine order was not saved: \(error.localizedDescription)")
        }
        fleetConfiguration = updated
        let position = Dictionary(uniqueKeysWithValues: updated.hosts.enumerated().map { ($1.id, $0) })
        hosts.sort { (position[$0.id] ?? Int.max) < (position[$1.id] ?? Int.max) }
        _ = publishMobileFeed()
        Task {
            await ActivityLogger.shared.append(
                event: "fleet-machine-moved",
                host: id,
                detail: "\(after ? "after" : "before") \(target)"
            )
        }
        return nil
    }

    /// ⌥↑ and ⌥↓ on a machine's page move it one place among the machines the sidebar shows.
    @discardableResult
    func shiftMachine(id: String, by step: Int) -> String? {
        let shown = visibleHosts
        guard let index = shown.firstIndex(where: { $0.id == id }),
              shown.indices.contains(index + step) else { return nil }
        return moveMachine(id: id, beside: shown[index + step].id, after: step > 0)
    }

    @discardableResult
    func reloadFleetConfiguration() -> String? {
        guard canModifyMachineConfiguration else {
            return machineConfigurationFailure(
                "Wait for the current refresh, update, or mobile operation before reloading machines"
            )
        }
        do {
            let configuration = try FleetConfigurationStore.load()
            let reusedIDs = Set(configuration.hosts.map(\.id)).intersection(retiredMachineIDs)
            guard reusedIDs.isEmpty else {
                return machineConfigurationFailure(
                    "fleet.json reuses retired machine IDs with retained history: \(reusedIDs.sorted().joined(separator: ", "))"
                )
            }
            applyFleetConfiguration(
                configuration,
                successNotice: "Reloaded \(configuration.hosts.count) machines from fleet.json"
            )
            return nil
        } catch {
            return machineConfigurationFailure("fleet.json was not reloaded: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func saveFleetConfiguration() -> String? {
        if let failure = followedFleetDefinitionEditFailure() { return failure }
        return saveAndApplyFleetConfiguration(
            fleetConfiguration,
            successNotice: "Saved fleet.json"
        )
    }

    func openFleetConfiguration() {
        do {
            NSWorkspace.shared.open(try FleetConfigurationStore.ensureConfigurationExists())
        } catch {
            notice = "Could not open fleet.json: \(error.localizedDescription)"
        }
    }

    private func saveAndApplyFleetConfiguration(
        _ configuration: FleetConfiguration,
        successNotice: String
    ) -> String? {
        guard canModifyMachineConfiguration else {
            return machineConfigurationFailure(
                "Wait for the current refresh, update, or mobile operation before changing machines"
            )
        }
        let reusedIDs = Set(configuration.hosts.map(\.id)).intersection(retiredMachineIDs)
        guard reusedIDs.isEmpty else {
            return machineConfigurationFailure(
                "Retired machine IDs cannot be reused while their history is retained: \(reusedIDs.sorted().joined(separator: ", "))"
            )
        }
        do {
            try FleetConfigurationStore.save(configuration)
            applyFleetConfiguration(configuration, successNotice: successNotice)
            return nil
        } catch {
            return machineConfigurationFailure(error.localizedDescription)
        }
    }

    private func machineConfigurationFailure(_ detail: String) -> String {
        notice = detail
        return detail
    }

    private func applyFleetConfiguration(
        _ configuration: FleetConfiguration,
        successNotice: String
    ) {
        let previousConfiguration = fleetConfiguration
        let previousSnapshots = snapshots
        let previousByID = Dictionary(uniqueKeysWithValues: previousConfiguration.hosts.map { ($0.id, $0) })
        let configuredByID = Dictionary(uniqueKeysWithValues: configuration.hosts.map { ($0.id, $0) })
        let activeHostIDs = Set(configuration.hosts.map(\.id))
        let removedHostIDs = Set(previousConfiguration.hosts.map(\.id)).subtracting(activeHostIDs)
        let changedHostIDs = Set(configuration.hosts.compactMap { host in
            previousByID[host.id] == host ? nil : host.id
        })
        let aliasesToRetire = Set(previousConfiguration.hosts.flatMap { oldHost -> [String] in
            guard configuredByID[oldHost.id] == nil
                    || configuredByID[oldHost.id]?.routes != oldHost.routes else { return [] }
            return oldHost.routes.map(\.alias)
        })

        fleetConfiguration = configuration
        hosts = FleetHost.resolvingLocalHost(in: configuration.hosts)
        snapshots = Dictionary(uniqueKeysWithValues: hosts.map { host in
            let snapshot = changedHostIDs.contains(host.id)
                ? HostSnapshot()
                : (previousSnapshots[host.id] ?? HostSnapshot())
            return (host.id, snapshot)
        })

        hiddenHostIDs.formIntersection(activeHostIDs)
        pinnedHostIDs.formIntersection(activeHostIDs)
        UserDefaults.standard.set(Array(hiddenHostIDs).sorted(), forKey: "hiddenHostIDs")
        UserDefaults.standard.set(Array(pinnedHostIDs).sorted(), forKey: "pinnedHostIDs")

        refreshingHostIDs.formIntersection(activeHostIDs)
        routeTests = routeTests.filter { activeHostIDs.contains($0.key) }
        failureCounts = failureCounts.filter { activeHostIDs.contains($0.key) }
        alertHold.forget(keeping: activeHostIDs)
        settlingProblems = settlingProblems.filter { activeHostIDs.contains($0.key) }
        lastOnlineSnapshots = lastOnlineSnapshots.filter { activeHostIDs.contains($0.key) }
        performanceFailureCounts = performanceFailureCounts.filter { activeHostIDs.contains($0.key) }
        observerStatusOutcomes = observerStatusOutcomes.filter { activeHostIDs.contains($0.key) }
        codexUpdates = codexUpdates.filter { activeHostIDs.contains($0.key) }
        codexDesktopAppUpdates = codexDesktopAppUpdates.filter { activeHostIDs.contains($0.key) }
        linuxUpdates = linuxUpdates.filter { activeHostIDs.contains($0.key) }
        linuxRestarts = linuxRestarts.filter { activeHostIDs.contains($0.key) }
        macUpdateStages = macUpdateStages.filter { activeHostIDs.contains($0.key) && !changedHostIDs.contains($0.key) }
        macSoftwareUpdates = macSoftwareUpdates.filter { activeHostIDs.contains($0.key) && !changedHostIDs.contains($0.key) }
        linuxUpdateSnapshots = linuxUpdateSnapshots.filter { activeHostIDs.contains($0.key) }
        LinuxUpdateStore.saveSnapshots(linuxUpdateSnapshots)

        activeIncidentState = ActiveIncidentState(
            events: incidents.filter { activeHostIDs.contains($0.hostID) }
        )
        activeIncidents = activeIncidentState.activeEvents

        if let batch = codexUpdateBatch,
           !removedHostIDs.isDisjoint(with: Set(batch.targetHostIDs)) {
            codexUpdateBatch = nil
            codexUpdates = [:]
            codexUpdateCompletedCount = 0
            codexUpdateTotalCount = 0
            CodexUpdateBatchStore.clear()
        }
        if let batch = linuxUpdateBatch,
           !removedHostIDs.isDisjoint(with: Set(batch.targetHostIDs)) {
            linuxUpdateBatch = nil
            linuxUpdates = [:]
            linuxUpdateCompletedCount = 0
            linuxUpdateTotalCount = 0
            LinuxUpdateStore.clearBatch()
        }

        lastFreshSSHValidationAt = .distantPast
        lastObserverConsistencyDetail = nil
        observerStatusCheckedAt = nil
        notice = successNotice
        _ = publishMobileFeed()

        if !aliasesToRetire.isEmpty {
            Task { await Self.retireSSHConnections(routeAliases: Array(aliasesToRetire)) }
        }
        if started, !changedHostIDs.isEmpty {
            Task { @MainActor [weak self] in
                guard let self else { return }
                for hostID in changedHostIDs {
                    guard let host = self.hosts.first(where: { $0.id == hostID }) else { continue }
                    await self.refresh(host)
                }
            }
        }

        Task {
            await ActivityLogger.shared.append(
                event: "fleet-configuration-changed",
                detail: "machines=\(configuration.hosts.count); added-or-changed=\(changedHostIDs.count); removed=\(removedHostIDs.count)"
            )
        }
    }

    nonisolated private static func retireSSHConnections(routeAliases: [String]) async {
        await withTaskGroup(of: Void.self) { group in
            for alias in Set(routeAliases) {
                group.addTask {
                    guard let arguments = SSHMultiplexing.retireArguments(routeAlias: alias) else { return }
                    _ = await CommandRunner.runBufferedAsync(
                        executable: "/usr/bin/ssh",
                        arguments: arguments,
                        timeout: 2
                    )
                }
            }
        }
    }

    func setHostVisible(_ host: FleetHost, visible: Bool) {
        if visible {
            hiddenHostIDs.remove(host.id)
        } else {
            guard visibleHosts.count > 1 else {
                notice = "At least one machine must remain visible"
                return
            }
            hiddenHostIDs.insert(host.id)
        }
        UserDefaults.standard.set(Array(hiddenHostIDs).sorted(), forKey: "hiddenHostIDs")
    }

    func isHostVisible(_ host: FleetHost) -> Bool {
        !hiddenHostIDs.contains(host.id)
    }

    func performanceWarnings(for hostID: String) -> [PerformanceWarning] {
        guard let snapshot = snapshots[hostID] else { return [] }
        return PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: performanceThresholds)
    }

    func needsAttention(_ host: FleetHost) -> Bool {
        guard let snapshot = snapshots[host.id] else { return false }
        return snapshot.needsAttention || !performanceWarnings(for: host.id).isEmpty
    }

    func setPerformanceThresholds(_ thresholds: PerformanceThresholds) {
        performanceThresholds = PerformanceThresholds(
            pingWarningMilliseconds: min(1_000, max(25, thresholds.pingWarningMilliseconds)),
            jitterWarningMilliseconds: min(500, max(5, thresholds.jitterWarningMilliseconds)),
            packetLossWarningPercent: min(100, max(0.1, thresholds.packetLossWarningPercent)),
            connectionReadyWarningMilliseconds: min(10_000, max(250, thresholds.connectionReadyWarningMilliseconds)),
            fullProbeWarningMilliseconds: min(20_000, max(500, thresholds.fullProbeWarningMilliseconds))
        )
        if let data = try? JSONEncoder().encode(performanceThresholds) {
            UserDefaults.standard.set(data, forKey: "performanceThresholds")
        }
        performanceFailureCounts.removeAll()
        notice = "Performance warning thresholds updated"
    }

    func resetPerformanceThresholds() {
        setPerformanceThresholds(.default)
        notice = "Performance warning thresholds reset"
    }

    func setFleetStatusFilter(_ filter: FleetStatusFilter) {
        fleetStatusFilter = fleetStatusFilter == filter ? .all : filter
        UserDefaults.standard.set(fleetStatusFilter.rawValue, forKey: "fleetStatusFilter")
        UserDefaults.standard.set(fleetStatusFilter == .attention, forKey: "attentionOnly")
    }

    // MARK: Alert muting

    func activeAlertSnooze(for hostID: String) -> AlertSnooze? {
        guard let snooze = alertSnoozes[hostID], AlertSnoozePolicy.isActive(snooze, now: Date()) else { return nil }
        return snooze
    }

    func muteAlerts(for host: FleetHost, duration: AlertSnoozeDuration) {
        let now = Date()
        var updated = AlertSnoozePolicy.pruned(alertSnoozes, knownHostIDs: Set(hosts.map(\.id)), now: now)
        let snooze = AlertSnooze(hostID: host.id, until: duration.expiry(from: now), createdAt: now)
        updated[host.id] = snooze
        persistAlertSnoozes(updated)
        notice = "\(host.displayName): \(AlertSnoozePolicy.label(for: snooze, now: now).lowercased())"
        Task {
            await ActivityLogger.shared.append(
                event: "alerts-muted",
                host: host.id,
                detail: snooze.until.map { "until=\(ISO8601DateFormatter().string(from: $0))" } ?? "until=manual"
            )
        }
    }

    func unmuteAlerts(for host: FleetHost) {
        var updated = AlertSnoozePolicy.pruned(alertSnoozes, knownHostIDs: Set(hosts.map(\.id)), now: Date())
        guard updated.removeValue(forKey: host.id) != nil || alertSnoozes[host.id] != nil else { return }
        persistAlertSnoozes(updated)
        notice = "\(host.displayName): alerts back on"
        Task {
            await ActivityLogger.shared.append(event: "alerts-unmuted", host: host.id)
            await reportProblemsHiddenByMute(for: host)
        }
    }

    private func persistAlertSnoozes(_ snoozes: [String: AlertSnooze]) {
        alertSnoozes = snoozes
        if let data = try? JSONEncoder().encode(snoozes) {
            UserDefaults.standard.set(data, forKey: "alertSnoozes")
        }
    }

    func setFleetSortMode(_ mode: FleetSortMode) {
        fleetSortMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "fleetSortMode")
        notice = "Sorted by \(mode.displayName.lowercased())"
    }

    func togglePinned(_ host: FleetHost) {
        if pinnedHostIDs.contains(host.id) {
            pinnedHostIDs.remove(host.id)
            notice = "\(host.displayName) unpinned"
        } else {
            pinnedHostIDs.insert(host.id)
            notice = "\(host.displayName) pinned to the top"
        }
        UserDefaults.standard.set(Array(pinnedHostIDs).sorted(), forKey: "pinnedHostIDs")
    }

    func samples(for hostID: String, hours: Double = 24) -> [MetricSample] {
        let key = HistoryWindowCacheKey(hostID: hostID, hours: hours)
        if let cached = historyWindowCache[key] { return cached }
        let result = HistoryAnalyzer.recentSortedSamples(
            historySamplesByHost[hostID] ?? [],
            hours: hours,
            now: historyReferenceTime
        )
        historyWindowCache[key] = result
        return result
    }

    func chartSamples(for hostID: String, hours: Double, maxPoints: Int = 600) -> [MetricSample] {
        let key = TrendSampleCacheKey(hostID: hostID, hours: hours, maxPoints: maxPoints)
        if let cached = trendSampleCache[key] { return cached }
        let result = TrendSampleDownsampler.downsample(
            samples(for: hostID, hours: hours),
            maxPoints: maxPoints
        )
        trendSampleCache[key] = result
        return result
    }

    func historySummary(for hostID: String, hours: Double = 24) -> HistorySummary {
        let key = HistoryWindowCacheKey(hostID: hostID, hours: hours)
        if let cached = historySummaryCache[key] { return cached }
        let result = HistoryAnalyzer.summary(samples: samples(for: hostID, hours: hours))
        historySummaryCache[key] = result
        return result
    }

    func timingPeriodComparison(
        for hostID: String,
        hours: Double,
        metric: FleetTimingMetric,
        endAt: Date? = nil
    ) -> FleetTimingPeriodComparison {
        let referenceTime = endAt ?? historyReferenceTime
        let key = HistoryPeriodComparisonCacheKey(
            hostID: hostID,
            hours: hours,
            metric: metric.rawValue,
            endAt: referenceTime
        )
        if let cached = historyPeriodComparisonCache[key] { return cached }
        let result = FleetTimingHistoryAnalyzer.compare(
            samples: samples(for: hostID, hours: hours * 2),
            metric: metric,
            endAt: referenceTime,
            windowHours: hours
        )
        historyPeriodComparisonCache[key] = result
        return result
    }

    private func mergeHistoryIndex(_ loadedIndex: [String: [MetricSample]]) {
        var merged = loadedIndex
        for (hostID, liveSamples) in historySamplesByHost where !liveSamples.isEmpty {
            var hostSamples = merged[hostID, default: []]
            var knownIDs = Set(hostSamples.map(\.id))
            hostSamples.append(contentsOf: liveSamples.filter { knownIDs.insert($0.id).inserted })
            if !zip(hostSamples, hostSamples.dropFirst()).allSatisfy({ pair in
                pair.0.timestamp <= pair.1.timestamp
            }) {
                hostSamples.sort {
                    $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp < $1.timestamp
                }
            }
            merged[hostID] = hostSamples
        }
        historySamplesByHost = merged
        nextHistoryPruneAt = Date().addingTimeInterval(15 * 60)
        invalidateHistoryCaches()
        historyRevision &+= 1
    }

    private func appendHistoryBatch(_ batch: [MetricSample], now: Date = Date()) {
        guard !batch.isEmpty else { return }
        for sample in batch {
            let preservesHostOrder = historySamplesByHost[sample.hostID]?.last.map {
                $0.timestamp <= sample.timestamp
            } ?? true
            historySamplesByHost[sample.hostID, default: []].append(sample)
            if !preservesHostOrder {
                historySamplesByHost[sample.hostID]?.sort {
                    $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp < $1.timestamp
                }
            }
        }

        if now >= nextHistoryPruneAt {
            let cutoff = now.addingTimeInterval(-7 * 24 * 3_600)
            for hostID in Array(historySamplesByHost.keys) {
                historySamplesByHost[hostID]?.removeAll { $0.timestamp < cutoff }
            }
            nextHistoryPruneAt = now.addingTimeInterval(15 * 60)
        }
        invalidateHistoryCaches()
        historyRevision &+= 1
    }

    private func invalidateHistoryCaches() {
        historyWindowCache.removeAll(keepingCapacity: true)
        historySummaryCache.removeAll(keepingCapacity: true)
        trendSampleCache.removeAll(keepingCapacity: true)
        historyPeriodComparisonCache.removeAll(keepingCapacity: true)
    }

    func availability(for hostID: String) -> Double? {
        historySummary(for: hostID).availabilityPercent
    }

    func averageConnectionReady(for hostID: String) -> Double? {
        historySummary(for: hostID).averageConnectionReadyMilliseconds
    }

    func averagePing(for hostID: String) -> Double? {
        historySummary(for: hostID).averagePingMilliseconds
    }

    func averagePingJitter(for hostID: String) -> Double? {
        historySummary(for: hostID).averagePingJitterMilliseconds
    }

    func averagePacketLoss(for hostID: String) -> Double? {
        historySummary(for: hostID).averagePacketLossPercent
    }

    func averageProbeDuration(for hostID: String) -> Double? {
        historySummary(for: hostID).averageProbeDurationMilliseconds
    }

    func averageProbeWork(for hostID: String) -> Double? {
        historySummary(for: hostID).averageProbeWorkMilliseconds
    }

    func incidentCount(for hostID: String) -> Int {
        historySummary(for: hostID).incidentCount
    }

    func healthScore(for hostID: String) -> Int {
        guard let snapshot = snapshots[hostID] else { return 0 }
        return HealthScorer.score(
            snapshot: snapshot,
            availability: availability(for: hostID),
            thresholds: performanceThresholds
        )
    }

    func refresh(_ host: FleetHost, allowingUpdateOperation: Bool = false) async {
        if isLinuxRefreshBlocked {
            await requestRefreshAll()
            return
        }
        guard allowingUpdateOperation || (
            !isAnyUpdateOperationRunning
                && !isRefreshing
                && refreshingHostIDs.isEmpty
        ) else {
            notice = "Wait for the current fleet operation to finish"
            return
        }
        guard !isValidatingRoutes, !refreshingHostIDs.contains(host.id) else { return }
        refreshingHostIDs.insert(host.id)
        defer {
            refreshingHostIDs.remove(host.id)
            scheduleQueuedRefreshIfNeeded()
        }

        let previous = snapshots[host.id]
        let snapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
            probed: await Self.probe(host: host),
            previous: previous
        )
        snapshots[host.id] = snapshot
        scheduleMacSoftwareUpdateCheck(for: host)
        await handleTransitions(host: host, previous: previous, current: snapshot, isInitialRefresh: false)
        if host.supportsLinuxUpdates,
           snapshot.state == .online,
           let rebootRequired = snapshot.linuxRestartRequired {
            await applyLinuxRestartRequirements([(host.id, rebootRequired, snapshot.checkedAt ?? Date())])
        }
        let historyBatch = await MetricHistoryStore.shared.append(snapshots: [host.id: snapshot])
        appendHistoryBatch(historyBatch)
        await logProbe(hostID: host.id, snapshot: snapshot)
        let feedPublished = publishMobileFeed()
        notice = feedPublished
            ? "\(host.displayName) refreshed"
            : "\(host.displayName) refreshed · mobile feed publication failed"
    }

    func testRoutes(for host: FleetHost) async {
        guard canModifyMachineConfiguration else {
            notice = "Wait for the current fleet operation to finish"
            return
        }
        isValidatingRoutes = true
        defer {
            isValidatingRoutes = false
            scheduleQueuedRefreshIfNeeded()
        }
        routeTests[host.id] = host.routes.map {
            RouteProbeResult(route: $0, state: .checking, detail: "Checking…")
        }
        let results = await Self.machineRouteProbeResults(for: host)
        routeTests[host.id] = results
        let reachable = results.filter { $0.state == .reachable }.count
        notice = "\(host.displayName): \(reachable)/\(results.count) routes reachable"
        await ActivityLogger.shared.append(
            event: "route-test",
            host: host.id,
            detail: results.map { "\($0.route.alias)=\($0.state.rawValue)" }.joined(separator: ",")
        )
    }

    func testMachineDraft(_ host: FleetHost) async -> [RouteProbeResult] {
        guard canModifyMachineConfiguration else {
            notice = "Wait for the current fleet operation to finish"
            return []
        }
        isValidatingRoutes = true
        defer {
            isValidatingRoutes = false
            scheduleQueuedRefreshIfNeeded()
        }
        let results = await Self.machineRouteProbeResults(for: host)
        let reachable = results.filter { $0.state == .reachable }.count
        notice = "\(host.displayName): \(reachable)/\(results.count) routes reachable"
        await ActivityLogger.shared.append(
            event: "machine-draft-route-test",
            host: host.id,
            detail: results.map { "\($0.route.alias)=\($0.state.rawValue)" }.joined(separator: ",")
        )
        return results
    }

    nonisolated private static func machineRouteProbeResults(
        for host: FleetHost
    ) async -> [RouteProbeResult] {
        await withTaskGroup(of: RouteProbeResult.self, returning: [RouteProbeResult].self) { group in
            for route in host.routes {
                group.addTask {
                    let snapshot = await probe(
                        host: host,
                        route: route,
                        includeServices: false,
                        multiplex: false
                    )
                    return RouteProbeResult(
                        route: route,
                        state: snapshot.state == .online ? .reachable : .unreachable,
                        latencyMilliseconds: snapshot.latencyMilliseconds,
                        detail: snapshot.state == .online ? "Verified" : snapshot.detail,
                        checkedAt: snapshot.checkedAt
                    )
                }
            }

            var collected: [RouteProbeResult] = []
            for await result in group { collected.append(result) }
            return collected.sorted { left, right in
                let leftIndex = host.routes.firstIndex(of: left.route) ?? 0
                let rightIndex = host.routes.firstIndex(of: right.route) ?? 0
                return leftIndex < rightIndex
            }
        }
    }

    func exportHistoryCSV() {
        Task {
            let exportSamples = await MetricHistoryStore.shared.recent(hours: 7 * 24)
            presentHistoryExport(samples: exportSamples)
        }
    }

    private func presentHistoryExport(samples: [MetricSample]) {
        let panel = NSSavePanel()
        panel.title = "Export Fleetlight History"
        panel.nameFieldStringValue = "Fleetlight-History-\(Date().formatted(.iso8601.year().month().day())).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try HistoryCSVBuilder.build(samples: samples).write(to: url, atomically: true, encoding: .utf8)
            notice = "History exported to \(url.lastPathComponent)"
        } catch {
            notice = "Export failed: \(error.localizedDescription)"
        }
    }

    func revealDataFolder() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Fleetlight", isDirectory: true)
        NSWorkspace.shared.open(folder)
    }

    func wake(_ host: FleetHost) async {
        guard host.canWake else { return }
        let script = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/skills/ssh-fleet/scripts/\(host.wakeScriptName)")
            .path
        guard FileManager.default.fileExists(atPath: script) else {
            notice = "\(host.displayName) has no wake script (~/.codex/skills/ssh-fleet/scripts/\(host.wakeScriptName))"
            await ActivityLogger.shared.append(event: "wake-command-failed", host: host.id, detail: "missing \(host.wakeScriptName)")
            return
        }
        snapshots[host.id]?.state = .waking
        snapshots[host.id]?.detail = "Sending Wake-on-LAN packet…"
        notice = nil
        await ActivityLogger.shared.append(event: "wake-requested", host: host.id)

        let result = await CommandRunner.runAsync(
            executable: "/bin/zsh",
            arguments: [script],
            timeout: 15
        )

        guard result.exitCode == 0, !result.timedOut else {
            var failed = ProbeParser.snapshot(from: result)
            failed.detail = "Wake command failed: \(failed.detail)"
            snapshots[host.id] = failed
            await ActivityLogger.shared.append(event: "wake-command-failed", host: host.id, detail: failed.detail)
            return
        }

        snapshots[host.id]?.detail = "Packet sent; waiting for verified SSH response…"
        await ActivityLogger.shared.append(
            event: "wake-packet-sent",
            host: host.id,
            detail: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        for _ in 1...15 {
            try? await Task.sleep(for: .seconds(4))
            let verified = await Self.probe(host: host)
            if verified.state == .online {
                snapshots[host.id] = verified
                notice = "\(host.displayName) wake verified"
                await ActivityLogger.shared.append(event: "wake-verified", host: host.id, detail: verified.bootDescription)
                await recordIncident(
                    host: host,
                    kind: .wakeVerified,
                    title: "Wake verified",
                    detail: "Online via \(verified.routeName ?? "the configured route")"
                )
                await postNotification(
                    title: "\(host.displayName) is awake",
                    body: "SSH verified via \(verified.routeName ?? "the configured route")",
                    host: host.id,
                    event: "wake-verified"
                )
                return
            }
        }

        snapshots[host.id] = HostSnapshot(
            state: .unreachable,
            checkedAt: Date(),
            detail: "Wake packet sent, but the machine did not become reachable within 60 seconds"
        )
        notice = "Wake remains unverified"
        await ActivityLogger.shared.append(event: "wake-unverified", host: host.id)
        await recordIncident(
            host: host,
            kind: .wakeUnverified,
            title: "Wake remains unverified",
            detail: "No verified SSH response within 60 seconds"
        )
    }

    func openSSH(_ host: FleetHost) {
        guard !host.isLocal else {
            notice = "This Mac is monitored locally"
            return
        }
        guard let alias = snapshots[host.id]?.routeAlias ?? host.routes.first?.alias else {
            notice = "No SSH route is configured for \(host.displayName)"
            return
        }
        guard let url = URL(string: "ssh://\(alias)") else { return }
        NSWorkspace.shared.open(url)
        Task { await ActivityLogger.shared.append(event: "ssh-opened", host: host.id, detail: "route=\(alias)") }
    }

    func copyReport() {
        let report = FleetReportBuilder.build(
            hosts: hosts,
            snapshots: snapshots,
            thresholds: performanceThresholds
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "Full diagnosis copied"
    }

    func copyServiceReport() {
        let entries = FleetServiceAnalyzer.entries(hosts: visibleHosts, snapshots: snapshots)
        let report = FleetServiceReportBuilder.build(entries: entries)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "Service report copied"
        Task {
            await ActivityLogger.shared.append(
                event: "service-report-copied",
                detail: "services=\(entries.count)"
            )
        }
    }

    func copyCodexDesktopAppReport() {
        let report = CodexDesktopAppReportBuilder.build(
            hosts: codexDesktopAppHosts,
            snapshots: snapshots,
            latestRelease: latestCodexDesktopAppRelease
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "ChatGPT desktop app report copied"
    }

    func copyComparison(
        metric: FleetTimingMetric,
        ranks: [FleetTimingRank],
        scopeLabel: String,
        ordering: FleetTimingRankingMode = .speed
    ) {
        let report = FleetComparisonReportBuilder.build(
            metric: metric,
            ranks: ranks,
            scopeLabel: scopeLabel,
            ordering: ordering
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "\(metric.displayName) comparison copied"
        Task {
            await ActivityLogger.shared.append(
                event: "comparison-copied",
                detail: "metric=\(metric.rawValue); scope=\(scopeLabel); ordering=\(ordering.rawValue); hosts=\(ranks.count)"
            )
        }
    }

    func copyDiagnostics(for host: FleetHost) {
        let report = FleetReportBuilder.build(
            hosts: [host],
            snapshots: snapshots,
            thresholds: performanceThresholds
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "\(host.displayName) diagnostics copied"
    }

    func openActivityLog() {
        Task {
            let url = ActivityLogger.shared.logURL
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "launchAtLoginDesired")
        launchAtLogin = enabled
        let error = reconcileLaunchAtLoginRegistration()
        if let error {
            notice = "Could not change login setting: \(error.localizedDescription)"
        } else if launchAtLoginRequiresApproval {
            notice = "Allow Fleetlight in System Settings › General › Login Items"
        } else if enabled && launchAtLoginFallbackActive {
            notice = "Fleetlight will open at login"
        } else if !enabled, launchAtLoginStatusText == "Disabled" {
            notice = "Launch at login disabled"
        } else {
            notice = launchAtLoginStatusText
        }
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginFallbackActive = LaunchAtLoginAgentController.isActive
        updateLaunchAtLoginStatus(currentLaunchAtLoginRegistrationStatus)
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func reconcileLaunchAtLoginOnStartup() {
        let storedPreference = UserDefaults.standard.object(forKey: "launchAtLoginDesired") as? Bool
        let desiredEnabled = LaunchAtLoginPolicy.desiredEnabled(storedPreference: storedPreference)
        if storedPreference == nil {
            UserDefaults.standard.set(desiredEnabled, forKey: "launchAtLoginDesired")
        }
        launchAtLogin = desiredEnabled
        let error = reconcileLaunchAtLoginRegistration()
        Task {
            if let error {
                await ActivityLogger.shared.append(
                    event: "launch-at-login-repair-failed",
                    detail: MobileFeedSanitizer.redact(error.localizedDescription)
                )
            } else {
                await ActivityLogger.shared.append(
                    event: "launch-at-login-reconciled",
                    detail: "desired=\(desiredEnabled); startup-agent=\(launchAtLoginFallbackActive)"
                )
            }
        }
    }

    @discardableResult
    private func reconcileLaunchAtLoginRegistration() -> Error? {
        let service = SMAppService.mainApp
        let initialStatus = currentLaunchAtLoginRegistrationStatus
        var nativeError: Error?
        do {
            switch LaunchAtLoginPolicy.reconciliationAction(
                desiredEnabled: launchAtLogin,
                status: initialStatus
            ) {
            case .register:
                try service.register()
            case .unregister:
                try service.unregister()
            case .none:
                break
            }
        } catch {
            nativeError = error
        }

        var fallbackError: Error?
        do {
            launchAtLoginFallbackActive = try LaunchAtLoginAgentController.reconcile(
                enabled: launchAtLogin
            )
        } catch {
            launchAtLoginFallbackActive = LaunchAtLoginAgentController.isActive
            fallbackError = error
        }

        let finalStatus = currentLaunchAtLoginRegistrationStatus
        updateLaunchAtLoginStatus(finalStatus)
        if launchAtLogin {
            return launchAtLoginFallbackActive ? nil : (fallbackError ?? nativeError)
        }
        let nativeStillActive = finalStatus == .enabled || finalStatus == .requiresApproval
        let fallbackStillConfigured = launchAtLoginFallbackActive || LaunchAtLoginAgentController.isInstalled
        return !fallbackStillConfigured && !nativeStillActive
            ? nil
            : (fallbackError ?? nativeError ?? LaunchAtLoginAgentError.bootstrapFailed)
    }

    private var currentLaunchAtLoginRegistrationStatus: LaunchAtLoginRegistrationStatus {
        guard Bundle.main.bundleURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame else {
            return .unavailable
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .notRegistered
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    private func updateLaunchAtLoginStatus(_ status: LaunchAtLoginRegistrationStatus) {
        if launchAtLogin && launchAtLoginFallbackActive {
            launchAtLoginStatusText = "Enabled · startup agent"
            launchAtLoginRequiresApproval = false
            return
        }
        if !launchAtLogin,
           launchAtLoginFallbackActive || LaunchAtLoginAgentController.isInstalled {
            launchAtLoginStatusText = "Enabled · could not disable startup agent"
            launchAtLoginRequiresApproval = false
            return
        }
        launchAtLoginStatusText = LaunchAtLoginPolicy.statusLabel(
            desiredEnabled: launchAtLogin,
            status: status
        )
        launchAtLoginRequiresApproval = launchAtLogin && status == .requiresApproval
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        guard enabled else {
            notificationsEnabled = false
            UserDefaults.standard.set(false, forKey: "notificationsEnabled")
            notice = "Fleet notifications disabled"
            return
        }

        Task {
            let allowed = await NotificationManager.shared.requestAuthorization()
            notificationsEnabled = allowed
            UserDefaults.standard.set(allowed, forKey: "notificationsEnabled")
            notice = allowed ? "Fleet notifications enabled" : "Notification permission was not granted"
        }
    }

    func setCodexUpdateAlertsEnabled(_ enabled: Bool) {
        guard enabled else {
            codexUpdateAlertsEnabled = false
            UserDefaults.standard.set(false, forKey: "codexUpdateAlertsEnabled")
            notice = "Codex update alerts disabled"
            return
        }

        Task {
            let allowed = await NotificationManager.shared.requestAuthorization()
            codexUpdateAlertsEnabled = allowed
            UserDefaults.standard.set(allowed, forKey: "codexUpdateAlertsEnabled")
            notice = allowed ? "Codex update alerts enabled" : "Notification permission was not granted"
            if allowed {
                await postCodexUpdateAlertsIfNeeded()
            }
        }
    }

    private func probeLogEntry(hostID: String, snapshot: HostSnapshot) -> ActivityLogEntry {
        let services = snapshot.services
            .map { "\($0.kind.rawValue)=\($0.state.rawValue)" }
            .joined(separator: ",")
        let logDetail = [
            snapshot.state.rawValue,
            snapshot.routeName.map { "route=\($0)" },
            snapshot.codexVersion.map { "codex=\($0)" },
            snapshot.pingMilliseconds.map { "ping=\($0)ms" },
            snapshot.pingJitterMilliseconds.map { "jitter=\($0)ms" },
            snapshot.packetLossPercent.map { String(format: "loss=%.1f%%", $0) },
            snapshot.detail,
            services.isEmpty ? nil : "services=\(services)",
        ].compactMap { $0 }.joined(separator: "; ")
        return ActivityLogEntry(event: "probe", host: hostID, detail: logDetail)
    }

    private func logProbe(hostID: String, snapshot: HostSnapshot) async {
        await ActivityLogger.shared.append([probeLogEntry(hostID: hostID, snapshot: snapshot)])
    }

    private func recordIncident(
        host: FleetHost,
        kind: IncidentKind,
        title: String,
        detail: String
    ) async {
        let event = IncidentEvent(
            hostID: host.id,
            kind: kind,
            title: title,
            detail: detail
        )
        incidents = await IncidentStore.shared.append(event)
        activeIncidentState.apply(event)
        activeIncidents = activeIncidentState.activeEvents
        await ActivityLogger.shared.append(
            event: "incident-\(kind.rawValue)",
            host: host.id,
            detail: "\(title): \(detail)"
        )
    }

    private func schedulePolling() {
        guard linuxRefreshDeferralDepth == 0,
              !refreshRequestQueue.isQueued,
              !isCheckingAllUpdates,
              !isCheckingCodexRelease,
              !isCheckingCodexDesktopAppRelease else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let interval = self.refreshInterval
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                guard !self.isCheckingCodexRelease,
                      !self.isCheckingCodexDesktopAppRelease else { continue }
                await self.refreshAll()
            }
        }
    }

    /// Once a mute has ended, tells the user about anything it hid that is still wrong.
    /// Runs after each check and when alerts are turned back on.
    private func reportProblemsHiddenByMute(for host: FleetHost) async {
        guard let problems = mutedAlertProblems[host.id],
              !AlertSnoozePolicy.isActive(alertSnoozes[host.id], now: Date()) else { return }
        mutedAlertProblems[host.id] = nil
        let snapshot = snapshots[host.id] ?? HostSnapshot()
        var lines: [String] = []
        if problems.contains(MutedAlertPolicy.hostKey), snapshot.state == .unreachable {
            lines.append(
                FleetConnectionClassifier.status(for: snapshot) == .accessIssue
                    ? "Monitoring access failed: \(snapshot.detail)"
                    : "Unreachable: \(snapshot.detail)"
            )
        }
        if snapshot.state == .online {
            if problems.contains(MutedAlertPolicy.diskKey), let disk = snapshot.diskPercent, disk >= 90 {
                lines.append("Root disk is \(disk)% used")
            }
            for service in snapshot.services
            where service.state.needsAttention && problems.contains(MutedAlertPolicy.serviceKey(service.kind.rawValue)) {
                lines.append("\(service.kind.displayName): \(service.detail)")
            }
        }
        guard !lines.isEmpty else { return }
        await postNotification(
            title: "\(host.displayName) still needs attention",
            body: lines.joined(separator: " · "),
            host: host.id,
            event: "muted-alerts-summary"
        )
    }

    private func handleTransitions(
        host: FleetHost,
        previous: HostSnapshot?,
        current: HostSnapshot,
        isInitialRefresh: Bool
    ) async {
        await evaluateTransitions(host: host, previous: previous, current: current, isInitialRefresh: isInitialRefresh)
        await reportProblemsHiddenByMute(for: host)
    }

    private func evaluateTransitions(
        host: FleetHost,
        previous: HostSnapshot?,
        current: HostSnapshot,
        isInitialRefresh: Bool
    ) async {
        let oldFailureCount = failureCounts[host.id, default: 0]
        var outcome = AlertHoldOutcome()
        if current.state == .online || current.state == .unreachable {
            alertHold.holdSeconds = alertHoldSeconds
            outcome = alertHold.observe(
                hostID: host.id,
                problems: AlertProblem.problems(for: current),
                now: Date(),
                partial: current.state == .unreachable
            )
            let settling = alertHold.settling(hostID: host.id)
            settlingProblems[host.id] = settling.isEmpty ? nil : settling
        }
        if current.state == .online { lastOnlineSnapshots[host.id] = current }
        // Cleared before the delay ran out: kept in the timeline, never notified.
        for item in outcome.brief {
            await recordIncident(host: host, kind: .brief, title: item.title, detail: item.detail)
        }

        if current.state == .unreachable {
            let confirmed = outcome.confirmed.contains { $0.key == AlertProblem.unreachableKey }
            failureCounts[host.id] = confirmed ? 2 : 1
            if !isInitialRefresh && outcome.newlyConfirmed.contains(where: { $0.key == AlertProblem.unreachableKey }) {
                let hasAccessIssue = FleetConnectionClassifier.status(for: current) == .accessIssue
                let title = hasAccessIssue
                    ? "\(host.displayName) monitoring access failed"
                    : "\(host.displayName) is unreachable"
                await recordIncident(
                    host: host,
                    kind: .hostDown,
                    title: title,
                    detail: current.detail
                )
                await postNotification(
                    title: title,
                    body: current.detail,
                    host: host.id,
                    event: hasAccessIssue ? "monitoring-access-failed" : "host-unreachable"
                )
            }
            return
        }

        failureCounts[host.id] = 0
        if oldFailureCount >= 2 && current.state == .online {
            let restoredAccess = previous.map {
                FleetConnectionClassifier.status(for: $0) == .accessIssue
            } ?? false
            let title = restoredAccess
                ? "\(host.displayName) monitoring access restored"
                : "\(host.displayName) recovered"
            await recordIncident(
                host: host,
                kind: .hostRecovered,
                title: title,
                detail: "Online via \(current.routeName ?? "the configured route")"
            )
            await postNotification(
                title: title,
                body: "Online via \(current.routeName ?? "the configured route")",
                host: host.id,
                event: restoredAccess ? "monitoring-access-restored" : "host-recovered"
            )
        }

        await handlePerformanceTransitions(host: host, current: current, isInitialRefresh: isInitialRefresh)

        guard !isInitialRefresh, let previous else { return }

        if previous.state == .online,
           current.state == .online,
           previous.routeAlias != nil,
           current.routeAlias != previous.routeAlias {
            await recordIncident(
                host: host,
                kind: .routeChanged,
                title: "Connection route changed",
                detail: "\(previous.routeName ?? "Previous route") → \(current.routeName ?? "Current route")"
            )
        }

        for problem in outcome.newlyConfirmed where problem.key == AlertProblem.diskKey {
            let disk = current.diskPercent ?? 90
            await recordIncident(
                host: host,
                kind: .diskWarning,
                title: "Root disk warning",
                detail: "Disk usage reached \(disk)%"
            )
            await postNotification(
                title: "\(host.displayName) disk warning",
                body: "Root disk is \(disk)% used",
                host: host.id,
                event: "disk-warning"
            )
        }

        // A service alerts once it has needed attention for the alert delay, and recovers only if it alerted.
        for problem in outcome.newlyConfirmed where problem.key.hasPrefix("service:") {
            let kind = String(problem.key.dropFirst("service:".count))
            guard let service = current.services.first(where: { $0.kind.rawValue == kind }) else { continue }
            await recordIncident(
                host: host,
                kind: .serviceAttention,
                title: "\(service.kind.displayName) needs attention",
                detail: service.detail
            )
            await postNotification(
                title: "\(service.kind.displayName) needs attention",
                body: "\(host.displayName): \(service.detail)",
                host: host.id,
                event: "service-\(service.kind.rawValue)-attention"
            )
        }
        for problem in outcome.clearedConfirmed where problem.key.hasPrefix("service:") {
            let kind = String(problem.key.dropFirst("service:".count))
            let service = current.services.first(where: { $0.kind.rawValue == kind })
            let name = service?.kind.displayName ?? ServiceKind(rawValue: kind)?.displayName ?? kind
            let detail = service?.detail ?? "No longer reported"
            await recordIncident(
                host: host,
                kind: .serviceRecovered,
                title: "\(name) recovered",
                detail: detail
            )
            await postNotification(
                title: "\(name) recovered",
                body: "\(host.displayName): \(detail)",
                host: host.id,
                event: "service-\(kind)-recovered"
            )
        }
    }

    private func handlePerformanceTransitions(
        host: FleetHost,
        current: HostSnapshot,
        isInitialRefresh: Bool
    ) async {
        let previousCount = performanceFailureCounts[host.id, default: 0]
        let warnings = PerformanceEvaluator.warnings(
            snapshot: current,
            thresholds: performanceThresholds
        )
        let decision = PerformanceIncidentTracker.evaluate(
            previousCount: previousCount,
            hasWarnings: !warnings.isEmpty
        )
        performanceFailureCounts[host.id] = decision.newConsecutiveCount

        switch decision.transition {
        case .attention:
            if !isInitialRefresh {
                await recordIncident(
                    host: host,
                    kind: .performanceAttention,
                    title: "Performance thresholds exceeded",
                    detail: warnings.map { "\($0.kind.displayName): \($0.detail)" }.joined(separator: " · ")
                )
            }
        case .recovered:
            await recordIncident(
                host: host,
                kind: .performanceRecovered,
                title: "Performance recovered",
                detail: "All configured timing measurements are back below their warning thresholds."
            )
        case .none:
            break
        }
    }

    func postNotification(title: String, body: String, host: String, event: String) async {
        guard notificationsEnabled else { return }
        let isMuted = AlertSnoozePolicy.isActive(alertSnoozes[host], now: Date())
        var remembered = mutedAlertProblems[host] ?? []
        let disposition = MutedAlertPolicy.disposition(event: event, isMuted: isMuted, remembered: &remembered)
        mutedAlertProblems[host] = remembered.isEmpty ? nil : remembered
        if disposition == .suppress {
            await ActivityLogger.shared.append(
                event: isMuted ? "notification-muted" : "notification-skipped-after-mute",
                host: host,
                detail: "\(title): \(body)"
            )
            return
        }
        let identifier = "\(host)-\(event)-\(Int(Date().timeIntervalSince1970))"
        await NotificationManager.shared.send(title: title, body: body, identifier: identifier)
        await ActivityLogger.shared.append(event: "notification-sent", host: host, detail: "\(title): \(body)")
    }

    private func postCodexUpdateAlertsIfNeeded() async {
        guard codexUpdateAlertsEnabled else { return }
        let defaults = UserDefaults.standard

        if let alert = CodexUpdateAlertPlanner.cliAlert(
            latestVersion: latestCodexVersion,
            updateCount: codexReleaseCheckFailed ? 0 : codexUpdateAvailableCount,
            lastNotifiedVersion: defaults.string(forKey: "lastNotifiedCodexVersion")
        ) {
            await NotificationManager.shared.send(
                title: alert.title,
                body: alert.body,
                identifier: alert.identifier
            )
            defaults.set(alert.releaseKey, forKey: "lastNotifiedCodexVersion")
            await ActivityLogger.shared.append(event: "codex-update-alert", host: "fleet", detail: alert.body)
        }

        if let alert = CodexUpdateAlertPlanner.desktopAppAlert(
            latestRelease: latestCodexDesktopAppRelease,
            updateCount: codexDesktopAppReleaseCheckFailed ? 0 : codexDesktopAppReleaseSummary.macOSUpdateAvailableCount,
            lastNotifiedBuild: defaults.string(forKey: "lastNotifiedCodexDesktopAppBuild")
        ) {
            await NotificationManager.shared.send(
                title: alert.title,
                body: alert.body,
                identifier: alert.identifier
            )
            defaults.set(alert.releaseKey, forKey: "lastNotifiedCodexDesktopAppBuild")
            await ActivityLogger.shared.append(event: "codex-update-alert", host: "fleet", detail: alert.body)
        }

        let linuxCandidates: [String: String] = Dictionary(
            uniqueKeysWithValues: codexDesktopAppHosts.compactMap { host -> (String, String)? in
            guard host.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true,
                  let snapshot = snapshots[host.id],
                  snapshot.codexDesktopAppUpdateAvailable == true,
                  let availableVersion = snapshot.codexDesktopAppAvailableVersion else { return nil }
            return (host.id, availableVersion)
            }
        )
        if let alert = CodexUpdateAlertPlanner.linuxDesktopAppAlert(
            candidateVersionsByHost: linuxCandidates,
            lastNotifiedReleaseKey: defaults.string(forKey: "lastNotifiedCodexLinuxDesktopAppReleaseKey")
        ) {
            await NotificationManager.shared.send(
                title: alert.title,
                body: alert.body,
                identifier: alert.identifier
            )
            defaults.set(alert.releaseKey, forKey: "lastNotifiedCodexLinuxDesktopAppReleaseKey")
            await ActivityLogger.shared.append(event: "codex-update-alert", host: "fleet", detail: alert.body)
        }
    }

    nonisolated private static func elapsedMilliseconds(since startedAt: UInt64) -> Int {
        let elapsed = DispatchTime.now().uptimeNanoseconds - startedAt
        return Int(elapsed / 1_000_000)
    }

    nonisolated private static func fetchLatestCodexRelease() async -> String? {
        guard let url = URL(string: "https://registry.npmjs.org/@openai%2Fcodex/latest") else { return nil }
        let request = ReleaseFeedRequestBuilder.make(url: url, accept: "application/json")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    nonisolated private static func fetchLatestCodexDesktopAppRelease() async -> String? {
        guard let url = URL(string: "https://persistent.oaistatic.com/codex-app-prod/appcast.xml") else { return nil }
        let request = ReleaseFeedRequestBuilder.make(url: url, accept: "application/xml")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    nonisolated private static func runLinuxUpdateCheck(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        await runHostCommand(
            LinuxUpdateCheckCommandBuilder.build(),
            host: host,
            routeAlias: routeAlias,
            timeout: 180,
            multiplex: false
        )
    }

    nonisolated private static func runLinuxUpdateRecoveryCheck(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        await runHostCommand(
            LinuxUpdateCheckCommandBuilder.build(refreshMetadata: false),
            host: host,
            routeAlias: routeAlias,
            timeout: 60
        )
    }

    nonisolated private static func runLinuxUpdate(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        await runHostCommand(
            LinuxUpdateCommandBuilder.build(),
            host: host,
            routeAlias: routeAlias,
            timeout: 3_600,
            multiplex: false
        )
    }

    nonisolated private static func runLinuxRestart(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        await runHostCommand(
            LinuxRestartCommandBuilder.build(),
            host: host,
            routeAlias: routeAlias,
            timeout: 30,
            multiplex: false
        )
    }

    nonisolated private static func runLinuxRestartRequirementCheck(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        await runHostCommand(
            LinuxRestartRequirementCommandBuilder.build(),
            host: host,
            routeAlias: routeAlias,
            timeout: 20
        )
    }

    nonisolated private static func runHostCommand(
        _ command: String,
        host: FleetHost,
        routeAlias: String?,
        timeout: TimeInterval,
        multiplex: Bool = true
    ) async -> CommandResult {
        if host.isLocal {
            return await CommandRunner.runAsync(
                executable: "/bin/sh",
                arguments: ["-c", command],
                timeout: timeout
            )
        }
        guard let routeAlias else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        return await CommandRunner.runAsync(
            executable: "/usr/bin/ssh",
            arguments: SSHCommandArguments.build(
                routeAlias: routeAlias,
                command: command,
                connectTimeout: 12,
                serverAliveInterval: 15,
                serverAliveCountMax: 2,
                multiplex: multiplex
            ),
            timeout: timeout
        )
    }

    nonisolated private static func runObserverStatusCheck(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        let command = ObserverStatusCommandBuilder.build()
        if host.isLocal {
            return await CommandRunner.runAsync(
                executable: "/bin/sh",
                arguments: ["-c", command],
                timeout: 10
            )
        }
        guard let routeAlias else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        return await CommandRunner.runAsync(
            executable: "/usr/bin/ssh",
            arguments: SSHCommandArguments.build(
                routeAlias: routeAlias,
                command: command,
                connectTimeout: 5,
                serverAliveInterval: 15,
                serverAliveCountMax: 2
            ),
            timeout: 10
        )
    }

    nonisolated private static func runCodexUpdate(
        host: FleetHost,
        routeAlias: String?
    ) async -> CommandResult {
        let command = CodexUpdateCommandBuilder.build()
        if host.isLocal {
            return await CommandRunner.runAsync(
                executable: "/bin/sh",
                arguments: ["-c", command],
                timeout: 300
            )
        }
        guard let routeAlias else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        return await CommandRunner.runAsync(
            executable: "/usr/bin/ssh",
            arguments: SSHCommandArguments.build(
                routeAlias: routeAlias,
                command: command,
                connectTimeout: 12,
                serverAliveInterval: 15,
                serverAliveCountMax: 2,
                multiplex: false
            ),
            timeout: 300
        )
    }

    nonisolated private static func runCodexDesktopAppUpdate(
        host: FleetHost,
        routeAlias: String?,
        systemUpgrade: Bool
    ) async -> CommandResult {
        let command = CodexDesktopAppUpdateCommandBuilder.build()
        if host.isLocal {
            return await CommandRunner.runAsync(
                executable: "/bin/sh",
                arguments: ["-c", command],
                timeout: 1_200
            )
        }
        guard let routeAlias else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        return await CommandRunner.runAsync(
            executable: "/usr/bin/ssh",
            arguments: SSHCommandArguments.build(
                routeAlias: routeAlias,
                command: command,
                connectTimeout: 12,
                serverAliveInterval: 15,
                serverAliveCountMax: 2,
                multiplex: false
            ),
            // Omarchy also runs AUR builds, migrations and boot checks.
            timeout: systemUpgrade ? 3_600 : 1_200
        )
    }

    nonisolated private static func runLinuxCodexDesktopAppReleaseChecks(
        targets: [DesktopAppReleaseCheckTarget],
        refreshMetadata: Bool = true
    ) async -> [String: CodexDesktopAppReleaseCheckOutcome] {
        await withTaskGroup(
            of: (String, CodexDesktopAppReleaseCheckOutcome).self,
            returning: [String: CodexDesktopAppReleaseCheckOutcome].self
        ) { group in
            for target in targets {
                group.addTask {
                    let result = await runCodexDesktopAppReleaseCheck(
                        host: target.host,
                        routeAlias: target.routeAlias,
                        refreshMetadata: refreshMetadata
                    )
                    return (
                        target.host.id,
                        CodexDesktopAppReleaseCheckParser.outcome(from: result)
                    )
                }
            }

            var outcomes: [String: CodexDesktopAppReleaseCheckOutcome] = [:]
            for await (hostID, outcome) in group {
                outcomes[hostID] = outcome
            }
            return outcomes
        }
    }

    nonisolated private static func runCodexDesktopAppReleaseCheck(
        host: FleetHost,
        routeAlias: String?,
        refreshMetadata: Bool = true
    ) async -> CommandResult {
        let command = CodexDesktopAppReleaseCheckCommandBuilder.build(refreshMetadata: refreshMetadata)
        if host.isLocal {
            return await CommandRunner.runAsync(
                executable: "/bin/sh",
                arguments: ["-c", command],
                timeout: 180
            )
        }
        var routeAliases: [String] = []
        for alias in [routeAlias].compactMap({ $0 }) + host.routes.map(\.alias)
            where !routeAliases.contains(alias) {
            routeAliases.append(alias)
        }
        guard !routeAliases.isEmpty else {
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "No SSH route configured",
                elapsedMilliseconds: 0,
                timedOut: false
            )
        }
        var lastResult: CommandResult?
        for alias in routeAliases {
            let result = await CommandRunner.runAsync(
                executable: "/usr/bin/ssh",
                arguments: SSHCommandArguments.build(
                    routeAlias: alias,
                    command: command,
                    connectTimeout: 12,
                    serverAliveInterval: 15,
                    serverAliveCountMax: 2,
                    multiplex: false
                ),
                timeout: 180
            )
            lastResult = result
            if CodexDesktopAppReleaseCheckParser.outcome(from: result).status != .offline {
                return result
            }
        }
        return lastResult ?? CommandResult(
            exitCode: -1,
            stdout: "",
            stderr: "No SSH route configured",
            elapsedMilliseconds: 0,
            timedOut: false
        )
    }

    nonisolated private static func probe(host: FleetHost, multiplex: Bool = true) async -> HostSnapshot {
        async let routeProbe = probeRoutes(host: host, multiplex: multiplex)
        async let pingProbe = measurePing(host: host)
        var snapshot = await routeProbe
        if let ping = await pingProbe {
            snapshot.pingMilliseconds = ping.averageMilliseconds
            snapshot.pingMinimumMilliseconds = ping.minimumMilliseconds
            snapshot.pingMaximumMilliseconds = ping.maximumMilliseconds
            snapshot.pingJitterMilliseconds = ping.jitterMilliseconds
            snapshot.packetLossPercent = ping.packetLossPercent
        }
        return snapshot
    }

    nonisolated private static func probeRoutes(
        host: FleetHost,
        includeServices: Bool = true,
        multiplex: Bool = true
    ) async -> HostSnapshot {
        guard let directRoute = host.routes.first else {
            return HostSnapshot(state: .unreachable, checkedAt: Date(), detail: "No SSH route configured")
        }

        let direct = await probe(host: host, route: directRoute, includeServices: includeServices, multiplex: multiplex)
        guard direct.state != .online else { return direct }
        guard host.routes.count > 1 else {
            return await retriedOnce(host: host, route: directRoute, failed: direct, includeServices: includeServices,
                                     multiplex: multiplex, routeCount: 1)
        }

        let fallbacks = Array(host.routes.dropFirst())
        let recovered = await withTaskGroup(of: HostSnapshot.self, returning: HostSnapshot?.self) { group in
            for route in fallbacks {
                group.addTask {
                    await probe(host: host, route: route, includeServices: includeServices, multiplex: multiplex)
                }
            }

            var firstOnline: HostSnapshot?
            for await candidate in group {
                if candidate.state == .online, firstOnline == nil {
                    firstOnline = candidate
                    group.cancelAll()
                }
            }
            return firstOnline
        }

        if let recovered { return recovered }
        return await retriedOnce(host: host, route: directRoute, failed: direct, includeServices: includeServices,
                                 multiplex: multiplex, routeCount: host.routes.count)
    }

    /// A dropped packet or a relay changing over is not a machine going away: one more try on the first route
    /// after a short pause, unless the failure was refused access or the check was cancelled.
    nonisolated private static func retriedOnce(
        host: FleetHost,
        route: SSHRoute,
        failed direct: HostSnapshot,
        includeServices: Bool,
        multiplex: Bool,
        routeCount: Int
    ) async -> HostSnapshot {
        if !host.isLocal, !Task.isCancelled, FleetConnectionClassifier.status(for: direct) == .offline {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                let again = await probe(host: host, route: route, includeServices: includeServices, multiplex: multiplex)
                if again.state == .online { return again }
            }
        }
        guard routeCount > 1 else { return direct }
        var failed = direct
        failed.routeName = "No working route"
        failed.routeAlias = nil
        failed.detail = "\(direct.detail) · tried \(host.routes.count) routes"
        return failed
    }

    nonisolated private static func measurePing(host: FleetHost) async -> PingMeasurement? {
        guard !host.isLocal, let directRoute = host.routes.first else { return nil }

        let config = await CommandRunner.runBufferedAsync(
            executable: "/usr/bin/ssh",
            arguments: ["-G", directRoute.alias],
            timeout: 2
        )
        let target = SSHConfigParser.hostname(from: config.stdout) ?? directRoute.alias
        let result = await CommandRunner.runBufferedAsync(
            executable: "/sbin/ping",
            arguments: ["-n", "-q", "-c", "3", "-i", "0.2", "-W", "1000", target],
            timeout: 5
        )
        return PingParser.measurement(from: result.stdout)
    }

    nonisolated private static func probe(
        host: FleetHost,
        route: SSHRoute,
        includeServices: Bool = true,
        multiplex: Bool = true
    ) async -> HostSnapshot {
        let remoteCommand = RemoteCommandBuilder.build(services: includeServices ? host.services : [])
        let result: CommandResult
        if host.isLocal {
            result = await CommandRunner.runBufferedAsync(
                executable: "/bin/sh",
                arguments: ["-c", remoteCommand],
                timeout: 10
            )
        } else {
            result = await CommandRunner.runAsync(
                executable: "/usr/bin/ssh",
                arguments: SSHCommandArguments.build(
                    routeAlias: route.alias,
                    command: remoteCommand,
                    connectTimeout: 5,
                    serverAliveInterval: 15,
                    serverAliveCountMax: 2,
                    multiplex: multiplex
                ),
                timeout: 15
            )
        }
        if multiplex, !host.isLocal, !Task.isCancelled, SSHMultiplexing.shouldRetryProbeUnpooled(result) {
            return await probe(host: host, route: route, includeServices: includeServices, multiplex: false)
        }
        var snapshot = ProbeParser.snapshot(from: result, route: route)
        let serviceOrder = Dictionary(
            host.services.enumerated().map { ($1, $0) },
            uniquingKeysWith: { min($0, $1) }
        )
        snapshot.services.sort {
            serviceOrder[$0.kind, default: Int.max] < serviceOrder[$1.kind, default: Int.max]
        }
        return snapshot
    }
}
