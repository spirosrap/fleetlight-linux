import Foundation
import XCTest
@testable import FleetlightCore

/// A fictional fleet as a Linux observer (Fleetlight for Linux 0.18) publishes it while it holds alerts back for five
/// minutes: problems still settling, computers retrying their connection, and brief events among the rest.
func alertHoldFeedData() throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "alert-hold-feed", withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

final class AlertHoldTests: XCTestCase {
    func fleet() throws -> MobileFeed { try FeedReader.parse(alertHoldFeedData()) }

    func host(_ id: String, in feed: MobileFeed) throws -> FleetHost { try XCTUnwrap(feed.host(id)) }

    func feed(_ top: String = "", hosts: String = "", incidents: String = "", at stamp: String = "2026-12-24T12:41:42Z") throws -> MobileFeed {
        try FeedReader.parse(Data(#"{"schemaVersion": 1, "generatedAt": "\#(stamp)", \#(top) "hosts": [\#(hosts)], "incidents": [\#(incidents)]}"#.utf8))
    }

    /// Clock times are read in Athens, so the tests do not depend on the machine's time zone.
    var athens: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Athens")!
        return calendar
    }

    func testDecodesTheNewKeys() throws {
        let feed = try fleet()
        XCTAssertEqual(feed.alertHoldSeconds, 300)
        XCTAssertEqual(feed.observer.appVersion, "0.18.0 (Linux)")
        XCTAssertEqual(feed.hosts.map(\.settling.count), [1, 2, 0, 0, 0, 0, 0])
        XCTAssertEqual(feed.hosts.map { $0.reachability != nil }, [false, false, true, true, false, false, false])

        let desk = try host("desk", in: feed)
        XCTAssertEqual(desk.settling, [SettlingProblem(title: "Disk I/O stalled tasks 36% of the last minute",
                                                       since: FeedDate.parse("2026-12-24T12:39:42Z"))])
        // Settling leaves everything else as it was: no warning, no issue, the state and health of a healthy computer.
        XCTAssertEqual(desk.state, .online)
        XCTAssertTrue(desk.warnings.isEmpty)
        XCTAssertTrue(desk.issueTypes.isEmpty)
        XCTAssertEqual(desk.health, 100)
        XCTAssertNil(desk.reachability)
        XCTAssertFalse(desk.retrying)

        let server = try host("server", in: feed)
        XCTAssertEqual(server.settling.map(\.title), ["Memory 93% used", "Scheduled job failed: Nightly backup"])
        XCTAssertEqual(server.warnings.map(\.title), ["Disk 91% full"])

        let studio = try host("studio-mac", in: feed)
        XCTAssertEqual(studio.reachability, HostReachability(state: .retrying, since: FeedDate.parse("2026-12-24T12:38:10Z"),
                                                             detail: "SSH connection unavailable"))
        XCTAssertTrue(studio.retrying)
        // The rest of a retrying computer is its last good check.
        XCTAssertEqual(studio.state, .online)
        XCTAssertEqual(studio.checkedAt, FeedDate.parse("2026-12-24T12:37:10Z"))
        XCTAssertEqual(studio.cpuPercent, 7)
        XCTAssertTrue(try host("build-box", in: feed).retrying)

        // A reachability state this app does not know is ignored.
        XCTAssertNil(try host("lab", in: feed).reachability)
        XCTAssertFalse(try host("office-mac", in: feed).retrying)

        XCTAssertEqual(feed.incidents.filter(\.isBrief).map(\.hostId), ["desk", "server", "studio-mac"])
        XCTAssertEqual(feed.incidents.filter(\.isBrief).map(\.severity), ["info", "info", "info"])
    }

    func testMissingKeysAndOddValues() throws {
        XCTAssertNil(try feed().alertHoldSeconds)
        XCTAssertEqual(try feed(#""alertHoldSeconds": 0,"#).alertHoldSeconds, 0)
        XCTAssertEqual(try feed(#""alertHoldSeconds": 180.0,"#).alertHoldSeconds, 180)
        XCTAssertNil(try feed(#""alertHoldSeconds": -60,"#).alertHoldSeconds)
        XCTAssertNil(try feed(#""alertHoldSeconds": "300","#).alertHoldSeconds)
        XCTAssertNil(try feed(#""alertHoldSeconds": null,"#).alertHoldSeconds)

        let found = try feed(hosts: """
        {"id": "a", "state": "online", "settling": [{"title": ""}, {"since": "2026-12-24T12:40:00Z"}, 5, "Disk",
                                                    {"title": " Memory 93% used ", "since": "soon"}, {"title": "Swap", "since": 7}]},
        {"id": "b", "state": "online", "settling": null, "reachability": null},
        {"id": "c", "state": "online", "settling": "Disk", "reachability": "retrying"},
        {"id": "d", "state": "online", "settling": {"title": "Disk"}, "reachability": {}},
        {"id": "e", "state": "online", "reachability": {"state": 3}},
        {"id": "f", "state": "online", "reachability": {"state": " RETRYING ", "since": "2026-12-24T12:40:40.500Z", "detail": "  "}},
        {"id": "g", "state": "attention", "reachability": {"state": "retrying"}},
        {"id": "h", "state": "offline", "usuallyOnline": true, "reachability": {"state": "retrying", "since": "2026-12-24T12:30:00Z"}},
        {"id": "i", "state": "online", "cpuPercent": 12, "settling": [], "reachability": {"state": "asleep", "detail": "Lid closed"}}
        """)
        XCTAssertEqual(found.hosts.map(\.id), ["a", "b", "c", "d", "e", "f", "g", "h", "i"])
        XCTAssertEqual(found.hosts[0].settling, [SettlingProblem(title: "Memory 93% used"), SettlingProblem(title: "Swap")])
        XCTAssertEqual(found.hosts.dropFirst().map(\.settling.count), [0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(found.hosts.map { $0.reachability != nil }, [false, false, false, false, false, true, true, true, false])
        let retrying = try XCTUnwrap(found.hosts[5].reachability)
        XCTAssertEqual(retrying.state, .retrying)
        XCTAssertNotNil(retrying.since)
        XCTAssertNil(retrying.detail)
        XCTAssertEqual(found.hosts.map(\.retrying), [false, false, false, false, false, true, true, false, false])
        // Once the hold runs out the computer is offline, whatever else the entry says.
        XCTAssertNil(found.hosts[7].retryingLine(calendar: athens))
        XCTAssertEqual(found.hosts[8].cpuPercent, 12)
        XCTAssertEqual(found.hosts[6].retryingLine(calendar: athens), "Retrying connection")
        XCTAssertEqual(found.hosts[0].watchingLine(at: found.generatedAt), "Watching: Memory 93% used · 1 more")
        XCTAssertNil(found.hosts[0].settling[0].seenFor(at: found.generatedAt))

        let events = try feed(incidents: """
        {"id": "1", "hostId": "a", "kind": "BRIEF", "severity": "warning", "title": "Odd", "startedAt": "2026-12-24T12:00:00Z"},
        {"id": "2", "hostId": "a", "kind": "brief", "title": "No severity", "startedAt": "2026-12-24T11:00:00Z"},
        {"id": "3", "hostId": "a", "kind": "attention", "severity": "warning", "title": "Disk 91% full", "startedAt": "2026-12-24T10:00:00Z"}
        """).incidents
        XCTAssertEqual(events.map(\.isBrief), [true, true, false])
        XCTAssertEqual(events.filter(EventFilter.problems.includes).map(\.id), ["3"])
    }

    func testAnOlderObserverReadsAsBefore() throws {
        // Fleetlight for Mac 5.7 sends none of the new keys.
        let feed = try FeedReader.parse(systemUpdatesFeedData())
        XCTAssertNil(feed.alertHoldSeconds)
        XCTAssertNil(feed.holdSentence)
        XCTAssertNil(feed.alertHoldLine)
        XCTAssertTrue(feed.hosts.allSatisfy { $0.settling.isEmpty && $0.reachability == nil && !$0.retrying })
        XCTAssertTrue(feed.hosts.allSatisfy { $0.watchingLine(at: feed.generatedAt) == nil && $0.retryingLine(calendar: athens) == nil })
        XCTAssertEqual(AlertPolicy.current(feed).map(\.hostId), [])
    }

    func testDurations() {
        XCTAssertEqual(Wording.span(0), "under a minute")
        XCTAssertEqual(Wording.span(59), "under a minute")
        XCTAssertEqual(Wording.span(-30), "under a minute")
        XCTAssertEqual(Wording.span(60), "1 min")
        XCTAssertEqual(Wording.span(119), "1 min")
        XCTAssertEqual(Wording.span(120), "2 min")
        XCTAssertEqual(Wording.span(900), "15 min")
        XCTAssertEqual(Wording.span(3900), "1 h 5 min")
        XCTAssertEqual(Wording.span(7200), "2 h")
    }

    func testWatchingAndRetryingLines() throws {
        let feed = try fleet()
        let at = feed.generatedAt
        XCTAssertEqual(try host("desk", in: feed).watchingLine(at: at), "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min")
        XCTAssertEqual(try host("server", in: feed).watchingLine(at: at), "Watching: Memory 93% used · for under a minute · 1 more")
        XCTAssertNil(try host("studio-mac", in: feed).watchingLine(at: at))
        XCTAssertNil(try host("lab", in: feed).watchingLine(at: at))
        // The time is the check's, so an old feed does not make a problem look older than it was.
        XCTAssertEqual(try host("desk", in: feed).watchingLine(at: at.addingTimeInterval(3600)),
                       "Watching: Disk I/O stalled tasks 36% of the last minute · for 1 h 2 min")

        XCTAssertEqual(try host("server", in: feed).settling.map { $0.seenFor(at: at) }, ["seen for under a minute", "seen for 3 min"])
        XCTAssertEqual(try host("desk", in: feed).settling.first?.seenFor(at: at), "seen for 2 min")

        XCTAssertEqual(try host("studio-mac", in: feed).retryingLine(calendar: athens), "Retrying connection · since 14:38")
        XCTAssertEqual(try host("build-box", in: feed).retryingLine(calendar: athens), "Retrying connection · since 14:40")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(try host("studio-mac", in: feed).retryingLine(calendar: utc), "Retrying connection · since 12:38")
        for id in ["desk", "server", "office-mac", "lab", "travel-laptop"] {
            XCTAssertNil(try host(id, in: feed).retryingLine(calendar: athens), id)
        }
    }

    func testHoldWording() throws {
        let feed = try fleet()
        XCTAssertEqual(feed.holdSentence, "Fleetlight alerts once a problem lasts 5 min.")
        XCTAssertEqual(feed.alertHoldLine, "Alerts wait 5 min before notifying (set in Fleetlight on Desk)")

        let right = try self.feed(#""alertHoldSeconds": 0, "observer": {"name": "Studio Mac"},"#)
        XCTAssertNil(right.holdSentence)
        XCTAssertEqual(right.alertHoldLine, "Alerts notify right away")
        let long = try self.feed(#""alertHoldSeconds": 900, "observer": {"name": "Studio Mac"},"#)
        XCTAssertEqual(long.holdSentence, "Fleetlight alerts once a problem lasts 15 min.")
        XCTAssertEqual(long.alertHoldLine, "Alerts wait 15 min before notifying (set in Fleetlight on Studio Mac)")
        XCTAssertEqual(try self.feed(#""alertHoldSeconds": 60,"#).holdSentence, "Fleetlight alerts once a problem lasts 1 min.")
    }

    func testSettlingAndRetryingNeverAlert() throws {
        let feed = try fleet()
        let problems = AlertPolicy.current(feed)
        XCTAssertEqual(problems.map(\.hostId), ["server", "build-box", "office-mac"])
        XCTAssertEqual(problems.map(\.lines), [["Disk 91% full"], ["Scheduled job failed: Nightly build"], ["Offline"]])
        let first = AlertPolicy.decide(previous: [:], feed: feed, now: feed.generatedAt)
        XCTAssertEqual(first.post.map(\.hostId), ["server", "build-box", "office-mac"])
        XCTAssertEqual(first.post.first?.lines, ["Disk 91% full"])
        XCTAssertTrue(first.cancel.isEmpty)
        XCTAssertNil(first.remember?["desk"])
        XCTAssertNil(first.remember?["studio-mac"])
        XCTAssertEqual(first.remember?["build-box"], ["scheduled job failed: nightly build"])

        // The same fleet again announces nothing: what is settling is not new, a retrying computer has not changed.
        let again = AlertPolicy.decide(previous: first.remember, feed: feed, now: feed.generatedAt.addingTimeInterval(60))
        XCTAssertTrue(again.post.isEmpty)
        XCTAssertTrue(again.cancel.isEmpty)
        XCTAssertEqual(again.remember, first.remember)
    }

    func testAProblemAlertsOnlyOnceItLasts() throws {
        let well = #"{"id": "a", "name": "A", "state": "online", "usuallyOnline": true}"#
        let settling = #"{"id": "a", "name": "A", "state": "online", "usuallyOnline": true, "settling": [{"title": "Disk 91% full", "since": "2026-12-24T12:40:00Z"}]}"#
        let lasted = #"{"id": "a", "name": "A", "state": "attention", "usuallyOnline": true, "warnings": [{"kind": "alert", "title": "Disk 91% full"}]}"#
        let retrying = #"{"id": "a", "name": "A", "state": "attention", "usuallyOnline": true, "warnings": [{"kind": "alert", "title": "Disk 91% full"}], "reachability": {"state": "retrying", "since": "2026-12-24T12:50:00Z"}}"#
        let wellRetrying = #"{"id": "a", "name": "A", "state": "online", "usuallyOnline": true, "reachability": {"state": "retrying", "since": "2026-12-24T12:50:00Z"}}"#
        let offline = #"{"id": "a", "name": "A", "state": "offline", "usuallyOnline": true}"#
        let brief = #"{"id": "a-brief-1", "hostId": "a", "hostName": "A", "kind": "brief", "severity": "info", "title": "Disk 91% full", "detail": "Cleared after 1 min, before it alerted", "startedAt": "2026-12-24T12:40:00Z"}"#
        let hold = #""alertHoldSeconds": 300,"#
        func check(_ previous: [String: Set<String>]?, _ host: String, incidents: String = "", at minutes: Int) throws -> AlertDecision {
            let stamp = ISO8601DateFormatter().string(from: FeedDate.parse("2026-12-24T12:40:00Z")!.addingTimeInterval(Double(minutes) * 60))
            let shown = try feed(hold, hosts: host, incidents: incidents, at: stamp)
            return AlertPolicy.decide(previous: previous, feed: shown, now: shown.generatedAt)
        }

        // A problem that clears before the hold runs out never alerts, and its brief event does not either.
        var decision = try check(nil, well, at: 0)
        decision = try check(decision.remember, settling, at: 1)
        XCTAssertEqual(decision, AlertDecision(remember: [:]))
        decision = try check(decision.remember, well, incidents: brief, at: 2)
        XCTAssertEqual(decision, AlertDecision(remember: [:]))

        // One that lasts alerts once, when it reaches the warnings.
        decision = try check(decision.remember, settling, at: 3)
        XCTAssertTrue(decision.post.isEmpty)
        decision = try check(decision.remember, lasted, at: 8)
        XCTAssertEqual(decision.post, [AlertNotice(hostId: "a", hostName: "A", lines: ["Disk 91% full"])])

        // Retrying from the last good check keeps the problem: no new alert, and the notification stays.
        decision = try check(decision.remember, retrying, at: 10)
        XCTAssertTrue(decision.post.isEmpty)
        XCTAssertTrue(decision.cancel.isEmpty)
        XCTAssertEqual(decision.remember?["a"], ["disk % full"])

        // A healthy computer retrying is not a problem; once the hold runs out it is offline, and that alerts.
        decision = try check([:], wellRetrying, at: 11)
        XCTAssertEqual(decision, AlertDecision(remember: [:]))
        decision = try check(decision.remember, offline, at: 15)
        XCTAssertEqual(decision.post, [AlertNotice(hostId: "a", hostName: "A", lines: ["Offline"])])
    }

    func testBriefEventsAreQuiet() throws {
        let feed = try fleet()
        let brief = feed.incidents.filter(\.isBrief)
        XCTAssertEqual(brief.count, 3)
        XCTAssertEqual(feed.incidents.filter(EventFilter.all.includes).count, feed.incidents.count)
        for filter in EventFilter.allCases where filter != .all {
            XCTAssertTrue(brief.allSatisfy { !filter.includes($0) }, filter.rawValue)
        }
        XCTAssertEqual(feed.incidents.filter(EventFilter.problems.includes).map(\.title), ["Offline", "Disk 91% full"])
        // Every day keeps its brief events, under All.
        let days = EventDays.group(feed.incidents, now: feed.generatedAt, calendar: athens)
        XCTAssertEqual(days.flatMap(\.items).filter(\.isBrief).count, 3)
    }

    func testOverviewAndWidget() throws {
        let feed = try fleet()
        XCTAssertEqual(FleetOverview.headline(feed), "3 need attention")
        // A retrying computer keeps its place: it is not offline yet.
        XCTAssertEqual(FleetOverview.ordered(feed.hosts).map(\.id),
                       ["server", "build-box", "office-mac", "travel-laptop", "desk", "studio-mac", "lab"])
        XCTAssertEqual(feed.hosts.filter(FleetFilter.issues.includes).map(\.id), ["server", "build-box", "office-mac", "travel-laptop"])

        let summary = WidgetSummary.from(feed, now: feed.generatedAt, calendar: athens)
        XCTAssertEqual(summary.title, "5/7 online")
        XCTAssertEqual(summary.headline, "3 need attention")
        XCTAssertEqual(summary.problems, ["Home Server · Disk 91% full", "Build Box · Scheduled job failed: Nightly build", "Office Mac · Offline"])
        XCTAssertEqual(summary.hosts.map(\.tone), ["good", "attention", "good", "attention", "attention", "good", "away"])
        // Brief events stay off the widget, which has no room to say they cleared.
        XCTAssertEqual(summary.latest, ["14:30 · Office Mac · Offline", "00:10 · Home Server · Disk 91% full",
                                        "Wed 23:00 · Lab · Healthy again", "Wed 22:00 · Build Box · python3 crashed"])
    }

    func testDemoFleet() throws {
        let feed = try FeedReader.parse(demoFeedData())
        XCTAssertEqual(feed.alertHoldSeconds, 300)
        XCTAssertEqual(feed.holdSentence, "Fleetlight alerts once a problem lasts 5 min.")
        XCTAssertEqual(feed.alertHoldLine, "Alerts wait 5 min before notifying (set in Fleetlight on This Computer)")
        XCTAssertEqual(feed.hosts.compactMap { $0.watchingLine(at: feed.generatedAt) },
                       ["Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min"])
        XCTAssertEqual(feed.hosts.filter(\.retrying).map(\.id), ["studio"])
        XCTAssertEqual(try host("studio", in: feed).retryingLine(calendar: athens), "Retrying connection · since 22:06")
        XCTAssertEqual(feed.incidents.filter(\.isBrief).map(\.hostId), ["lab", "studio"])
        XCTAssertEqual(FleetOverview.headline(feed), "1 needs attention")
        XCTAssertEqual(AlertPolicy.current(feed).map(\.hostId), ["server"])
        let summary = WidgetSummary.from(feed, now: feed.generatedAt, calendar: athens)
        XCTAssertEqual(summary.hosts.map(\.tone), ["good", "good", "attention", "good"])
        XCTAssertFalse(summary.latest.contains { $0.contains("stalled") || $0.contains("Briefly") })
    }
}
