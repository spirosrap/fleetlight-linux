import SwiftUI
import FleetlightCore

struct FleetView: View {
    @Environment(FleetStore.self) private var store
    @Environment(Router.self) private var router
    @State private var query = ""
    @State private var filter: FleetFilter = .all

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.fleetPath) {
            Group {
                if let feed = store.feed {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            OverviewCard(feed: feed)
                            let failing = FleetOverview.failingJobs(feed)
                            if !failing.isEmpty { FailingJobsCard(items: failing) }
                            if !feed.agents.isEmpty { AgentQuotaCard(agents: feed.agents) }
                            if !feed.sites.isEmpty { SitesCard(sites: feed.sites) }
                            Picker("Show", selection: $filter) {
                                ForEach(FleetFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            let hosts = FleetOverview.ordered(feed.hosts).filter { host in
                                filter.includes(host) && (query.isEmpty || host.name.localizedCaseInsensitiveContains(query))
                            }
                            if hosts.isEmpty {
                                Text("No computers match").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
                            }
                            ForEach(hosts) { host in
                                NavigationLink(value: host.id) { HostCard(host: host, checkedAt: feed.generatedAt) }.buttonStyle(.plain)
                            }
                            ObserverFooter(feed: feed)
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .searchable(text: $query, prompt: "Find a computer")
                } else {
                    EmptyFleetView()
                }
            }
            .refreshable { await store.refresh() }
            .navigationTitle("Fleet")
            .navigationDestination(for: String.self) { HostView(hostId: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if store.refreshing {
                        ProgressView()
                    } else {
                        Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                            .disabled(store.endpoints.isEmpty)
                            .accessibilityLabel("Check now")
                    }
                }
            }
        }
    }
}

struct OverviewCard: View {
    var feed: MobileFeed
    @Environment(FleetStore.self) private var store

    var body: some View {
        let problems = Set(AlertPolicy.current(feed).map(\.hostId))
        let (online, total) = FleetOverview.onlineCount(feed)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                FleetRing(tones: feed.hosts.map { problems.contains($0.id) ? Palette.attention : $0.state.reachable ? Palette.good : Palette.away },
                          light: problems.isEmpty ? Palette.good : Palette.attention, lineWidth: 7)
                    .frame(width: 74, height: 74)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(online)/\(total) online").font(.title2.weight(.bold)).foregroundStyle(.white)
                    Text(FleetOverview.headline(feed)).font(.headline)
                        .foregroundStyle(problems.isEmpty ? Palette.good : Palette.attention)
                    Text(store.freshness).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                SignalTile(value: problems.count, caption: "attention", color: Palette.attention)
                SignalTile(value: feed.summary.offline + feed.summary.accessIssues, caption: "offline", color: Palette.bad)
                SignalTile(value: feed.summary.updatesAvailable, caption: "updates", color: Palette.away)
                SignalTile(value: feed.summary.restartRequired, caption: "restart", color: Palette.away)
            }
        }
        .padding(16)
        .background(Palette.deep, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }
}

struct SignalTile: View {
    var value: Int
    var caption: String
    var color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.monospacedDigit().weight(.bold)).foregroundStyle(value > 0 ? color : .white.opacity(0.85))
            Text(caption).font(.caption2).foregroundStyle(.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct FailingJobsCard: View {
    var items: [(host: FleetHost, job: ScheduledJob)]
    @Environment(Router.self) private var router

    var body: some View {
        Card {
            Label(items.count == 1 ? "1 scheduled job is failing" : "\(items.count) scheduled jobs are failing",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(Palette.attention)
            ForEach(items, id: \.job.id) { item in
                Button { router.open(host: item.host.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.host.name) · \(item.job.name)").font(.subheadline.weight(.semibold))
                        if let backup = item.job.backup { BackupDetails(backup: backup) }
                        if let detail = item.job.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        if let reason = item.job.reason { Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct AgentQuotaCard: View {
    var agents: [AgentQuota]
    @State private var expanded = false

    var body: some View {
        Card {
            Button { withAnimation { expanded.toggle() } } label: {
                HStack {
                    Text("Agent quota").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            ForEach(agents) { agent in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(agent.name).font(.subheadline.weight(.semibold))
                        if let plan = agent.plan { Text(plan).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text(agent.remainingPercent.map { "\($0)% left" } ?? agent.state.capitalized)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(quotaColor(agent.remainingPercent))
                    }
                    if let percent = agent.remainingPercent {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(quotaColor(percent)).frame(width: proxy.size.width * Double(percent) / 100)
                            }
                        }
                        .frame(height: 5)
                    }
                    if expanded {
                        ForEach(agent.windows, id: \.self) { window in
                            HStack {
                                Text(window.label).font(.caption)
                                Spacer()
                                Text([window.remainingPercent.map { "\($0)% left" }, window.resetAt.map { "resets " + Wording.ago($0) }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let stale = agent.stale { Text("Last reading kept: \(stale)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func quotaColor(_ percent: Int?) -> Color {
        guard let percent else { return .secondary }
        return percent <= 10 ? Palette.bad : percent <= 20 ? Palette.attention : Palette.good
    }
}

struct SitesCard: View {
    var sites: [WatchedSite]

    var body: some View {
        Card {
            Text("Websites").font(.headline)
            ForEach(sites) { site in
                HStack(alignment: .top, spacing: 10) {
                    StatusDot(color: Palette.tone(site.state)).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.name).font(.subheadline.weight(.semibold))
                        Text(site.issues.first ?? site.detail ?? site.state.capitalized).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct HostCard: View {
    var host: FleetHost
    /// When the observer checked, for how long a problem still settling has been seen.
    var checkedAt: Date

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Palette.of(host.state)).frame(width: 4)
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: host.isMac ? "laptopcomputer" : host.isLinux ? "desktopcomputer" : "server.rack")
                        .foregroundStyle(.secondary)
                    Text(host.name).font(.headline)
                    Spacer()
                    Pill(text: Wording.state(host.state), color: Palette.of(host.state))
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let update = host.systemUpdate { SystemStatusLine(release: host.systemRelease, update: update) }
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    // Not problems yet: muted, and the computer keeps its tone.
                    if let retrying = host.retryingLine() { Text(retrying).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if let watching = host.watchingLine(at: checkedAt) {
                        Text(watching).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if host.state == .attention, let detail = host.detail {
                    Text(detail).font(.caption).foregroundStyle(Palette.attention).lineLimit(3)
                }
                if host.state.reachable {
                    HStack(spacing: 12) {
                        MiniMeter(label: "CPU", percent: host.cpuPercent)
                        MiniMeter(label: "Memory", percent: host.memoryPercent)
                        MiniMeter(label: "Disk", percent: host.diskPercent)
                    }
                }
                if host.availability.contains(where: { $0 != nil }) { AvailabilityStrip(slots: host.availability) }
            }
            .padding(12)
        }
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var subtitle: String {
        var parts: [String] = []
        // With a system update, the release has a line of its own above.
        if host.systemUpdate == nil, let system = host.operatingSystem { parts.append(system) }
        if !host.state.reachable, let checked = host.checkedAt { parts.append("checked " + Wording.ago(checked)) }
        if let temperature = host.cpuTemperatureCelsius { parts.append("\(temperature) °C") }
        if let battery = host.batteryPercent { parts.append("battery \(battery)%") }
        if let presence = host.presence?.summary { parts.append(presence) }
        if let uptime = host.uptimeSeconds, host.state.reachable { parts.append("up " + Wording.duration(Double(uptime))) }
        return parts.joined(separator: " · ")
    }
}

struct ObserverFooter: View {
    var feed: MobileFeed
    @Environment(FleetStore.self) private var store

    var body: some View {
        VStack(spacing: 2) {
            Text("From \(feed.observer.name)" + (feed.observer.appVersion.map { " · \($0)" } ?? ""))
            Text(store.freshness)
            if !store.errors.isEmpty && store.isLive {
                Text("\(store.errors.count) other observer\(store.errors.count == 1 ? "" : "s") did not answer")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}
