import BackgroundTasks
import SwiftUI
import UserNotifications
import WidgetKit
import FleetlightCore

@main
struct FleetlightApp: App {
    @State private var store = FleetStore()
    @State private var router = Router()

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(router)
                .onAppear { NotificationDelegate.shared.router = router }
        }
        .backgroundTask(.appRefresh(Alerts.taskIdentifier)) {
            await BackgroundCheck.run()
        }
    }
}

/// Where the app is: the tab, and the computer open on the Fleet tab.
@MainActor
@Observable
final class Router {
    enum Tab: Hashable { case fleet, updates, events, settings }
    var tab: Tab = .fleet
    var fleetPath: [String] = []
    /// Addresses a `fleetlight://configure` link proposed, waiting for the user's word.
    var proposed: [URL]?

    func open(host: String) {
        tab = .fleet
        fleetPath = [host]
    }
}

struct RootView: View {
    @Environment(FleetStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            FleetView()
                .tabItem { Label("Fleet", systemImage: "circle.hexagongrid") }
                .tag(Router.Tab.fleet)
            UpdatesView()
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                .tag(Router.Tab.updates)
                .badge(updateBadge)
            EventsView()
                .tabItem { Label("Events", systemImage: "clock.arrow.circlepath") }
                .tag(Router.Tab.events)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Router.Tab.settings)
        }
        .tint(Palette.good)
        .preferredColorScheme(store.appearance == "dark" ? .dark : store.appearance == "light" ? .light : nil)
        .task(id: phase) {
            if phase == .active { await store.keepRefreshing() }
        }
        .onChange(of: phase) { _, now in
            if now == .background && store.alertsEnabled { BackgroundCheck.schedule() }
        }
        .onOpenURL { url in router.proposed = Endpoints.proposed(by: url) }
        .sheet(isPresented: Binding(get: { router.proposed != nil }, set: { if !$0 { router.proposed = nil } })) {
            ConfirmEndpointsView(addresses: router.proposed ?? [])
        }
    }

    private var updateBadge: Int {
        guard let software = store.feed?.software else { return 0 }
        return software.stuck
    }
}

/// Shows alerts while the app is open, and opens the computer when one is tapped.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationDelegate()
    @MainActor weak var router: Router?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let host = response.notification.request.content.userInfo["host"] as? String else { return }
        await MainActor.run { router?.open(host: host) }
    }
}

/// One check while the app is closed, when iOS lets it run (usually every 15 minutes or more, at iOS's choosing).
enum BackgroundCheck {
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: Alerts.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func run() async {
        schedule()
        let endpoints = SharedStorage.endpoints
        guard !endpoints.isEmpty else { return }
        let result = await FeedClient.fetch(endpoints, timeout: 20)
        guard let chosen = ObserverChoice.choose(current: SharedStorage.currentEndpoint, answers: result.answers) else { return }
        if let raw = result.raw[chosen.endpoint] { SharedStorage.save(raw, from: chosen.endpoint) }
        WidgetCenter.shared.reloadAllTimelines()
        if UserDefaults.standard.bool(forKey: "alertsEnabled") { await Alerts.deliver(for: chosen.feed) }
    }
}

struct ConfirmEndpointsView: View {
    var addresses: [URL]
    @Environment(FleetStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(addresses, id: \.self) { url in
                        Text(url.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                    }
                } header: {
                    Text("Feed addresses")
                } footer: {
                    Text("A link asks Fleetlight to read the fleet from these observers. Nothing is contacted until you add them.")
                }
            }
            .navigationTitle("Add feeds?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let merged = store.endpoints + addresses.map(\.absoluteString).filter { !store.endpoints.contains($0) }
                        Task { await store.setEndpoints(merged) }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
