import AppKit
import FleetlightCore
import Foundation

/// Scheduled jobs, crashes, restarts and installs on every computer, read with the Linux app's own probe
/// (fleetlight-linux probe.py, embedded as `SharedProbeSource`) over each computer's working SSH route, so
/// both apps see the same thing. Also keeps the Timeline and notices when nobody was at this Mac.
@MainActor
final class FleetWatchStore: ObservableObject {
    static let shared = FleetWatchStore()

    @Published private(set) var readings: [String: FleetWatchReading] = [:]
    @Published private(set) var journal = TimelineJournal()
    /// Jobs the user said not to warn about, by computer.
    @Published private(set) var quietJobs: [String: Set<String>] = [:]
    /// Crashes up to this moment were dismissed, by computer.
    @Published private(set) var crashesSeenUntil: [String: Double] = [:]
    /// Why the last reading of a computer failed.
    @Published private(set) var failures: [String: String] = [:]
    @Published private(set) var isChecking = false
    @Published private(set) var lastRoundAt: Date?
    /// The moment a summary of what happened meanwhile starts from, while it is shown.
    @Published private(set) var awaySince: Double?

    /// Every five minutes: jobs and crashes change slowly, and the probe reads the journal.
    static let interval: TimeInterval = 5 * 60
    /// A reading older than this is shown, but what it says is not news.
    static let staleAfter: TimeInterval = 20 * 60
    /// Away from this Mac for this long (locked, displays off, asleep, or Fleetlight not running).
    static let awaySeconds: Double = 15 * 60
    /// How long the "while you were away" line stays.
    static let catchUpSeconds: Double = 2 * 3600

    private weak var model: FleetModel?
    private var loop: Task<Void, Never>?
    private var notifiedJobs: Set<String> = []
    private var lastHere: Double?
    private var leftAt: Double?
    private var awayShownAt: Double?
    private var observers: [NSObjectProtocol] = []
    private let url: URL

    private struct Stored: Codable {
        var readings: [String: FleetWatchReading]
        var journal: TimelineJournal
        var quietJobs: [String: [String]]
        var crashesSeenUntil: [String: Double]
        var notifiedJobs: [String]
        var lastHere: Double?
    }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fleetlight", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("fleet-watch.json")
        if let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            readings = stored.readings
            journal = stored.journal
            quietJobs = stored.quietJobs.mapValues(Set.init)
            crashesSeenUntil = stored.crashesSeenUntil
            notifiedJobs = Set(stored.notifiedJobs)
            lastHere = stored.lastHere
        }
    }

    func start(model: FleetModel) {
        guard loop == nil else { return }
        self.model = model
        watchPresence()
        // Fleetlight runs on demand: the time since it last saw anyone here counts as time away.
        arrived(now: Date().timeIntervalSince1970)
        loop = Task { @MainActor [weak self] in
            // Let the first ordinary refresh find each computer's working route.
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            while !Task.isCancelled {
                await self?.checkNow()
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
            }
        }
    }

    // MARK: Reading the computers

    func checkNow() async {
        guard !isChecking, let model else { return }
        isChecking = true
        defer { isChecking = false }
        let targets: [(FleetHost, String?)] = model.hosts.compactMap { host in
            guard let snapshot = model.snapshots[host.id], snapshot.state == .online else { return nil }
            return (host, host.isLocal ? nil : (snapshot.routeAlias ?? host.routes.first?.alias))
        }
        var fresh: [String: FleetWatchReading] = [:]
        var failed: [String: String] = [:]
        await withTaskGroup(of: (String, Result<FleetWatchReading, ReadFailure>).self) { group in
            for (host, alias) in targets {
                group.addTask { (host.id, await Self.read(host: host, routeAlias: alias)) }
            }
            for await (id, outcome) in group {
                switch outcome {
                case let .success(reading): fresh[id] = reading
                case let .failure(failure): failed[id] = failure.reason
                }
            }
        }
        let now = Date().timeIntervalSince1970
        for (id, reading) in fresh.sorted(by: { $0.key < $1.key }) {
            journal.observe(reading, quiet: quietJobs[id] ?? [], now: now)
            readings[id] = reading
        }
        let known = Set(model.hosts.map(\.id))
        readings = readings.filter { known.contains($0.key) }
        journal.trim(known: known, now: now)
        failures = failed
        lastRoundAt = Date()
        if !failed.isEmpty {
            await ActivityLogger.shared.append(event: "fleet-watch-failed", detail: failed.sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value)" }.joined(separator: "; "))
        }
        await notifyFailedJobs(model: model, now: now)
        save()
    }

    struct ReadFailure: Error {
        let reason: String
    }

    /// Runs the shared probe on one computer and checks its receipt.
    nonisolated static func read(host: FleetHost, routeAlias: String?) async -> Result<FleetWatchReading, ReadFailure> {
        let nonce = UUID().uuidString.lowercased()
        let request = #"{"services":[],"nonce":"\#(nonce)"}"#
        // Homebrew's or the Command Line Tools' Python first: Apple's /usr/bin/python3 can be an installer stub.
        let command = "PATH=/opt/homebrew/bin:/usr/local/bin:/Library/Developer/CommandLineTools/usr/bin:$PATH python3 -c "
            + shellQuote(SharedProbeSource.text) + " " + shellQuote(request)
        let result: CommandResult
        if host.isLocal {
            result = await CommandRunner.runAsync(executable: "/bin/sh", arguments: ["-c", command], timeout: 60,
                                                  outputLimitBytes: 4_000_000)
        } else {
            guard let routeAlias else { return .failure(ReadFailure(reason: "No SSH route")) }
            result = await CommandRunner.runAsync(
                executable: "/usr/bin/ssh",
                arguments: SSHCommandArguments.build(routeAlias: routeAlias, command: command, connectTimeout: 6,
                                                     serverAliveInterval: 10, serverAliveCountMax: 2),
                timeout: 60,
                outputLimitBytes: 4_000_000
            )
        }
        if let reading = FleetWatchReading.parse(output: result.stdout, nonce: nonce, hostID: host.id) {
            return .success(reading)
        }
        if result.timedOut { return .failure(ReadFailure(reason: "Timed out")) }
        let error = result.stderr
        if error.contains("python3") && (error.contains("not found") || error.contains("No such")) {
            return .failure(ReadFailure(reason: "Python 3 is required on this computer"))
        }
        let line = error.split(whereSeparator: \.isNewline).last.map(String.init) ?? "exit \(result.exitCode)"
        return .failure(ReadFailure(reason: String(line.prefix(160))))
    }

    nonisolated static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    // MARK: Questions the pages ask

    func isStale(_ hostID: String, now: Date = Date()) -> Bool {
        guard let reading = readings[hostID] else { return true }
        if model?.snapshots[hostID]?.state != .online { return true }
        return now.timeIntervalSince1970 - reading.checkedAt > Self.staleAfter
    }

    func quiet(_ hostID: String) -> Set<String> { quietJobs[hostID] ?? [] }

    func software(_ companion: CompanionSoftware?, now: Date = Date()) -> CompanionSoftware? {
        companion?.reconciling(with: readings.filter { failures[$0.key] == nil && !isStale($0.key, now: now) },
                               now: now.timeIntervalSince1970)
            .separatingMacUpdates(model?.macUpdateStages.filter { model?.snapshots[$0.key]?.state == .online } ?? [:])
    }

    func jobTable(hosts: [FleetHost], now: Double = Date().timeIntervalSince1970) -> JobTable {
        JobTable(hosts: hosts.compactMap { host in
            guard let jobs = readings[host.id]?.jobs else { return nil }
            return JobHost(id: host.id, name: host.displayName, quiet: quiet(host.id), jobs: jobs, stale: isStale(host.id))
        }, now: now)
    }

    /// Failed jobs that warn, by computer, for the overview's list and the notifications.
    func alertingJobs(hostID: String, now: Double = Date().timeIntervalSince1970) -> [ScheduledJob] {
        guard !isStale(hostID) else { return [] }
        return (readings[hostID]?.jobs ?? []).filter { JobWording.alerting($0, quiet: quiet(hostID), now: now) }
    }

    func setWarns(_ warns: Bool, jobID: String, hostID: String) {
        var set = quietJobs[hostID] ?? []
        if warns { set.remove(jobID) } else { set.insert(jobID) }
        quietJobs[hostID] = set.isEmpty ? nil : set
        if !warns { notifiedJobs.remove(hostID + "\u{1F}" + jobID) }
        save()
    }

    /// Crashes in the last day that were not dismissed.
    func recentCrashes(hostID: String, now: Double = Date().timeIntervalSince1970) -> [CrashGroup] {
        CrashWording.recent(readings[hostID]?.crashes?.items ?? [], seenUntil: crashesSeenUntil[hostID] ?? 0, now: now)
    }

    func dismissCrashes(hostID: String) {
        crashesSeenUntil[hostID] = Date().timeIntervalSince1970
        save()
    }

    /// The Timeline: what the probe saw, with the outages and problems this Mac recorded as incidents.
    func timelineEntries(incidents: [IncidentEvent], known: Set<String>) -> [TimelineEntry] {
        let since = Date().timeIntervalSince1970 - TimelineJournal.keep
        let recorded: [TimelineEntry] = incidents.compactMap { incident in
            let time = incident.timestamp.timeIntervalSince1970
            guard time >= since else { return nil }
            switch incident.kind {
            case .hostDown:
                return TimelineEntry(time: time, host: incident.hostID, kind: "offline", title: "Went offline", detail: incident.detail)
            case .hostRecovered:
                return TimelineEntry(time: time, host: incident.hostID, kind: "online", title: "Back online", detail: incident.detail)
            case .serviceAttention, .diskWarning, .performanceAttention, .wakeUnverified:
                return TimelineEntry(time: time, host: incident.hostID, kind: "problem", title: incident.title, detail: incident.detail)
            case .serviceRecovered, .performanceRecovered:
                return TimelineEntry(time: time, host: incident.hostID, kind: "cleared", title: incident.title, detail: incident.detail)
            case .brief:
                return TimelineEntry(time: time, host: incident.hostID, kind: "brief", title: incident.title, detail: incident.detail)
            case .routeChanged, .wakeVerified:
                return nil
            }
        }
        return (journal.entries + recorded).filter { known.contains($0.host) }
    }

    // MARK: Notifications

    /// One notification per failing job, worded the same until it succeeds again.
    private func notifyFailedJobs(model: FleetModel, now: Double) async {
        var alerting: Set<String> = []
        for host in model.hosts {
            for job in alertingJobs(hostID: host.id, now: now) {
                let key = host.id + "\u{1F}" + job.id
                alerting.insert(key)
                guard !notifiedJobs.contains(key) else { continue }
                notifiedJobs.insert(key)
                await model.postNotification(
                    title: "\(host.displayName): \(JobWording.issue(job))",
                    body: JobWording.reason(job) ?? JobWording.outcomeText(job, now: now),
                    host: host.id,
                    event: "scheduled-job-failed"
                )
            }
        }
        // A job that recovered warns again the next time it fails; a computer not read this round keeps its mark.
        notifiedJobs = notifiedJobs.filter { key in
            let host = String(key.split(separator: "\u{1F}", maxSplits: 1).first ?? "")
            return alerting.contains(key) || isStale(host)
        }
    }

    // MARK: While you were away

    private func watchPresence() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FleetWatchStore.shared.left(now: Date().timeIntervalSince1970) }
            })
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FleetWatchStore.shared.cameBackIfUnlocked() }
            })
        }
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FleetWatchStore.shared.left(now: Date().timeIntervalSince1970) }
        })
        observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FleetWatchStore.shared.arrived(now: Date().timeIntervalSince1970) }
        })
        // While someone is here, remember it now and then, so a crash or a quit still knows when they left.
        Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                if FleetWatchStore.shared.leftAt == nil { FleetWatchStore.shared.lastHere = Date().timeIntervalSince1970; FleetWatchStore.shared.save() }
            }
        }
    }

    private var screenLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func cameBackIfUnlocked() {
        // Waking to the lock screen is not coming back; unlocking is.
        guard !screenLocked else { return }
        arrived(now: Date().timeIntervalSince1970)
    }

    private func left(now: Double) {
        guard leftAt == nil else { return }
        leftAt = now
        lastHere = now
        save()
    }

    private func arrived(now: Double) {
        let since = leftAt ?? lastHere
        leftAt = nil
        if let since, now - since >= Self.awaySeconds {
            awaySince = since
            awayShownAt = now
        }
        lastHere = now
        save()
    }

    /// The moment the current summary starts from, or nil when there is none to show.
    func catchingUp(now: Double = Date().timeIntervalSince1970) -> Double? {
        guard let since = awaySince, let shown = awayShownAt, now - shown < Self.catchUpSeconds,
              now - since < TimelineJournal.keep else { return nil }
        return since
    }

    func dismissCatchUp() {
        awaySince = nil
        awayShownAt = nil
    }

    // MARK: Storage

    private func save() {
        let stored = Stored(readings: readings, journal: journal, quietJobs: quietJobs.mapValues { Array($0).sorted() },
                            crashesSeenUntil: crashesSeenUntil, notifiedJobs: Array(notifiedJobs).sorted(), lastHere: lastHere)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
