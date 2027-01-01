import SwiftUI
import WidgetKit
import FleetlightCore

struct FleetEntry: TimelineEntry {
    let date: Date
    let summary: WidgetSummary
}

/// Asks the observers itself when iOS refreshes the widget, and falls back on the app's last good feed.
struct FleetProvider: TimelineProvider {
    func placeholder(in context: Context) -> FleetEntry { FleetEntry(date: Date(), summary: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (FleetEntry) -> Void) {
        if context.isPreview {
            completion(FleetEntry(date: Date(), summary: .sample))
        } else {
            completion(FleetEntry(date: Date(), summary: SharedStorage.lastFeed().map { WidgetSummary.from($0.feed) } ?? .empty))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FleetEntry>) -> Void) {
        Task {
            let entry = FleetEntry(date: Date(), summary: await Self.current())
            // Redrawn after a quarter of an hour, and whenever the app has a newer feed.
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
        }
    }

    static func current() async -> WidgetSummary {
        let endpoints = SharedStorage.endpoints
        if !endpoints.isEmpty {
            let result = await FeedClient.fetch(endpoints, timeout: 8)
            if let chosen = ObserverChoice.choose(current: SharedStorage.currentEndpoint, answers: result.answers) {
                if let saved = SharedStorage.lastFeed()?.feed, saved.generatedAt > chosen.feed.generatedAt {
                    return WidgetSummary.from(saved)
                }
                if let raw = result.raw[chosen.endpoint] { SharedStorage.save(raw, from: chosen.endpoint) }
                return WidgetSummary.from(chosen.feed)
            }
        }
        return SharedStorage.lastFeed().map { WidgetSummary.from($0.feed) } ?? .empty
    }
}

struct FleetWidgetView: View {
    var entry: FleetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text("\(entry.summary.title) · \(entry.summary.headline)")
        default: home
        }
    }

    private var summary: WidgetSummary { entry.summary }

    private var headlineColor: Color {
        summary.outdated ? .secondary : summary.attention ? Palette.attention : Palette.good
    }

    private var home: some View {
        GeometryReader { proxy in
            let lines = Self.linesThatFit(height: proxy.size.height, family: family)
            let columns = proxy.size.width < 190 ? 1 : proxy.size.width < 350 ? 2 : 3
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    FleetRing(tones: ringTones, light: summary.outdated ? Palette.away : summary.attention ? Palette.attention : Palette.good,
                              lineWidth: 4.5)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(summary.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(summary.headline).font(.caption.weight(.semibold)).foregroundStyle(headlineColor).lineLimit(1)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(summary.body(lines: lines, columns: columns).enumerated()), id: \.offset) { _, row in
                        rowView(row)
                    }
                }
                Spacer(minLength: 0)
                if family != .systemSmall || proxy.size.height > 150 {
                    Text(summary.footer).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder private func rowView(_ row: WidgetRow) -> some View {
        switch row {
        case .line(let text, let kind):
            Text(text)
                .font(.caption2)
                .foregroundStyle(kind == "warning" ? Palette.attention : kind == "info" ? .secondary : .primary)
                .lineLimit(1)
        case .hosts(let cells):
            HStack(spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, host in
                    HStack(spacing: 4) {
                        if let host {
                            StatusDot(color: summary.outdated ? Palette.away : Palette.tone(host.tone == "away" ? "other" : host.tone), size: 6)
                            Text(host.name).font(.caption2).lineLimit(1)
                                .foregroundStyle(summary.outdated || host.tone == "away" ? .secondary : .primary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var ringTones: [Color] {
        summary.hosts.map { host in
            summary.outdated ? Palette.away : host.tone == "attention" ? Palette.attention : host.tone == "good" ? Palette.good : Palette.away
        }
    }

    /// Body rows that fit under the heading and above the footer.
    static func linesThatFit(height: CGFloat, family: WidgetFamily) -> Int {
        let heading: CGFloat = 44, footer: CGFloat = family == .systemSmall && height <= 150 ? 0 : 16, line: CGFloat = 15
        return max(0, Int((height - heading - footer - 8) / line))
    }

    private var circular: some View {
        let parts = summary.title.split(separator: " ").first?.split(separator: "/").compactMap { Double($0) } ?? []
        return Gauge(value: parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : 0) {
            Image(systemName: "circle.hexagongrid")
        } currentValueLabel: {
            Text(parts.count == 2 ? "\(Int(parts[0]))" : "–")
        }
        .gaugeStyle(.accessoryCircular)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(summary.title).font(.headline).widgetAccentable()
            Text(summary.headline).font(.caption)
            if let first = summary.problems.first ?? summary.latest.first { Text(first).font(.caption2).lineLimit(1) }
        }
    }
}

struct FleetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FleetWidget", provider: FleetProvider()) { entry in
            FleetWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
                .widgetURL(URL(string: "fleetlight://fleet"))
        }
        .configurationDisplayName("Fleet")
        .description("How many computers are online, which need attention, and with more room every computer by name, agent quota and the latest events.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private struct WidgetBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .dark { Palette.deep } else { Color(uiColor: .systemBackground) }
    }
}

@main
struct FleetWidgets: WidgetBundle {
    var body: some Widget { FleetWidget() }
}

extension WidgetSummary {
    /// The picker's preview: a fictional fleet.
    static let sample = WidgetSummary(
        title: "4/4 online", headline: "1 needs attention", attention: true, outdated: false,
        problems: ["Home Server · Scheduled job failed: Nightly database dump"], notes: ["1 computer has updates ready"],
        hosts: [.init(name: "This Computer", tone: "good"), .init(name: "Studio Mac", tone: "good"),
                .init(name: "Home Server", tone: "attention"), .init(name: "Lab Workstation", tone: "good")],
        quota: "Codex 64% · Claude 72% left", quotaLow: false, busiest: "Busiest: Lab Workstation · CPU 64% · 68 °C",
        latest: ["21:40 · Home Server · Nightly database dump failed"], footer: "Updated 21:42 · This Computer")
}
