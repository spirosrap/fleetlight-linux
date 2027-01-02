import AppKit
import FleetlightCore
import SwiftUI
import UniformTypeIdentifiers

enum DashboardDestination: Hashable {
    case overview
    case machine(String)
    case fleetRun
    case uptime
    case services
    case updates
    case compare
    case trends
    case events
    case software
    case jobs
    case timeline

    var title: String {
        switch self {
        case .overview: "Overview"
        case .machine: "Machine"
        case .fleetRun: "Fleet Run"
        case .uptime: "Uptime"
        case .services: "Services"
        case .updates: "Updates"
        case .compare: "Compare"
        case .trends: "Trends"
        case .events: "Events"
        case .software: "Software"
        case .jobs: "Scheduled jobs"
        case .timeline: "Timeline"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .machine: "desktopcomputer"
        case .fleetRun: "terminal"
        case .uptime: "waveform.path.ecg.rectangle"
        case .services: "server.rack"
        case .updates: "arrow.down.circle"
        case .compare: "chart.bar.xaxis"
        case .trends: "chart.xyaxis.line"
        case .events: "list.bullet.rectangle"
        case .software: "shippingbox"
        case .jobs: "calendar.badge.clock"
        case .timeline: "clock.arrow.circlepath"
        }
    }
}

@MainActor
final class DashboardNavigation: ObservableObject {
    static let shared = DashboardNavigation()

    @Published var destination: DashboardDestination = .overview
    @Published var isPaletteVisible = false

    private init() {}

    func go(_ destination: DashboardDestination) {
        self.destination = destination
        isPaletteVisible = false
    }
}

/// Opens the full dashboard window from the menu-bar app.
@MainActor
final class DashboardWindowPresenter {
    static let shared = DashboardWindowPresenter()

    private var windowController: NSWindowController?
    private var scriptingObserver: NSObjectProtocol?

    private init() {}

    func present(model: FleetModel, destination: DashboardDestination? = nil) {
        if let destination { DashboardNavigation.shared.go(destination) }
        if windowController?.window == nil { createWindow(model: model) }
        windowController?.showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        windowController?.window?.makeKeyAndOrderFront(nil)
        // A menu-bar click is still being handled; bring the window forward again once it ends.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.windowController?.window else { return }
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Lets a script on this Mac open the dashboard:
    /// post the distributed notification `com.spiros.fleetlight.open-dashboard`,
    /// optionally with a page name (`overview`, `fleet-run`, `uptime`, `updates`,
    /// `services`, `compare`, `trends`, `events`, `software`, `jobs`, `timeline`) or `machine:<id>` as its object.
    func registerScriptingHook(model: FleetModel) {
        guard scriptingObserver == nil else { return }
        scriptingObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spiros.fleetlight.open-dashboard"),
            object: nil,
            queue: .main
        ) { [weak model] notification in
            let page = notification.object as? String
            Task { @MainActor in
                guard let model else { return }
                DashboardWindowPresenter.shared.present(
                    model: model,
                    destination: page.flatMap { Self.destination(named: $0, in: model) }
                )
            }
        }
    }

    private static func destination(named name: String, in model: FleetModel) -> DashboardDestination? {
        if name.hasPrefix("machine:") {
            let hostID = String(name.dropFirst("machine:".count))
            return model.host(id: hostID) == nil ? nil : .machine(hostID)
        }
        switch name {
        case "overview": return .overview
        case "fleet-run": return .fleetRun
        case "uptime": return .uptime
        case "services": return .services
        case "updates": return .updates
        case "compare": return .compare
        case "trends": return .trends
        case "events": return .events
        case "software": return .software
        case "jobs": return .jobs
        case "timeline": return .timeline
        default: return nil
        }
    }

    private func createWindow(model: FleetModel) {
        let controller = NSHostingController(rootView: DashboardView(model: model))
        let window = NSWindow(contentViewController: controller)
        window.title = "Fleetlight"
        window.identifier = NSUserInterfaceItemIdentifier("FleetlightDashboardWindow")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.contentMinSize = NSSize(width: 920, height: 600)
        if !window.setFrameUsingName("FleetlightDashboardWindow") {
            window.setContentSize(NSSize(width: 1_140, height: 760))
            window.center()
        }
        window.setFrameAutosaveName("FleetlightDashboardWindow")
        windowController = NSWindowController(window: window)
    }
}

struct DashboardView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject private var navigation = DashboardNavigation.shared
    @State private var isConfirmingCodexUpdate = false

    var body: some View {
        HStack(spacing: 0) {
            DashboardSidebar(model: model, navigation: navigation)
                .frame(width: 218)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .overlay {
            if navigation.isPaletteVisible {
                CommandPaletteView(model: model, navigation: navigation)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: navigation.isPaletteVisible)
        .background { shortcuts }
        .confirmationDialog(
            model.codexAvailableUpdateConfirmationText,
            isPresented: $isConfirmingCodexUpdate
        ) {
            Button("Update Available") { Task { await model.updateCodexOnAvailableHosts() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Invisible buttons that carry the window's keyboard shortcuts.
    private var shortcuts: some View {
        Group {
            Button("Command Palette") { navigation.isPaletteVisible.toggle() }
                .keyboardShortcut("k", modifiers: .command)
            Button("Refresh") { Task { await model.requestRefreshAll() } }
                .keyboardShortcut("r", modifiers: .command)
            Button("Overview") { navigation.go(.overview) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Fleet Run") { navigation.go(.fleetRun) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Uptime") { navigation.go(.uptime) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Updates") { navigation.go(.updates) }
                .keyboardShortcut("4", modifiers: .command)
            Button("Software") { navigation.go(.software) }
                .keyboardShortcut("5", modifiers: .command)
            Button("Scheduled jobs") { navigation.go(.jobs) }
                .keyboardShortcut("j", modifiers: .command)
            Button("Timeline") { navigation.go(.timeline) }
                .keyboardShortcut("t", modifiers: .command)
            Button("Move Machine Up") { shiftOpenMachine(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: .option)
                .disabled(!canShiftOpenMachine)
            Button("Move Machine Down") { shiftOpenMachine(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: .option)
                .disabled(!canShiftOpenMachine)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var openMachineID: String? {
        if case let .machine(hostID) = navigation.destination { hostID } else { nil }
    }

    /// ⌥↑/⌥↓ move the open machine, as Alt+Up/Alt+Down do in the Linux app. Off while the palette
    /// is open, so they never take the keys from its search field.
    private var canShiftOpenMachine: Bool {
        openMachineID != nil && !navigation.isPaletteVisible && model.canReorderMachines
    }

    private func shiftOpenMachine(by step: Int) {
        guard let hostID = openMachineID else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            _ = model.shiftMachine(id: hostID, by: step)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.destination {
        case .overview:
            DashboardOverview(model: model, navigation: navigation)
        case let .machine(hostID):
            if let host = model.host(id: hostID) {
                MachineDetailView(model: model, navigation: navigation, host: host)
                    .id(hostID)
            } else {
                ContentUnavailableView(
                    "Machine removed",
                    systemImage: "questionmark.circle",
                    description: Text("This machine is no longer in the fleet.")
                )
            }
        case .fleetRun:
            FleetRunView(model: model)
        case .uptime:
            UptimeView(model: model, navigation: navigation)
        case .services:
            embedded("Services", "Read-only checks for every configured service") { ServicesView(model: model) }
        case .updates:
            embedded("Updates", "Codex CLI, ChatGPT desktop app and Linux system updates") {
                CodexView(model: model, onUpdateAvailable: { isConfirmingCodexUpdate = true })
            }
        case .compare:
            embedded("Compare", "Rank machines by network and probe timing") { CompareView(model: model) }
        case .trends:
            embedded("Trends", "Seven days of local metric history") { TrendsView(model: model) }
        case .events:
            embedded("Events", "Confirmed incidents and recoveries") { EventsView(model: model) }
        case .software:
            SoftwarePage(model: model, navigation: navigation)
        case .jobs:
            ScheduledJobsPage(model: model, navigation: navigation)
        case .timeline:
            TimelinePage(model: model, navigation: navigation)
        }
    }

    private func embedded<Content: View>(
        _ title: String,
        _ subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            DashboardPageHeader(title: title, subtitle: subtitle) { EmptyView() }
            Divider()
            content()
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
        }
    }
}

struct DashboardPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }
}

private struct DashboardSidebar: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var watch = FleetWatchStore.shared
    @ObservedObject private var quota = AgentQuotaStore.shared
    @State private var machineDropTarget: MachineDropTarget?

    private var updateCount: Int {
        model.codexUpdateCenterSummary.totalUpdateCount + model.linuxUpdateAvailableHosts.count
    }

    private var serviceAttentionCount: Int {
        model.visibleHosts.reduce(0) { total, host in
            total + (model.snapshots[host.id]?.services.filter { $0.state.needsAttention }.count ?? 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Fleetlight").font(.system(size: 13, weight: .semibold))
                    Text(FleetlightVersion.currentDisplayLabel)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 44)
            .padding(.bottom, 12)

            Button {
                navigation.isPaletteVisible = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Search or run…")
                    Spacer()
                    FLKeyCap(text: "⌘K")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .help("Open the command palette")

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    item(.overview, badge: model.attentionCount)
                    item(.fleetRun)
                    item(.uptime)

                    sectionTitle("Machines")
                        .help(machineOrderHelp)
                    ForEach(model.visibleHosts) { host in
                        machineItem(host)
                    }

                    sectionTitle("Fleet")
                    item(.services, badge: serviceAttentionCount)
                    item(.updates, badge: updateCount, badgeColor: .blue)
                    item(.compare)
                    item(.trends)
                    item(.events, badge: model.activeIncidents.count, badgeColor: .red)
                    item(.software, badge: (watch.software(quota.companionSoftware)?.counts["stuck"] ?? 0)
                        + model.visibleHosts.filter { model.snapshots[$0.id]?.state == .online && model.macUpdateStages[$0.id]?.working == false }.count)
                    item(.jobs, badge: watch.jobTable(hosts: model.visibleHosts).failed)
                    item(.timeline)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }

            Divider()
            footer
        }
        .background(FLVisualEffect(material: .sidebar))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 3)
    }

    private func item(
        _ destination: DashboardDestination,
        badge: Int = 0,
        badgeColor: Color = .orange
    ) -> some View {
        SidebarRow(isSelected: navigation.destination == destination) {
            navigation.go(destination)
        } label: {
            Image(systemName: destination.systemImage)
                .frame(width: 18)
                .foregroundStyle(navigation.destination == destination ? Color.accentColor : .secondary)
            Text(destination.title)
            Spacer(minLength: 4)
            FLBadge(count: badge, color: badgeColor)
        }
    }

    private var machineOrderHelp: String {
        if let primary = model.followedPrimaryObserver {
            return "This Mac follows \(primary.displayName)'s machine list, so change the order on \(primary.displayName)"
        }
        return "Drag a machine to change the order, or press ⌥↑ or ⌥↓ on its page"
    }

    private func machineItem(_ host: FleetHost) -> some View {
        let snapshot = model.snapshots[host.id] ?? HostSnapshot()
        let status = HostVisualStatus(
            snapshot: snapshot,
            hasPerformanceWarnings: !model.performanceWarnings(for: host.id).isEmpty
        )
        let destination = DashboardDestination.machine(host.id)
        return MachineSidebarRow(
            model: model,
            hostID: host.id,
            isSelected: navigation.destination == destination,
            dropTarget: $machineDropTarget
        ) {
            navigation.go(destination)
        } label: {
            Image(systemName: host.systemImage)
                .frame(width: 18)
                .foregroundStyle(navigation.destination == destination ? Color.accentColor : .secondary)
            Text(host.displayName)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.activeAlertSnooze(for: host.id) != nil {
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            if model.refreshingHostIDs.contains(host.id) {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(status.color).frame(width: 7, height: 7)
            }
        }
        .help("\(host.displayName): \(status.label)")
        .contextMenu { MachineActionMenuItems(model: model, host: host) }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(FleetObserver.currentDisplayName)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text(model.isRefreshing ? "Refreshing…" : "Checked \(FLFormat.relative(model.lastRefresh))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            FLIconButton(
                systemImage: model.isRefreshQueued ? "clock.arrow.circlepath" : "arrow.clockwise",
                help: "Refresh all machines (⌘R)"
            ) {
                Task { await model.requestRefreshAll() }
            }
            .disabled(model.isManualRefreshDisabled)
            FLIconButton(systemImage: "gearshape", help: "Fleetlight Settings") {
                SettingsWindowPresenter.shared.present(model: model)
            }
        }
        .padding(10)
    }
}

private struct SidebarRow<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            SidebarRowContent(isSelected: isSelected, hovering: hovering, label: label)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarRowContent<Label: View>: View {
    let isSelected: Bool
    let hovering: Bool
    @ViewBuilder var label: () -> Label

    var body: some View {
        HStack(spacing: 7) { label() }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(hovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
    }
}

/// Where a machine dragged in the sidebar would land: just above or just below one row.
private struct MachineDropTarget: Equatable {
    let hostID: String
    let after: Bool
}

/// A machine in the sidebar. Drag it onto another machine to put it just above or below that one
/// (the half of the row under the pointer decides), which saves the order in fleet.json like the
/// Linux app's sidebar. A click opens the machine. The row takes clicks with a tap gesture rather
/// than a Button, because a button keeps the mouse to itself and a drag would never start.
private struct MachineSidebarRow<Label: View>: View {
    @ObservedObject var model: FleetModel
    let hostID: String
    let isSelected: Bool
    @Binding var dropTarget: MachineDropTarget?
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hovering = false
    @State private var height: CGFloat = 26

    private var dropEdge: MachineDropTarget? { dropTarget?.hostID == hostID ? dropTarget : nil }

    var body: some View {
        let row = SidebarRowContent(isSelected: isSelected, hovering: hovering, label: label)
            .overlay(alignment: dropEdge?.after == true ? .bottom : .top) {
                if let dropEdge {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .offset(y: dropEdge.after ? 2 : -2)
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
        if model.canReorderMachines {
            row
                .onDrag { NSItemProvider(object: hostID as NSString) }
                .onDrop(
                    of: [.plainText],
                    delegate: MachineDropDelegate(
                        hostID: hostID,
                        height: height,
                        target: $dropTarget,
                        move: { [model] moving, after in
                            // Any text can be dropped here; only a machine's ID moves anything.
                            guard model.visibleHosts.contains(where: { $0.id == moving }) else { return }
                            withAnimation(.easeOut(duration: 0.15)) {
                                _ = model.moveMachine(id: moving, beside: hostID, after: after)
                            }
                        }
                    )
                )
                .accessibilityAction(named: "Move Up") { _ = model.shiftMachine(id: hostID, by: -1) }
                .accessibilityAction(named: "Move Down") { _ = model.shiftMachine(id: hostID, by: 1) }
        } else {
            row
        }
    }
}

private struct MachineDropDelegate: DropDelegate {
    let hostID: String
    let height: CGFloat
    @Binding var target: MachineDropTarget?
    let move: @MainActor @Sendable (String, Bool) -> Void

    private func landsAfter(_ info: DropInfo) -> Bool { info.location.y > height / 2 }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = MachineDropTarget(hostID: hostID, after: landsAfter(info))
        if target != next { target = next }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if target?.hostID == hostID { target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let after = landsAfter(info)
        target = nil
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        let move = move
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let moving = (object as? NSString).map({ String($0) }) else { return }
            Task { @MainActor in move(moving, after) }
        }
        return true
    }
}

/// Per-machine actions shared by context menus across the dashboard.
struct MachineActionMenuItems: View {
    @ObservedObject var model: FleetModel
    let host: FleetHost

    private var snapshot: HostSnapshot { model.snapshots[host.id] ?? HostSnapshot() }

    var body: some View {
        Button("Refresh This Machine") { Task { await model.refresh(host) } }
            .disabled(model.isAnyUpdateOperationRunning || model.isRefreshing || !model.refreshingHostIDs.isEmpty)
        if !host.isLocal {
            Button("Open SSH") { model.openSSH(host) }
                .disabled(snapshot.state != .online)
        }
        Button("Run Command…") {
            FleetRunStore.shared.setTargets([host.id])
            DashboardWindowPresenter.shared.present(model: model, destination: .fleetRun)
        }
        .disabled(snapshot.state != .online)
        Divider()
        AlertMuteMenuItems(model: model, host: host)
        Button(model.pinnedHostIDs.contains(host.id) ? "Unpin" : "Pin to Top") { model.togglePinned(host) }
        Divider()
        Button("Copy Diagnostics") { model.copyDiagnostics(for: host) }
        if host.canWake {
            Button("Wake and Verify") { Task { await model.wake(host) } }
                .disabled(snapshot.state == .waking)
        }
    }
}

// MARK: - Overview

private struct DashboardOverview: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @ObservedObject private var quotaStore = AgentQuotaStore.shared

    private var hosts: [FleetHost] {
        FleetHostSorter.sort(
            hosts: model.visibleHosts,
            snapshots: model.snapshots,
            thresholds: model.performanceThresholds,
            pinnedHostIDs: model.pinnedHostIDs,
            mode: model.fleetSortMode
        )
    }

    private var fleetAvailability: Double? {
        let values = model.visibleHosts.compactMap { model.availability(for: $0.id) }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private var medianPing: Int? {
        let values = model.visibleHosts.compactMap { model.snapshots[$0.id]?.pingMilliseconds }.sorted()
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }

    private var updateCount: Int {
        model.codexUpdateCenterSummary.totalUpdateCount + model.linuxUpdateAvailableHosts.count
    }

    private var subtitle: String {
        if model.isRefreshing { return model.refreshProgressLabel }
        let checked = "checked \(FLFormat.relative(model.lastRefresh))"
        return model.attentionCount > 0
            ? "\(model.attentionDescription) · \(checked)"
            : "All visible machines are healthy · \(checked)"
    }

    var body: some View {
        VStack(spacing: 0) {
            DashboardPageHeader(title: "Overview", subtitle: subtitle) {
                Menu {
                    ForEach(FleetSortMode.allCases) { mode in
                        Button {
                            model.setFleetSortMode(mode)
                        } label: {
                            Label(mode.displayName, systemImage: model.fleetSortMode == mode ? "checkmark" : mode.systemImage)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .focusable(false)
                .fixedSize()
                Button {
                    Task { await model.checkAllUpdatesNow() }
                } label: {
                    Label(model.isCheckingAllUpdates ? "Checking…" : "Check Updates", systemImage: "arrow.down.circle")
                }
                .disabled(model.isCheckingAllUpdates || model.isAnyUpdateOperationRunning || model.isRefreshing)
                .help("Read-only audit of installed versions and available updates")
                Button {
                    Task { await model.requestRefreshAll() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isManualRefreshDisabled)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CatchUpCard(model: model, navigation: navigation)
                    statTiles
                    if !quotaStore.quotas.isEmpty { quotaRow }
                    insights
                    machines
                    recentEvents
                }
                .padding(22)
            }
        }
    }

    private var statTiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
            FLStatTile(
                title: "Online",
                value: "\(model.onlineCount) of \(model.visibleHosts.count)",
                caption: model.unreachableCount > 0 ? "\(model.unreachableCount) unreachable" : "Every machine answered",
                systemImage: "checkmark.circle.fill",
                tint: model.unreachableCount > 0 ? .red : .green
            )
            FLStatTile(
                title: "Needs attention",
                value: "\(model.attentionCount)",
                caption: model.attentionCount > 0 ? model.attentionDescription : "Nothing to act on",
                systemImage: "exclamationmark.triangle.fill",
                tint: model.attentionCount > 0 ? .orange : .secondary
            )
            FLStatTile(
                title: "Availability · 24 h",
                value: UptimeAnalyzer.availabilityLabel(fleetAvailability),
                caption: medianPing.map { "Median ping \(FLFormat.duration($0))" } ?? "Across visible machines",
                systemImage: "waveform.path.ecg",
                tint: (fleetAvailability ?? 100) < 99 ? .orange : .accentColor
            )
            FLStatTile(
                title: "Updates",
                value: "\(updateCount)",
                caption: updateCount > 0 ? "Review in Updates" : "Checked items are current",
                systemImage: "arrow.down.circle.fill",
                tint: updateCount > 0 ? .blue : .secondary
            )
        }
    }

    private var quotaSubtitle: String {
        let sources = Set(quotaStore.quotas.compactMap(\.sourceName))
        guard !sources.isEmpty else { return "Remaining subscription quota from this Mac's sign-ins" }
        return "Remaining subscription quota from this Mac's sign-ins, and \(sources.sorted().joined(separator: ", "))'s where this Mac has none"
    }

    private var quotaRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            FLSectionHeader(title: "Agent quota", subtitle: quotaSubtitle)
            // One row of equal cards like the Linux app's, or two columns when the window is too narrow for that.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(quotaStore.quotas) { quota in
                        AgentQuotaCard(quota: quota)
                            .frame(minWidth: 220, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)],
                    spacing: 12
                ) {
                    ForEach(quotaStore.quotas) { quota in
                        AgentQuotaCard(quota: quota)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var insights: some View {
        let items = model.fleetInsights
        VStack(alignment: .leading, spacing: 8) {
            FLSectionHeader(
                title: "Worth a look",
                subtitle: items.isEmpty ? nil : "\(items.count) item\(items.count == 1 ? "" : "s"), most urgent first"
            )
            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                    Text("Nothing needs attention. No outages, failing services, filling disks or pending updates.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .flCard()
            } else {
                VStack(spacing: 6) {
                    ForEach(items.prefix(8)) { insight in
                        InsightRow(insight: insight) {
                            if let hostID = insight.hostID {
                                navigation.go(.machine(hostID))
                            } else {
                                navigation.go(.updates)
                            }
                        }
                    }
                    if items.count > 8 {
                        Text("And \(items.count - 8) more on the machine pages")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var machines: some View {
        VStack(alignment: .leading, spacing: 8) {
            FLSectionHeader(title: "Machines", subtitle: "Sorted by \(model.fleetSortMode.displayName.lowercased())")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                ForEach(hosts) { host in
                    MachineCard(model: model, host: host) {
                        navigation.go(.machine(host.id))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentEvents: some View {
        let events = Array(model.incidents.prefix(5))
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                FLSectionHeader(title: "Recent events") {
                    Button("All Events") { navigation.go(.events) }
                        .buttonStyle(.link)
                }
                VStack(spacing: 6) {
                    ForEach(events) { event in
                        IncidentRow(
                            event: event,
                            hostName: model.host(id: event.hostID)?.displayName ?? event.hostID
                        )
                    }
                }
            }
        }
    }
}

struct InsightRow: View {
    let insight: FleetInsight
    let action: () -> Void
    @State private var hovering = false

    private var color: Color {
        switch insight.level {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: insight.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 28, height: 28)
                    .background(color.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(insight.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(insight.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(9)
            .background(
                Color.primary.opacity(hovering ? 0.075 : 0.045),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MachineCard: View {
    @ObservedObject var model: FleetModel
    @ObservedObject private var watch = FleetWatchStore.shared
    let host: FleetHost
    let action: () -> Void
    @State private var hovering = false

    private var snapshot: HostSnapshot { model.snapshots[host.id] ?? HostSnapshot() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            machineButton
            if snapshot.state == .online, ["Linux", "Darwin"].contains(snapshot.operatingSystem) {
                Divider()
                MachineSystemUpdates(model: model, host: host, compact: true)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(hovering ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07))
        )
        .onHover { hovering = $0 }
        .contextMenu { MachineActionMenuItems(model: model, host: host) }
    }

    private var machineButton: some View {
        let status = HostVisualStatus(
            snapshot: snapshot,
            hasPerformanceWarnings: !model.performanceWarnings(for: host.id).isEmpty
        )
        let score = model.healthScore(for: host.id)
        let subtitle = snapshot.state == .online ? (snapshot.systemDisplayName ?? status.label)
            : [status.label, watch.readings[host.id]?.systemDisplayName.map { "last seen " + $0 }].compactMap { $0 }.joined(separator: " · ")

        return Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: host.systemImage)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(status.color)
                        .frame(width: 36, height: 36)
                        .background(status.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(host.displayName)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            if model.pinnedHostIDs.contains(host.id) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.yellow)
                            }
                        }
                        HStack(spacing: 5) {
                            Circle().fill(status.color).frame(width: 6, height: 6)
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if snapshot.state == .online {
                        FLRing(fraction: Double(score) / 100, color: .healthScore(score), lineWidth: 3.5) {
                            Text("\(score)")
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        }
                        .frame(width: 32, height: 32)
                        .help("Health score \(score) of 100")
                    }
                }

                if snapshot.state == .online {
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(host.isLocal ? "Process" : "Ping")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                            Text(
                                (host.isLocal ? snapshot.latencyMilliseconds : snapshot.pingMilliseconds)
                                    .map(FLFormat.duration) ?? "–"
                            )
                            .font(.system(size: 13, weight: .medium, design: .rounded).monospacedDigit())
                        }
                        FLSparkline(values: model.pingSparkline(for: host.id), color: status.color)
                            .frame(height: 26)
                            .help("Round-trip time over the last hour")
                    }
                    VStack(spacing: 5) {
                        UsageBarRow(label: "Disk", percent: snapshot.diskPercent)
                        UsageBarRow(label: "Memory", percent: snapshot.memoryPercent)
                    }
                } else {
                    Text(snapshot.detail)
                        .font(.caption)
                        .foregroundStyle(status == .offline ? Color.red : .secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                }

                HStack(spacing: 6) {
                    if let snooze = model.activeAlertSnooze(for: host.id) { FLMutedBadge(snooze: snooze) }
                    let alerts = snapshot.services.filter { $0.state.needsAttention }.count
                    if alerts > 0 {
                        Label("\(alerts) service alert\(alerts == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                    if let forecast = model.diskForecast(for: host.id), forecast.isUrgent(withinDays: 30) {
                        Label(forecast.summary, systemImage: "internaldrive")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(FLFormat.relative(snapshot.checkedAt))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([host.displayName, status.label, snapshot.systemDisplayName].compactMap { $0 }.joined(separator: ", "))
    }
}

struct UsageBarRow: View {
    let label: String
    let percent: Int?

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Color.usage(percent).gradient)
                        .frame(width: max(3, proxy.size.width * CGFloat(min(max(percent ?? 0, 0), 100)) / 100))
                        .opacity(percent == nil ? 0 : 1)
                }
            }
            .frame(height: 5)
            Text(percent.map { "\($0)%" } ?? "–")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
    }
}
