import Foundation

public enum MacSoftwareUpdateStatus: Equatable, Sendable {
    case checking
    case current
    case available([String])
    case failed(String)

    public init(result: CommandResult) {
        guard !result.timedOut else {
            self = .failed("Software Update timed out")
            return
        }
        let lines = (result.stdout + "\n" + result.stderr)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard result.exitCode == 0, !result.outputTruncated else {
            self = .failed(lines.last ?? "Software Update check failed")
            return
        }
        let updates = lines.compactMap { line -> String? in
            guard line.hasPrefix("* Label:") || line.hasPrefix("- Label:") else { return nil }
            let name = line.dropFirst("* Label:".count).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        if !updates.isEmpty {
            self = .available(updates)
        } else if lines.contains("No new software available.") {
            self = .current
        } else {
            self = .failed("Software Update returned no usable result")
        }
    }

    public var recheckInterval: TimeInterval {
        switch self {
        case .checking: .infinity
        case .failed: 5 * 60
        case .available, .current: 60 * 60
        }
    }
}

extension MacSoftwareUpdateStatus {
    public var hasOffer: Bool {
        if case .available = self { return true }
        return false
    }
}
