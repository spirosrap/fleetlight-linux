import SwiftUI
import FleetlightCore

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct Pill: View {
    var text: String
    var color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: Capsule())
    }
}

/// A labelled bar for a share of something in use.
struct MeterBar: View {
    var label: String
    var percent: Double?
    var detail: String?
    var warn: Double = 80
    var bad: Double = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "—").font(.subheadline.monospacedDigit().weight(.semibold))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Palette.usage(percent, warn: warn, bad: bad))
                        .frame(width: proxy.size.width * min(1, max(0, (percent ?? 0) / 100)))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small bar with its value, for computer cards.
struct MiniMeter: View {
    var label: String
    var percent: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(percent.map { "\($0)%" } ?? "—").font(.caption.monospacedDigit().weight(.semibold))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Palette.usage(percent.map(Double.init)))
                        .frame(width: proxy.size.width * min(1, max(0, Double(percent ?? 0) / 100)))
                }
            }
            .frame(height: 4)
        }
    }
}

/// Reachability over the last day, one slot per hour.
struct AvailabilityStrip: View {
    var slots: [Double?]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(slots.enumerated()), id: \.offset) { _, share in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color(share))
                    .frame(height: 8)
            }
        }
        .accessibilityLabel(label)
    }

    private func color(_ share: Double?) -> Color {
        guard let share else { return .gray.opacity(0.25) }
        return share >= 0.99 ? Palette.good : share >= 0.5 ? Palette.attention : Palette.bad
    }

    private var label: String {
        let known = slots.compactMap { $0 }
        guard !known.isEmpty else { return "No checks in the last day" }
        let share = known.reduce(0, +) / Double(known.count)
        return "Reachable \(Int((share * 100).rounded()))% of the last day"
    }
}

extension Palette {
    /// A system update's tone: green when up to date, blue while on its way, amber when it needs someone, grey otherwise.
    static func system(_ tone: SystemUpdateTone) -> Color {
        switch tone {
        case .current: return good
        case .ready: return away
        case .needsYou: return attention
        case .unknown: return .secondary
        }
    }
}

/// A computer's operating system and its update state, with a dot in the state's tone: "macOS 27.3 · Up to date".
struct SystemStatusLine: View {
    var release: String?
    var update: SystemUpdate

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(color: Palette.system(update.tone), size: 7)
            if let release { Text(release + " ·").foregroundStyle(.secondary) }
            Text(update.status).foregroundStyle(Palette.system(update.tone)).layoutPriority(1)
        }
        .font(.caption)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct LabeledRow: View {
    var title: String
    var value: String
    var systemImage: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22)
            }
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

struct EmptyFleetView: View {
    @Environment(FleetStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        ContentUnavailableView {
            Label(store.endpoints.isEmpty ? "No feed yet" : "Waiting for the fleet", systemImage: "circle.hexagongrid")
        } description: {
            if store.endpoints.isEmpty {
                Text("Add the HTTPS address of a Fleetlight observer's phone feed, for example Fleetlight for Linux's mobile-feed.json behind Tailscale.")
            } else if let problem = store.errors.values.first {
                Text(problem)
            } else {
                Text("Asking the observers…")
            }
        } actions: {
            if store.endpoints.isEmpty {
                Button("Add a feed") { router.tab = .settings }.buttonStyle(.borderedProminent)
            } else {
                Button("Try again") { Task { await store.refresh() } }
            }
        }
    }
}
