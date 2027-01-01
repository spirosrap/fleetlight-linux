import Foundation
import XCTest
@testable import FleetlightCore

/// The fictional fleet of Fleetlight for Linux's demo mode, as its feed.
func demoFeedData() throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "demo-feed", withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

final class FeedTests: XCTestCase {
    func demo() throws -> Data { try demoFeedData() }

    func testBackupClocksAndLegacyJobs() throws {
        let jobs = try JSONDecoder().decode([ScheduledJob].self, from: Data("""
        [
          {"id":"cloud","state":"failed","alerting":true,"backup":{"kind":"provider","status":"overdue",
           "backupAt":"2026-01-01T08:00:00Z","verifiedAt":"2026-01-01T09:00:00Z","checkedAt":"2026-01-05T08:15:00Z"}},
          {"id":"copy","state":"ok","backup":{"kind":"copy","status":"verified","backupAt":"2026-01-05T02:00:00Z",
           "verifiedAt":"2026-01-05T08:00:00Z","checkedAt":"2026-01-05T08:00:00Z"}},
          {"id":"bad","backup":{"kind":"copy","status":"verified","backupAt":"bad"}},
          {"id":"other","backup":{"kind":"future"}}, {"id":"legacy"}
        ]
        """.utf8))
        XCTAssertEqual(jobs.map { $0.backup?.label }, ["Overdue", "Verified", "Unverified", nil, nil])
        let result = try XCTUnwrap(jobs.first?.backup)
        XCTAssertTrue(jobs[0].alerting)
        XCTAssertEqual(result.backupAt, FeedDate.parse("2026-01-01T08:00:00Z"))
        XCTAssertEqual(result.verifiedAt, FeedDate.parse("2026-01-01T09:00:00Z"))
        XCTAssertEqual(result.checkedAt, FeedDate.parse("2026-01-05T08:15:00Z"))
    }

    func testReadsTheWholeDemoFeed() throws {
        let feed = try FeedReader.parse(demo())
        XCTAssertEqual(feed.hosts.map(\.name), ["This Computer", "Studio Mac", "Home Server", "Lab Workstation"])
        XCTAssertEqual(feed.observer.name, "This Computer")
        let server = try XCTUnwrap(feed.host("server"))
        XCTAssertEqual(server.state, .attention)
        XCTAssertTrue(server.isLinux)
        XCTAssertEqual(server.scheduledJobs.count, 2)
        let dump = try XCTUnwrap(server.scheduledJobs.first { $0.alerting })
        XCTAssertEqual(dump.name, "Nightly database dump")
        XCTAssertEqual(dump.failuresInARow, 3)
        XCTAssertNotNil(dump.reason)
        XCTAssertFalse(feed.agents.isEmpty)
        XCTAssertFalse(feed.sites.isEmpty)
        XCTAssertFalse(feed.incidents.isEmpty)
        XCTAssertEqual(server.availability.count, 24)
        XCTAssertTrue(try XCTUnwrap(feed.host("studio")).isMac)
        XCTAssertNotNil(try XCTUnwrap(feed.host("local")).presence)
    }

    func testUnknownAndOddFieldsDoNotBreakTheFeed() throws {
        let json = """
        {"schemaVersion": 1, "generatedAt": "2026-12-06T20:00:00.250Z", "somethingNew": {"a": 1},
         "observer": {"name": "Test"}, "summary": {"total": 2, "online": "two"},
         "hosts": [{"id": "a", "name": "A", "state": "online", "cpuPercent": 12.6, "storage": [7, {"mount": "/", "percent": 40}]},
                   {"name": "missing id"}, {"id": "b", "state": "Offline", "usuallyOnline": true}]}
        """
        let feed = try FeedReader.parse(Data(json.utf8))
        XCTAssertEqual(feed.hosts.map(\.id), ["a", "b"])
        XCTAssertEqual(feed.hosts[0].cpuPercent, 13)
        XCTAssertEqual(feed.hosts[0].storage.map(\.mount), ["/"])
        XCTAssertEqual(feed.hosts[1].state, .offline)
        XCTAssertEqual(feed.summary.online, 0)
    }

    func testRejectsOtherSchemasAndNonFeeds() {
        XCTAssertThrowsError(try FeedReader.parse(Data(#"{"schemaVersion": 2, "generatedAt": "2026-12-06T20:00:00Z"}"#.utf8))) {
            XCTAssertEqual($0 as? FeedError, .unsupportedSchema(2))
        }
        XCTAssertThrowsError(try FeedReader.parse(Data("<html>".utf8))) { XCTAssertEqual($0 as? FeedError, .unreadable) }
        XCTAssertThrowsError(try FeedReader.parse(Data(#"{"schemaVersion": 1}"#.utf8)))
    }
}

final class EndpointTests: XCTestCase {
    func testOnlyPlainHttpsAddresses() {
        XCTAssertNotNil(Endpoints.validate(" https://observer.example/fleetlight/mobile-feed.json "))
        XCTAssertNil(Endpoints.validate("http://observer.example/feed.json"))
        XCTAssertNil(Endpoints.validate("https://user:secret@observer.example/feed.json"))
        XCTAssertNil(Endpoints.validate("https://observer.example/feed.json#frag"))
        XCTAssertNil(Endpoints.validate("observer.example"))
    }

    func testConfigureLinks() throws {
        let first = "https%3A%2F%2Fone.example%2Ffeed.json", second = "https%3A%2F%2Ftwo.example%2Ffeed.json"
        let link = try XCTUnwrap(URL(string: "fleetlight://configure?endpoint=\(first)&endpoint=\(second)&endpoint=http%3A%2F%2Fbad"))
        XCTAssertEqual(Endpoints.proposed(by: link)?.map(\.absoluteString), ["https://one.example/feed.json", "https://two.example/feed.json"])
        XCTAssertNil(Endpoints.proposed(by: try XCTUnwrap(URL(string: "fleetlight://other?endpoint=\(first)"))))
    }
}

final class ObserverChoiceTests: XCTestCase {
    func feed(_ seconds: TimeInterval) throws -> MobileFeed {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_800_000_000 + seconds))
        return try FeedReader.parse(Data(#"{"schemaVersion": 1, "generatedAt": "\#(stamp)", "hosts": []}"#.utf8))
    }

    func testKeepsTheShownObserverWhileItKeepsUp() throws {
        let answers = [ObserverAnswer(endpoint: "mac", feed: try feed(0)), ObserverAnswer(endpoint: "linux", feed: try feed(100))]
        XCTAssertEqual(ObserverChoice.choose(current: "mac", answers: answers)?.endpoint, "mac")
        XCTAssertEqual(ObserverChoice.choose(current: nil, answers: answers)?.endpoint, "linux")
        let behind = [ObserverAnswer(endpoint: "mac", feed: try feed(0)), ObserverAnswer(endpoint: "linux", feed: try feed(200))]
        XCTAssertEqual(ObserverChoice.choose(current: "mac", answers: behind)?.endpoint, "linux")
        XCTAssertEqual(ObserverChoice.choose(current: "gone", answers: behind)?.endpoint, "linux")
        XCTAssertNil(ObserverChoice.choose(current: nil, answers: []))
    }
}

final class AlertTests: XCTestCase {
    func feed(_ hosts: String, at seconds: TimeInterval = 0) throws -> MobileFeed {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_800_000_000 + seconds))
        return try FeedReader.parse(Data(#"{"schemaVersion": 1, "generatedAt": "\#(stamp)", "hosts": [\#(hosts)]}"#.utf8))
    }
    let now = Date(timeIntervalSince1970: 1_800_000_060)
    let sick = #"{"id": "a", "name": "A", "state": "attention", "warnings": [{"kind": "alert", "title": "Disk 91% full"}]}"#
    let worse = #"{"id": "a", "name": "A", "state": "attention", "warnings": [{"kind": "alert", "title": "Disk 92% full"}, {"kind": "alert", "title": "Scheduled job failed: Backup"}]}"#
    let well = #"{"id": "a", "name": "A", "state": "online"}"#

    func testFirstCheckOnlyRemembers() throws {
        let decision = AlertPolicy.decide(previous: nil, feed: try feed(sick), now: now)
        XCTAssertTrue(decision.post.isEmpty)
        XCTAssertEqual(decision.remember?["a"], ["disk % full"])
    }

    func testNewProblemsAnnounceAndNumbersDoNotRepeat() throws {
        let before = AlertPolicy.decide(previous: nil, feed: try feed(sick), now: now).remember
        let same = AlertPolicy.decide(previous: before, feed: try feed(sick.replacingOccurrences(of: "91", with: "93")), now: now)
        XCTAssertTrue(same.post.isEmpty)
        let more = AlertPolicy.decide(previous: before, feed: try feed(worse), now: now)
        XCTAssertEqual(more.post.first?.lines, ["Scheduled job failed: Backup", "Disk 92% full"])
        let healed = AlertPolicy.decide(previous: more.remember, feed: try feed(well), now: now)
        XCTAssertEqual(healed.cancel, ["a"])
    }

    func testAwayComputersAndOldFeeds() throws {
        let laptop = #"{"id": "l", "name": "Laptop", "state": "offline", "usuallyOnline": false}"#
        let server = #"{"id": "s", "name": "Server", "state": "offline", "usuallyOnline": true}"#
        let decision = AlertPolicy.decide(previous: [:], feed: try feed(laptop + "," + server), now: now)
        XCTAssertEqual(decision.post.map(\.hostId), ["s"])
        let stale = AlertPolicy.decide(previous: ["x": ["y"]], feed: try feed(server, at: -3600), now: now)
        XCTAssertEqual(stale, AlertDecision(remember: ["x": ["y"]]))
        let removed = AlertPolicy.decide(previous: ["gone": ["offline"]], feed: try feed(well), now: now)
        XCTAssertEqual(removed.cancel, ["gone"])
    }
}

final class WordingTests: XCTestCase {
    func testSizesAndDurations() {
        XCTAssertEqual(Wording.bytes(512), "512 B")
        XCTAssertEqual(Wording.bytes(1536), "1.5 KB")
        XCTAssertEqual(Wording.bytes(256 * 1024 * 1024 * 1024), "256 GB")
        XCTAssertEqual(Wording.bytes(nil), "—")
        XCTAssertEqual(Wording.duration(42), "42 s")
        XCTAssertEqual(Wording.duration(3 * 3600 + 300), "3 h 5 min")
        XCTAssertEqual(Wording.duration(2 * 86400 + 4 * 3600), "2 d 4 h")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(Wording.ago(now.addingTimeInterval(-240), now: now), "4 min ago")
        XCTAssertEqual(Wording.ago(now.addingTimeInterval(300), now: now), "in 5 min")
        XCTAssertEqual(Wording.ago(nil, now: now), "never")
    }

    func testDaysAndFilters() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Athens")!
        let now = try XCTUnwrap(FeedDate.parse("2026-12-06T20:00:00Z"))
        XCTAssertEqual(Wording.dayLabel(now.addingTimeInterval(-3600), now: now, calendar: calendar), "Today")
        XCTAssertEqual(Wording.dayLabel(now.addingTimeInterval(-86400), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(Wording.dayLabel(now.addingTimeInterval(-3 * 86400), now: now, calendar: calendar), "Thursday 3 December")
        let feed = try FeedReader.parse(demoFeedData())
        let crashes = feed.incidents.filter(EventFilter.crashes.includes)
        XCTAssertFalse(crashes.isEmpty)
        XCTAssertTrue(feed.incidents.filter(EventFilter.problems.includes).allSatisfy { !$0.kind.hasPrefix("crash") })
        let days = EventDays.group(feed.incidents, now: now, calendar: calendar)
        XCTAssertEqual(days.flatMap { $0.items }.count, feed.incidents.count)
    }

    func testOverviewAndWidget() throws {
        let feed = try FeedReader.parse(demoFeedData())
        XCTAssertEqual(FleetOverview.headline(feed), "1 needs attention")
        XCTAssertEqual(FleetOverview.ordered(feed.hosts).first?.id, "server")
        XCTAssertEqual(FleetOverview.quotaLine(feed), "Codex 64% · Claude 72% left")
        XCTAssertEqual(FleetOverview.failingJobs(feed).map(\.job.name), ["Nightly database dump"])
        let summary = WidgetSummary.from(feed, now: feed.generatedAt)
        XCTAssertEqual(summary.title, "4/4 online")
        XCTAssertTrue(summary.attention)
        XCTAssertFalse(summary.outdated)
        XCTAssertEqual(summary.hosts.first { $0.name == "Home Server" }?.tone, "attention")
        let old = WidgetSummary.from(feed, now: feed.generatedAt.addingTimeInterval(3600))
        XCTAssertTrue(old.outdated && old.quota == nil && old.footer.hasPrefix("Out of date"))
        XCTAssertEqual(FleetFilter.linux.includes(try XCTUnwrap(feed.host("studio"))), false)
        XCTAssertEqual(summary.busiest?.hasPrefix("Busiest: Lab Workstation · CPU"), true)
    }

    func testWidgetBodyFitsItsRoom() throws {
        let feed = try FeedReader.parse(demoFeedData())
        var summary = WidgetSummary.from(feed, now: feed.generatedAt)
        summary.latest = ["21:00 · A · one", "20:00 · B · two"]
        summary.notes = ["1 computer has updates ready"]
        let roomy = summary.body(lines: 20, columns: 2)
        XCTAssertEqual(roomy.first, .line(summary.problems[0], kind: "problem"))
        XCTAssertEqual(roomy.filter { if case .hosts = $0 { return true } else { return false } }.count, 2)
        XCTAssertEqual(roomy.last, .line("20:00 · B · two", kind: "info"))
        // Three lines: the problem, the note, and the list of computers does not fit whole, so quota takes the last.
        XCTAssertEqual(summary.body(lines: 3, columns: 2), [.line(summary.problems[0], kind: "problem"),
                                                            .line("1 computer has updates ready", kind: "note"),
                                                            .line(try XCTUnwrap(summary.quota), kind: "info")])
        summary.quotaLow = true
        XCTAssertEqual(summary.body(lines: 3, columns: 2).last, .line(try XCTUnwrap(summary.quota), kind: "warning"))
        let odd = summary.body(lines: 20, columns: 3).compactMap { row -> [WidgetSummary.WidgetHost?]? in
            if case .hosts(let cells) = row { return cells } else { return nil }
        }
        XCTAssertEqual(odd.map(\.count), [3, 3])
        XCTAssertNil(odd[1][1])
        XCTAssertTrue(summary.body(lines: 0, columns: 2).isEmpty)
    }
}
