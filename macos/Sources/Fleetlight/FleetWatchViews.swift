import AppKit
import FleetlightCore
import SwiftUI

// The Linux app's Scheduled jobs, Timeline and Software pages, the "while you were away" line, and the
// jobs and crashes on each computer's page.

private func toneColor(_ tone: JobWording.Tone) -> Color {
    switch tone {
    case .warning: .orange
    case .accent: .accentColor
    case .good: .green
    case .none: Color.secondary.opacity(0.5)
    }
}

private func clock(_ moment: Double, _ format: String = "HH:mm") -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = format
    return formatter.string(from: Date(timeIntervalSince1970: moment))
}

private struct HeroCard<Stats: View>: View {
    let systemImage: String
    let eyebrow: String
    let title: String
    let lines: [String]
    let attention: Bool
    @ViewBuilder var stats: () -> Stats

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(attention ? Color.orange : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background((attention ? Color.orange : Color.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(eyebrow.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(attention ? Color.orange : Color.primary)
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            stats()
        }
        .flCard(padding: 16, tint: attention ? .orange : nil)
    }
}

// MARK: - Scheduled jobs

/// One job: what it is, when it runs, how the last run went, and why it failed.
struct JobRowView: View {
    let job: ScheduledJob
    var hostName: String?
    var tone: JobWording.Tone
    var alerting: Bool
    var quietReason: String?
    var warns: Binding<Bool>?
    var now: Double
    var stale = false

    @ViewBuilder private func backupDetails(_ check: BackupCheck) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: check.kind == "provider" ? "cloud" : "externaldrive")
                Text(stale ? "Last known · " + check.label : check.label).fontWeight(.semibold)
                if let point = check.backupAt {
                    Text((check.kind == "provider" ? "Restore point · " : "Backup · ") +
                         point.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.primary)
                }
            }
            .foregroundStyle(stale ? Color.secondary : alerting ? Color.orange :
                             check.status == "verified" ? Color.green : Color.secondary)
            if let verified = check.verifiedAt {
                Text("Last verified · " + verified.formatted(date: .abbreviated, time: .shortened))
            }
            if let attempt = check.checkedAt, attempt != check.verifiedAt {
                Text("Last check · " + attempt.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(toneColor(tone)).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(JobWording.title(job)).font(.callout.weight(.medium)).lineLimit(2)
                    if let hostName {
                        Text(hostName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let backup = job.backup { backupDetails(backup) }
                Text([job.backup == nil ? nil : "Check", JobWording.scheduleText(job), JobWording.nextText(job, now: now)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if job.backup == nil || job.state == "failed" || JobWording.running(job) {
                    Text(JobWording.outcomeText(job, now: now))
                        .font(.caption)
                        .foregroundStyle(alerting || JobWording.runningLong(job, now: now) ? Color.orange : Color.secondary)
                }
                if let reason = JobWording.reason(job) {
                    Text(reason)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(alerting ? Color.orange : Color.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let quietReason, job.state == "failed", !alerting {
                    Text(quietReason).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            if let warns {
                Toggle("Warn when it fails", isOn: warns)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .fixedSize()
                    .help("A failure of this job puts the computer on the attention list and sends one notification")
            }
        }
        .padding(.vertical, 4)
        .help(job.id)
    }
}

struct ScheduledJobsPage: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var watch = FleetWatchStore.shared
    @State private var showSystem = false

    var body: some View {
        let now = Date().timeIntervalSince1970
        let table = watch.jobTable(hosts: model.visibleHosts, now: now)
        VStack(spacing: 0) {
            DashboardPageHeader(title: "Scheduled jobs", subtitle: "Timers and scheduled agents on every computer") {
                Button {
                    Task { await watch.checkNow() }
                } label: {
                    Label(watch.isChecking ? "Checking…" : "Check Now", systemImage: "arrow.clockwise")
                }
                .disabled(watch.isChecking)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero(table, now: now)
                    let urgent = table.rows.filter { $0.alerting || $0.long }
                    if !urgent.isEmpty {
                        section("Needs a look", rows: urgent, now: now, showHost: true)
                    }
                    let running = table.rows.filter { $0.running && !$0.long && !$0.alerting }
                    if !running.isEmpty {
                        section("Running now", rows: running, now: now, showHost: true)
                    }
                    let backups = table.rows.filter { $0.job.backup != nil && !$0.alerting && !$0.long && !$0.running }
                    if !backups.isEmpty {
                        section("Backups", rows: backups, now: now, showHost: true)
                    }
                    ForEach(model.visibleHosts) { host in
                        let own = table.rows.filter { $0.hostID == host.id && $0.own && $0.job.backup == nil }
                        if !own.isEmpty {
                            section(host.displayName + (watch.isStale(host.id) ? " · last known" : ""), rows: own, now: now,
                                    showHost: false, hostID: host.id)
                        }
                    }
                    let system = table.rows.filter { !$0.own && $0.job.backup == nil }
                    if !system.isEmpty {
                        DisclosureGroup(isExpanded: $showSystem) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(system) { row in
                                    JobRowView(job: row.job, hostName: row.hostName, tone: rowTone(row, now: now), alerting: row.alerting,
                                               quietReason: JobWording.unwarned(row.job, now: now), now: now)
                                    Divider().opacity(0.4)
                                }
                            }
                            .padding(.top, 6)
                        } label: {
                            Text("Jobs that come with the system · \(system.count)").font(.headline)
                        }
                        .flCard(padding: 14)
                    }
                    if !watch.failures.isEmpty {
                        Text("Not read this time: " + watch.failures.sorted { $0.key < $1.key }
                            .map { (model.host(id: $0.key)?.displayName ?? $0.key) + " (" + $0.value + ")" }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func rowTone(_ row: JobRow, now: Double) -> JobWording.Tone {
        row.stale ? .none : JobWording.tone(row.job, quiet: watch.quiet(row.hostID), now: now)
    }

    private func hero(_ table: JobTable, now: Double) -> some View {
        let headline = table.headline
        var lines: [String] = []
        if let next = table.next, let moment = next.job.next {
            lines.append("Next: " + JobWording.title(next.job) + " on " + next.hostName + " " + (JobWording.whenText(moment, now: now) ?? ""))
        }
        lines.append("\(table.computers) computer\(table.computers == 1 ? "" : "s") report scheduled jobs"
            + (watch.lastRoundAt.map { " · read " + clock($0.timeIntervalSince1970) } ?? " · reading…"))
        return HeroCard(systemImage: "calendar.badge.clock", eyebrow: "Scheduled jobs", title: headline.text, lines: lines,
                        attention: headline.attention) {
            HStack(spacing: 10) {
                FLStatTile(title: "Failing", value: "\(table.failed)", caption: table.quiet > 0 ? "\(table.quiet) not warned about" : nil,
                           systemImage: "exclamationmark.triangle.fill", tint: table.failed > 0 ? .orange : .secondary)
                FLStatTile(title: "Running", value: "\(table.running)", caption: table.long > 0 ? "\(table.long) much longer than usual" : nil,
                           systemImage: "play.circle.fill", tint: table.long > 0 ? .orange : .accentColor)
                FLStatTile(title: "Due in 24 h", value: "\(table.due)", systemImage: "clock.fill", tint: .blue)
                FLStatTile(title: "Custom jobs", value: "\(table.own)", caption: "of \(table.rows.count)", systemImage: "calendar.badge.clock", tint: .secondary)
                    .help("Jobs configured on each computer, whoever set them up.")
            }
        }
    }

    private func section(_ title: String, rows: [JobRow], now: Double, showHost: Bool, hostID: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let hostID {
                    Button("Open \(model.host(id: hostID)?.displayName ?? "computer")") { navigation.go(.machine(hostID)) }
                        .buttonStyle(.link).font(.caption)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    JobRowView(
                        job: row.job, hostName: showHost ? row.hostName : nil, tone: rowTone(row, now: now), alerting: row.alerting,
                        quietReason: watch.quiet(row.hostID).contains(row.job.id) ? "Not warned about: switched off on its computer's page"
                            : JobWording.unwarned(row.job, now: now),
                        warns: Binding(
                            get: { !watch.quiet(row.hostID).contains(row.job.id) },
                            set: { watch.setWarns($0, jobID: row.job.id, hostID: row.hostID) }
                        ),
                        now: now, stale: row.stale
                    )
                    .contextMenu { Button("Open \(row.hostName)") { navigation.go(.machine(row.hostID)) } }
                    if row.id != rows.last?.id { Divider().opacity(0.4) }
                }
            }
        }
        .flCard(padding: 14)
    }
}

/// A computer's own jobs and any that failed, then the system's, with a switch to stop warning about one.
struct MachineJobsSection: View {
    let host: FleetHost
    @ObservedObject private var watch = FleetWatchStore.shared
    @State private var showSystem = false

    var body: some View {
        let now = Date().timeIntervalSince1970
        if let jobs = watch.readings[host.id]?.jobs, !jobs.isEmpty {
            let notable = jobs.filter { JobWording.notable($0, now: now) }
            let rest = jobs.filter { !JobWording.notable($0, now: now) }
            let stale = watch.isStale(host.id)
            VStack(alignment: .leading, spacing: 8) {
                FLSectionHeader(
                    title: "Scheduled jobs",
                    subtitle: "\(jobs.count) job\(jobs.count == 1 ? "" : "s")"
                        + (watch.readings[host.id].map { " · read " + clock($0.checkedAt) } ?? "") + (stale ? " · last known" : "")
                )
                ForEach(notable) { job in
                    JobRowView(
                        job: job, tone: stale ? .none : JobWording.tone(job, quiet: watch.quiet(host.id), now: now),
                        alerting: !stale && JobWording.alerting(job, quiet: watch.quiet(host.id), now: now),
                        quietReason: JobWording.unwarned(job, now: now),
                        warns: Binding(get: { !watch.quiet(host.id).contains(job.id) },
                                       set: { watch.setWarns($0, jobID: job.id, hostID: host.id) }),
                        now: now, stale: stale
                    )
                }
                if !rest.isEmpty {
                    DisclosureGroup("Jobs that come with the system · \(rest.count)", isExpanded: $showSystem) {
                        ForEach(rest) { job in
                            JobRowView(job: job, tone: stale ? .none : JobWording.tone(job, now: now), alerting: false,
                                       quietReason: nil, now: now)
                        }
                    }
                    .font(.callout)
                }
            }
            .flCard(padding: 14)
        }
    }
}

// MARK: - Crashes

/// Programs that crashed since the computer started: how each stopped, what it was running, where it was started.
struct MachineCrashesSection: View {
    let host: FleetHost
    @ObservedObject private var watch = FleetWatchStore.shared
    @State private var copied: String?

    var body: some View {
        let now = Date().timeIntervalSince1970
        if let reading = watch.readings[host.id], let crashes = reading.crashes,
           !crashes.items.isEmpty || (crashes.oomKills ?? 0) > 0 {
            let groups = CrashWording.groups(crashes.items)
            let recent = watch.recentCrashes(hostID: host.id, now: now)
            VStack(alignment: .leading, spacing: 8) {
                FLSectionHeader(
                    title: "Crashes since it started",
                    subtitle: crashes.since.map { "Since " + (JobWording.whenText($0, now: now) ?? "start-up") } ?? nil
                ) {
                    if !recent.isEmpty {
                        Button("Dismiss") { watch.dismissCrashes(hostID: host.id) }
                            .help("Stop counting these crashes as a problem; newer ones still will")
                    }
                }
                ForEach(groups) { group in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(recent.contains { $0.id == group.id } ? Color.orange : Color.secondary)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name + (group.count > 1 ? " · \(group.count) times" : ""))
                                .font(.callout.weight(.medium))
                            Text("Last " + (JobWording.whenText(group.last, now: now) ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                            let cause = CrashWording.cause(group)
                            if !cause.isEmpty {
                                Text(cause).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Button(copied == group.id ? "Copied" : "Copy") {
                            let text = CrashWording.report(hostName: host.displayName, system: reading.system, group: group)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                            copied = group.id
                        }
                        .controlSize(.small)
                        .help("Copy the crash as text, to paste where it can be diagnosed")
                    }
                }
                if crashes.count > crashes.items.count {
                    Text("and \(crashes.count - crashes.items.count) older").font(.caption).foregroundStyle(.secondary)
                }
                if let kills = crashes.oomKills, kills > 0 {
                    Label("\(kills) program\(kills == 1 ? " was" : "s were") killed because memory ran out", systemImage: "memorychip")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .flCard(padding: 14)
        }
    }
}

// MARK: - Timeline

struct TimelinePage: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var watch = FleetWatchStore.shared
    @State private var filter = "all"
    @State private var hostFilter: String = ""

    private var names: [String: String] { Dictionary(uniqueKeysWithValues: model.hosts.map { ($0.id, $0.displayName) }) }

    var body: some View {
        let now = Date().timeIntervalSince1970
        let entries = watch.timelineEntries(incidents: model.incidents, known: Set(model.hosts.map(\.id)))
        let shown = TimelineWording.matching(entries, filter: filter, host: hostFilter.isEmpty ? nil : hostFilter)
        let days = TimelineWording.days(TimelineWording.fold(shown, names: names), now: now)
        let since = watch.catchingUp(now: now)
        VStack(spacing: 0) {
            DashboardPageHeader(title: "Timeline", subtitle: "What happened across the fleet") {
                Picker("Computer", selection: $hostFilter) {
                    Text("All computers").tag("")
                    ForEach(model.hosts) { Text($0.displayName).tag($0.id) }
                }
                .fixedSize()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero(entries, since: since, now: now)
                    Picker("Show", selection: $filter) {
                        ForEach(TimelineWording.filters) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if days.isEmpty {
                        Text("Nothing to show yet. Fleetlight writes down crashes, restarts, installs and problems as its checks find them, and keeps them for two weeks.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    // The moment you left goes before the first thing that happened earlier.
                    let markerBefore = since.flatMap { moment in days.flatMap(\.rows).first { $0.time < moment }?.id }
                    ForEach(days, id: \.label) { day in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(day.label).font(.headline).padding(.bottom, 2)
                            ForEach(day.rows) { row in
                                if row.id == markerBefore, let since { marker(since) }
                                rowView(row)
                            }
                        }
                        .flCard(padding: 14)
                    }
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func marker(_ moment: Double) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.accentColor).frame(height: 1)
            Text("You left at " + clock(moment)).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor).fixedSize()
            Rectangle().fill(Color.accentColor).frame(height: 1)
        }
        .padding(.vertical, 4)
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind {
        case "problem", "crash": .orange
        case "cleared", "online": .green
        case "install", "restart": .accentColor
        default: Color.secondary.opacity(0.6)
        }
    }

    private func rowView(_ row: TimelineWording.Row) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(clock(row.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            Circle().fill(kindColor(row.kind)).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                let brief = row.kind == "brief" ? TimelineWording.briefText(row) : nil
                Text(brief?.title ?? (row.title + (row.times > 1 ? " · \(row.times) times" : ""))).font(.callout)
                Text(row.where_).font(.caption).foregroundStyle(.secondary)
                let detail = brief?.detail ?? row.detail
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { if row.hosts.count == 1, let host = row.hosts.first { navigation.go(.machine(host)) } }
        .help(row.hosts.count == 1 ? "Open \(names[row.hosts[0]] ?? row.hosts[0])" : row.where_)
    }

    private func hero(_ entries: [TimelineEntry], since: Double?, now: Double) -> some View {
        let window = since ?? now - 86_400
        let parts = TimelineWording.digest(entries, since: window, names: names)
        let found = TimelineWording.counts(entries, since: window)
        let title = parts.first.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Nothing happened"
        var lines = parts.count > 1 ? [parts.dropFirst().joined(separator: " · ")] : []
        let oldest = entries.map(\.time).min()
        lines.append("Kept for two weeks" + (oldest.map { " · goes back to " + clock($0, "EEE d MMM") } ?? ""))
        return HeroCard(
            systemImage: "clock.arrow.circlepath",
            eyebrow: since.map { "While you were away · since " + clock($0, "EEE HH:mm") } ?? "The last 24 hours",
            title: title, lines: lines,
            attention: (found["problem"] ?? 0) + (found["crash"] ?? 0) > 0
        ) {
            HStack(spacing: 10) {
                FLStatTile(title: "New problems", value: "\(found["problem"] ?? 0)", systemImage: "exclamationmark.triangle.fill",
                           tint: (found["problem"] ?? 0) > 0 ? .orange : .secondary)
                FLStatTile(title: "Crashes", value: "\(found["crash"] ?? 0)", systemImage: "xmark.octagon.fill",
                           tint: (found["crash"] ?? 0) > 0 ? .orange : .secondary)
                FLStatTile(title: "Updates installed", value: "\(found["install"] ?? 0)", systemImage: "arrow.down.circle.fill",
                           tint: (found["install"] ?? 0) > 0 ? .accentColor : .secondary)
                FLStatTile(title: "Restarts", value: "\(found["restart"] ?? 0)", systemImage: "restart.circle.fill", tint: .secondary)
            }
        }
    }
}

/// What happened while nobody was at this Mac; nothing when nothing did.
struct CatchUpCard: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var watch = FleetWatchStore.shared

    var body: some View {
        let now = Date().timeIntervalSince1970
        if let since = watch.catchingUp(now: now) {
            let names = Dictionary(uniqueKeysWithValues: model.hosts.map { ($0.id, $0.displayName) })
            let parts = TimelineWording.digest(
                watch.timelineEntries(incidents: model.incidents, known: Set(model.hosts.map(\.id))), since: since, names: names)
            if !parts.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath").font(.title3).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("WHILE YOU WERE AWAY · SINCE " + clock(since, "EEE HH:mm").uppercased())
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        Text(parts.joined(separator: " · ")).font(.callout.weight(.medium))
                    }
                    Spacer(minLength: 8)
                    Button("Open Timeline") { navigation.go(.timeline) }
                    Button { watch.dismissCatchUp() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Dismiss")
                }
                .flCard(padding: 12, tint: .accentColor)
            }
        }
    }
}

// MARK: - Software

struct SoftwarePage: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var quota = AgentQuotaStore.shared
    @ObservedObject private var watch = FleetWatchStore.shared

    var body: some View {
        VStack(spacing: 0) {
            DashboardPageHeader(title: "Software", subtitle: "Each program's version on each computer, and what keeps one behind") {
                Button {
                    Task { await watch.checkNow() }
                } label: {
                    Label(watch.isChecking ? "Checking…" : "Check Installed Versions", systemImage: "arrow.clockwise")
                }
                .disabled(watch.isChecking)
                .help("Read installed versions directly from each online computer")
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let software = watch.software(quota.companionSoftware) {
                        hero(software)
                        macUpdates
                        table(software)
                        groups("Not happening", software.stuck, tint: .orange)
                        groups("On the way", software.ready, tint: .blue)
                        groups("Waiting on a publisher", software.waiting, tint: .secondary)
                        recent(software)
                    } else {
                        macUpdates
                        unavailable
                        ownTable
                    }
                }
                .padding(22)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private var macUpdates: some View {
        let macs = model.visibleHosts.filter {
            model.snapshots[$0.id]?.state == .online && model.macUpdateStages[$0.id] != nil
        }
        if !macs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(macs) { host in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(host.displayName).font(.callout.weight(.medium)).frame(width: 140, alignment: .leading)
                        MachineSystemUpdates(model: model, host: host, compact: false)
                    }
                }
            }
            .flCard(padding: 14)
        }
    }

    private func hero(_ software: CompanionSoftware) -> some View {
        let source = software.source ?? "another Fleetlight"
        var lines: [String] = []
        switch software.automaticUpdates {
        case true?: lines.append("App and Linux updates are on, run by \(source)'s Fleetlight")
        case false?: lines.append("App and Linux updates are off on \(source)'s Fleetlight")
        case nil: lines.append("As \(source)'s Fleetlight sees it")
        }
        lines.append("This Mac checks installed versions every five minutes"
            + (software.generatedAt.map { " · update feed from " + clock($0) } ?? ""))
        let counts = software.counts
        return HeroCard(systemImage: "shippingbox", eyebrow: "Software", title: software.headline.isEmpty ? software.summary : software.headline,
                        lines: lines, attention: software.attention) {
            HStack(spacing: 10) {
                FLStatTile(title: "Not happening", value: "\(counts["stuck"] ?? 0)", systemImage: "exclamationmark.triangle.fill",
                           tint: (counts["stuck"] ?? 0) > 0 ? .orange : .secondary)
                FLStatTile(title: "On the way", value: "\(counts["ready"] ?? 0)", systemImage: "arrow.down.circle.fill", tint: .blue)
                FLStatTile(title: "Waiting", value: "\(counts["waiting"] ?? 0)", systemImage: "hourglass", tint: .secondary)
                FLStatTile(title: "Current", value: "\(counts["current"] ?? 0)", systemImage: "checkmark.circle.fill", tint: .green)
            }
        }
    }

    static func color(_ tone: String) -> Color {
        switch tone {
        case "current": .green
        case "ready": .blue
        case "waiting": .secondary
        case "stuck": .orange
        default: Color.secondary.opacity(0.5)
        }
    }

    private func table(_ software: CompanionSoftware) -> some View {
        let columns = software.shownColumns
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    Text("Computer").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(columns, id: \.kind) { column in
                        Text(column.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text("System").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Divider()
                ForEach(software.hosts) { row in
                    GridRow {
                        Button { if model.host(id: row.id) != nil { navigation.go(.machine(row.id)) } } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.name).font(.callout.weight(.medium))
                                    .foregroundStyle(row.online ? Color.primary : Color.secondary)
                                Text(row.online ? (row.release ?? "Online") : "Offline" + (row.release.map { " · last seen with " + $0 } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        ForEach(columns, id: \.kind) { column in
                            if let cell = row.cells[column.kind] {
                                HStack(spacing: 4) {
                                    Circle().fill(Self.color(cell.tone)).frame(width: 6, height: 6)
                                    Text(cell.installed ?? "—").font(.caption.monospacedDigit())
                                        .foregroundStyle(cell.tone == "absent" ? Color.secondary : Color.primary)
                                }
                                .help(cell.name + ": " + cell.detail + (cell.latest.map { " · newest " + $0 } ?? ""))
                            } else {
                                Text("—").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        SystemUpdateCell(system: row.online ? row.system : nil)
                    }
                }
            }
            .padding(14)
        }
        .flCard(padding: 0)
    }

    @ViewBuilder
    private func groups(_ title: String, _ items: [SoftwareGroup], tint: Color) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name + (item.latest.map { " " + $0 } ?? "")).font(.callout.weight(.medium)).foregroundStyle(tint == .secondary ? Color.primary : tint)
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        Text(item.hosts.joined(separator: ", ") + (item.installed.isEmpty ? "" : " · has " + item.installed.joined(separator: ", ")))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .flCard(padding: 14)
        }
    }

    @ViewBuilder
    private func recent(_ software: CompanionSoftware) -> some View {
        if !software.recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recently installed").font(.headline)
                ForEach(software.recent) { install in
                    HStack(alignment: .top) {
                        Text(JobWording.whenText(install.at) ?? "").font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(install.title + (install.packages.map { $0 > 0 ? " · \($0) packages" : "" } ?? "")).font(.callout)
                            Text(install.hosts.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .flCard(padding: 14)
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Release status comes from the Fleetlight that runs updates", systemImage: "info.circle").font(.headline)
            Text("Whether a release installs by itself, waits on its publisher or is stuck is known to the Fleetlight that installs updates, such as the Linux app on the laptop. Set its phone-feed address in Settings › Agent quota to show its Software page here. Below are the versions this Mac's own checks found.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .flCard(padding: 14)
    }

    /// Installed versions from this Mac's own readings, without release status.
    private var ownTable: some View {
        let kinds = CompanionSoftware.columns.filter { column in watch.readings.values.contains { $0.versions[column.kind] != nil } }
        return Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
            GridRow {
                Text("Computer").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(kinds, id: \.kind) { Text($0.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                Text("System").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Divider()
            ForEach(model.visibleHosts) { host in
                let system = model.systemUpdate(for: host)
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(host.displayName).font(.callout.weight(.medium))
                        if let release = system?.release ?? model.snapshots[host.id]?.operatingSystemRelease
                            ?? watch.readings[host.id]?.systemDisplayName {
                            Text(release).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    ForEach(kinds, id: \.kind) { column in
                        Text(watch.readings[host.id]?.versions[column.kind] ?? "—").font(.caption.monospacedDigit())
                    }
                    SystemUpdateCell(system: system)
                }
            }
        }
        .padding(14)
        .flCard(padding: 0)
    }
}

/// The Software table's System column: the operating system's own updates, in the table's colours.
struct SystemUpdateCell: View {
    let system: SystemUpdateInfo?

    var body: some View {
        if let system {
            HStack(spacing: 4) {
                Circle().fill(SoftwarePage.color(system.tone)).frame(width: 6, height: 6)
                Text(system.cellText).font(.caption.monospacedDigit())
            }
            .help(([system.release, system.summary, system.detail].compactMap { $0 } + (system.items ?? []))
                .reduce(into: [String]()) { lines, line in if !lines.contains(line) { lines.append(line) } }
                .joined(separator: "\n"))
        } else {
            Text("—").font(.caption).foregroundStyle(.tertiary)
        }
    }
}
