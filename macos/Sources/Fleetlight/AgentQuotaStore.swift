import Foundation
import FleetlightCore

/// Reads the remaining Codex, Grok, Claude and Google AI subscription quota from this Mac's own sign-ins,
/// the way fleetlight-linux does on the laptop. Codex is asked through `codex app-server`; Claude through the
/// OAuth token Claude Code keeps in the login keychain; Grok through the sign-in Grok Build keeps in
/// `~/.grok/auth.json`; Google AI through the Antigravity CLI (`agy`). Where this Mac has no working sign-in,
/// the card can show what another Fleetlight read (the Linux app's phone feed), marked with where it came from.
/// Fleetlight writes nothing; an expired Grok sign-in is renewed by Grok itself.
@MainActor
final class AgentQuotaStore: ObservableObject {
    static let shared = AgentQuotaStore()

    /// The cards to show: this Mac's readings merged with borrowed ones, in the Linux app's order.
    @Published private(set) var quotas: [AgentQuota] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastCheckedAt: Date?
    /// The other Fleetlight's name and when its feed was last read, for Settings.
    @Published private(set) var borrowedSource: String?
    @Published private(set) var borrowedReadAt: Date?
    @Published private(set) var borrowedFailure: String?
    /// The Software page and automatic-update state of the Fleetlight whose feed is read, which runs the updates.
    @Published private(set) var companionSoftware: CompanionSoftware?
    /// That Fleetlight's package and ChatGPT readings for its Linux computers, shown instead of checking them here.
    @Published private(set) var companionLinux: CompanionLinuxStatus?

    @Published var hiddenIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(hiddenIDs).sorted(), forKey: Self.hiddenKey)
            publish()
        }
    }
    /// Day of the month the Claude plan bills (1–31), or 0 to use the estimate from Claude's profile.
    @Published var claudeBillingDay: Int {
        didSet {
            UserDefaults.standard.set(claudeBillingDay, forKey: Self.claudeBillingDayKey)
            publish()
        }
    }
    /// Day of the month the Google AI plan bills (1–31), or 0 when not set: Google reports no renewal date.
    @Published var googleBillingDay: Int {
        didSet {
            UserDefaults.standard.set(googleBillingDay, forKey: Self.googleBillingDayKey)
            publish()
        }
    }
    /// Another Fleetlight's phone feed to borrow readings from, such as the Linux app's
    /// `https://<laptop>.<tailnet>/fleetlight/mobile-feed.json`. Empty for none.
    @Published var borrowFeedURL: String {
        didSet {
            UserDefaults.standard.set(borrowFeedURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.borrowFeedKey)
            borrowed = []
            companionSoftware = nil
            companionLinux = nil
            borrowedSource = nil
            borrowedReadAt = nil
            borrowedFailure = nil
            publish()
            Task { await refresh() }
        }
    }

    static let hiddenKey = "hiddenAgentQuotas"
    static let claudeBillingDayKey = "claudeBillingDay"
    static let googleBillingDayKey = "googleBillingDay"
    static let borrowFeedKey = "agentQuotaFeedURL"

    private var local: [AgentQuota] = []
    private var borrowed: [AgentQuota] = []
    private var loop: Task<Void, Never>?
    private var claudeBackoffUntil: Date?
    private var codexProduct: (name: String?, renewal: AgentQuotaRenewal?, at: Date)?
    private var grokPlan: (name: String, at: Date)?
    private var grokBackoffUntil: Date?
    private var grokRenewalBackoffUntil: Date?
    private var googleTier: (name: String?, at: Date)?
    private let interval: TimeInterval = 5 * 60
    /// agy reports the tier only when it opens a session, so it is asked rarely.
    private let googleTierInterval: TimeInterval = 6 * 3600

    init() {
        let defaults = UserDefaults.standard
        hiddenIDs = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
        claudeBillingDay = defaults.integer(forKey: Self.claudeBillingDayKey)
        googleBillingDay = defaults.integer(forKey: Self.googleBillingDayKey)
        borrowFeedURL = defaults.string(forKey: Self.borrowFeedKey) ?? ""
    }

    var availableQuotas: [AgentQuota] { quotas.filter(\.isAvailable) }

    /// Settings shows one switch for Grok and Cursor, which share a pool on The X Subscription.
    func isShown(_ id: String) -> Bool { !hiddenIDs.contains(id) }

    func setShown(_ id: String, _ shown: Bool) {
        let ids = id == "grok" ? ["grok", "cursor"] : [id]
        if shown { hiddenIDs.subtract(ids) } else { hiddenIDs.formUnion(ids) }
        if shown { Task { await refresh() } }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: UInt64((self?.interval ?? 300) * 1_000_000_000))
            }
        }
    }

    private static var userAgent: String {
        "Fleetlight-mac/" + ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "5")
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let now = Date()
        let hidden = hiddenIDs
        let cachedCodexProduct = (codexProduct?.at).map { now.timeIntervalSince($0) < 3600 } == true ? codexProduct : nil
        let claudeAllowed = (claudeBackoffUntil.map { $0 <= now } ?? true) && !hidden.contains("claude")
        let previousClaude = local.first(where: { $0.id == "claude" })
        let userAgent = Self.userAgent

        async let codexResult = Task.detached(priority: .utility) { () -> CodexQuotaReader.Outcome? in
            guard !hidden.contains("codex") else { return nil }
            return CodexQuotaReader.read(cachedProduct: cachedCodexProduct.map { ($0.name, $0.renewal) }, userAgent: userAgent)
        }.value
        async let claudeResult = Task.detached(priority: .utility) { () -> ClaudeQuotaReader.Outcome? in
            guard claudeAllowed else { return nil }
            return ClaudeQuotaReader.read(userAgent: userAgent)
        }.value

        let cachedGrokPlan = (grokPlan?.at).map { now.timeIntervalSince($0) < 3600 } == true ? grokPlan?.name : nil
        let grokAllowed = (grokBackoffUntil.map { $0 <= now } ?? true) && !hidden.contains("grok")
        let grokRenewalAllowed = grokRenewalBackoffUntil.map { $0 <= now } ?? true
        let previousGrok = local.first(where: { $0.id == "grok" })
        async let grokResult = Task.detached(priority: .utility) { () -> GrokQuotaReader.Outcome? in
            guard grokAllowed else { return nil }
            return GrokQuotaReader.read(cachedPlan: cachedGrokPlan, allowRenewal: grokRenewalAllowed)
        }.value

        let tierDue = googleTier.map { now.timeIntervalSince($0.at) >= googleTierInterval } ?? true
        async let googleResult = Task.detached(priority: .utility) { () -> (usage: GoogleAIQuotaReader.Usage, tier: String?, asked: Bool)? in
            // A Mac without agy gets no Google AI card of its own.
            guard !hidden.contains("google"), let agy = GoogleAIQuotaReader.executable() else { return nil }
            let usage = GoogleAIQuotaReader.usage(agy: agy)
            guard usage.signedIn, tierDue else { return (usage, nil, false) }
            return (usage, GoogleAIQuotaReader.tier(agy: agy), true)
        }.value

        let feedURL = borrowFeedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        async let feedResult = Task.detached(priority: .utility) { () -> BorrowedFeedReader.Outcome? in
            guard !feedURL.isEmpty else { return nil }
            return BorrowedFeedReader.read(feedURL, userAgent: userAgent)
        }.value

        let codex = await codexResult
        let claude = await claudeResult
        let grok = await grokResult
        let google = await googleResult
        let feed = await feedResult

        var next: [AgentQuota] = []
        if let codex {
            if let product = codex.product { codexProduct = (product.name, product.renewal, now) }
            next.append(codex.quota)
        }
        if let grok {
            if let plan = grok.plan { grokPlan = (plan, now) }
            grokBackoffUntil = grok.rateLimited ? now.addingTimeInterval(15 * 60) : nil
            // A sign-in the CLI could not renew is re-read every round, but the CLI is only
            // launched again after a pause, not every five minutes for as long as it fails.
            switch grok.renewal {
            case .failed: grokRenewalBackoffUntil = now.addingTimeInterval(30 * 60)
            case .notNeeded, .renewed: grokRenewalBackoffUntil = nil
            case .skipped: break
            }
            // No card at all on a Mac that has never had Grok Build.
            if let quota = grok.quota { next.append(quota) }
        } else if let previousGrok, !hidden.contains("grok") {
            next.append(previousGrok)
        }
        if let claude {
            if claude.needsKeychainApproval || claude.rateLimited {
                // A keychain prompt that nobody answered, or a 429: do not hammer either.
                claudeBackoffUntil = now.addingTimeInterval(claude.rateLimited ? 15 * 60 : 30 * 60)
            } else {
                claudeBackoffUntil = nil
            }
            next.append(claude.quota)
        } else if let previousClaude, !hidden.contains("claude") {
            next.append(previousClaude)
        }
        if let google {
            if google.asked {
                // A failed ask keeps the last name it learnt and tries again after the same pause.
                googleTier = (google.tier ?? googleTier?.name, now)
            }
            let quota = google.usage.quota
            next.append(quota.isAvailable ? quota.with(plan: googleTier?.name, renewal: nil) : quota)
        }
        if let feed {
            switch feed {
            case let .read(source, quotas, software, linux):
                borrowed = quotas
                companionSoftware = software
                companionLinux = linux
                borrowedSource = source
                borrowedReadAt = now
                borrowedFailure = nil
            case let .failed(reason):
                // Earlier readings stay until they are too old to show.
                borrowedFailure = reason
            }
        }
        local = next
        lastCheckedAt = now
        await publishAndLog()
    }

    /// Billing days set in Settings override what a provider reports or what was estimated.
    private func withConfiguredRenewals(_ quotas: [AgentQuota]) -> [AgentQuota] {
        quotas.map { quota in
            guard quota.allowsRenewal, quota.sourceName == nil, quota.isAvailable || quota.planCheckedAt != nil else { return quota }
            let day = quota.id == "claude" ? claudeBillingDay : quota.id == "google" ? googleBillingDay : 0
            guard let renewal = AgentQuotaParser.configuredRenewal(billingDay: day) else { return quota }
            return quota.with(plan: quota.plan, renewal: renewal)
        }
    }

    private func publish() {
        quotas = AgentQuotaParser.merge(local: withConfiguredRenewals(local), borrowed: borrowed, hidden: hiddenIDs)
    }

    /// Publishes the merged cards and notes in the activity log each card whose state changed.
    private func publishAndLog() async {
        let next = AgentQuotaParser.merge(local: withConfiguredRenewals(local), borrowed: borrowed, hidden: hiddenIDs)
        for quota in next where quotas.first(where: { $0.id == quota.id }).map({
            $0.isAvailable != quota.isAvailable || $0.plan != quota.plan || $0.detail != quota.detail || $0.sourceName != quota.sourceName
        }) ?? true {
            let source = quota.sourceName.map { " (read by \($0))" } ?? ""
            await ActivityLogger.shared.append(
                event: quota.isAvailable ? "agent-quota" : "agent-quota-unavailable",
                detail: "\(quota.name)\(source): \(quota.plan.map { $0 + " · " } ?? "")\(quota.detail)"
            )
        }
        quotas = next
    }
}

// MARK: - Another Fleetlight's readings

/// Reads the agent quota another Fleetlight publishes in its phone feed. Subscriptions are per account,
/// not per computer, so a reading from the laptop is as true for this Mac as one made here.
enum BorrowedFeedReader {
    enum Outcome {
        case read(source: String?, quotas: [AgentQuota], software: CompanionSoftware?, linux: CompanionLinuxStatus?)
        case failed(String)
    }

    static func read(_ address: String, userAgent: String) -> Outcome {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return .failed("Not a web address")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = SynchronousHTTP.perform(request) else { return .failed("No answer") }
        guard (200..<300).contains(response.statusCode) else {
            return .failed(response.statusCode == 503 ? "That Fleetlight has not published yet" : "HTTP \(response.statusCode)")
        }
        guard let feed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed("Not a Fleetlight feed") }
        let parsed = AgentQuotaParser.borrowedQuotas(feed: feed)
        return .read(source: parsed.source, quotas: parsed.quotas, software: CompanionSoftware.parse(feed: feed),
                     linux: CompanionLinuxStatus.parse(feed: feed))
    }
}

// MARK: - Codex

enum CodexQuotaReader {
    struct Outcome {
        let quota: AgentQuota
        let product: (name: String?, renewal: AgentQuotaRenewal?)?
    }

    static func codexExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = [
            home + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            home + "/.npm-global/bin/codex", home + "/.local/share/mise/shims/codex",
        ]
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: home + "/.nvm/versions/node") {
            candidates += versions.sorted().reversed().map { home + "/.nvm/versions/node/\($0)/bin/codex" }
        }
        return candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    static func read(cachedProduct: (name: String?, renewal: AgentQuotaRenewal?)?, userAgent: String) -> Outcome {
        guard let executable = codexExecutable() else {
            return Outcome(quota: .unavailable(id: "codex", name: "Codex", detail: "Codex CLI is not installed"), product: nil)
        }
        let product = cachedProduct ?? fetchProduct(userAgent: userAgent)
        var environment = AgentEnvironment.environment
        environment["CODEX_NO_UPDATE_CHECK"] = "1"
        let session = JSONRPCProcess(
            executable: executable,
            arguments: ["-s", "read-only", "-a", "on-request", "app-server"],
            environment: environment
        )
        defer { session.stop() }
        do {
            try session.start()
            _ = try session.call(id: 1, method: "initialize", params: ["clientInfo": ["name": "fleetlight-mac", "version": userAgent.replacingOccurrences(of: "Fleetlight-mac/", with: "")]], timeout: 15)
            try session.notify(method: "initialized", params: [:])
            // account/read is optional detail (it errors on some sign-ins); only the rate limits are required.
            let account = ((try? session.call(id: 2, method: "account/read", params: nil, timeout: 8))?["result"] as? [String: Any])?["account"] as? [String: Any] ?? [:]
            let result = try session.call(id: 3, method: "account/rateLimits/read", params: nil, timeout: 8)["result"] as? [String: Any] ?? [:]
            let limits = result["rateLimits"] as? [String: Any] ?? [:]
            let allowance = CodexAllowance(result: result)
            let windows = AgentQuotaParser.codexWindows(rateLimits: limits)
            guard !windows.isEmpty || allowance != nil else {
                return Outcome(quota: .unavailable(id: "codex", name: "Codex", detail: "Codex did not report a quota window"), product: product)
            }
            let plan = product?.name ?? ((limits["planType"] as? String) ?? (account["planType"] as? String)).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            return Outcome(quota: AgentQuota(
                id: "codex", name: "Codex", isAvailable: true,
                plan: plan?.isEmpty == false ? plan : nil,
                remainingPercent: windows.map(\.remainingPercent).min(),
                detail: windows.isEmpty ? "No quota window reported" : AgentQuotaParser.describe(windows),
                windows: windows,
                renewal: product?.renewal,
                codexAllowance: allowance
            ), product: product)
        } catch let error as JSONRPCProcess.Failure {
            let detail: String
            switch error {
            case .timeout: detail = "Codex did not answer in time"
            case .exited: detail = "Codex disconnected before reporting quota"
            case .launch: detail = "Codex CLI could not be started"
            case .malformed: detail = "Codex sent an unreadable reply"
            }
            return Outcome(quota: .unavailable(id: "codex", name: "Codex", detail: detail), product: product)
        } catch {
            return Outcome(quota: .unavailable(id: "codex", name: "Codex", detail: "Codex quota could not be read"), product: product)
        }
    }

    /// ChatGPT product name ("Pro $100") and renewal from the subscription endpoint, at most hourly.
    static func fetchProduct(userAgent: String) -> (name: String?, renewal: AgentQuotaRenewal?)? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let base = ProcessInfo.processInfo.environment["CODEX_HOME"].map(URL.init(fileURLWithPath:)) ?? home.appendingPathComponent(".codex")
        guard let data = try? Data(contentsOf: base.appendingPathComponent("auth.json")), let auth = CodexAuth.parse(data) else { return nil }
        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/subscriptions?account_id=" + (auth.accountID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? auth.accountID))!)
        request.timeoutInterval = 12
        request.setValue("Bearer " + auth.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(auth.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (payloadData, response) = SynchronousHTTP.perform(request),
              (response.statusCode / 100) == 2,
              let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else { return nil }
        return (AgentQuotaParser.codexProductName(subscription: payload), AgentQuotaParser.codexRenewal(subscription: payload))
    }
}

// MARK: - Claude

enum ClaudeQuotaReader {
    struct Outcome {
        let quota: AgentQuota
        let needsKeychainApproval: Bool
        let rateLimited: Bool
    }

    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    static let profileURL = URL(string: "https://api.anthropic.com/api/oauth/profile")!

    static func credentials() -> (ClaudeCredentials?, keychainBlocked: Bool) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let base = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map(URL.init(fileURLWithPath:)) ?? home.appendingPathComponent(".claude")
        if let data = try? Data(contentsOf: base.appendingPathComponent(".credentials.json")), let parsed = ClaudeCredentials.parse(data) {
            return (parsed, false)
        }
        // Claude Code on macOS keeps the sign-in in the login keychain. The first read asks the user to
        // allow /usr/bin/security once ("Always Allow" survives Fleetlight rebuilds); a prompt nobody
        // answers times out here and is retried later instead of piling up prompts.
        let result = ShellCapture.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 90)
        guard result.exitCode == 0, let data = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let parsed = ClaudeCredentials.parse(data) else {
            if result.exitCode == 0, !result.stdout.isEmpty {
                // Newer Claude Code builds keep only an encryption key under this name; there is no OAuth token to read.
                lastKeychainFailure = "the keychain item holds no OAuth token"
            } else {
                lastKeychainFailure = result.timedOut ? "timed out waiting for keychain approval"
                    : (result.stderr.split(whereSeparator: \.isNewline).first.map(String.init) ?? "security exited \(result.exitCode)")
            }
            return (nil, result.timedOut || result.stderr.contains("User interaction is not allowed"))
        }
        return (parsed, false)
    }

    nonisolated(unsafe) static var lastKeychainFailure: String?

    static func read(userAgent: String) -> Outcome {
        let (credentials, blocked) = credentials()
        guard let credentials else {
            let detail = blocked
                ? "Allow Fleetlight to read Claude Code's keychain sign-in (click Always Allow once)"
                : "Claude Code is not signed in on this Mac" + (lastKeychainFailure.map { " (\($0))" } ?? "") + " · the laptop's Fleetlight shows this quota"
            return Outcome(quota: .unavailable(id: "claude", name: "Claude", detail: detail), needsKeychainApproval: blocked, rateLimited: false)
        }
        if credentials.isExpired() {
            return Outcome(quota: .unavailable(id: "claude", name: "Claude", detail: "Open Claude Code to refresh its sign-in"), needsKeychainApproval: false, rateLimited: false)
        }
        let profile = fetchProfile(token: credentials.accessToken, userAgent: userAgent)
        let checkedAt = Date()
        func unavailable(_ detail: String, rateLimited: Bool = false) -> Outcome {
            let quota = AgentQuota(id: "claude", name: "Claude", isAvailable: false, plan: profile?.plan,
                                   detail: detail, renewal: profile?.renewal, checkedAt: checkedAt,
                                   planCheckedAt: profile?.plan == nil ? nil : checkedAt, subscriptionStatus: profile?.status)
            return Outcome(quota: quota, needsKeychainApproval: false, rateLimited: rateLimited)
        }
        guard let (data, response) = SynchronousHTTP.perform(request(usageURL, token: credentials.accessToken, userAgent: userAgent)) else {
            return unavailable("Claude usage could not be checked")
        }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403:
            return unavailable("Open Claude Code to refresh its sign-in")
        case 429:
            return unavailable("Claude usage is rate limited · retrying later", rateLimited: true)
        default:
            return unavailable("Claude usage could not be checked (HTTP \(response.statusCode))")
        }
        guard let usage = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return unavailable("Claude sent an unreadable reply")
        }
        let windows = AgentQuotaParser.claudeWindows(usage: usage)
        guard let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
            return unavailable("Claude did not report a quota window")
        }
        let plan = profile?.plan ?? AgentQuotaParser.claudePlanName(subscription: credentials.subscriptionType, tier: credentials.rateLimitTier)
        return Outcome(quota: AgentQuota(
            id: "claude", name: "Claude", isAvailable: true, plan: plan,
            remainingPercent: tightest.remainingPercent,
            detail: AgentQuotaParser.describe(windows),
            windows: windows,
            renewal: profile?.renewal, planCheckedAt: profile?.plan == nil ? nil : checkedAt, subscriptionStatus: profile?.status
        ), needsKeychainApproval: false, rateLimited: false)
    }

    static func fetchProfile(token: String, userAgent: String) -> (plan: String?, renewal: AgentQuotaRenewal?, status: String?)? {
        guard let (data, response) = SynchronousHTTP.perform(request(profileURL, token: token, userAgent: userAgent)), (response.statusCode / 100) == 2,
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (AgentQuotaParser.claudeProfilePlan(profile: payload), AgentQuotaParser.claudeRenewal(profile: payload),
                (payload["organization"] as? [String: Any])?["subscription_status"] as? String)
    }

    private static func request(_ url: URL, token: String, userAgent: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }
}

// MARK: - Grok

/// Grok Build has no shell command for the plan allowance on every install (`grok usage` answers only
/// through its background service), so this asks the same proxy endpoint the CLI's own `/usage` uses,
/// with the CLI's stored sign-in.
enum GrokQuotaReader {
    struct Outcome {
        /// nil when Grok Build is not on this Mac.
        let quota: AgentQuota?
        let plan: String?
        let rateLimited: Bool
        var renewal: Renewal = .notNeeded
    }

    enum Renewal {
        /// The stored key was still valid.
        case notNeeded
        case renewed
        /// The CLI ran and the key is still expired.
        case failed
        /// The key is expired and the CLI was not launched this round.
        case skipped
    }

    static let proxyBase = "https://cli-chat-proxy.grok.com/v1"

    static var home: URL {
        ProcessInfo.processInfo.environment["GROK_HOME"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok")
    }

    static func executable() -> String? {
        let user = FileManager.default.homeDirectoryForCurrentUser.path
        return [user + "/.local/bin/grok", home.path + "/bin/grok", "/opt/homebrew/bin/grok", "/usr/local/bin/grok"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    static func storedAuth() -> GrokAuth? {
        (try? Data(contentsOf: home.appendingPathComponent("auth.json"))).flatMap(GrokAuth.parse)
    }

    private static func unavailable(_ detail: String, plan: String? = nil, rateLimited: Bool = false) -> Outcome {
        Outcome(quota: .unavailable(id: "grok", name: "Grok", detail: detail), plan: plan, rateLimited: rateLimited)
    }

    static func read(cachedPlan: String?, allowRenewal: Bool = true) -> Outcome {
        let (auth, renewal) = currentAuth(allowRenewal: allowRenewal)
        var outcome = usage(auth: auth, renewal: renewal, cachedPlan: cachedPlan)
        outcome.renewal = renewal
        return outcome
    }

    /// The stored sign-in, renewed through the CLI when it has lapsed. nil auth with
    /// `.notNeeded` means nothing is stored.
    private static func currentAuth(allowRenewal: Bool) -> (GrokAuth?, Renewal) {
        guard let auth = storedAuth() else { return (nil, .notNeeded) }
        guard auth.isExpired() else { return (auth, .notNeeded) }
        // The key lasts a few hours. Any signed-in Grok command renews it and rewrites auth.json;
        // listing models is the cheapest one and spends no quota.
        guard allowRenewal, let executable = executable() else { return (auth, .skipped) }
        // Output is discarded, so a background service Grok leaves running cannot hold a pipe open.
        _ = ShellCapture.run(executable, ["models"], timeout: 25, captureOutput: false)
        if let renewed = storedAuth(), !renewed.isExpired() { return (renewed, .renewed) }
        return (auth, .failed)
    }

    private static func usage(auth: GrokAuth?, renewal: Renewal, cachedPlan: String?) -> Outcome {
        let executable = executable()
        guard let auth else {
            return executable == nil
                ? Outcome(quota: nil, plan: nil, rateLimited: false)
                : unavailable("Run grok login to sign in on this Mac")
        }
        if renewal == .failed || renewal == .skipped {
            return unavailable("Open Grok to refresh its sign-in", plan: cachedPlan)
        }
        guard let (data, response) = SynchronousHTTP.perform(request("/billing?format=credits", auth: auth)) else {
            return unavailable("Grok usage could not be checked", plan: cachedPlan)
        }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: return unavailable("Open Grok to refresh its sign-in", plan: cachedPlan)
        case 429: return unavailable("Grok usage is rate limited · retrying later", plan: cachedPlan, rateLimited: true)
        default: return unavailable("Grok usage could not be checked (HTTP \(response.statusCode))", plan: cachedPlan)
        }
        guard let billing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return unavailable("Grok sent an unreadable reply", plan: cachedPlan)
        }
        let windows = AgentQuotaParser.grokWindows(billing: billing)
        guard let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
            return unavailable("Grok did not report a usage period", plan: cachedPlan)
        }
        let plan = cachedPlan ?? fetchPlan(auth: auth)
        let breakdown = AgentQuotaParser.grokProductBreakdown(billing: billing)
        return Outcome(quota: AgentQuota(
            id: "grok", name: "Grok", isAvailable: true, plan: plan,
            remainingPercent: tightest.remainingPercent,
            detail: AgentQuotaParser.describe(windows) + (breakdown.map { " · used: \($0)" } ?? ""),
            windows: windows
        ), plan: plan, rateLimited: false)
    }

    static func fetchPlan(auth: GrokAuth) -> String? {
        guard let (data, response) = SynchronousHTTP.perform(request("/settings", auth: auth)), (response.statusCode / 100) == 2,
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return AgentQuotaParser.grokPlanName(settings: settings)
    }

    private static func request(_ path: String, auth: GrokAuth) -> URLRequest {
        var request = URLRequest(url: URL(string: proxyBase + path)!)
        request.timeoutInterval = 15
        request.setValue("Bearer " + auth.key, forHTTPHeaderField: "Authorization")
        request.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        request.setValue(auth.userID, forHTTPHeaderField: "x-userid")
        request.setValue("headless", forHTTPHeaderField: "x-grok-client-mode")
        request.setValue("Fleetlight-mac", forHTTPHeaderField: "User-Agent")
        return request
    }
}

// MARK: - Plumbing

enum SynchronousHTTP {
    static func perform(_ request: URLRequest) -> (Data, HTTPURLResponse)? {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: (Data, HTTPURLResponse)?
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            if let data, let response = response as? HTTPURLResponse { outcome = (data, response) }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + request.timeoutInterval + 3) == .timedOut { task.cancel() }
        return outcome
    }
}
