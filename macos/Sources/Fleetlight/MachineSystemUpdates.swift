import FleetlightCore
import SwiftUI

/// The same status and install action appear on an overview card and the machine's System panel.
struct MachineSystemUpdates: View {
    @ObservedObject var model: FleetModel
    let host: FleetHost
    let compact: Bool
    @State private var confirmingInstall = false
    @State private var selectedStage: MacUpdateStage?
    @State private var settingsMessage: String?

    private var snapshot: HostSnapshot { model.snapshots[host.id] ?? HostSnapshot() }
    private var linuxBusy: Bool {
        model.isAnyUpdateOperationRunning || model.isRefreshing || !model.refreshingHostIDs.isEmpty
    }

    var body: some View {
        if snapshot.state == .online {
            switch snapshot.operatingSystem {
            case "Linux": linux
            case "Darwin":
                if let stage = model.macUpdateStages[host.id] {
                    stagedMacOS(stage)
                } else {
                    macOS
                }
            default: EmptyView()
            }
        }
    }

    private var linux: some View {
        let presentation = model.linuxUpdatePresentation(for: host)
        let packages = presentation.packageSnapshot
        let progress = model.linuxUpdates[host.id]
        let installing = progress?.phase == .updating
        let summary: String = switch packages.state {
        case _ where installing: "Installing system updates…"
        case .current: presentation.canRestart ? "Packages are current" : "System is up to date"
        case .updateAvailable: availableLabel(packages.totalUpdateCount)
        case .checking: "Checking for updates…"
        case .notChecked: "Updates not checked yet"
        case .offline, .failed: "Update check unavailable"
        case .unsupported: "System updates unsupported"
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                statusLabel(summary, available: presentation.canUpdate, current: packages.state == .current)
                Spacer(minLength: 4)
                if presentation.canUpdate && !installing {
                    Button("Install…") { confirmingInstall = true }
                        .disabled(linuxBusy)
                }
                if !compact {
                    Button("Check") {
                        Task { await model.checkLinuxUpdates(onlyHostIDs: [host.id]) }
                    }
                    .disabled(linuxBusy)
                }
            }
            if presentation.canRestart {
                Label("Restart required", systemImage: "arrow.clockwise.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
            if !compact {
                detail(packages.detail)
                if let progress, installing || progress.phase == .failed { detail(progress.detail) }
                checked(packages.checkedAt)
            }
        }
        .controlSize(.small)
        .alert("Install system updates on \(host.displayName)?", isPresented: $confirmingInstall) {
            Button("Cancel", role: .cancel) {}
            Button("Install") { Task { await model.updateLinux(on: host) } }
        } message: {
            Text("Fleetlight will upgrade system packages, Snap and Flatpak where installed, then check the result. You can restart the machine separately if required.")
        }
    }

    private func stagedMacOS(_ stage: MacUpdateStage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if stage.working {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: stage.phase == .failed ? "exclamationmark.triangle.fill" : "arrow.clockwise.circle.fill")
                        .foregroundStyle(.orange)
                }
                Text(stage.summary).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if stage.phase == .restart || stage.phase == .prepared {
                    Button(stage.phase == .restart ? "Restart…" : "Finish & Restart…") {
                        settingsMessage = nil
                        selectedStage = stage
                    }
                    .disabled(model.finishingMacUpdates.contains(host.id))
                    .help(stage.phase == .restart ? "Confirm a restart on \(host.displayName)" :
                            "Continue in Apple’s Software Update on \(host.displayName) to authorize and restart")
                } else if stage.phase == .failed {
                    if host.isLocal {
                        Button("Try Again") { Task { await model.checkMacSoftwareUpdates(on: host) } }
                    }
                    Button("Software Update…") { Task { settingsMessage = await model.openSoftwareUpdate(on: host) } }
                }
            }
            if !compact { detail(stage.detail) }
            if let settingsMessage { detail(settingsMessage) }
        }
        .controlSize(.small)
        .alert(selectedStage?.phase == .restart ? "Restart \(host.displayName)?" : "Finish updating \(host.displayName)?",
               isPresented: Binding(get: { selectedStage != nil }, set: { if !$0 { selectedStage = nil } }),
               presenting: selectedStage) { selected in
            Button("Cancel", role: .cancel) {}
            if selected.phase == .restart {
                Button("Restart", role: .destructive) {
                    Task { settingsMessage = await model.finishMacUpdate(on: host, confirmed: selected) }
                }
            } else {
                Button("Open Software Update") {
                    Task { settingsMessage = await model.finishMacUpdate(on: host, confirmed: selected) }
                }
            }
        } message: { selected in
            if selected.phase == .restart {
                Text("Save your work first. Restarting closes apps on \(host.displayName) and finishes \(selected.title).")
            } else {
                Text("\(selected.title) has downloaded. Continue in Software Update on \(host.displayName) to approve installation and restart. Apple may ask for your password.")
            }
        }
    }

    private var macOS: some View {
        let result = model.macSoftwareUpdates[host.id]
        let status = result?.status
        let updates: [String] = if case let .available(items) = status { items } else { [] }
        let summary: String = switch status {
        case .current: "System is up to date"
        case .available: availableLabel(updates.count)
        case .checking: "Checking for updates…"
        case .failed: "Update check unavailable"
        case nil: "Updates not checked yet"
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                statusLabel(summary, available: !updates.isEmpty, current: status == .current)
                Spacer(minLength: 4)
                if !updates.isEmpty {
                    Button("Install…") {
                        Task { settingsMessage = await model.openSoftwareUpdate(on: host) }
                    }
                    .help("Open Software Update on \(host.displayName) to choose and install updates")
                }
                if !compact {
                    Button("Check") {
                        settingsMessage = nil
                        Task { await model.checkMacSoftwareUpdates(on: host) }
                    }
                    .disabled(status == .checking)
                }
            }
            if !compact {
                if !updates.isEmpty { detail(updates.joined(separator: "\n")) }
                if case let .failed(reason) = status { detail(reason) }
                if status != .checking { checked(result?.checkedAt) }
            }
            if !updates.isEmpty, let settingsMessage { detail(settingsMessage) }
        }
        .controlSize(.small)
    }

    private func availableLabel(_ count: Int) -> String {
        count == 1 ? "1 system update available" : "\(count) system updates available"
    }

    private func statusLabel(_ text: String, available: Bool, current: Bool) -> some View {
        Label(text, systemImage: available ? "arrow.down.circle" : (current ? "checkmark.circle" : "clock"))
            .font(.caption.weight(.medium))
            .foregroundStyle(available ? Color.accentColor : .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func checked(_ date: Date?) -> some View {
        if let date {
            Text("Checked \(date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
