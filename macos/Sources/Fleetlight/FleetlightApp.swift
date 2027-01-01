import AppKit
import Charts
import SwiftUI
import FleetlightCore

@main
struct FleetlightApp: App {
    @StateObject private var model = FleetModel()

    var body: some Scene {
        MenuBarExtra {
            FleetMenuView(model: model)
        } label: {
            let status = model.menuStatusText
            Image(systemName: "circle.grid.2x2.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(status == nil ? Color.primary : Color.orange)
                .accessibilityLabel("Fleetlight, \(model.attentionDescription)")
                .help(status.map { "Fleetlight · \($0)" } ?? "Fleetlight")
                .task { await model.start() }
        }
        .menuBarExtraStyle(.window)
    }
}

private enum PanelSection: String, CaseIterable, Identifiable {
    case fleet = "Fleet"
    case services = "Services"
    case codex = "Updates"
    case compare = "Compare"
    case trends = "Trends"
    case events = "Events"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .fleet: "square.grid.2x2"
        case .services: "server.rack"
        case .codex: "arrow.down.circle"
        case .compare: "chart.bar.xaxis"
        case .trends: "chart.xyaxis.line"
        case .events: "clock.arrow.circlepath"
        }
    }
}

private enum TrendRange: Double, CaseIterable, Identifiable {
    case oneHour = 1
    case sixHours = 6
    case twentyFourHours = 24
    case sevenDays = 168

    var id: Double { rawValue }
    var hours: Double { rawValue }

    var label: String {
        switch self {
        case .oneHour: "1 hour"
        case .sixHours: "6 hours"
        case .twentyFourHours: "24 hours"
        case .sevenDays: "7 days"
        }
    }

    var compactLabel: String {
        switch self {
        case .oneHour: "1h"
        case .sixHours: "6h"
        case .twentyFourHours: "24h"
        case .sevenDays: "7d"
        }
    }
}

private enum CodexFleetUpdateScope {
    case available
    case all
    case retryReady

    var confirmationButtonTitle: String {
        switch self {
        case .available: "Update Available"
        case .all: "Update All"
        case .retryReady: "Retry Ready"
        }
    }
}

private enum CodexSubview: String, CaseIterable, Identifiable {
    case desktopApp = "Desktop App"
    case cli = "CLI"
    case linux = "Linux"

    var id: String { rawValue }
}

private struct FleetMenuView: View {
    @ObservedObject var model: FleetModel
    @State private var selectedSection: PanelSection = .fleet
    @State private var pendingCodexFleetUpdate: CodexFleetUpdateScope?
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider()

            Group {
                switch selectedSection {
                case .fleet:
                    fleetContent
                case .services:
                    ServicesView(model: model)
                case .codex:
                    CodexView(
                        model: model,
                        onUpdateAvailable: { pendingCodexFleetUpdate = .available }
                    )
                case .compare:
                    CompareView(model: model)
                case .trends:
                    TrendsView(model: model)
                case .events:
                    EventsView(model: model)
                }
            }
            .frame(height: 500)

            Divider()
            footer
        }
        .frame(width: 480)
        .background(.regularMaterial)
    }

    // MARK: Header

    private var headerColor: Color {
        if model.lastRefresh == nil { return .secondary }
        if model.unreachableCount > 0 { return .red }
        return model.attentionCount > 0 ? .orange : .green
    }

    private var headerSymbol: String {
        if model.lastRefresh == nil { return "network" }
        if model.unreachableCount > 0 { return "wifi.exclamationmark" }
        return model.attentionCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.shield.fill"
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: headerSymbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(headerColor.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .shadow(color: headerColor.opacity(0.35), radius: 6, y: 2)
                .animation(.easeInOut(duration: 0.25), value: headerSymbol)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text("Fleetlight")
                        .font(.system(size: 15, weight: .semibold))
                    Text(FleetlightVersion.currentDisplayLabel)
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .help("Installed Fleetlight version and build")
                }
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.attentionCount > 0 && !model.isRefreshing ? headerColor : Color.secondary)
                    .lineLimit(1)
                Text(observerContextText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else {
                FLIconButton(
                    systemImage: model.isRefreshQueued ? "clock.arrow.circlepath" : "arrow.clockwise",
                    help: model.isRefreshQueued ? "Refresh queued after Linux work" : "Refresh all machines"
                ) {
                    Task { await model.requestRefreshAll() }
                }
                .disabled(model.isManualRefreshDisabled)
            }
            FLIconButton(
                systemImage: "macwindow",
                help: "Open the Fleetlight dashboard window",
                tint: .accentColor
            ) {
                DashboardWindowPresenter.shared.present(model: model)
            }
            .accessibilityIdentifier("fleetlight.dashboard")
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var summaryText: String {
        if model.isRefreshing { return model.refreshProgressLabel }
        if model.isRefreshQueued {
            if model.isUpdatingLinux { return "Linux update running · refresh queued" }
            if model.isRestartingLinux { return "Linux restart running · refresh queued" }
            return "Linux maintenance running · refresh queued"
        }
        if model.isValidatingRoutes {
            return model.attentionCount > 0
                ? "\(model.attentionDescription) · validating SSH routes…"
                : "Machines ready · validating SSH routes…"
        }
        if model.attentionCount > 0 {
            return model.attentionDescription
        }
        if let lastRefresh = model.lastRefresh {
            return "All clear · checked \(lastRefresh.formatted(date: .omitted, time: .shortened))"
        }
        return "Waiting for first check"
    }

    private var observerContextText: String {
        let source = "From \(FleetObserver.currentDisplayName)"
        guard let lastRefresh = model.lastRefresh else {
            return "\(source) · no completed refresh"
        }
        let duration = model.lastRefreshDurationLabel.map { " · \($0)" } ?? ""
        return "\(source) · last check \(lastRefresh.formatted(date: .omitted, time: .standard))\(duration)"
    }

    // MARK: Tabs

    private func badge(for section: PanelSection) -> (count: Int, color: Color) {
        switch section {
        case .fleet:
            return (model.attentionCount, model.unreachableCount > 0 ? .red : .orange)
        case .services:
            let count = model.visibleHosts.reduce(0) { total, host in
                total + (model.snapshots[host.id]?.services.filter { $0.state.needsAttention }.count ?? 0)
            }
            return (count, .orange)
        case .codex:
            return (model.codexUpdateCenterSummary.totalUpdateCount + model.linuxUpdateAvailableHosts.count, .blue)
        case .events:
            return (model.activeIncidents.count, .red)
        case .compare, .trends:
            return (0, .secondary)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(PanelSection.allCases) { section in
                let isSelected = selectedSection == section
                let badge = badge(for: section)
                Button {
                    selectedSection = section
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                            .frame(height: 16)
                        Text(section.rawValue)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                    )
                    .overlay(alignment: .topTrailing) {
                        FLBadge(count: badge.count, color: badge.color)
                            .offset(x: -8, y: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.rawValue)
                .accessibilityValue(badge.count > 0 ? "\(badge.count) items" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    // MARK: Fleet

    private var filteredHosts: [FleetHost] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return model.displayedHosts }
        return model.displayedHosts.filter { host in
            host.displayName.lowercased().contains(query)
                || host.id.lowercased().contains(query)
                || (model.snapshots[host.id]?.operatingSystem?.lowercased().contains(query) ?? false)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Filter machines by name or system", text: $searchText)
                .textFieldStyle(.plain)
                .font(.caption)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var fleetContent: some View {
        let hosts = filteredHosts
        return VStack(spacing: 0) {
            FleetSummaryBar(model: model)
            searchField
            Divider()

            if hosts.isEmpty {
                if !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    ContentUnavailableView(
                        emptyFilterTitle,
                        systemImage: emptyFilterSystemImage,
                        description: Text(emptyFilterDescription)
                    )
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if searchText.isEmpty { FleetOverviewStrip(model: model) }
                        ForEach(hosts) { host in
                            HostRow(
                                host: host,
                                snapshot: model.snapshots[host.id] ?? HostSnapshot(),
                                availability: model.availability(for: host.id),
                                healthScore: model.healthScore(for: host.id),
                                performanceWarnings: model.performanceWarnings(for: host.id),
                                routeTests: model.routeTests[host.id] ?? [],
                                isRefreshing: model.refreshingHostIDs.contains(host.id),
                                isRefreshDisabled: model.isAnyUpdateOperationRunning
                                    || model.isRefreshing
                                    || !model.refreshingHostIDs.isEmpty,
                                isPinned: model.pinnedHostIDs.contains(host.id),
                                codexUpdate: model.codexUpdates[host.id],
                                latestCodexVersion: model.latestCodexVersion,
                                isCodexUpdateBusy: model.isAnyUpdateOperationRunning || model.isRefreshing,
                                sparkline: model.pingSparkline(for: host.id),
                                snooze: model.activeAlertSnooze(for: host.id),
                                forecast: model.diskForecast(for: host.id),
                                holdNote: model.holdNote(for: host.id),
                                onTogglePin: { model.togglePinned(host) },
                                onWake: { Task { await model.wake(host) } },
                                onSSH: { model.openSSH(host) },
                                onCopy: { model.copyDiagnostics(for: host) },
                                onRefresh: { Task { await model.refresh(host) } },
                                onUpdateCodex: { Task { await model.updateCodex(on: host) } },
                                onTestRoutes: { Task { await model.testRoutes(for: host) } },
                                onOpenDashboard: {
                                    DashboardWindowPresenter.shared.present(model: model, destination: .machine(host.id))
                                },
                                onRunCommand: {
                                    FleetRunStore.shared.setTargets([host.id])
                                    DashboardWindowPresenter.shared.present(model: model, destination: .fleetRun)
                                },
                                onMute: { duration in
                                    if let duration {
                                        model.muteAlerts(for: host, duration: duration)
                                    } else {
                                        model.unmuteAlerts(for: host)
                                    }
                                }
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private var emptyFilterTitle: String {
        switch model.fleetStatusFilter {
        case .all: "No visible machines"
        case .online: "No online machines"
        case .offline: "No offline machines"
        case .access: "No monitoring access issues"
        case .slow: "No slow connections"
        case .alerts: "No service or resource alerts"
        case .attention: "No machines need attention"
        }
    }

    private var emptyFilterSystemImage: String {
        switch model.fleetStatusFilter {
        case .all: "eye.slash"
        case .online: "network.slash"
        case .offline, .access, .slow, .alerts, .attention: "checkmark.circle"
        }
    }

    private var emptyFilterDescription: String {
        switch model.fleetStatusFilter {
        case .all: "Choose visible machines in Settings."
        case .online: "No visible machine has completed a successful check."
        case .offline: "Every visible machine currently answers the network check."
        case .access: "Every ping-reachable machine also accepts Fleetlight’s SSH monitoring check."
        case .slow: "Every connected machine is below the configured performance thresholds."
        case .alerts: "No connected machine has a service or resource warning."
        case .attention: "Your visible fleet is currently clear."
        }
    }

    // MARK: Footer

    private var showsCodexReleaseSummary: Bool {
        model.codexUpdateAvailableCount > 0 || model.codexReleaseCheckFailed || model.isCheckingCodexRelease
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let notice = model.notice {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(notice)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(3)
                    Button {
                        model.notice = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss message")
                }
                .font(.caption)
            }

            if let pendingCodexFleetUpdate {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle")
                        .foregroundStyle(.blue)
                    Text(codexUpdateConfirmationText(for: pendingCodexFleetUpdate))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Cancel") { self.pendingCodexFleetUpdate = nil }
                    Button(pendingCodexFleetUpdate.confirmationButtonTitle) {
                        confirmCodexUpdate(pendingCodexFleetUpdate)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if showsCodexReleaseSummary, let codexReleaseSummary = model.codexReleaseSummary {
                Label(
                    codexReleaseSummary,
                    systemImage: model.isCheckingCodexRelease
                        ? "arrow.triangle.2.circlepath"
                        : model.codexUpdateAvailableCount > 0
                            ? "arrow.up.circle.fill"
                            : "exclamationmark.triangle"
                )
                .font(.caption2.weight(model.codexUpdateAvailableCount > 0 ? .semibold : .regular))
                .foregroundStyle(
                    model.codexUpdateAvailableCount > 0
                        ? Color.blue
                        : model.codexReleaseCheckFailed ? Color.orange : Color.secondary
                )
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let codexUpdateOutcomeSummary = model.codexUpdateOutcomeSummary,
               !model.isUpdatingCodex {
                HStack(spacing: 8) {
                    Label(
                        codexUpdateOutcomeSummary,
                        systemImage: model.codexUpdateFailedCount > 0
                            ? "exclamationmark.octagon.fill"
                            : model.codexUpdateOfflineCount > 0
                                ? "wifi.slash"
                                : "checkmark.circle.fill"
                    )
                    .font(.caption2.weight(model.codexUpdateProblemCount > 0 ? .semibold : .regular))
                    .foregroundStyle(
                        model.codexUpdateFailedCount > 0
                            ? Color.red
                            : model.codexUpdateOfflineCount > 0
                                ? Color.orange
                                : Color.green
                    )
                    .lineLimit(1)
                    .help(model.codexUpdateOutcomeHelp)

                    Spacer(minLength: 4)

                    if model.codexUpdateRetryReadyCount > 0 {
                        Button("Retry \(model.codexUpdateRetryReadyCount) Ready") {
                            pendingCodexFleetUpdate = .retryReady
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isAnyUpdateOperationRunning || model.isRefreshing)
                    } else if model.codexUpdateProblemCount > 0 {
                        Button("Check Again") {
                            Task { await model.requestRefreshAll() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isManualRefreshDisabled)
                        .help(model.isRefreshQueued ? "Refresh queued after Linux work" : "Refresh reachability so reconnected machines become retryable")
                    }

                    if model.codexUpdateResultIsHistorical {
                        Button {
                            Task { await model.clearCodexUpdateResult() }
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.plain)
                        .help("Clear this saved operation result; live version status is unchanged")
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    DashboardWindowPresenter.shared.present(model: model)
                } label: {
                    Label("Dashboard", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .help("Open the full dashboard: machine pages, Fleet Run and uptime")

                Button {
                    if model.codexUpdateAvailableCount > 0 {
                        pendingCodexFleetUpdate = .available
                    } else {
                        Task { await model.checkCodexReleaseNow() }
                    }
                } label: {
                    if model.isUpdatingCodex {
                        Label(
                            "Updating \(model.codexUpdateCompletedCount)/\(model.codexUpdateTotalCount)",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    } else if model.codexUpdateAvailableCount > 0 {
                        Label(
                            "Update \(model.codexUpdateAvailableCount) Codex",
                            systemImage: "arrow.up.circle.fill"
                        )
                    } else if model.isCheckingCodexRelease {
                        Label("Checking Codex", systemImage: "arrow.triangle.2.circlepath")
                    } else if model.onlineCodexMachinesAreCurrent {
                        Label("Codex Current", systemImage: "checkmark.circle")
                    } else {
                        Label("Check Codex", systemImage: "arrow.clockwise.circle")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(
                    model.isAnyUpdateOperationRunning
                        || model.isRefreshing
                        || model.onlineCodexMachinesAreCurrent
                )
                .help(
                    model.codexUpdateAvailableCount > 0
                        ? "Update and verify only the online machines with an older Codex version"
                        : "Check npm for the latest stable Codex version"
                )

                Spacer(minLength: 4)

                Menu {
                    Button("Check Latest Codex Now") {
                        Task { await model.checkCodexReleaseNow() }
                    }
                    .disabled(model.isAnyUpdateOperationRunning || model.isRefreshing)
                    if model.codexUpdateAvailableCount > 0 {
                        Button("Update \(model.codexUpdateAvailableCount) Available") {
                            pendingCodexFleetUpdate = .available
                        }
                        .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning)
                    }
                    Button("Update Codex on All \(model.hosts.count) Machines") {
                        pendingCodexFleetUpdate = .all
                    }
                    .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning)
                    Divider()
                    Button("Copy Full Diagnosis") { model.copyReport() }
                    Button("Copy 7-Day Uptime Report") {
                        model.copyUptimeReport(hours: 168, windowLabel: "last 7 days")
                    }
                    Divider()
                    Button("Export History as CSV…") { model.exportHistoryCSV() }
                    Button("Reveal Fleetlight Data") { model.revealDataFolder() }
                    Button("Open Activity Log") { model.openActivityLog() }
                    Divider()
                    Toggle("Fleet Alerts", isOn: Binding(
                        get: { model.notificationsEnabled },
                        set: { model.setNotificationsEnabled($0) }
                    ))
                    Text("Refreshing every \(model.refreshIntervalLabel)")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("More actions: reports, data and alerts")

                Button {
                    SettingsWindowPresenter.shared.present(model: model)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("fleetlight.settings")
                .help("Fleetlight Settings")
                .fixedSize()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.borderless)
                .help("Quit Fleetlight")
                .accessibilityLabel("Quit Fleetlight")
            }
            .controlSize(.small)
        }
        .padding(12)
    }

    private func codexUpdateConfirmationText(for scope: CodexFleetUpdateScope) -> String {
        switch scope {
        case .available:
            return model.codexAvailableUpdateConfirmationText
        case .all:
            return model.codexAllUpdateConfirmationText
        case .retryReady:
            return model.codexRetryConfirmationText
        }
    }

    private func confirmCodexUpdate(_ scope: CodexFleetUpdateScope) {
        pendingCodexFleetUpdate = nil
        Task {
            switch scope {
            case .available:
                await model.updateCodexOnAvailableHosts()
            case .all:
                await model.updateCodexOnAllHosts()
            case .retryReady:
                await model.retryReadyCodexUpdates()
            }
        }
    }
}

private struct FleetSummaryBar: View {
    @ObservedObject var model: FleetModel

    var body: some View {
        HStack(spacing: 7) {
            statusButton(.online, value: model.onlineCount, color: .green)
            statusButton(
                .offline,
                value: model.unreachableCount,
                color: model.unreachableCount > 0 ? .red : .secondary
            )
            statusButton(
                .access,
                value: model.accessIssueCount,
                color: model.accessIssueCount > 0 ? .orange : .secondary
            )
            statusButton(
                .slow,
                value: model.slowConnectionCount,
                color: model.slowConnectionCount > 0 ? .orange : .secondary
            )
            statusButton(
                .alerts,
                value: model.serviceOrResourceAlertCount,
                color: model.serviceOrResourceAlertCount > 0 ? .orange : .secondary
            )
            Spacer()
            sortMenu
            Button {
                model.setFleetStatusFilter(.attention)
            } label: {
                Label(
                    "All issues",
                    systemImage: model.fleetStatusFilter == .attention
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle"
                )
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(model.fleetStatusFilter == .attention ? Color.orange : Color.secondary)
            .help(model.fleetStatusFilter == .attention ? "Show all visible machines" : "Show every machine with an issue")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(FleetSortMode.allCases) { mode in
                Button {
                    model.setFleetSortMode(mode)
                } label: {
                    Label(
                        mode.displayName,
                        systemImage: model.fleetSortMode == mode ? "checkmark" : mode.systemImage
                    )
                }
            }
        } label: {
            Label("Sort: \(model.fleetSortMode.displayName)", systemImage: "arrow.up.arrow.down.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Sort machines: \(model.fleetSortMode.displayName)")
    }

    private func statusButton(_ filter: FleetStatusFilter, value: Int, color: Color) -> some View {
        Button {
            model.setFleetStatusFilter(filter)
        } label: {
            SummaryPill(
                label: filter.displayName,
                value: "\(value)",
                color: color,
                isSelected: model.fleetStatusFilter == filter
            )
        }
        .buttonStyle(.plain)
        .help(model.fleetStatusFilter == filter ? "Show all visible machines" : "Show \(filter.displayName.lowercased()) machines")
    }
}

struct ServicesView: View {
    @ObservedObject var model: FleetModel
    @State private var selectedFilter: FleetServiceFilter = .all

    private var entries: [FleetServiceEntry] {
        FleetServiceAnalyzer.entries(hosts: model.visibleHosts, snapshots: model.snapshots)
    }

    private var filteredEntries: [FleetServiceEntry] {
        FleetServiceAnalyzer.filtered(entries: entries, by: selectedFilter)
    }

    private var summary: FleetServiceSummary {
        FleetServiceAnalyzer.summarize(entries: entries)
    }

    private var configuredKinds: [ServiceKind] {
        ServiceKind.allCases.filter { kind in filteredEntries.contains(where: { $0.kind == kind }) }
    }

    private var freshnessText: String {
        guard let lastRefresh = model.lastRefresh else { return "not yet checked" }
        return "checked \(lastRefresh.formatted(date: .omitted, time: .standard))"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 9) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fleet services")
                            .font(.headline)
                        Text("\(entries.count) configured check\(entries.count == 1 ? "" : "s") · \(FleetObserver.currentDisplayName) · \(freshnessText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.copyServiceReport()
                    } label: {
                        Label("Copy service report", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .disabled(entries.isEmpty)
                    .help("Copy the full service report")

                    Button {
                        Task { await model.requestRefreshAll() }
                    } label: {
                        Label("Refresh services", systemImage: model.isRefreshQueued ? "clock.arrow.circlepath" : "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isManualRefreshDisabled)
                    .help(model.isRefreshQueued ? "Refresh queued after Linux work" : "Refresh all machine and service checks")
                }

                HStack(spacing: 7) {
                    serviceFilterButton(.all, value: entries.count, color: .accentColor)
                    serviceFilterButton(.healthy, value: summary.healthyCount, color: .green)
                    serviceFilterButton(.attention, value: summary.attentionCount, color: summary.attentionCount > 0 ? .orange : .secondary)
                    serviceFilterButton(.unavailable, value: summary.unavailableCount, color: summary.unavailableCount > 0 ? .gray : .secondary)
                    Spacer()
                }
            }
            .padding(12)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "No configured service checks",
                    systemImage: "wrench.and.screwdriver",
                    description: Text("Add services to a machine to see fleet-wide health here.")
                )
            } else if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "No \(selectedFilter.displayName.lowercased()) services",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Choose another status filter to see the remaining service checks.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(configuredKinds) { kind in
                            ServiceDashboardGroup(
                                kind: kind,
                                entries: filteredEntries.filter { $0.kind == kind }
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func serviceFilterButton(_ filter: FleetServiceFilter, value: Int, color: Color) -> some View {
        Button {
            selectedFilter = selectedFilter == filter && filter != .all ? .all : filter
        } label: {
            SummaryPill(
                label: filter.displayName,
                value: "\(value)",
                color: color,
                isSelected: selectedFilter == filter
            )
        }
        .buttonStyle(.plain)
        .help(selectedFilter == filter && filter != .all ? "Show all service checks" : "Show \(filter.displayName.lowercased()) service checks")
    }
}

private struct ServiceDashboardGroup: View {
    let kind: ServiceKind
    let entries: [FleetServiceEntry]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(kind.displayName, systemImage: kind.systemImage)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(entries.filter { $0.state == .healthy }.count)/\(entries.count) healthy")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(9)

            Divider()

            ForEach(entries) { entry in
                ServiceDashboardRow(entry: entry)
                if entry.id != entries.last?.id { Divider().padding(.leading, 28) }
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ServiceDashboardRow: View {
    let entry: FleetServiceEntry

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.hostName)
                    .font(.caption.weight(.medium))
                Text(entry.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(stateLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(color)
                Text(checkedText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .help(checkedHelp)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
    }

    private var stateLabel: String {
        switch entry.state {
        case .healthy: "Healthy"
        case .degraded: "Degraded"
        case .stopped: "Stopped"
        case .unavailable: "Unavailable"
        }
    }

    private var color: Color {
        switch entry.state {
        case .healthy: .green
        case .degraded: .orange
        case .stopped: .red
        case .unavailable: .gray
        }
    }

    private var checkedText: String {
        guard let checkedAt = entry.checkedAt else { return "Not checked" }
        return "Checked \(checkedAt.formatted(date: .omitted, time: .shortened))"
    }

    private var checkedHelp: String {
        guard let checkedAt = entry.checkedAt else { return "This service has not been checked yet" }
        return "Checked \(checkedAt.formatted(date: .abbreviated, time: .standard))"
    }
}

private enum LinuxConfirmation {
    case updateHost(FleetHost)
    case updateAll
    case restartHost(FleetHost)
    case restartAll
}

private struct LinuxUpdatesView: View {
    @ObservedObject var model: FleetModel
    @State private var pendingConfirmation: LinuxConfirmation?
    @State private var observerDetailsExpanded = false
    @State private var selectedFilter: UpdateMachineFilter = .all

    private var filteredHosts: [FleetHost] {
        model.linuxUpdateHosts.filter { host in
            UpdateMachineFilterMatcher.matches(
                linuxSnapshot: model.linuxUpdatePresentation(for: host).effectiveSnapshot,
                filter: selectedFilter
            )
        }
    }

    private var isBusy: Bool {
        model.isAnyUpdateOperationRunning || model.isRefreshing
    }

    private var isRestartBusy: Bool {
        model.isAnyUpdateOperationRunning
    }

    private var restartVerificationColor: Color {
        let summary = model.linuxRestartVerificationSummary
        if summary.requiredCount > 0 { return .orange }
        if summary.staleCount > 0 || summary.unverifiedCount > 0 { return .secondary }
        return .green
    }

    private var observerConsistencyColor: Color {
        switch model.observerConsistencySummary.state {
        case .consistent: .green
        case .maintenance: .blue
        case .disagreement: .orange
        case .stale, .unavailable, .insufficient: .secondary
        }
    }

    private var observerConsistencySymbol: String {
        switch model.observerConsistencySummary.state {
        case .consistent: "checkmark.seal.fill"
        case .maintenance: "arrow.triangle.2.circlepath"
        case .disagreement: "exclamationmark.triangle.fill"
        case .stale: "clock.badge.exclamationmark"
        case .unavailable: "wifi.exclamationmark"
        case .insufficient: "macwindow.on.rectangle"
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Linux system updates")
                        .font(.headline)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await model.checkLinuxUpdates() }
                } label: {
                    Label(model.isCheckingLinuxUpdates ? "Checking…" : "Check Updates", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isBusy)

                if !model.linuxUpdateAvailableHosts.isEmpty {
                    Button("Update \(model.linuxUpdateAvailableHosts.count)") {
                        pendingConfirmation = .updateAll
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isBusy)
                }

                if !model.linuxRestartRequiredHosts.isEmpty {
                    Button("Restart \(model.linuxRestartRequiredHosts.count)") {
                        pendingConfirmation = .restartAll
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .controlSize(.small)
                    .disabled(isRestartBusy)
                }
                }
                .padding(12)

                HStack(spacing: 6) {
                UpdateFilterButton(
                    filter: .current,
                    value: model.linuxUpdateSummary.currentCount,
                    color: .green,
                    selection: $selectedFilter
                )
                UpdateFilterButton(
                    filter: .updates,
                    value: model.linuxUpdateSummary.updateAvailableCount,
                    color: model.linuxUpdateSummary.updateAvailableCount > 0 ? .blue : .secondary,
                    selection: $selectedFilter
                )
                UpdateFilterButton(
                    filter: .offline,
                    value: model.linuxUpdateSummary.offlineCount,
                    color: model.linuxUpdateSummary.offlineCount > 0 ? .red : .secondary,
                    selection: $selectedFilter
                )
                UpdateFilterButton(
                    filter: .unknown,
                    value: model.linuxUpdateSummary.unavailableCount,
                    color: model.linuxUpdateSummary.unavailableCount > 0 ? .orange : .secondary,
                    selection: $selectedFilter
                )
                UpdateFilterButton(
                    filter: .restart,
                    value: model.linuxRestartRequiredHosts.count,
                    color: model.linuxRestartRequiredHosts.isEmpty ? .secondary : .orange,
                    selection: $selectedFilter
                )
                Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)

                HStack(spacing: 8) {
                    Label(model.linuxRestartVerificationStatusText, systemImage: "arrow.clockwise.circle")
                        .font(.caption2)
                        .foregroundStyle(restartVerificationColor)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        Task { await model.verifyLinuxRestartRequirementsNow() }
                    } label: {
                        Label(
                            model.isCheckingLinuxRestartRequirements ? "Verifying…" : "Verify Now",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isBusy)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Label(model.observerConsistencySummary.detail, systemImage: observerConsistencySymbol)
                            .font(.caption2)
                            .foregroundStyle(observerConsistencyColor)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                observerDetailsExpanded.toggle()
                            }
                        } label: {
                            Label(
                                observerDetailsExpanded ? "Hide" : "Details",
                                systemImage: observerDetailsExpanded ? "chevron.up" : "chevron.down"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            Task { await model.checkObserverConsistencyNow() }
                        } label: {
                            Label(
                                model.isCheckingObserverConsistency ? "Fetching…" : "Fetch Reports",
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isBusy)
                    }

                    if observerDetailsExpanded {
                        VStack(spacing: 6) {
                            ForEach(model.observerHosts) { host in
                                ObserverStatusDetailRow(
                                    host: host,
                                    outcome: model.observerStatusOutcomes[host.id]
                                )
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .help("Compares the privacy-safe restart summary published by each Mac running Fleetlight.")

                Divider()

                if model.linuxUpdateHosts.isEmpty {
                    ContentUnavailableView(
                        "No Linux machines",
                        systemImage: "terminal",
                        description: Text("Linux machines appear here after detection or when Linux updates are enabled in fleet configuration.")
                    )
                } else if filteredHosts.isEmpty {
                    EmptyUpdateFilterView(filter: selectedFilter) {
                        selectedFilter = .all
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(filteredHosts) { host in
                                LinuxMachineUpdateRow(
                                    host: host,
                                    presentation: model.linuxUpdatePresentation(for: host),
                                    progress: model.linuxUpdates[host.id],
                                    restartProgress: model.linuxRestarts[host.id],
                                    isBusy: isBusy,
                                    isRestartBusy: isRestartBusy,
                                    onUpdate: { pendingConfirmation = .updateHost(host) },
                                    onRestart: { pendingConfirmation = .restartHost(host) }
                                )
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .allowsHitTesting(pendingConfirmation == nil)
            .opacity(pendingConfirmation == nil ? 1 : 0.4)

            if pendingConfirmation != nil {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                confirmationCard
            }
        }
    }

    private var confirmationTitle: String {
        switch pendingConfirmation {
        case let .updateHost(host):
            "Update Linux on \(host.displayName)?"
        case .updateAll:
            "Update \(model.linuxUpdateAvailableHosts.count) Linux machine\(model.linuxUpdateAvailableHosts.count == 1 ? "" : "s")?"
        case let .restartHost(host):
            "Restart Linux on \(host.displayName)?"
        case .restartAll:
            "Restart \(model.linuxRestartRequiredHosts.count) Linux machine\(model.linuxRestartRequiredHosts.count == 1 ? "" : "s")?"
        case nil:
            "Confirm Linux operation"
        }
    }

    private var confirmationMessage: String {
        switch pendingConfirmation {
        case .updateHost:
            "Fleetlight will run the machine’s full system upgrade, then Snap and Flatpak updates where installed. It verifies available updates afterward and never reboots automatically."
        case .updateAll:
            "Only machines with known available updates will run. Fleetlight processes them one at a time, verifies each result, and does not reboot them."
        case .restartHost:
            "Active work and services on this machine will be interrupted. Fleetlight will issue the restart, wait for SSH to go offline and return, then recheck whether Linux still requests another restart."
        case .restartAll:
            "Only machines currently reporting Restart Required will restart. Fleetlight handles them one at a time and verifies each machine returns before continuing."
        case nil:
            ""
        }
    }

    private var confirmationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: isRestartConfirmation ? "arrow.clockwise.circle.fill" : "shippingbox.circle.fill")
                    .font(.title2)
                    .foregroundStyle(isRestartConfirmation ? .orange : .blue)
                Text(confirmationTitle)
                    .font(.headline)
            }

            Text(confirmationMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("Cancel") {
                    pendingConfirmation = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("linux-confirm-cancel")

                Button(confirmationActionTitle) {
                    performConfirmedOperation()
                }
                .buttonStyle(.borderedProminent)
                .tint(isRestartConfirmation ? .red : .accentColor)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("linux-confirm-action")
            }
        }
        .padding(18)
        .frame(maxWidth: 460)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.primary.opacity(0.14))
        }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .padding(24)
    }

    private var confirmationActionTitle: String {
        switch pendingConfirmation {
        case let .updateHost(host): "Update \(host.displayName)"
        case .updateAll: "Update Sequentially"
        case let .restartHost(host): "Restart \(host.displayName)"
        case .restartAll: "Restart Sequentially"
        case nil: "Continue"
        }
    }

    private var isRestartConfirmation: Bool {
        switch pendingConfirmation {
        case .restartHost, .restartAll: true
        case .updateHost, .updateAll, nil: false
        }
    }

    private func performConfirmedOperation() {
        guard let confirmation = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch confirmation {
        case let .updateHost(host):
            Task { await model.updateLinux(on: host) }
        case .updateAll:
            Task { await model.updateLinuxOnAvailableHosts() }
        case let .restartHost(host):
            Task { await model.restartLinux(on: host) }
        case .restartAll:
            Task { await model.restartLinuxOnRequiredHosts() }
        }
    }

    private var statusText: String {
        if model.isRestartingLinux {
            return "Restarting \(model.linuxRestartCompletedCount) of \(model.linuxRestartTotalCount) completed"
        }
        if model.isUpdatingLinux {
            return "Updating \(model.linuxUpdateCompletedCount) of \(model.linuxUpdateTotalCount) completed"
        }
        if model.isCheckingLinuxUpdates {
            return "Refreshing package metadata across the Linux fleet…"
        }
        return LinuxUpdateSummaryText.header(for: model.linuxUpdateSummary)
    }
}

private struct ObserverStatusDetailRow: View {
    let host: FleetHost
    let outcome: ObserverStatusFetchOutcome?

    private var diagnostic: ObserverStatusDiagnostic {
        ObserverStatusDiagnosticBuilder.build(from: outcome)
    }

    private var statusColor: Color {
        switch diagnostic.state {
        case .available:
            if outcome?.snapshot?.maintenanceActivity != nil { return .blue }
            if outcome?.snapshot?.restartRequiredCount ?? 0 > 0 { return .orange }
            return .green
        case .missing: return .secondary
        case .offline: return .red
        case .invalid: return .orange
        }
    }

    private var statusSymbol: String {
        switch diagnostic.state {
        case .available:
            outcome?.snapshot?.maintenanceActivity == nil
                ? "checkmark.circle.fill"
                : "arrow.triangle.2.circlepath"
        case .missing: "clock"
        case .offline: "wifi.slash"
        case .invalid: "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusSymbol)
                .foregroundStyle(statusColor)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(host.displayName)
                        .font(.caption.weight(.semibold))
                    Text(diagnostic.statusTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(statusColor)
                }
                Text(diagnostic.restartDescription)
                    .font(.caption2.weight(.medium))
                Text(diagnostic.verificationDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                if let appVersion = diagnostic.appVersion {
                    Text(appVersion)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let generatedAt = diagnostic.generatedAt {
                    Text(generatedAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help(generatedAt.formatted(date: .abbreviated, time: .standard))
                } else {
                    Text(diagnostic.detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(9)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct LinuxMachineUpdateRow: View {
    let host: FleetHost
    let presentation: LinuxUpdatePresentation
    let progress: HostLinuxUpdateProgress?
    let restartProgress: HostLinuxRestartProgress?
    let isBusy: Bool
    let isRestartBusy: Bool
    let onUpdate: () -> Void
    let onRestart: () -> Void

    private var snapshot: LinuxUpdateSnapshot {
        presentation.packageSnapshot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(statusColor.opacity(0.15))
                    Image(systemName: host.systemImage)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(statusColor)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(host.displayName)
                            .font(.system(size: 13, weight: .semibold))
                        if snapshot.rebootRequired {
                            Label("Restart", systemImage: "arrow.clockwise.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(versionDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(updateDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 5) {
                    Label(statusTitle, systemImage: statusImage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                    if presentation.canUpdate {
                        Button("Update", action: onUpdate)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isBusy)
                    }
                    if snapshot.rebootRequired {
                        Button("Restart", action: onRestart)
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .controlSize(.small)
                            .disabled(isRestartBusy || !presentation.canRestart)
                            .help(
                                presentation.canRestart
                                    ? "Restart this machine and verify it returns"
                                    : "Restart is unavailable until the machine is online"
                            )
                    }
                }
            }

            if let progress {
                Label(progress.detail, systemImage: progressImage)
                    .font(.caption2)
                    .foregroundStyle(progressColor)
                    .lineLimit(2)
            }

            if let restartProgress {
                Label(restartProgress.detail, systemImage: restartProgressImage)
                    .font(.caption2)
                    .foregroundStyle(restartProgressColor)
                    .lineLimit(2)
            }

            ForEach(Array(snapshot.availablePackages.prefix(2)), id: \.name) { package in
                HStack(spacing: 5) {
                    Image(systemName: "shippingbox")
                    Text(package.name)
                        .fontWeight(.medium)
                    Text(package.versionTransition)
                        .foregroundStyle(.secondary)
                }
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
            }
            if snapshot.packageUpdateCount > 2 {
                Text("Showing 2 of \(snapshot.packageUpdateCount) system package version changes")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let checkedAt = snapshot.checkedAt {
                Label(
                    "Packages checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))",
                    systemImage: "clock"
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            if let restartCheckedAt = snapshot.restartCheckedAt {
                LinuxRestartVerificationLabel(
                    rebootRequired: snapshot.rebootRequired,
                    checkedAt: restartCheckedAt
                )
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.045))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.primary.opacity(0.06))
                }
        )
    }

    private var versionDetail: String {
        let distribution = snapshot.distribution ?? "Linux version not checked"
        return snapshot.kernelVersion.map { "\(distribution) · kernel \($0)" } ?? distribution
    }

    private var updateDetail: String {
        guard presentation.connectionStatus == .online else {
            return presentation.displayDetail
        }
        switch snapshot.state {
        case .notChecked, .checking, .offline, .unsupported, .failed:
            return snapshot.detail
        case .current, .updateAvailable:
            break
        }
        let manager = snapshot.packageManager?.uppercased() ?? "Packages"
        return "\(manager) · \(snapshot.packageUpdateCount) system · \(snapshot.snapUpdateCount) Snap · \(snapshot.flatpakUpdateCount) Flatpak"
    }

    private var statusTitle: String {
        if let restartProgress, !restartProgress.phase.isTerminal { return restartStatusTitle }
        if progress?.phase == .updating { return "Updating" }
        switch presentation.connectionStatus {
        case .offline: return "Offline"
        case .accessIssue: return "Access issue"
        case .pending: return "Checking connection"
        case .online: break
        }
        return switch snapshot.state {
        case .notChecked: "Online · not checked"
        case .checking: "Online · checking"
        case .current: "Online · packages current"
        case .updateAvailable: "Online · \(snapshot.totalUpdateCount) available"
        case .offline: "Online · package check stale"
        case .unsupported: "Online · unsupported"
        case .failed: "Online · check failed"
        }
    }

    private var statusImage: String {
        if let restartProgress, !restartProgress.phase.isTerminal { return "arrow.clockwise.circle" }
        if progress?.phase == .updating { return "arrow.triangle.2.circlepath" }
        switch presentation.connectionStatus {
        case .offline: return "wifi.slash"
        case .accessIssue: return "person.crop.circle.badge.exclamationmark"
        case .pending: return "arrow.clockwise"
        case .online: break
        }
        return switch snapshot.state {
        case .notChecked: "questionmark.circle"
        case .checking: "arrow.clockwise"
        case .current: "checkmark.circle.fill"
        case .updateAvailable: "arrow.up.circle.fill"
        case .offline: "wifi.slash"
        case .unsupported: "nosign"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        if let restartProgress, !restartProgress.phase.isTerminal { return .orange }
        if progress?.phase == .updating { return .blue }
        switch presentation.connectionStatus {
        case .offline: return .red
        case .accessIssue: return .orange
        case .pending: return .blue
        case .online: break
        }
        return switch snapshot.state {
        case .notChecked: .secondary
        case .checking: .blue
        case .current: .green
        case .updateAvailable: .blue
        case .offline: .red
        case .unsupported: .secondary
        case .failed: .orange
        }
    }

    private var progressImage: String {
        switch progress?.phase {
        case .notAttempted: "circle"
        case .updating: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "xmark.octagon.fill"
        case nil: "circle"
        }
    }

    private var progressColor: Color {
        switch progress?.phase {
        case .notAttempted: .secondary
        case .updating: .blue
        case .succeeded: .green
        case .offline: .orange
        case .failed: .red
        case nil: .secondary
        }
    }

    private var restartStatusTitle: String {
        switch restartProgress?.phase {
        case .waiting: "Waiting"
        case .issuing: "Restarting"
        case .waitingForOffline: "Shutting down"
        case .waitingForOnline: "Starting up"
        case .verifying: "Verifying"
        case .succeeded: "Restarted"
        case .offline: "Still offline"
        case .failed: "Restart failed"
        case nil: "Restart"
        }
    }

    private var restartProgressImage: String {
        switch restartProgress?.phase {
        case .waiting: "circle"
        case .issuing, .waitingForOffline, .waitingForOnline, .verifying: "arrow.clockwise.circle"
        case .succeeded: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "xmark.octagon.fill"
        case nil: "circle"
        }
    }

    private var restartProgressColor: Color {
        switch restartProgress?.phase {
        case .waiting: .secondary
        case .issuing, .waitingForOffline, .waitingForOnline, .verifying: .orange
        case .succeeded: .green
        case .offline: .orange
        case .failed: .red
        case nil: .secondary
        }
    }
}

private struct LinuxRestartVerificationLabel: View {
    let rebootRequired: Bool
    let checkedAt: Date

    var body: some View {
        Label(detail, systemImage: systemImage)
            .font(.caption2)
            .foregroundStyle(rebootRequired ? Color.orange : Color.secondary)
    }

    private var detail: String {
        let status = rebootRequired ? "Restart required" : "No restart required"
        let timestamp = checkedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(status) · verified \(timestamp)"
    }

    private var systemImage: String {
        rebootRequired ? "arrow.clockwise.circle.fill" : "checkmark.circle"
    }
}


struct CodexView: View {
    @ObservedObject var model: FleetModel
    let onUpdateAvailable: () -> Void
    @State private var pendingDesktopAppHost: FleetHost?
    @State private var isConfirmingAllDesktopApps = false
    @State private var isConfirmingAvailableDesktopApps = false
    @State private var isConfirmingUpdateCenter = false
    @State private var selectedSubview: CodexSubview = .desktopApp
    @State private var cliFilter: UpdateMachineFilter = .all
    @State private var desktopAppFilter: UpdateMachineFilter = .all

    private var filteredCLIHosts: [FleetHost] {
        model.hosts.filter { host in
            UpdateMachineFilterMatcher.matches(
                codexCLIState: model.codexFleetVersionState(for: host),
                filter: cliFilter
            )
        }
    }

    private var filteredDesktopAppHosts: [FleetHost] {
        model.codexDesktopAppHosts.filter { host in
            UpdateMachineFilterMatcher.matches(
                desktopAppState: model.codexDesktopAppReleaseState(for: host),
                filter: desktopAppFilter
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Picker("Update view", selection: $selectedSubview) {
                        Text("Desktop App (\(model.codexDesktopAppHosts.count))").tag(CodexSubview.desktopApp)
                        Text("CLI (\(model.hosts.count))").tag(CodexSubview.cli)
                        Text("Linux (\(model.linuxUpdateHosts.count))").tag(CodexSubview.linux)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if selectedSubview != .linux {
                        Toggle("Alerts", isOn: Binding(
                            get: { model.codexUpdateAlertsEnabled },
                            set: { model.setCodexUpdateAlertsEnabled($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                        .help("Notify once when a new Codex release affects an online machine")
                    }
                }

                if selectedSubview != .linux {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 10) {
                            Image(systemName: updateCenterIcon)
                                .font(.title3)
                                .foregroundStyle(updateCenterColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Update Center")
                                    .font(.subheadline.weight(.semibold))
                                Text(model.codexUpdateCenterStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if model.codexUpdateCenterSummary.totalUpdateCount > 0 {
                                Button(model.isUpdatingAllCodex ? "Updating…" : "Update \(model.codexUpdateCenterSummary.totalUpdateCount)") {
                                    isConfirmingUpdateCenter = true
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            Button(model.isCheckingAllUpdates ? "Checking…" : "Check All") {
                                Task { await model.checkAllUpdatesNow() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("Run read-only update check")
                            .help("Refresh versions and update sources without installing or restarting")
                        }

                        if let check = model.localUpdateAudit,
                           let status = model.localUpdateAuditStatusText {
                            HStack(spacing: 5) {
                                Image(systemName: readOnlyCheckIcon(for: check.state))
                                Text(model.localUpdateAuditStatusLabel)
                                    .fontWeight(.semibold)
                                Text("· \(status)")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                if !check.state.isTerminal,
                                   let completed = check.completed,
                                   let total = check.total {
                                    Text("\(completed)/\(total)")
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(readOnlyCheckColor(for: check.state))
                            .help(check.detail)

                            if !check.state.isTerminal,
                               let completed = check.completed,
                               let total = check.total,
                               total > 0 {
                                ProgressView(value: Double(completed), total: Double(total))
                                    .progressViewStyle(.linear)
                                    .accessibilityLabel("Read-only update check progress")
                                    .accessibilityValue("\(completed) of \(total) steps complete")
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                    .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning || model.isCheckingCodexRelease || model.isCheckingCodexDesktopAppRelease)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if selectedSubview == .linux {
                LinuxUpdatesView(model: model)
            } else if selectedSubview == .desktopApp {
                desktopAppContent
            } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Codex CLI")
                        .font(.headline)
                    Text(releaseDetail)
                        .font(.caption)
                        .foregroundStyle(model.codexReleaseCheckFailed ? Color.orange : Color.secondary)
                    if !model.isCheckingCodexRelease {
                        Text(model.codexReleaseFreshnessText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button {
                    Task { await model.checkCodexReleaseNow() }
                } label: {
                    Label(
                        model.isCheckingCodexRelease ? "Checking…" : "Check Latest",
                        systemImage: "arrow.clockwise"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isCheckingCodexRelease || model.isRefreshing || model.isAnyUpdateOperationRunning)

                if model.codexUpdateAvailableCount > 0 {
                    Button("Update \(model.codexUpdateAvailableCount)", action: onUpdateAvailable)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning)
                }
            }
            .padding(12)

            HStack(spacing: 6) {
                UpdateFilterButton(
                    filter: .current,
                    value: model.codexFleetVersionSummary.currentCount,
                    color: .green,
                    selection: $cliFilter
                )
                UpdateFilterButton(
                    filter: .updates,
                    value: model.codexFleetVersionSummary.updateAvailableCount,
                    color: model.codexFleetVersionSummary.updateAvailableCount > 0 ? .blue : .secondary,
                    selection: $cliFilter
                )
                UpdateFilterButton(
                    filter: .offline,
                    value: model.codexFleetVersionSummary.offlineCount,
                    color: model.codexFleetVersionSummary.offlineCount > 0 ? .red : .secondary,
                    selection: $cliFilter
                )
                UpdateFilterButton(
                    filter: .unknown,
                    value: model.codexFleetVersionSummary.unavailableCount,
                    color: model.codexFleetVersionSummary.unavailableCount > 0 ? .orange : .secondary,
                    selection: $cliFilter
                )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            if let resultSummary = model.codexUpdateOutcomeSummary,
               !model.isUpdatingCodex {
                HStack(spacing: 8) {
                    Label(resultSummary, systemImage: cliResultImage)
                        .font(.caption2.weight(model.codexUpdateProblemCount > 0 ? .semibold : .regular))
                        .foregroundStyle(cliResultColor)
                        .lineLimit(1)
                        .help(model.codexUpdateOutcomeHelp)
                    Spacer(minLength: 4)
                    if model.codexUpdateResultIsHistorical {
                        Button("Clear Result") {
                            Task { await model.clearCodexUpdateResult() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Remove the saved operation result; live Current and Update Available status remains")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            Divider()

            if filteredCLIHosts.isEmpty {
                EmptyUpdateFilterView(filter: cliFilter) {
                    cliFilter = .all
                }
            } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredCLIHosts) { host in
                        CodexMachineRow(
                            host: host,
                            snapshot: model.snapshots[host.id] ?? HostSnapshot(),
                            state: model.codexFleetVersionState(for: host),
                            latestVersion: model.latestCodexVersion,
                            updateProgress: model.codexUpdates[host.id],
                            updateProgressIsHistorical: model.codexUpdateResultIsHistorical,
                            isUpdateBusy: model.isAnyUpdateOperationRunning,
                            onUpdate: { Task { await model.updateCodex(on: host) } }
                        )
                    }

                }
                .padding(12)
            }
            }
            }
        }
        .confirmationDialog(
            model.codexUpdateCenterSummary.confirmationTitle,
            isPresented: $isConfirmingUpdateCenter,
            titleVisibility: .visible
        ) {
            Button("Update All Available") {
                Task { await model.updateAllAvailableCodex() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(updateCenterConfirmationDetail)
        }
        .confirmationDialog(
            "Check and update the ChatGPT desktop app on \(pendingDesktopAppHost?.displayName ?? "this machine")?",
            isPresented: Binding(
                get: { pendingDesktopAppHost != nil },
                set: { if !$0 { pendingDesktopAppHost = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let host = pendingDesktopAppHost {
                Button("Check & Update \(host.displayName)") {
                    pendingDesktopAppHost = nil
                    Task { await model.updateCodexDesktopApp(on: host) }
                }
            }
            Button("Cancel", role: .cancel) { pendingDesktopAppHost = nil }
        } message: {
            if let host = pendingDesktopAppHost, model.codexDesktopAppUsesPacman(on: [host]) {
                Text("On Arch, updating ChatGPT runs a full system upgrade. Omarchy uses its own updater. Other packages may change, and Fleetlight will reopen ChatGPT if it was running.")
            } else {
                Text("If OpenAI has an update, ChatGPT will close and reopen automatically. Fleetlight stays open.")
            }
        }
        .confirmationDialog(
            "Update ChatGPT on \(model.codexDesktopAppUpdateAvailableHosts.count) machine\(model.codexDesktopAppUpdateAvailableHosts.count == 1 ? "" : "s")?",
            isPresented: $isConfirmingAvailableDesktopApps,
            titleVisibility: .visible
        ) {
            Button("Update \(model.codexDesktopAppUpdateAvailableHosts.count)") {
                Task { await model.updateCodexDesktopAppsOnAvailableHosts() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.codexDesktopAppUsesPacman(on: model.codexDesktopAppUpdateAvailableHosts) {
                Text("Only machines with a ChatGPT update will run. Arch systems get a full upgrade, using Omarchy’s updater where installed. Other packages may change. Fleetlight reopens ChatGPT if it was running.")
            } else {
                Text("Only machines with an available ChatGPT desktop update will be changed. ChatGPT restarts automatically after installation.")
            }
        }
        .confirmationDialog(
            "Check and update ChatGPT on all configured desktop machines?",
            isPresented: $isConfirmingAllDesktopApps,
            titleVisibility: .visible
        ) {
            Button("Check & Update \(model.codexDesktopAppHosts.count) Machines") {
                Task { await model.updateCodexDesktopAppsOnAllHosts() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.codexDesktopAppUsesPacman(on: model.codexDesktopAppHosts) {
                Text("Fleetlight checks one machine at a time. On Arch, updating ChatGPT runs a full system upgrade, using Omarchy’s updater where installed. Other packages may change. Fleetlight reopens ChatGPT if it was running.")
            } else {
                Text("Each machine is checked sequentially. ChatGPT restarts only where its verified update provider installs a newer version.")
            }
        }
    }

    private func readOnlyCheckIcon(for state: MobileControlJobState) -> String {
        switch state {
        case .queued, .running: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .partial: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    private func readOnlyCheckColor(for state: MobileControlJobState) -> Color {
        switch state {
        case .queued, .running: .blue
        case .succeeded: .green
        case .partial: .secondary
        case .failed: .red
        }
    }

    private var desktopAppContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Text("ChatGPT desktop app")
                    .font(.headline)
                    .lineLimit(1)
                Text(desktopAppReleaseDetail)
                    .font(.caption)
                    .foregroundStyle(model.codexDesktopAppReleaseCheckFailed ? Color.orange : Color.primary.opacity(0.78))
                    .lineLimit(2)
                    .help(desktopAppReleaseDetail)
                Text(desktopAppVersionDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(desktopAppVersionDetail)

                HStack(spacing: 6) {
                    if !model.isCheckingCodexDesktopAppRelease,
                       model.codexDesktopAppHosts.contains(where: { $0.codexDesktopAppPlatform == .macOS }) {
                        Label(model.codexDesktopAppReleaseFreshnessText, systemImage: "clock")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        model.copyCodexDesktopAppReport()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Copy Report")
                    .help("Copy desktop app report")

                    Button {
                        Task { await model.checkCodexDesktopAppReleaseNow() }
                    } label: {
                        Label(
                            model.isCheckingCodexDesktopAppRelease ? "Checking…" : "Check",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isRefreshing || model.isCheckingCodexDesktopAppRelease || model.isAnyUpdateOperationRunning)

                    if model.codexDesktopAppReleaseSummary.updateAvailableCount > 0 {
                        Button("Update \(model.codexDesktopAppReleaseSummary.updateAvailableCount)") {
                            isConfirmingAvailableDesktopApps = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning)
                    } else {
                        Button("Check & Update") {
                            isConfirmingAllDesktopApps = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.isRefreshing || model.isAnyUpdateOperationRunning)
                    }
                }
            }
            .padding(12)

            HStack(spacing: 6) {
                UpdateFilterButton(
                    filter: .current,
                    value: model.codexDesktopAppReleaseSummary.currentCount,
                    color: .green,
                    selection: $desktopAppFilter
                )
                UpdateFilterButton(
                    filter: .updates,
                    value: model.codexDesktopAppReleaseSummary.updateAvailableCount,
                    color: model.codexDesktopAppReleaseSummary.updateAvailableCount > 0 ? .blue : .secondary,
                    selection: $desktopAppFilter
                )
                UpdateFilterButton(
                    filter: .offline,
                    value: model.codexDesktopAppReleaseSummary.offlineCount,
                    color: model.codexDesktopAppReleaseSummary.offlineCount > 0 ? .red : .secondary,
                    selection: $desktopAppFilter
                )
                UpdateFilterButton(
                    filter: .missing,
                    value: model.codexDesktopAppReleaseSummary.missingCount,
                    color: model.codexDesktopAppReleaseSummary.missingCount > 0 ? .orange : .secondary,
                    selection: $desktopAppFilter
                )
                UpdateFilterButton(
                    filter: .unknown,
                    value: model.codexDesktopAppReleaseSummary.unavailableCount,
                    color: model.codexDesktopAppReleaseSummary.unavailableCount > 0 ? .orange : .secondary,
                    selection: $desktopAppFilter
                )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()

            if filteredDesktopAppHosts.isEmpty {
                EmptyUpdateFilterView(filter: desktopAppFilter) {
                    desktopAppFilter = .all
                }
            } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredDesktopAppHosts) { host in
                        CodexDesktopAppMachineRow(
                            host: host,
                            snapshot: model.snapshots[host.id] ?? HostSnapshot(),
                            releaseState: model.codexDesktopAppReleaseState(for: host),
                            latestRelease: model.latestCodexDesktopAppRelease,
                            updateProgress: model.codexDesktopAppUpdates[host.id],
                            isUpdateBusy: model.isAnyUpdateOperationRunning,
                            onUpdate: { pendingDesktopAppHost = host }
                        )
                    }
                }
                .padding(12)
            }
            }
        }
    }

    private var updateCenterIcon: String {
        if model.codexReleaseCheckFailed
            || model.codexDesktopAppReleaseCheckFailed
            || model.codexDesktopAppReleaseSummary.missingCount > 0
            || model.codexDesktopAppReleaseSummary.unavailableCount > 0 {
            return "exclamationmark.triangle.fill"
        }
        if !model.hasCheckedUpdateTarget { return "questionmark.circle.fill" }
        return model.codexUpdateCenterSummary.totalUpdateCount > 0
            ? "arrow.down.circle.fill"
            : "checkmark.circle.fill"
    }

    private var cliResultImage: String {
        if model.codexUpdateFailedCount > 0 { return "exclamationmark.octagon.fill" }
        if model.codexUpdateOfflineCount > 0 { return "wifi.slash" }
        return "checkmark.circle.fill"
    }

    private var cliResultColor: Color {
        if model.codexUpdateFailedCount > 0 { return .red }
        if model.codexUpdateOfflineCount > 0 { return .orange }
        return .green
    }

    private var updateCenterColor: Color {
        if model.codexReleaseCheckFailed
            || model.codexDesktopAppReleaseCheckFailed
            || model.codexDesktopAppReleaseSummary.missingCount > 0
            || model.codexDesktopAppReleaseSummary.unavailableCount > 0 { return .orange }
        if !model.hasCheckedUpdateTarget { return .secondary }
        return model.codexUpdateCenterSummary.totalUpdateCount > 0 ? .blue : .green
    }

    private var updateCenterConfirmationDetail: String {
        let restart = model.codexUpdateCenterSummary.desktopAppUpdateCount > 0
            ? " ChatGPT desktop apps may restart after a verified update."
            : ""
        return model.codexUpdateCenterSummary.confirmationDetail + restart
    }

    private var releaseDetail: String {
        if model.isCheckingCodexRelease {
            return "Checking npm for the latest stable release…"
        }
        if let latestCodexVersion = model.latestCodexVersion {
            return model.codexReleaseCheckFailed
                ? "Last known stable \(latestCodexVersion)"
                : "Latest stable \(latestCodexVersion)"
        }
        return model.codexReleaseCheckFailed
            ? "Latest stable release is temporarily unavailable"
            : "Latest stable release has not been checked yet"
    }

    private var desktopAppReleaseDetail: String {
        if model.isCheckingCodexDesktopAppRelease {
            return "Checking the macOS release feed and Linux package candidates…"
        }
        let hasMacApps = model.codexDesktopAppHosts.contains { $0.codexDesktopAppPlatform == .macOS }
        let hasLinuxApps = model.codexDesktopAppHosts.contains { $0.codexDesktopAppPlatform == .linux }
        if hasLinuxApps, !hasMacApps { return "Linux candidates are checked per machine" }
        if let release = model.latestCodexDesktopAppRelease {
            let prefix = model.codexDesktopAppReleaseCheckFailed ? "last known " : ""
            let macDetail = "macOS \(prefix)\(release.version) · build \(release.build)"
            return hasLinuxApps ? "\(macDetail) · Linux checked per machine" : macDetail
        }
        return model.codexDesktopAppReleaseCheckFailed
            ? "The macOS appcast is temporarily unavailable · Linux candidates are checked per machine"
            : "The macOS release has not been checked yet"
    }

    private var desktopAppVersionDetail: String {
        let installed = model.codexDesktopAppHosts.compactMap { host -> (version: String, build: String?)? in
            guard let snapshot = model.snapshots[host.id],
                  snapshot.state == .online,
                  let version = snapshot.codexDesktopAppVersion else { return nil }
            return (version, snapshot.codexDesktopAppBuild)
        }
        guard !installed.isEmpty else { return "Installed app version unavailable until the next successful refresh" }

        let uniqueVersions = Set(installed.map(\.version))
        if uniqueVersions.count == 1, let version = installed.first?.version {
            let coverage = installed.count == model.codexDesktopAppHosts.count
                ? "all \(installed.count) machines"
                : "\(installed.count) of \(model.codexDesktopAppHosts.count) machines"
            let reportingMacBuilds = model.codexDesktopAppHosts.compactMap { host -> String? in
                guard host.codexDesktopAppPlatform == .macOS,
                      let snapshot = model.snapshots[host.id],
                      snapshot.state == .online else { return nil }
                return snapshot.codexDesktopAppBuild
            }
            let onlineMacCount = model.codexDesktopAppHosts.filter {
                $0.codexDesktopAppPlatform == .macOS && model.snapshots[$0.id]?.state == .online
            }.count
            let builds = Set(reportingMacBuilds)
            let buildDetail = onlineMacCount > 0 && reportingMacBuilds.count == onlineMacCount && builds.count == 1
                ? " · macOS build \(builds.first!)"
                : ""
            return "Installed \(version) on \(coverage)\(buildDetail)"
        }
        return "\(installed.count) of \(model.codexDesktopAppHosts.count) machines reporting · \(uniqueVersions.count) installed versions"
    }
}

private struct CodexDesktopAppMachineRow: View {
    let host: FleetHost
    let snapshot: HostSnapshot
    let releaseState: CodexDesktopAppReleaseState
    let latestRelease: CodexDesktopAppRelease?
    let updateProgress: HostCodexUpdateProgress?
    let isUpdateBusy: Bool
    let onUpdate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(statusColor.opacity(0.15))
                Image(systemName: host.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(host.displayName)
                        .font(.system(size: 13, weight: .semibold))
                    Text(host.id)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text(platformLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                    if let providerLabel {
                        Text(providerLabel)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(versionDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let checkedDetail {
                    Label(checkedDetail, systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if let updateProgress {
                    Label(updateProgress.detail, systemImage: progressImage)
                        .font(.caption2)
                        .foregroundStyle(progressColor)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 5) {
                Label(statusTitle, systemImage: statusImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
                if canUpdate {
                    Button(releaseState == .updateAvailable ? "Update" : "Check & Update", action: onUpdate)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUpdateBusy)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.045))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.primary.opacity(0.06))
                }
        )
    }

    private var canUpdate: Bool {
        snapshot.state == .online && snapshot.codexDesktopAppVersion != nil
    }

    private var checkedDetail: String? {
        guard let checkedAt = snapshot.codexDesktopAppReleaseCheckedAt else { return nil }
        return "Update source checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private var versionDetail: String {
        switch snapshot.state {
        case .checking: return "Checking installed app version…"
        case .waking: return "Machine is waking…"
        case .unreachable: return "Could not connect to read the app version"
        case .online:
            guard let version = snapshot.codexDesktopAppVersion else {
                return "ChatGPT desktop app is not installed"
            }
            let build = snapshot.codexDesktopAppBuild.map { " · build \($0)" } ?? ""
            if releaseState == .updateAvailable {
                if host.codexDesktopAppPlatform == .linux,
                   let candidate = snapshot.codexDesktopAppAvailableVersion {
                    return "Installed \(version)\(build) · available \(candidate)"
                }
                if let latestRelease {
                    return "Installed \(version)\(build) · latest \(latestRelease.version) (build \(latestRelease.build))"
                }
            }
            return "Installed \(version)\(build)"
        }
    }

    private var platformLabel: String {
        switch host.codexDesktopAppPlatform {
        case .macOS: "macOS"
        case .linux: "Linux"
        case nil: "Desktop"
        }
    }

    private var providerLabel: String? {
        switch snapshot.codexDesktopAppUpdateProvider {
        case .macOSAppcast: "Signed appcast"
        case .linuxAPT: "OpenAI APT"
        case .linuxPacman: "Pacman repository"
        case nil: snapshot.state == .online ? "Provider unverified" : nil
        }
    }

    private var statusTitle: String {
        if let phase = updateProgress?.phase {
            switch phase {
            case .notAttempted: return "Waiting"
            case .updating: return "Checking"
            case .succeeded: return "Verified"
            case .offline: return "Offline"
            case .failed: return "Needs attention"
            }
        }
        switch releaseState {
        case .current: return "Current"
        case .updateAvailable: return "Update available"
        case .offline: return "Offline"
        case .missing: return "Not installed"
        case .unavailable:
            if snapshot.state == .checking { return "Checking" }
            if snapshot.state == .waking { return "Waking" }
            return "Unknown"
        }
    }

    private var statusImage: String {
        switch updateProgress?.phase {
        case .updating: return "arrow.triangle.2.circlepath"
        case .succeeded: return "checkmark.circle.fill"
        case .offline: return "wifi.slash"
        case .failed: return "exclamationmark.triangle.fill"
        case .notAttempted, nil:
            switch releaseState {
            case .current: return "checkmark.circle.fill"
            case .updateAvailable: return "arrow.up.circle.fill"
            case .offline: return "wifi.slash"
            case .missing, .unavailable: return "questionmark.circle"
            }
        }
    }

    private var statusColor: Color {
        switch updateProgress?.phase {
        case .updating: return .blue
        case .succeeded: return .green
        case .offline: return .orange
        case .failed: return .red
        case .notAttempted, nil:
            switch releaseState {
            case .current: return .green
            case .updateAvailable: return .blue
            case .offline: return .red
            case .missing, .unavailable: return .orange
            }
        }
    }

    private var progressImage: String {
        switch updateProgress?.phase {
        case .notAttempted: "circle"
        case .updating: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "xmark.octagon.fill"
        case nil: "circle"
        }
    }

    private var progressColor: Color {
        switch updateProgress?.phase {
        case .notAttempted: .secondary
        case .updating: .blue
        case .succeeded: .green
        case .offline: .orange
        case .failed: .red
        case nil: .secondary
        }
    }
}

private struct CodexMachineRow: View {
    let host: FleetHost
    let snapshot: HostSnapshot
    let state: CodexFleetVersionState
    let latestVersion: String?
    let updateProgress: HostCodexUpdateProgress?
    let updateProgressIsHistorical: Bool
    let isUpdateBusy: Bool
    let onUpdate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.15))
                Image(systemName: host.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(host.displayName)
                        .font(.system(size: 13, weight: .semibold))
                    Text(host.id)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Text(versionDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let updateProgress {
                    Label(
                        updateProgressIsHistorical
                            ? "Previous result · \(updateProgress.detail)"
                            : updateProgress.detail,
                        systemImage: updateProgressImage
                    )
                        .font(.caption2)
                        .foregroundStyle(updateProgressColor)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 5) {
                Label(statusTitle, systemImage: statusImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)

                if state == .updateAvailable {
                    Button("Update", action: onUpdate)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUpdateBusy)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(0.045))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.primary.opacity(0.06))
                }
        )
    }

    private var versionDetail: String {
        switch snapshot.state {
        case .checking:
            return "Checking installed version…"
        case .waking:
            return "Machine is waking…"
        case .unreachable:
            return "Could not connect to read the installed version"
        case .online:
            guard let installedVersion = snapshot.codexVersion else {
                return "Installed version unavailable"
            }
            if installedVersion == "Not installed" {
                return "Codex is not installed"
            }
            if installedVersion == "Unavailable" {
                return "Installed version unavailable"
            }
            if state == .updateAvailable, let latestVersion {
                return "Installed \(installedVersion) · latest \(latestVersion)"
            }
            return "Installed \(installedVersion)"
        }
    }

    private var statusTitle: String {
        switch state {
        case .current:
            return "Current"
        case .updateAvailable:
            return "Update available"
        case .offline:
            return "Offline"
        case .unavailable:
            if snapshot.state == .checking { return "Checking" }
            if snapshot.state == .waking { return "Waking" }
            if snapshot.codexVersion == "Not installed" { return "Not installed" }
            return "Unknown"
        }
    }

    private var statusImage: String {
        switch state {
        case .current: "checkmark.circle.fill"
        case .updateAvailable: "arrow.up.circle.fill"
        case .offline: "wifi.slash"
        case .unavailable: "questionmark.circle"
        }
    }

    private var statusColor: Color {
        switch state {
        case .current: .green
        case .updateAvailable: .blue
        case .offline: .red
        case .unavailable: .orange
        }
    }

    private var updateProgressImage: String {
        switch updateProgress?.phase {
        case .notAttempted: "circle"
        case .updating: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "xmark.octagon.fill"
        case nil: "circle"
        }
    }

    private var updateProgressColor: Color {
        switch updateProgress?.phase {
        case .notAttempted: .secondary
        case .updating: .blue
        case .succeeded: .green
        case .offline: .orange
        case .failed: .red
        case nil: .secondary
        }
    }
}

private enum ComparisonScope: String, CaseIterable, Identifiable {
    case live
    case oneHour
    case sixHours
    case twentyFourHours

    var id: String { rawValue }

    var label: String {
        switch self {
        case .live: "Now"
        case .oneHour: "1h"
        case .sixHours: "6h"
        case .twentyFourHours: "24h"
        }
    }

    var hours: Double? {
        switch self {
        case .live: nil
        case .oneHour: 1
        case .sixHours: 6
        case .twentyFourHours: 24
        }
    }

    var reportLabel: String { hours == nil ? "Current snapshot" : "\(label) vs previous \(label)" }

    func subtitle(ordering: FleetTimingRankingMode) -> String {
        if hours == nil { return "Current values ranked fastest to slowest" }
        switch ordering {
        case .speed:
            return "Verified \(label) averages ranked fastest to slowest"
        case .change:
            return "Most improved to most regressed vs previous \(label)"
        }
    }
}

struct CompareView: View {
    @ObservedObject var model: FleetModel
    @State private var metric: FleetTimingMetric = .ping
    @State private var scope: ComparisonScope = .live
    @State private var rankingMode: FleetTimingRankingMode = .speed

    private var effectiveRankingMode: FleetTimingRankingMode {
        scope == .live ? .speed : rankingMode
    }

    private func comparisonRanks() -> [FleetTimingRank] {
        if scope == .live {
            return FleetTimingRanker.rank(hosts: model.visibleHosts, snapshots: model.snapshots, metric: metric)
        }
        guard let hours = scope.hours else { return [] }
        let endAt = model.historyReferenceTime
        let periodComparisons = Dictionary(uniqueKeysWithValues: model.visibleHosts.map { host in
            (
                host.id,
                model.timingPeriodComparison(
                    for: host.id,
                    hours: hours,
                    metric: metric,
                    endAt: endAt
                )
            )
        })
        return FleetTimingRanker.rank(
            hosts: model.visibleHosts,
            snapshots: model.snapshots,
            periodComparisons: periodComparisons,
            ordering: effectiveRankingMode
        )
    }

    var body: some View {
        let ranks = comparisonRanks()
        let measuredRanks = ranks.filter(\.isMeasured)
        let hasHistoricalEvidence = scope != .live && ranks.contains {
            ($0.periodComparison?.previous.sampleCount ?? 0) > 0
        }
        let summary = FleetTimingSummary(ranks: ranks)
        let changeSummary = FleetTimingChangeSummary(ranks: ranks)
        let best = measuredRanks.min { left, right in
            let leftValue = left.valueMilliseconds ?? Int.max
            let rightValue = right.valueMilliseconds ?? Int.max
            return leftValue == rightValue ? left.host.id < right.host.id : leftValue < rightValue
        }
        let positionedRanks = effectiveRankingMode == .change
            ? ranks.filter { !$0.host.isLocal && ($0.periodComparison?.isChangeComparable == true) }
            : measuredRanks
        let maximumValue = max(1, measuredRanks.compactMap(\.valueMilliseconds).max() ?? 1)

        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fleet comparison")
                            .font(.headline)
                        Text(scope.subtitle(ordering: effectiveRankingMode))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Metric", selection: $metric) {
                        ForEach(FleetTimingMetric.allCases) { metric in
                            Text(metric.displayName).tag(metric)
                        }
                    }
                    .frame(width: 165)
                    Button {
                        model.copyComparison(
                            metric: metric,
                            ranks: ranks,
                            scopeLabel: scope.reportLabel,
                            ordering: effectiveRankingMode
                        )
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy this comparison")
                }

                HStack(spacing: 8) {
                    Picker("Window", selection: $scope) {
                        ForEach(ComparisonScope.allCases) { scope in
                            Text(scope.label).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if scope != .live {
                        Picker("Order", selection: $rankingMode) {
                            ForEach(FleetTimingRankingMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 145)
                    }
                }
            }
            .padding(12)

            Divider()

            if measuredRanks.isEmpty && !hasHistoricalEvidence {
                ContentUnavailableView(
                    "No \(metric.displayName.lowercased()) measurements",
                    systemImage: "chart.bar.xaxis",
                    description: Text(
                        scope == .live
                            ? "Refresh the fleet to collect comparable current values."
                            : "No verified \(metric.displayName.lowercased()) history exists in \(scope.label) yet."
                    )
                )
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        comparisonSummary(
                            best: best,
                            summary: summary,
                            changeSummary: changeSummary,
                            ranks: ranks
                        )

                        ForEach(ranks) { rank in
                            ComparisonRow(
                                rank: rank,
                                metric: metric,
                                position: positionedRanks.firstIndex(where: { $0.id == rank.id }).map { $0 + 1 },
                                bestValue: best?.valueMilliseconds,
                                maximumValue: maximumValue,
                                scopeLabel: scope.hours == nil ? nil : scope.label,
                                rankingMode: effectiveRankingMode
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
        .onChange(of: scope) { _, newScope in
            if newScope == .live { rankingMode = .speed }
        }
    }

    private func comparisonSummary(
        best: FleetTimingRank?,
        summary: FleetTimingSummary,
        changeSummary: FleetTimingChangeSummary,
        ranks: [FleetTimingRank]
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TrendStatCard(
                    title: "Fastest",
                    value: best?.host.displayName ?? "—",
                    systemImage: "hare"
                )
                TrendStatCard(
                    title: "Typical",
                    value: summary.medianMilliseconds.map(durationLabel) ?? "—",
                    systemImage: "timer"
                )
                TrendStatCard(
                    title: "Spread",
                    value: summary.spreadMilliseconds.map(durationLabel) ?? "—",
                    systemImage: "arrow.left.and.right"
                )
            }

            Label(comparisonContext(summary: summary, ranks: ranks), systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            if scope != .live {
                Label(periodChangeContext(changeSummary), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Label(periodEvidenceContext(changeSummary), systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Label("Coverage is the time span from the first to last valid sample, not sample density.", systemImage: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let callout = materialChangeCallout(
                    changeSummary.biggestMaterialImprovement,
                    title: "Biggest improvement",
                    directionLabel: "faster"
                ) {
                    Label(callout, systemImage: "arrow.down.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }

                if let callout = materialChangeCallout(
                    changeSummary.biggestMaterialSlowdown,
                    title: "Biggest slowdown",
                    directionLabel: "slower"
                ) {
                    Label(callout, systemImage: "arrow.up.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func materialChangeCallout(
        _ rank: FleetTimingRank?,
        title: String,
        directionLabel: String
    ) -> String? {
        guard let rank,
              let comparison = rank.periodComparison,
              let delta = comparison.deltaMilliseconds,
              let current = comparison.current.averageMilliseconds,
              let previous = comparison.previous.averageMilliseconds else { return nil }
        let changeLabel = comparison.percentChange.map {
            "\(Int(abs($0).rounded()))% \(directionLabel) · \(durationLabel(abs(delta)))"
        } ?? "new delay +\(durationLabel(abs(delta)))"
        let evidenceLabel = comparison.evidenceStrength == .limited
            ? " · limited evidence"
            : ""
        return "\(title): \(rank.host.displayName) · \(changeLabel) (\(durationLabel(previous)) → \(durationLabel(current)))\(evidenceLabel)"
    }

    private func periodEvidenceContext(_ summary: FleetTimingChangeSummary) -> String {
        "Evidence: \(summary.strongEvidenceCount) strong · \(summary.fairEvidenceCount) fair · \(summary.limitedEvidenceCount) limited · \(summary.unpairedEvidenceCount) unpaired"
    }

    private func periodChangeContext(_ summary: FleetTimingChangeSummary) -> String {
        guard summary.comparedCount > 0 else {
            return summary.missingBaselineCount > 0
                ? "No machines have a verified previous-\(scope.label) baseline yet"
                : "No comparable period change yet"
        }
        var parts = [
            "\(summary.fasterCount) faster",
            "\(summary.stableCount) about same",
            "\(summary.slowerCount) slower",
            "\(summary.comparedCount) with baseline",
        ]
        if summary.missingBaselineCount > 0 {
            parts.append("\(summary.missingBaselineCount) no baseline")
        }
        return "Vs previous \(scope.label): " + parts.joined(separator: " · ")
    }

    private func comparisonContext(summary: FleetTimingSummary, ranks: [FleetTimingRank]) -> String {
        let machineLabel = summary.comparableCount == 1 ? "remote machine" : "remote machines"
        let localContext = ranks.contains(where: { $0.host.isLocal }) ? " · local observer excluded" : ""
        let historyContext: String
        if scope == .live {
            historyContext = ""
        } else {
            let currentSampleCount = ranks.compactMap { $0.evidence.sampleCount }.reduce(0, +)
            let previousSampleCount = ranks.reduce(0) {
                $0 + ($1.periodComparison?.previous.sampleCount ?? 0)
            }
            historyContext = " · \(currentSampleCount) current / \(previousSampleCount) previous verified samples"
        }
        return "\(summary.measuredCount) of \(summary.comparableCount) \(machineLabel) measured\(historyContext)\(localContext)"
    }

    private func durationLabel(_ milliseconds: Int) -> String {
        if milliseconds >= 1_000 {
            return String(format: "%.2f s", Double(milliseconds) / 1_000)
        }
        return "\(milliseconds) ms"
    }
}

private struct ComparisonRow: View {
    let rank: FleetTimingRank
    let metric: FleetTimingMetric
    let position: Int?
    let bestValue: Int?
    let maximumValue: Int
    let scopeLabel: String?
    let rankingMode: FleetTimingRankingMode

    var body: some View {
        HStack(spacing: 9) {
            Text(position.map(String.init) ?? "—")
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(position == 1 ? color : .secondary)
                .frame(width: 18)

            ZStack {
                Circle().fill(statusColor.opacity(0.14))
                Image(systemName: rank.host.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(rank.host.displayName)
                        .font(.caption.weight(.semibold))
                    if position == 1 && rankingMode == .speed {
                        Text("FASTEST")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    Text(valueLabel)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(rank.isMeasured ? Color.primary : statusColor)
                    if let deltaLabel {
                        Text(deltaLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let periodBadgeLabel {
                        Text(periodBadgeLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(periodBadgeColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(periodBadgeColor.opacity(0.12), in: Capsule())
                            .help(periodBadgeHelp)
                    }
                }

                if rankingMode == .speed {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.06))
                            if rank.isMeasured, let value = rank.valueMilliseconds {
                                Capsule()
                                    .fill(color.opacity(0.75))
                                    .frame(width: max(5, geometry.size.width * CGFloat(value) / CGFloat(maximumValue)))
                            }
                        }
                    }
                    .frame(height: 5)
                }

                if let comparison = rank.periodComparison, let evidenceBadgeLabel {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(evidenceBadgeLabel)
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(evidenceBadgeColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(evidenceBadgeColor.opacity(0.12), in: Capsule())
                                .fixedSize()
                                .help(evidenceBadgeHelp)
                            Text(periodContextDescription(comparison))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(periodEvidenceLine("Current", measurement: comparison.current, coveragePercent: comparison.currentCoveragePercent))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .help("Time span from the first to last valid current-period sample")
                        Text(periodEvidenceLine("Previous", measurement: comparison.previous, coveragePercent: comparison.previousCoveragePercent))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .help("Time span from the first to last valid previous-period sample")
                    }
                } else {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private var valueLabel: String {
        if rank.host.isLocal { return "Local" }
        guard rank.isMeasured, let value = rank.valueMilliseconds else {
            if rank.evidence.sampleCount != nil { return "No history" }
            return rank.snapshot.state == .unreachable ? "Unreachable" : "No data"
        }
        return durationLabel(value)
    }

    private var deltaLabel: String? {
        guard rankingMode == .speed,
              rank.isMeasured,
              let value = rank.valueMilliseconds,
              let bestValue,
              value > bestValue else { return nil }
        return "+\(durationLabel(value - bestValue))"
    }

    private var detail: String {
        if rank.host.isLocal {
            return "Local process timing is not comparable with remote SSH hosts"
        }
        if let comparison = rank.periodComparison {
            let currentCount = comparison.current.sampleCount
            let previousCount = comparison.previous.sampleCount
            let coverageEvidence = periodCoverageDescription(comparison)
            guard currentCount > 0 else {
                if let previous = comparison.previous.averageMilliseconds, previousCount > 0 {
                    return "\(coverageEvidence) · no current \(scopeLabel ?? "window") history · previous \(durationLabel(previous))"
                }
                return "\(coverageEvidence) · no verified \(metric.displayName.lowercased()) samples in either \(scopeLabel ?? "window") period"
            }
            var facts = [coverageEvidence]
            if let change = periodChangeDescription(comparison) {
                facts.append(change)
            } else {
                facts.append("No previous \(scopeLabel ?? "window") baseline")
            }
            if rank.snapshot.state != .online {
                facts.append("currently \(rank.snapshot.state.rawValue)")
            }
            return facts.joined(separator: " · ")
        }
        if let sampleCount = rank.evidence.sampleCount {
            guard sampleCount > 0 else {
                return "No verified \(metric.displayName.lowercased()) samples in \(scopeLabel ?? "this window")"
            }
            let currentState = rank.snapshot.state == .online ? nil : "currently \(rank.snapshot.state.rawValue)"
            return [
                "\(sampleCount) verified sample\(sampleCount == 1 ? "" : "s")",
                "\(scopeLabel ?? "Window") average",
                currentState,
            ].compactMap { $0 }.joined(separator: " · ")
        }
        guard rank.snapshot.state == .online else { return rank.snapshot.detail }
        switch metric {
        case .ping:
            let jitter = rank.snapshot.pingJitterMilliseconds.map { "jitter \($0) ms" }
            let loss = rank.snapshot.packetLossPercent.map { String(format: "loss %.1f%%", $0) }
            return [rank.snapshot.routeName, jitter, loss].compactMap { $0 }.joined(separator: " · ")
        case .connectionReady:
            let ping = rank.snapshot.pingMilliseconds.map { "ping \($0) ms" }
            return [ping, rank.snapshot.routeName].compactMap { $0 }.joined(separator: " · ")
        case .checks:
            return "Remote metrics and service work after SSH is ready"
        case .fullProbe:
            let ready = rank.snapshot.connectionReadyMilliseconds.map { "SSH \(durationLabel($0))" }
            let checks = rank.snapshot.probeWorkMilliseconds.map { "checks \(durationLabel($0))" }
            return [ready, checks].compactMap { $0 }.joined(separator: " + ")
        }
    }

    private var evidenceBadgeLabel: String? {
        rank.periodComparison?.evidenceStrength.displayName.uppercased()
    }

    private var evidenceBadgeColor: Color {
        switch rank.periodComparison?.evidenceStrength {
        case .strong: .green
        case .fair: .blue
        case .limited: .orange
        case .some(.none), nil: .secondary
        }
    }

    private var evidenceBadgeHelp: String {
        guard let comparison = rank.periodComparison else { return "No period evidence" }
        return "\(comparison.evidenceStrength.displayName) evidence · \(periodCoverageDescription(comparison)). Coverage is the time span from the first to last valid sample, not sample density."
    }

    private func periodCoverageDescription(_ comparison: FleetTimingPeriodComparison) -> String {
        "Span \(comparison.currentCoveragePercent)% (\(comparison.current.sampleCount)) current / \(comparison.previousCoveragePercent)% (\(comparison.previous.sampleCount)) previous samples"
    }

    private func periodEvidenceLine(
        _ label: String,
        measurement: FleetTimingHistoryMeasurement,
        coveragePercent: Int
    ) -> String {
        let value = measurement.averageMilliseconds.map(durationLabel) ?? "no data"
        let samples = "\(measurement.sampleCount) sample\(measurement.sampleCount == 1 ? "" : "s")"
        return "\(label) \(value) · \(samples) · \(coveragePercent)% span"
    }

    private func periodContextDescription(_ comparison: FleetTimingPeriodComparison) -> String {
        var facts = [periodChangeDescription(comparison) ?? "No previous \(scopeLabel ?? "window") baseline"]
        if rank.snapshot.state != .online {
            facts.append("currently \(rank.snapshot.state.rawValue)")
        }
        return facts.joined(separator: " · ")
    }

    private var periodBadgeLabel: String? {
        guard let comparison = rank.periodComparison,
              let direction = comparison.direction else { return nil }
        switch direction {
        case .faster:
            return comparison.deltaMilliseconds.map { "↓ \(durationLabel(abs($0)))" }
        case .stable:
            return "≈ same"
        case .slower:
            return comparison.deltaMilliseconds.map { "↑ \(durationLabel(abs($0)))" }
        }
    }

    private var periodBadgeColor: Color {
        switch rank.periodComparison?.direction {
        case .faster: .green
        case .slower: .red
        case .stable, nil: .secondary
        }
    }

    private var periodBadgeHelp: String {
        guard let comparison = rank.periodComparison,
              let description = periodChangeDescription(comparison) else {
            return "No verified previous-period baseline"
        }
        return description
    }

    private func periodChangeDescription(_ comparison: FleetTimingPeriodComparison) -> String? {
        guard let direction = comparison.direction,
              let delta = comparison.deltaMilliseconds else { return nil }
        let percent = comparison.percentChange.map { "\(Int(abs($0).rounded()))%" }
        switch direction {
        case .faster:
            return [percent.map { "\($0) faster" }, "down \(durationLabel(abs(delta))) vs previous \(scopeLabel ?? "window")"]
                .compactMap { $0 }
                .joined(separator: " · ")
        case .stable:
            return "About the same as previous \(scopeLabel ?? "window")"
        case .slower:
            return [percent.map { "\($0) slower" }, "up \(durationLabel(abs(delta))) vs previous \(scopeLabel ?? "window")"]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
    }

    private var statusColor: Color {
        switch rank.snapshot.state {
        case .online: color
        case .checking, .waking: .orange
        case .unreachable: .red
        }
    }

    private var color: Color {
        switch metric {
        case .ping: .green
        case .connectionReady: .blue
        case .checks: .purple
        case .fullProbe: .orange
        }
    }

    private func durationLabel(_ milliseconds: Int) -> String {
        if milliseconds >= 1_000 {
            return String(format: "%.2f s", Double(milliseconds) / 1_000)
        }
        return "\(milliseconds) ms"
    }
}

struct TrendsView: View {
    @ObservedObject var model: FleetModel
    @State private var selectedHostID = ""
    @State private var selectedTimestamp: Date?
    @State private var selectedRange: TrendRange = .twentyFourHours

    private var host: FleetHost? {
        model.visibleHosts.first(where: { $0.id == selectedHostID }) ?? defaultHost
    }

    private var samples: [MetricSample] {
        guard let host else { return [] }
        return model.samples(for: host.id, hours: selectedRange.hours)
    }

    private var chartSamples: [MetricSample] {
        guard let host else { return [] }
        return model.chartSamples(for: host.id, hours: selectedRange.hours, maxPoints: 360)
    }

    private var maximumTrendLineGap: TimeInterval {
        max(90, model.refreshInterval * 3)
    }

    private func lineSegments(where isRenderable: (MetricSample) -> Bool) -> [[MetricSample]] {
        TrendLineSegmenter.segments(
            source: samples,
            rendered: chartSamples,
            maximumGap: maximumTrendLineGap,
            isRenderable: isRenderable
        )
    }

    private var statistics: HistorySummary {
        guard let host else { return HistoryAnalyzer.summary(samples: []) }
        return model.historySummary(for: host.id, hours: selectedRange.hours)
    }

    private var axisMarkCount: Int {
        selectedRange == .sevenDays ? 7 : 4
    }

    private var chartDateFormat: Date.FormatStyle {
        switch selectedRange {
        case .sevenDays: .dateTime.weekday(.abbreviated).hour()
        case .twentyFourHours: .dateTime.hour()
        case .oneHour, .sixHours: .dateTime.hour().minute()
        }
    }

    private var chartEnd: Date {
        model.lastRefresh ?? samples.last?.timestamp ?? Date()
    }

    private var chartDomain: ClosedRange<Date> {
        chartEnd.addingTimeInterval(-selectedRange.hours * 3_600)...chartEnd
    }

    private var selectedSample: MetricSample? {
        guard let selectedTimestamp else { return samples.last }
        return HistoryAnalyzer.nearestSample(to: selectedTimestamp, in: samples)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Range", selection: $selectedRange) {
                    ForEach(TrendRange.allCases) { range in
                        Text(range.label).tag(range)
                    }
                }
                .frame(width: 145)
                Spacer()
                Picker("Machine", selection: $selectedHostID) {
                    ForEach(model.visibleHosts) { host in
                        Text(host.displayName).tag(host.id)
                    }
                }
                .frame(width: 190)
            }
            .padding(12)

            Divider()

            if let host {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        trendSummary(for: host)
                        latestComparison

                        if samples.count < 2 {
                            ContentUnavailableView(
                                "Collecting history",
                                systemImage: "chart.xyaxis.line",
                                description: Text("Fleetlight needs at least two checks to draw trends.")
                            )
                            .frame(height: 300)
                        } else {
                            if !host.isLocal {
                                pingChart
                            }
                            connectionReadyChart
                            probeDurationChart
                            resourceChart
                        }
                    }
                    .padding(12)
                }
            } else {
                ContentUnavailableView("No visible machines", systemImage: "eye.slash")
            }
        }
        .onAppear { normalizeSelection() }
        .onChange(of: model.visibleHosts.map(\.id)) { _, _ in normalizeSelection() }
        .onChange(of: selectedHostID) { _, _ in selectedTimestamp = nil }
        .onChange(of: selectedRange) { _, _ in selectedTimestamp = nil }
    }

    /// The primary observer when there is one, otherwise the first machine.
    private var defaultHost: FleetHost? {
        model.visibleHosts.first(where: { $0.id == model.fleetConfiguration.primaryObserverID }) ?? model.visibleHosts.first
    }

    private func normalizeSelection() {
        if !model.visibleHosts.contains(where: { $0.id == selectedHostID }) {
            selectedHostID = defaultHost?.id ?? ""
        }
    }

    private func trendSummary(for host: FleetHost) -> some View {
        let summary = statistics
        let availability = summary.availabilityPercent
        let snapshot = model.snapshots[host.id] ?? HostSnapshot()
        let health = HealthScorer.score(
            snapshot: snapshot,
            availability: availability,
            thresholds: model.performanceThresholds
        )
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            TrendStatCard(
                title: "Health",
                value: "\(health)",
                systemImage: "heart.text.square"
            )
            TrendStatCard(
                title: "Availability",
                value: availability.map { String(format: "%.1f%%", $0) } ?? "—",
                systemImage: "checkmark.circle"
            )
            if !host.isLocal {
                TrendStatCard(
                    title: "Avg ping",
                    value: summary.averagePingMilliseconds.map { String(format: "%.0f ms", $0) } ?? "—",
                    systemImage: "arrow.left.and.right"
                )
                TrendStatCard(
                    title: "Avg jitter",
                    value: summary.averagePingJitterMilliseconds.map { String(format: "%.0f ms", $0) } ?? "—",
                    systemImage: "waveform.path"
                )
            } else {
                TrendStatCard(
                    title: "Incidents",
                    value: "\(summary.incidentCount)",
                    systemImage: "exclamationmark.triangle"
                )
                TrendStatCard(
                    title: "Avg checks",
                    value: summary.averageProbeWorkMilliseconds.map { String(format: "%.0f ms", $0) } ?? "—",
                    systemImage: "wrench.and.screwdriver"
                )
            }
            TrendStatCard(
                title: host.isLocal ? "Avg process ready" : "Avg SSH ready",
                value: summary.averageConnectionReadyMilliseconds.map { String(format: "%.0f ms", $0) } ?? "—",
                systemImage: "bolt.horizontal"
            )
            TrendStatCard(
                title: "Avg full probe",
                value: summary.averageProbeDurationMilliseconds.map { String(format: "%.0f ms", $0) } ?? "—",
                systemImage: "stopwatch"
            )
        }
    }

    @ViewBuilder
    private var latestComparison: some View {
        if let latest = samples.last {
            let summary = statistics
            let comparisons = [
                comparisonText(
                    label: "Ping",
                    current: latest.pingMilliseconds,
                    average: summary.averagePingMilliseconds
                ),
                comparisonText(
                    label: host?.isLocal == true ? "Process" : "SSH",
                    current: latest.connectionReadyMilliseconds,
                    average: summary.averageConnectionReadyMilliseconds
                ),
                comparisonText(
                    label: "Probe",
                    current: latest.effectiveProbeDurationMilliseconds,
                    average: summary.averageProbeDurationMilliseconds
                ),
            ].compactMap { $0 }

            if !comparisons.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Latest vs \(selectedRange.compactLabel) average")
                            .font(.caption.weight(.semibold))
                        Text(comparisons.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("\(summary.sampleCount) checks")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(9)
                .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private func comparisonText(label: String, current: Int?, average: Double?) -> String? {
        guard let current, let average, average > 0 else { return nil }
        let change = (Double(current) - average) * 100 / average
        let changeText = abs(change) < 0.5 ? "≈ avg" : String(format: "%+.0f%%", change)
        return "\(label) \(formatDuration(current)) (\(changeText))"
    }

    private var pingChart: some View {
        let pingSegments = lineSegments { $0.state == .online && $0.pingMilliseconds != nil }
        let jitterSegments = lineSegments { $0.state == .online && $0.pingJitterMilliseconds != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Network quality")
                    .font(.caption.weight(.semibold))
                Spacer()
                HStack(spacing: 8) {
                    Label("Ping RTT", systemImage: "minus").foregroundStyle(.green)
                    Label("Jitter", systemImage: "minus").foregroundStyle(.cyan)
                    Label("Loss", systemImage: "minus").foregroundStyle(.red)
                }
                .font(.caption2)
            }
            Chart {
                ForEach(Array(pingSegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Milliseconds", sample.pingMilliseconds ?? 0),
                            series: .value("Network metric", "Ping RTT \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .symbol(.circle)
                        .symbolSize(28)
                    }
                }
                ForEach(Array(jitterSegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Milliseconds", sample.pingJitterMilliseconds ?? 0),
                            series: .value("Network metric", "Jitter \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                ForEach(chartSamples.filter { ($0.packetLossPercent ?? 0) > 0 }) { sample in
                    RuleMark(x: .value("Packet loss", sample.timestamp))
                        .foregroundStyle(.red.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if let selectedSample {
                    RuleMark(x: .value("Selected time", selectedSample.timestamp))
                        .foregroundStyle(.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXScale(domain: chartDomain)
            .chartYAxisLabel("ms")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: axisMarkCount)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: chartDateFormat)
                }
            }
            .chartXSelection(value: $selectedTimestamp)
            .frame(height: 155)

            Label("Left to right is time. Blank spans mean no verified samples; red marks packet loss.", systemImage: "info.circle")
                .font(.caption2)
                .foregroundStyle(.secondary)
            coverageNotice(
                samples.filter { $0.pingMilliseconds != nil || $0.pingJitterMilliseconds != nil },
                metric: "Network quality"
            )

            if let selectedSample {
                timingReadout(selectedSample)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private var connectionReadyChart: some View {
        let readySegments = lineSegments { $0.state == .online && $0.connectionReadyMilliseconds != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(host?.isLocal == true ? "Process ready time" : "SSH ready time")
                    .font(.caption.weight(.semibold))
                Spacer()
                HStack(spacing: 8) {
                    Label(host?.isLocal == true ? "Process ready" : "SSH ready", systemImage: "minus").foregroundStyle(.blue)
                    Label("Failed check", systemImage: "minus").foregroundStyle(.red)
                }
                .font(.caption2)
            }
            Chart {
                ForEach(Array(readySegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Milliseconds", sample.connectionReadyMilliseconds ?? 0),
                            series: .value("Timing", "Ready \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.blue)
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                ForEach(chartSamples.filter { $0.state == .unreachable }) { sample in
                    RuleMark(x: .value("Unreachable", sample.timestamp))
                        .foregroundStyle(.red.opacity(0.55))
                }
                if let selectedSample {
                    RuleMark(x: .value("Selected time", selectedSample.timestamp))
                        .foregroundStyle(.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXScale(domain: chartDomain)
            .chartYAxisLabel("ms")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: axisMarkCount)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: chartDateFormat)
                }
            }
            .chartXSelection(value: $selectedTimestamp)
            .frame(height: 155)

            coverageNotice(
                samples.filter { $0.connectionReadyMilliseconds != nil },
                metric: host?.isLocal == true ? "Process-ready" : "SSH-ready"
            )

            if host?.isLocal == true, let selectedSample {
                timingReadout(selectedSample)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private var probeDurationChart: some View {
        let probeSegments = lineSegments { $0.state == .online && $0.effectiveProbeDurationMilliseconds != nil }
        let workSegments = lineSegments { $0.state == .online && $0.probeWorkMilliseconds != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Full probe and checks")
                    .font(.caption.weight(.semibold))
                Spacer()
                HStack(spacing: 8) {
                    Label("Full probe", systemImage: "minus").foregroundStyle(.orange)
                    Label("Checks", systemImage: "minus").foregroundStyle(.purple)
                }
                .font(.caption2)
            }
            Chart {
                ForEach(Array(probeSegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Milliseconds", sample.effectiveProbeDurationMilliseconds ?? 0),
                            series: .value("Timing", "Full probe \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.orange)
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                ForEach(Array(workSegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Milliseconds", sample.probeWorkMilliseconds ?? 0),
                            series: .value("Timing", "Checks \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.purple)
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                if let selectedSample {
                    RuleMark(x: .value("Selected time", selectedSample.timestamp))
                        .foregroundStyle(.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXScale(domain: chartDomain)
            .chartYAxisLabel("ms")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: axisMarkCount)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: chartDateFormat)
                }
            }
            .chartXSelection(value: $selectedTimestamp)
            .frame(height: 155)

            if samples.contains(where: { $0.timingVersion == nil }) {
                Label("Older records contain full-probe totals only; SSH-ready history starts with Fleetlight 1.4.", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            coverageNotice(
                samples.filter { $0.effectiveProbeDurationMilliseconds != nil },
                metric: "Probe"
            )
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private var resourceChart: some View {
        let diskSegments = lineSegments { $0.state == .online && $0.diskPercent != nil }
        let memorySegments = lineSegments { $0.state == .online && $0.memoryPercent != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Resource usage")
                    .font(.caption.weight(.semibold))
                Spacer()
                HStack(spacing: 10) {
                    Label("Disk", systemImage: "minus")
                        .foregroundStyle(.orange)
                    Label("Memory", systemImage: "minus")
                        .foregroundStyle(.purple)
                }
                .font(.caption2)
            }
            Chart {
                ForEach(Array(diskSegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Percent", sample.diskPercent ?? 0),
                            series: .value("Resource", "Disk \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.orange)
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                ForEach(Array(memorySegments.enumerated()), id: \.offset) { segmentIndex, segment in
                    ForEach(segment) { sample in
                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("Percent", sample.memoryPercent ?? 0),
                            series: .value("Resource", "Memory \(segmentIndex)")
                        )
                        .interpolationMethod(.linear)
                        .foregroundStyle(.purple)
                        .symbol(.circle)
                        .symbolSize(18)
                    }
                }
                if let selectedSample {
                    RuleMark(x: .value("Selected time", selectedSample.timestamp))
                        .foregroundStyle(.secondary.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: chartDomain)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: axisMarkCount)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: chartDateFormat)
                }
            }
            .chartXSelection(value: $selectedTimestamp)
            .frame(height: 155)
            coverageNotice(
                samples.filter { $0.diskPercent != nil || $0.memoryPercent != nil },
                metric: "Resource"
            )
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func timingReadout(_ sample: MetricSample) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: sample.state == .online ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(sample.state == .online ? Color.green : Color.red)
                Text(sample.timestamp.formatted(date: .abbreviated, time: .standard))
                    .fontWeight(.semibold)
                Text(sample.state == .online ? "Online" : "Probe failed")
                Spacer()
            }
            .font(.caption2)

            HStack(spacing: 8) {
                if let ping = sample.pingMilliseconds {
                    Text("Ping \(formatDuration(ping))")
                }
                if let jitter = sample.pingJitterMilliseconds {
                    Text("Jitter \(formatDuration(jitter))")
                }
                if let loss = sample.packetLossPercent {
                    Text(String(format: "Loss %.1f%%", loss))
                }
                if let minimum = sample.pingMinimumMilliseconds,
                   let maximum = sample.pingMaximumMilliseconds {
                    Text("Range \(minimum)–\(maximum) ms")
                }
            }
            .font(.caption2)

            HStack(spacing: 8) {
                if let ready = sample.connectionReadyMilliseconds {
                    Text("SSH ready \(formatDuration(ready))")
                }
                if let checks = sample.probeWorkMilliseconds {
                    Text("Checks \(formatDuration(checks))")
                }
                if let probe = sample.effectiveProbeDurationMilliseconds {
                    Text("Full probe \(formatDuration(probe))")
                }
            }
            .font(.caption2)

            Text(sampleDescription(for: sample))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.top, 2)
        .help("Move the pointer across either chart to inspect another sample")
    }

    private func sampleDescription(for sample: MetricSample) -> String {
        let route = "Route: \(sample.routeName ?? "unknown")"
        let detail = sample.detail
            ?? (sample.state == .unreachable ? "No failure reason was stored by this older version" : nil)
        return [route, detail].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private func coverageNotice(_ metricSamples: [MetricSample], metric: String) -> some View {
        if let first = metricSamples.first {
            if first.timestamp.timeIntervalSince(chartDomain.lowerBound) > 90 {
                Label(
                    "\(metric) history starts \(first.timestamp.formatted(date: .abbreviated, time: .shortened)); the earlier part of this window has no data.",
                    systemImage: "clock.badge.questionmark"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        } else {
            Label("No \(metric.lowercased()) data in this window.", systemImage: "clock.badge.questionmark")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(_ milliseconds: Int) -> String {
        if milliseconds < 1_000 { return "\(milliseconds) ms" }
        return String(format: "%.2f s", Double(milliseconds) / 1_000)
    }
}

private enum EventCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case availability
    case services
    case performance
    case system

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "All categories"
        case .availability: "Availability"
        case .services: "Services"
        case .performance: "Performance"
        case .system: "System"
        }
    }

    func includes(_ event: IncidentEvent) -> Bool {
        self == .all || event.kind.category.rawValue == rawValue
    }
}

struct EventsView: View {
    @ObservedObject var model: FleetModel
    @State private var selectedHostID = "all"
    @State private var category: EventCategoryFilter = .all
    @State private var activeOnly = false

    private var filteredIncidents: [IncidentEvent] {
        let source = activeOnly ? model.activeIncidents : model.incidents
        return source.filter { event in
            (selectedHostID == "all" || event.hostID == selectedHostID)
                && category.includes(event)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Incident timeline")
                        .font(.headline)
                    Text("Confirmed transitions from the last 30 days")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(filteredIncidents.count)")
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(12)

            HStack(spacing: 8) {
                Picker("Machine", selection: $selectedHostID) {
                    Text("All machines").tag("all")
                    ForEach(model.hosts) { host in
                        Text(host.displayName).tag(host.id)
                    }
                }
                .frame(width: 145)
                Picker("Category", selection: $category) {
                    ForEach(EventCategoryFilter.allCases) { category in
                        Text(category.label).tag(category)
                    }
                }
                .frame(width: 150)
                Button {
                    activeOnly.toggle()
                } label: {
                    Label(
                        "Active",
                        systemImage: activeOnly ? "exclamationmark.circle.fill" : "exclamationmark.circle"
                    )
                }
                .buttonStyle(.borderless)
                .foregroundStyle(activeOnly ? Color.orange : Color.secondary)
                .help(activeOnly ? "Show all incident history" : "Show unresolved active issues only")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()

            if filteredIncidents.isEmpty {
                ContentUnavailableView(
                    model.incidents.isEmpty
                        ? "No confirmed incidents"
                        : (activeOnly ? "No active issues" : "No matching incidents"),
                    systemImage: "checkmark.shield",
                    description: Text(
                        model.incidents.isEmpty
                            ? "Outages, recoveries, performance warnings, service transitions, route changes, and wake results will appear here."
                            : (activeOnly ? "No unresolved incidents match these filters." : "Choose a different machine or category filter.")
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(filteredIncidents) { event in
                            IncidentRow(
                                event: event,
                                hostName: model.hosts.first(where: { $0.id == event.hostID })?.displayName ?? event.hostID
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
    }
}

struct IncidentRow: View {
    let event: IncidentEvent
    let hostName: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(color.opacity(0.14))
                Image(systemName: event.kind.systemImage)
                    .foregroundStyle(color)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(event.title)
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(event.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text("\(hostName) · \(event.detail)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(9)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }

    private var color: Color {
        switch event.kind {
        case .hostDown, .wakeUnverified: .red
        case .diskWarning, .serviceAttention, .routeChanged, .performanceAttention: .orange
        case .hostRecovered, .serviceRecovered, .wakeVerified, .performanceRecovered: .green
        case .brief: .secondary
        }
    }
}

struct FleetSettingsView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject private var quotaStore = AgentQuotaStore.shared
    @State private var machineEditor: MachineEditorContext?
    @State private var accessSetupHost: FleetHost?
    @State private var removalCandidate: FleetHost?
    @AppStorage("prepareMacUpdates") private var prepareMacUpdates = false

    private func quotaBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { quotaStore.isShown(id) }, set: { quotaStore.setShown(id, $0) })
    }

    static func ordinal(_ day: Int) -> String {
        let suffix = (11...13).contains(day % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
        return "\(day)\(suffix) of the month"
    }

    var body: some View {
        Form {
            Section("macOS updates on this Mac") {
                Toggle("Prepare updates and wait for my restart", isOn: $prepareMacUpdates)
                Text("Fleetlight checks hourly for recommended updates to this major version while running. Keep automatic downloads on and turn off Install macOS updates in System Settings. Preparation requires non-interactive sudo. Apple may require your approval to finish.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Machines on this observer") {
                ForEach(model.hosts) { host in
                    MachineSettingsRow(
                        host: host,
                        snapshot: model.snapshots[host.id] ?? HostSnapshot(),
                        isVisible: model.isHostVisible(host),
                        canModify: model.canModifyMachineConfiguration,
                        onVisibilityChanged: { model.setHostVisible(host, visible: $0) },
                        onEdit: {
                            machineEditor = MachineEditorContext(
                                host: model.configuredHost(id: host.id) ?? host
                            )
                        },
                        onTest: { Task { await model.testRoutes(for: host) } },
                        onAccess: { accessSetupHost = host },
                        onRemove: { removalCandidate = host }
                    )
                }

                HStack {
                    Button {
                        machineEditor = MachineEditorContext(host: nil)
                    } label: {
                        Label("Add Machine", systemImage: "plus")
                    }
                    .disabled(!model.canModifyMachineConfiguration)

                    Spacer()

                    if !model.canModifyMachineConfiguration {
                        Label("Wait for the current operation", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Machine lists are stored on this observer. Repeat add/remove changes on every Fleetlight observer. Removing a machine stops monitoring and removes it from this observer’s Android feed; retained history and SSH access stay intact. Automatic SSH and administrator access are also set up separately on each observer Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Monitoring") {
                LabeledContent("Observer", value: FleetObserver.currentDisplayName)
                LabeledContent("Fleetlight", value: FleetlightVersion.currentDisplayLabel)
                Picker("Refresh interval", selection: Binding(
                    get: { model.refreshInterval },
                    set: { model.setRefreshInterval($0) }
                )) {
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("2 minutes").tag(120.0)
                    Text("5 minutes").tag(300.0)
                }

                Toggle("Notify on confirmed outages and recoveries", isOn: Binding(
                    get: { model.notificationsEnabled },
                    set: { model.setNotificationsEnabled($0) }
                ))
                Picker("Alert after a problem lasts", selection: Binding(
                    get: { model.alertHoldSeconds },
                    set: { model.setAlertHoldSeconds($0) }
                )) {
                    ForEach(AlertHoldSetting.choices, id: \.self) { seconds in
                        Text(AlertHoldSetting.label(seconds)).tag(seconds)
                    }
                }
                Text("A dropped connection, a full disk or a stopped service that clears sooner is kept in the Timeline without a notification or amber dots. The phone apps follow this too when this Mac publishes their feed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Notify when Codex updates are available", isOn: Binding(
                    get: { model.codexUpdateAlertsEnabled },
                    set: { model.setCodexUpdateAlertsEnabled($0) }
                ))
                Toggle("Open Fleetlight at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                LabeledContent("Login item", value: model.launchAtLoginStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .onAppear { model.refreshLaunchAtLoginStatus() }
                if model.launchAtLoginRequiresApproval {
                    Button("Open Login Items Settings") {
                        model.openLoginItemsSettings()
                    }
                }
            }

            Section("Agent quota") {
                Toggle("Show Codex", isOn: quotaBinding("codex"))
                Toggle("Show Grok or Cursor", isOn: quotaBinding("grok"))
                Toggle("Show Claude", isOn: quotaBinding("claude"))
                Toggle("Show Google AI", isOn: quotaBinding("google"))
                Picker("Claude billing day", selection: $quotaStore.claudeBillingDay) {
                    Text("Estimated from Claude").tag(0)
                    ForEach(1...31, id: \.self) { Text(Self.ordinal($0)).tag($0) }
                }
                Picker("Google AI billing day", selection: $quotaStore.googleBillingDay) {
                    Text("Not set").tag(0)
                    ForEach(1...31, id: \.self) { Text(Self.ordinal($0)).tag($0) }
                }
                BorrowFeedField(store: quotaStore)
                Text("Quota is read from this Mac's own sign-ins: Codex, Claude Code, Grok Build and the Antigravity CLI (agy) for Google AI. A subscription this Mac cannot read is shown as another Fleetlight read it, such as the Linux app's phone feed (its tailnet address ending in /fleetlight/mobile-feed.json), marked with where it came from. Google reports no renewal date, so its card names one only once a billing day is set here or on that Fleetlight.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Android control") {
                Toggle("Allow this Mac to run confirmed Android update requests", isOn: Binding(
                    get: { model.mobileControlCommandAuthorityEnabled },
                    set: { enabled in
                        model.setMobileControlCommandAuthorityEnabled(enabled)
                    }
                ))

                if model.mobileControlCommandAuthorityEnabled {
                    LabeledContent(
                        "Paired devices",
                        value: "\(model.mobileControlPairedDeviceCount)"
                    )

                    if let mobilePairing = model.mobileControlPairingDisplay {
                        HStack {
                            LabeledContent("Pairing code") {
                                Text(mobilePairing.code)
                                    .font(.system(.body, design: .monospaced).weight(.semibold))
                                    .textSelection(.enabled)
                            }
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(mobilePairing.code, forType: .string)
                            }
                        }
                        Text("Expires at \(mobilePairing.expiresAt.formatted(date: .omitted, time: .standard)). Enter it in Fleetlight Android while connected to the same Tailscale network.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button(model.mobileControlPairingDisplay == nil ? "Create Pairing Code" : "Replace Pairing Code") {
                            _ = model.beginMobileControlPairing()
                        }
                        Button("Revoke Paired Devices", role: .destructive) {
                            model.revokeMobileControlDevices()
                        }
                        .disabled(model.mobileControlPairedDeviceCount == 0)
                    }
                }

                Text("Enable command authority on one observer only. Android sends allowlisted Codex CLI, ChatGPT desktop app, or Linux OS requests; Fleetlight keeps all SSH and sudo credentials on this Mac and runs selected machines sequentially.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Performance warnings") {
                Stepper(
                    value: thresholdBinding(\.pingWarningMilliseconds),
                    in: 25...1_000,
                    step: 25
                ) {
                    LabeledContent("Ping", value: "\(model.performanceThresholds.pingWarningMilliseconds) ms")
                }
                Stepper(
                    value: thresholdBinding(\.jitterWarningMilliseconds),
                    in: 5...500,
                    step: 5
                ) {
                    LabeledContent("Jitter", value: "\(model.performanceThresholds.jitterWarningMilliseconds) ms")
                }
                Stepper(
                    value: thresholdBinding(\.packetLossWarningPercent),
                    in: 0.5...100,
                    step: 0.5
                ) {
                    LabeledContent(
                        "Packet loss",
                        value: String(format: "%.1f%%", model.performanceThresholds.packetLossWarningPercent)
                    )
                }
                Stepper(
                    value: thresholdBinding(\.connectionReadyWarningMilliseconds),
                    in: 250...10_000,
                    step: 250
                ) {
                    LabeledContent(
                        "SSH ready",
                        value: "\(model.performanceThresholds.connectionReadyWarningMilliseconds) ms"
                    )
                }
                Stepper(
                    value: thresholdBinding(\.fullProbeWarningMilliseconds),
                    in: 500...20_000,
                    step: 500
                ) {
                    LabeledContent(
                        "Full probe",
                        value: "\(model.performanceThresholds.fullProbeWarningMilliseconds) ms"
                    )
                }
                Button("Reset Warning Thresholds") { model.resetPerformanceThresholds() }
                Text("Thresholds affect attention filters, warning colors, health scores, and copied diagnostics. Breaches sustained for two checks and their recoveries are recorded in Events. Notifications remain limited to confirmed outages and service transitions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("History") {
                LabeledContent("Retention", value: "7 days")
                LabeledContent("Charts", value: "1 hour–7 days")
                LabeledContent("Incident retention", value: "30 days")
                HStack {
                    Button("Export CSV…") { model.exportHistoryCSV() }
                    Button("Reveal Data Folder") { model.revealDataFolder() }
                }
                Text("Metrics stay locally in ~/Library/Application Support/Fleetlight/metrics.jsonl")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .frame(
            minWidth: 536,
            idealWidth: 696,
            maxWidth: .infinity,
            minHeight: 596,
            idealHeight: 736,
            maxHeight: .infinity
        )
        .padding(12)
        .sheet(item: $machineEditor) { context in
            MachineEditorView(
                existingHost: context.host,
                existingIDs: Set(model.hosts.map(\.id)),
                onSave: { host in
                    context.host == nil ? model.addMachine(host) : model.updateMachine(host)
                },
                onTest: { host in await model.testMachineDraft(host) }
            )
        }
        .sheet(item: $accessSetupHost) { host in
            MachineAccessSetupView(
                host: host,
                canModify: model.canModifyMachineConfiguration,
                onVerify: { await model.testMachineDraft(host) }
            )
        }
        .alert(
            "Remove \(removalCandidate?.displayName ?? "machine")?",
            isPresented: Binding(
                get: { removalCandidate != nil },
                set: { if !$0 { removalCandidate = nil } }
            ),
            presenting: removalCandidate
        ) { host in
            Button("Remove Machine", role: .destructive) {
                _ = model.removeMachine(id: host.id)
                removalCandidate = nil
            }
            Button("Cancel", role: .cancel) { removalCandidate = nil }
        } message: { host in
            Text("Fleetlight will stop monitoring \(host.displayName) and remove it from Android. SSH configuration, access keys, and retained history will remain.")
        }
    }

    private func thresholdBinding<Value>(
        _ keyPath: WritableKeyPath<PerformanceThresholds, Value>
    ) -> Binding<Value> {
        Binding(
            get: { model.performanceThresholds[keyPath: keyPath] },
            set: { value in
                var thresholds = model.performanceThresholds
                thresholds[keyPath: keyPath] = value
                model.setPerformanceThresholds(thresholds)
            }
        )
    }
}

private struct HostRow: View {
    let host: FleetHost
    let snapshot: HostSnapshot
    let availability: Double?
    let healthScore: Int
    let performanceWarnings: [PerformanceWarning]
    let routeTests: [RouteProbeResult]
    let isRefreshing: Bool
    let isRefreshDisabled: Bool
    let isPinned: Bool
    let codexUpdate: HostCodexUpdateProgress?
    let latestCodexVersion: String?
    let isCodexUpdateBusy: Bool
    let sparkline: [Double?]
    let snooze: AlertSnooze?
    let forecast: DiskForecast?
    /// "Retrying connection · since …" or "Watching: …" while trouble has not lasted the alert delay.
    var holdNote: String? = nil
    let onTogglePin: () -> Void
    let onWake: () -> Void
    let onSSH: () -> Void
    let onCopy: () -> Void
    let onRefresh: () -> Void
    let onUpdateCodex: () -> Void
    let onTestRoutes: () -> Void
    let onOpenDashboard: () -> Void
    let onRunCommand: () -> Void
    let onMute: (AlertSnoozeDuration?) -> Void

    @State private var isExpanded = false
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                statusIcon

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(host.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(host.id)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        Button(action: onTogglePin) {
                            Image(systemName: isPinned ? "star.fill" : "star")
                                .font(.system(size: 10))
                                .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .opacity(isPinned || hovering ? 1 : 0)
                        .help(isPinned ? "Unpin \(host.displayName)" : "Pin \(host.displayName) to the top")
                        .accessibilityLabel(isPinned ? "Unpin" : "Pin to top")
                        if let snooze { FLMutedBadge(snooze: snooze) }
                    }
                    Text(primaryDetail)
                        .font(.caption)
                        .foregroundStyle(
                            holdNote != nil ? Color.secondary
                                : connectionStatus == .accessIssue
                                ? Color.orange
                                : snapshot.state == .unreachable ? Color.red : Color.secondary
                        )
                        .lineLimit(2)
                    if let holdNote {
                        Label(holdNote, systemImage: "clock")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if snapshot.state == .online, snapshot.diskPercent != nil || snapshot.memoryPercent != nil {
                        HStack(spacing: 8) {
                            if let disk = snapshot.diskPercent { MiniUsageBar(label: "Disk", percent: disk) }
                            if let memory = snapshot.memoryPercent { MiniUsageBar(label: "Mem", percent: memory) }
                            if let load = snapshot.loadAverage {
                                Text(String(format: "Load %.1f", load))
                                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .fixedSize()
                            }
                        }
                        .padding(.top, 1)
                    }
                    if let forecast, forecast.isUrgent(withinDays: 30) {
                        Label("Disk: \(forecast.summary)", systemImage: "chart.line.uptrend.xyaxis")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    if codexUpdateIsAvailable, let latestCodexVersion, !isCodexUpdateBusy {
                        Label("Codex \(latestCodexVersion) available", systemImage: "arrow.up.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                    }
                    if let codexUpdate {
                        Label(codexUpdate.detail, systemImage: codexUpdateSystemImage)
                            .font(.caption2)
                            .foregroundStyle(codexUpdateColor)
                            .lineLimit(1)
                    }
                }

                .layoutPriority(1)

                Spacer(minLength: 2)

                if isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 18, height: 18)
                }

                if snapshot.state == .online {
                    VStack(alignment: .trailing, spacing: 2) {
                        FLSparkline(values: sparkline, color: statusColor)
                            .frame(width: 44, height: 18)
                        Text(trailingTiming)
                            .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .help(host.isLocal ? "Local probe time over the last hour" : "Ping round-trip time over the last hour")

                    FLRing(fraction: Double(healthScore) / 100, color: .healthScore(healthScore), lineWidth: 3) {
                        Text("\(healthScore)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                    .frame(width: 28, height: 28)
                    .help("Health score \(healthScore) of 100")
                    .accessibilityLabel("Health score")
                    .accessibilityValue("\(healthScore) of 100")
                }

                if host.canWake && connectionStatus == .offline {
                    Button("Wake", action: onWake)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }

                if canExpand {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 16, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(isExpanded ? "Hide machine details" : "Show machine details")
                    .accessibilityLabel(isExpanded ? "Hide machine details" : "Show machine details")
                }

                Menu {
                    Button("Open in Dashboard", action: onOpenDashboard)
                    Button("Run Command…", action: onRunCommand)
                        .disabled(snapshot.state != .online)
                    Divider()
                    Button("Refresh This Machine", action: onRefresh)
                        .disabled(isRefreshDisabled)
                    Button("Update Codex", action: onUpdateCodex)
                        .disabled(isCodexUpdateBusy || isRefreshing || snapshot.state != .online)
                    if !host.isLocal {
                        Button(
                            connectionStatus == .accessIssue ? "Diagnose SSH in Terminal" : "Open SSH",
                            action: onSSH
                        )
                        .disabled(connectionStatus != .online && connectionStatus != .accessIssue)
                    }
                    if host.routes.count > 1 {
                        Button("Test All Routes", action: onTestRoutes)
                    }
                    Divider()
                    if snooze != nil {
                        Button("Turn Alerts Back On") { onMute(nil) }
                    } else {
                        Menu("Mute Alerts") {
                            ForEach(AlertSnoozeDuration.allCases) { duration in
                                Button(duration.displayName) { onMute(duration) }
                            }
                        }
                    }
                    Button("Copy Full Diagnostics", action: onCopy)
                    if host.canWake {
                        Divider()
                        Button("Wake and Verify", action: onWake)
                            .disabled(snapshot.state == .waking)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Actions for \(host.displayName)")
            }
            .frame(maxWidth: .infinity)

            if isExpanded, canExpand {
                expandedDetails
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.065 : 0.045))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            statusColor == .green || snapshot.state == .checking
                                ? Color.primary.opacity(0.06)
                                : statusColor.opacity(0.35)
                        )
                }
        )
        .onHover { hovering = $0 }
    }

    private var trailingTiming: String {
        let value = host.isLocal ? snapshot.latencyMilliseconds : snapshot.pingMilliseconds
        return value.map(durationLabel) ?? "–"
    }

    private var batteryLabel: String {
        switch snapshot.batteryState ?? "" {
        case let state where state.contains("discharging"): return "Battery"
        case let state where state.contains("charging"): return "Charging"
        case let state where state.contains("charged") || state.contains("full"): return "Charged"
        default: return "Battery"
        }
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .padding(.top, 8)

            HStack(alignment: .top, spacing: 12) {
                FLUsageRing(label: "Disk", percent: snapshot.diskPercent, size: 40)
                FLUsageRing(label: "Memory", percent: snapshot.memoryPercent, size: 40)
                if let swap = snapshot.swapPercent, swap > 0 {
                    FLUsageRing(label: "Swap", percent: swap, size: 40)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        MetricPill(label: "Health", value: "\(healthScore)", warning: healthScore < 90)
                        if let availability {
                            MetricPill(label: "Available", value: String(format: "%.1f%%", availability), warning: availability < 99)
                        }
                    }
                    HStack(spacing: 6) {
                        if let load = snapshot.loadAverage {
                            MetricPill(
                                label: "Load",
                                value: snapshot.cpuCount.map { String(format: "%.2f / %d", load, $0) } ?? String(format: "%.2f", load),
                                warning: snapshot.cpuCount.map { load > Double($0) } ?? false
                            )
                        }
                        if let temperature = snapshot.cpuTemperatureCelsius {
                            MetricPill(label: "CPU", value: "\(temperature)°C", warning: temperature >= 85)
                        }
                    }
                    HStack(spacing: 6) {
                        if let battery = snapshot.batteryPercent {
                            MetricPill(
                                label: batteryLabel,
                                value: "\(battery)%",
                                warning: battery <= 20 && snapshot.batteryState?.contains("charg") != true
                            )
                        }
                        if let failed = snapshot.failedUnitCount, failed > 0 {
                            MetricPill(label: "Failed units", value: "\(failed)", warning: true)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if !host.isLocal {
                HStack(spacing: 6) {
                    MetricPill(
                        label: "Ping",
                        value: snapshot.pingMilliseconds.map(durationLabel) ?? "No reply",
                        warning: snapshot.pingMilliseconds == nil || hasPerformanceWarning(.ping)
                    )
                    if let jitter = snapshot.pingJitterMilliseconds {
                        MetricPill(label: "Jitter", value: durationLabel(jitter), warning: hasPerformanceWarning(.jitter))
                    }
                    if let loss = snapshot.packetLossPercent {
                        MetricPill(label: "Loss", value: String(format: "%.1f%%", loss), warning: hasPerformanceWarning(.packetLoss))
                    }
                }
            }

            HStack(spacing: 6) {
                if let ready = snapshot.connectionReadyMilliseconds {
                    MetricPill(label: host.isLocal ? "Process ready" : "SSH ready", value: durationLabel(ready), warning: hasPerformanceWarning(.connectionReady))
                }
                if let duration = snapshot.probeDurationMilliseconds {
                    MetricPill(label: "Full probe", value: durationLabel(duration), warning: hasPerformanceWarning(.fullProbe))
                }
                if let work = snapshot.probeWorkMilliseconds {
                    MetricPill(label: "Checks", value: durationLabel(work), warning: work >= 2_000)
                }
            }

            if !host.isLocal, let diagnosis = NetworkDiagnoser.diagnose(snapshot: snapshot) {
                NetworkDiagnosisView(diagnosis: diagnosis)
            }

            if !performanceWarnings.isEmpty {
                VStack(spacing: 4) {
                    ForEach(performanceWarnings) { warning in
                        PerformanceWarningView(warning: warning)
                    }
                }
            }

            if let route = snapshot.routeName {
                Label("Connected: \(route)", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if host.routes.count > 1 {
                HStack {
                    Text("Recovery routes")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    Button(routeTests.contains(where: { $0.state == .checking }) ? "Testing…" : "Test All", action: onTestRoutes)
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .disabled(routeTests.contains(where: { $0.state == .checking }))
                }
                if !routeTests.isEmpty {
                    VStack(spacing: 3) {
                        ForEach(routeTests) { result in
                            RouteResultRow(result: result)
                        }
                    }
                }
            }
            if let boot = snapshot.bootDescription {
                Label("Booted \(boot)", systemImage: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let forecast {
                Label("Disk forecast: \(forecast.summary)", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.caption2)
                    .foregroundStyle(forecast.isUrgent(withinDays: 30) ? Color.orange : Color.secondary)
            }

            if let top = snapshot.topProcess {
                Label("Busiest process: \(top)", systemImage: "cpu")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if snapshot.codexVersion != nil || snapshot.claudeVersion != nil {
                Label(
                    [snapshot.codexVersion.map { "Codex \($0)" }, snapshot.claudeVersion.map { "Claude \($0)" }]
                        .compactMap { $0 }
                        .joined(separator: " · "),
                    systemImage: "terminal"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            if !snapshot.services.isEmpty {
                VStack(spacing: 4) {
                    ForEach(snapshot.services) { service in
                        ServiceRow(service: service)
                    }
                }
            }
            HStack(spacing: 8) {
                Button(action: onOpenDashboard) {
                    Label("Charts and Uptime", systemImage: "macwindow")
                }
                Button(action: onRunCommand) {
                    Label("Run Command", systemImage: "terminal")
                }
                .disabled(snapshot.state != .online)
                Spacer()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    private var statusIcon: some View {
        Image(systemName: host.systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(statusColor)
            .frame(width: 36, height: 36)
            .background(statusColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                    .offset(x: 2, y: 2)
            }
            .accessibilityHidden(true)
    }

    private var connectionStatus: FleetConnectionStatus {
        FleetConnectionClassifier.status(for: snapshot)
    }

    private var canExpand: Bool {
        connectionStatus == .online || connectionStatus == .accessIssue
    }

    private var statusColor: Color {
        switch snapshot.state {
        case .online:
            return snapshot.needsAttention || !performanceWarnings.isEmpty ? .orange : .green
        case .checking, .waking:
            return .orange
        case .unreachable:
            return connectionStatus == .accessIssue ? .orange : .red
        }
    }

    private var codexUpdateSystemImage: String {
        switch codexUpdate?.phase {
        case .notAttempted: "clock"
        case .updating: "arrow.triangle.2.circlepath"
        case .succeeded: "checkmark.circle.fill"
        case .offline: "wifi.slash"
        case .failed: "exclamationmark.triangle.fill"
        case nil: "arrow.up.circle"
        }
    }

    private var codexUpdateIsAvailable: Bool {
        snapshot.state == .online
            && CodexReleaseChecker.isUpdateAvailable(
                installedVersion: snapshot.codexVersion,
                latestVersion: latestCodexVersion
            )
    }

    private var codexUpdateColor: Color {
        switch codexUpdate?.phase {
        case .notAttempted: .secondary
        case .updating: .blue
        case .succeeded: .green
        case .offline: .orange
        case .failed: .red
        case nil: .secondary
        }
    }

    private var primaryDetail: String {
        switch snapshot.state {
        case .checking:
            return "Checking…"
        case .waking:
            return snapshot.detail
        case .unreachable:
            if let diagnosis = NetworkDiagnoser.diagnose(snapshot: snapshot) {
                return "\(diagnosis.title) · \(snapshot.detail)"
            }
            return snapshot.detail
        case .online:
            let os = snapshot.operatingSystem ?? "Online"
            let codex = "Codex \(snapshot.codexVersion ?? "Unknown")"
            let ready = host.isLocal ? nil : snapshot.latencyMilliseconds.map { "SSH \(durationLabel($0))" }
            var facts = [os, codex]
            let serviceAlerts = snapshot.services.filter { $0.state.needsAttention }.count
            if serviceAlerts > 0 {
                facts.append("\(serviceAlerts) service alert\(serviceAlerts == 1 ? "" : "s")")
            } else if let warning = performanceWarnings.first {
                facts.append(warning.kind.displayName)
            } else {
                facts.append(snapshot.detail)
            }
            facts.append(contentsOf: [ready].compactMap { $0 })
            return facts.joined(separator: " · ")
        }
    }

    private func durationLabel(_ milliseconds: Int) -> String {
        if milliseconds >= 1_000 {
            return String(format: "%.2f s", Double(milliseconds) / 1_000)
        }
        return "\(milliseconds) ms"
    }

    private func hasPerformanceWarning(_ kind: PerformanceWarningKind) -> Bool {
        performanceWarnings.contains(where: { $0.kind == kind })
    }
}

struct RouteResultRow: View {
    let result: RouteProbeResult

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(result.route.displayName)
                .font(.caption2)
            Spacer()
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    private var detail: String {
        switch result.state {
        case .checking: "Checking…"
        case .reachable: result.latencyMilliseconds.map { "\($0) ms ready" } ?? "Verified"
        case .unreachable: result.detail
        }
    }

    private var color: Color {
        switch result.state {
        case .checking: .orange
        case .reachable: .green
        case .unreachable: .red
        }
    }
}

private struct UpdateFilterButton: View {
    let filter: UpdateMachineFilter
    let value: Int
    let color: Color
    @Binding var selection: UpdateMachineFilter

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selection = selection == filter ? .all : filter
            }
        } label: {
            SummaryPill(
                label: filter.displayName,
                value: "\(value)",
                color: color,
                isSelected: selection == filter
            )
        }
        .buttonStyle(.plain)
        .help(selection == filter ? "Show all machines" : "Filter visible machines by \(filter.displayName.lowercased())")
        .accessibilityLabel(selection == filter ? "Clear \(filter.displayName) filter" : "Filter by \(filter.displayName)")
        .accessibilityValue("\(value) machines")
        .accessibilityAddTraits(selection == filter ? .isSelected : [])
    }
}

private struct EmptyUpdateFilterView: View {
    let filter: UpdateMachineFilter
    let onReset: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(filter.emptyTitle, systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("Choose another status filter to see the remaining machines.")
        } actions: {
            Button("Show All Machines", action: onReset)
                .buttonStyle(.bordered)
        }
    }
}

private extension UpdateMachineFilter {
    var emptyTitle: String {
        switch self {
        case .all: "No machines"
        case .current: "No current machines"
        case .updates: "No machines with updates"
        case .offline: "No offline machines"
        case .unknown: "No machines with unknown status"
        case .missing: "No machines missing the app"
        case .restart: "No machines need a restart"
        }
    }
}

/// Fleet health ring plus this Mac's agent subscription quota, at the top of the Fleet tab.
private struct FleetOverviewStrip: View {
    @ObservedObject var model: FleetModel
    @ObservedObject private var quotaStore = AgentQuotaStore.shared

    var body: some View {
        // Two columns keep each card readable now that there can be four subscriptions.
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            fleetRing
            ForEach(quotaStore.quotas) { quota in
                AgentQuotaCard(quota: quota, compact: true)
            }
        }
        .padding(.bottom, 2)
    }

    private var total: Int { model.displayedHosts.count }
    private var online: Int { model.displayedHosts.filter { model.snapshots[$0.id]?.state == .online }.count }

    private var ringColor: Color {
        if total == 0 { return .secondary }
        if online < total { return online == 0 ? .red : .orange }
        return model.attentionCount > 0 ? .orange : .green
    }

    private var fleetRing: some View {
        HStack(spacing: 10) {
            FLRing(fraction: Double(online) / Double(max(total, 1)), color: ringColor, lineWidth: 5) {
                Text("\(online)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(online)/\(total) online")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(model.attentionCount > 0 ? model.attentionDescription : "All healthy")
                    .font(.caption2)
                    .foregroundStyle(model.attentionCount > 0 ? Color.orange : Color.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .help("Online machines among the ones shown")
    }
}

/// One agent subscription, laid out like the Linux app's card: a ring of the tightest window, the plan,
/// one row per window with its reset time and a bar (a model's own share drawn over it), the plan's
/// renewal, and where the reading came from when another Fleetlight made it.
struct AgentQuotaCard: View {
    let quota: AgentQuota
    /// The menu-bar panel's narrow two-column grid: one line per window, reset times in the tooltip.
    var compact = false

    static func tone(_ remaining: Int?) -> Color {
        guard let remaining else { return .secondary }
        if remaining <= 10 { return .red }
        if remaining <= 20 { return .orange }
        return .green
    }

    private var rows: [AgentQuotaParser.Row] { Array(AgentQuotaParser.rows(quota.windows).prefix(4)) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(alignment: .center, spacing: compact ? 8 : 10) {
                FLRing(fraction: Double(quota.remainingPercent ?? 0) / 100, color: Self.tone(quota.isAvailable ? quota.remainingPercent : nil),
                       lineWidth: compact ? 4.5 : 5) {
                    Text(quota.remainingPercent.map { compact ? "\($0)" : "\($0)%" } ?? "–")
                        .font(.system(size: compact ? 12 : 11, weight: .semibold, design: .rounded).monospacedDigit())
                }
                .frame(width: compact ? 36 : 44, height: compact ? 36 : 44)
                .help("Tightest remaining allowance")
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                    heading
                    if quota.isAvailable && !rows.isEmpty {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            if compact {
                                compactRow(row, now: context.date)
                            } else {
                                fullRow(row, now: context.date)
                            }
                        }
                    } else if quota.codexAllowance == nil {
                        Text(quota.detail)
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let allowance = quota.codexAllowance {
                        if let resets = allowance.resetsLeft(at: context.date) {
                            balanceRow("Resets left", value: resets.formatted(), expiry: allowance.resetExpiry(at: context.date))
                        }
                        if let credits = allowance.credits {
                            balanceRow("Credits left", value: credits.formatted(), expiry: allowance.creditExpiry(at: context.date))
                        }
                    }
                    if quota.allowsRenewal, let renewal = quota.renewal {
                        renewalLine(renewal, now: context.date)
                    }
                    if let source = quota.sourceName {
                        sourceLine(source, now: context.date)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(compact ? 8 : 10)
            .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .help(helpText(now: context.date))
        }
    }

    private var heading: some View {
        HStack(spacing: 6) {
            Text(quota.name)
                .font(compact ? .caption.weight(.semibold) : .callout.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
            if let plan = quota.plan, !plan.isEmpty {
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    ForEach(AgentQuotaParser.planWordings(plan), id: \.self) { wording in
                        Text(compact ? wording : wording.uppercased())
                            .font(compact ? .caption2 : .caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .help(plan)
            }
        }
    }

    private func rowLabel(_ row: AgentQuotaParser.Row) -> String {
        ([row.window.label] + row.extras.map(\.name)).joined(separator: " · ")
    }

    private func amounts(_ row: AgentQuotaParser.Row) -> String {
        ([row.window.remainingPercent] + row.extras.map(\.remainingPercent)).map { "\($0)%" }.joined(separator: " · ")
    }

    /// The reset at three widths: with the day, with a shorter day, the countdown alone.
    private func resetWordings(_ window: AgentQuotaWindow, now: Date) -> [String] {
        guard let resetAt = window.resetAt, resetAt > now else { return [] }
        let countdown = AgentQuotaParser.countdown(to: resetAt, from: now)
        let near = resetAt.timeIntervalSince(now) < 6 * 86_400
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = near ? "EEE HH:mm" : "EEE d MMM"
        let day = formatter.string(from: resetAt)
        formatter.dateFormat = near ? "EEE" : "d MMM"
        let shortDay = formatter.string(from: resetAt)
        var kept: [String] = []
        for text in [countdown + " · " + day, countdown + " · " + shortDay, countdown] where !kept.contains(text) { kept.append(text) }
        return kept
    }

    private func resetHelp(_ window: AgentQuotaWindow, now: Date) -> String {
        guard let resetAt = window.resetAt, resetAt > now else { return "Resets when it is first used" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE d MMMM 'at' HH:mm"
        return "Resets " + formatter.string(from: resetAt) + ", in " + AgentQuotaParser.countdown(to: resetAt, from: now)
    }

    private func fullRow(_ row: AgentQuotaParser.Row, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(rowLabel(row))
                    .font(.caption)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                ViewThatFits(in: .horizontal) {
                    ForEach(resetWordings(row.window, now: now), id: \.self) { text in
                        Text(text)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .help(resetHelp(row.window, now: now))
            }
            HStack(spacing: 8) {
                QuotaLayeredBar(row: row)
                Text(amounts(row))
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// The window's name only: a share's name ("Claude/GPT") would not fit the panel's column, so it is in the tooltip.
    private func compactRow(_ row: AgentQuotaParser.Row, now: Date) -> some View {
        HStack(spacing: 5) {
            Text(row.window.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            QuotaLayeredBar(row: row, minimumWidth: 18)
            Text(amounts(row))
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
                .fixedSize()
        }
        .help(rowLabel(row) + ": " + amounts(row) + " left. " + resetHelp(row.window, now: now))
    }

    private func balanceRow(_ title: String, value: String, expiry: CodexAllowance.Expiry?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(value).monospacedDigit().fontWeight(.medium)
            }
            .font(compact ? .caption2 : .caption)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            if let expiry {
                Text(expiry.label)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(expiry.help)
            }
        }
        .accessibilityElement(children: .combine)
        .help(expiry?.help ?? "\(title) \(value)")
    }

    private func renewalLine(_ renewal: AgentQuotaRenewal, now: Date) -> some View {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let verb = renewal.ends ? "Plan ends" : "Plan renews"
        formatter.dateFormat = "d MMM"
        let short = formatter.string(from: renewal.at)
        formatter.dateFormat = "EEEE d MMMM yyyy"
        let long = formatter.string(from: renewal.at)
        return HStack {
            Spacer(minLength: 0)
            Text("\(verb) \(renewal.estimated ? "~" : "")\(short)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .help("\(verb) on \(long), in \(AgentQuotaParser.countdown(to: renewal.at, from: now))"
              + (renewal.estimated ? ". Estimated from the subscription's start date: the provider does not report the billing day." : "."))
    }

    private func sourceLine(_ source: String, now: Date) -> some View {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = Calendar.current.isDate(quota.checkedAt, inSameDayAs: now) ? "HH:mm" : "d MMM HH:mm"
        let when = formatter.string(from: quota.checkedAt)
        let old = now.timeIntervalSince(quota.checkedAt) > 3600
        let wordings = ["From \(source) · \(when)", "\(source) · \(when)", "From \(source)", source]
        return ViewThatFits(in: .horizontal) {
            ForEach(wordings, id: \.self) { text in
                Text(text).lineLimit(1).fixedSize()
            }
            Text(source).lineLimit(1).truncationMode(.middle)
        }
        .font(.caption2)
        .foregroundStyle(old ? Color.orange : Color.secondary)
    }

    private func helpText(now: Date) -> String {
        var lines: [String] = []
        if let pool = quota.pool { lines.append(pool) }
        lines.append(quota.isAvailable ? "\(quota.name): \(quota.detail)" : quota.detail)
        if let resets = quota.codexAllowance?.resetsLeft(at: now) { lines.append("Available Codex rate-limit resets: \(resets)") }
        if let credits = quota.codexAllowance?.credits { lines.append("Remaining Codex credits: \(credits.formatted())") }
        if let source = quota.sourceName {
            lines.append("Read by \(source)'s Fleetlight: this Mac has no working sign-in for \(quota.name). The allowance is the account's, so it is the same here.")
        }
        return lines.joined(separator: "\n")
    }
}

/// One thin bar per window; a model's own share is drawn over it in the accent colour, the shorter on top
/// (the window's own colour on top when they are level, so a full bar still reads as the window's).
struct QuotaLayeredBar: View {
    let row: AgentQuotaParser.Row
    var minimumWidth: CGFloat = 30

    private var layers: [(percent: Int, color: Color, isModel: Bool)] {
        var layers = [(percent: row.window.remainingPercent, color: AgentQuotaCard.tone(row.window.remainingPercent), isModel: false)]
        layers += row.extras.map { (percent: $0.remainingPercent, color: Color.accentColor, isModel: true) }
        return layers.sorted { left, right in
            left.percent == right.percent ? (left.isModel && !right.isModel) : left.percent > right.percent
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                ForEach(Array(layers.enumerated()), id: \.offset) { _, layer in
                    Capsule()
                        .fill(layer.color.gradient)
                        .frame(width: max(layer.percent > 0 ? 3 : 0, proxy.size.width * CGFloat(min(max(layer.percent, 0), 100)) / 100))
                }
            }
        }
        .frame(minWidth: minimumWidth, maxWidth: .infinity)
        .frame(height: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.window.label)
        .accessibilityValue("\(row.window.remainingPercent) percent left")
    }
}

/// The other Fleetlight's feed address, applied when submitted rather than at every keystroke.
private struct BorrowFeedField: View {
    @ObservedObject var store: AgentQuotaStore
    @State private var draft = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Borrow readings from", text: $draft, prompt: Text("https://laptop.example.net/fleetlight/mobile-feed.json"))
                    .onSubmit(apply)
                Button("Apply", action: apply)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines) == store.borrowFeedURL)
            }
            if !store.borrowFeedURL.isEmpty {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(store.borrowedFailure == nil ? Color.secondary : Color.orange)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = store.borrowFeedURL
        }
    }

    private var status: String {
        if let failure = store.borrowedFailure { return "Could not read it: \(failure)" }
        guard let readAt = store.borrowedReadAt else { return "Not read yet" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return "Read \(store.borrowedSource.map { "from " + $0 + " " } ?? "")at \(formatter.string(from: readAt))"
    }

    private func apply() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = text
        if text != store.borrowFeedURL { store.borrowFeedURL = text }
    }
}

/// Thin bar for the collapsed machine row.
private struct MiniUsageBar: View {
    let label: String
    let percent: Int

    private var color: Color {
        if percent >= 90 { return .red }
        if percent >= 75 { return .orange }
        return Color.accentColor.opacity(0.85)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .fixedSize()
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(2, proxy.size.width * CGFloat(min(max(percent, 0), 100)) / 100))
                }
            }
            .frame(width: 34, height: 4)
            Text("\(percent)%")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(percent) percent used")
    }
}

private struct SummaryPill: View {
    let label: String
    let value: String
    let color: Color
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold)
        }
        .font(.caption2)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(isSelected ? color.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
        .overlay {
            Capsule()
                .stroke(isSelected ? color.opacity(0.7) : .clear, lineWidth: 1)
        }
    }
}

private struct TrendStatCard: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: systemImage)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct MetricPill: View {
    let label: String
    let value: String
    let warning: Bool

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(warning ? .orange : .primary)
        }
        .font(.caption2)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.055), in: Capsule())
    }
}

struct NetworkDiagnosisView: View {
    let diagnosis: NetworkDiagnosis

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(diagnosis.title)
                    .font(.caption.weight(.semibold))
                Text(diagnosis.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(7)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private var color: Color {
        switch diagnosis.level {
        case .healthy: .green
        case .notice: .orange
        case .warning: .red
        }
    }

    private var systemImage: String {
        switch diagnosis.level {
        case .healthy: "checkmark.circle"
        case .notice: "waveform.path.ecg"
        case .warning: "exclamationmark.triangle"
        }
    }
}

struct PerformanceWarningView: View {
    let warning: PerformanceWarning

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .foregroundStyle(.orange)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(warning.kind.displayName)
                    .font(.caption.weight(.semibold))
                Text(warning.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(7)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct ServiceRow: View {
    let service: ServiceSnapshot

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: service.kind.systemImage)
                .frame(width: 14)
                .foregroundStyle(color)
            Text(service.kind.displayName)
                .font(.caption)
            Spacer()
            Text(service.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7))
    }

    private var color: Color {
        switch service.state {
        case .healthy: .green
        case .degraded: .orange
        case .stopped: .red
        case .unavailable: .gray
        }
    }
}
