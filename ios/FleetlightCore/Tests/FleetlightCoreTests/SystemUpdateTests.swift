import Foundation
import XCTest
@testable import FleetlightCore

/// A fictional fleet as a Mac observer (Fleetlight for Mac 5.7) publishes it, one computer in every system update state.
func systemUpdatesFeedData() throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "system-updates-feed", withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

final class SystemUpdateTests: XCTestCase {
    func fleet() throws -> MobileFeed { try FeedReader.parse(systemUpdatesFeedData()) }

    func update(_ host: String, in feed: MobileFeed) throws -> SystemUpdate {
        try XCTUnwrap(feed.host(host)?.systemUpdate)
    }

    func hosts(_ json: String) throws -> [FleetHost] {
        try FeedReader.parse(Data(#"{"schemaVersion": 1, "generatedAt": "2026-12-21T14:34:00Z", "hosts": [\#(json)]}"#.utf8)).hosts
    }

    func testDecodesEveryState() throws {
        let feed = try fleet()
        XCTAssertEqual(feed.hosts.count, 8)
        XCTAssertEqual(feed.hosts.map { $0.systemUpdate?.state ?? "none" },
                       ["current", "available", "available", "unknown", "available", "blocked", "restart", "none"])

        let studio = try update("studio-mac", in: feed)
        XCTAssertEqual(studio.release, "macOS 27.3")
        XCTAssertEqual(studio.summary, "Up to date")
        XCTAssertEqual(studio.detail, "macOS 27.3 · Software Update has nothing to install")
        XCTAssertEqual(studio.checkedAt, FeedDate.parse("2026-12-21T14:33:50Z"))
        XCTAssertFalse(studio.automatic)
        XCTAssertFalse(studio.restartRequired)
        XCTAssertNil(studio.count)
        XCTAssertTrue(studio.items.isEmpty)

        let desk = try update("desk", in: feed)
        XCTAssertTrue(desk.automatic)
        XCTAssertEqual(desk.installer, "Fleetlight")
        XCTAssertEqual(desk.count, 2)
        XCTAssertEqual(desk.newRelease, "Omarchy 4.7.0")
        XCTAssertTrue(desk.restartRequired)
        XCTAssertEqual(desk.summary, "Omarchy 4.7.0 ready")

        let office = try update("office-mac", in: feed)
        XCTAssertFalse(office.automatic)
        XCTAssertNil(office.installer)
        XCTAssertEqual(office.items, ["macOS Tahoe 27.3.1", "Safari"])
        XCTAssertEqual(office.summary, "macOS 27.3.1 · install it in Software Update")

        let server = try update("server", in: feed)
        XCTAssertEqual(server.summary, "Check failed")
        XCTAssertEqual(server.detail, "Package metadata refresh failed; check repository or network errors")

        XCTAssertEqual(try update("build-box", in: feed).summary, "Cannot be updated")
        XCTAssertTrue(try update("lab", in: feed).restartRequired)
        XCTAssertNil(try XCTUnwrap(feed.host("travel-laptop")).systemUpdate)
    }

    func testMacObserverHosts() throws {
        let feed = try fleet()
        let mac = try XCTUnwrap(feed.host("studio-mac"))
        XCTAssertEqual(mac.platform, "Darwin")
        XCTAssertEqual(mac.operatingSystem, "macOS 27.3")
        XCTAssertTrue(mac.isMac)
        XCTAssertFalse(mac.isLinux)
        XCTAssertTrue(FleetFilter.mac.includes(mac))
        let desk = try XCTUnwrap(feed.host("desk"))
        XCTAssertEqual(desk.operatingSystem, "Omarchy 4.6.1")
        XCTAssertTrue(desk.isLinux)
        XCTAssertFalse(desk.isMac)
        XCTAssertEqual(feed.observer.appVersion, "5.7.0 (macOS)")
    }

    func testMissingKeysAndOddValues() throws {
        let found = try hosts("""
        {"id": "a", "systemUpdate": {}},
        {"id": "b", "systemUpdate": {"state": "pending", "summary": "Something new"}},
        {"id": "c", "systemUpdate": {"state": " AVAILABLE "}},
        {"id": "d", "systemUpdate": {"state": "available", "automatic": true, "count": 3.0, "summary": "  "}},
        {"id": "e", "systemUpdate": {"state": "available", "count": 0, "release": "", "items": ["", "Safari", 4]}},
        {"id": "f", "systemUpdate": {"state": "restart"}},
        {"id": "g", "systemUpdate": {"state": "blocked"}},
        {"id": "h", "systemUpdate": {"state": "current", "checkedAt": "2026-12-21T14:33:50.125Z"}}
        """)
        XCTAssertEqual(found.map(\.id), ["a", "b", "c", "d", "e", "f", "g", "h"])
        let updates = try found.map { try XCTUnwrap($0.systemUpdate) }
        XCTAssertEqual(updates.map(\.state), ["unknown", "unknown", "available", "available", "available", "restart", "blocked", "current"])
        XCTAssertEqual(updates[0].summary, "Not checked yet")
        XCTAssertEqual(updates[1].summary, "Something new")
        XCTAssertEqual(updates[1].tone, .unknown)
        XCTAssertFalse(updates[2].automatic)
        XCTAssertEqual(updates[2].summary, "Updates waiting")
        XCTAssertEqual(updates[3].count, 3)
        XCTAssertEqual(updates[3].summary, "3 updates ready")
        XCTAssertNil(updates[4].count)
        XCTAssertNil(updates[4].release)
        XCTAssertEqual(updates[4].items, ["Safari"])
        XCTAssertEqual(updates[5].summary, "Restart to finish updating")
        XCTAssertEqual(updates[6].summary, "Cannot be updated")
        XCTAssertEqual(updates[7].summary, "Up to date")
        XCTAssertNotNil(updates[7].checkedAt)
    }

    func testAbsentOrMalformedSystemUpdateKeepsTheFeed() throws {
        let found = try hosts("""
        {"id": "plain", "platform": "Linux", "operatingSystem": "Arch Linux"},
        {"id": "null", "systemUpdate": null},
        {"id": "text", "systemUpdate": "current"},
        {"id": "number", "systemUpdate": 5},
        {"id": "list", "systemUpdate": [{"state": "current"}]},
        {"id": "odd", "cpuPercent": 12, "systemUpdate": {"state": 7, "automatic": "yes", "count": "two", "items": "Safari",
                                                         "restartRequired": "no", "summary": 3, "checkedAt": 12, "release": ["x"]}}
        """)
        XCTAssertEqual(found.map(\.id), ["plain", "null", "text", "number", "list", "odd"])
        XCTAssertEqual(found.prefix(5).map { $0.systemUpdate == nil }, [true, true, true, true, true])
        let plain = found[0]
        XCTAssertEqual(plain.systemRelease, "Arch Linux")
        XCTAssertNil(plain.systemLine)
        XCTAssertFalse(plain.needsSystemInstall)
        let odd = try XCTUnwrap(found[5].systemUpdate)
        XCTAssertEqual(odd, SystemUpdate(state: "unknown"))
        XCTAssertEqual(found[5].cpuPercent, 12)
        // A feed without any system update reads as before.
        let demo = try FeedReader.parse(demoFeedData())
        XCTAssertEqual(demo.hosts.count, 4)
    }

    func testToneLabelAndStatus() throws {
        let feed = try fleet()
        let expected: [(String, SystemUpdateTone, String, String, String?)] = [
            ("studio-mac", .current, "Up to date", "macOS 27.3 · Up to date", nil),
            ("desk", .ready, "Omarchy 4.7.0", "Omarchy 4.6.1 · Omarchy 4.7.0 ready", "Fleetlight installs it"),
            ("office-mac", .needsYou, "macOS 27.3.1", "macOS 27.3 · macOS 27.3.1 needs you", "You install it in Software Update"),
            ("server", .unknown, "Check failed", "Linux Mint 22.3 · Check failed", nil),
            ("family-imac", .ready, "macOS 27.3.1", "macOS 27.3 · macOS 27.3.1 ready", "macOS installs it"),
            ("build-box", .needsYou, "Blocked", "Ubuntu 24.04 · Cannot be updated", "Nothing can install it now"),
            ("lab", .ready, "Restart", "Arch Linux · Restart to finish", "A restart finishes it"),
        ]
        for (id, tone, label, line, installer) in expected {
            let host = try XCTUnwrap(feed.host(id))
            let update = try XCTUnwrap(host.systemUpdate)
            XCTAssertEqual(update.tone, tone, id)
            XCTAssertEqual(update.label, label, id)
            XCTAssertEqual(host.systemLine, line, id)
            XCTAssertEqual(update.installerLine(mac: host.isMac), installer, id)
            XCTAssertEqual(host.needsSystemInstall, ["desk", "office-mac", "family-imac", "build-box", "lab"].contains(id), id)
        }
        XCTAssertEqual(try update("office-mac", in: feed).note(mac: true), "You install it in Software Update")
        XCTAssertEqual(try update("build-box", in: feed).note(mac: false), "The package manager reports a modified install")
        XCTAssertEqual(try update("server", in: feed).note(mac: false), "Package metadata refresh failed; check repository or network errors")
        XCTAssertNil(try update("studio-mac", in: feed).note(mac: true))
        XCTAssertEqual(SystemUpdate(state: "blocked").note(mac: false), "Nothing can install it now")
        XCTAssertEqual(try update("office-mac", in: feed).restartLine(mac: true), "Installing it restarts the Mac")
        XCTAssertEqual(try update("desk", in: feed).restartLine(mac: false), "Restart needed")
        XCTAssertNil(try update("lab", in: feed).restartLine(mac: false))
        XCTAssertNil(try update("studio-mac", in: feed).restartLine(mac: true))
        let offline = try XCTUnwrap(feed.host("travel-laptop"))
        XCTAssertEqual(offline.systemRelease, "macOS 27.2")
        XCTAssertNil(offline.systemLine)
        XCTAssertFalse(offline.needsSystemInstall)
    }

    func testCountsAndInstallersWithoutARelease() {
        XCTAssertEqual(SystemUpdate(state: "available", automatic: true, count: 1).status, "1 update ready")
        XCTAssertEqual(SystemUpdate(state: "available", count: 1).status, "1 update needs you")
        XCTAssertEqual(SystemUpdate(state: "available", count: 4).status, "4 updates need you")
        XCTAssertEqual(SystemUpdate(state: "available").status, "Updates need you")
        XCTAssertEqual(SystemUpdate(state: "available", automatic: true).installerLine(mac: false), "Installs automatically")
        XCTAssertEqual(SystemUpdate(state: "available").installerLine(mac: false), "You install it")
        XCTAssertNil(SystemUpdate(state: "current").installerLine(mac: true))
        XCTAssertEqual(SystemUpdate(state: "current", restartRequired: true).restartLine(mac: false), "Restart needed")
        // automatic means nothing outside "available".
        XCTAssertEqual(SystemUpdate(state: "blocked", automatic: true).tone, .needsYou)
        XCTAssertEqual(SystemUpdate(state: "unknown").status, "Not checked yet")
        XCTAssertEqual(SystemUpdate(state: "unknown", summary: "Check failed").label, "Check failed")
    }

    func testFleetSummaryAndOrder() throws {
        let feed = try fleet()
        XCTAssertEqual(SystemUpdates.ordered(feed.hosts).map(\.id),
                       ["office-mac", "build-box", "lab", "desk", "family-imac", "server", "studio-mac"])
        XCTAssertEqual(SystemUpdates.headline(feed.hosts), "5 computers need a system install")
        XCTAssertEqual(SystemUpdates.breakdown(feed.hosts), "2 install themselves · 1 needs a restart · 2 need you · 1 up to date · 1 unknown")
        XCTAssertEqual(SystemUpdates.tone(feed.hosts), .needsYou)

        func only(_ ids: [String]) -> [FleetHost] { feed.hosts.filter { ids.contains($0.id) } }
        XCTAssertEqual(SystemUpdates.headline(only(["desk", "office-mac"])), "2 computers need a system install")
        XCTAssertEqual(SystemUpdates.breakdown(only(["desk", "office-mac"])), "1 installs itself · 1 needs you")
        XCTAssertEqual(SystemUpdates.headline(only(["desk", "studio-mac"])), "1 computer needs a system install")
        XCTAssertEqual(SystemUpdates.breakdown(only(["desk", "studio-mac"])), "1 installs itself · 1 up to date")
        XCTAssertEqual(SystemUpdates.tone(only(["desk", "studio-mac"])), .ready)
        XCTAssertEqual(SystemUpdates.breakdown(only(["office-mac"])), "1 needs you")

        var current = feed.hosts
        for index in current.indices where current[index].systemUpdate != nil {
            current[index].systemUpdate = SystemUpdate(release: current[index].operatingSystem, state: "current")
        }
        XCTAssertEqual(SystemUpdates.headline(current), "All computers up to date")
        XCTAssertNil(SystemUpdates.breakdown(current))
        XCTAssertEqual(SystemUpdates.tone(current), .current)
        XCTAssertEqual(SystemUpdates.headline(only(["studio-mac"])), "Up to date")

        XCTAssertEqual(SystemUpdates.headline(only(["studio-mac", "server"])), "Nothing to install")
        XCTAssertEqual(SystemUpdates.breakdown(only(["studio-mac", "server"])), "1 up to date · 1 unknown")
        XCTAssertEqual(SystemUpdates.tone(only(["studio-mac", "server"])), .unknown)
        XCTAssertEqual(SystemUpdates.headline(only(["server"])), "Not known yet")
        XCTAssertNil(SystemUpdates.breakdown(only(["server"])))

        XCTAssertNil(SystemUpdates.headline(only(["travel-laptop"])))
        XCTAssertNil(SystemUpdates.breakdown(only(["travel-laptop"])))
        XCTAssertTrue(SystemUpdates.ordered(only(["travel-laptop"])).isEmpty)
        XCTAssertEqual(SystemUpdates.tone([]), .unknown)
    }

    func testDemoFleet() throws {
        let feed = try FeedReader.parse(demoFeedData())
        XCTAssertEqual(feed.hosts.compactMap(\.systemLine),
                       ["Arch Linux · Up to date", "macOS 26.1 · macOS 26.1.1 ready", "Arch Linux · 4 updates ready", "Arch Linux · Up to date"])
        XCTAssertEqual(SystemUpdates.headline(feed.hosts), "2 computers need a system install")
        XCTAssertEqual(SystemUpdates.breakdown(feed.hosts), "2 install themselves · 2 up to date")
        XCTAssertEqual(SystemUpdates.ordered(feed.hosts).map(\.id), ["studio", "server", "local", "lab"])
    }
}
