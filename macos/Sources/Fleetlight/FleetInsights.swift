import AppKit
import FleetlightCore
import Foundation

/// Memoises the per-machine uptime and forecast results for one history revision,
/// so views that redraw during a refresh do not rescan seven days of samples.
@MainActor
final class FleetInsightsCache {
    struct UptimeKey: Hashable {
        let hostID: String
        let hours: Double
        let buckets: Int
    }

    var revision = -1
    var uptime: [UptimeKey: UptimeReport] = [:]
    var forecasts: [String: DiskForecast?] = [:]
    var sparklines: [String: [Double?]] = [:]

    func prepare(for revision: Int) {
        guard revision != self.revision else { return }
        self.revision = revision
        uptime.removeAll(keepingCapacity: true)
        forecasts.removeAll(keepingCapacity: true)
        sparklines.removeAll(keepingCapacity: true)
    }
}

struct FleetInsight: Identifiable {
    enum Level { case info, warning, critical }

    let id: String
    let level: Level
    let systemImage: String
    let title: String
    let detail: String
    let hostID: String?
}

extension FleetModel {
    /// Longest pause between checks that still counts as continuous monitoring.
    var monitoringGapTolerance: TimeInterval {
        max(180, refreshInterval * 3)
    }

    func uptimeReport(for hostID: String, hours: Double, buckets: Int) -> UptimeReport {
        insightsCache.prepare(for: historyRevision)
        let key = FleetInsightsCache.UptimeKey(hostID: hostID, hours: hours, buckets: buckets)
        if let cached = insightsCache.uptime[key] { return cached }
        let report = UptimeAnalyzer.report(
            samples: samples(for: hostID, hours: hours),
            windowHours: hours,
            bucketCount: buckets,
            now: historyReferenceTime,
            maximumGap: monitoringGapTolerance
        )
        insightsCache.uptime[key] = report
        return report
    }

    func diskForecast(for hostID: String) -> DiskForecast? {
        insightsCache.prepare(for: historyRevision)
        if let cached = insightsCache.forecasts[hostID] { return cached }
        let forecast = ResourceForecaster.diskForecast(samples: samples(for: hostID, hours: 7 * 24))
        insightsCache.forecasts[hostID] = forecast
        return forecast
    }

    /// Ping round-trip times for the last hour, nil where a check had no reply.
    func pingSparkline(for hostID: String) -> [Double?] {
        insightsCache.prepare(for: historyRevision)
        if let cached = insightsCache.sparklines[hostID] { return cached }
        let values: [Double?] = samples(for: hostID, hours: 1).suffix(60).map { sample in
            guard sample.state == .online else { return nil }
            return (sample.pingMilliseconds ?? sample.connectionReadyMilliseconds).map(Double.init)
        }
        insightsCache.sparklines[hostID] = values
        return values
    }

    func host(id: String) -> FleetHost? {
        hosts.first(where: { $0.id == id })
    }

    /// Things worth acting on, most urgent first.
    var fleetInsights: [FleetInsight] {
        var insights: [FleetInsight] = []
        for host in visibleHosts {
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            let status = FleetConnectionClassifier.status(for: snapshot)
            if status == .offline {
                insights.append(FleetInsight(
                    id: "offline-\(host.id)", level: .critical, systemImage: "wifi.slash",
                    title: "\(host.displayName) is offline", detail: snapshot.detail, hostID: host.id
                ))
            } else if status == .accessIssue {
                insights.append(FleetInsight(
                    id: "access-\(host.id)", level: .warning, systemImage: "lock.trianglebadge.exclamationmark",
                    title: "\(host.displayName) answers ping but not SSH", detail: snapshot.detail, hostID: host.id
                ))
            }
            for service in snapshot.services where service.state.needsAttention {
                insights.append(FleetInsight(
                    id: "service-\(host.id)-\(service.kind.rawValue)", level: .warning,
                    systemImage: service.kind.systemImage,
                    title: "\(service.kind.displayName) needs attention on \(host.displayName)",
                    detail: service.detail, hostID: host.id
                ))
            }
            if let forecast = diskForecast(for: host.id), forecast.isUrgent(withinDays: 30) {
                insights.append(FleetInsight(
                    id: "disk-\(host.id)",
                    level: forecast.isUrgent(withinDays: 7) ? .critical : .warning,
                    systemImage: "internaldrive",
                    title: "\(host.displayName) disk at \(forecast.currentPercent)% and filling",
                    detail: forecast.summary, hostID: host.id
                ))
            } else if let disk = snapshot.diskPercent, disk >= 90, snapshot.state == .online {
                insights.append(FleetInsight(
                    id: "disk-\(host.id)", level: .warning, systemImage: "internaldrive",
                    title: "\(host.displayName) disk is \(disk)% full",
                    detail: "Free space on the root disk before it fills.", hostID: host.id
                ))
            }
            if let failed = snapshot.failedUnitCount, failed > 0, snapshot.state == .online {
                insights.append(FleetInsight(
                    id: "units-\(host.id)", level: .warning, systemImage: "exclamationmark.triangle",
                    title: "\(failed) failed systemd unit\(failed == 1 ? "" : "s") on \(host.displayName)",
                    detail: "Run “Failed systemd units” in Fleet Run to see which.", hostID: host.id
                ))
            }
            if snapshot.restartPending {
                insights.append(FleetInsight(
                    id: "restart-\(host.id)", level: .warning, systemImage: "arrow.clockwise.circle",
                    title: "\(host.displayName) needs a restart",
                    detail: "Installed updates take effect after a reboot.", hostID: host.id
                ))
            }
            let watch = FleetWatchStore.shared
            for job in watch.alertingJobs(hostID: host.id) {
                insights.append(FleetInsight(
                    id: "job-\(host.id)-\(job.id)", level: .warning, systemImage: "calendar.badge.exclamationmark",
                    title: "\(JobWording.issue(job)) on \(host.displayName)",
                    detail: JobWording.reason(job) ?? JobWording.outcomeText(job, now: Date().timeIntervalSince1970), hostID: host.id
                ))
            }
            if !watch.isStale(host.id) {
                let now = Date().timeIntervalSince1970
                for job in watch.readings[host.id]?.jobs ?? [] where JobWording.runningLong(job, now: now) {
                    insights.append(FleetInsight(
                        id: "job-long-\(host.id)-\(job.id)", level: .info, systemImage: "hourglass",
                        title: "\(JobWording.title(job)) is running much longer than usual on \(host.displayName)",
                        detail: JobWording.outcomeText(job, now: now), hostID: host.id
                    ))
                }
            }
            let crashes = watch.recentCrashes(hostID: host.id)
            if let newest = crashes.first {
                insights.append(FleetInsight(
                    id: "crash-\(host.id)", level: .warning, systemImage: "xmark.octagon",
                    title: crashes.count == 1 ? "\(newest.name) crashed on \(host.displayName)"
                        : "\(crashes.count) programs crashed on \(host.displayName)",
                    detail: crashes.prefix(3).map { $0.name + " at " + JobWording.formatted($0.last, "HH:mm", .current) }
                        .joined(separator: " · ") + " · dismiss on its page", hostID: host.id
                ))
            }
            for warning in performanceWarnings(for: host.id) {
                insights.append(FleetInsight(
                    id: "perf-\(host.id)-\(warning.kind.rawValue)", level: .info,
                    systemImage: "gauge.with.dots.needle.67percent",
                    title: "\(host.displayName): \(warning.kind.displayName)",
                    detail: warning.detail, hostID: host.id
                ))
            }
        }
        let updates = codexUpdateCenterSummary.totalUpdateCount
        if updates > 0 {
            insights.append(FleetInsight(
                id: "codex-updates", level: .info, systemImage: "arrow.up.circle",
                title: "\(updates) Codex update\(updates == 1 ? "" : "s") available",
                detail: "Open Updates to review and install.", hostID: nil
            ))
        }
        let linux = linuxUpdateAvailableHosts.count
        if linux > 0 {
            insights.append(FleetInsight(
                id: "linux-updates", level: .info, systemImage: "shippingbox",
                title: "\(linux) Linux machine\(linux == 1 ? " has" : "s have") system updates",
                detail: "Open Updates → Linux to review packages.", hostID: nil
            ))
        }
        func rank(_ level: FleetInsight.Level) -> Int {
            switch level {
            case .critical: 0
            case .warning: 1
            case .info: 2
            }
        }
        return insights.enumerated()
            .sorted { rank($0.element.level) == rank($1.element.level) ? $0.offset < $1.offset : rank($0.element.level) < rank($1.element.level) }
            .map(\.element)
    }

    func copyUptimeReport(hours: Double, windowLabel: String) {
        let rows = visibleHosts.map { host in
            (name: host.displayName, report: uptimeReport(for: host.id, hours: hours, buckets: 48))
        }
        let report = UptimeReportBuilder.build(
            rows: rows,
            windowLabel: windowLabel,
            observer: FleetObserver.currentDisplayName,
            version: FleetlightVersion.currentDisplayLabel,
            now: Date()
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        notice = "Uptime report copied"
    }
}

// MARK: - Fleet Run

struct FleetRunHostResult: Identifiable, Equatable {
    enum Phase: Equatable {
        case running
        case finished(FleetCommandOutcome)
    }

    let id: String
    let displayName: String
    let systemImage: String
    let routeName: String
    var phase: Phase
    var output: String
    var truncated: Bool
    var elapsedMilliseconds: Int?

    var phaseLabel: String {
        switch phase {
        case .running: "Running…"
        case let .finished(outcome): outcome.label
        }
    }
}

struct FleetRunSession: Identifiable, Equatable {
    let id: UUID
    let command: String
    let startedAt: Date
    var results: [FleetRunHostResult]
    var finishedAt: Date?

    var isRunning: Bool { finishedAt == nil }
    var succeededCount: Int { results.filter { $0.phase == .finished(.succeeded) }.count }
    var finishedCount: Int { results.filter { $0.phase != .running }.count }
}

/// Runs one shell command on several fleet machines at once and collects the output.
/// It uses the same batch-mode SSH routes as monitoring: no TTY, no stdin, no stored credentials.
@MainActor
final class FleetRunStore: ObservableObject {
    static let shared = FleetRunStore()

    @Published var commandText = ""
    @Published var selectedHostIDs: Set<String> = []
    @Published var timeoutSeconds: Double = 30
    @Published private(set) var session: FleetRunSession?
    @Published private(set) var history: [String]
    @Published private(set) var savedSnippets: [FleetCommandSnippet]

    private var runTask: Task<Void, Never>?
    private var hasChosenTargets = false

    private init() {
        history = UserDefaults.standard.stringArray(forKey: "fleetRunHistory") ?? []
        savedSnippets = UserDefaults.standard.data(forKey: "fleetRunSnippets")
            .flatMap { try? JSONDecoder().decode([FleetCommandSnippet].self, from: $0) } ?? []
    }

    var isRunning: Bool { session?.isRunning == true }

    /// Machines a command can be sent to right now.
    func runnableHosts(in model: FleetModel) -> [FleetHost] {
        model.hosts.filter { model.snapshots[$0.id]?.state == .online }
    }

    /// Defaults the selection to every online machine until the user picks their own set.
    func syncTargets(with model: FleetModel) {
        let runnable = Set(runnableHosts(in: model).map(\.id))
        if hasChosenTargets {
            selectedHostIDs.formIntersection(Set(model.hosts.map(\.id)))
        } else {
            selectedHostIDs = runnable
        }
    }

    func setTargets(_ ids: Set<String>) {
        hasChosenTargets = true
        selectedHostIDs = ids
    }

    func toggleTarget(_ id: String) {
        hasChosenTargets = true
        if selectedHostIDs.contains(id) { selectedHostIDs.remove(id) } else { selectedHostIDs.insert(id) }
    }

    func targets(in model: FleetModel) -> [FleetHost] {
        runnableHosts(in: model).filter { selectedHostIDs.contains($0.id) }
    }

    func prepare(command: String, hostIDs: Set<String>? = nil) {
        commandText = command
        if let hostIDs { setTargets(hostIDs) }
    }

    /// `onlyHostIDs` pins the run to a set the user already confirmed: a machine in it that has
    /// gone offline is skipped, and one that came online since is never added.
    func run(in model: FleetModel, onlyHostIDs: Set<String>? = nil) {
        guard !isRunning, let command = FleetCommandPolicy.normalized(commandText) else { return }
        let hosts = onlyHostIDs.map { ids in runnableHosts(in: model).filter { ids.contains($0.id) } }
            ?? targets(in: model)
        guard !hosts.isEmpty else { return }
        let timeout = timeoutSeconds
        let jobs: [(host: FleetHost, alias: String, routeName: String)] = hosts.map { host in
            let snapshot = model.snapshots[host.id]
            let alias = snapshot?.routeAlias ?? host.routes.first?.alias ?? host.id
            let routeName = host.isLocal ? "This Mac" : (snapshot?.routeName ?? host.routes.first?.displayName ?? alias)
            return (host, alias, routeName)
        }
        let sessionID = UUID()
        session = FleetRunSession(
            id: sessionID,
            command: command,
            startedAt: Date(),
            results: jobs.map {
                FleetRunHostResult(
                    id: $0.host.id, displayName: $0.host.displayName, systemImage: $0.host.systemImage,
                    routeName: $0.routeName, phase: .running, output: "", truncated: false
                )
            }
        )
        history = FleetCommandPolicy.history(adding: command, to: history)
        UserDefaults.standard.set(history, forKey: "fleetRunHistory")

        runTask = Task { [weak self] in
            await ActivityLogger.shared.append(
                event: "fleet-run-started",
                detail: "hosts=\(jobs.map(\.host.id).joined(separator: ",")); command=\(String(command.prefix(300)))"
            )
            await withTaskGroup(of: (String, CommandResult, Bool).self) { group in
                for job in jobs {
                    group.addTask {
                        let result: CommandResult
                        if job.host.isLocal {
                            result = await CommandRunner.runAsync(
                                executable: "/bin/zsh",
                                arguments: ["-lc", command],
                                timeout: timeout,
                                outputLimitBytes: FleetCommandPolicy.maximumOutputBytes
                            )
                        } else {
                            result = await CommandRunner.runAsync(
                                executable: "/usr/bin/ssh",
                                arguments: SSHCommandArguments.build(
                                    routeAlias: job.alias,
                                    command: command,
                                    connectTimeout: 8,
                                    serverAliveInterval: 15,
                                    serverAliveCountMax: 2
                                ),
                                timeout: timeout + 8,
                                outputLimitBytes: FleetCommandPolicy.maximumOutputBytes
                            )
                        }
                        return (job.host.id, result, job.host.isLocal)
                    }
                }
                for await (hostID, result, isLocal) in group {
                    let cancelled = Task.isCancelled
                    self?.record(result, hostID: hostID, isLocal: isLocal, cancelled: cancelled, sessionID: sessionID)
                }
            }
            self?.finish(sessionID: sessionID)
        }
    }

    func cancel() {
        runTask?.cancel()
    }

    func clearSession() {
        guard !isRunning else { return }
        session = nil
    }

    private func record(_ result: CommandResult, hostID: String, isLocal: Bool, cancelled: Bool, sessionID: UUID) {
        guard var current = session, current.id == sessionID,
              let index = current.results.firstIndex(where: { $0.id == hostID }) else { return }
        let combined = FleetCommandPolicy.combinedOutput(stdout: result.stdout, stderr: result.stderr)
        current.results[index].phase = .finished(
            FleetCommandPolicy.outcome(for: result, isLocal: isLocal, cancelled: cancelled && result.exitCode != 0)
        )
        current.results[index].output = combined.text
        current.results[index].truncated = combined.truncated || result.outputTruncated
        current.results[index].elapsedMilliseconds = result.elapsedMilliseconds
        session = current
    }

    private func finish(sessionID: UUID) {
        guard var current = session, current.id == sessionID else { return }
        for index in current.results.indices where current.results[index].phase == .running {
            current.results[index].phase = .finished(.cancelled)
        }
        current.finishedAt = Date()
        session = current
        runTask = nil
        let summary = "ok=\(current.succeededCount)/\(current.results.count)"
        Task { await ActivityLogger.shared.append(event: "fleet-run-finished", detail: summary) }
    }

    // MARK: Snippets and history

    var allSnippets: [FleetCommandSnippet] { FleetCommandLibrary.builtIn + savedSnippets }

    func saveSnippet(title: String, command: String) {
        guard let command = FleetCommandPolicy.normalized(command) else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = FleetCommandSnippet(
            id: "custom-\(UUID().uuidString)",
            title: trimmedTitle.isEmpty ? String(command.prefix(40)) : trimmedTitle,
            command: command,
            systemImage: "star"
        )
        savedSnippets.append(snippet)
        persistSnippets()
    }

    func removeSnippet(_ snippet: FleetCommandSnippet) {
        savedSnippets.removeAll { $0.id == snippet.id }
        persistSnippets()
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: "fleetRunHistory")
    }

    private func persistSnippets() {
        if let data = try? JSONEncoder().encode(savedSnippets) {
            UserDefaults.standard.set(data, forKey: "fleetRunSnippets")
        }
    }

    func copyReport() {
        guard let session else { return }
        let report = FleetCommandPolicy.report(
            command: session.command,
            results: session.results.map {
                (name: $0.displayName, outcome: $0.phaseLabel, milliseconds: $0.elapsedMilliseconds, output: $0.output)
            },
            observer: FleetObserver.currentDisplayName,
            startedAt: session.startedAt
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }
}
