import Charts
import SwiftUI
import FleetlightCore

struct HostView: View {
    var hostId: String
    @Environment(FleetStore.self) private var store

    var body: some View {
        if let feed = store.feed, let host = feed.host(hostId) {
            HostDetail(feed: feed, host: host)
        } else {
            ContentUnavailableView("Not in the fleet", systemImage: "questionmark.circle",
                                   description: Text("The observer no longer lists this computer."))
        }
    }
}

private struct HostDetail: View {
    var feed: MobileFeed
    var host: FleetHost

    var body: some View {
        List {
            header
            attention
            watching
            resources
            system
            activity
            pressure
            storage
            programs
            stability
            jobs
            applications
            linux
            services
            trends
            recent
        }
        .listStyle(.insetGrouped)
        .navigationTitle(host.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        Section {
            HStack(spacing: 12) {
                StatusDot(color: Palette.of(host.state), size: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Wording.state(host.state)).font(.headline)
                    Text([host.systemRelease, host.checkedAt.map { "checked " + Wording.ago($0) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let health = host.health { Pill(text: "Health \(health)", color: Palette.usage(Double(100 - health), warn: 20, bad: 40)) }
            }
            if let detail = host.detail, host.state != .online { Text(detail).font(.callout).foregroundStyle(.secondary) }
            if host.availability.contains(where: { $0 != nil }) {
                VStack(alignment: .leading, spacing: 6) {
                    AvailabilityStrip(slots: host.availability)
                    Text("Reachability over the last day, by the hour").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var attention: some View {
        let unhealthy = host.services.filter { !$0.healthy }
        if !host.warnings.isEmpty || !unhealthy.isEmpty {
            Section("Needs attention") {
                ForEach(host.warnings, id: \.self) { warning in
                    Label { Text(warning.detail.map { "\(warning.title): \($0)" } ?? warning.title) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.attention)
                    }
                }
                ForEach(unhealthy, id: \.self) { service in
                    Label { Text("\(service.name): \(service.detail ?? service.state)") } icon: {
                        Image(systemName: "bolt.horizontal.circle").foregroundStyle(Palette.attention)
                    }
                }
            }
        }
    }

    /// What the observer has seen but not alerted for yet: a connection it is retrying, and problems still settling.
    @ViewBuilder private var watching: some View {
        if host.retrying || !host.settling.isEmpty {
            Section {
                if let retrying = host.retryingLine() {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(retrying)
                            if let detail = host.reachability?.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    } icon: {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                    }
                }
                ForEach(host.settling, id: \.self) { problem in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.title)
                            if let seen = problem.seenFor(at: feed.generatedAt) { Text(seen).font(.caption).foregroundStyle(.secondary) }
                        }
                    } icon: {
                        Image(systemName: "eye").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Watching")
            } footer: {
                if let hold = feed.holdSentence { Text(hold) }
            }
        }
    }

    @ViewBuilder private var resources: some View {
        if host.state.reachable {
            Section("Resources") {
                MeterBar(label: "CPU", percent: host.cpuPercent.map(Double.init),
                         detail: [host.cpuCount.map { "\($0) CPUs" }, host.loadAverage.map { String(format: "load %.2f", $0) }]
                            .compactMap { $0 }.joined(separator: " · "), warn: 75, bad: 92)
                MeterBar(label: "Memory", percent: host.memoryPercent.map(Double.init),
                         detail: host.memoryTotalBytes.map { "\(Wording.bytes(host.memoryUsedBytes)) of \(Wording.bytes($0))" }, bad: 95)
                MeterBar(label: "Root disk", percent: host.diskPercent.map(Double.init),
                         detail: host.diskTotalBytes.map { "\(Wording.bytes(host.diskFreeBytes)) free of \(Wording.bytes($0))" })
                if let swap = host.swapTotalBytes, swap > 0 {
                    MeterBar(label: "Swap", percent: host.swapPercent.map(Double.init),
                             detail: "\(Wording.bytes(host.swapUsedBytes)) of \(Wording.bytes(swap))")
                }
                if let temperature = host.cpuTemperatureCelsius {
                    LabeledRow(title: "Temperature", value: "\(temperature) °C", systemImage: "thermometer.medium")
                }
                if let battery = host.batteryPercent {
                    LabeledRow(title: "Battery", value: ["\(battery)%", host.batteryState, host.batteryTemperatureCelsius.map { "\($0) °C" }]
                        .compactMap { $0 }.joined(separator: " · "), systemImage: "battery.75percent")
                }
                if let fan = host.fan { LabeledRow(title: "Fan", value: fan.capitalized, systemImage: "fan") }
            }
        }
    }

    private var system: some View {
        Section("System") {
            if let os = host.systemRelease { LabeledRow(title: "System", value: os) }
            if let update = host.systemUpdate { SystemUpdateRow(update: update, mac: host.isMac) }
            if let kernel = host.kernel { LabeledRow(title: "Kernel", value: kernel) }
            if let architecture = host.architecture { LabeledRow(title: "Architecture", value: architecture) }
            if let uptime = host.uptimeSeconds { LabeledRow(title: "Up for", value: Wording.duration(Double(uptime))) }
            if let boot = host.bootDescription { LabeledRow(title: "Started", value: boot) }
            if let interface = host.networkInterface {
                LabeledRow(title: "Network", value: interface + (host.networkWireless == true ? " · wireless" : ""))
            }
            if let probe = host.fullProbeMs { LabeledRow(title: "Last check took", value: String(format: "%.1f s", Double(probe) / 1000)) }
            if let version = host.fleetlightVersion { LabeledRow(title: "Fleetlight", value: version) }
        }
    }

    @ViewBuilder private var activity: some View {
        if let presence = host.presence, presence.summary != nil || !presence.rows.isEmpty {
            Section("Activity") {
                if let summary = presence.summary {
                    Label(summary, systemImage: presence.inUse ? "person.fill" : "person")
                }
                ForEach(presence.rows, id: \.self) { row in
                    LabeledRow(title: row.title, value: row.detail ?? "", systemImage: row.active ? "dot.radiowaves.left.and.right" : nil)
                }
            }
        }
    }

    @ViewBuilder private var pressure: some View {
        if !host.pressure.isEmpty {
            Section {
                ForEach(host.pressure, id: \.self) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(row.name)
                            Spacer()
                            Text(row.percent.map { String(format: "%.1f%%", $0) } ?? "—").monospacedDigit()
                                .foregroundStyle(Palette.tone(row.level == "ok" ? "good" : row.level))
                        }
                        if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: {
                Text("Pressure")
            } footer: {
                Text("Share of time tasks were stalled waiting, over the last minute.")
            }
        }
    }

    @ViewBuilder private var storage: some View {
        if host.storage.count > 1 || host.storage.contains(where: \.memory) {
            Section("Storage") {
                ForEach(host.storage, id: \.self) { volume in
                    MeterBar(label: volume.mount, percent: volume.percent.map(Double.init),
                             detail: "\(Wording.bytes(volume.freeBytes)) free" + (volume.memory ? " · in memory" : ""))
                }
            }
        }
    }

    @ViewBuilder private var programs: some View {
        if !host.topCpu.isEmpty || !host.topMemory.isEmpty {
            Section("Programs") {
                ForEach(host.topCpu, id: \.self) { program in
                    LabeledRow(title: program.name, value: "CPU \(program.percent ?? 0)%", systemImage: "cpu")
                }
                ForEach(host.topMemory, id: \.self) { program in
                    LabeledRow(title: program.name + ((program.count ?? 1) > 1 ? " ×\(program.count ?? 1)" : ""),
                               value: Wording.bytes(program.bytes), systemImage: "memorychip")
                }
            }
        }
    }

    @ViewBuilder private var stability: some View {
        if let stability = host.stability {
            Section {
                if stability.crashes.isEmpty {
                    LabeledRow(title: "Crashes", value: stability.crashCount.map { $0 == 0 ? "None" : "\($0)" } ?? "None")
                }
                ForEach(stability.crashes, id: \.self) { crash in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(crash.name + (crash.count > 1 ? " ×\(crash.count)" : "")).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(Wording.ago(crash.lastAt)).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach([crash.reason, crash.command, crash.origin].compactMap { $0 }, id: \.self) {
                            Text($0).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                }
                if let oom = stability.oomKills {
                    LabeledRow(title: "Out of memory", value: oom == 0 ? "No programs killed" : "\(oom) killed")
                }
                if let errors = stability.loggedErrors {
                    LabeledRow(title: "Logged errors", value: "\(errors)\(stability.loggedErrorsCapped ? "+" : "")"
                               + (stability.loggedErrorSources.map { " · \($0)" } ?? ""))
                }
            } header: {
                Text("Stability")
            } footer: {
                if let since = stability.since { Text("Since the computer started, \(Wording.ago(since))") }
            }
        }
    }

    @ViewBuilder private var jobs: some View {
        jobSection("Backups", jobs: host.scheduledJobs.filter { $0.backup != nil })
        jobSection("Scheduled jobs", jobs: host.scheduledJobs.filter { $0.backup == nil })
    }

    @ViewBuilder private func jobSection(_ title: String, jobs: [ScheduledJob]) -> some View {
        if !jobs.isEmpty {
            Section(title) {
                ForEach(jobs) { job in
                    HStack(alignment: .top, spacing: 10) {
                        StatusDot(color: jobColor(job)).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.name).font(.subheadline.weight(.semibold))
                            if let backup = job.backup { BackupDetails(backup: backup) }
                            let schedule = job.schedule.map { job.backup == nil ? $0 : "Check · " + $0 }
                            Text([schedule, job.nextRunAt.map { "next " + Wording.ago($0) }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            if let detail = job.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                            if let reason = job.reason { Text(reason).font(.caption.monospaced()).foregroundStyle(Palette.attention).lineLimit(3) }
                            if job.quiet { Text("Not warned about").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
    }

    private func jobColor(_ job: ScheduledJob) -> Color {
        if job.alerting || job.runningLong { return Palette.attention }
        if job.state == "running" { return Palette.away }
        if let backup = job.backup, backup.status != "verified" { return .secondary }
        if job.state == "ok" { return Palette.good }
        if job.lastResult == "failed" { return Palette.attention.opacity(0.5) }
        return .gray
    }

    @ViewBuilder private var applications: some View {
        if !host.applications.isEmpty {
            Section("Applications") {
                ForEach(host.applications, id: \.self) { app in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(app.name)
                            Spacer()
                            Text(app.installed ?? "Not installed").monospacedDigit().foregroundStyle(appColor(app.tone))
                        }
                        let extra = [app.latest.flatMap { $0 != app.installed ? "newest \($0)" : nil }, app.detail].compactMap { $0 }
                        if !extra.isEmpty { Text(extra.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func appColor(_ tone: String) -> Color {
        switch tone {
        case "current": return .secondary
        case "ready": return Palette.good
        case "stuck": return Palette.attention
        default: return .secondary
        }
    }

    @ViewBuilder private var linux: some View {
        if let update = feed.linuxUpdates.first(where: { $0.hostId == host.id }) {
            Section("Linux updates") {
                LabeledRow(title: "Packages", value: update.detail ?? (update.availableCount == 0 ? "Up to date" : "\(update.availableCount) waiting"))
                if update.restartRequired { LabeledRow(title: "Restart", value: update.restartDetail ?? "Required") }
                if !update.packages.isEmpty {
                    DisclosureGroup("\(update.packages.count) package\(update.packages.count == 1 ? "" : "s")") {
                        ForEach(update.packages, id: \.self) { Text($0).font(.caption.monospaced()) }
                    }
                }
                ForEach(update.held, id: \.self) { held in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(held.change + " · held back").font(.subheadline)
                        if let reason = held.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var services: some View {
        if !host.services.isEmpty || !host.failedUnits.isEmpty {
            Section("Services") {
                ForEach(host.services, id: \.self) { service in
                    HStack {
                        StatusDot(color: service.healthy ? Palette.good : Palette.attention)
                        Text(service.name)
                        Spacer()
                        Text(service.detail ?? service.state).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !host.failedUnits.isEmpty {
                    LabeledRow(title: "Failed units", value: host.failedUnits.joined(separator: ", "))
                }
            }
        }
    }

    @ViewBuilder private var trends: some View {
        let points = feed.metrics.filter { $0.hostId == host.id }.sorted { $0.capturedAt < $1.capturedAt }
        if points.count > 2 {
            Section("Last \(feed.metricsWindowHours ?? 24) hours") {
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        if let memory = point.memoryPercent {
                            LineMark(x: .value("Time", point.capturedAt), y: .value("Percent", memory))
                                .foregroundStyle(by: .value("Measure", "Memory"))
                        }
                        if let disk = point.diskPercent {
                            LineMark(x: .value("Time", point.capturedAt), y: .value("Percent", disk))
                                .foregroundStyle(by: .value("Measure", "Disk"))
                        }
                    }
                }
                .chartForegroundStyleScale(["Memory": Palette.away, "Disk": Palette.good])
                .chartYScale(domain: 0...100)
                .frame(height: 160)
            }
        }
    }

    @ViewBuilder private var recent: some View {
        let events = feed.incidents.filter { $0.hostId == host.id }.sorted { $0.startedAt > $1.startedAt }.prefix(8)
        if !events.isEmpty {
            Section("Recent events") {
                ForEach(Array(events)) { EventRow(incident: $0, showHost: false) }
            }
        }
    }

    private var shareText: String {
        var lines = ["\(host.name): \(Wording.state(host.state))"]
        if let retrying = host.retryingLine() { lines.append(retrying) }
        if let os = host.systemLine ?? host.operatingSystem { lines.append(os) }
        if let cpu = host.cpuPercent, let memory = host.memoryPercent, let disk = host.diskPercent {
            lines.append("CPU \(cpu)% · memory \(memory)% · disk \(disk)%")
        }
        lines += host.warnings.map(\.title)
        if let watching = host.watchingLine(at: feed.generatedAt) { lines.append(watching) }
        lines.append("From \(feed.observer.name), \(Wording.ago(feed.generatedAt))")
        return lines.joined(separator: "\n")
    }
}

/// The operating system's updates on a computer's page: what is waiting, who installs it, and when it was checked.
private struct SystemUpdateRow: View {
    var update: SystemUpdate
    var mac: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Updates")
                Spacer(minLength: 12)
                Text(update.status).foregroundStyle(Palette.system(update.tone)).multilineTextAlignment(.trailing)
            }
            if let installer = update.installerLine(mac: mac) { Text(installer).font(.caption).foregroundStyle(.secondary) }
            if let detail = update.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            ForEach(update.items, id: \.self) { item in
                Label(item, systemImage: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
            }
            if let restart = update.restartLine(mac: mac) {
                Label(restart, systemImage: "arrow.clockwise.circle").font(.caption).foregroundStyle(.secondary)
            }
            if let checked = update.checkedAt {
                Text("Checked " + Wording.ago(checked)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct BackupDetails: View {
    let backup: BackupCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(backup.label).fontWeight(.semibold)
                .foregroundStyle(backup.status == "verified" ? Palette.good : Color.secondary)
            if let point = backup.backupAt {
                let label = backup.kind == "provider" ? "Restore point" : "Backup"
                Text(label + " · " + point.formatted(date: .abbreviated, time: .shortened))
            }
            if let verified = backup.verifiedAt {
                Text("Last verified · " + verified.formatted(date: .abbreviated, time: .shortened))
            }
            if let check = backup.checkedAt, check != backup.verifiedAt {
                Text("Last check · " + check.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
