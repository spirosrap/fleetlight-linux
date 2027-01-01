import Foundation
import FleetlightCore

/// What the app and its widget share: the feed addresses, the observer in use and the last good feed.
/// Kept in the app group's container when there is one, otherwise in the app's own storage.
enum SharedStorage {
    static var groupIdentifier: String? {
        (Bundle.main.object(forInfoDictionaryKey: "FleetlightAppGroup") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static var defaults: UserDefaults {
        groupIdentifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    static var folder: URL {
        if let group = groupIdentifier,
           let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return shared
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    static var endpoints: [String] {
        get { defaults.stringArray(forKey: "endpoints") ?? [] }
        set { defaults.set(Array(newValue.prefix(Endpoints.maximum)), forKey: "endpoints") }
    }

    static var currentEndpoint: String? {
        get { defaults.string(forKey: "currentEndpoint") }
        set { defaults.set(newValue, forKey: "currentEndpoint") }
    }

    private static var feedFile: URL { folder.appendingPathComponent("last-feed.json") }

    /// Keeps the raw answer, so a newer app reads fields an older one did not know about.
    static func save(_ data: Data, from endpoint: String) {
        try? data.write(to: feedFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        currentEndpoint = endpoint
        defaults.set(Date().timeIntervalSince1970, forKey: "savedAt")
    }

    static func lastFeed() -> (feed: MobileFeed, savedAt: Date?)? {
        guard let data = try? Data(contentsOf: feedFile), let feed = try? FeedReader.parse(data) else { return nil }
        let saved = defaults.double(forKey: "savedAt")
        return (feed, saved > 0 ? Date(timeIntervalSince1970: saved) : nil)
    }

    static func forgetFeed() {
        try? FileManager.default.removeItem(at: feedFile)
        currentEndpoint = nil
    }
}

/// Asks every configured observer at once and keeps whichever answers.
enum FeedClient {
    struct Result {
        var answers: [ObserverAnswer] = []
        var raw: [String: Data] = [:]
        var errors: [String: String] = [:]
    }

    static func fetch(_ endpoints: [String], timeout: TimeInterval = 12) async -> Result {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 5
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return await withTaskGroup(of: (String, Data?, String?).self) { group in
            for endpoint in endpoints {
                group.addTask {
                    guard let url = Endpoints.validate(endpoint) else { return (endpoint, nil, "Not an HTTPS address") }
                    var request = URLRequest(url: url)
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    do {
                        let (data, response) = try await session.data(for: request)
                        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                            return (endpoint, nil, "The observer answered HTTP \(http.statusCode)")
                        }
                        return (endpoint, data, nil)
                    } catch let error as URLError where error.code == .timedOut {
                        return (endpoint, nil, "No answer within \(Int(timeout)) seconds")
                    } catch let error as URLError where error.code == .cannotFindHost || error.code == .dnsLookupFailed {
                        return (endpoint, nil, "The address cannot be found. Is the VPN that reaches it on?")
                    } catch {
                        return (endpoint, nil, error.localizedDescription)
                    }
                }
            }
            var result = Result()
            for await (endpoint, data, problem) in group {
                if let data {
                    do {
                        result.answers.append(ObserverAnswer(endpoint: endpoint, feed: try FeedReader.parse(data)))
                        result.raw[endpoint] = data
                    } catch {
                        result.errors[endpoint] = error.localizedDescription
                    }
                } else if let problem {
                    result.errors[endpoint] = problem
                }
            }
            return result
        }
    }
}
