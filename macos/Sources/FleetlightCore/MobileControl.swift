import Foundation

public struct MobileControlPairingDisplay: Codable, Equatable, Sendable {
    public let code: String
    public let expiresAt: Date

    public init(code: String, expiresAt: Date) {
        self.code = code
        self.expiresAt = expiresAt
    }
}

public struct MobileControlPairRequest: Codable, Equatable, Sendable {
    public let code: String
    public let deviceId: String
    public let deviceName: String

    public init(code: String, deviceId: String, deviceName: String) {
        self.code = code
        self.deviceId = deviceId
        self.deviceName = deviceName
    }
}

public struct MobileControlPairResponse: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let deviceId: String
    public let token: String
    public let controllerId: String
    public let controllerName: String
    public let pairedAt: Date

    public init(
        deviceId: String,
        token: String,
        controllerId: String,
        controllerName: String,
        pairedAt: Date = Date()
    ) {
        schemaVersion = 1
        self.deviceId = deviceId
        self.token = token
        self.controllerId = controllerId
        self.controllerName = controllerName
        self.pairedAt = pairedAt
    }
}

public enum MobileControlAction: String, Codable, CaseIterable, Sendable {
    case refreshHosts = "refresh-hosts"
    case codexCLI = "codex-cli"
    case codexMacApp = "codex-mac-app"
    case linuxOS = "linux-os"
    case restartLinux = "restart-linux"
}

public enum MobileControlActionPolicy {
    public static func acceptsTargetCount(action: MobileControlAction, count: Int) -> Bool {
        switch action {
        case .restartLinux:
            count == 1
        case .refreshHosts, .codexCLI, .codexMacApp, .linuxOS:
            count > 0
        }
    }

    public static func isSupported(
        action: MobileControlAction,
        hostIsOnline: Bool,
        supportsCodexDesktopApp: Bool,
        supportsLinuxUpdates: Bool
    ) -> Bool {
        switch action {
        case .refreshHosts:
            true
        case .codexCLI:
            true
        case .codexMacApp:
            supportsCodexDesktopApp
        case .linuxOS:
            supportsLinuxUpdates
        case .restartLinux:
            supportsLinuxUpdates
        }
    }

    public static func isEligible(
        action: MobileControlAction,
        hostIsOnline: Bool,
        supportsCodexDesktopApp: Bool,
        supportsLinuxUpdates: Bool,
        codexCliUpdateAvailable: Bool,
        codexMacAppUpdateAvailable: Bool,
        linuxUpdateAvailable: Bool,
        restartRequired: Bool
    ) -> Bool {
        switch action {
        case .refreshHosts:
            true
        case .codexCLI:
            codexCliUpdateAvailable
        case .codexMacApp:
            supportsCodexDesktopApp && codexMacAppUpdateAvailable
        case .linuxOS:
            supportsLinuxUpdates && linuxUpdateAvailable
        case .restartLinux:
            hostIsOnline && supportsLinuxUpdates && restartRequired
        }
    }
}

public struct MobileControlJobRequest: Codable, Equatable, Sendable {
    public let requestId: UUID
    public let action: MobileControlAction
    public let targetHostIds: [String]

    public init(requestId: UUID, action: MobileControlAction, targetHostIds: [String]) {
        self.requestId = requestId
        self.action = action
        self.targetHostIds = targetHostIds
    }
}

public struct MobileControlCheckRequest: Codable, Equatable, Sendable {
    public let requestId: UUID

    public init(requestId: UUID) {
        self.requestId = requestId
    }
}

public enum MobileControlJobState: String, Codable, Sendable {
    case queued
    case running
    case succeeded
    case partial
    case failed

    public var isTerminal: Bool {
        switch self {
        case .succeeded, .partial, .failed: true
        case .queued, .running: false
        }
    }
}

public struct MobileControlCheckProgressItem: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let category: String
    public let state: String
    public let detail: String

    public init(id: String, name: String, category: String, state: String, detail: String) {
        self.id = MobileControlCheckProgressPlan.boundedSanitized(id)
        self.name = MobileControlCheckProgressPlan.boundedSanitized(name)
        self.category = MobileControlCheckProgressPlan.boundedSanitized(category)
        self.state = MobileControlCheckProgressPlan.boundedSanitized(state)
        self.detail = MobileControlCheckProgressPlan.boundedSanitized(detail)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case category
        case state
        case detail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            category: try container.decode(String.self, forKey: .category),
            state: try container.decode(String.self, forKey: .state),
            detail: try container.decode(String.self, forKey: .detail)
        )
    }
}

public enum MobileControlCheckProgressPlan {
    public static let total = 3
    public static let stepIDs = ["fleet", "linux", "publishing"]
    public static let validStates: Set<String> = ["queued", "running", "succeeded", "partial", "failed"]
    private static let terminalStates: Set<String> = ["succeeded", "partial", "failed"]

    private static let definitions: [(id: String, name: String, category: String)] = [
        ("fleet", "Installed versions", "fleet"),
        ("linux", "Linux packages", "linux"),
        ("publishing", "Publish results", "publishing"),
    ]

    public static func initialItems() -> [MobileControlCheckProgressItem] {
        definitions.map {
            MobileControlCheckProgressItem(
                id: $0.id,
                name: $0.name,
                category: $0.category,
                state: "queued",
                detail: "Waiting"
            )
        }
    }

    public static func updating(
        _ items: [MobileControlCheckProgressItem]?,
        stepID: String,
        state: String,
        detail: String
    ) -> [MobileControlCheckProgressItem] {
        let current = normalized(items) ?? initialItems()
        return current.map { item in
            guard item.id == stepID else { return item }
            return MobileControlCheckProgressItem(
                id: item.id,
                name: item.name,
                category: item.category,
                state: validStates.contains(state) ? state : "queued",
                detail: detail
            )
        }
    }

    public static func completedCount(_ items: [MobileControlCheckProgressItem]?) -> Int {
        normalized(items)?.filter { terminalStates.contains($0.state) }.count ?? 0
    }

    public static func failingIncomplete(
        _ items: [MobileControlCheckProgressItem]?,
        detail: String
    ) -> [MobileControlCheckProgressItem] {
        var result = normalized(items) ?? initialItems()
        for stepID in stepIDs {
            guard let item = result.first(where: { $0.id == stepID }),
                  !terminalStates.contains(item.state) else { continue }
            result = updating(
                result,
                stepID: stepID,
                state: "failed",
                detail: detail
            )
        }
        return result
    }

    public static func normalized(
        _ items: [MobileControlCheckProgressItem]?
    ) -> [MobileControlCheckProgressItem]? {
        guard let items else { return nil }
        let indexed = Dictionary(
            items.prefix(12).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let result = definitions.map { definition -> MobileControlCheckProgressItem in
            let item = indexed[definition.id]
            return MobileControlCheckProgressItem(
                id: definition.id,
                name: definition.name,
                category: definition.category,
                state: item.map { validStates.contains($0.state) ? $0.state : "queued" } ?? "queued",
                detail: item?.detail ?? "Waiting"
            )
        }
        return Array(result.prefix(total))
    }

    static func boundedSanitized(_ value: String) -> String {
        let flattened = value.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return String(MobileFeedSanitizer.redact(flattened).prefix(240))
    }

    public static func boundedCompleted(_ value: Int?) -> Int? {
        value.map { min(total, max(0, $0)) }
    }
}

public struct MobileControlCheck: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: UUID
    public let requestId: UUID
    public var state: MobileControlJobState
    public var phase: String
    public var detail: String
    public var startedAt: Date?
    public var finishedAt: Date?
    public var completed: Int?
    public var total: Int?
    public var progress: [MobileControlCheckProgressItem]?

    public init(
        id: UUID = UUID(),
        requestId: UUID,
        state: MobileControlJobState = .queued,
        phase: String = "queued",
        detail: String = "Waiting to check for updates",
        startedAt: Date? = nil,
        finishedAt: Date? = nil,
        completed: Int? = 0,
        total: Int? = MobileControlCheckProgressPlan.total,
        progress: [MobileControlCheckProgressItem]? = MobileControlCheckProgressPlan.initialItems()
    ) {
        schemaVersion = 1
        self.id = id
        self.requestId = requestId
        self.state = state
        self.phase = phase
        self.detail = MobileFeedSanitizer.redact(detail)
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.progress = MobileControlCheckProgressPlan.normalized(progress)
        self.total = total == nil ? nil : MobileControlCheckProgressPlan.total
        self.completed = MobileControlCheckProgressPlan.boundedCompleted(completed)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case id
        case requestId
        case state
        case phase
        case detail
        case startedAt
        case finishedAt
        case completed
        case total
        case progress
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard decodedSchemaVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Unsupported mobile control check schema"
            )
        }
        let decodedProgress = try container.decodeIfPresent(
            [MobileControlCheckProgressItem].self,
            forKey: .progress
        )
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            requestId: try container.decode(UUID.self, forKey: .requestId),
            state: try container.decode(MobileControlJobState.self, forKey: .state),
            phase: try container.decode(String.self, forKey: .phase),
            detail: try container.decode(String.self, forKey: .detail),
            startedAt: try container.decodeIfPresent(Date.self, forKey: .startedAt),
            finishedAt: try container.decodeIfPresent(Date.self, forKey: .finishedAt),
            completed: try container.decodeIfPresent(Int.self, forKey: .completed),
            total: try container.decodeIfPresent(Int.self, forKey: .total),
            progress: decodedProgress
        )
    }
}

public enum MobileControlCheckAcceptance: Equatable, Sendable {
    case accept
    case replay
    case busy
}

public enum MobileControlCheckPolicy {
    public static func idempotencyKeyMatches(requestId: UUID, header: String?) -> Bool {
        guard let header else { return false }
        return UUID(uuidString: header) == requestId
    }

    public static func acceptance(hasExistingRequest: Bool, controllerBusy: Bool) -> MobileControlCheckAcceptance {
        if hasExistingRequest { return .replay }
        return controllerBusy ? .busy : .accept
    }

    public static func terminalState(successfulSources: Int, failedSources: Int) -> MobileControlJobState {
        if failedSources == 0 { return .succeeded }
        return successfulSources > 0 ? .partial : .failed
    }
}

public struct MobileControlCheckCompletion: Equatable, Sendable {
    public let state: MobileControlJobState
    public let detail: String

    public init(successfulSources: Int, failedSources: Int, feedPublished: Bool) {
        let successful = max(0, successfulSources)
        let failed = max(0, failedSources)
        let effectiveSourceFailures = failed + (successful == 0 && failed == 0 ? 1 : 0)
        state = MobileControlCheckPolicy.terminalState(
            successfulSources: successful,
            failedSources: effectiveSourceFailures + (feedPublished ? 0 : 1)
        )

        if successful == 0 {
            detail = feedPublished
                ? "Update check failed; no update source returned a usable result"
                : "Update check failed and the refreshed mobile feed could not be published"
        } else if !feedPublished {
            detail = failed == 0
                ? "Checks finished · fresh status couldn't be published"
                : "Some checks couldn't complete · fresh status couldn't be published"
        } else if failed > 0 {
            detail = "Fresh results published · some checks couldn't complete"
        } else {
            detail = "Update check complete"
        }
    }
}

public enum MobileControlCheckFreshness {
    public static func hostSucceeded(
        state: HostState,
        checkedAt: Date?,
        checkStartedAt: Date
    ) -> Bool {
        state == .online && checkedAt.map { $0 >= checkStartedAt } == true
    }

    public static func releaseSucceeded(
        failed: Bool,
        checkedAt: Date?,
        checkStartedAt: Date
    ) -> Bool {
        !failed && checkedAt.map { $0 >= checkStartedAt } == true
    }

    public static func linuxSucceeded(
        state: LinuxUpdateState?,
        checkedAt: Date?,
        checkStartedAt: Date
    ) -> Bool {
        guard checkedAt.map({ $0 >= checkStartedAt }) == true else { return false }
        return state == .current || state == .updateAvailable
    }
}

public enum MobileControlCheckInterruption {
    public static let detail = "The controller restarted before the update check completed"
}

public enum MobileControlCheckRetention {
    public static let terminalLimit = 100

    public static func retained(
        _ checksNewestFirst: [MobileControlCheck],
        terminalLimit: Int = terminalLimit
    ) -> [MobileControlCheck] {
        let limit = max(0, terminalLimit)
        var retainedTerminalCount = 0
        return checksNewestFirst.filter { check in
            guard check.state.isTerminal else { return true }
            guard retainedTerminalCount < limit else { return false }
            retainedTerminalCount += 1
            return true
        }
    }
}

public enum MobileControlCheckRoute {
    public static let collectionPath = "/control/v1/checks"
    public static let prefixedCollectionPath = "/fleetlight/control/v1/checks"

    public static func checkID(fromCanonicalPath path: String) -> UUID? {
        let prefix = collectionPath + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let rawID = String(path.dropFirst(prefix.count))
        guard !rawID.isEmpty, !rawID.contains("/") else { return nil }
        return UUID(uuidString: rawID)
    }

    public static func requiresAuthentication(path: String) -> Bool {
        path == collectionPath
            || path == prefixedCollectionPath
            || path.hasPrefix(collectionPath + "/")
            || path.hasPrefix(prefixedCollectionPath + "/")
    }
}

public struct MobileControlHostProgress: Codable, Equatable, Sendable {
    public let hostId: String
    public let phase: String
    public let detail: String

    public init(hostId: String, phase: String, detail: String) {
        self.hostId = hostId
        self.phase = phase
        self.detail = detail
    }
}

public enum MobileControlProgressMapper {
    public static func map(hostId: String, phase: String?, detail: String?) -> MobileControlHostProgress {
        MobileControlHostProgress(
            hostId: hostId,
            phase: phase ?? "queued",
            detail: MobileFeedSanitizer.redact(detail ?? "Waiting")
        )
    }

    public static func isTerminal(_ progress: MobileControlHostProgress) -> Bool {
        ["succeeded", "offline", "failed"].contains(progress.phase)
    }
}

public enum MobileControlRefreshProgress {
    public static func completed(
        hostId: String,
        state: HostState,
        checkedAt: Date?,
        startedAt: Date
    ) -> MobileControlHostProgress {
        guard let checkedAt, checkedAt >= startedAt else {
            return MobileControlHostProgress(
                hostId: hostId,
                phase: "failed",
                detail: "A fresh probe result was not recorded"
            )
        }

        let stateLabel: String
        switch state {
        case .online: stateLabel = "Online"
        case .unreachable: stateLabel = "Offline"
        case .checking: stateLabel = "Checking"
        case .waking: stateLabel = "Waking"
        }
        return MobileControlHostProgress(
            hostId: hostId,
            phase: "succeeded",
            detail: "Fresh result · \(stateLabel)"
        )
    }

    public static func publicationFailed(hostId: String) -> MobileControlHostProgress {
        MobileControlHostProgress(
            hostId: hostId,
            phase: "failed",
            detail: "Fresh probe completed, but the mobile feed could not be published"
        )
    }
}

public enum MobileControlLinuxRestartDecision: Equatable, Sendable {
    case proceed
    case skipNoLongerRequired
    case failOffline
    case failVerification
}

public enum MobileControlLinuxRestartPreflight {
    public static func decision(
        for status: LinuxRestartRequirementStatus
    ) -> MobileControlLinuxRestartDecision {
        switch status {
        case .required:
            .proceed
        case .notRequired:
            .skipNoLongerRequired
        case .offline:
            .failOffline
        case .unsupported, .failed:
            .failVerification
        }
    }

    public static func postflightIsVerified(_ state: LinuxUpdateState) -> Bool {
        state == .current || state == .updateAvailable
    }
}

public enum MobileControlInterruption {
    public static func detail(for action: MobileControlAction) -> String {
        switch action {
        case .refreshHosts:
            "Controller restarted before fresh results were published"
        case .restartLinux:
            "Controller restarted; restart outcome unknown — verify before retrying"
        case .codexCLI, .codexMacApp, .linuxOS:
            "Not completed because the controller restarted"
        }
    }
}

public struct MobileControlJob: Codable, Equatable, Sendable {
    public let id: UUID
    public let requestId: UUID
    public let action: MobileControlAction
    public let targetHostIds: [String]
    public var state: MobileControlJobState
    public let createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?
    public var completed: Int
    public let total: Int
    public var progress: [MobileControlHostProgress]

    public init(
        id: UUID = UUID(),
        requestId: UUID,
        action: MobileControlAction,
        targetHostIds: [String],
        state: MobileControlJobState = .queued,
        createdAt: Date = Date(),
        startedAt: Date? = nil,
        finishedAt: Date? = nil,
        completed: Int = 0,
        progress: [MobileControlHostProgress] = []
    ) {
        self.id = id
        self.requestId = requestId
        self.action = action
        self.targetHostIds = targetHostIds
        self.state = state
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.completed = completed
        total = targetHostIds.count
        self.progress = progress
    }
}

public struct MobileControlHostCapability: Codable, Equatable, Sendable {
    public let hostId: String
    public let hostName: String
    public let state: String
    public let actions: [MobileControlAction]
    public let codexCliUpdateAvailable: Bool
    public let codexMacAppUpdateAvailable: Bool
    public let codexDesktopAppPlatform: String?
    public let codexDesktopAppProvider: String?
    public let codexDesktopAppVersion: String?
    public let codexDesktopAppAvailableVersion: String?
    public let codexDesktopAppUpdateAvailable: Bool?
    public let codexDesktopAppState: String?
    public let codexDesktopAppCheckedAt: Date?
    public let linuxUpdateAvailable: Bool
    public let restartRequired: Bool
    public let linuxCheckedAt: Date?

    public init(
        hostId: String,
        hostName: String,
        state: String,
        actions: [MobileControlAction],
        codexCliUpdateAvailable: Bool,
        codexMacAppUpdateAvailable: Bool,
        linuxUpdateAvailable: Bool,
        restartRequired: Bool,
        linuxCheckedAt: Date? = nil,
        codexDesktopAppPlatform: String? = nil,
        codexDesktopAppProvider: String? = nil,
        codexDesktopAppVersion: String? = nil,
        codexDesktopAppAvailableVersion: String? = nil,
        codexDesktopAppUpdateAvailable: Bool? = nil,
        codexDesktopAppState: String? = nil,
        codexDesktopAppCheckedAt: Date? = nil
    ) {
        self.hostId = hostId
        self.hostName = hostName
        self.state = state
        self.actions = actions
        self.codexCliUpdateAvailable = codexCliUpdateAvailable
        self.codexMacAppUpdateAvailable = codexMacAppUpdateAvailable
        self.linuxUpdateAvailable = linuxUpdateAvailable
        self.restartRequired = restartRequired
        self.linuxCheckedAt = linuxCheckedAt
        self.codexDesktopAppPlatform = codexDesktopAppPlatform
        self.codexDesktopAppProvider = codexDesktopAppProvider
        self.codexDesktopAppVersion = codexDesktopAppVersion
        self.codexDesktopAppAvailableVersion = codexDesktopAppAvailableVersion
        self.codexDesktopAppUpdateAvailable = codexDesktopAppUpdateAvailable
        self.codexDesktopAppState = codexDesktopAppState
        self.codexDesktopAppCheckedAt = codexDesktopAppCheckedAt
    }
}

public struct MobileControlStatus: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let controllerId: String
    public let controllerName: String
    public let appVersion: String
    public let commandAuthorityEnabled: Bool
    public let jobJournalAvailable: Bool
    public let pairedDeviceCount: Int
    public let busy: Bool
    public let activeJobId: UUID?
    public let checkingUpdates: Bool
    public let activeCheckId: UUID?
    public let latestCodexCliVersion: String?
    public let codexCliCheckedAt: Date?
    public let codexCliCheckFailed: Bool
    public let latestCodexMacAppVersion: String?
    public let latestCodexMacAppBuild: String?
    public let codexMacAppCheckedAt: Date?
    public let codexMacAppCheckFailed: Bool
    public let latestCodexDesktopAppVersion: String?
    public let latestCodexDesktopAppBuild: String?
    public let codexDesktopAppCheckedAt: Date?
    public let codexDesktopAppCheckFailed: Bool?
    public let capabilities: [MobileControlHostCapability]
    public let recentJobs: [MobileControlJob]

    public init(
        generatedAt: Date = Date(),
        controllerId: String,
        controllerName: String,
        appVersion: String,
        commandAuthorityEnabled: Bool,
        jobJournalAvailable: Bool,
        pairedDeviceCount: Int,
        busy: Bool,
        activeJobId: UUID?,
        checkingUpdates: Bool = false,
        activeCheckId: UUID? = nil,
        latestCodexCliVersion: String? = nil,
        codexCliCheckedAt: Date? = nil,
        codexCliCheckFailed: Bool = false,
        latestCodexMacAppVersion: String? = nil,
        latestCodexMacAppBuild: String? = nil,
        codexMacAppCheckedAt: Date? = nil,
        codexMacAppCheckFailed: Bool = false,
        latestCodexDesktopAppVersion: String? = nil,
        latestCodexDesktopAppBuild: String? = nil,
        codexDesktopAppCheckedAt: Date? = nil,
        codexDesktopAppCheckFailed: Bool? = nil,
        capabilities: [MobileControlHostCapability],
        recentJobs: [MobileControlJob]
    ) {
        schemaVersion = 1
        self.generatedAt = generatedAt
        self.controllerId = controllerId
        self.controllerName = controllerName
        self.appVersion = appVersion
        self.commandAuthorityEnabled = commandAuthorityEnabled
        self.jobJournalAvailable = jobJournalAvailable
        self.pairedDeviceCount = pairedDeviceCount
        self.busy = busy
        self.activeJobId = activeJobId
        self.checkingUpdates = checkingUpdates
        self.activeCheckId = activeCheckId
        self.latestCodexCliVersion = latestCodexCliVersion
        self.codexCliCheckedAt = codexCliCheckedAt
        self.codexCliCheckFailed = codexCliCheckFailed
        self.latestCodexMacAppVersion = latestCodexMacAppVersion
        self.latestCodexMacAppBuild = latestCodexMacAppBuild
        self.codexMacAppCheckedAt = codexMacAppCheckedAt
        self.codexMacAppCheckFailed = codexMacAppCheckFailed
        self.latestCodexDesktopAppVersion = latestCodexDesktopAppVersion
        self.latestCodexDesktopAppBuild = latestCodexDesktopAppBuild
        self.codexDesktopAppCheckedAt = codexDesktopAppCheckedAt
        self.codexDesktopAppCheckFailed = codexDesktopAppCheckFailed
        self.capabilities = capabilities
        self.recentJobs = recentJobs
    }
}

public struct MobileControlAPIErrorBody: Codable, Equatable, Sendable {
    public struct Detail: Codable, Equatable, Sendable {
        public let code: String
        public let message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }

    public let schemaVersion: Int
    public let error: Detail

    public init(code: String, message: String) {
        schemaVersion = 1
        error = Detail(code: code, message: message)
    }
}

public struct MobileControlHTTPRequest: Equatable, Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

public enum MobileControlHTTPParseError: String, Equatable, Sendable {
    case malformedRequest
    case headersTooLarge
    case bodyTooLarge
    case unsupportedTransferEncoding
}

public enum MobileControlHTTPParseResult: Equatable, Sendable {
    case incomplete
    case complete(MobileControlHTTPRequest)
    case failure(MobileControlHTTPParseError)
}

public enum MobileControlHTTPRequestParser {
    public static let maximumHeaderBytes = 16 * 1_024
    public static let maximumBodyBytes = 32 * 1_024
    public static let maximumRequestBytes = maximumHeaderBytes + maximumBodyBytes + 4

    public static func parse(_ data: Data) -> MobileControlHTTPParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else {
            return data.count > maximumHeaderBytes ? .failure(.headersTooLarge) : .incomplete
        }
        let headerLength = headerRange.lowerBound
        guard headerLength <= maximumHeaderBytes,
              let headerText = String(data: data[..<headerRange.lowerBound], encoding: .utf8) else {
            return .failure(headerLength > maximumHeaderBytes ? .headersTooLarge : .malformedRequest)
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .failure(.malformedRequest) }
        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count == 3,
              requestParts[2] == "HTTP/1.1" || requestParts[2] == "HTTP/1.0" else {
            return .failure(.malformedRequest)
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .failure(.malformedRequest) }
            let name = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, headers[name] == nil else { return .failure(.malformedRequest) }
            headers[name] = value
        }

        if let transferEncoding = headers["transfer-encoding"],
           !transferEncoding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.unsupportedTransferEncoding)
        }
        let contentLength: Int
        if let rawLength = headers["content-length"] {
            guard let parsed = Int(rawLength), parsed >= 0 else { return .failure(.malformedRequest) }
            contentLength = parsed
        } else {
            contentLength = 0
        }
        guard contentLength <= maximumBodyBytes else { return .failure(.bodyTooLarge) }

        let bodyStart = headerRange.upperBound
        let expectedLength = bodyStart + contentLength
        guard expectedLength <= maximumRequestBytes else { return .failure(.bodyTooLarge) }
        guard data.count >= expectedLength else { return .incomplete }
        guard data.count == expectedLength else { return .failure(.malformedRequest) }

        return .complete(MobileControlHTTPRequest(
            method: String(requestParts[0]),
            path: String(requestParts[1]),
            headers: headers,
            body: Data(data[bodyStart..<expectedLength])
        ))
    }
}
