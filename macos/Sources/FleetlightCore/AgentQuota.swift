import Foundation

/// One usage window an agent subscription reports, such as Codex's 5-hour and weekly limits.
public struct AgentQuotaWindow: Equatable, Sendable, Codable {
    public let label: String
    public let remainingPercent: Int
    public let resetAt: Date?

    public init(label: String, remainingPercent: Int, resetAt: Date?) {
        self.label = label
        self.remainingPercent = remainingPercent
        self.resetAt = resetAt
    }
}

/// When a subscription next bills or ends.
public struct AgentQuotaRenewal: Equatable, Sendable, Codable {
    public let at: Date
    public let ends: Bool
    public let estimated: Bool

    public init(at: Date, ends: Bool, estimated: Bool = false) {
        self.at = at
        self.ends = ends
        self.estimated = estimated
    }
}

/// Two independent balances in account/rateLimits/read. Neither is a scheduled window reset.
public struct CodexAllowance: Equatable, Sendable {
    public enum Credits: Equatable, Sendable {
        case balance(Double)
        case unlimited

        public func formatted(locale: Locale = .current) -> String {
            switch self {
            case .unlimited: return "Unlimited"
            case .balance(let amount):
                let style = FloatingPointFormatStyle<Double>.number.locale(locale).precision(.fractionLength(0...2))
                if amount > 0 && amount < 0.01 { return "<" + 0.01.formatted(style) }
                return amount.formatted(style)
            }
        }
    }

    public let resets: Int?
    public let credits: Credits?
    private let resetDates: [Date]
    private let nonExpiringResets: Int
    private let creditDate: Date?

    /// Only read a deadline attached to the balance itself. The usage window and subscription
    /// have their own unrelated dates. The app-server protocol uses Unix seconds.
    private static func deadline(_ value: Any?) -> Date? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let seconds = Int(exactly: n), (1...253_402_300_799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: Double(seconds))
    }

    public init?(result: [String: Any]) {
        // The list of individual grants can be missing or capped. Only the count is authoritative.
        let grants = result["rateLimitResetCredits"] as? [String: Any]
        if let n = grants?["availableCount"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
           let count = Int(exactly: n), count >= 0 {
            resets = count
        } else {
            resets = nil
        }
        let details = grants?["credits"] as? [Any] ?? []
        let available = details.compactMap { $0 as? [String: Any] }.filter { $0["status"] as? String == "available" }
        // An explicit null means this reset never expires. An omitted date tells us nothing.
        let consistent = available.count <= (resets ?? 0)
        resetDates = consistent ? available.compactMap { Self.deadline($0["expiresAt"]) }.sorted() : []
        nonExpiringResets = consistent ? available.filter { $0["expiresAt"] is NSNull }.count : 0
        let limits = result["rateLimits"] as? [String: Any]
        let credit = limits?["credits"] as? [String: Any]
        // Current CreditsSnapshot only supplies a balance. Never infer a lifetime from it.
        creditDate = Self.deadline(credit?["expiresAt"])
        if credit?["unlimited"] as? Bool == true {
            credits = .unlimited
        } else if let amount = AgentQuotaParser.number(credit?["balance"]), amount.isFinite, amount >= 0,
                  CFGetTypeID(credit?["balance"] as CFTypeRef) != CFBooleanGetTypeID() {
            credits = .balance(amount)
        } else {
            credits = nil
        }
        if resets == nil && credits == nil { return nil }
    }

    /// A snapshot can outlive a grant between five-minute polls. Retain the provider's count
    /// for any resets whose individual details were omitted.
    public func resetsLeft(at now: Date) -> Int? {
        resets.map { $0 - resetDates.prefix(while: { $0 <= now }).count }
    }

    public struct Expiry: Equatable, Sendable {
        public let label: String
        public let help: String
    }

    public func resetExpiry(at now: Date, timeZone: TimeZone = .current) -> Expiry? {
        guard let count = resetsLeft(at: now), count > 0 else { return nil }
        let dates = resetDates.filter { $0 > now }
        guard let first = dates.first else {
            guard nonExpiringResets == count else { return nil }
            return Expiry(label: "No expiry", help: "These resets do not expire.")
        }
        let groups = Dictionary(grouping: dates, by: { $0 }).mapValues(\.count)
        let number = groups[first] ?? 0
        let verb = count == 1 ? "Expires" : number == 1 ? "1 expires" : "\(number) expire"
        let label = verb + " " + Self.dateText(first, now: now, timeZone: timeZone)
        var lines = groups.keys.sorted().map { date in
            let n = groups[date] ?? 0
            let prefix = n == 1 ? "1 reset expires " : "\(n) resets expire "
            return prefix + Self.dateText(date, now: now, timeZone: timeZone, full: true)
        }
        if nonExpiringResets > 0 { lines.append("No expiry for \(nonExpiringResets)") }
        return Expiry(label: label, help: lines.joined(separator: "\n"))
    }

    public func creditExpiry(at now: Date, timeZone: TimeZone = .current) -> Expiry? {
        guard case .balance(let amount) = credits, amount > 0, let date = creditDate else { return nil }
        let verb = date > now ? "Expires " : "Expired "
        return Expiry(label: verb + Self.dateText(date, now: now, timeZone: timeZone),
                      help: "Credit balance " + verb.lowercased() + Self.dateText(date, now: now, timeZone: timeZone, full: true))
    }

    private static func dateText(_ date: Date, now: Date, timeZone: TimeZone, full: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        formatter.dateFormat = full ? "d MMMM yyyy 'at' HH:mm:ss z" : sameYear ? "d MMM HH:mm" : "d MMM yyyy HH:mm"
        return formatter.string(from: date)
    }
}

/// Remaining quota of one coding agent subscription as read from this Mac's sign-in.
public struct AgentQuota: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public let name: String
    public let isAvailable: Bool
    public let plan: String?
    public let remainingPercent: Int?
    public let detail: String
    public let windows: [AgentQuotaWindow]
    public let renewal: AgentQuotaRenewal?
    public let checkedAt: Date
    /// Who else draws on the same allowance, such as Grok and Cursor on The X Subscription.
    public let pool: String?
    /// The Fleetlight that read this quota when this Mac could not ("Linux Laptop"); nil when read here.
    public let sourceName: String?
    /// A verified account profile can be newer than the usage windows.
    public let planCheckedAt: Date?
    public let subscriptionStatus: String?
    /// Local display only. Keep the balances out of the phone feed and activity log.
    public private(set) var codexAllowance: CodexAllowance?
    private enum CodingKeys: String, CodingKey {
        case id, name, isAvailable, plan, remainingPercent, detail, windows, renewal, checkedAt
        case pool, sourceName, planCheckedAt, subscriptionStatus
    }

    public var allowsRenewal: Bool {
        id != "claude" || (plan != "Free" && (subscriptionStatus == nil || subscriptionStatus == "active"))
    }

    public init(
        id: String,
        name: String,
        isAvailable: Bool,
        plan: String? = nil,
        remainingPercent: Int? = nil,
        detail: String,
        windows: [AgentQuotaWindow] = [],
        renewal: AgentQuotaRenewal? = nil,
        checkedAt: Date = Date(),
        pool: String? = nil,
        sourceName: String? = nil,
        planCheckedAt: Date? = nil,
        subscriptionStatus: String? = nil,
        codexAllowance: CodexAllowance? = nil
    ) {
        self.id = id
        self.name = name
        self.isAvailable = isAvailable
        self.plan = plan
        self.remainingPercent = remainingPercent
        self.detail = detail
        self.windows = windows
        self.renewal = renewal
        self.checkedAt = checkedAt
        self.pool = pool
        self.sourceName = sourceName
        self.planCheckedAt = planCheckedAt
        self.subscriptionStatus = subscriptionStatus
        self.codexAllowance = codexAllowance
    }

    /// The same reading with its plan and renewal replaced.
    public func with(plan: String?, renewal: AgentQuotaRenewal?) -> AgentQuota {
        AgentQuota(
            id: id, name: name, isAvailable: isAvailable, plan: plan, remainingPercent: remainingPercent,
            detail: detail, windows: windows, renewal: renewal, checkedAt: checkedAt, pool: pool, sourceName: sourceName,
            planCheckedAt: planCheckedAt, subscriptionStatus: subscriptionStatus, codexAllowance: codexAllowance
        )
    }

    public static func unavailable(id: String, name: String, detail: String, checkedAt: Date = Date()) -> AgentQuota {
        AgentQuota(id: id, name: name, isAvailable: false, detail: detail, checkedAt: checkedAt)
    }

    /// The window that runs out first, which is what the gauge shows.
    public var tightestWindow: AgentQuotaWindow? {
        windows.min(by: { $0.remainingPercent < $1.remainingPercent })
    }
}

/// Claude Code's OAuth sign-in, as stored in the login keychain item "Claude Code-credentials"
/// (or `~/.claude/.credentials.json` on other platforms).
public struct ClaudeCredentials: Equatable, Sendable {
    public let accessToken: String
    public let expiresAt: Date?
    public let subscriptionType: String?
    public let rateLimitTier: String?

    public init(accessToken: String, expiresAt: Date?, subscriptionType: String?, rateLimitTier: String?) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.subscriptionType = subscriptionType
        self.rateLimitTier = rateLimitTier
    }

    public static func parse(_ data: Data) -> ClaudeCredentials? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        let expiresAt = (oauth["expiresAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: expiresAt,
            subscriptionType: oauth["subscriptionType"] as? String,
            rateLimitTier: oauth["rateLimitTier"] as? String
        )
    }

    public func isExpired(now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt < now
    }
}

/// Codex CLI's stored sign-in (`~/.codex/auth.json`), needed to name the ChatGPT plan.
public struct CodexAuth: Equatable, Sendable {
    public let accessToken: String
    public let accountID: String

    public static func parse(_ data: Data) -> CodexAuth? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = object["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty,
              let account = tokens["account_id"] as? String, !account.isEmpty else { return nil }
        return CodexAuth(accessToken: token, accountID: account)
    }
}

/// Grok Build's stored sign-in (`~/.grok/auth.json`): one entry per issuer, each with the bearer key
/// the CLI sends to its own proxy and the user it belongs to.
public struct GrokAuth: Equatable, Sendable {
    public let key: String
    public let userID: String
    public let expiresAt: Date?

    public init(key: String, userID: String, expiresAt: Date?) {
        self.key = key
        self.userID = userID
        self.expiresAt = expiresAt
    }

    public static func parse(_ data: Data) -> GrokAuth? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // The x.ai issuer is the subscription sign-in; fall back to whichever entry is complete.
        let entries = object.keys.sorted { left, right in
            let leftOfficial = left.hasPrefix("https://auth.x.ai")
            return leftOfficial == right.hasPrefix("https://auth.x.ai") ? left < right : leftOfficial
        }
        for name in entries {
            guard let entry = object[name] as? [String: Any],
                  let key = entry["key"] as? String, !key.isEmpty,
                  let userID = entry["user_id"] as? String, !userID.isEmpty else { continue }
            return GrokAuth(key: key, userID: userID, expiresAt: AgentQuotaParser.date(fromISO: entry["expires_at"]))
        }
        return nil
    }

    /// A minute of slack, so a key about to lapse is refreshed rather than sent.
    public func isExpired(now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt < now.addingTimeInterval(60)
    }
}

/// Pure parsing of the usage payloads the agents report. Mirrors fleetlight-linux's agents.py so the
/// Mac, Linux and Android views describe the same subscription the same way.
public enum AgentQuotaParser {
    public static let codexProducts: [String: String] = [
        "chatgptgoplan": "Go", "chatgptplusplan": "Plus $20", "chatgptprolite": "Pro $100",
        "chatgptpro": "Pro $200", "chatgptproplan": "Pro $200", "chatgptpromax": "Pro Max",
        "chatgptteamplan": "Team", "chatgptenterpriseplan": "Enterprise",
        "chatgptbusinessplan": "Business", "chatgptedu": "Edu", "chatgpteduplan": "Edu",
    ]

    /// A JSON number however JSONSerialization handed it over.
    public static func number(_ value: Any?) -> Double? {
        switch value {
        case let number as Double: return number.isFinite ? number : nil
        case let number as Int: return Double(number)
        case let number as NSNumber: return number.doubleValue.isFinite ? number.doubleValue : nil
        case let text as String: return Double(text)
        default: return nil
        }
    }

    public static func remainingPercent(used: Any?) -> Int? {
        let value: Double?
        switch used {
        case let number as Double: value = number
        case let number as Int: value = Double(number)
        case let text as String: value = Double(text)
        default: value = nil
        }
        guard let value, value.isFinite else { return nil }
        return max(0, min(100, Int((100 - value).rounded(.toNearestOrEven))))
    }

    /// "5h", "weekly", "daily", "monthly" or "Nh" for a window length in minutes.
    public static func windowLabel(minutes: Any?) -> String {
        let value: Int?
        switch minutes {
        case let number as Int: value = number
        case let number as Double: value = Int(number)
        case let text as String: value = Int(text)
        default: value = nil
        }
        guard let value, value > 0 else { return "window" }
        switch value {
        case 300: return "5h"
        case 1440: return "daily"
        case 10080: return "weekly"
        case 43200: return "monthly"
        default:
            if value % 1440 == 0 { return "\(value / 1440)-day" }
            if value % 60 == 0 { return "\(value / 60)h" }
            return "\(value)m"
        }
    }

    public static func date(fromEpoch value: Any?) -> Date? {
        switch value {
        case let number as Double where number.isFinite && number > 0: return Date(timeIntervalSince1970: number)
        case let number as Int where number > 0: return Date(timeIntervalSince1970: Double(number))
        default: return nil
        }
    }

    public static func date(fromISO value: Any?) -> Date? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        // Microsecond or longer fractions (Grok writes six digits) are dropped to whole seconds.
        guard let dot = text.firstIndex(of: "."),
              let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else { return nil }
        return formatter.date(from: String(text[..<dot]) + String(text[zone...]))
    }

    // MARK: Grok

    /// The usage window from Grok Build's `GET /billing?format=credits`. The current shape reports a
    /// shared weekly or monthly pool as a percentage; the older one reports a monthly budget in cents.
    public static func grokWindows(billing: [String: Any]) -> [AgentQuotaWindow] {
        guard let config = billing["config"] as? [String: Any] else { return [] }
        let period = config["currentPeriod"] as? [String: Any]
        let resetAt = date(fromISO: period?["end"]) ?? date(fromISO: config["billingPeriodEnd"])
        let type = (period?["type"] as? String)?.uppercased() ?? ""
        let label = type.contains("WEEKLY") ? "weekly" : type.contains("MONTHLY") ? "monthly" : (period == nil ? "monthly" : "period")

        if let remaining = remainingPercent(used: config["creditUsagePercent"]) {
            return [AgentQuotaWindow(label: label, remainingPercent: remaining, resetAt: resetAt)]
        }
        // proto3 JSON drops zero values, so a signed-in pool nobody has touched has a period and no percentage.
        if period != nil, config["monthlyLimit"] == nil {
            return [AgentQuotaWindow(label: label, remainingPercent: 100, resetAt: resetAt)]
        }
        if let limit = (config["monthlyLimit"] as? [String: Any])?["val"] as? Double, limit > 0 {
            let used = ((config["used"] as? [String: Any])?["val"] as? Double) ?? 0
            let remaining = max(0, min(100, Int((100 - used * 100 / limit).rounded())))
            return [AgentQuotaWindow(label: label, remainingPercent: remaining, resetAt: resetAt)]
        }
        return []
    }

    /// "Bot 7% · Chat 1%": how the shared pool was spent, largest first, leaving out untouched products.
    public static func grokProductBreakdown(billing: [String: Any]) -> String? {
        guard let config = billing["config"] as? [String: Any],
              let products = config["productUsage"] as? [[String: Any]] else { return nil }
        let parts: [(name: String, percent: Double)] = products.compactMap { entry in
            guard let product = entry["product"] as? String, !product.isEmpty,
                  let percent = (entry["usagePercent"] as? Double) ?? (entry["usagePercent"] as? Int).map(Double.init),
                  percent > 0 else { return nil }
            let name = product.hasPrefix("Grok") && product.count > 4 ? String(product.dropFirst(4)) : product
            return (name, percent)
        }
        guard !parts.isEmpty else { return nil }
        return parts.sorted { $0.percent > $1.percent }
            .map { "\($0.name) \(Int($0.percent.rounded()))%" }
            .joined(separator: " · ")
    }

    /// The subscription name ("SuperGrok") from the CLI's `/settings` reply.
    public static func grokPlanName(settings: [String: Any]) -> String? {
        for key in ["subscription_tier_display", "subscription_tier"] {
            if let name = (settings[key] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        }
        return nil
    }

    // MARK: Codex

    /// Windows from the app-server `account/rateLimits/read` result.
    public static func codexWindows(rateLimits: [String: Any]) -> [AgentQuotaWindow] {
        var windows: [AgentQuotaWindow] = []
        for key in ["primary", "secondary"] {
            guard let window = rateLimits[key] as? [String: Any],
                  let remaining = remainingPercent(used: window["usedPercent"]) else { continue }
            windows.append(AgentQuotaWindow(
                label: windowLabel(minutes: window["windowDurationMins"]),
                remainingPercent: remaining,
                resetAt: date(fromEpoch: window["resetsAt"])
            ))
        }
        return windows
    }

    public static func codexProductName(subscription: [String: Any]) -> String? {
        guard let entitlement = subscription["entitlement"] as? [String: Any],
              let product = entitlement["subscription_plan"] as? String else { return nil }
        return codexProducts[product.lowercased()]
    }

    public static func codexRenewal(subscription: [String: Any]) -> AgentQuotaRenewal? {
        guard let entitlement = subscription["entitlement"] as? [String: Any] else { return nil }
        if let cancels = date(fromISO: entitlement["cancels_at"]) {
            return AgentQuotaRenewal(at: cancels, ends: true)
        }
        if let renews = date(fromISO: entitlement["renews_at"]) ?? date(fromISO: subscription["active_until"]) {
            return AgentQuotaRenewal(at: renews, ends: false)
        }
        return nil
    }

    // MARK: Claude

    static let claudeWindows: [(key: String, label: String)] = [
        ("five_hour", "5h"), ("seven_day", "weekly"), ("seven_day_opus", "weekly Opus"), ("seven_day_sonnet", "weekly Sonnet"),
    ]

    /// Windows from `GET /api/oauth/usage`. Models with their own weekly budget appear only as scoped
    /// entries in `limits`, so those are added after the shared windows.
    public static func claudeWindows(usage: [String: Any]) -> [AgentQuotaWindow] {
        var windows: [AgentQuotaWindow] = []
        for entry in claudeWindows {
            guard let window = usage[entry.key] as? [String: Any],
                  let remaining = remainingPercent(used: window["utilization"]) else { continue }
            windows.append(AgentQuotaWindow(label: entry.label, remainingPercent: remaining, resetAt: date(fromISO: window["resets_at"])))
        }
        var labels = Set(windows.map(\.label))
        for limit in usage["limits"] as? [[String: Any]] ?? [] {
            guard limit["kind"] as? String == "weekly_scoped",
                  let scope = limit["scope"] as? [String: Any],
                  let model = scope["model"] as? [String: Any],
                  let name = (model["display_name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
                  let remaining = remainingPercent(used: limit["percent"]) else { continue }
            let label = "weekly " + name
            guard labels.insert(label).inserted else { continue }
            windows.append(AgentQuotaWindow(label: label, remainingPercent: remaining, resetAt: date(fromISO: limit["resets_at"])))
        }
        return windows
    }

    /// "Pro $20", "Max 5x $100" or "Max 20x $200".
    public static func claudePlanName(subscription: String?, tier: String?) -> String? {
        var subscription = subscription?.lowercased() ?? ""
        if subscription.hasPrefix("claude_") { subscription.removeFirst("claude_".count) }
        let tier = tier?.lowercased() ?? ""
        if subscription == "free" { return "Free" }
        if tier.contains("max_20x") { return "Max 20x $200" }
        if tier.contains("max_5x") { return "Max 5x $100" }
        if subscription == "pro" { return "Pro $20" }
        return subscription.isEmpty ? nil : subscription.capitalized
    }

    public static func claudeProfilePlan(profile: [String: Any]) -> String? {
        guard let organization = profile["organization"] as? [String: Any] else { return nil }
        return claudePlanName(subscription: organization["organization_type"] as? String, tier: organization["rate_limit_tier"] as? String)
    }

    /// The profile reports when the subscription started, not its billing day, so the renewal is
    /// estimated as the start day in the coming month.
    public static func claudeRenewal(profile: [String: Any], now: Date = Date()) -> AgentQuotaRenewal? {
        guard let organization = profile["organization"] as? [String: Any] else { return nil }
        if let status = organization["subscription_status"] as? String, status != "active" { return nil }
        guard let started = date(fromISO: organization["subscription_created_at"]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        var candidate = started
        var months = 0
        // Calendar clamps the 31st to a shorter month's last day, which is what billing does too.
        while candidate <= now && months < 240 {
            months += 1
            guard let next = calendar.date(byAdding: .month, value: months, to: started) else { return nil }
            candidate = next
        }
        return candidate > now ? AgentQuotaRenewal(at: candidate, ends: false, estimated: true) : nil
    }

    // MARK: Google AI

    static let googleWindowOrder: [String: Int] = ["5h": 0, "daily": 1, "weekly": 2]

    /// "Claude and GPT models" as "Claude/GPT": a short name without spaces, so it can follow a window label.
    public static func googleGroupName(_ name: String?) -> String {
        let words = (name ?? "").split(separator: " ").filter { $0.lowercased() != "models" }.joined(separator: " ")
        let short = words.components(separatedBy: " and ").joined(separator: "/").replacingOccurrences(of: " ", with: "-")
        return short.isEmpty ? "other" : short
    }

    /// Windows from `agy usage --json`: the Gemini group's as "5h" and "weekly", every other group's as
    /// "5h Claude/GPT", so a card folds them into the same rows. Mirrors fleetlight-linux `summarize_google`.
    public static func googleWindows(usage: [String: Any]) -> [AgentQuotaWindow] {
        guard let command = usage["command"] as? [String: Any], let data = command["data"] as? [String: Any] else { return [] }
        let groups = (data["groups"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        guard !groups.isEmpty else { return [] }
        let primary = groups.firstIndex { (($0["name"] as? String) ?? "").lowercased().hasPrefix("gemini") } ?? 0
        let ordered = [groups[primary]] + groups.enumerated().filter { $0.offset != primary }.map(\.element)
        var windows: [AgentQuotaWindow] = []
        for (index, group) in ordered.enumerated() {
            let suffix = index == 0 ? "" : " " + googleGroupName(group["name"] as? String)
            let buckets = (group["buckets"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            let sorted = buckets.enumerated().sorted { left, right in
                let leftOrder = googleWindowOrder[(left.element["window"] as? String) ?? ""] ?? 9
                let rightOrder = googleWindowOrder[(right.element["window"] as? String) ?? ""] ?? 9
                return leftOrder == rightOrder ? left.offset < right.offset : leftOrder < rightOrder
            }.map(\.element)
            for bucket in sorted {
                guard let fraction = number(bucket["remaining_fraction"]) else { continue }
                let remaining = max(0, min(100, Int((fraction * 100).rounded(.toNearestOrEven))))
                let window = (bucket["window"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "limit"
                // A window nothing has used yet has not started; agy gives it the epoch, or no time at all.
                let reset = date(fromISO: bucket["reset_time"]).flatMap { $0.timeIntervalSince1970 > 86_400 ? $0 : nil }
                windows.append(AgentQuotaWindow(label: window + suffix, remainingPercent: remaining, resetAt: reset))
            }
        }
        return windows
    }

    /// The next renewal on a configured billing day of the month (clamped to shorter months), at local
    /// midnight. For providers that report no billing date, like Google AI, or only an estimate, like Claude.
    public static func configuredRenewal(billingDay: Int?, now: Date = Date(), calendar: Calendar = .current) -> AgentQuotaRenewal? {
        guard let billingDay, (1...31).contains(billingDay) else { return nil }
        let today = calendar.dateComponents([.year, .month], from: now)
        guard var year = today.year, var month = today.month else { return nil }
        for _ in 0..<24 {
            guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                  let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
            if let candidate = calendar.date(from: DateComponents(year: year, month: month, day: min(billingDay, days.count))),
               candidate > now {
                return AgentQuotaRenewal(at: candidate, ends: false)
            }
            month += 1
            if month > 12 { month = 1; year += 1 }
        }
        return nil
    }

    // MARK: Readings from another Fleetlight

    /// Agent quota cards from another Fleetlight's phone feed (fleetlight-linux publishes them under
    /// `agents`, a Mac under `agentQuotas`). Only readings that worked are kept: a sign-in that failed
    /// there is no better than one that failed here. Cursor's card for The X Subscription is Grok's.
    public static func borrowedQuotas(feed: [String: Any]) -> (source: String?, quotas: [AgentQuota]) {
        let observer = feed["observer"] as? [String: Any]
        let source = ((observer?["name"] as? String) ?? (observer?["id"] as? String))?.trimmingCharacters(in: .whitespaces)
        let entries = ((feed["agents"] as? [Any]) ?? (feed["agentQuotas"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        var quotas: [AgentQuota] = []
        for entry in entries {
            guard var id = (entry["id"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) else { continue }
            let available = (entry["state"] as? String).map { $0 == "ok" } ?? (entry["isAvailable"] as? Bool ?? false)
            let plan = (entry["plan"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let profileAt = date(fromISO: entry["planCheckedAt"])
            let confirmedPlan = id == "claude" && plan != nil && profileAt != nil
            guard (available || confirmedPlan), entry["sourceName"] == nil else { continue }
            let windows: [AgentQuotaWindow] = (entry["windows"] as? [Any] ?? []).compactMap { item in
                guard let window = item as? [String: Any],
                      let remaining = number(window["remainingPercent"]) else { return nil }
                return AgentQuotaWindow(
                    label: (window["label"] as? String) ?? "window",
                    remainingPercent: max(0, min(100, Int(remaining.rounded()))),
                    resetAt: date(fromISO: window["resetAt"])
                )
            }
            let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent })
            let staleClaudeUsage = id == "claude" && entry["stale"] is String
            let hasUsage = available && tightest != nil && !staleClaudeUsage
            guard hasUsage || confirmedPlan else { continue }
            let name = (entry["name"] as? String) ?? id.capitalized
            if id == "cursor", name == "Grok" { id = "grok" }
            var renewal: AgentQuotaRenewal?
            if let at = date(fromISO: entry["renewalAt"]) {
                renewal = AgentQuotaRenewal(at: at, ends: entry["renewalEnds"] as? Bool ?? false,
                                            estimated: entry["renewalEstimated"] as? Bool ?? false)
            } else if let nested = entry["renewal"] as? [String: Any], let at = date(fromISO: nested["at"]) {
                renewal = AgentQuotaRenewal(at: at, ends: nested["ends"] as? Bool ?? false,
                                            estimated: nested["estimated"] as? Bool ?? false)
            }
            quotas.append(AgentQuota(
                id: id, name: name, isAvailable: hasUsage, plan: plan,
                remainingPercent: hasUsage ? tightest?.remainingPercent : nil,
                detail: hasUsage ? describe(windows) : (entry["stale"] as? String ?? entry["detail"] as? String ?? "Usage unavailable"),
                windows: hasUsage ? windows : [],
                renewal: renewal,
                checkedAt: (!hasUsage ? profileAt : nil) ?? date(fromISO: entry["checkedAt"]) ?? date(fromISO: feed["generatedAt"]) ?? Date(),
                pool: (entry["pool"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                sourceName: source?.isEmpty == false ? source : "another Fleetlight",
                planCheckedAt: profileAt, subscriptionStatus: entry["subscriptionStatus"] as? String
            ))
        }
        return (source, quotas)
    }

    /// Cards in the Linux app's order: Codex, Grok or Cursor, Claude, Google AI, then anything new.
    public static let cardOrder = ["codex", "grok", "cursor", "claude", "google"]

    /// This Mac's readings, with another Fleetlight's standing in where this Mac has no working sign-in.
    /// A reading made here wins; it borrows only a plan name or a billing date it could not learn itself,
    /// and a configured billing date over an estimated one. Borrowed readings older than `maxAge` are dropped.
    public static func merge(
        local: [AgentQuota],
        borrowed: [AgentQuota],
        hidden: Set<String> = [],
        maxAge: TimeInterval = 12 * 3600,
        now: Date = Date()
    ) -> [AgentQuota] {
        let fresh = borrowed.compactMap { quota -> AgentQuota? in
            if now.timeIntervalSince(quota.checkedAt) < maxAge { return quota }
            guard let at = quota.planCheckedAt, now.timeIntervalSince(at) < maxAge else { return nil }
            return AgentQuota(id: quota.id, name: quota.name, isAvailable: false, plan: quota.plan,
                              detail: "Usage unavailable", renewal: quota.renewal, checkedAt: at,
                              sourceName: quota.sourceName, planCheckedAt: at, subscriptionStatus: quota.subscriptionStatus)
        }
        var ids: [String] = []
        for id in cardOrder + local.map(\.id) + fresh.map(\.id) where !ids.contains(id) { ids.append(id) }
        return ids.compactMap { id -> AgentQuota? in
            guard !hidden.contains(id) else { return nil }
            let mine = local.first { $0.id == id }
            let theirs = fresh.first { $0.id == id }
            if id == "claude", let mine, let theirs, mine.plan != theirs.plan || mine.allowsRenewal != theirs.allowsRenewal {
                if let here = mine.planCheckedAt, here >= (theirs.planCheckedAt ?? .distantPast) { return mine }
                if theirs.planCheckedAt != nil { return theirs }
            }
            if let mine, mine.isAvailable {
                if !mine.allowsRenewal { return mine.with(plan: mine.plan, renewal: nil) }
                guard let theirs else { return mine }
                let renewal: AgentQuotaRenewal?
                if let own = mine.renewal, !(own.estimated && theirs.renewal.map { !$0.estimated } == true) {
                    renewal = own
                } else {
                    renewal = theirs.renewal ?? mine.renewal
                }
                return mine.with(plan: mine.plan ?? theirs.plan, renewal: renewal)
            }
            if let mine, let here = mine.planCheckedAt, theirs?.isAvailable != true,
               here >= (theirs?.planCheckedAt ?? .distantPast) { return mine }
            return theirs ?? mine
        }
    }

    // MARK: Layout

    /// A model's or group's own share of a window ("Fable" in "weekly Fable").
    public struct Share: Equatable, Sendable {
        public let name: String
        public let remainingPercent: Int

        public init(name: String, remainingPercent: Int) {
            self.name = name
            self.remainingPercent = remainingPercent
        }
    }

    /// One row of a quota card: a window, with the shares of it that have their own budget.
    public struct Row: Equatable, Sendable {
        public let window: AgentQuotaWindow
        public var extras: [Share]

        public init(window: AgentQuotaWindow, extras: [Share]) {
            self.window = window
            self.extras = extras
        }
    }

    /// Windows to draw, with "weekly Fable" or "5h Claude/GPT" folded into "weekly" or "5h" as an extra,
    /// so a card keeps one row per window. Mirrors fleetlight-linux `group_windows`.
    public static func rows(_ windows: [AgentQuotaWindow]) -> [Row] {
        let labels = Set(windows.map(\.label))
        func parent(_ label: String) -> (base: String, name: String)? {
            let parts = label.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, labels.contains(parts[0]) else { return nil }
            return (parts[0], parts[1])
        }
        var rows: [Row] = []
        var index: [String: Int] = [:]
        for window in windows where parent(window.label) == nil {
            index[window.label] = rows.count
            rows.append(Row(window: window, extras: []))
        }
        for window in windows {
            guard let (base, name) = parent(window.label), let row = index[base] else { continue }
            rows[row].extras.append(Share(name: name, remainingPercent: window.remainingPercent))
        }
        return rows
    }

    /// A plan's name, then shorter ones for a narrow card: "Max 5x $100" to "Max 5x",
    /// "X Subscription Premium" to "Premium", "Google AI Pro" to "AI Pro" and "Pro".
    public static func planWordings(_ plan: String) -> [String] {
        let bare = plan.split(separator: " ").filter { !$0.hasPrefix("$") }.joined(separator: " ")
        var google = bare
        if google.hasPrefix("Google ") { google.removeFirst("Google ".count) }
        var tier = google
        if tier.hasPrefix("AI ") { tier.removeFirst("AI ".count) }
        var subscription = bare
        if subscription.hasPrefix("X Subscription ") { subscription.removeFirst("X Subscription ".count) }
        var kept: [String] = []
        for text in [plan, bare, subscription, google, tier] where !text.isEmpty && !kept.contains(text) {
            kept.append(text)
        }
        return kept
    }

    // MARK: Presentation

    /// "80% 5h · 2h 10m · Tue" for one window, like the Linux app's quota cards.
    public static func describe(_ window: AgentQuotaWindow, now: Date = Date()) -> String {
        var text = "\(window.remainingPercent)% \(window.label)"
        if let resetAt = window.resetAt, resetAt > now {
            text += " · " + countdown(to: resetAt, from: now)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = resetAt.timeIntervalSince(now) > 6 * 86_400 ? "d MMM" : "EEE HH:mm"
            text += " · " + formatter.string(from: resetAt)
        }
        return text
    }

    public static func describe(_ windows: [AgentQuotaWindow], now: Date = Date()) -> String {
        windows.map { describe($0, now: now) }.joined(separator: " · ")
    }

    public static func countdown(to date: Date, from now: Date = Date()) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h" }
        return "\(max(minutes, 1))m"
    }

    public static func renewalText(_ renewal: AgentQuotaRenewal?) -> String? {
        guard let renewal else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMM"
        let when = formatter.string(from: renewal.at)
        if renewal.ends { return "ends \(when)" }
        return renewal.estimated ? "renews ~\(when)" : "renews \(when)"
    }
}
