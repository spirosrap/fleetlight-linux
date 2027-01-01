import FleetlightCore
import SwiftUI

enum UptimeWindow: String, CaseIterable, Identifiable {
    case day
    case week

    var id: String { rawValue }
    var hours: Double { self == .day ? 24 : 168 }
    var buckets: Int { self == .day ? 96 : 84 }
    var label: String { self == .day ? "24 hours" : "7 days" }
    var cellLabel: String { self == .day ? "15 min per cell" : "2 h per cell" }
}

/// Availability timeline for every machine, built from the local metric history.
struct UptimeView: View {
    @ObservedObject var model: FleetModel
    @ObservedObject var navigation: DashboardNavigation
    @State private var window: UptimeWindow = .week

    private var rows: [(host: FleetHost, report: UptimeReport)] {
        model.visibleHosts.map { ($0, model.uptimeReport(for: $0.id, hours: window.hours, buckets: window.buckets)) }
    }

    var body: some View {
        let rows = rows
        let measured = rows.filter(\.report.hasData)
        let fleetAvailability = measured.isEmpty
            ? nil
            : measured.compactMap(\.report.availabilityPercent).reduce(0, +) / Double(measured.count)
        let now = model.historyReferenceTime
        let remoteRows = rows.filter { !$0.host.isLocal }
        let outages = rows.flatMap { row in
            row.report.outages.map { outage in
                let others = remoteRows.filter { $0.host.id != row.host.id }.map(\.report.outages)
                let overlapping = OutageCorrelation.overlappingMachineCount(outage, others: others, now: now)
                return (
                    host: row.host,
                    outage: outage,
                    isFleetWide: OutageCorrelation.isFleetWide(overlapping: overlapping, otherMachineCount: others.count)
                )
            }
        }
        .sorted { $0.outage.start > $1.outage.start }
        let fleetWideCount = outages.filter(\.isFleetWide).count
        let downtime = rows.reduce(0) { $0 + $1.report.totalDowntime }

        VStack(spacing: 0) {
            DashboardPageHeader(title: "Uptime", subtitle: "Availability from Fleetlight's own checks on this Mac") {
                Picker("Window", selection: $window) {
                    ForEach(UptimeWindow.allCases) { window in
                        Text(window.label).tag(window)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button {
                    model.copyUptimeReport(hours: window.hours, windowLabel: "last \(window.label)")
                } label: {
                    Label("Copy Report", systemImage: "doc.on.doc")
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                        FLStatTile(
                            title: "Fleet availability",
                            value: UptimeAnalyzer.availabilityLabel(fleetAvailability),
                            caption: "Average of \(measured.count) machine\(measured.count == 1 ? "" : "s")",
                            systemImage: "waveform.path.ecg",
                            tint: (fleetAvailability ?? 100) < 99 ? .orange : .green
                        )
                        FLStatTile(
                            title: "Outages",
                            value: "\(outages.count)",
                            caption: fleetWideCount > 0
                                ? "\(fleetWideCount) fleet-wide, likely this Mac"
                                : "2+ failed checks in a row",
                            systemImage: "wifi.slash",
                            tint: outages.isEmpty ? .secondary : .red
                        )
                        FLStatTile(
                            title: "Total downtime",
                            value: downtime > 0 ? UptimeAnalyzer.durationLabel(downtime) : "None",
                            caption: "Summed across machines",
                            systemImage: "hourglass",
                            tint: downtime > 0 ? .orange : .secondary
                        )
                        FLStatTile(
                            title: "Longest outage",
                            value: rows.compactMap(\.report.longestOutage).max().map(UptimeAnalyzer.durationLabel) ?? "None",
                            caption: "In the \(window == .day ? "last 24 hours" : "last 7 days")",
                            systemImage: "arrow.left.and.right",
                            tint: .accentColor
                        )
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        FLSectionHeader(title: "Timeline", subtitle: "\(window.cellLabel) · oldest on the left") {
                            legend
                        }
                        VStack(spacing: 10) {
                            ForEach(rows, id: \.host.id) { row in
                                UptimeHostRow(host: row.host, report: row.report) {
                                    navigation.go(.machine(row.host.id))
                                }
                            }
                        }
                    }
                    .flCard(padding: 14)

                    VStack(alignment: .leading, spacing: 8) {
                        FLSectionHeader(
                            title: "Outages",
                            subtitle: outages.isEmpty
                                ? nil
                                : "Most recent first · fleet-wide means most machines failed together, which points at this Mac's network"
                        )
                        if outages.isEmpty {
                            Label(
                                "No confirmed outages in the \(window == .day ? "last 24 hours" : "last 7 days").",
                                systemImage: "checkmark.seal.fill"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .symbolRenderingMode(.multicolor)
                        } else {
                            ForEach(Array(outages.prefix(40).enumerated()), id: \.offset) { _, entry in
                                OutageRow(
                                    outage: entry.outage,
                                    hostName: entry.host.displayName,
                                    now: now,
                                    isFleetWide: entry.isFleetWide
                                )
                            }
                        }
                    }
                    .flCard(padding: 14)

                    Text("Uptime is measured by this Mac. Time when Fleetlight was not running or the Mac was asleep shows as grey, not as downtime.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(22)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach(
                [("Up", UptimeBucketState.up), ("Partly up", .degraded), ("Down", .down), ("No checks", .noData)],
                id: \.0
            ) { entry in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(FLUptimeStrip.color(for: entry.1))
                        .frame(width: 9, height: 9)
                    Text(entry.0)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct UptimeHostRow: View {
    let host: FleetHost
    let report: UptimeReport
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: host.systemImage)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(host.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .frame(width: 140, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(host.displayName)")

            FLUptimeStrip(buckets: report.buckets, height: 22)

            VStack(alignment: .trailing, spacing: 0) {
                Text(UptimeAnalyzer.availabilityLabel(report.availabilityPercent))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(
                        !report.hasData ? Color.secondary : ((report.availabilityPercent ?? 100) < 99 ? .orange : .primary)
                    )
                Text(
                    report.outages.isEmpty
                        ? (report.blipCount > 0 ? "\(report.blipCount) blip\(report.blipCount == 1 ? "" : "s")" : "no outages")
                        : "\(report.outages.count) outage\(report.outages.count == 1 ? "" : "s")"
                )
                .font(.system(size: 10))
                .foregroundStyle(report.outages.isEmpty ? Color.secondary : .red)
            }
            .frame(width: 78, alignment: .trailing)
        }
    }
}
