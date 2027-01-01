import AppKit
import FleetlightCore
import SwiftUI

struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let systemImage: String
    let keywords: String
    let action: @MainActor () -> Void

    var searchText: String { "\(title) \(keywords)" }
}

/// ⌘K: jump to a machine or page, or run an action, without leaving the keyboard.
struct CommandPaletteView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    private var commands: [PaletteCommand] {
        var items: [PaletteCommand] = []

        for host in model.hosts {
            let snapshot = model.snapshots[host.id] ?? HostSnapshot()
            let status = HostVisualStatus(
                snapshot: snapshot,
                hasPerformanceWarnings: !model.performanceWarnings(for: host.id).isEmpty
            )
            items.append(PaletteCommand(
                id: "machine-\(host.id)",
                title: host.displayName,
                subtitle: "\(status.label)\(snapshot.operatingSystem.map { " · \($0)" } ?? "")",
                systemImage: host.systemImage,
                keywords: "\(host.id) machine open"
            ) { navigation.go(.machine(host.id)) })
        }

        let pages: [DashboardDestination] = [.overview, .fleetRun, .uptime, .services, .updates, .software, .jobs, .timeline, .compare, .trends, .events]
        for page in pages {
            items.append(PaletteCommand(
                id: "page-\(page.title)",
                title: "Go to \(page.title)",
                subtitle: nil,
                systemImage: page.systemImage,
                keywords: "page section view"
            ) { navigation.go(page) })
        }

        items.append(PaletteCommand(
            id: "refresh-all", title: "Refresh All Machines", subtitle: "Run every check now",
            systemImage: "arrow.clockwise", keywords: "reload probe check"
        ) {
            navigation.isPaletteVisible = false
            Task { await model.requestRefreshAll() }
        })
        items.append(PaletteCommand(
            id: "check-updates", title: "Check for Updates", subtitle: "Read-only audit; installs nothing",
            systemImage: "arrow.down.circle", keywords: "codex linux packages audit"
        ) {
            navigation.go(.updates)
            Task { await model.checkAllUpdatesNow() }
        })
        items.append(PaletteCommand(
            id: "copy-diagnosis", title: "Copy Full Fleet Diagnosis", subtitle: nil,
            systemImage: "doc.on.doc", keywords: "report clipboard"
        ) {
            navigation.isPaletteVisible = false
            model.copyReport()
        })
        items.append(PaletteCommand(
            id: "copy-uptime", title: "Copy 7-Day Uptime Report", subtitle: nil,
            systemImage: "waveform.path.ecg", keywords: "availability sla clipboard"
        ) {
            navigation.isPaletteVisible = false
            model.copyUptimeReport(hours: 168, windowLabel: "last 7 days")
        })
        items.append(PaletteCommand(
            id: "settings", title: "Open Settings", subtitle: nil,
            systemImage: "gearshape", keywords: "preferences machines thresholds"
        ) {
            navigation.isPaletteVisible = false
            SettingsWindowPresenter.shared.present(model: model)
        })
        items.append(PaletteCommand(
            id: "export-csv", title: "Export History as CSV…", subtitle: nil,
            systemImage: "square.and.arrow.up", keywords: "metrics data"
        ) {
            navigation.isPaletteVisible = false
            model.exportHistoryCSV()
        })
        items.append(PaletteCommand(
            id: "activity-log", title: "Open Activity Log", subtitle: nil,
            systemImage: "list.bullet.rectangle", keywords: "jsonl audit"
        ) {
            navigation.isPaletteVisible = false
            model.openActivityLog()
        })

        for snippet in FleetRunStore.shared.allSnippets {
            items.append(PaletteCommand(
                id: "snippet-\(snippet.id)",
                title: "Run: \(snippet.title)",
                subtitle: snippet.command,
                systemImage: snippet.systemImage,
                keywords: "fleet run command snippet"
            ) {
                FleetRunStore.shared.prepare(command: snippet.command)
                navigation.go(.fleetRun)
            })
        }

        for host in model.hosts {
            let online = model.snapshots[host.id]?.state == .online
            if online, !host.isLocal {
                items.append(PaletteCommand(
                    id: "ssh-\(host.id)", title: "Open SSH to \(host.displayName)", subtitle: nil,
                    systemImage: "terminal", keywords: "\(host.id) shell connect"
                ) {
                    navigation.isPaletteVisible = false
                    model.openSSH(host)
                })
            }
            if model.activeAlertSnooze(for: host.id) != nil {
                items.append(PaletteCommand(
                    id: "unmute-\(host.id)", title: "Turn Alerts Back On for \(host.displayName)", subtitle: nil,
                    systemImage: "bell", keywords: "\(host.id) unmute notifications"
                ) {
                    navigation.isPaletteVisible = false
                    model.unmuteAlerts(for: host)
                })
            } else {
                items.append(PaletteCommand(
                    id: "mute-\(host.id)", title: "Mute Alerts for \(host.displayName) for 1 Hour", subtitle: nil,
                    systemImage: "bell.slash", keywords: "\(host.id) snooze maintenance notifications"
                ) {
                    navigation.isPaletteVisible = false
                    model.muteAlerts(for: host, duration: .oneHour)
                })
            }
        }
        return items
    }

    private var results: [PaletteCommand] {
        Array(FuzzyMatcher.ranked(commands, query: query, text: \.searchText).prefix(60))
    }

    var body: some View {
        let results = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture { navigation.isPaletteVisible = false }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search machines, pages and actions", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .focused($searchFocused)
                        .onSubmit { run(results, at: selectedIndex) }
                        .onKeyPress(.downArrow) {
                            selectedIndex = min(selectedIndex + 1, max(results.count - 1, 0))
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            selectedIndex = max(selectedIndex - 1, 0)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            navigation.isPaletteVisible = false
                            return .handled
                        }
                    FLKeyCap(text: "esc")
                }
                .padding(14)

                Divider()

                if results.isEmpty {
                    Text("No matches for “\(query)”")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { index, command in
                                    PaletteRow(command: command, isSelected: index == selectedIndex) {
                                        run(results, at: index)
                                    }
                                    .id(command.id)
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 380)
                        .onChange(of: selectedIndex) {
                            guard results.indices.contains(selectedIndex) else { return }
                            proxy.scrollTo(results[selectedIndex].id)
                        }
                    }
                }

                Divider()
                HStack(spacing: 10) {
                    FLKeyCap(text: "↑↓")
                    Text("to move")
                    FLKeyCap(text: "↩")
                    Text("to open")
                    Spacer()
                    Text("\(results.count) result\(results.count == 1 ? "" : "s")")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            .frame(width: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12))
            )
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.top, 90)
        }
        .onAppear {
            query = ""
            selectedIndex = 0
            searchFocused = true
        }
        .onChange(of: query) { selectedIndex = 0 }
        .onExitCommand { navigation.isPaletteVisible = false }
    }

    private func run(_ results: [PaletteCommand], at index: Int) {
        guard results.indices.contains(index) else { return }
        results[index].action()
    }
}

private struct PaletteRow: View {
    let command: PaletteCommand
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: command.systemImage)
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? Color.white : .secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(command.title)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? Color.white : .primary)
                        .lineLimit(1)
                    if let subtitle = command.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(hovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
