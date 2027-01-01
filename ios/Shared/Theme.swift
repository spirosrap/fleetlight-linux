import SwiftUI
import FleetlightCore

/// The Fleetlight palette, the same as the Android app and the icon.
enum Palette {
    static let good = Color(red: 0x6C / 255, green: 0xD5 / 255, blue: 0xB0 / 255)
    static let attention = Color(red: 0xF6 / 255, green: 0xC7 / 255, blue: 0x6E / 255)
    static let away = Color(red: 0x8C / 255, green: 0xA9 / 255, blue: 0xE8 / 255)
    static let bad = Color(red: 0xF0 / 255, green: 0x8A / 255, blue: 0x7E / 255)
    static let light = Color(red: 0xEA / 255, green: 0xFF / 255, blue: 0xF6 / 255)
    static let deepTop = Color(red: 0x22 / 255, green: 0x34 / 255, blue: 0x4A / 255)
    static let deepBottom = Color(red: 0x12 / 255, green: 0x1B / 255, blue: 0x27 / 255)
    static let deep = LinearGradient(colors: [deepTop, deepBottom], startPoint: .top, endPoint: .bottom)

    static func of(_ state: HostState) -> Color {
        switch state {
        case .online: return good
        case .slow, .attention: return attention
        case .offline: return bad
        case .access: return bad.opacity(0.8)
        case .unknown: return away
        }
    }

    static func tone(_ tone: String) -> Color {
        switch tone.lowercased() {
        case "good", "ok", "current", "online", "healthy": return good
        case "attention", "warning", "ready", "stuck", "failed": return attention
        case "bad", "critical", "offline", "error": return bad
        default: return away
        }
    }

    /// A share of a resource in use: calm, then amber, then red.
    static func usage(_ percent: Double?, warn: Double = 80, bad: Double = 90) -> Color {
        guard let percent else { return away }
        return percent >= bad ? Palette.bad : percent >= warn ? attention : good
    }
}

/// One arc for each computer round a light, as in the app's icon.
struct FleetRing: View {
    var tones: [Color]
    var light: Color
    var lineWidth: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let count = max(1, tones.count)
            let sweep = 1.0 / Double(count)
            let gap = count == 1 ? 0 : min(sweep * 0.45, Double(lineWidth * 1.4) / (Double(size) * .pi))
            ZStack {
                ForEach(Array((tones.isEmpty ? [Palette.away] : tones).enumerated()), id: \.offset) { index, color in
                    Circle()
                        .trim(from: Double(index) * sweep + gap / 2, to: Double(index + 1) * sweep - gap / 2)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(lineWidth / 2)
                }
                Circle().fill(light.opacity(0.22)).frame(width: size * 0.42, height: size * 0.42)
                Circle().fill(light).frame(width: size * 0.24, height: size * 0.24)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct StatusDot: View {
    var color: Color
    var size: CGFloat = 9
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}
