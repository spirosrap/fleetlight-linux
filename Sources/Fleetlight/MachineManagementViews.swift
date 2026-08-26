import Foundation
import SwiftUI
import FleetlightCore

struct MachineEditorContext: Identifiable {
    let id = UUID()
    let host: FleetHost?
}

struct MachineSettingsRow: View {
    let host: FleetHost
    let snapshot: HostSnapshot
    let isVisible: Bool
    let canModify: Bool
    let onVisibilityChanged: (Bool) -> Void
    let onEdit: () -> Void
    let onTest: () -> Void
    let onAccess: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(statusColor.opacity(0.16))
                Image(systemName: host.systemImage)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(host.displayName)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Toggle("Visible", isOn: Binding(
                get: { isVisible },
                set: { value in onVisibilityChanged(value) }
            ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(isVisible ? "Shown in Fleetlight" : "Monitored but hidden")

            Menu {
                Button("Edit Machine…", action: onEdit)
                    .disabled(!canModify || host.isLocal)
                Button("Test Connection", action: onTest)
                    .disabled(!canModify)
                if !host.isLocal {
                    Button("Set Up Access…", action: onAccess)
                        .disabled(!canModify)
                }
                Divider()
                Button("Remove Machine…", role: .destructive, action: onRemove)
                    .disabled(!canModify || host.isLocal)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        if host.isLocal { return "This observer · monitored locally" }
        let route = host.routes.first?.alias ?? host.id
        var parts = [route]
        if host.supportsLinuxUpdates { parts.append("Linux updates") }
        if host.isFleetlightObserver { parts.append("observer") }
        return parts.joined(separator: " · ")
    }

    private var statusColor: Color {
        switch snapshot.state {
        case .online: .green
        case .unreachable: snapshot.pingMilliseconds == nil ? .red : .orange
        case .waking, .checking: .secondary
        }
    }
}

struct MachineEditorView: View {
    let existingHost: FleetHost?
    let existingIDs: Set<String>
    let onSave: (FleetHost) -> String?
    let onTest: (FleetHost) async -> [RouteProbeResult]
    private let initialKind: MachineKind

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var machineID: String
    @State private var kind: MachineKind
    @State private var monitorsDesktopApp: Bool
    @State private var supportsLinuxUpdates: Bool
    @State private var isFleetlightObserver: Bool
    @State private var routes: [MachineRouteDraft]
    @State private var services: Set<ServiceKind>
    @State private var isTesting = false
    @State private var testResults: [RouteProbeResult] = []
    @State private var errorMessage: String?

    init(
        existingHost: FleetHost?,
        existingIDs: Set<String>,
        onSave: @escaping (FleetHost) -> String?,
        onTest: @escaping (FleetHost) async -> [RouteProbeResult]
    ) {
        self.existingHost = existingHost
        self.existingIDs = existingIDs
        self.onSave = onSave
        self.onTest = onTest
        let inferredKind: MachineKind = if existingHost == nil {
            .linux
        } else if existingHost?.supportsLinuxUpdates == true
            || existingHost?.codexDesktopAppPlatform == .linux {
            .linux
        } else if existingHost?.codexDesktopAppPlatform == .macOS || existingHost?.isFleetlightObserver == true {
            .macOS
        } else {
            .other
        }
        initialKind = inferredKind
        _name = State(initialValue: existingHost?.displayName ?? "")
        _machineID = State(initialValue: existingHost?.id ?? "")
        _kind = State(initialValue: inferredKind)
        _monitorsDesktopApp = State(initialValue: existingHost?.supportsCodexDesktopApp ?? (inferredKind != .other))
        _supportsLinuxUpdates = State(initialValue: existingHost?.supportsLinuxUpdates ?? (inferredKind == .linux))
        _isFleetlightObserver = State(initialValue: existingHost?.isFleetlightObserver ?? false)
        _routes = State(initialValue: (existingHost?.routes ?? []).filter {
            existingHost?.isLocal == true || $0.alias != "local"
        }.map {
            MachineRouteDraft(alias: $0.alias, displayName: $0.displayName)
        }.ifEmpty([MachineRouteDraft(alias: "", displayName: "Direct")]))
        _services = State(initialValue: Set(existingHost?.services ?? []))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Machine") {
                    TextField("Name", text: $name)
                    TextField("Stable ID", text: $machineID)
                        .disabled(existingHost != nil)
                    Picker("Type", selection: $kind) {
                        ForEach(MachineKind.allCases) { kind in Text(kind.title).tag(kind) }
                    }
                    .pickerStyle(.segmented)
                    Text("The stable ID keeps history attached to this machine and cannot be changed later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Capabilities") {
                    if kind != .other {
                        Toggle("Check and update ChatGPT desktop app", isOn: $monitorsDesktopApp)
                    }
                    if kind == .macOS {
                        Toggle("This Mac runs Fleetlight as an observer", isOn: $isFleetlightObserver)
                    }
                    if kind == .linux {
                        Toggle("Check and update Linux packages", isOn: $supportsLinuxUpdates)
                    }
                }

                Section("SSH routes") {
                    ForEach($routes) { $route in
                        HStack {
                            TextField("Alias", text: $route.alias)
                                .font(.system(.body, design: .monospaced))
                            TextField("Label", text: $route.displayName)
                            Button(role: .destructive) {
                                routes.removeAll { $0.id == route.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .disabled(routes.count == 1)
                        }
                    }
                    HStack {
                        Button("Add Route") {
                            routes.append(MachineRouteDraft(alias: "", displayName: "Fallback"))
                        }
                        .disabled(routes.count >= FleetConfiguration.maximumRoutesPerHost)
                        Spacer()
                        Button(isTesting ? "Testing…" : "Test Routes") {
                            testDraft()
                        }
                        .disabled(isTesting || draftHost == nil)
                    }
                    if !testResults.isEmpty {
                        ForEach(testResults) { result in
                            Label(routeResultText(result), systemImage: result.state == .reachable ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(result.state == .reachable ? .green : .orange)
                                .lineLimit(2)
                        }
                    }
                    Text("Use aliases from ~/.ssh/config. Access Setup can create an alias and install a dedicated SSH key after saving.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Service checks") {
                    ForEach(ServiceKind.allCases) { service in
                        Toggle(service.displayName, isOn: Binding(
                            get: { services.contains(service) },
                            set: { enabled in
                                if enabled { services.insert(service) } else { services.remove(service) }
                            }
                        ))
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isTesting)
            .navigationTitle(existingHost == nil ? "Add Machine" : "Edit Machine")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(isTesting || draftHost == nil)
                }
            }
        }
        .frame(width: 520, height: 700)
        .onChange(of: kind) { _, newKind in
            if newKind != .macOS { isFleetlightObserver = false }
            if newKind == .other { monitorsDesktopApp = false }
            if newKind != .linux { supportsLinuxUpdates = false }
            resetDraftFeedback()
        }
        .onChange(of: name) { oldName, newName in
            guard existingHost == nil else { return }
            let oldID = MachineKind.stableID(from: oldName)
            guard machineID.isEmpty || machineID == oldID else { return }
            let newID = MachineKind.stableID(from: newName)
            machineID = newID
            if routes.count == 1, routes[0].alias.isEmpty || routes[0].alias == oldID {
                routes[0].alias = newID
            }
            resetDraftFeedback()
        }
        .onChange(of: machineID) { _, _ in resetDraftFeedback() }
        .onChange(of: monitorsDesktopApp) { _, _ in resetDraftFeedback() }
        .onChange(of: supportsLinuxUpdates) { _, _ in resetDraftFeedback() }
        .onChange(of: isFleetlightObserver) { _, _ in resetDraftFeedback() }
        .onChange(of: routes) { _, _ in resetDraftFeedback() }
        .onChange(of: services) { _, _ in resetDraftFeedback() }
    }

    private var draftHost: FleetHost? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedID = machineID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedName.isEmpty,
              trimmedID.range(of: #"^[a-z0-9][a-z0-9-]{0,62}$"#, options: .regularExpression) != nil,
              existingHost != nil || !existingIDs.contains(trimmedID),
              !trimmedID.hasSuffix("-"),
              !routes.isEmpty,
              routes.count <= FleetConfiguration.maximumRoutesPerHost else { return nil }
        let normalizedRoutes = routes.map {
            SSHRoute(
                alias: $0.alias.trimmingCharacters(in: .whitespacesAndNewlines),
                displayName: $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        guard normalizedRoutes.allSatisfy({ SSHAccessProvisioner.isValidAlias($0.alias) && !$0.displayName.isEmpty }),
              Set(normalizedRoutes.map { $0.alias.lowercased() }).count == normalizedRoutes.count else { return nil }

        return FleetHost(
            id: existingHost?.id ?? trimmedID,
            displayName: trimmedName,
            systemImage: kind == initialKind ? (existingHost?.systemImage ?? kind.systemImage) : kind.systemImage,
            isLocal: existingHost?.isLocal ?? false,
            isFleetlightObserver: kind == .macOS && isFleetlightObserver,
            wakeMACAddress: existingHost?.wakeMACAddress,
            wakeBroadcastAddress: existingHost?.wakeBroadcastAddress,
            supportsCodexDesktopApp: kind != .other && monitorsDesktopApp,
            codexDesktopAppPlatform: kind != .other && monitorsDesktopApp ? kind.desktopPlatform : nil,
            supportsLinuxUpdates: kind == .linux && supportsLinuxUpdates,
            services: ServiceKind.allCases.filter(services.contains),
            routes: normalizedRoutes
        )
    }

    private func save() {
        guard let host = draftHost else {
            errorMessage = "Complete the name, stable ID, and valid unique SSH aliases."
            return
        }
        if let error = onSave(host) {
            errorMessage = error
        } else {
            dismiss()
        }
    }

    private func testDraft() {
        guard let host = draftHost else { return }
        isTesting = true
        errorMessage = nil
        Task {
            let results = await onTest(host)
            await MainActor.run {
                testResults = results
                isTesting = false
            }
        }
    }

    private func routeResultText(_ result: RouteProbeResult) -> String {
        var text = "\(result.route.displayName): \(result.state == .reachable ? "Reachable" : "Not reachable")"
        if let latency = result.latencyMilliseconds { text += " · \(latency) ms" }
        if result.state != .reachable, !result.detail.isEmpty { text += " · \(result.detail)" }
        return text
    }

    private func resetDraftFeedback() {
        guard !isTesting else { return }
        testResults = []
        errorMessage = nil
    }
}

struct MachineAccessSetupView: View {
    let host: FleetHost
    let canModify: Bool
    let onVerify: () async -> [RouteProbeResult]

    @Environment(\.dismiss) private var dismiss
    @State private var hostname = ""
    @State private var username = ""
    @State private var port = "22"
    @State private var statusMessage: String?
    @State private var isVerifying = false
    @State private var isWorking = false
    @State private var showAdminConfirmation = false
    @State private var showRevokeConfirmation = false

    private var alias: String { host.routes.first?.alias ?? host.id }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    LabeledContent("SSH alias", value: alias)
                    TextField("Host name or IP", text: $hostname)
                    TextField("Remote user", text: $username)
                    TextField("Port", text: $port)
                        .frame(maxWidth: 100)
                }

                Section("Automatic SSH") {
                    Text("Fleetlight creates a dedicated key in your private ~/.ssh folder, adds an SSH alias, and opens Terminal. First-time setup may ask for a key passphrase, host fingerprint, and the remote account password. Fleetlight never stores passwords.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Set Up Automatic SSH") { setUpAutomaticSSH() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canModify || isWorking || !isDestinationValid)
                        Button(isVerifying ? "Verifying…" : "Verify Access") { verify() }
                            .disabled(!canModify || isWorking || isVerifying || !isDestinationValid)
                    }
                }

                Section("Administrator actions") {
                    Text("Linux/macOS updates and restarts require non-interactive sudo. Full administrator access is optional and must be granted separately on every observer Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Grant Full Administrator Access…", role: .destructive) { prepareAdministratorAction(revoking: false) }
                        .disabled(!canModify || isWorking || !isDestinationValid)
                    Button("Remove Fleetlight Administrator Rule…") { prepareAdministratorAction(revoking: true) }
                        .disabled(!canModify || isWorking || !isDestinationValid)
                }

                if let statusMessage {
                    Section("Status") {
                        Text(statusMessage)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Access · \(host.displayName)")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(width: 500, height: 560)
        .task { await loadResolvedConfiguration() }
        .confirmationDialog(
            "Grant full administrator access?",
            isPresented: $showAdminConfirmation,
            titleVisibility: .visible
        ) {
            Button("Grant Full Administrator Access", role: .destructive) { grantAdministratorAccess() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This installs a validated NOPASSWD sudo rule. Anyone who obtains this observer Mac’s Fleetlight private key could gain root control of \(host.displayName). Terminal will request the remote sudo password once.")
        }
        .confirmationDialog(
            "Remove the Fleetlight administrator rule?",
            isPresented: $showRevokeConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Administrator Rule", role: .destructive) { revokeAdministratorAccess() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Automatic SSH monitoring will remain available. Only Fleetlight’s full-sudo rule is removed.")
        }
    }

    private var isDestinationValid: Bool {
        SSHAccessProvisioner.isValidAlias(alias)
            && SSHAccessProvisioner.isValidHostname(hostname)
            && SSHAccessProvisioner.isValidUsername(username)
            && Int(port).map { (1...65_535).contains($0) } == true
    }

    private func loadResolvedConfiguration() async {
        guard let resolved = await SSHAccessProvisioner.resolvedConfiguration(for: alias) else { return }
        hostname = resolved.hostname
        username = resolved.username
        port = String(resolved.port)
        if resolved.isManagedByFleetlight { statusMessage = "This alias is managed by Fleetlight on this observer." }
    }

    private func setUpAutomaticSSH() {
        guard let portValue = Int(port) else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await SSHAccessProvisioner.configureAlias(
                    alias: alias,
                    hostname: hostname,
                    username: username,
                    port: portValue
                )
                try SSHAccessProvisioner.openAutomaticSSHSetup(for: alias)
                statusMessage = "Setup opened in Terminal. Complete any key, fingerprint, and password prompts, then return here to verify."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func verify() {
        isVerifying = true
        Task {
            guard await resolvedFieldsMatch() else {
                statusMessage = "The visible connection fields do not match the active SSH alias. Run Set Up Automatic SSH first."
                isVerifying = false
                return
            }
            let results = await onVerify()
            let primary = results.first { $0.route.alias == alias }
            statusMessage = primary?.state == .reachable
                ? "Automatic SSH verified on the configured route \(alias)."
                : "Automatic SSH was not verified on \(alias): \(primary?.detail ?? "no result returned")"
            isVerifying = false
        }
    }

    private func prepareAdministratorAction(revoking: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await resolvedFieldsMatch() else {
                statusMessage = "Set up the visible SSH destination before changing administrator access."
                return
            }
            let primary = await onVerify().first { $0.route.alias == alias }
            guard primary?.state == .reachable else {
                statusMessage = "Automatic SSH must verify on \(alias) before administrator access can change: \(primary?.detail ?? "no result returned")"
                return
            }
            if revoking { showRevokeConfirmation = true } else { showAdminConfirmation = true }
        }
    }

    private func resolvedFieldsMatch() async -> Bool {
        guard let resolved = await SSHAccessProvisioner.resolvedConfiguration(for: alias),
              let portValue = Int(port) else { return false }
        return resolved.hostname.caseInsensitiveCompare(hostname) == .orderedSame
            && resolved.username == username
            && resolved.port == portValue
    }

    private func grantAdministratorAccess() {
        do {
            try SSHAccessProvisioner.openFullAdministratorSetup(for: alias)
            statusMessage = "Administrator setup opened in Terminal. Fleetlight will validate the sudo rule before installing it."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func revokeAdministratorAccess() {
        do {
            try SSHAccessProvisioner.openAdministratorRevocation(for: alias)
            statusMessage = "Administrator-rule removal opened in Terminal."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

private struct MachineRouteDraft: Identifiable, Equatable {
    let id = UUID()
    var alias: String
    var displayName: String
}

private enum MachineKind: String, CaseIterable, Identifiable {
    case macOS
    case linux
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .macOS: "macOS"
        case .linux: "Linux"
        case .other: "Other"
        }
    }
    var systemImage: String {
        switch self {
        case .macOS: "desktopcomputer"
        case .linux: "desktopcomputer"
        case .other: "server.rack"
        }
    }
    var desktopPlatform: CodexDesktopAppPlatform? {
        switch self {
        case .macOS: .macOS
        case .linux: .linux
        case .other: nil
        }
    }

    static func stableID(from name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let lowered = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let mapped = lowered.unicodeScalars.map { scalar -> Character in
            let ascii = scalar.value
            return (ascii >= 48 && ascii <= 57) || (ascii >= 97 && ascii <= 122)
                ? Character(String(scalar))
                : "-"
        }
        var value = String(mapped)
        while value.contains("--") { value = value.replacingOccurrences(of: "--", with: "-") }
        return String(value.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(63))
    }
}

private extension Array {
    func ifEmpty(_ fallback: @autoclosure () -> Self) -> Self {
        isEmpty ? fallback() : self
    }
}
