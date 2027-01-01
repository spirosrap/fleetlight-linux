import Charts
import FleetlightCore
import SwiftUI

enum HistoryRange: Double, CaseIterable, Identifiable {
    case oneHour = 1
    case sixHours = 6
    case day = 24
    case week = 168

    var id: Double { rawValue }
    var hours: Double { rawValue }

    var label: String {
        switch self {
        case .oneHour: "1h"
        case .sixHours: "6h"
        case .day: "24h"
        case .week: "7d"
        }
    }

    var longLabel: String {
        switch self {
        case .oneHour: "last hour"
        case .sixHours: "last 6 hours"
        case .day: "last 24 hours"
        case .week: "last 7 days"
        }
    }

    var axisFormat: Date.FormatStyle {
        switch self {
        case .week: .dateTime.weekday(.abbreviated)
        case .day: .dateTime.hour()
        case .oneHour, .sixHours: .dateTime.hour().minute()
        }
    }
}

struct MachineDetailView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var watch = FleetWatchStore.shared
    let host: FleetHost
    @State private var range: HistoryRange = .day

    private var snapshot: HostSnapshot { model.snapshots[host.id] ?? HostSnapshot() }
    private var warnings: [PerformanceWarning] { model.performanceWarnings(for: host.id) }
    private var status: HostVisualStatus {
        HostVisualStatus(snapshot: snapshot, hasPerformanceWarnings: !warnings.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if snapshot.state == .unreachable { unreachableBanner }
                    statTiles
                    HStack(alignment: .top, spacing: 16) {
                        resources.frame(maxWidth: .infinity)
                        system.frame(maxWidth: .infinity)
                    }
                    history
                    uptime
                    if !snapshot.services.isEmpty || !warnings.isEmpty || host.routes.count > 1 {
                        HStack(alignment: .top, spacing: 16) {
                            if !snapshot.services.isEmpty || !warnings.isEmpty {
                                servicesCard.frame(maxWidth: .infinity)
                            }
                            if host.routes.count > 1 {
                                routesCard.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    MachineJobsSection(host: host)
                    MachineCrashesSection(host: host)
                    events
                }
                .padding(22)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: host.systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(status.color)
                .frame(width: 44, height: 44)
                .background(status.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(host.displayName)
                        .font(.system(size: 20, weight: .semibold))
                    Text(host.id)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    if let snooze = model.activeAlertSnooze(for: host.id) { FLMutedBadge(snooze: snooze) }
                }
                HStack(spacing: 6) {
                    Circle().fill(status.color).frame(width: 7, height: 7)
                    Text(status.label)
                        .foregroundStyle(status.color)
                    if let os = snapshot.systemDisplayName {
                        Text("· \(os)").foregroundStyle(.secondary)
                    }
                    Text("· checked \(FLFormat.relative(snapshot.checkedAt))")
                        .foregroundStyle(.tertiary)
                }
                .font(.callout)
                .lineLimit(1)
            }
            Spacer(minLength: 12)
            if model.refreshingHostIDs.contains(host.id) {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await model.refresh(host) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.isAnyUpdateOperationRunning || model.isRefreshing || !model.refreshingHostIDs.isEmpty)
            if !host.isLocal {
                Button {
                    model.openSSH(host)
                } label: {
                    Label(status == .accessIssue ? "Diagnose SSH" : "SSH", systemImage: "terminal")
                }
                .disabled(status == .offline || status == .pending)
            }
            Button {
                FleetRunStore.shared.setTargets([host.id])
                navigation.go(.fleetRun)
            } label: {
                Label("Run…", systemImage: "play")
            }
            .disabled(snapshot.state != .online)
            .help("Run a command on this machine")
            Menu {
                AlertMuteMenuItems(model: model, host: host)
                Button(model.pinnedHostIDs.contains(host.id) ? "Unpin" : "Pin to Top") { model.togglePinned(host) }
                Divider()
                Button("Update Codex") { Task { await model.updateCodex(on: host) } }
                    .disabled(model.isAnyUpdateOperationRunning || model.isRefreshing || snapshot.state != .online)
                if host.routes.count > 1 {
                    Button("Test All Routes") { Task { await model.testRoutes(for: host) } }
                }
                if host.canWake {
                    Button("Wake and Verify") { Task { await model.wake(host) } }
                        .disabled(snapshot.state == .waking)
                }
                Divider()
                Button("Copy Diagnostics") { model.copyDiagnostics(for: host) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }

    private var unreachableBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: status == .accessIssue ? "lock.trianglebadge.exclamationmark" : "wifi.slash")
                .font(.title3)
                .foregroundStyle(status.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(NetworkDiagnoser.diagnose(snapshot: snapshot)?.title ?? status.label)
                    .font(.callout.weight(.semibold))
                Text(NetworkDiagnoser.diagnose(snapshot: snapshot)?.detail ?? snapshot.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(snapshot.detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if host.canWake, status == .offline {
                Button("Wake") { Task { await model.wake(host) } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .flCard(tint: status.color)
    }

    // MARK: Tiles

    private var statTiles: some View {
        let score = model.healthScore(for: host.id)
        let day = model.historySummary(for: host.id, hours: 24)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
            FLStatTile(
                title: "Health",
                value: "\(score)",
                caption: "Out of 100",
                systemImage: "heart.fill",
                tint: .healthScore(score)
            )
            FLStatTile(
                title: "Availability · 24 h",
                value: UptimeAnalyzer.availabilityLabel(day.availabilityPercent),
                caption: "\(day.sampleCount) checks",
                systemImage: "waveform.path.ecg",
                tint: (day.availabilityPercent ?? 100) < 99 ? .orange : .green
            )
            if !host.isLocal {
                FLStatTile(
                    title: "Ping",
                    value: snapshot.pingMilliseconds.map(FLFormat.duration) ?? "No reply",
                    caption: "24 h average \(FLFormat.duration(day.averagePingMilliseconds))",
                    systemImage: "bolt.horizontal.fill",
                    tint: warnings.contains(where: { $0.kind == .ping }) ? .orange : .accentColor
                )
            }
            FLStatTile(
                title: host.isLocal ? "Process ready" : "SSH ready",
                value: snapshot.connectionReadyMilliseconds.map(FLFormat.duration) ?? "–",
                caption: "24 h average \(FLFormat.duration(day.averageConnectionReadyMilliseconds))",
                systemImage: "key.fill",
                tint: warnings.contains(where: { $0.kind == .connectionReady }) ? .orange : .accentColor
            )
        }
    }

    // MARK: Resources and system

    private var resources: some View {
        VStack(alignment: .leading, spacing: 12) {
            FLSectionHeader(title: "Resources")
            HStack(spacing: 18) {
                FLUsageRing(label: "Disk", percent: snapshot.diskPercent, size: 58)
                FLUsageRing(label: "Memory", percent: snapshot.memoryPercent, size: 58)
                if let swap = snapshot.swapPercent {
                    FLUsageRing(label: "Swap", percent: swap, size: 58)
                }
                Spacer(minLength: 0)
            }
            if let forecast = model.diskForecast(for: host.id) {
                HStack(spacing: 7) {
                    Image(systemName: forecast.daysUntilFull == nil ? "chart.line.flattrend.xyaxis" : "chart.line.uptrend.xyaxis")
                        .foregroundStyle(forecast.isUrgent(withinDays: 30) ? Color.orange : .secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Disk forecast: \(forecast.summary)")
                            .font(.caption.weight(.medium))
                        Text("Fitted to \(forecast.sampleCount) checks over \(UptimeAnalyzer.durationLabel(forecast.spanHours * 3_600))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    (forecast.isUrgent(withinDays: 30) ? Color.orange : Color.primary).opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }
            VStack(spacing: 6) {
                if let load = snapshot.loadAverage {
                    factRow(
                        "Load average",
                        snapshot.cpuCount.map { String(format: "%.2f on %d cores", load, $0) } ?? String(format: "%.2f", load),
                        warning: snapshot.cpuCount.map { load > Double($0) } ?? false
                    )
                }
                if let temperature = snapshot.cpuTemperatureCelsius {
                    factRow("CPU temperature", "\(temperature) °C", warning: temperature >= 85)
                }
                if let battery = snapshot.batteryPercent {
                    factRow(
                        "Battery",
                        "\(battery)%" + (snapshot.batteryState.map { " · \($0)" } ?? ""),
                        warning: battery <= 20 && snapshot.batteryState?.contains("charg") != true
                    )
                }
                if let failed = snapshot.failedUnitCount {
                    factRow("Failed systemd units", "\(failed)", warning: failed > 0)
                }
                if let top = snapshot.topProcess {
                    factRow("Busiest process", top)
                }
            }
        }
        .flCard(padding: 14)
    }

    private var system: some View {
        VStack(alignment: .leading, spacing: 12) {
            FLSectionHeader(title: "System")
            VStack(spacing: 6) {
                if snapshot.state == .online {
                    factRow("Operating system", snapshot.systemDisplayName ?? "Unknown")
                    MachineSystemUpdates(model: model, host: host, compact: false)
                } else if let last = watch.readings[host.id], let system = last.systemDisplayName {
                    factRow("Last known OS", system)
                    factRow("System updates", "Awaiting connection")
                }
                Divider()
                if let boot = snapshot.bootDescription { factRow("Booted", boot) }
                factRow("Route", snapshot.routeName ?? (host.isLocal ? "Local process" : "–"))
                if !host.isLocal {
                    factRow(
                        "Jitter / loss",
                        "\(snapshot.pingJitterMilliseconds.map(FLFormat.duration) ?? "–") / "
                            + (snapshot.packetLossPercent.map { String(format: "%.1f%%", $0) } ?? "–"),
                        warning: warnings.contains(where: { $0.kind == .jitter || $0.kind == .packetLoss })
                    )
                }
                if let duration = snapshot.probeDurationMilliseconds {
                    factRow("Full probe", FLFormat.duration(duration), warning: warnings.contains(where: { $0.kind == .fullProbe }))
                }
                factRow("Codex CLI", snapshot.codexVersion ?? "Not found")
                if let claude = snapshot.claudeVersion { factRow("Claude Code", claude) }
                if let app = snapshot.codexDesktopAppVersion { factRow("ChatGPT desktop", app) }
                if snapshot.linuxRestartRequired == true {
                    factRow("Restart", "Required", warning: true)
                }
            }
        }
        .flCard(padding: 14)
    }

    private func factRow(_ label: String, _ value: String, warning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(warning ? Color.orange : .primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    // MARK: History charts

    private var chartEnd: Date { model.historyReferenceTime }
    private var chartDomain: ClosedRange<Date> { chartEnd.addingTimeInterval(-range.hours * 3_600)...chartEnd }

    private func segments(_ isRenderable: (MetricSample) -> Bool) -> [[MetricSample]] {
        TrendLineSegmenter.segments(
            source: model.samples(for: host.id, hours: range.hours),
            rendered: model.chartSamples(for: host.id, hours: range.hours, maxPoints: 360),
            maximumGap: model.monitoringGapTolerance,
            isRenderable: isRenderable
        )
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            FLSectionHeader(title: "History", subtitle: "Gaps are outages or times Fleetlight was not checking") {
                Picker("Range", selection: $range) {
                    ForEach(HistoryRange.allCases) { range in
                        Text(range.label).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if model.samples(for: host.id, hours: range.hours).count < 2 {
                Text("Collecting history. Charts appear after two checks in this window.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    chartBlock(
                        title: host.isLocal ? "Probe timing" : "Latency",
                        legend: host.isLocal
                            ? [("Process ready", Color.accentColor)]
                            : [("Ping", Color.accentColor), ("SSH ready", Color.purple)]
                    ) {
                        latencyChart
                    }
                    chartBlock(title: "Disk and memory", legend: [("Disk", Color.teal), ("Memory", Color.indigo)]) {
                        resourceChart
                    }
                }
            }
        }
        .flCard(padding: 14)
    }

    private func chartBlock<Content: View>(
        title: String,
        legend: [(String, Color)],
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                ForEach(legend, id: \.0) { entry in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 1).fill(entry.1).frame(width: 10, height: 3)
                        Text(entry.0).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            content()
                .frame(height: 150)
        }
        .frame(maxWidth: .infinity)
    }

    private var latencyChart: some View {
        let ping = host.isLocal ? [] : segments { $0.state == .online && $0.pingMilliseconds != nil }
        let ready = segments { $0.state == .online && $0.connectionReadyMilliseconds != nil }
        return Chart {
            ForEach(Array(ping.enumerated()), id: \.offset) { index, segment in
                ForEach(segment) { sample in
                    LineMark(
                        x: .value("Time", sample.timestamp),
                        y: .value("Milliseconds", sample.pingMilliseconds ?? 0),
                        series: .value("Series", "ping-\(index)")
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.linear)
                }
            }
            ForEach(Array(ready.enumerated()), id: \.offset) { index, segment in
                ForEach(segment) { sample in
                    LineMark(
                        x: .value("Time", sample.timestamp),
                        y: .value("Milliseconds", sample.connectionReadyMilliseconds ?? 0),
                        series: .value("Series", "ready-\(index)")
                    )
                    .foregroundStyle(host.isLocal ? Color.accentColor : Color.purple)
                    .interpolationMethod(.linear)
                }
            }
        }
        .chartXScale(domain: chartDomain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: range.axisFormat)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let milliseconds = value.as(Int.self) { Text("\(milliseconds) ms") }
                }
            }
        }
        .chartLegend(.hidden)
    }

    private var resourceChart: some View {
        let disk = segments { $0.state == .online && $0.diskPercent != nil }
        let memory = segments { $0.state == .online && $0.memoryPercent != nil }
        return Chart {
            ForEach(Array(disk.enumerated()), id: \.offset) { index, segment in
                ForEach(segment) { sample in
                    LineMark(
                        x: .value("Time", sample.timestamp),
                        y: .value("Percent", sample.diskPercent ?? 0),
                        series: .value("Series", "disk-\(index)")
                    )
                    .foregroundStyle(Color.teal)
                    .interpolationMethod(.linear)
                }
            }
            ForEach(Array(memory.enumerated()), id: \.offset) { index, segment in
                ForEach(segment) { sample in
                    LineMark(
                        x: .value("Time", sample.timestamp),
                        y: .value("Percent", sample.memoryPercent ?? 0),
                        series: .value("Series", "memory-\(index)")
                    )
                    .foregroundStyle(Color.indigo)
                    .interpolationMethod(.linear)
                }
            }
        }
        .chartXScale(domain: chartDomain)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: range.axisFormat)
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Int.self) { Text("\(percent)%") }
                }
            }
        }
        .chartLegend(.hidden)
    }

    // MARK: Uptime

    private var uptime: some View {
        let week = model.uptimeReport(for: host.id, hours: 168, buckets: 84)
        let day = model.uptimeReport(for: host.id, hours: 24, buckets: 48)
        return VStack(alignment: .leading, spacing: 12) {
            FLSectionHeader(title: "Uptime", subtitle: "Each cell is a slice of time; hover for the checks in it") {
                Button("Fleet Uptime") { navigation.go(.uptime) }
                    .buttonStyle(.link)
            }
            uptimeRow(title: "24 hours", caption: "30 min per cell", report: day)
            uptimeRow(title: "7 days", caption: "2 h per cell", report: week)
            if !week.outages.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Outages in the last 7 days")
                        .font(.caption.weight(.semibold))
                    ForEach(week.outages.suffix(5).reversed()) { outage in
                        OutageRow(outage: outage, hostName: nil, now: model.historyReferenceTime)
                    }
                }
            }
        }
        .flCard(padding: 14)
    }

    private func uptimeRow(title: String, caption: String, report: UptimeReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.caption.weight(.semibold))
                Text(caption).font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text(UptimeAnalyzer.availabilityLabel(report.availabilityPercent))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle((report.availabilityPercent ?? 100) < 99 ? Color.orange : .primary)
                if report.totalDowntime > 0 {
                    Text("· down \(UptimeAnalyzer.durationLabel(report.totalDowntime))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            FLUptimeStrip(buckets: report.buckets, height: 20)
        }
    }

    // MARK: Services, routes, events

    private var servicesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            FLSectionHeader(title: "Services and warnings")
            ForEach(snapshot.services) { service in
                ServiceRow(service: service)
            }
            ForEach(warnings) { warning in
                PerformanceWarningView(warning: warning)
            }
            if !host.isLocal, snapshot.state == .online, let diagnosis = NetworkDiagnoser.diagnose(snapshot: snapshot) {
                NetworkDiagnosisView(diagnosis: diagnosis)
            }
        }
        .flCard(padding: 14)
    }

    private var routesCard: some View {
        let tests = model.routeTests[host.id] ?? []
        let isTesting = tests.contains(where: { $0.state == .checking })
        return VStack(alignment: .leading, spacing: 10) {
            FLSectionHeader(title: "Recovery routes", subtitle: "\(host.routes.count) configured") {
                Button(isTesting ? "Testing…" : "Test All") { Task { await model.testRoutes(for: host) } }
                    .disabled(isTesting)
            }
            if tests.isEmpty {
                ForEach(host.routes) { route in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(route.alias == snapshot.routeAlias ? Color.green : Color.primary.opacity(0.2))
                            .frame(width: 6, height: 6)
                        Text(route.displayName).font(.caption)
                        Spacer()
                        Text(route.alias == snapshot.routeAlias ? "In use" : "Not tested")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                }
            } else {
                ForEach(tests) { result in
                    RouteResultRow(result: result)
                }
            }
        }
        .flCard(padding: 14)
    }

    @ViewBuilder
    private var events: some View {
        let hostEvents = Array(model.incidents.filter { $0.hostID == host.id }.prefix(8))
        if !hostEvents.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                FLSectionHeader(title: "Recent events", subtitle: "Confirmed transitions for this machine")
                ForEach(hostEvents) { event in
                    IncidentRow(event: event, hostName: host.displayName)
                }
            }
        }
    }
}

struct OutageRow: View {
    let outage: OutageInterval
    let hostName: String?
    let now: Date
    var isFleetWide = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(outage.isOngoing ? Color.red : Color.orange)
                .frame(width: 6, height: 6)
            if let hostName {
                Text(hostName)
                    .font(.caption.weight(.medium))
                    .frame(width: 130, alignment: .leading)
                    .lineLimit(1)
            }
            Text(outage.start.formatted(date: .abbreviated, time: .shortened))
                .font(.caption.monospacedDigit())
            Text(outage.isOngoing ? "ongoing" : "for \(UptimeAnalyzer.durationLabel(outage.duration(now: now)))")
                .font(.caption)
                .foregroundStyle(outage.isOngoing ? Color.red : .secondary)
            if isFleetWide {
                Text("fleet-wide")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            Spacer(minLength: 8)
            if let detail = outage.detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .help(
            isFleetWide
                ? "Most other machines failed at the same time, so this Mac probably lost its network or tunnel. \(outage.detail ?? "")"
                : (outage.detail ?? "\(outage.failedCheckCount) failed checks")
        )
    }
}
