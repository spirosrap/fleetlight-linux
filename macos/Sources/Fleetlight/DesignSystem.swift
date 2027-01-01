import AppKit
import FleetlightCore
import SwiftUI

// Shared visual language for the menu panel and the dashboard window.

enum FLFormat {
    static func duration(_ milliseconds: Int) -> String {
        milliseconds >= 1_000
            ? String(format: "%.2f s", Double(milliseconds) / 1_000)
            : "\(milliseconds) ms"
    }

    static func duration(_ milliseconds: Double?) -> String {
        guard let milliseconds else { return "–" }
        return duration(Int(milliseconds.rounded()))
    }

    static func relative(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "never" }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds) sec ago" }
        if seconds < 3_600 { return "\(seconds / 60) min ago" }
        if seconds < 86_400 { return "\(seconds / 3_600) h ago" }
        return "\(seconds / 86_400) d ago"
    }
}

/// One status a machine can be shown in, with its colour and wording.
enum HostVisualStatus: Equatable {
    case healthy
    case attention
    case accessIssue
    case offline
    case pending

    init(snapshot: HostSnapshot, hasPerformanceWarnings: Bool) {
        switch FleetConnectionClassifier.status(for: snapshot) {
        case .pending: self = .pending
        case .offline: self = .offline
        case .accessIssue: self = .accessIssue
        case .online: self = snapshot.needsAttention || hasPerformanceWarnings ? .attention : .healthy
        }
    }

    var color: Color {
        switch self {
        case .healthy: .green
        case .attention, .accessIssue: .orange
        case .offline: .red
        case .pending: .secondary
        }
    }

    var label: String {
        switch self {
        case .healthy: "Online"
        case .attention: "Needs attention"
        case .accessIssue: "Access issue"
        case .offline: "Offline"
        case .pending: "Checking"
        }
    }
}

extension Color {
    static func usage(_ percent: Int?) -> Color {
        guard let percent else { return .secondary }
        if percent >= 90 { return .red }
        if percent >= 75 { return .orange }
        return .accentColor
    }

    static func healthScore(_ score: Int) -> Color {
        if score >= 90 { return .green }
        if score >= 60 { return .orange }
        return .red
    }
}

struct FLCard: ViewModifier {
    var padding: CGFloat = 12
    var radius: CGFloat = 12
    var tint: Color?

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill((tint ?? Color.primary).opacity(tint == nil ? 0.045 : 0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder((tint ?? Color.primary).opacity(tint == nil ? 0.07 : 0.22))
            )
    }
}

extension View {
    func flCard(padding: CGFloat = 12, radius: CGFloat = 12, tint: Color? = nil) -> some View {
        modifier(FLCard(padding: padding, radius: radius, tint: tint))
    }
}

struct FLSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension FLSectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

/// A count in a small capsule; hidden at zero.
struct FLBadge: View {
    let count: Int
    var color: Color = .orange

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1)
                .frame(minWidth: 15)
                .background(color, in: Capsule())
        }
    }
}

struct FLStatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(color.opacity(0.3), lineWidth: 3).scaleEffect(1.45))
    }
}

/// Ring with a value in the middle; used for usage, quota and health.
struct FLRing<Center: View>: View {
    let fraction: Double
    let color: Color
    var lineWidth: CGFloat = 5
    @ViewBuilder var center: () -> Center

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: fraction)
            center()
        }
    }
}

struct FLUsageRing: View {
    let label: String
    let percent: Int?
    var size: CGFloat = 46

    var body: some View {
        VStack(spacing: 4) {
            FLRing(fraction: Double(percent ?? 0) / 100, color: .usage(percent), lineWidth: size / 9) {
                Text(percent.map { "\($0)" } ?? "–")
                    .font(.system(size: size * 0.3, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .frame(width: size, height: size)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .help(percent.map { "\(label) \($0)% used" } ?? "\(label) unavailable")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(percent.map { "\($0) percent used" } ?? "unavailable")
    }
}

/// Small line of recent values. A nil breaks the line, so an outage reads as a gap.
struct FLSparkline: View {
    let values: [Double?]
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { proxy in
            let present = values.compactMap { $0 }
            if present.count >= 2, let low = present.min(), let high = present.max() {
                let span = max(high - low, max(high * 0.2, 1))
                let floor = max(0, low - span * 0.15)
                let scale = span * 1.3
                let step = proxy.size.width / CGFloat(max(values.count - 1, 1))
                let point: (Int, Double) -> CGPoint = { index, value in
                    CGPoint(
                        x: CGFloat(index) * step,
                        y: proxy.size.height * (1 - CGFloat((value - floor) / scale))
                    )
                }
                ZStack {
                    Path { path in
                        var open = false
                        var lastX: CGFloat = 0
                        for (index, value) in values.enumerated() {
                            guard let value else {
                                if open {
                                    path.addLine(to: CGPoint(x: lastX, y: proxy.size.height))
                                    path.closeSubpath()
                                    open = false
                                }
                                continue
                            }
                            let location = point(index, value)
                            if open {
                                path.addLine(to: location)
                            } else {
                                path.move(to: CGPoint(x: location.x, y: proxy.size.height))
                                path.addLine(to: location)
                                open = true
                            }
                            lastX = location.x
                        }
                        if open {
                            path.addLine(to: CGPoint(x: lastX, y: proxy.size.height))
                            path.closeSubpath()
                        }
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))

                    Path { path in
                        var open = false
                        for (index, value) in values.enumerated() {
                            guard let value else { open = false; continue }
                            let location = point(index, value)
                            if open { path.addLine(to: location) } else { path.move(to: location); open = true }
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }
            } else {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1.5)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One cell per time slice: green up, orange partly up, red down, grey no checks.
struct FLUptimeStrip: View {
    let buckets: [UptimeBucket]
    var height: CGFloat = 22
    var spacing: CGFloat = 1.5

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(buckets) { bucket in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Self.color(for: bucket.state))
                    .frame(maxWidth: .infinity)
                    .help(Self.tooltip(for: bucket))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Uptime timeline")
    }

    static func color(for state: UptimeBucketState) -> Color {
        switch state {
        case .up: .green.opacity(0.85)
        case .degraded: .orange
        case .down: .red
        case .noData: Color.primary.opacity(0.09)
        }
    }

    static func tooltip(for bucket: UptimeBucket) -> String {
        let range = "\(bucket.start.formatted(date: .abbreviated, time: .shortened)) – \(bucket.end.formatted(date: .omitted, time: .shortened))"
        guard bucket.sampleCount > 0 else { return "\(range)\nNo checks recorded" }
        return "\(range)\n\(bucket.onlineCount) of \(bucket.sampleCount) checks online"
    }
}

struct FLStatTile: View {
    let title: String
    let value: String
    var caption: String?
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let caption {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .flCard(padding: 10)
        .accessibilityElement(children: .combine)
    }
}

struct FLKeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Borderless square icon button with a hover highlight.
struct FLIconButton: View {
    let systemImage: String
    let help: String
    var tint: Color = .secondary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(
                    Color.primary.opacity(hovering ? 0.1 : 0.05),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct FLMutedBadge: View {
    let snooze: AlertSnooze

    var body: some View {
        Label(AlertSnoozePolicy.label(for: snooze, now: Date()), systemImage: "bell.slash.fill")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .help("Notifications for this machine are muted and it is left out of the menu-bar status")
    }
}

/// Blurred window material behind the dashboard sidebar.
struct FLVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// The mute submenu shared by the panel, the dashboard and the machine page.
struct AlertMuteMenuItems: View {
    @ObservedObject var model: FleetModel
    let host: FleetHost

    var body: some View {
        if let snooze = model.activeAlertSnooze(for: host.id) {
            Text(AlertSnoozePolicy.label(for: snooze, now: Date()))
            Button("Turn Alerts Back On") { model.unmuteAlerts(for: host) }
        } else {
            Menu("Mute Alerts") {
                ForEach(AlertSnoozeDuration.allCases) { duration in
                    Button(duration.displayName) { model.muteAlerts(for: host, duration: duration) }
                }
            }
        }
    }
}
