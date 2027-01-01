import AppKit
import FleetlightCore
import SwiftUI

/// Run one shell command on several machines at once and read the output side by side.
struct FleetRunView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject private var store = FleetRunStore.shared
    @State private var isConfirmingRisk = false
    /// The machines listed in the risk confirmation. The command runs on these and no others,
    /// even if the default selection changes while the dialog is open.
    @State private var confirmedTargetIDs: Set<String> = []
    @State private var isSavingSnippet = false
    @State private var snippetTitle = ""
    @FocusState private var commandFocused: Bool

    private var runnable: [FleetHost] { store.runnableHosts(in: model) }
    private var targets: [FleetHost] { store.targets(in: model) }
    private var confirmedTargets: [FleetHost] { model.hosts.filter { confirmedTargetIDs.contains($0.id) } }
    private var normalizedCommand: String? { FleetCommandPolicy.normalized(store.commandText) }
    private var risk: FleetCommandRisk {
        normalizedCommand.map(FleetCommandPolicy.risk(of:)) ?? .normal
    }
    private var canRun: Bool { !store.isRunning && normalizedCommand != nil && !targets.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            DashboardPageHeader(
                title: "Fleet Run",
                subtitle: "Run one command on many machines over the same SSH routes Fleetlight monitors with"
            ) {
                EmptyView()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    composer
                    targetPicker
                    results
                }
                .padding(22)
            }
        }
        .onAppear {
            store.syncTargets(with: model)
            commandFocused = true
        }
        .onChange(of: model.hosts) { store.syncTargets(with: model) }
        // Until the user picks targets, the default follows machines coming online or dropping off.
        .onChange(of: runnable.map(\.id)) { store.syncTargets(with: model) }
        .confirmationDialog(
            "Run this on \(confirmedTargets.count) machine\(confirmedTargets.count == 1 ? "" : "s")?",
            isPresented: $isConfirmingRisk,
            titleVisibility: .visible
        ) {
            Button("Run Command", role: .destructive) { store.run(in: model, onlyHostIDs: confirmedTargetIDs) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(risk.reason ?? "") It will run on: \(confirmedTargets.map(\.displayName).joined(separator: ", ")).")
        }
        .sheet(isPresented: $isSavingSnippet) { saveSnippetSheet }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text("$")
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 1)
                TextField("Command to run, for example: uptime", text: $store.commandText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .monospaced))
                    .lineLimit(1...6)
                    .focused($commandFocused)
                    .disabled(store.isRunning)
                    .onSubmit(attemptRun)
                    .accessibilityLabel("Command")
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(commandFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.12))
            )

            if let reason = risk.reason {
                Label(reason + " You will be asked to confirm.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 10) {
                Menu {
                    Section("Built in") {
                        ForEach(FleetCommandLibrary.builtIn) { snippet in
                            Button {
                                store.commandText = snippet.command
                            } label: {
                                Label(snippet.title, systemImage: snippet.systemImage)
                            }
                        }
                    }
                    if !store.savedSnippets.isEmpty {
                        Section("Saved") {
                            ForEach(store.savedSnippets) { snippet in
                                Button {
                                    store.commandText = snippet.command
                                } label: {
                                    Label(snippet.title, systemImage: snippet.systemImage)
                                }
                            }
                        }
                        Menu("Remove Saved Snippet") {
                            ForEach(store.savedSnippets) { snippet in
                                Button(snippet.title) { store.removeSnippet(snippet) }
                            }
                        }
                    }
                } label: {
                    Label("Snippets", systemImage: "text.badge.star")
                }
                .fixedSize()

                Menu {
                    if store.history.isEmpty {
                        Text("No commands run yet")
                    } else {
                        ForEach(store.history, id: \.self) { command in
                            Button(command.count > 70 ? String(command.prefix(70)) + "…" : command) {
                                store.commandText = command
                            }
                        }
                        Divider()
                        Button("Clear History") { store.clearHistory() }
                    }
                } label: {
                    Label("History", systemImage: "clock")
                }
                .fixedSize()

                Button {
                    snippetTitle = ""
                    isSavingSnippet = true
                } label: {
                    Label("Save", systemImage: "star")
                }
                .disabled(normalizedCommand == nil)
                .help("Save this command as a snippet")

                Spacer(minLength: 8)

                Picker("Timeout", selection: $store.timeoutSeconds) {
                    Text("15 sec").tag(15.0)
                    Text("30 sec").tag(30.0)
                    Text("2 min").tag(120.0)
                    Text("10 min").tag(600.0)
                }
                .fixedSize()
                .help("Stop waiting for a machine after this long")

                if store.isRunning {
                    Button(role: .cancel) {
                        store.cancel()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                } else {
                    Button(action: attemptRun) {
                        Label(
                            targets.isEmpty ? "Run" : "Run on \(targets.count) Machine\(targets.count == 1 ? "" : "s")",
                            systemImage: "play.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canRun)
                    .help("Run the command (⌘↩)")
                }
            }
        }
        .flCard(padding: 14)
    }

    private func attemptRun() {
        guard canRun else { return }
        if risk.requiresConfirmation {
            confirmedTargetIDs = Set(targets.map(\.id))
            isConfirmingRisk = true
        } else {
            store.run(in: model)
        }
    }

    private var saveSnippetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save snippet").font(.headline)
            TextField("Name", text: $snippetTitle)
                .textFieldStyle(.roundedBorder)
            Text(store.commandText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { isSavingSnippet = false }
                Button("Save") {
                    store.saveSnippet(title: snippetTitle, command: store.commandText)
                    isSavingSnippet = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    // MARK: Targets

    private var targetPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            FLSectionHeader(
                title: "Targets",
                subtitle: "\(targets.count) of \(runnable.count) online machine\(runnable.count == 1 ? "" : "s") selected"
            ) {
                Button("All") { store.setTargets(Set(runnable.map(\.id))) }
                    .disabled(store.isRunning)
                Button("None") { store.setTargets([]) }
                    .disabled(store.isRunning)
                Button("Linux") {
                    store.setTargets(Set(runnable.filter(\.supportsLinuxUpdates).map(\.id)))
                }
                .disabled(store.isRunning || !runnable.contains(where: \.supportsLinuxUpdates))
                .help("Select the online Linux machines")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
                ForEach(model.hosts) { host in
                    targetChip(host)
                }
            }
        }
        .flCard(padding: 14)
    }

    private func targetChip(_ host: FleetHost) -> some View {
        let isOnline = model.snapshots[host.id]?.state == .online
        let isSelected = isOnline && store.selectedHostIDs.contains(host.id)
        return Button {
            store.toggleTarget(host.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Image(systemName: host.systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(host.displayName)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !isOnline {
                    Text("offline")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOnline || store.isRunning)
        .opacity(isOnline ? 1 : 0.55)
        .accessibilityLabel(host.displayName)
        .accessibilityValue(isOnline ? (isSelected ? "selected" : "not selected") : "offline")
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if let session = store.session {
            VStack(alignment: .leading, spacing: 10) {
                FLSectionHeader(
                    title: session.isRunning
                        ? "Running · \(session.finishedCount) of \(session.results.count) finished"
                        : "\(session.succeededCount) of \(session.results.count) succeeded",
                    subtitle: "$ \(session.command)"
                ) {
                    Button {
                        store.copyReport()
                        model.notice = "Fleet Run output copied"
                    } label: {
                        Label("Copy All", systemImage: "doc.on.doc")
                    }
                    .disabled(session.isRunning)
                    Button("Clear") { store.clearSession() }
                        .disabled(session.isRunning)
                }
                ForEach(session.results) { result in
                    FleetRunResultCard(result: result)
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("Pick a snippet or type a command, then run it on the selected machines.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Commands run without a terminal or keyboard input, so anything that prompts will fail instead of waiting.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        }
    }
}

private struct FleetRunResultCard: View {
    let result: FleetRunHostResult
    @State private var isExpanded = true

    private var color: Color {
        switch result.phase {
        case .running: .accentColor
        case .finished(.succeeded): .green
        case .finished(.cancelled): .secondary
        case .finished(.timedOut), .finished(.connectionFailed): .orange
        case .finished(.failed): .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse output" : "Expand output")
                Image(systemName: result.systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(result.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Text(result.routeName)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let elapsed = result.elapsedMilliseconds {
                    Text(FLFormat.duration(elapsed))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if result.phase == .running {
                    ProgressView().controlSize(.small)
                }
                Text(result.phaseLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.14), in: Capsule())
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.output, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .disabled(result.output.isEmpty)
                .help("Copy this machine's output")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if isExpanded, result.phase != .running {
                Divider()
                ScrollView([.horizontal, .vertical]) {
                    Text(result.output.isEmpty ? "(no output)" : result.output)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(result.output.isEmpty ? .tertiary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
                if result.truncated {
                    Text("Output was cut at \(FleetCommandPolicy.maximumOutputBytes / 1_024) KB")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(color.opacity(result.phase == .finished(.succeeded) ? 0.18 : 0.4))
        )
    }
}
