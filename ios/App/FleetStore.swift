import Foundation
import Observation
import UserNotifications
import WidgetKit
import FleetlightCore

/// The fleet as the app shows it: the last good feed, where it came from, and how the last refresh went.
@MainActor
@Observable
final class FleetStore {
    private(set) var feed: MobileFeed?
    private(set) var endpoint: String?
    /// When the feed on screen arrived; a cached one keeps the time it was saved.
    private(set) var receivedAt: Date?
    private(set) var errors: [String: String] = [:]
    private(set) var refreshing = false
    private(set) var lastAttempt: Date?
    var endpoints: [String] {
        didSet { SharedStorage.endpoints = endpoints }
    }
    var alertsEnabled: Bool {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: "alertsEnabled") }
    }
    var appearance: String {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance") }
    }

    init() {
        endpoints = SharedStorage.endpoints
        alertsEnabled = UserDefaults.standard.bool(forKey: "alertsEnabled")
        appearance = UserDefaults.standard.string(forKey: "appearance") ?? "system"
        if let cached = SharedStorage.lastFeed() {
            feed = cached.feed
            receivedAt = cached.savedAt
            endpoint = SharedStorage.currentEndpoint
        }
    }

    /// Live: the feed on screen came from this session's refresh and is recent.
    var isLive: Bool {
        guard let feed, let receivedAt, let lastAttempt else { return false }
        return errors.count < endpoints.count && receivedAt >= lastAttempt.addingTimeInterval(-1)
            && Date().timeIntervalSince(feed.generatedAt) < 10 * 60
    }

    var freshness: String {
        guard let feed else { return endpoints.isEmpty ? "No feed yet" : "Waiting for the first answer" }
        let age = Wording.ago(feed.generatedAt)
        return isLive ? "Live · updated \(age)" : "Last known · updated \(age)"
    }

    func refresh() async {
        guard !endpoints.isEmpty, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let started = Date()
        let result = await FeedClient.fetch(endpoints)
        lastAttempt = started
        errors = result.errors
        guard let chosen = ObserverChoice.choose(current: endpoint, answers: result.answers) else { return }
        // A feed older than the one on screen is not progress.
        if let feed, chosen.feed.generatedAt < feed.generatedAt, chosen.endpoint == endpoint { return }
        feed = chosen.feed
        endpoint = chosen.endpoint
        receivedAt = Date()
        if let raw = result.raw[chosen.endpoint] { SharedStorage.save(raw, from: chosen.endpoint) }
        WidgetCenter.shared.reloadAllTimelines()
        if alertsEnabled { await Alerts.deliver(for: chosen.feed) }
    }

    /// Refreshes about once a minute while the app is open.
    func keepRefreshing() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(60))
        }
    }

    func setEndpoints(_ list: [String]) async {
        endpoints = Array(list.prefix(Endpoints.maximum))
        if let endpoint, !endpoints.contains(endpoint) {
            self.endpoint = nil
        }
        if endpoints.isEmpty {
            feed = nil
            receivedAt = nil
            errors = [:]
            SharedStorage.forgetFeed()
            WidgetCenter.shared.reloadAllTimelines()
        }
        await refresh()
    }

    func setAlerts(_ on: Bool) async {
        if on {
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            alertsEnabled = allowed
            if allowed {
                // The first check only records what is already wrong.
                Alerts.forget()
                if let feed { await Alerts.deliver(for: feed) }
                Alerts.scheduleBackgroundCheck()
            }
        } else {
            alertsEnabled = false
            Alerts.forget()
        }
    }
}

/// Local notifications for new problems, the same rules as the Android app: a computer is announced when it has a
/// problem it did not have before, numbers moving inside a problem do not repeat it, a computer that is often away
/// never alerts for being away, and the notification goes away once the computer is well.
enum Alerts {
    static var taskIdentifier: String { (Bundle.main.bundleIdentifier ?? "app.fleetlight.ios") + ".refresh" }
    private static let key = "rememberedProblems"

    static func forget() { UserDefaults.standard.removeObject(forKey: key) }

    private static func remembered() -> [String: Set<String>]? {
        guard let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] else { return nil }
        return stored.mapValues(Set.init)
    }

    static func deliver(for feed: MobileFeed) async {
        let decision = AlertPolicy.decide(previous: remembered(), feed: feed, now: Date())
        if let remember = decision.remember {
            UserDefaults.standard.set(remember.mapValues { Array($0).sorted() }, forKey: key)
        }
        let center = UNUserNotificationCenter.current()
        if !decision.cancel.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: decision.cancel.map { "host-" + $0 })
        }
        for notice in decision.post {
            let content = UNMutableNotificationContent()
            content.title = notice.hostName + " needs attention"
            content.body = notice.lines.joined(separator: "\n")
            content.sound = .default
            content.threadIdentifier = "fleet"
            content.userInfo = ["host": notice.hostId]
            try? await center.add(UNNotificationRequest(identifier: "host-" + notice.hostId, content: content, trigger: nil))
        }
    }

    static func scheduleBackgroundCheck() {
        BackgroundCheck.schedule()
    }
}
