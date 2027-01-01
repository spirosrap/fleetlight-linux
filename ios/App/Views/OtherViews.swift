import SwiftUI
import FleetlightCore

// MARK: - Updates

struct UpdatesView: View {
    @Environment(FleetStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack {
            Group {
                if let feed = store.feed {
                    List {
                        if let software = feed.software { summary(software) }
                        if !feed.jobs.isEmpty {
                            Section("In progress") {
                                ForEach(feed.jobs, id: \.self) { job in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(job.hostName) · \(job.name)").font(.subheadline.weight(.semibold))
                                        Text([job.phase, job.startedAt.map { "started " + Wording.ago($0) }].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        let systems = SystemUpdates.ordered(feed.hosts)
                        if !systems.isEmpty { operatingSystems(systems) }
                        if let software = feed.software {
                            groups("Not updating", software.stuckGroups, Palette.attention)
                            groups("On the way", software.readyGroups, Palette.good)
                            groups("Waiting for a publisher", software.waitingGroups, Palette.away)
                            if !software.recent.isEmpty {
                                Section("Installed lately") {
                                    ForEach(software.recent, id: \.self) { install in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(install.title).font(.subheadline)
                                            Text(([install.hosts.joined(separator: ", ")] + [install.at.map { Wording.ago($0) }].compactMap { $0 })
                                                .joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        if !feed.linuxUpdates.isEmpty {
                            Section("Linux packages") {
                                ForEach(feed.linuxUpdates) { update in
                                    HStack(alignment: .top) {
                                        StatusDot(color: update.pending || update.restartRequired ? Palette.attention : Palette.good).padding(.top, 6)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(update.hostName).font(.subheadline.weight(.semibold))
                                            Text(update.detail ?? (update.pending ? "\(update.availableCount) waiting" : "Up to date"))
                                                .font(.caption).foregroundStyle(.secondary)
                                            if update.restartRequired {
                                                Text(update.restartDetail ?? "Restart required").font(.caption).foregroundStyle(Palette.attention)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if feed.software == nil && feed.linuxUpdates.isEmpty && systems.isEmpty {
                            Text("This observer does not publish update details.").foregroundStyle(.secondary)
                        }
                    }
                    .refreshable { await store.refresh() }
                } else {
                    EmptyFleetView()
                }
            }
            .navigationTitle("Updates")
        }
    }

    private func summary(_ software: SoftwareSummary) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(software.headline).font(.headline)
                    .foregroundStyle(software.tone == "attention" ? Palette.attention : .primary)
                if let line = software.summary { Text(line).font(.callout).foregroundStyle(.secondary) }
                HStack {
                    count(software.current, "up to date", Palette.good)
                    count(software.ready, "on the way", Palette.away)
                    count(software.waiting, "waiting", .secondary)
                    count(software.stuck, "not updating", Palette.attention)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Every computer's operating system, those with something to install first.
    private func operatingSystems(_ hosts: [FleetHost]) -> some View {
        Section("Operating systems") {
            if let headline = SystemUpdates.headline(hosts) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.headline).foregroundStyle(Palette.system(SystemUpdates.tone(hosts)))
                    if let breakdown = SystemUpdates.breakdown(hosts) { Text(breakdown).font(.callout).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 2)
            }
            ForEach(hosts) { host in
                if let update = host.systemUpdate {
                    Button { router.open(host: host.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(host.name).font(.subheadline.weight(.semibold))
                            SystemStatusLine(release: host.systemRelease, update: update)
                            if let note = update.note(mac: host.isMac) {
                                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func count(_ value: Int, _ caption: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.monospacedDigit().weight(.bold)).foregroundStyle(value > 0 ? color : .secondary)
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func groups(_ title: String, _ items: [SoftwareGroup], _ color: Color) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(group.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            if let latest = group.latest { Text(latest).font(.caption.monospacedDigit()).foregroundStyle(color) }
                        }
                        if !group.hosts.isEmpty { Text(group.hosts.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        if let detail = group.reason ?? group.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

// MARK: - Events

struct EventsView: View {
    @Environment(FleetStore.self) private var store
    @Environment(Router.self) private var router
    @State private var filter: EventFilter = .all

    var body: some View {
        NavigationStack {
            Group {
                if let feed = store.feed {
                    let days = EventDays.group(feed.incidents.filter(filter.includes))
                    List {
                        Section {
                            Picker("Show", selection: $filter) {
                                ForEach(EventFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }
                        if days.isEmpty {
                            Text("Nothing here in the observer's recent history.").foregroundStyle(.secondary)
                        }
                        ForEach(days, id: \.day) { day in
                            Section(day.day) {
                                ForEach(day.items) { incident in
                                    Button { router.open(host: incident.hostId) } label: { EventRow(incident: incident, showHost: true) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .refreshable { await store.refresh() }
                } else {
                    EmptyFleetView()
                }
            }
            .navigationTitle("Events")
        }
    }
}

struct EventRow: View {
    var incident: FleetIncident
    var showHost: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 22).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(showHost ? "\(incident.hostName) · \(incident.title)" : incident.title).font(.subheadline)
                    .foregroundStyle(incident.isBrief ? .secondary : .primary)
                if let detail = incident.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer(minLength: 8)
            Text(Wording.clock(incident.startedAt)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch incident.kind.lowercased() {
        case "brief": return "bell.slash"
        case "crash", "crashed": return "xmark.octagon"
        case "install", "installed": return "arrow.down.circle"
        case "restart", "restarted": return "arrow.clockwise.circle"
        case "recovered", "online", "cleared": return "checkmark.circle"
        case "offline": return "wifi.slash"
        default: return "exclamationmark.triangle"
        }
    }

    /// A brief event, a problem that cleared before it alerted, is neither a problem nor a recovery: grey.
    private var color: Color {
        switch incident.kind.lowercased() {
        case "brief": return .secondary
        case "recovered", "online", "cleared": return Palette.good
        case "install", "installed", "restart", "restarted": return Palette.away
        default: return incident.severity.lowercased() == "info" ? Palette.away : Palette.attention
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(FleetStore.self) private var store
    @State private var draft = ""
    @State private var problem: String?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    ForEach(store.endpoints, id: \.self) { endpoint in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(endpoint).font(.callout.monospaced()).lineLimit(2).textSelection(.enabled)
                            HStack(spacing: 6) {
                                StatusDot(color: status(endpoint).1, size: 7)
                                Text(status(endpoint).0).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        var list = store.endpoints
                        list.remove(atOffsets: offsets)
                        Task { await store.setEndpoints(list) }
                    }
                    if store.endpoints.count < Endpoints.maximum {
                        TextField("https://observer.example/fleetlight/mobile-feed.json", text: $draft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.callout.monospaced())
                            .onSubmit(add)
                        Button("Add and refresh", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let problem { Text(problem).font(.caption).foregroundStyle(Palette.bad) }
                } header: {
                    Text("Feeds")
                } footer: {
                    Text("Up to four HTTPS addresses of Fleetlight observers (Fleetlight for Linux or the Mac app). The app shows one live observer and moves to another only when that one stops answering or falls more than two and a half minutes behind.")
                }

                Section {
                    Toggle("Alert me about new problems", isOn: Binding(get: { store.alertsEnabled },
                                                                         set: { on in Task { await store.setAlerts(on) } }))
                    if let hold = store.feed?.alertHoldLine {
                        Label(hold, systemImage: "hourglass").font(.callout).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Alerts")
                } footer: {
                    Text("While the app is closed iOS lets it check now and then, usually every 15 minutes or more, at its own choosing. A computer is announced when it has a problem it did not have before; a laptop that sleeps never alerts for being away; the notification goes away once the computer is well.")
                }

                Section("Appearance") {
                    Picker("Theme", selection: $store.appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                }

                Section("About") {
                    LabeledRow(title: "Version", value: appVersion)
                    if let feed = store.feed {
                        LabeledRow(title: "Observer", value: feed.observer.name + (feed.observer.appVersion.map { " · \($0)" } ?? ""))
                        LabeledRow(title: "Feed", value: "Schema \(feed.schemaVersion) · \(Wording.ago(feed.generatedAt))")
                    }
                    Link("Source code", destination: URL(string: "https://github.com/spirosrap/fleetlight/tree/main/ios")!)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func add() {
        guard let url = Endpoints.validate(draft) else {
            problem = "Use a complete HTTPS address without a user name, password or #fragment."
            return
        }
        problem = nil
        draft = ""
        guard !store.endpoints.contains(url.absoluteString) else { return }
        Task { await store.setEndpoints(store.endpoints + [url.absoluteString]) }
    }

    private func status(_ endpoint: String) -> (String, Color) {
        if let error = store.errors[endpoint] { return (error, Palette.bad) }
        if endpoint == store.endpoint { return (store.isLive ? "In use · live" : "In use · last known", store.isLive ? Palette.good : Palette.attention) }
        if store.lastAttempt != nil { return ("Answering", Palette.good) }
        return ("Not asked yet", .gray)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}
