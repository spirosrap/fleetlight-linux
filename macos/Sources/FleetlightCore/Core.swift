import Darwin
import Foundation

public enum HostState: String, Codable, Sendable {
    case checking
    case online
    case waking
    case unreachable
}

public enum FleetlightVersion {
    public static func displayLabel(version: String?, build: String?) -> String {
        let version = version?.trimmingCharacters(in: .whitespacesAndNewlines)
        let build = build?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch (version?.isEmpty == false ? version : nil, build?.isEmpty == false ? build : nil) {
        case let (.some(version), .some(build)):
            return "v\(version) (\(build))"
        case let (.some(version), .none):
            return "v\(version)"
        case let (.none, .some(build)):
            return "Build \(build)"
        case (.none, .none):
            return "Development"
        }
    }

    public static var currentDisplayLabel: String {
        displayLabel(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }
}

public enum SettingsWindowPresentationStep: Equatable, Sendable {
    case createWindow
    case showWindow
    case activateApplication
    case orderFront
    case repeatAfterCurrentEvent
}

public enum SettingsWindowPresentationPolicy {
    /// Menu-bar-only apps need to own and activate their auxiliary windows.
    /// Repeating the front-ordering work on the next main-loop turn prevents
    /// the closing MenuBarExtra panel from reclaiming focus after the click.
    public static func steps(hasReusableWindow: Bool) -> [SettingsWindowPresentationStep] {
        (hasReusableWindow ? [] : [.createWindow]) + [
            .showWindow,
            .activateApplication,
            .orderFront,
            .repeatAfterCurrentEvent,
        ]
    }
}

public enum LaunchAtLoginRegistrationStatus: Equatable, Sendable {
    case enabled
    case notRegistered
    case requiresApproval
    case unavailable
}

public enum LaunchAtLoginReconciliationAction: Equatable, Sendable {
    case none
    case register
    case unregister
}

public enum LaunchAtLoginPolicy {
    /// Older Fleetlight builds did not persist intent. Treat those existing
    /// installations as enabled, while retaining every explicit opt-out made
    /// after the preference was introduced.
    public static func desiredEnabled(storedPreference: Bool?) -> Bool {
        storedPreference ?? true
    }

    public static func reconciliationAction(
        desiredEnabled: Bool,
        status: LaunchAtLoginRegistrationStatus
    ) -> LaunchAtLoginReconciliationAction {
        if desiredEnabled {
            switch status {
            case .notRegistered:
                return .register
            case .enabled, .requiresApproval, .unavailable:
                return .none
            }
        }

        switch status {
        case .enabled, .requiresApproval:
            return .unregister
        case .notRegistered, .unavailable:
            return .none
        }
    }

    public static func statusLabel(
        desiredEnabled: Bool,
        status: LaunchAtLoginRegistrationStatus
    ) -> String {
        if !desiredEnabled {
            switch status {
            case .enabled:
                return "Enabled · could not disable"
            case .requiresApproval:
                return "Pending approval · could not remove"
            case .notRegistered, .unavailable:
                return "Disabled"
            }
        }

        switch status {
        case .enabled:
            return "Enabled"
        case .notRegistered:
            return "Not registered"
        case .requiresApproval:
            return "Approval required in System Settings"
        case .unavailable:
            return "Unavailable for this app"
        }
    }
}

public struct LaunchAtLoginAgentSpecification: Equatable, Sendable {
    public let label: String
    public let programArguments: [String]

    public init(label: String, programArguments: [String]) {
        self.label = label
        self.programArguments = programArguments
    }
}

public enum LaunchAtLoginAgentPolicy {
    public static func specification(
        bundleIdentifier: String?,
        applicationPath: String
    ) -> LaunchAtLoginAgentSpecification? {
        guard let bundleIdentifier = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleIdentifier.isEmpty,
              applicationPath.hasSuffix(".app") else { return nil }
        return LaunchAtLoginAgentSpecification(
            label: "\(bundleIdentifier).startup",
            programArguments: ["/usr/bin/open", "-g", applicationPath]
        )
    }
}

public enum FleetObserver {
    public static func displayName(localizedName: String?, hostname: String?) -> String {
        for candidate in [localizedName, hostname] {
            guard let candidate else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            return trimmed.split(separator: ".", maxSplits: 1).first.map(String.init) ?? trimmed
        }
        return "This Mac"
    }

    public static var currentDisplayName: String {
        displayName(
            localizedName: Host.current().localizedName,
            hostname: ProcessInfo.processInfo.hostName
        )
    }
}

public enum ServiceState: String, Codable, Sendable {
    case healthy
    case degraded
    case stopped
    case unavailable

    public var needsAttention: Bool { self != .healthy }
}

public enum ServiceKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case tailscale
    case docker
    case plex
    case samba
    case qbitVPN = "qbit-vpn"
    case udacity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tailscale: "Tailscale"
        case .docker: "Docker"
        case .plex: "Plex"
        case .samba: "Samba"
        case .qbitVPN: "qBittorrent VPN"
        case .udacity: "Udacity Automation"
        }
    }

    public var systemImage: String {
        switch self {
        case .tailscale: "point.3.connected.trianglepath.dotted"
        case .docker: "shippingbox"
        case .plex: "play.rectangle"
        case .samba: "externaldrive.connected.to.line.below"
        case .qbitVPN: "lock.shield"
        case .udacity: "checkmark.circle"
        }
    }
}

public struct ServiceSnapshot: Identifiable, Equatable, Sendable {
    public let kind: ServiceKind
    public let state: ServiceState
    public let detail: String

    public var id: String { kind.rawValue }

    public init(kind: ServiceKind, state: ServiceState, detail: String) {
        self.kind = kind
        self.state = state
        self.detail = detail
    }
}

public struct SSHRoute: Identifiable, Hashable, Codable, Sendable {
    public let alias: String
    public let displayName: String

    public var id: String { alias }

    public init(alias: String, displayName: String) {
        self.alias = alias
        self.displayName = displayName
    }
}

public enum SSHMultiplexing {
    private static let controlDirectoryPath = makeControlDirectory()

    public static func controlPathPattern() -> String? {
        guard let controlDirectoryPath,
              ensureControlDirectory(atPath: controlDirectoryPath) else { return nil }
        return URL(fileURLWithPath: controlDirectoryPath).appendingPathComponent("%C").path
    }

    public static func retireArguments(routeAlias: String) -> [String]? {
        guard let controlPath = controlPathPattern() else { return nil }
        return [
            "-S", controlPath,
            "-O", "exit",
            "-o", "BatchMode=yes",
            "-o", "ClearAllForwardings=yes",
            "--", routeAlias,
        ]
    }

    public static func retirementSucceeded(_ result: CommandResult) -> Bool {
        result.exitCode == 0 && !result.timedOut
    }

    /// The local control socket failed before the read-only probe reached the host.
    public static func shouldRetryProbeUnpooled(_ result: CommandResult) -> Bool {
        result.exitCode == 255 && !result.timedOut && result.stdout.isEmpty
            && result.stderr.contains("mux_client_request_session: send fds failed")
    }

    private static func makeControlDirectory() -> String? {
        let uid = getuid()
        pruneEmptyControlDirectories(ownedBy: uid)
        let nonce = UUID().uuidString.prefix(8).lowercased()
        let path = "/tmp/fl-\(uid)-\(nonce)"
        return ensureControlDirectory(atPath: path) ? path : nil
    }

    private static func ensureControlDirectory(atPath path: String) -> Bool {
        var metadata = stat()
        if lstat(path, &metadata) != 0 {
            guard errno == ENOENT, mkdir(path, S_IRWXU) == 0 else { return false }
            guard lstat(path, &metadata) == 0 else { return false }
        }
        guard metadata.st_uid == getuid(),
              metadata.st_mode & S_IFMT == S_IFDIR else { return false }
        return chmod(path, S_IRWXU) == 0
    }

    private static func pruneEmptyControlDirectories(ownedBy uid: uid_t) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/tmp") else { return }
        let prefix = "fl-\(uid)-"
        let cutoff = Date().addingTimeInterval(-10 * 60).timeIntervalSince1970
        for name in names where name.hasPrefix(prefix) {
            let path = "/tmp/\(name)"
            var metadata = stat()
            guard lstat(path, &metadata) == 0,
                  metadata.st_uid == uid,
                  metadata.st_mode & S_IFMT == S_IFDIR,
                  Double(metadata.st_mtimespec.tv_sec) < cutoff,
                  (try? FileManager.default.contentsOfDirectory(atPath: path).isEmpty) == true else {
                continue
            }
            _ = rmdir(path)
        }
    }
}

public enum SSHCommandArguments {
    public static func build(
        routeAlias: String,
        command: String,
        connectTimeout: Int,
        serverAliveInterval: Int,
        serverAliveCountMax: Int,
        persistSeconds: Int = 120,
        multiplex: Bool = true
    ) -> [String] {
        var arguments = [
            "-T",
            "-o", "BatchMode=yes",
            "-o", "ClearAllForwardings=yes",
            "-o", "ConnectTimeout=\(connectTimeout)",
            "-o", "ConnectionAttempts=1",
            "-o", "ForwardAgent=no",
            "-o", "RequestTTY=no",
            "-o", "ServerAliveInterval=\(serverAliveInterval)",
            "-o", "ServerAliveCountMax=\(serverAliveCountMax)",
        ]
        if multiplex, let controlPath = SSHMultiplexing.controlPathPattern() {
            arguments += [
                "-o", "ControlMaster=auto",
                "-o", "ControlPersist=\(persistSeconds)",
                "-o", "ControlPath=\(controlPath)",
            ]
        } else if !multiplex {
            arguments += [
                "-o", "ControlMaster=no",
                "-o", "ControlPersist=no",
                "-o", "ControlPath=none",
            ]
        }
        arguments += ["--", routeAlias, command]
        return arguments
    }
}

public enum CodexDesktopAppPlatform: String, Codable, CaseIterable, Sendable {
    case macOS = "macos"
    case linux

    public var displayName: String {
        switch self {
        case .macOS: "macOS"
        case .linux: "Linux"
        }
    }

    public var updateProvider: CodexDesktopAppUpdateProvider {
        switch self {
        case .macOS: .macOSAppcast
        case .linux: .linuxAPT
        }
    }
}

public enum CodexDesktopAppUpdateProvider: String, Codable, CaseIterable, Sendable {
    case macOSAppcast = "macos-appcast"
    case linuxAPT = "linux-apt"
    case linuxPacman = "linux-pacman"

    public var displayName: String {
        switch self {
        case .macOSAppcast: "Signed macOS appcast"
        case .linuxAPT: "OpenAI APT repository"
        case .linuxPacman: "Configured pacman repository"
        }
    }

    public var isLinuxPackageProvider: Bool {
        switch self {
        case .linuxAPT, .linuxPacman: true
        case .macOSAppcast: false
        }
    }
}

public enum CodexDesktopAppLinuxSigningKeyPolicy {
    public static let expectedPrimaryFingerprint = "3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4"

    public static func hasExactPrimaryFingerprintSet(
        _ fingerprints: [String],
        expectedFingerprint: String = expectedPrimaryFingerprint
    ) -> Bool {
        let normalized = Set(fingerprints.compactMap { raw -> String? in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return value.isEmpty ? nil : value
        })
        return normalized == Set([expectedFingerprint.uppercased()])
    }
}

public enum CodexDesktopAppLinuxSourcePolicy {
    private static let requiredFields: Set<String> = [
        "types", "uris", "suites", "components", "architectures", "signed-by",
    ]
    private static let allowedFields = requiredFields.union(["x-repolib-name"])

    public static func validatesDeb822Schema(_ contents: String) -> Bool {
        var stanzas: [[String: String]] = []
        var fields: [String: String] = [:]

        func finishStanza() {
            guard !fields.isEmpty else { return }
            stanzas.append(fields)
            fields.removeAll(keepingCapacity: true)
        }

        for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.last == "\r" ? rawLine.dropLast() : rawLine[...]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                finishStanza()
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
            guard line.first != " ", line.first != "\t",
                  let separator = line.firstIndex(of: ":") else { return false }
            let field = line[..<separator].lowercased()
            let value = line[line.index(after: separator)...]
                .trimmingCharacters(in: .whitespaces)
            guard allowedFields.contains(field), !value.isEmpty, fields[field] == nil else {
                return false
            }
            fields[field] = value
        }
        finishStanza()
        guard stanzas.count == 1 else { return false }
        return requiredFields.isSubset(of: Set(stanzas[0].keys))
    }

    public static func shellValidationAssignment(
        sourceVariable: String,
        resultVariable: String
    ) -> String {
        """
        \(resultVariable)=$(awk '
        function finish_stanza() {
          if (in_stanza) { stanzas++; in_stanza = 0 }
        }
        BEGIN {
          valid = 1
          allowed["types"] = allowed["uris"] = allowed["suites"] = 1
          allowed["components"] = allowed["architectures"] = allowed["signed-by"] = 1
          allowed["x-repolib-name"] = 1
        }
        {
          line = $0
          sub(/\\r$/, "", line)
          if (line ~ /^[[:space:]]*$/) { finish_stanza(); next }
          if (line ~ /^[[:space:]]*#/) { next }
          if (line ~ /^[ \\t]/) { valid = 0; next }
          separator = index(line, ":")
          if (separator <= 1) { valid = 0; next }
          field = tolower(substr(line, 1, separator - 1))
          value = substr(line, separator + 1)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
          if (!(field in allowed) || value == "" || seen[field]++) { valid = 0; next }
          in_stanza = 1
        }
        END {
          finish_stanza()
          complete = seen["types"] && seen["uris"] && seen["suites"] &&
                     seen["components"] && seen["architectures"] && seen["signed-by"]
          print (valid && stanzas == 1 && complete) ? "valid" : "invalid"
        }' "$\(sourceVariable)" 2>/dev/null)
        """
    }
}

public enum CodexDesktopAppLinuxFileTrustPolicy {
    public static func isSecure(
        ownerUID: UInt32,
        mode: UInt16,
        isRegularFile: Bool,
        isSymbolicLink: Bool
    ) -> Bool {
        ownerUID == 0 && isRegularFile && !isSymbolicLink && mode & 0o022 == 0
    }

    public static func shellValidationFunction(functionName: String) -> String {
        """
        \(functionName)() {
          secure_path=$1
          [ -f "$secure_path" ] && [ ! -L "$secure_path" ] || return 1
          secure_owner=$(stat -c %u -- "$secure_path" 2>/dev/null) || return 1
          secure_mode=$(stat -c %a -- "$secure_path" 2>/dev/null) || return 1
          [ "$secure_owner" = 0 ] || return 1
          [ $((0$secure_mode & 0022)) -eq 0 ] || return 1
        }
        """
    }
}

public enum CodexDesktopAppLinuxInstallationPolicy {
    public static func validatesOfficialMetadata(
        _ contents: String,
        installedVersion: String
    ) -> Bool {
        guard let data = contents.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return object["codexAppBrand"] as? String == "chatgpt"
            && object["codexBuildFlavor"] as? String == "prod"
            && object["version"] as? String == installedVersion
    }

    public static func shellValidationFunction(functionName: String) -> String {
        """
        \(functionName)() {
          expected_install_version=$1
          installed_status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)
          [ "$installed_status" = 'install ok installed' ] || return 1
          [ -x /usr/lib/chatgpt/ChatGPT ] || return 1
          install_metadata=/usr/lib/chatgpt/resources/linux-package-metadata.json
          install_metadata_version=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p' "$install_metadata" 2>/dev/null | head -n 1)
          [ "$install_metadata_version" = "$expected_install_version" ] || return 1
          grep -Eq '"codexAppBrand"[[:space:]]*:[[:space:]]*"chatgpt"' "$install_metadata" 2>/dev/null || return 1
          grep -Eq '"codexBuildFlavor"[[:space:]]*:[[:space:]]*"prod"' "$install_metadata" 2>/dev/null || return 1
          install_verify_output=$(dpkg -V "$package" 2>&1)
          install_verify_status=$?
          [ "$install_verify_status" -eq 0 ] && [ -z "$install_verify_output" ]
        }
        """
    }
}

public enum CodexDesktopAppLinuxPacmanInstallationPolicy {
    public static let packageID = "openai-codex-desktop"

    public static func applicationVersion(fromPackageVersion raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withoutEpoch = trimmed.split(separator: ":", maxSplits: 1).last.map(String.init) ?? trimmed
        guard let separator = withoutEpoch.lastIndex(of: "-") else { return nil }
        let version = String(withoutEpoch[..<separator])
        return version.isEmpty ? nil : version
    }

    public static func shellValidationFunction(functionName: String, requirePackageIntegrity: Bool = true) -> String {
        """
        \(functionName)() {
          expected_package_version=$1
          expected_app_version=$2
          installed_package_version=$(pacman -Q "$package" 2>/dev/null | awk 'NF >= 2 {print $2; exit}')
          [ "$installed_package_version" = "$expected_package_version" ] || return 1
          [ -x /usr/lib/chatgpt/ChatGPT ] && [ -x /usr/bin/chatgpt ] || return 1
          [ "$(pacman -Qoq /usr/lib/chatgpt/ChatGPT 2>/dev/null)" = "$package" ] || return 1
          [ "$(pacman -Qoq /usr/bin/chatgpt 2>/dev/null)" = "$package" ] || return 1
          install_metadata=/usr/lib/chatgpt/resources/linux-package-metadata.json
          [ "$(pacman -Qoq "$install_metadata" 2>/dev/null)" = "$package" ] || return 1
          install_metadata_version=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p' "$install_metadata" 2>/dev/null | head -n 1)
          [ "$install_metadata_version" = "$expected_app_version" ] || return 1
          grep -Eq '"codexAppBrand"[[:space:]]*:[[:space:]]*"chatgpt"' "$install_metadata" 2>/dev/null || return 1
          grep -Eq '"codexBuildFlavor"[[:space:]]*:[[:space:]]*"prod"' "$install_metadata" 2>/dev/null || return 1
          \(requirePackageIntegrity ? "pacman -Qkk \"$package\" >/dev/null 2>&1" : "return 0")
        }
        """
    }
}

public struct FleetHost: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let displayName: String
    public let systemImage: String
    public let isLocal: Bool
    public let canWake: Bool
    public let isFleetlightObserver: Bool
    public let supportsCodexDesktopApp: Bool
    public let codexDesktopAppPlatform: CodexDesktopAppPlatform?
    public let supportsLinuxUpdates: Bool
    public let services: [ServiceKind]
    public let routes: [SSHRoute]

    public init(
        id: String,
        displayName: String,
        systemImage: String,
        isLocal: Bool = false,
        canWake: Bool = false,
        isFleetlightObserver: Bool = false,
        supportsCodexDesktopApp: Bool = false,
        codexDesktopAppPlatform: CodexDesktopAppPlatform? = nil,
        supportsLinuxUpdates: Bool = false,
        services: [ServiceKind] = [],
        routes: [SSHRoute] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.systemImage = systemImage
        self.isLocal = isLocal
        self.canWake = canWake
        self.isFleetlightObserver = isFleetlightObserver
        self.supportsCodexDesktopApp = supportsCodexDesktopApp
        self.codexDesktopAppPlatform = supportsCodexDesktopApp
            ? (codexDesktopAppPlatform ?? (supportsLinuxUpdates ? .linux : .macOS))
            : nil
        self.supportsLinuxUpdates = supportsLinuxUpdates
        self.services = services
        self.routes = routes.isEmpty
            ? [SSHRoute(alias: isLocal ? "local" : id, displayName: isLocal ? "Local process" : "Direct")]
            : routes
    }

    public var codexDesktopAppUpdateProvider: CodexDesktopAppUpdateProvider? {
        codexDesktopAppPlatform?.updateProvider
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case systemImage
        case isLocal
        case canWake
        case isFleetlightObserver = "fleetlightObserver"
        case supportsCodexDesktopApp = "codexDesktopApp"
        case codexDesktopAppPlatform
        case supportsLinuxUpdates = "linuxUpdates"
        case services
        case routes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let displayName = try container.decode(String.self, forKey: .displayName)
        let isLocal = try container.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        let supportsLinuxUpdates = try container.decodeIfPresent(
            Bool.self,
            forKey: .supportsLinuxUpdates
        ) ?? false
        self.init(
            id: id,
            displayName: displayName,
            systemImage: try container.decodeIfPresent(String.self, forKey: .systemImage)
                ?? (isLocal ? "laptopcomputer" : "desktopcomputer"),
            isLocal: isLocal,
            canWake: try container.decodeIfPresent(Bool.self, forKey: .canWake) ?? false,
            isFleetlightObserver: try container.decodeIfPresent(
                Bool.self,
                forKey: .isFleetlightObserver
            ) ?? false,
            supportsCodexDesktopApp: try container.decodeIfPresent(
                Bool.self,
                forKey: .supportsCodexDesktopApp
            ) ?? false,
            codexDesktopAppPlatform: try container.decodeIfPresent(
                CodexDesktopAppPlatform.self,
                forKey: .codexDesktopAppPlatform
            ),
            supportsLinuxUpdates: supportsLinuxUpdates,
            services: try container.decodeIfPresent([ServiceKind].self, forKey: .services) ?? [],
            routes: try container.decodeIfPresent([SSHRoute].self, forKey: .routes) ?? []
        )
    }

    private static let configuredDefaults: [FleetHost] = [
        FleetHost(
            id: "laptop-mac",
            displayName: "MacBook Air",
            systemImage: "laptopcomputer",
            isFleetlightObserver: true,
            supportsCodexDesktopApp: true,
            routes: [
                SSHRoute(alias: "laptop-mac-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "laptop-mac-lan-current", displayName: "Local network"),
                SSHRoute(alias: "laptop-mac-via-desk-pc", displayName: "Via Desk PC"),
            ]
        ),
        FleetHost(
            id: "mac-mini",
            displayName: "Mac mini",
            systemImage: "macmini",
            isFleetlightObserver: true,
            supportsCodexDesktopApp: true,
            services: [.udacity],
            routes: [
                SSHRoute(alias: "mac-mini", displayName: "Direct Tailscale"),
                SSHRoute(alias: "mac-mini-lan", displayName: "Local network"),
                SSHRoute(alias: "mac-mini-via-desk-pc", displayName: "Via Desk PC"),
                SSHRoute(alias: "mac-mini-via-media-server", displayName: "Via Media Server"),
                SSHRoute(alias: "mac-mini-via-spare-pc", displayName: "Via Spare PC"),
            ]
        ),
        FleetHost(
            id: "media-server",
            displayName: "Media Server",
            systemImage: "desktopcomputer",
            supportsCodexDesktopApp: true,
            supportsLinuxUpdates: true,
            services: [.tailscale, .plex, .samba, .qbitVPN],
            routes: [
                SSHRoute(alias: "media-server-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "media-server-via-desk-pc", displayName: "Via Desk PC"),
            ]
        ),
        FleetHost(
            id: "office-pc",
            displayName: "Office PC",
            systemImage: "pc",
            canWake: true,
            supportsCodexDesktopApp: true,
            supportsLinuxUpdates: true,
            services: [.tailscale],
            routes: [
                SSHRoute(alias: "office-pc-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "office-pc-via-file-server", displayName: "Via File Server LAN"),
                SSHRoute(alias: "office-pc-via-desk-pc", displayName: "Via Desk PC"),
            ]
        ),
        FleetHost(
            id: "desk-pc",
            displayName: "Desk PC",
            systemImage: "desktopcomputer",
            supportsCodexDesktopApp: true,
            supportsLinuxUpdates: true,
            services: [.tailscale, .docker, .samba],
            routes: [
                SSHRoute(alias: "desk-pc-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "desk-pc-lan-current", displayName: "Local network"),
            ]
        ),
        FleetHost(
            id: "spare-pc",
            displayName: "Spare PC",
            systemImage: "desktopcomputer",
            supportsCodexDesktopApp: true,
            supportsLinuxUpdates: true,
            services: [.tailscale],
            routes: [
                SSHRoute(alias: "spare-pc-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "spare-pc-lan-current", displayName: "Local network"),
                SSHRoute(alias: "spare-pc-via-desk-pc", displayName: "Via Desk PC"),
            ]
        ),
        FleetHost(
            id: "file-server",
            displayName: "File Server",
            systemImage: "server.rack",
            supportsCodexDesktopApp: true,
            supportsLinuxUpdates: true,
            services: [.tailscale, .samba],
            routes: [
                SSHRoute(alias: "file-server-direct", displayName: "Direct Tailscale"),
                SSHRoute(alias: "file-server-via-office-pc", displayName: "Via Office PC LAN"),
                SSHRoute(alias: "file-server-via-desk-pc", displayName: "Via Desk PC"),
            ]
        ),
    ]

    public static let defaults = resolvingLocalHost(in: configuredDefaults)

    /// The script that wakes this machine, in `~/.codex/skills/ssh-fleet/scripts/`: `wake_<id>.sh`
    /// with hyphens as underscores. A machine marked `canWake` needs one there.
    public var wakeScriptName: String {
        "wake_" + id.replacingOccurrences(of: "-", with: "_") + ".sh"
    }

    /// The persisted configuration template before this Mac is resolved as local.
    public static let canonicalDefaults = configuredDefaults

    public static func resolvingLocalHost(in hosts: [FleetHost]) -> [FleetHost] {
        resolvingLocalHost(
            in: hosts,
            hostnames: [
                Host.current().localizedName,
                Host.current().name,
                ProcessInfo.processInfo.hostName,
            ].compactMap { $0 }
        )
    }

    public static func resolvingLocalHost(in hosts: [FleetHost], hostname: String) -> [FleetHost] {
        resolvingLocalHost(in: hosts, hostnames: [hostname])
    }

    public static func resolvingLocalHost(in hosts: [FleetHost], hostnames: [String]) -> [FleetHost] {
        let normalizedHostnames = Set(hostnames.map(normalizedHostIdentifier).filter { !$0.isEmpty })
        guard let localHostID = hosts.first(where: {
            normalizedHostnames.contains(normalizedHostIdentifier($0.id))
        })?.id else {
            return hosts
        }

        return hosts.map { host in
            let isLocal = host.id == localHostID
            let remoteRoutes = host.routes.filter { $0.alias != "local" }
            let displayName: String
            if isLocal {
                displayName = "This Mac"
            } else if host.isLocal && host.displayName == "This Mac" {
                displayName = friendlyHostName(host.id)
            } else {
                displayName = host.displayName
            }
            return FleetHost(
                id: host.id,
                displayName: displayName,
                systemImage: host.systemImage,
                isLocal: isLocal,
                canWake: host.canWake,
                isFleetlightObserver: host.isFleetlightObserver,
                supportsCodexDesktopApp: host.supportsCodexDesktopApp,
                codexDesktopAppPlatform: host.codexDesktopAppPlatform,
                supportsLinuxUpdates: host.supportsLinuxUpdates,
                services: host.services,
                routes: isLocal ? [] : remoteRoutes
            )
        }
    }

    private static func normalizedHostIdentifier(_ value: String) -> String {
        let shortName = value
            .lowercased()
            .split(separator: ".", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        return shortName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func friendlyHostName(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "-", with: " ").capitalized
    }
}

public struct FleetConfiguration: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumHostCount = 64
    public static let maximumRoutesPerHost = 8

    public let version: Int
    public let hosts: [FleetHost]
    /// When set, the observer with this machine ID owns the fleet definition and every other
    /// observer copies its fleet.json instead of keeping a hand-edited one. Optional so older
    /// files and single-observer fleets stay valid.
    public let primaryObserverID: String?

    public init(version: Int = currentVersion, hosts: [FleetHost], primaryObserverID: String? = nil) {
        self.version = version
        self.hosts = hosts
        self.primaryObserverID = primaryObserverID
    }

    /// Defaults stay unresolved so the same file is safe on every Fleetlight observer.
    public static let `default` = FleetConfiguration(hosts: FleetHost.canonicalDefaults)

    /// The same machines with one of them placed just before or just after another, which is how
    /// the dashboard sidebar's drag and ⌥↑/⌥↓ reorder the fleet (the Linux app's `move_host`).
    /// Nil when either machine is missing or both are the same machine.
    public func movingHost(id: String, beside target: String, after: Bool) -> FleetConfiguration? {
        guard id != target,
              let from = hosts.firstIndex(where: { $0.id == id }),
              hosts.contains(where: { $0.id == target }) else { return nil }
        var reordered = hosts
        let moving = reordered.remove(at: from)
        guard let index = reordered.firstIndex(where: { $0.id == target }) else { return nil }
        reordered.insert(moving, at: after ? index + 1 : index)
        return FleetConfiguration(version: version, hosts: reordered, primaryObserverID: primaryObserverID)
    }

    public var validationErrors: [String] {
        var errors: [String] = []
        if version != Self.currentVersion {
            errors.append("Unsupported configuration version: \(version)")
        }
        if hosts.isEmpty {
            errors.append("At least one machine is required")
        } else if hosts.count > Self.maximumHostCount {
            errors.append("No more than \(Self.maximumHostCount) machines may be configured")
        }

        let hostIDs = hosts.map(\.id)
        if Set(hostIDs).count != hostIDs.count {
            errors.append("Machine IDs must be unique")
        }
        let normalizedNames = hosts.map {
            $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if Set(normalizedNames).count != normalizedNames.count {
            errors.append("Machine names must be unique")
        }
        if hosts.contains(where: \.isLocal) {
            errors.append("fleet.json must stay unresolved; Fleetlight determines the local machine at runtime")
        }
        if !hosts.contains(where: \.isFleetlightObserver) {
            errors.append("At least one Fleetlight observer is required")
        }
        if let primaryObserverID {
            if let primary = hosts.first(where: { $0.id == primaryObserverID }) {
                if !primary.isFleetlightObserver {
                    errors.append("Primary observer '\(primaryObserverID)' must be a Fleetlight observer")
                }
            } else {
                errors.append("Primary observer '\(primaryObserverID)' is not a configured machine")
            }
        }

        var allRouteAliases: Set<String> = []
        for host in hosts {
            let label = host.id.isEmpty ? "a machine" : host.id
            if !Self.isValidMachineID(host.id) {
                errors.append("Machine ID '\(host.id)' must use 1-64 lowercase letters, numbers, or hyphens")
            }
            if !Self.isSafeDisplayText(host.displayName, maximumUTF8Count: 80) {
                errors.append("Machine name for \(label) must be 1-80 printable characters")
            }
            if !Self.isValidSystemImage(host.systemImage) {
                errors.append("System image for \(label) is invalid")
            }
            if host.routes.isEmpty {
                errors.append("\(label) needs at least one SSH route")
            } else if host.routes.count > Self.maximumRoutesPerHost {
                errors.append("\(label) has more than \(Self.maximumRoutesPerHost) SSH routes")
            }
            if Set(host.services).count != host.services.count {
                errors.append("Services for \(label) must be unique")
            }
            if host.isFleetlightObserver,
               (!host.supportsCodexDesktopApp || host.codexDesktopAppPlatform != .macOS) {
                errors.append("Fleetlight observer \(label) must be a managed macOS desktop-app host")
            }
            if host.supportsLinuxUpdates, host.codexDesktopAppPlatform == .macOS {
                errors.append("Linux update host \(label) cannot use the macOS desktop-app provider")
            }

            var hostRouteAliases: Set<String> = []
            for route in host.routes {
                if !Self.isValidRouteAlias(route.alias) {
                    errors.append("SSH route alias '\(route.alias)' for \(label) is invalid")
                }
                if !Self.isSafeDisplayText(route.displayName, maximumUTF8Count: 80) {
                    errors.append("SSH route name for \(label) must be 1-80 printable characters")
                }
                let normalizedAlias = route.alias.lowercased()
                if normalizedAlias == "local" {
                    errors.append("SSH route alias 'local' is reserved for the current machine")
                }
                if !hostRouteAliases.insert(normalizedAlias).inserted {
                    errors.append("SSH route aliases for \(label) must be unique")
                }
                if !allRouteAliases.insert(normalizedAlias).inserted {
                    errors.append("SSH route alias '\(route.alias)' is used by more than one machine")
                }
            }
        }
        return Array(Set(errors)).sorted()
    }

    public static func isValidMachineID(_ value: String) -> Bool {
        value.utf8.count <= 64
            && value.range(
                of: #"^[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?$|^[a-z0-9]$"#,
                options: .regularExpression
            ) != nil
    }

    public static func isValidRouteAlias(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= 128
            && value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    private static func isSafeDisplayText(_ value: String, maximumUTF8Count: Int) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed == value
            && value.utf8.count <= maximumUTF8Count
            && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private static func isValidSystemImage(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= 96
            && value.range(of: #"^[A-Za-z0-9][A-Za-z0-9.-]*$"#, options: .regularExpression) != nil
    }
}

public struct HostSnapshot: Sendable, Equatable {
    public var state: HostState
    public var checkedAt: Date?
    public var pingMilliseconds: Int?
    public var pingMinimumMilliseconds: Int?
    public var pingMaximumMilliseconds: Int?
    public var pingJitterMilliseconds: Int?
    public var packetLossPercent: Double?
    public var latencyMilliseconds: Int?
    public var probeDurationMilliseconds: Int?
    public var operatingSystem: String?
    public var operatingSystemRelease: String?
    public var systemDisplayName: String? {
        operatingSystemRelease ?? (operatingSystem == "Darwin" ? "macOS" : operatingSystem)
    }
    public var bootDescription: String?
    public var codexVersion: String?
    public var codexDesktopAppVersion: String?
    public var codexDesktopAppBuild: String?
    public var codexDesktopAppPlatform: CodexDesktopAppPlatform?
    public var codexDesktopAppUpdateProvider: CodexDesktopAppUpdateProvider?
    public var codexDesktopAppAvailableVersion: String?
    public var codexDesktopAppUpdateAvailable: Bool?
    public var codexDesktopAppReleaseCheckedAt: Date?
    public var diskPercent: Int?
    public var memoryPercent: Int?
    public var loadAverage: Double?
    public var claudeVersion: String?
    public var cpuCount: Int?
    public var swapPercent: Int?
    public var cpuTemperatureCelsius: Int?
    public var batteryPercent: Int?
    public var batteryState: String?
    public var failedUnitCount: Int?
    public var topProcess: String?
    public var linuxRestartRequired: Bool?
    public var routeName: String?
    public var routeAlias: String?
    public var services: [ServiceSnapshot]
    public var detail: String

    public init(
        state: HostState = .checking,
        checkedAt: Date? = nil,
        pingMilliseconds: Int? = nil,
        pingMinimumMilliseconds: Int? = nil,
        pingMaximumMilliseconds: Int? = nil,
        pingJitterMilliseconds: Int? = nil,
        packetLossPercent: Double? = nil,
        latencyMilliseconds: Int? = nil,
        probeDurationMilliseconds: Int? = nil,
        operatingSystem: String? = nil,
        operatingSystemRelease: String? = nil,
        bootDescription: String? = nil,
        codexVersion: String? = nil,
        codexDesktopAppVersion: String? = nil,
        codexDesktopAppBuild: String? = nil,
        codexDesktopAppPlatform: CodexDesktopAppPlatform? = nil,
        codexDesktopAppUpdateProvider: CodexDesktopAppUpdateProvider? = nil,
        codexDesktopAppAvailableVersion: String? = nil,
        codexDesktopAppUpdateAvailable: Bool? = nil,
        codexDesktopAppReleaseCheckedAt: Date? = nil,
        diskPercent: Int? = nil,
        memoryPercent: Int? = nil,
        loadAverage: Double? = nil,
        claudeVersion: String? = nil,
        cpuCount: Int? = nil,
        swapPercent: Int? = nil,
        cpuTemperatureCelsius: Int? = nil,
        batteryPercent: Int? = nil,
        batteryState: String? = nil,
        failedUnitCount: Int? = nil,
        topProcess: String? = nil,
        linuxRestartRequired: Bool? = nil,
        routeName: String? = nil,
        routeAlias: String? = nil,
        services: [ServiceSnapshot] = [],
        detail: String = "Waiting for first check"
    ) {
        self.state = state
        self.checkedAt = checkedAt
        self.pingMilliseconds = pingMilliseconds
        self.pingMinimumMilliseconds = pingMinimumMilliseconds
        self.pingMaximumMilliseconds = pingMaximumMilliseconds
        self.pingJitterMilliseconds = pingJitterMilliseconds
        self.packetLossPercent = packetLossPercent
        self.latencyMilliseconds = latencyMilliseconds
        self.probeDurationMilliseconds = probeDurationMilliseconds
        self.operatingSystem = operatingSystem
        self.operatingSystemRelease = operatingSystemRelease
        self.bootDescription = bootDescription
        self.codexVersion = codexVersion
        self.codexDesktopAppVersion = codexDesktopAppVersion
        self.codexDesktopAppBuild = codexDesktopAppBuild
        self.codexDesktopAppPlatform = codexDesktopAppPlatform
        self.codexDesktopAppUpdateProvider = codexDesktopAppUpdateProvider
        self.codexDesktopAppAvailableVersion = codexDesktopAppAvailableVersion
        self.codexDesktopAppUpdateAvailable = codexDesktopAppUpdateAvailable
        self.codexDesktopAppReleaseCheckedAt = codexDesktopAppReleaseCheckedAt
        self.diskPercent = diskPercent
        self.memoryPercent = memoryPercent
        self.loadAverage = loadAverage
        self.claudeVersion = claudeVersion
        self.cpuCount = cpuCount
        self.swapPercent = swapPercent
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
        self.batteryPercent = batteryPercent
        self.batteryState = batteryState
        self.failedUnitCount = failedUnitCount
        self.topProcess = topProcess
        self.linuxRestartRequired = linuxRestartRequired
        self.routeName = routeName
        self.routeAlias = routeAlias
        self.services = services
        self.detail = detail
    }

    public var restartPending: Bool { state == .online && linuxRestartRequired == true }

    public var needsAttention: Bool {
        state == .unreachable || restartPending
            || (diskPercent ?? 0) >= 90
            || services.contains(where: { $0.state.needsAttention })
    }

    public var probeWorkMilliseconds: Int? {
        guard let ready = latencyMilliseconds,
              let total = probeDurationMilliseconds,
              total >= ready else { return nil }
        return total - ready
    }

    public var connectionReadyMilliseconds: Int? {
        latencyMilliseconds
    }
}

public struct FleetServiceEntry: Identifiable, Equatable, Sendable {
    public let hostID: String
    public let hostName: String
    public let kind: ServiceKind
    public let state: ServiceState
    public let detail: String
    public let checkedAt: Date?

    public var id: String { "\(hostID):\(kind.rawValue)" }

    public init(
        hostID: String,
        hostName: String,
        kind: ServiceKind,
        state: ServiceState,
        detail: String,
        checkedAt: Date? = nil
    ) {
        self.hostID = hostID
        self.hostName = hostName
        self.kind = kind
        self.state = state
        self.detail = detail
        self.checkedAt = checkedAt
    }
}

public enum FleetServiceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case healthy
    case attention
    case unavailable

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: "All"
        case .healthy: "Healthy"
        case .attention: "Attention"
        case .unavailable: "Unavailable"
        }
    }
}

public struct FleetServiceSummary: Equatable, Sendable {
    public let healthyCount: Int
    public let attentionCount: Int
    public let unavailableCount: Int

    public init(healthyCount: Int, attentionCount: Int, unavailableCount: Int) {
        self.healthyCount = healthyCount
        self.attentionCount = attentionCount
        self.unavailableCount = unavailableCount
    }
}

public enum FleetServiceAnalyzer {
    public static func entries(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot]
    ) -> [FleetServiceEntry] {
        hosts.flatMap { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            return host.services.map { kind in
                if snapshot.state == .online,
                   let service = snapshot.services.first(where: { $0.kind == kind }) {
                    return FleetServiceEntry(
                        hostID: host.id,
                        hostName: host.displayName,
                        kind: kind,
                        state: service.state,
                        detail: service.detail,
                        checkedAt: snapshot.checkedAt
                    )
                }

                let detail: String
                if snapshot.state == .online {
                    detail = "No service result returned"
                } else {
                    detail = switch FleetConnectionClassifier.status(for: snapshot) {
                    case .pending: "Waiting for machine check"
                    case .accessIssue: "Monitoring access issue"
                    case .offline: "Machine offline"
                    case .online: "No service result returned"
                    }
                }
                return FleetServiceEntry(
                    hostID: host.id,
                    hostName: host.displayName,
                    kind: kind,
                    state: .unavailable,
                    detail: detail,
                    checkedAt: snapshot.checkedAt
                )
            }
        }.sorted { left, right in
            if left.kind != right.kind {
                return left.kind.displayName.localizedCaseInsensitiveCompare(right.kind.displayName) == .orderedAscending
            }
            let leftRank = stateRank(left.state)
            let rightRank = stateRank(right.state)
            if leftRank != rightRank { return leftRank < rightRank }
            return left.hostName.localizedCaseInsensitiveCompare(right.hostName) == .orderedAscending
        }
    }

    public static func summarize(entries: [FleetServiceEntry]) -> FleetServiceSummary {
        FleetServiceSummary(
            healthyCount: entries.filter { $0.state == .healthy }.count,
            attentionCount: entries.filter { $0.state == .degraded || $0.state == .stopped }.count,
            unavailableCount: entries.filter { $0.state == .unavailable }.count
        )
    }

    public static func filtered(
        entries: [FleetServiceEntry],
        by filter: FleetServiceFilter
    ) -> [FleetServiceEntry] {
        entries.filter { matches(entry: $0, filter: filter) }
    }

    public static func matches(entry: FleetServiceEntry, filter: FleetServiceFilter) -> Bool {
        switch filter {
        case .all:
            true
        case .healthy:
            entry.state == .healthy
        case .attention:
            entry.state == .degraded || entry.state == .stopped
        case .unavailable:
            entry.state == .unavailable
        }
    }

    private static func stateRank(_ state: ServiceState) -> Int {
        switch state {
        case .stopped: 0
        case .degraded: 1
        case .unavailable: 2
        case .healthy: 3
        }
    }
}

public enum FleetServiceReportBuilder {
    public static func build(
        entries: [FleetServiceEntry],
        generatedAt: Date = Date(),
        observerName: String = FleetObserver.currentDisplayName,
        appVersion: String = FleetlightVersion.currentDisplayLabel
    ) -> String {
        let summary = FleetServiceAnalyzer.summarize(entries: entries)
        var lines = [
            "Fleetlight service report — \(generatedAt.formatted(date: .abbreviated, time: .standard))",
            "Observer: \(observerName) · Fleetlight \(appVersion)",
            "Configured \(entries.count) · Healthy \(summary.healthyCount) · Attention \(summary.attentionCount) · Unavailable \(summary.unavailableCount)",
        ]

        if entries.isEmpty {
            lines.append("No configured service checks")
            return lines.joined(separator: "\n")
        }

        for kind in ServiceKind.allCases {
            let serviceEntries = entries.filter { $0.kind == kind }
            guard !serviceEntries.isEmpty else { continue }
            let healthyCount = serviceEntries.filter { $0.state == .healthy }.count
            lines.append("")
            lines.append("\(kind.displayName) — \(healthyCount)/\(serviceEntries.count) healthy")
            for entry in serviceEntries {
                var facts = ["\(entry.state.rawValue.capitalized)", entry.detail]
                if let checkedAt = entry.checkedAt {
                    facts.append("checked \(checkedAt.formatted(date: .abbreviated, time: .standard))")
                } else {
                    facts.append("not yet checked")
                }
                lines.append("• \(entry.hostName) [\(entry.hostID)]: \(facts.joined(separator: " · "))")
            }
        }

        return lines.joined(separator: "\n")
    }
}

public struct PerformanceThresholds: Codable, Equatable, Sendable {
    public var pingWarningMilliseconds: Int
    public var jitterWarningMilliseconds: Int
    public var packetLossWarningPercent: Double
    public var connectionReadyWarningMilliseconds: Int
    public var fullProbeWarningMilliseconds: Int

    public init(
        pingWarningMilliseconds: Int = 200,
        jitterWarningMilliseconds: Int = 60,
        packetLossWarningPercent: Double = 1,
        connectionReadyWarningMilliseconds: Int = 2_500,
        fullProbeWarningMilliseconds: Int = 5_000
    ) {
        self.pingWarningMilliseconds = pingWarningMilliseconds
        self.jitterWarningMilliseconds = jitterWarningMilliseconds
        self.packetLossWarningPercent = packetLossWarningPercent
        self.connectionReadyWarningMilliseconds = connectionReadyWarningMilliseconds
        self.fullProbeWarningMilliseconds = fullProbeWarningMilliseconds
    }

    public static let `default` = PerformanceThresholds()
}

public enum PerformanceWarningKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case ping
    case jitter
    case packetLoss
    case connectionReady
    case fullProbe

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ping: "High ping"
        case .jitter: "High jitter"
        case .packetLoss: "Packet loss"
        case .connectionReady: "Slow SSH readiness"
        case .fullProbe: "Slow full probe"
        }
    }
}

public struct PerformanceWarning: Identifiable, Equatable, Sendable {
    public let kind: PerformanceWarningKind
    public let detail: String

    public var id: String { kind.rawValue }

    public init(kind: PerformanceWarningKind, detail: String) {
        self.kind = kind
        self.detail = detail
    }

}

public enum PerformanceEvaluator {
    public static func warnings(
        snapshot: HostSnapshot,
        thresholds: PerformanceThresholds
    ) -> [PerformanceWarning] {
        guard snapshot.state == .online else { return [] }
        var warnings: [PerformanceWarning] = []

        if let ping = snapshot.pingMilliseconds, ping >= thresholds.pingWarningMilliseconds {
            warnings.append(PerformanceWarning(
                kind: .ping,
                detail: "Ping is \(ping) ms; warning threshold is \(thresholds.pingWarningMilliseconds) ms."
            ))
        }
        if let jitter = snapshot.pingJitterMilliseconds, jitter >= thresholds.jitterWarningMilliseconds {
            warnings.append(PerformanceWarning(
                kind: .jitter,
                detail: "Jitter is \(jitter) ms; warning threshold is \(thresholds.jitterWarningMilliseconds) ms."
            ))
        }
        if let loss = snapshot.packetLossPercent, loss >= thresholds.packetLossWarningPercent {
            warnings.append(PerformanceWarning(
                kind: .packetLoss,
                detail: String(format: "Packet loss is %.1f%%; warning threshold is %.1f%%.", loss, thresholds.packetLossWarningPercent)
            ))
        }
        if let ready = snapshot.connectionReadyMilliseconds,
           ready >= thresholds.connectionReadyWarningMilliseconds {
            warnings.append(PerformanceWarning(
                kind: .connectionReady,
                detail: "SSH readiness is \(ready) ms; warning threshold is \(thresholds.connectionReadyWarningMilliseconds) ms."
            ))
        }
        if let probe = snapshot.probeDurationMilliseconds,
           probe >= thresholds.fullProbeWarningMilliseconds {
            warnings.append(PerformanceWarning(
                kind: .fullProbe,
                detail: "Full probe is \(probe) ms; warning threshold is \(thresholds.fullProbeWarningMilliseconds) ms."
            ))
        }
        return warnings
    }

    public static func healthPenalty(for warnings: [PerformanceWarning]) -> Int {
        min(30, warnings.reduce(0) { total, warning in
            total + (warning.kind == .packetLoss ? 10 : 5)
        })
    }
}

public enum PerformanceIncidentTransition: Equatable, Sendable {
    case none
    case attention
    case recovered
}

public struct PerformanceIncidentDecision: Equatable, Sendable {
    public let newConsecutiveCount: Int
    public let transition: PerformanceIncidentTransition

    public init(newConsecutiveCount: Int, transition: PerformanceIncidentTransition) {
        self.newConsecutiveCount = newConsecutiveCount
        self.transition = transition
    }
}

public enum PerformanceIncidentTracker {
    public static func evaluate(
        previousCount: Int,
        hasWarnings: Bool
    ) -> PerformanceIncidentDecision {
        if hasWarnings {
            let newCount = previousCount + 1
            return PerformanceIncidentDecision(
                newConsecutiveCount: newCount,
                transition: newCount == 2 ? .attention : .none
            )
        }
        return PerformanceIncidentDecision(
            newConsecutiveCount: 0,
            transition: previousCount >= 2 ? .recovered : .none
        )
    }
}

public enum FleetConnectionStatus: Equatable, Sendable {
    case pending
    case online
    case accessIssue
    case offline
}

public enum FleetConnectionClassifier {
    public static func status(for snapshot: HostSnapshot) -> FleetConnectionStatus {
        switch snapshot.state {
        case .checking, .waking:
            return .pending
        case .online:
            return .online
        case .unreachable:
            if snapshot.pingMilliseconds != nil,
               (snapshot.packetLossPercent ?? 0) < 100 {
                return .accessIssue
            }
            return .offline
        }
    }
}

public struct FleetAttentionSummary: Equatable, Sendable {
    public let onlineCount: Int
    public let unreachableCount: Int
    public let monitoringAccessIssueCount: Int
    public let performanceWarningCount: Int
    public let serviceOrResourceAlertCount: Int
    public let restartCount: Int
    public let uniqueAttentionCount: Int

    public init(
        onlineCount: Int,
        unreachableCount: Int,
        monitoringAccessIssueCount: Int,
        performanceWarningCount: Int,
        serviceOrResourceAlertCount: Int,
        restartCount: Int = 0,
        uniqueAttentionCount: Int
    ) {
        self.onlineCount = onlineCount
        self.unreachableCount = unreachableCount
        self.monitoringAccessIssueCount = monitoringAccessIssueCount
        self.performanceWarningCount = performanceWarningCount
        self.serviceOrResourceAlertCount = serviceOrResourceAlertCount
        self.restartCount = restartCount
        self.uniqueAttentionCount = uniqueAttentionCount
    }

    public var compactDescription: String? {
        var parts: [String] = []
        if unreachableCount > 0 { parts.append("\(unreachableCount) offline") }
        if monitoringAccessIssueCount > 0 {
            parts.append("\(monitoringAccessIssueCount) access issue\(monitoringAccessIssueCount == 1 ? "" : "s")")
        }
        if performanceWarningCount > 0 { parts.append("\(performanceWarningCount) slow") }
        if serviceOrResourceAlertCount > 0 {
            parts.append("\(serviceOrResourceAlertCount) alert\(serviceOrResourceAlertCount == 1 ? "" : "s")")
        }
        if restartCount > 0 { parts.append("\(restartCount) restart\(restartCount == 1 ? "" : "s") required") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

public enum FleetStatusFilter: String, CaseIterable, Codable, Identifiable, Sendable {
    case all
    case online
    case offline
    case access
    case slow
    case alerts
    case attention

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: "All machines"
        case .online: "Online"
        case .offline: "Offline"
        case .access: "Access"
        case .slow: "Slow"
        case .alerts: "Alerts"
        case .attention: "All issues"
        }
    }
}

public enum FleetAttentionAnalyzer {
    public static func matches(
        snapshot: HostSnapshot,
        thresholds: PerformanceThresholds,
        filter: FleetStatusFilter
    ) -> Bool {
        let connectionStatus = FleetConnectionClassifier.status(for: snapshot)
        let isOffline = connectionStatus == .offline
        let hasAccessIssue = connectionStatus == .accessIssue
        let isSlow = snapshot.state == .online
            && !PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: thresholds).isEmpty
        let hasAlert = snapshot.state == .online
            && ((snapshot.diskPercent ?? 0) >= 90
                || snapshot.services.contains(where: { $0.state.needsAttention }))

        return switch filter {
        case .all: true
        case .online: snapshot.state == .online
        case .offline: isOffline
        case .access: hasAccessIssue
        case .slow: isSlow
        case .alerts: hasAlert
        case .attention: isOffline || hasAccessIssue || isSlow || hasAlert || snapshot.restartPending
        }
    }

    /// `settling` holds each machine's problem keys still inside the alert delay (see AlertHoldTracker):
    /// they do not count until they alert.
    public static func summarize(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        thresholds: PerformanceThresholds,
        settling: [String: Set<String>] = [:]
    ) -> FleetAttentionSummary {
        var onlineCount = 0
        var unreachableCount = 0
        var monitoringAccessIssueCount = 0
        var performanceWarningCount = 0
        var serviceOrResourceAlertCount = 0
        var restartCount = 0
        var attentionHostIDs: Set<String> = []

        for host in hosts {
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            if snapshot.state == .online { onlineCount += 1 }
            let held = settling[host.id] ?? []

            let connectionStatus = FleetConnectionClassifier.status(for: snapshot)
            if (connectionStatus == .offline || connectionStatus == .accessIssue), held.contains(AlertProblem.unreachableKey) {
                // Being retried: not offline until the alert delay runs out.
                continue
            }
            if connectionStatus == .offline {
                unreachableCount += 1
                attentionHostIDs.insert(host.id)
                continue
            }
            if connectionStatus == .accessIssue {
                monitoringAccessIssueCount += 1
                attentionHostIDs.insert(host.id)
                continue
            }

            if !PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: thresholds).isEmpty {
                performanceWarningCount += 1
                attentionHostIDs.insert(host.id)
            }

            let alertKeys = AlertProblem.problems(for: snapshot).map(\.key)
            let hasServiceOrResourceAlert = !alertKeys.isEmpty && !alertKeys.allSatisfy { held.contains($0) }
            if hasServiceOrResourceAlert {
                serviceOrResourceAlertCount += 1
                attentionHostIDs.insert(host.id)
            }
            if snapshot.restartPending {
                restartCount += 1
                attentionHostIDs.insert(host.id)
            }
        }

        return FleetAttentionSummary(
            onlineCount: onlineCount,
            unreachableCount: unreachableCount,
            monitoringAccessIssueCount: monitoringAccessIssueCount,
            performanceWarningCount: performanceWarningCount,
            serviceOrResourceAlertCount: serviceOrResourceAlertCount,
            restartCount: restartCount,
            uniqueAttentionCount: attentionHostIDs.count
        )
    }
}

public enum FleetSortMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case priority
    case health
    case ping
    case name

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority: "Issues first"
        case .health: "Lowest health"
        case .ping: "Ping"
        case .name: "Name"
        }
    }

    public var systemImage: String {
        switch self {
        case .priority: "exclamationmark.triangle"
        case .health: "heart.text.square"
        case .ping: "arrow.left.and.right"
        case .name: "textformat.abc"
        }
    }
}

public enum FleetHostSorter {
    public static func sort(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        thresholds: PerformanceThresholds,
        pinnedHostIDs: Set<String>,
        mode: FleetSortMode
    ) -> [FleetHost] {
        hosts.sorted { left, right in
            let leftPinned = pinnedHostIDs.contains(left.id)
            let rightPinned = pinnedHostIDs.contains(right.id)
            if leftPinned != rightPinned { return leftPinned }

            let leftSnapshot = snapshots[left.id] ?? HostSnapshot()
            let rightSnapshot = snapshots[right.id] ?? HostSnapshot()

            switch mode {
            case .priority:
                let leftSeverity = severity(of: leftSnapshot, thresholds: thresholds)
                let rightSeverity = severity(of: rightSnapshot, thresholds: thresholds)
                if leftSeverity != rightSeverity { return leftSeverity < rightSeverity }
            case .health:
                let leftHealth = HealthScorer.score(snapshot: leftSnapshot, availability: nil, thresholds: thresholds)
                let rightHealth = HealthScorer.score(snapshot: rightSnapshot, availability: nil, thresholds: thresholds)
                if leftHealth != rightHealth { return leftHealth < rightHealth }
            case .ping:
                let leftPing = leftSnapshot.state == .online ? leftSnapshot.pingMilliseconds : nil
                let rightPing = rightSnapshot.state == .online ? rightSnapshot.pingMilliseconds : nil
                switch (leftPing, rightPing) {
                case let (leftValue?, rightValue?) where leftValue != rightValue:
                    return leftValue < rightValue
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            case .name:
                break
            }

            return left.displayName.localizedCaseInsensitiveCompare(right.displayName) == .orderedAscending
        }
    }

    private static func severity(
        of snapshot: HostSnapshot,
        thresholds: PerformanceThresholds
    ) -> Int {
        let connectionStatus = FleetConnectionClassifier.status(for: snapshot)
        if connectionStatus == .offline { return 0 }
        if connectionStatus == .accessIssue { return 1 }
        if snapshot.state == .online && snapshot.needsAttention {
            return 2
        }
        if snapshot.state == .online,
           !PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: thresholds).isEmpty {
            return 3
        }
        if snapshot.state == .checking || snapshot.state == .waking { return 4 }
        return 5
    }
}

public struct MetricSample: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let hostID: String
    public let state: HostState
    public let pingMilliseconds: Int?
    public let pingMinimumMilliseconds: Int?
    public let pingMaximumMilliseconds: Int?
    public let pingJitterMilliseconds: Int?
    public let packetLossPercent: Double?
    public let latencyMilliseconds: Int?
    public let probeDurationMilliseconds: Int?
    public let timingVersion: Int?
    public let diskPercent: Int?
    public let memoryPercent: Int?
    public let loadAverage: Double?
    public let routeName: String?
    public let serviceAttentionCount: Int
    public let detail: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        hostID: String,
        state: HostState,
        pingMilliseconds: Int? = nil,
        pingMinimumMilliseconds: Int? = nil,
        pingMaximumMilliseconds: Int? = nil,
        pingJitterMilliseconds: Int? = nil,
        packetLossPercent: Double? = nil,
        latencyMilliseconds: Int? = nil,
        probeDurationMilliseconds: Int? = nil,
        timingVersion: Int? = 2,
        diskPercent: Int? = nil,
        memoryPercent: Int? = nil,
        loadAverage: Double? = nil,
        routeName: String? = nil,
        serviceAttentionCount: Int = 0,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.hostID = hostID
        self.state = state
        self.pingMilliseconds = pingMilliseconds
        self.pingMinimumMilliseconds = pingMinimumMilliseconds
        self.pingMaximumMilliseconds = pingMaximumMilliseconds
        self.pingJitterMilliseconds = pingJitterMilliseconds
        self.packetLossPercent = packetLossPercent
        self.latencyMilliseconds = latencyMilliseconds
        self.probeDurationMilliseconds = probeDurationMilliseconds
        self.timingVersion = timingVersion
        self.diskPercent = diskPercent
        self.memoryPercent = memoryPercent
        self.loadAverage = loadAverage
        self.routeName = routeName
        self.serviceAttentionCount = serviceAttentionCount
        self.detail = detail
    }

    public init(hostID: String, snapshot: HostSnapshot, timestamp: Date = Date()) {
        self.init(
            timestamp: timestamp,
            hostID: hostID,
            state: snapshot.state,
            pingMilliseconds: snapshot.pingMilliseconds,
            pingMinimumMilliseconds: snapshot.pingMinimumMilliseconds,
            pingMaximumMilliseconds: snapshot.pingMaximumMilliseconds,
            pingJitterMilliseconds: snapshot.pingJitterMilliseconds,
            packetLossPercent: snapshot.packetLossPercent,
            latencyMilliseconds: snapshot.latencyMilliseconds,
            probeDurationMilliseconds: snapshot.probeDurationMilliseconds,
            timingVersion: 2,
            diskPercent: snapshot.diskPercent,
            memoryPercent: snapshot.memoryPercent,
            loadAverage: snapshot.loadAverage,
            routeName: snapshot.routeName,
            serviceAttentionCount: snapshot.services.filter { $0.state.needsAttention }.count,
            detail: snapshot.detail
        )
    }

    public var connectionReadyMilliseconds: Int? {
        timingVersion == 2 ? latencyMilliseconds : nil
    }

    public var effectiveProbeDurationMilliseconds: Int? {
        if let probeDurationMilliseconds { return probeDurationMilliseconds }
        return timingVersion == nil ? latencyMilliseconds : nil
    }

    public var probeWorkMilliseconds: Int? {
        guard let ready = connectionReadyMilliseconds,
              let total = effectiveProbeDurationMilliseconds,
              total >= ready else { return nil }
        return total - ready
    }
}

public enum FleetTimingMetric: String, CaseIterable, Identifiable, Sendable {
    case ping
    case connectionReady
    case checks
    case fullProbe

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ping: "Ping"
        case .connectionReady: "SSH ready"
        case .checks: "Checks"
        case .fullProbe: "Full probe"
        }
    }

    public func value(in snapshot: HostSnapshot) -> Int? {
        switch self {
        case .ping: snapshot.pingMilliseconds
        case .connectionReady: snapshot.connectionReadyMilliseconds
        case .checks: snapshot.probeWorkMilliseconds
        case .fullProbe: snapshot.probeDurationMilliseconds
        }
    }

    public func value(in sample: MetricSample) -> Int? {
        switch self {
        case .ping: sample.pingMilliseconds
        case .connectionReady: sample.connectionReadyMilliseconds
        case .checks: sample.probeWorkMilliseconds
        case .fullProbe: sample.effectiveProbeDurationMilliseconds
        }
    }
}

public enum FleetTimingEvidence: Equatable, Sendable {
    case live
    case history(sampleCount: Int)

    public var sampleCount: Int? {
        if case let .history(sampleCount) = self { return sampleCount }
        return nil
    }
}

public enum FleetTimingChangeDirection: String, Equatable, Sendable {
    case faster
    case stable
    case slower
}

public enum FleetTimingEvidenceStrength: String, Equatable, Sendable {
    case none
    case limited
    case fair
    case strong

    public var displayName: String {
        switch self {
        case .none: "Unpaired"
        case .limited: "Limited"
        case .fair: "Fair"
        case .strong: "Strong"
        }
    }
}

public enum FleetTimingRankingMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    case speed
    case change

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .speed: "Speed"
        case .change: "Change"
        }
    }

    public var reportDescription: String {
        switch self {
        case .speed: "Speed (fastest current timing first)"
        case .change: "Change (faster, stable, then slower; signed percent within each group)"
        }
    }
}

public struct FleetTimingHistoryMeasurement: Equatable, Sendable {
    public let averageMilliseconds: Int?
    public let sampleCount: Int
    public let coverageDurationSeconds: TimeInterval

    public init(
        averageMilliseconds: Int?,
        sampleCount: Int,
        coverageDurationSeconds: TimeInterval = 0
    ) {
        self.averageMilliseconds = averageMilliseconds
        self.sampleCount = sampleCount
        self.coverageDurationSeconds = coverageDurationSeconds
    }
}

public struct FleetTimingPeriodComparison: Equatable, Sendable {
    public let current: FleetTimingHistoryMeasurement
    public let previous: FleetTimingHistoryMeasurement
    public let windowDurationSeconds: TimeInterval

    public init(
        current: FleetTimingHistoryMeasurement,
        previous: FleetTimingHistoryMeasurement,
        windowDurationSeconds: TimeInterval = 0
    ) {
        self.current = current
        self.previous = previous
        self.windowDurationSeconds = windowDurationSeconds
    }

    public var currentCoverageRatio: Double { coverageRatio(for: current) }
    public var previousCoverageRatio: Double { coverageRatio(for: previous) }
    public var currentCoveragePercent: Int { Int((currentCoverageRatio * 100).rounded(.down)) }
    public var previousCoveragePercent: Int { Int((previousCoverageRatio * 100).rounded(.down)) }

    public var deltaMilliseconds: Int? {
        guard let current = current.averageMilliseconds,
              let previous = previous.averageMilliseconds else { return nil }
        return current - previous
    }

    public var percentChange: Double? {
        guard let deltaMilliseconds,
              let previous = previous.averageMilliseconds,
              previous > 0 else { return nil }
        return Double(deltaMilliseconds) / Double(previous) * 100
    }

    public var direction: FleetTimingChangeDirection? {
        guard let deltaMilliseconds,
              let previous = previous.averageMilliseconds else { return nil }
        let tolerance = max(2.0, Double(previous) * 0.05)
        if abs(Double(deltaMilliseconds)) <= tolerance { return .stable }
        return deltaMilliseconds < 0 ? .faster : .slower
    }

    public var hasPairedEvidence: Bool {
        guard let currentAverage = current.averageMilliseconds,
              let previousAverage = previous.averageMilliseconds else { return false }
        return current.sampleCount > 0
            && previous.sampleCount > 0
            && currentAverage >= 0
            && previousAverage >= 0
    }

    public var isChangeComparable: Bool {
        hasPairedEvidence && direction != nil && deltaMilliseconds != nil
    }

    public var evidenceStrength: FleetTimingEvidenceStrength {
        guard hasPairedEvidence else { return .none }
        let minimumCount = min(current.sampleCount, previous.sampleCount)
        let minimumCoverageRatio = min(currentCoverageRatio, previousCoverageRatio)
        if minimumCount < 2 || minimumCoverageRatio < 0.25 { return .limited }
        if minimumCount < 4 || minimumCoverageRatio < 0.65 { return .fair }
        return .strong
    }

    private func coverageRatio(for measurement: FleetTimingHistoryMeasurement) -> Double {
        guard windowDurationSeconds.isFinite,
              windowDurationSeconds > 0,
              measurement.coverageDurationSeconds.isFinite else { return 0 }
        return min(1, max(0, measurement.coverageDurationSeconds / windowDurationSeconds))
    }
}

public enum FleetHistoryReferenceTimeResolver {
    public static func resolve(
        lastRefresh: Date?,
        newestSampleAt: Date?,
        now: Date = Date()
    ) -> Date {
        [lastRefresh, newestSampleAt]
            .compactMap { $0 }
            .map { min($0, now) }
            .max() ?? now
    }
}

public enum FleetTimingHistoryAnalyzer {
    private struct SampleKey: Hashable {
        let hostID: String
        let timestamp: Date
    }

    public static func summarize(
        samples: [MetricSample],
        metric: FleetTimingMetric,
        endAt: Date = Date()
    ) -> FleetTimingHistoryMeasurement {
        var correctedSamples: [SampleKey: MetricSample] = [:]
        for sample in samples where sample.timestamp <= endAt {
            correctedSamples[SampleKey(hostID: sample.hostID, timestamp: sample.timestamp)] = sample
        }
        let canonicalValues = correctedSamples.values.compactMap { sample -> (value: Int, timestamp: Date)? in
            guard sample.state == .online,
                  let value = metric.value(in: sample),
                  value >= 0 else { return nil }
            return (value, sample.timestamp)
        }
        guard !canonicalValues.isEmpty else {
            return FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
        }
        let values = canonicalValues.map(\.value)
        let average = Double(values.reduce(0, +)) / Double(values.count)
        return FleetTimingHistoryMeasurement(
            averageMilliseconds: Int(average.rounded()),
            sampleCount: values.count,
            coverageDurationSeconds: coverageDuration(for: canonicalValues.map(\.timestamp))
        )
    }

    public static func compare(
        samples: [MetricSample],
        metric: FleetTimingMetric,
        endAt: Date = Date(),
        windowHours: Double
    ) -> FleetTimingPeriodComparison {
        let empty = FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
        guard windowHours > 0 else {
            return FleetTimingPeriodComparison(current: empty, previous: empty)
        }

        let duration = windowHours * 3_600
        let currentStart = endAt.addingTimeInterval(-duration)
        let previousStart = currentStart.addingTimeInterval(-duration)
        var correctedSamples: [SampleKey: MetricSample] = [:]
        correctedSamples.reserveCapacity(samples.count)

        for sample in samples
        where sample.timestamp >= previousStart && sample.timestamp <= endAt {
            correctedSamples[SampleKey(hostID: sample.hostID, timestamp: sample.timestamp)] = sample
        }

        var currentSamples: [(value: Int, timestamp: Date)] = []
        var previousSamples: [(value: Int, timestamp: Date)] = []
        currentSamples.reserveCapacity(correctedSamples.count)
        previousSamples.reserveCapacity(correctedSamples.count)

        for sample in correctedSamples.values {
            guard sample.state == .online,
                  let value = metric.value(in: sample),
                  value >= 0 else { continue }
            if sample.timestamp >= currentStart {
                currentSamples.append((value, sample.timestamp))
            } else {
                previousSamples.append((value, sample.timestamp))
            }
        }

        return FleetTimingPeriodComparison(
            current: measurement(samples: currentSamples, windowDurationSeconds: duration),
            previous: measurement(samples: previousSamples, windowDurationSeconds: duration),
            windowDurationSeconds: duration
        )
    }

    private static func measurement(
        samples: [(value: Int, timestamp: Date)],
        windowDurationSeconds: TimeInterval
    ) -> FleetTimingHistoryMeasurement {
        guard !samples.isEmpty else {
            return FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
        }
        let values = samples.map(\.value)
        let average = Double(values.reduce(0, +)) / Double(values.count)
        return FleetTimingHistoryMeasurement(
            averageMilliseconds: Int(average.rounded()),
            sampleCount: values.count,
            coverageDurationSeconds: min(
                windowDurationSeconds,
                coverageDuration(for: samples.map(\.timestamp))
            )
        )
    }

    private static func coverageDuration(for timestamps: [Date]) -> TimeInterval {
        guard timestamps.count >= 2,
              let earliest = timestamps.min(),
              let latest = timestamps.max() else { return 0 }
        return max(0, latest.timeIntervalSince(earliest))
    }
}

public struct FleetTimingRank: Identifiable, Equatable, Sendable {
    public let host: FleetHost
    public let snapshot: HostSnapshot
    public let valueMilliseconds: Int?
    public let evidence: FleetTimingEvidence
    public let periodComparison: FleetTimingPeriodComparison?

    public var id: String { host.id }

    public var isMeasured: Bool {
        guard valueMilliseconds != nil else { return false }
        switch evidence {
        case .live: return snapshot.state == .online
        case let .history(sampleCount): return sampleCount > 0
        }
    }

    public init(
        host: FleetHost,
        snapshot: HostSnapshot,
        valueMilliseconds: Int?,
        evidence: FleetTimingEvidence = .live,
        periodComparison: FleetTimingPeriodComparison? = nil
    ) {
        self.host = host
        self.snapshot = snapshot
        self.valueMilliseconds = valueMilliseconds
        self.evidence = evidence
        self.periodComparison = periodComparison
    }
}

public struct FleetTimingChangeSummary: Equatable, Sendable {
    public let fasterCount: Int
    public let stableCount: Int
    public let slowerCount: Int
    public let comparedCount: Int
    public let missingBaselineCount: Int
    public let strongEvidenceCount: Int
    public let fairEvidenceCount: Int
    public let limitedEvidenceCount: Int
    public let unpairedEvidenceCount: Int
    public let biggestMaterialImprovement: FleetTimingRank?
    public let biggestMaterialSlowdown: FleetTimingRank?

    public init(ranks: [FleetTimingRank]) {
        let remoteRanks = ranks.filter { !$0.host.isLocal }
        let measuredRemoteRanks = ranks.filter { !$0.host.isLocal && $0.isMeasured }
        let pairedRanks = measuredRemoteRanks.filter {
            $0.periodComparison?.isChangeComparable == true
        }
        fasterCount = pairedRanks.count {
            $0.periodComparison?.direction == .faster
        }
        stableCount = pairedRanks.count {
            $0.periodComparison?.direction == .stable
        }
        slowerCount = pairedRanks.count {
            $0.periodComparison?.direction == .slower
        }
        comparedCount = fasterCount + stableCount + slowerCount
        missingBaselineCount = measuredRemoteRanks.count - comparedCount
        strongEvidenceCount = remoteRanks.count { $0.periodComparison?.evidenceStrength == .strong }
        fairEvidenceCount = remoteRanks.count { $0.periodComparison?.evidenceStrength == .fair }
        limitedEvidenceCount = remoteRanks.count { $0.periodComparison?.evidenceStrength == .limited }
        unpairedEvidenceCount = remoteRanks.count - strongEvidenceCount - fairEvidenceCount - limitedEvidenceCount
        biggestMaterialImprovement = Self.materialMover(
            in: measuredRemoteRanks,
            direction: .faster,
            largestPercentFirst: false
        )
        biggestMaterialSlowdown = Self.materialMover(
            in: measuredRemoteRanks,
            direction: .slower,
            largestPercentFirst: true
        )
    }

    private static func materialMover(
        in ranks: [FleetTimingRank],
        direction: FleetTimingChangeDirection,
        largestPercentFirst: Bool
    ) -> FleetTimingRank? {
        let candidates = ranks.filter { rank in
            guard let comparison = rank.periodComparison,
                  comparison.isChangeComparable,
                  comparison.direction == direction,
                  comparison.deltaMilliseconds != nil else { return false }
            return true
        }
        let finitePercentCandidates = candidates.filter {
            $0.periodComparison?.percentChange?.isFinite == true
        }
        let rankedCandidates = finitePercentCandidates.isEmpty ? candidates : finitePercentCandidates
        return rankedCandidates
        .sorted { left, right in
            let leftComparison = left.periodComparison!
            let rightComparison = right.periodComparison!
            if let leftPercent = leftComparison.percentChange,
               let rightPercent = rightComparison.percentChange,
               leftPercent != rightPercent {
                return largestPercentFirst ? leftPercent > rightPercent : leftPercent < rightPercent
            }
            let leftDelta = abs(leftComparison.deltaMilliseconds!)
            let rightDelta = abs(rightComparison.deltaMilliseconds!)
            if leftDelta != rightDelta { return leftDelta > rightDelta }
            if left.valueMilliseconds != right.valueMilliseconds {
                return (left.valueMilliseconds ?? Int.max) < (right.valueMilliseconds ?? Int.max)
            }
            return FleetTimingRanker.nameComesFirst(left, right)
        }
        .first
    }
}

public struct FleetTimingSummary: Equatable, Sendable {
    public let measuredCount: Int
    public let comparableCount: Int
    public let bestMilliseconds: Int?
    public let medianMilliseconds: Int?
    public let spreadMilliseconds: Int?

    public init(ranks: [FleetTimingRank]) {
        comparableCount = ranks.filter { !$0.host.isLocal }.count

        let values = ranks.compactMap { rank -> Int? in
            guard !rank.host.isLocal, rank.isMeasured else { return nil }
            return rank.valueMilliseconds
        }
        .sorted()

        measuredCount = values.count
        bestMilliseconds = values.first
        spreadMilliseconds = values.first.flatMap { best in
            values.last.map { max(0, $0 - best) }
        }

        guard !values.isEmpty else {
            medianMilliseconds = nil
            return
        }

        let midpoint = values.count / 2
        if values.count.isMultiple(of: 2) {
            medianMilliseconds = Int(
                ((Double(values[midpoint - 1]) + Double(values[midpoint])) / 2).rounded()
            )
        } else {
            medianMilliseconds = values[midpoint]
        }
    }
}

public enum FleetTimingRanker {
    public static func rank(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        metric: FleetTimingMetric
    ) -> [FleetTimingRank] {
        sortedBySpeed(hosts.map { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            return FleetTimingRank(
                host: host,
                snapshot: snapshot,
                valueMilliseconds: host.isLocal ? nil : metric.value(in: snapshot)
            )
        })
    }

    public static func rank(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        history: [String: FleetTimingHistoryMeasurement]
    ) -> [FleetTimingRank] {
        sortedBySpeed(hosts.map { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            let measurement = history[host.id]
                ?? FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
            return FleetTimingRank(
                host: host,
                snapshot: snapshot,
                valueMilliseconds: host.isLocal ? nil : measurement.averageMilliseconds,
                evidence: .history(sampleCount: host.isLocal ? 0 : measurement.sampleCount)
            )
        })
    }

    public static func rank(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        periodComparisons: [String: FleetTimingPeriodComparison],
        ordering: FleetTimingRankingMode = .speed
    ) -> [FleetTimingRank] {
        let empty = FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
        let ranks = hosts.map { host in
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            let comparison = periodComparisons[host.id]
                ?? FleetTimingPeriodComparison(current: empty, previous: empty)
            return FleetTimingRank(
                host: host,
                snapshot: snapshot,
                valueMilliseconds: host.isLocal ? nil : comparison.current.averageMilliseconds,
                evidence: .history(sampleCount: host.isLocal ? 0 : comparison.current.sampleCount),
                periodComparison: host.isLocal ? nil : comparison
            )
        }
        switch ordering {
        case .speed: return sortedBySpeed(ranks)
        case .change: return sortedByChange(ranks)
        }
    }

    private static func sortedBySpeed(_ ranks: [FleetTimingRank]) -> [FleetTimingRank] {
        ranks.sorted { left, right in
            if left.isMeasured != right.isMeasured { return left.isMeasured }
            if left.isMeasured,
               let leftValue = left.valueMilliseconds,
               let rightValue = right.valueMilliseconds {
                if leftValue != rightValue { return leftValue < rightValue }
                return nameComesFirst(left, right)
            }
            if left.host.isLocal != right.host.isLocal { return !left.host.isLocal }
            let leftHasBaseline = left.periodComparison?.previous.averageMilliseconds != nil
                && (left.periodComparison?.previous.sampleCount ?? 0) > 0
            let rightHasBaseline = right.periodComparison?.previous.averageMilliseconds != nil
                && (right.periodComparison?.previous.sampleCount ?? 0) > 0
            if leftHasBaseline != rightHasBaseline { return leftHasBaseline }
            let leftOnline = left.snapshot.state == .online
            let rightOnline = right.snapshot.state == .online
            if leftOnline != rightOnline { return leftOnline }

            switch (left.valueMilliseconds, right.valueMilliseconds) {
            case let (leftValue?, rightValue?):
                if leftValue != rightValue { return leftValue < rightValue }
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
            return nameComesFirst(left, right)
        }
    }

    private enum ChangeSortBucket: Int {
        case comparable
        case measuredWithoutBaseline
        case previousOnly
        case noData
        case localObserver
    }

    private static func sortedByChange(_ ranks: [FleetTimingRank]) -> [FleetTimingRank] {
        ranks.sorted { left, right in
            let leftBucket = changeSortBucket(for: left)
            let rightBucket = changeSortBucket(for: right)
            if leftBucket != rightBucket { return leftBucket.rawValue < rightBucket.rawValue }

            switch leftBucket {
            case .comparable:
                let leftComparison = left.periodComparison!
                let rightComparison = right.periodComparison!
                let leftDirection = changeDirectionOrder(leftComparison.direction!)
                let rightDirection = changeDirectionOrder(rightComparison.direction!)
                if leftDirection != rightDirection { return leftDirection < rightDirection }
                switch (leftComparison.percentChange, rightComparison.percentChange) {
                case let (leftPercent?, rightPercent?):
                    if leftPercent != rightPercent { return leftPercent < rightPercent }
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
                let leftDelta = leftComparison.deltaMilliseconds!
                let rightDelta = rightComparison.deltaMilliseconds!
                if leftDelta != rightDelta { return leftDelta < rightDelta }
                if left.valueMilliseconds != right.valueMilliseconds {
                    return (left.valueMilliseconds ?? Int.max) < (right.valueMilliseconds ?? Int.max)
                }
            case .measuredWithoutBaseline:
                if left.valueMilliseconds != right.valueMilliseconds {
                    return (left.valueMilliseconds ?? Int.max) < (right.valueMilliseconds ?? Int.max)
                }
            case .previousOnly:
                let leftPrevious = left.periodComparison?.previous.averageMilliseconds ?? Int.max
                let rightPrevious = right.periodComparison?.previous.averageMilliseconds ?? Int.max
                if leftPrevious != rightPrevious { return leftPrevious < rightPrevious }
            case .noData:
                let leftOnline = left.snapshot.state == .online
                let rightOnline = right.snapshot.state == .online
                if leftOnline != rightOnline { return leftOnline }
            case .localObserver:
                break
            }
            return nameComesFirst(left, right)
        }
    }

    private static func changeSortBucket(for rank: FleetTimingRank) -> ChangeSortBucket {
        if rank.host.isLocal { return .localObserver }
        if rank.isMeasured,
           let comparison = rank.periodComparison,
           comparison.isChangeComparable {
            return .comparable
        }
        if rank.isMeasured { return .measuredWithoutBaseline }
        if let comparison = rank.periodComparison,
           comparison.previous.sampleCount > 0,
           comparison.previous.averageMilliseconds != nil {
            return .previousOnly
        }
        return .noData
    }

    private static func changeDirectionOrder(_ direction: FleetTimingChangeDirection) -> Int {
        switch direction {
        case .faster: 0
        case .stable: 1
        case .slower: 2
        }
    }

    fileprivate static func nameComesFirst(_ left: FleetTimingRank, _ right: FleetTimingRank) -> Bool {
        let nameOrder = left.host.displayName.localizedCaseInsensitiveCompare(right.host.displayName)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return left.host.id < right.host.id
    }
}

public enum FleetComparisonReportBuilder {
    public static func build(
        metric: FleetTimingMetric,
        ranks: [FleetTimingRank],
        scopeLabel: String = "Live",
        ordering: FleetTimingRankingMode = .speed,
        generatedAt: Date = Date()
    ) -> String {
        var lines = [
            "Fleetlight comparison — \(metric.displayName) — \(scopeLabel) — \(generatedAt.formatted(date: .abbreviated, time: .standard))",
            "Ordering: \(ordering.reportDescription)",
        ]
        let best = ranks.compactMap { rank in
            rank.isMeasured ? rank.valueMilliseconds : nil
        }.min()

        var changeOrdinal = 0
        for (index, rank) in ranks.enumerated() {
            let value = rank.isMeasured ? rank.valueMilliseconds.map { "\($0) ms" } ?? "unavailable" : "unavailable"
            let delta = rank.valueMilliseconds.flatMap { value -> String? in
                guard rank.isMeasured, let best else { return nil }
                if ordering == .change {
                    return value == best
                        ? "fastest current timing"
                        : "current speed +\(value - best) ms from fastest"
                }
                return value == best ? "fastest" : "+\(value - best) ms"
            }
            let evidence: String?
            let route: String?
            let state: String
            switch rank.evidence {
            case .live:
                evidence = nil
                route = rank.snapshot.routeName.map { "route \($0)" }
                state = rank.snapshot.state.rawValue
            case let .history(sampleCount):
                if rank.host.isLocal {
                    evidence = nil
                } else if let comparison = rank.periodComparison {
                    evidence = periodEvidence(comparison)
                } else if sampleCount > 0 {
                    evidence = "\(sampleCount) verified samples"
                } else {
                    evidence = nil
                }
                route = nil
                state = rank.host.isLocal ? "local observer excluded" : "currently \(rank.snapshot.state.rawValue)"
            }
            let facts = [value, delta, evidence, route, state].compactMap { $0 }.joined(separator: " · ")
            let ordinal: String
            if ordering == .change {
                if !rank.host.isLocal, rank.periodComparison?.isChangeComparable == true {
                    changeOrdinal += 1
                    ordinal = "\(changeOrdinal)."
                } else {
                    ordinal = "—"
                }
            } else {
                ordinal = "\(index + 1)."
            }
            lines.append("\(ordinal) \(rank.host.displayName): \(facts)")
        }
        return lines.joined(separator: "\n")
    }

    private static func periodEvidence(_ comparison: FleetTimingPeriodComparison) -> String? {
        var facts = ["\(comparison.evidenceStrength.displayName.lowercased()) evidence"]
        if let previous = comparison.previous.averageMilliseconds,
           comparison.previous.sampleCount > 0 {
            facts.append("previous \(previous) ms")
        } else {
            facts.append("previous unavailable")
        }
        if let direction = comparison.direction,
           let delta = comparison.deltaMilliseconds {
            switch direction {
            case .faster:
                facts.append("faster by \(abs(delta)) ms")
            case .stable:
                facts.append("stable")
            case .slower:
                facts.append("slower by \(abs(delta)) ms")
            }
        }
        facts.append(
            "coverage \(comparison.currentCoveragePercent)% current (\(sampleLabel(comparison.current.sampleCount))) / \(comparison.previousCoveragePercent)% previous (\(sampleLabel(comparison.previous.sampleCount)))"
        )
        return facts.isEmpty ? nil : facts.joined(separator: " · ")
    }

    private static func sampleLabel(_ count: Int) -> String {
        "\(count) sample\(count == 1 ? "" : "s")"
    }
}

public struct CodexDesktopAppSummary: Sendable, Equatable {
    public let installedCount: Int
    public let offlineCount: Int
    public let missingCount: Int
    public let checkingCount: Int

    public init(installedCount: Int, offlineCount: Int, missingCount: Int, checkingCount: Int) {
        self.installedCount = installedCount
        self.offlineCount = offlineCount
        self.missingCount = missingCount
        self.checkingCount = checkingCount
    }
}

public struct CodexDesktopAppRelease: Sendable, Equatable {
    public let version: String
    public let build: String

    public init(version: String, build: String) {
        self.version = version
        self.build = build
    }
}

public enum CodexDesktopAppReleaseState: String, Sendable {
    case current
    case updateAvailable
    case offline
    case missing
    case unavailable
}

public struct CodexDesktopAppReleaseSummary: Sendable, Equatable {
    public let currentCount: Int
    public let updateAvailableCount: Int
    public let macOSUpdateAvailableCount: Int
    public let linuxUpdateAvailableCount: Int
    public let offlineCount: Int
    public let missingCount: Int
    public let unavailableCount: Int

    public init(
        currentCount: Int,
        updateAvailableCount: Int,
        macOSUpdateAvailableCount: Int = 0,
        linuxUpdateAvailableCount: Int = 0,
        offlineCount: Int,
        missingCount: Int,
        unavailableCount: Int
    ) {
        self.currentCount = currentCount
        self.updateAvailableCount = updateAvailableCount
        self.macOSUpdateAvailableCount = macOSUpdateAvailableCount
        self.linuxUpdateAvailableCount = linuxUpdateAvailableCount
        self.offlineCount = offlineCount
        self.missingCount = missingCount
        self.unavailableCount = unavailableCount
    }
}

public enum CodexDesktopAppSnapshotMerger {
    public static func preservingReleaseCheck(
        probed: HostSnapshot,
        previous: HostSnapshot?
    ) -> HostSnapshot {
        var snapshot = probed
        guard let previous,
              let releaseCheckedAt = previous.codexDesktopAppReleaseCheckedAt else {
            return snapshot
        }

        // A failed health probe cannot tell us that an installed desktop app or
        // its last verified release result changed. Carry those facts through a
        // transient disconnect so the next successful probe can either preserve
        // them (same installed version) or invalidate them (changed version).
        if snapshot.state != .online {
            snapshot.codexDesktopAppVersion = previous.codexDesktopAppVersion
            snapshot.codexDesktopAppBuild = previous.codexDesktopAppBuild
            snapshot.codexDesktopAppPlatform = previous.codexDesktopAppPlatform
            snapshot.codexDesktopAppUpdateProvider = previous.codexDesktopAppUpdateProvider
            snapshot.codexDesktopAppAvailableVersion = previous.codexDesktopAppAvailableVersion
            snapshot.codexDesktopAppUpdateAvailable = previous.codexDesktopAppUpdateAvailable
            snapshot.codexDesktopAppReleaseCheckedAt = releaseCheckedAt
            return snapshot
        }

        guard previous.codexDesktopAppVersion == snapshot.codexDesktopAppVersion else {
            snapshot.codexDesktopAppReleaseCheckedAt = nil
            snapshot.codexDesktopAppAvailableVersion = nil
            snapshot.codexDesktopAppUpdateAvailable = nil
            return snapshot
        }

        let isLinuxApp = previous.codexDesktopAppPlatform == .linux
            || snapshot.codexDesktopAppPlatform == .linux
            || previous.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true
        if isLinuxApp,
           snapshot.state == .online,
           previous.codexDesktopAppUpdateProvider?.isLinuxPackageProvider == true,
           snapshot.codexDesktopAppUpdateProvider != previous.codexDesktopAppUpdateProvider {
            snapshot.codexDesktopAppAvailableVersion = nil
            snapshot.codexDesktopAppUpdateAvailable = nil
            snapshot.codexDesktopAppReleaseCheckedAt = nil
            return snapshot
        }

        snapshot.codexDesktopAppUpdateProvider = previous.codexDesktopAppUpdateProvider
        snapshot.codexDesktopAppAvailableVersion = previous.codexDesktopAppAvailableVersion
        snapshot.codexDesktopAppUpdateAvailable = previous.codexDesktopAppUpdateAvailable
        snapshot.codexDesktopAppReleaseCheckedAt = releaseCheckedAt
        return snapshot
    }
}

public enum CodexDesktopAppReleaseChecker {
    public static func latestRelease(fromAppcastXML xml: String) -> CodexDesktopAppRelease? {
        guard let itemStart = xml.range(of: "<item>"),
              let itemEnd = xml.range(of: "</item>", range: itemStart.upperBound..<xml.endIndex) else {
            return nil
        }
        let item = String(xml[itemStart.upperBound..<itemEnd.lowerBound])
        guard let version = value(forTag: "sparkle:shortVersionString", in: item),
              let build = value(forTag: "sparkle:version", in: item),
              Int(build) != nil else {
            return nil
        }
        return CodexDesktopAppRelease(version: version, build: build)
    }

    public static func state(
        snapshot: HostSnapshot,
        latestRelease: CodexDesktopAppRelease?
    ) -> CodexDesktopAppReleaseState {
        state(
            provider: snapshot.codexDesktopAppUpdateProvider
                ?? snapshot.codexDesktopAppPlatform?.updateProvider
                ?? .macOSAppcast,
            snapshot: snapshot,
            latestRelease: latestRelease
        )
    }

    public static func state(
        host: FleetHost,
        snapshot: HostSnapshot,
        latestRelease: CodexDesktopAppRelease?
    ) -> CodexDesktopAppReleaseState {
        state(
            provider: snapshot.codexDesktopAppUpdateProvider
                ?? host.codexDesktopAppUpdateProvider
                ?? .macOSAppcast,
            snapshot: snapshot,
            latestRelease: latestRelease
        )
    }

    public static func provider(
        for host: FleetHost,
        snapshot: HostSnapshot
    ) -> CodexDesktopAppUpdateProvider? {
        snapshot.codexDesktopAppUpdateProvider ?? host.codexDesktopAppUpdateProvider
    }

    public static func availableVersion(
        for host: FleetHost,
        snapshot: HostSnapshot,
        latestRelease: CodexDesktopAppRelease?
    ) -> String? {
        switch provider(for: host, snapshot: snapshot) {
        case .linuxAPT, .linuxPacman:
            return snapshot.codexDesktopAppAvailableVersion
        case .macOSAppcast:
            return latestRelease?.version
        case nil:
            return nil
        }
    }

    private static func state(
        provider: CodexDesktopAppUpdateProvider,
        snapshot: HostSnapshot,
        latestRelease: CodexDesktopAppRelease?
    ) -> CodexDesktopAppReleaseState {
        if snapshot.state == .unreachable { return .offline }
        guard snapshot.state == .online else { return .unavailable }
        guard let installedVersion = snapshot.codexDesktopAppVersion else { return .missing }

        switch provider {
        case .macOSAppcast:
            guard let installedBuild = snapshot.codexDesktopAppBuild.flatMap(Int.init),
                  let latestBuild = latestRelease.flatMap({ Int($0.build) }) else {
                return .unavailable
            }
            return installedBuild < latestBuild ? .updateAvailable : .current
        case .linuxAPT, .linuxPacman:
            guard snapshot.codexDesktopAppReleaseCheckedAt != nil else {
                return .unavailable
            }
            if let updateAvailable = snapshot.codexDesktopAppUpdateAvailable {
                return updateAvailable ? .updateAvailable : .current
            }
            if snapshot.codexDesktopAppAvailableVersion == installedVersion {
                return .current
            }
            // Debian package ordering is deliberately delegated to dpkg on the
            // target. Never compare Linux package versions lexically in Swift.
            return .unavailable
        }
    }

    public static func summarize(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        latestRelease: CodexDesktopAppRelease?
    ) -> CodexDesktopAppReleaseSummary {
        var current = 0
        var updates = 0
        var macUpdates = 0
        var linuxUpdates = 0
        var offline = 0
        var missing = 0
        var unavailable = 0

        for host in hosts where host.supportsCodexDesktopApp {
            switch state(host: host, snapshot: snapshots[host.id] ?? HostSnapshot(), latestRelease: latestRelease) {
            case .current: current += 1
            case .updateAvailable:
                updates += 1
                let snapshot = snapshots[host.id] ?? HostSnapshot()
                if provider(for: host, snapshot: snapshot)?.isLinuxPackageProvider == true {
                    linuxUpdates += 1
                } else {
                    macUpdates += 1
                }
            case .offline: offline += 1
            case .missing: missing += 1
            case .unavailable: unavailable += 1
            }
        }

        return CodexDesktopAppReleaseSummary(
            currentCount: current,
            updateAvailableCount: updates,
            macOSUpdateAvailableCount: macUpdates,
            linuxUpdateAvailableCount: linuxUpdates,
            offlineCount: offline,
            missingCount: missing,
            unavailableCount: unavailable
        )
    }

    private static func value(forTag tag: String, in xml: String) -> String? {
        guard let start = xml.range(of: "<\(tag)>"),
              let end = xml.range(of: "</\(tag)>", range: start.upperBound..<xml.endIndex) else {
            return nil
        }
        let value = xml[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

public enum ReleaseCheckFreshness {
    public static func label(
        checkedAt: Date?,
        now: Date = Date(),
        failed: Bool
    ) -> String {
        guard let checkedAt else { return "Not checked yet" }
        let elapsed = max(0, now.timeIntervalSince(checkedAt))
        let age: String
        switch elapsed {
        case ..<60:
            age = "just now"
        case ..<3_600:
            age = "\(max(1, Int(elapsed / 60)))m ago"
        case ..<86_400:
            age = "\(max(1, Int(elapsed / 3_600)))h ago"
        default:
            age = "\(max(1, Int(elapsed / 86_400)))d ago"
        }
        return failed ? "Last attempt \(age)" : "Checked \(age)"
    }
}

public struct CodexUpdateAlert: Sendable, Equatable {
    public let releaseKey: String
    public let title: String
    public let body: String
    public let identifier: String

    public init(releaseKey: String, title: String, body: String, identifier: String) {
        self.releaseKey = releaseKey
        self.title = title
        self.body = body
        self.identifier = identifier
    }
}

public enum CodexUpdateAlertPlanner {
    public static func cliAlert(
        latestVersion: String?,
        updateCount: Int,
        lastNotifiedVersion: String?
    ) -> CodexUpdateAlert? {
        guard updateCount > 0,
              let latestVersion,
              latestVersion != lastNotifiedVersion else { return nil }
        let machines = updateCount == 1 ? "1 machine" : "\(updateCount) machines"
        return CodexUpdateAlert(
            releaseKey: latestVersion,
            title: "Codex CLI update available",
            body: "Version \(latestVersion) is available for \(machines).",
            identifier: "codex-cli-update-\(latestVersion)"
        )
    }

    public static func desktopAppAlert(
        latestRelease: CodexDesktopAppRelease?,
        updateCount macUpdateCount: Int,
        lastNotifiedBuild: String?
    ) -> CodexUpdateAlert? {
        guard macUpdateCount > 0,
              let latestRelease,
              latestRelease.build != lastNotifiedBuild else { return nil }
        let macs = macUpdateCount == 1 ? "1 Mac" : "\(macUpdateCount) Macs"
        return CodexUpdateAlert(
            releaseKey: latestRelease.build,
            title: "ChatGPT macOS app update available",
            body: "Version \(latestRelease.version) (build \(latestRelease.build)) is available for \(macs).",
            identifier: "codex-mac-app-update-\(latestRelease.build)"
        )
    }

    public static func linuxDesktopAppAlert(
        candidateVersionsByHost: [String: String],
        lastNotifiedReleaseKey: String?
    ) -> CodexUpdateAlert? {
        let candidates = candidateVersionsByHost
            .filter { !$0.key.isEmpty && !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
        guard !candidates.isEmpty else { return nil }
        let releaseKey = candidates.map { "\($0.key)=\($0.value)" }.joined(separator: "|")
        guard releaseKey != lastNotifiedReleaseKey else { return nil }
        let versions = Array(Set(candidates.map(\.value))).sorted().joined(separator: ", ")
        let machines = candidates.count == 1 ? "1 Linux machine" : "\(candidates.count) Linux machines"
        return CodexUpdateAlert(
            releaseKey: releaseKey,
            title: "ChatGPT Linux app update available",
            body: "APT update\(candidates.count == 1 ? "" : "s") available for \(machines) · \(versions)",
            identifier: "codex-linux-app-update-\(stableIdentifier(for: releaseKey))"
        )
    }

    private static func stableIdentifier(for value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }
}

public struct CodexUpdateCenterSummary: Sendable, Equatable {
    public let cliUpdateCount: Int
    public let desktopAppUpdateCount: Int

    public init(cliUpdateCount: Int, desktopAppUpdateCount: Int) {
        self.cliUpdateCount = max(0, cliUpdateCount)
        self.desktopAppUpdateCount = max(0, desktopAppUpdateCount)
    }

    public var totalUpdateCount: Int {
        cliUpdateCount + desktopAppUpdateCount
    }

    public var detail: String {
        guard totalUpdateCount > 0 else { return "No updates available" }
        var parts: [String] = []
        if cliUpdateCount > 0 {
            parts.append("\(cliUpdateCount) CLI")
        }
        if desktopAppUpdateCount > 0 {
            parts.append("\(desktopAppUpdateCount) desktop app")
        }
        return parts.joined(separator: " · ")
    }

    public var confirmationTitle: String {
        let noun = totalUpdateCount == 1 ? "update" : "updates"
        return "Run \(totalUpdateCount) Codex \(noun)?"
    }

    public var confirmationDetail: String {
        var phases: [String] = []
        if cliUpdateCount > 0 {
            phases.append("\(cliUpdateCount) CLI update\(cliUpdateCount == 1 ? "" : "s")")
        }
        if desktopAppUpdateCount > 0 {
            phases.append("\(desktopAppUpdateCount) desktop app update\(desktopAppUpdateCount == 1 ? "" : "s")")
        }
        return phases.isEmpty
            ? "There are no available updates to run."
            : "Fleetlight will run " + phases.joined(separator: ", then ") + "."
    }
}

public enum CodexDesktopAppReportBuilder {
    public static func summarize(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot]
    ) -> CodexDesktopAppSummary {
        var installed = 0
        var offline = 0
        var missing = 0
        var checking = 0

        for host in hosts where host.supportsCodexDesktopApp {
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            switch snapshot.state {
            case .online:
                if snapshot.codexDesktopAppVersion == nil {
                    missing += 1
                } else {
                    installed += 1
                }
            case .unreachable:
                offline += 1
            case .checking, .waking:
                checking += 1
            }
        }

        return CodexDesktopAppSummary(
            installedCount: installed,
            offlineCount: offline,
            missingCount: missing,
            checkingCount: checking
        )
    }

    public static func build(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        latestRelease: CodexDesktopAppRelease? = nil,
        generatedAt: Date = Date()
    ) -> String {
        let appHosts = hosts.filter(\.supportsCodexDesktopApp)
        let summary = summarize(hosts: appHosts, snapshots: snapshots)
        var lines = [
            "Fleetlight ChatGPT desktop app report — \(generatedAt.formatted(date: .abbreviated, time: .standard))",
            "Configured \(appHosts.count) · Installed \(summary.installedCount) · Offline \(summary.offlineCount) · Missing \(summary.missingCount) · Checking \(summary.checkingCount)"
        ]
        let macHosts = appHosts.filter { $0.codexDesktopAppUpdateProvider == .macOSAppcast }
        if let latestRelease, !macHosts.isEmpty {
            let releaseSummary = CodexDesktopAppReleaseChecker.summarize(
                hosts: macHosts,
                snapshots: snapshots,
                latestRelease: latestRelease
            )
            lines.append("macOS latest \(latestRelease.version) (build \(latestRelease.build)) · Current \(releaseSummary.currentCount) · Updates \(releaseSummary.updateAvailableCount)")
        }

        for host in appHosts {
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            var facts: [String]
            switch snapshot.state {
            case .checking:
                facts = ["Checking"]
            case .waking:
                facts = ["Waking"]
            case .unreachable:
                facts = ["Offline"]
            case .online:
                if let version = snapshot.codexDesktopAppVersion {
                    let build = snapshot.codexDesktopAppBuild.map { " (build \($0))" } ?? ""
                    let platform = (snapshot.codexDesktopAppPlatform ?? host.codexDesktopAppPlatform)?.displayName
                    facts = ["Installed \(version)\(build)"]
                    if let platform { facts.append(platform) }
                } else {
                    facts = ["Not installed"]
                }
            }
            if let checkedAt = snapshot.checkedAt {
                facts.append("installed status checked \(checkedAt.formatted(date: .abbreviated, time: .standard))")
            }
            if let releaseCheckedAt = snapshot.codexDesktopAppReleaseCheckedAt {
                facts.append("release checked \(releaseCheckedAt.formatted(date: .abbreviated, time: .standard))")
            } else {
                facts.append("release not yet checked")
            }
            if CodexDesktopAppReleaseChecker.state(host: host, snapshot: snapshot, latestRelease: latestRelease) == .updateAvailable {
                if let available = CodexDesktopAppReleaseChecker.availableVersion(for: host, snapshot: snapshot, latestRelease: latestRelease) {
                    facts.append("update available (\(available))")
                } else {
                    facts.append("update available")
                }
            }
            if let route = snapshot.routeName {
                facts.append("route \(route)")
            }
            lines.append("• \(host.displayName): \(facts.joined(separator: " · "))")
        }

        return lines.joined(separator: "\n")
    }
}

public struct HistorySummary: Equatable, Sendable {
    public let sampleCount: Int
    public let availabilityPercent: Double?
    public let averageConnectionReadyMilliseconds: Double?
    public let averagePingMilliseconds: Double?
    public let averagePingJitterMilliseconds: Double?
    public let averagePacketLossPercent: Double?
    public let averageProbeDurationMilliseconds: Double?
    public let averageProbeWorkMilliseconds: Double?
    public let incidentCount: Int
}

public enum HistoryAnalyzer {
    public static func recentSamples(
        _ samples: [MetricSample],
        hours: Double,
        now: Date = Date()
    ) -> [MetricSample] {
        let cutoff = now.addingTimeInterval(-hours * 3_600)
        return samples
            .filter { $0.timestamp >= cutoff && $0.timestamp <= now }
            .sorted { $0.timestamp < $1.timestamp }
    }

    public static func recentSortedSamples(
        _ samples: [MetricSample],
        hours: Double,
        now: Date = Date()
    ) -> [MetricSample] {
        guard !samples.isEmpty else { return [] }
        let cutoff = now.addingTimeInterval(-hours * 3_600)
        var lower = 0
        var upper = samples.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if samples[middle].timestamp < cutoff {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower < samples.count else { return [] }

        var endLower = lower
        var endUpper = samples.count
        while endLower < endUpper {
            let middle = (endLower + endUpper) / 2
            if samples[middle].timestamp <= now {
                endLower = middle + 1
            } else {
                endUpper = middle
            }
        }
        guard lower < endLower else { return [] }
        return Array(samples[lower..<endLower])
    }

    public static func availabilityPercent(samples: [MetricSample]) -> Double? {
        guard !samples.isEmpty else { return nil }
        let online = samples.filter { $0.state == .online }.count
        return Double(online) * 100 / Double(samples.count)
    }

    public static func averageConnectionReadyMilliseconds(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap { sample -> Int? in
            guard sample.state == .online else { return nil }
            return sample.connectionReadyMilliseconds
        }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    public static func averagePingMilliseconds(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap(\.pingMilliseconds)
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    public static func averagePingJitterMilliseconds(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap(\.pingJitterMilliseconds)
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    public static func averagePacketLossPercent(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap(\.packetLossPercent)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    public static func averageProbeDurationMilliseconds(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap { sample -> Int? in
            guard sample.state == .online else { return nil }
            return sample.effectiveProbeDurationMilliseconds
        }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    public static func averageProbeWorkMilliseconds(samples: [MetricSample]) -> Double? {
        let values = samples.compactMap { sample -> Int? in
            guard sample.state == .online else { return nil }
            return sample.probeWorkMilliseconds
        }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    public static func incidentCount(samples: [MetricSample]) -> Int {
        guard let first = samples.first else { return 0 }
        var incidents = 0
        var previousWasHealthy = first.state == .online && first.serviceAttentionCount == 0

        for sample in samples.dropFirst() {
            let isHealthy = sample.state == .online && sample.serviceAttentionCount == 0
            if previousWasHealthy && !isHealthy { incidents += 1 }
            previousWasHealthy = isHealthy
        }
        return incidents
    }

    public static func summary(samples: [MetricSample]) -> HistorySummary {
        var onlineCount = 0
        var ready = (total: 0.0, count: 0)
        var ping = (total: 0.0, count: 0)
        var jitter = (total: 0.0, count: 0)
        var loss = (total: 0.0, count: 0)
        var probe = (total: 0.0, count: 0)
        var work = (total: 0.0, count: 0)
        var incidents = 0
        var previousWasHealthy: Bool?

        for sample in samples {
            let isOnline = sample.state == .online
            if isOnline {
                onlineCount += 1
                if let value = sample.connectionReadyMilliseconds {
                    ready.total += Double(value)
                    ready.count += 1
                }
                if let value = sample.effectiveProbeDurationMilliseconds {
                    probe.total += Double(value)
                    probe.count += 1
                }
                if let value = sample.probeWorkMilliseconds {
                    work.total += Double(value)
                    work.count += 1
                }
            }
            if let value = sample.pingMilliseconds {
                ping.total += Double(value)
                ping.count += 1
            }
            if let value = sample.pingJitterMilliseconds {
                jitter.total += Double(value)
                jitter.count += 1
            }
            if let value = sample.packetLossPercent {
                loss.total += value
                loss.count += 1
            }

            let isHealthy = isOnline && sample.serviceAttentionCount == 0
            if previousWasHealthy == true && !isHealthy { incidents += 1 }
            previousWasHealthy = isHealthy
        }

        func average(_ values: (total: Double, count: Int)) -> Double? {
            values.count > 0 ? values.total / Double(values.count) : nil
        }
        return HistorySummary(
            sampleCount: samples.count,
            availabilityPercent: samples.isEmpty ? nil : Double(onlineCount) * 100 / Double(samples.count),
            averageConnectionReadyMilliseconds: average(ready),
            averagePingMilliseconds: average(ping),
            averagePingJitterMilliseconds: average(jitter),
            averagePacketLossPercent: average(loss),
            averageProbeDurationMilliseconds: average(probe),
            averageProbeWorkMilliseconds: average(work),
            incidentCount: incidents
        )
    }

    public static func nearestSample(to timestamp: Date, in sortedSamples: [MetricSample]) -> MetricSample? {
        guard !sortedSamples.isEmpty else { return nil }
        var lower = 0
        var upper = sortedSamples.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if sortedSamples[middle].timestamp < timestamp {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        if lower == 0 { return sortedSamples[0] }
        if lower == sortedSamples.count { return sortedSamples[lower - 1] }
        let before = sortedSamples[lower - 1]
        let after = sortedSamples[lower]
        return timestamp.timeIntervalSince(before.timestamp) <= after.timestamp.timeIntervalSince(timestamp)
            ? before
            : after
    }
}

public enum HistoryIndexBuilder {
    public static func build(samples: [MetricSample]) -> [String: [MetricSample]] {
        var grouped: [String: [MetricSample]] = [:]
        var unorderedHostIDs: Set<String> = []
        for sample in samples {
            if let previous = grouped[sample.hostID]?.last,
               previous.timestamp > sample.timestamp {
                unorderedHostIDs.insert(sample.hostID)
            }
            grouped[sample.hostID, default: []].append(sample)
        }
        for hostID in unorderedHostIDs {
            grouped[hostID]?.sort {
                $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp < $1.timestamp
            }
        }
        return grouped
    }
}

public enum TrendSampleDownsampler {
    public static func downsample(_ samples: [MetricSample], maxPoints: Int = 600) -> [MetricSample] {
        guard maxPoints > 1, samples.count > maxPoints else { return samples }

        var required = Set([0, samples.count - 1])
        for index in samples.indices.dropFirst() {
            let sample = samples[index]
            let previous = samples[index - 1]
            let stateChanged = sample.state != previous.state
            let lossChanged = ((sample.packetLossPercent ?? 0) > 0)
                != ((previous.packetLossPercent ?? 0) > 0)
            let serviceAttentionChanged = (sample.serviceAttentionCount > 0)
                != (previous.serviceAttentionCount > 0)
            if stateChanged || lossChanged || serviceAttentionChanged {
                required.insert(index - 1)
                required.insert(index)
            }
        }

        let eventBudget = max(2, maxPoints * 3 / 5)
        if required.count > eventBudget {
            required = Set(evenlySelected(Array(required).sorted(), count: eventBudget))
        }

        let metricCount = 8
        let availableForExtrema = maxPoints - required.count
        let bucketCount = max(1, availableForExtrema / (metricCount * 2))
        var extrema = Set<Int>()
        for bucket in 0..<bucketCount {
            let start = bucket * samples.count / bucketCount
            let end = min(samples.count, (bucket + 1) * samples.count / bucketCount)
            guard start < end else { continue }
            for metric in 0..<metricCount {
                var minimum: (index: Int, value: Double)?
                var maximum: (index: Int, value: Double)?
                for index in start..<end {
                    guard let value = metricValue(metric, sample: samples[index]) else { continue }
                    if minimum == nil || value < minimum!.value { minimum = (index, value) }
                    if maximum == nil || value > maximum!.value { maximum = (index, value) }
                }
                if let minimum { extrema.insert(minimum.index) }
                if let maximum { extrema.insert(maximum.index) }
            }
        }

        var selected = required
        let extremaCandidates = Array(extrema.subtracting(required)).sorted()
        selected.formUnion(evenlySelected(extremaCandidates, count: maxPoints - selected.count))

        if selected.count < maxPoints {
            let remaining = samples.indices.filter { !selected.contains($0) }
            selected.formUnion(evenlySelected(remaining, count: maxPoints - selected.count))
        }
        return selected.sorted().prefix(maxPoints).map { samples[$0] }
    }

    private static func metricValue(_ metric: Int, sample: MetricSample) -> Double? {
        switch metric {
        case 0: sample.pingMilliseconds.map(Double.init)
        case 1: sample.pingJitterMilliseconds.map(Double.init)
        case 2: sample.connectionReadyMilliseconds.map(Double.init)
        case 3: sample.effectiveProbeDurationMilliseconds.map(Double.init)
        case 4: sample.diskPercent.map(Double.init)
        case 5: sample.memoryPercent.map(Double.init)
        case 6: sample.loadAverage
        default: sample.packetLossPercent
        }
    }

    private static func evenlySelected(_ indices: [Int], count: Int) -> [Int] {
        guard count > 0, !indices.isEmpty else { return [] }
        guard indices.count > count else { return indices }
        guard count > 1 else { return [indices[indices.count / 2]] }
        return (0..<count).map { position in
            indices[position * (indices.count - 1) / (count - 1)]
        }
    }
}

public enum TrendLineSegmenter {
    public static func segments(
        source: [MetricSample],
        rendered: [MetricSample],
        maximumGap: TimeInterval,
        isRenderable: (MetricSample) -> Bool
    ) -> [[MetricSample]] {
        guard maximumGap > 0, !source.isEmpty, !rendered.isEmpty else { return [] }
        let renderedIDs = Set(rendered.map(\.id))
        var result: [[MetricSample]] = []
        var current: [MetricSample] = []
        var previousTimestamp: Date?

        func finishCurrent() {
            if !current.isEmpty { result.append(current) }
            current.removeAll(keepingCapacity: true)
        }

        for sample in source {
            guard isRenderable(sample) else {
                finishCurrent()
                previousTimestamp = nil
                continue
            }
            if let previousTimestamp {
                let gap = sample.timestamp.timeIntervalSince(previousTimestamp)
                if gap <= 0 || gap > maximumGap { finishCurrent() }
            }
            if renderedIDs.contains(sample.id) { current.append(sample) }
            previousTimestamp = sample.timestamp
        }
        finishCurrent()
        return result
    }
}

public enum IncidentKind: String, Codable, Sendable {
    case hostDown
    case hostRecovered
    case serviceAttention
    case serviceRecovered
    case diskWarning
    case routeChanged
    case wakeVerified
    case wakeUnverified
    case performanceAttention
    case performanceRecovered
    /// A problem that cleared before it lasted the alert delay; kept quietly, never notified.
    case brief

    public var displayName: String {
        switch self {
        case .hostDown: "Host unreachable"
        case .hostRecovered: "Host recovered"
        case .serviceAttention: "Service needs attention"
        case .serviceRecovered: "Service recovered"
        case .diskWarning: "Disk warning"
        case .routeChanged: "Route changed"
        case .wakeVerified: "Wake verified"
        case .wakeUnverified: "Wake unverified"
        case .performanceAttention: "Performance warning"
        case .performanceRecovered: "Performance recovered"
        case .brief: "Cleared before alerting"
        }
    }

    public var systemImage: String {
        switch self {
        case .hostDown: "wifi.slash"
        case .hostRecovered: "checkmark.circle"
        case .serviceAttention: "exclamationmark.triangle"
        case .serviceRecovered: "wrench.and.screwdriver"
        case .diskWarning: "externaldrive.badge.exclamationmark"
        case .routeChanged: "arrow.triangle.branch"
        case .wakeVerified: "power.circle"
        case .wakeUnverified: "power.dotted"
        case .performanceAttention: "gauge.with.dots.needle.67percent"
        case .performanceRecovered: "gauge.with.dots.needle.0percent"
        case .brief: "bell.slash"
        }
    }

    public var category: IncidentCategory {
        switch self {
        case .hostDown, .hostRecovered, .wakeVerified, .wakeUnverified: .availability
        case .serviceAttention, .serviceRecovered: .services
        case .performanceAttention, .performanceRecovered: .performance
        case .diskWarning, .routeChanged, .brief: .system
        }
    }
}

public enum IncidentCategory: String, CaseIterable, Identifiable, Sendable {
    case availability
    case services
    case performance
    case system

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .availability: "Availability"
        case .services: "Services"
        case .performance: "Performance"
        case .system: "System"
        }
    }
}

public struct IncidentEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let hostID: String
    public let kind: IncidentKind
    public let title: String
    public let detail: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        hostID: String,
        kind: IncidentKind,
        title: String,
        detail: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.hostID = hostID
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

public struct ActiveIncidentState: Equatable, Sendable {
    private var eventsByKey: [String: IncidentEvent] = [:]

    public init(events: [IncidentEvent] = []) {
        for event in events.sorted(by: { $0.timestamp < $1.timestamp }) {
            apply(event)
        }
    }

    public var activeEvents: [IncidentEvent] {
        eventsByKey.values.sorted { $0.timestamp > $1.timestamp }
    }

    public var hostDownHostIDs: Set<String> {
        Set(eventsByKey.keys.compactMap { key in
            key.hasPrefix("availability:") ? String(key.dropFirst("availability:".count)) : nil
        })
    }

    public var performanceWarningHostIDs: Set<String> {
        Set(eventsByKey.keys.compactMap { key in
            key.hasPrefix("performance:") ? String(key.dropFirst("performance:".count)) : nil
        })
    }

    public mutating func apply(_ event: IncidentEvent) {
        guard let action = Self.action(for: event) else { return }
        if action.opens {
            eventsByKey[action.key] = event
        } else {
            eventsByKey.removeValue(forKey: action.key)
        }
    }

    private static func action(for event: IncidentEvent) -> (key: String, opens: Bool)? {
        switch event.kind {
        case .hostDown:
            ("availability:\(event.hostID)", true)
        case .hostRecovered:
            ("availability:\(event.hostID)", false)
        case .performanceAttention:
            ("performance:\(event.hostID)", true)
        case .performanceRecovered:
            ("performance:\(event.hostID)", false)
        case .serviceAttention:
            ("service:\(event.hostID):\(serviceName(from: event.title))", true)
        case .serviceRecovered:
            ("service:\(event.hostID):\(serviceName(from: event.title))", false)
        case .diskWarning, .routeChanged, .wakeVerified, .wakeUnverified, .brief:
            nil
        }
    }

    private static func serviceName(from title: String) -> String {
        for suffix in [" needs attention", " recovered"] where title.hasSuffix(suffix) {
            return String(title.dropLast(suffix.count)).lowercased()
        }
        return title.lowercased()
    }
}

public enum RouteProbeState: String, Sendable {
    case checking
    case reachable
    case unreachable
}

public struct RouteProbeResult: Identifiable, Equatable, Sendable {
    public let route: SSHRoute
    public let state: RouteProbeState
    public let latencyMilliseconds: Int?
    public let detail: String
    public let checkedAt: Date?

    public var id: String { route.alias }

    public init(
        route: SSHRoute,
        state: RouteProbeState,
        latencyMilliseconds: Int? = nil,
        detail: String,
        checkedAt: Date? = nil
    ) {
        self.route = route
        self.state = state
        self.latencyMilliseconds = latencyMilliseconds
        self.detail = detail
        self.checkedAt = checkedAt
    }
}

public enum HealthScorer {
    public static func score(
        snapshot: HostSnapshot,
        availability: Double?,
        thresholds: PerformanceThresholds = .default
    ) -> Int {
        if FleetConnectionClassifier.status(for: snapshot) == .accessIssue { return 15 }
        guard snapshot.state == .online else { return 0 }
        var score = Int((availability ?? 100).rounded())

        if let disk = snapshot.diskPercent {
            if disk >= 90 { score -= 15 }
            else if disk >= 80 { score -= 5 }
        }
        if let memory = snapshot.memoryPercent {
            if memory >= 90 { score -= 10 }
            else if memory >= 80 { score -= 4 }
        }

        score -= min(45, snapshot.services.filter { $0.state.needsAttention }.count * 15)
        score -= PerformanceEvaluator.healthPenalty(
            for: PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: thresholds)
        )
        if let route = snapshot.routeName, route.hasPrefix("Via ") || route == "Local network" {
            score -= 5
        }
        return min(100, max(0, score))
    }
}

public enum HistoryCSVBuilder {
    public static func build(samples: [MetricSample]) -> String {
        var rows = ["timestamp,host,state,ping_ms,ping_min_ms,ping_max_ms,jitter_ms,packet_loss_percent,connection_ready_ms,probe_duration_ms,check_work_ms,disk_percent,memory_percent,load,route,service_alerts,detail"]
        let formatter = ISO8601DateFormatter()

        for sample in samples.sorted(by: { $0.timestamp < $1.timestamp }) {
            let connectionReady = sample.connectionReadyMilliseconds.map(String.init) ?? ""
            let ping = sample.pingMilliseconds.map(String.init) ?? ""
            let pingMinimum = sample.pingMinimumMilliseconds.map(String.init) ?? ""
            let pingMaximum = sample.pingMaximumMilliseconds.map(String.init) ?? ""
            let jitter = sample.pingJitterMilliseconds.map(String.init) ?? ""
            let packetLoss = sample.packetLossPercent.map { String(format: "%.1f", $0) } ?? ""
            let probeDuration = sample.effectiveProbeDurationMilliseconds.map(String.init) ?? ""
            let checkWork = sample.probeWorkMilliseconds.map(String.init) ?? ""
            let disk = sample.diskPercent.map(String.init) ?? ""
            let memory = sample.memoryPercent.map(String.init) ?? ""
            let load = sample.loadAverage.map { String(format: "%.2f", $0) } ?? ""
            let fields: [String] = [
                formatter.string(from: sample.timestamp),
                sample.hostID,
                sample.state.rawValue,
                ping,
                pingMinimum,
                pingMaximum,
                jitter,
                packetLoss,
                connectionReady,
                probeDuration,
                checkWork,
                disk,
                memory,
                load,
                sample.routeName ?? "",
                String(sample.serviceAttentionCount),
                sample.detail ?? "",
            ]
            rows.append(fields.map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private static func escape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let elapsedMilliseconds: Int
    public let firstOutputMilliseconds: Int?
    public let timedOut: Bool
    /// True when the runner stopped keeping output because a stream passed its byte limit.
    public let outputTruncated: Bool

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        elapsedMilliseconds: Int,
        firstOutputMilliseconds: Int? = nil,
        timedOut: Bool,
        outputTruncated: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.elapsedMilliseconds = elapsedMilliseconds
        self.firstOutputMilliseconds = firstOutputMilliseconds
        self.timedOut = timedOut
        self.outputTruncated = outputTruncated
    }
}

public struct PingMeasurement: Equatable, Sendable {
    public let minimumMilliseconds: Int?
    public let averageMilliseconds: Int?
    public let maximumMilliseconds: Int?
    public let jitterMilliseconds: Int?
    public let packetLossPercent: Double?

    public init(
        minimumMilliseconds: Int? = nil,
        averageMilliseconds: Int? = nil,
        maximumMilliseconds: Int? = nil,
        jitterMilliseconds: Int? = nil,
        packetLossPercent: Double? = nil
    ) {
        self.minimumMilliseconds = minimumMilliseconds
        self.averageMilliseconds = averageMilliseconds
        self.maximumMilliseconds = maximumMilliseconds
        self.jitterMilliseconds = jitterMilliseconds
        self.packetLossPercent = packetLossPercent
    }
}

public enum PingParser {
    public static func measurement(from output: String) -> PingMeasurement? {
        let summary = output
            .split(whereSeparator: \Character.isNewline)
            .map(String.init)
            .first(where: { $0.contains("min/avg/max") })

        var minimum: Int?
        var average: Int?
        var maximum: Int?
        var jitter: Int?
        if let summary, let equals = summary.firstIndex(of: "=") {
            let values = summary[summary.index(after: equals)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "/")
                .compactMap { field -> Int? in
                    guard let numberText = field.split(whereSeparator: \Character.isWhitespace).first,
                          let number = Double(numberText),
                          number.isFinite,
                          number >= 0,
                          number <= 3_600_000 else { return nil }
                    return Int(number.rounded())
                }
            if values.count >= 4 {
                minimum = values[0]
                average = values[1]
                maximum = values[2]
                jitter = values[3]
            }
        }

        let parsedLoss = output
            .split(whereSeparator: \Character.isNewline)
            .first(where: { $0.contains("packet loss") })?
            .split(whereSeparator: \Character.isWhitespace)
            .first(where: { $0.hasSuffix("%") })
            .flatMap { Double($0.dropLast()) }
        let loss = parsedLoss.flatMap { value in
            value.isFinite && (0...100).contains(value) ? value : nil
        }

        guard average != nil || loss != nil else { return nil }
        return PingMeasurement(
            minimumMilliseconds: minimum,
            averageMilliseconds: average,
            maximumMilliseconds: maximum,
            jitterMilliseconds: jitter,
            packetLossPercent: loss
        )
    }

    public static func averageMilliseconds(from output: String) -> Int? {
        measurement(from: output)?.averageMilliseconds
    }
}

public enum NetworkDiagnosisLevel: String, Sendable {
    case healthy
    case notice
    case warning
}

public struct NetworkDiagnosis: Equatable, Sendable {
    public let level: NetworkDiagnosisLevel
    public let title: String
    public let detail: String

    public init(level: NetworkDiagnosisLevel, title: String, detail: String) {
        self.level = level
        self.title = title
        self.detail = detail
    }
}

public enum NetworkDiagnoser {
    public static func diagnose(snapshot: HostSnapshot) -> NetworkDiagnosis? {
        if snapshot.state == .unreachable, let ping = snapshot.pingMilliseconds {
            return sshFailureDiagnosis(detail: snapshot.detail, ping: ping)
        }

        if let loss = snapshot.packetLossPercent, loss > 0 {
            return NetworkDiagnosis(
                level: loss >= 10 ? .warning : .notice,
                title: "Packet loss detected",
                detail: String(format: "%.1f%% packet loss can cause retries, unstable sessions, and misleading timing spikes.", loss)
            )
        }

        if let jitter = snapshot.pingJitterMilliseconds, jitter >= 30 {
            return NetworkDiagnosis(
                level: jitter >= 60 ? .warning : .notice,
                title: "Network timing is unstable",
                detail: "Jitter is \(jitter) ms. The route is varying significantly between packets."
            )
        }

        if let ping = snapshot.pingMilliseconds, ping >= 150 {
            return NetworkDiagnosis(
                level: .notice,
                title: "Network round trip is elevated",
                detail: "Ping is \(ping) ms, so the network path is contributing materially to the total."
            )
        }

        if let ping = snapshot.pingMilliseconds,
           let ready = snapshot.connectionReadyMilliseconds,
           let checks = snapshot.probeWorkMilliseconds {
            return NetworkDiagnosis(
                level: .healthy,
                title: "Network path looks healthy",
                detail: "Ping is \(ping) ms; the remaining time is SSH setup (\(ready) ms) and remote checks (\(checks) ms)."
            )
        }

        return nil
    }

    private static func sshFailureDiagnosis(detail: String, ping: Int) -> NetworkDiagnosis {
        let message = detail.lowercased()
        let answered = "The host answered ping in \(ping) ms"

        if contains(message, any: ["host key verification failed", "remote host identification has changed"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH host identity blocked",
                detail: "\(answered), but SSH rejected its saved identity. Verify the fingerprint before updating this observer’s known_hosts entry."
            )
        }
        if contains(message, any: ["permission denied", "publickey", "authentication failed", "too many authentication failures"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH authentication rejected",
                detail: "\(answered), but non-interactive authentication was rejected. Diagnose in Terminal and verify this observer’s SSH key or agent."
            )
        }
        if contains(message, any: ["could not resolve hostname", "name or service not known", "nodename nor servname"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH name could not be resolved",
                detail: "\(answered), but the SSH alias did not resolve correctly. Check its HostName entry in this observer’s ~/.ssh/config."
            )
        }
        if message.contains("connection refused") {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH service refused connection",
                detail: "\(answered), but the configured SSH port refused the connection. Verify sshd, the port, and the target firewall."
            )
        }
        if contains(message, any: ["connection timed out", "operation timed out", "ssh timed out", "timed out after"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH connection timed out",
                detail: "\(answered), but the SSH handshake timed out. Check the route, firewall, VPN policy, and any jump host."
            )
        }
        if contains(message, any: ["connection closed", "connection reset", "kex_exchange_identification", "port 65535"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH connection closed early",
                detail: "\(answered), but SSH was closed before Fleetlight’s verification marker. Check proxy, jump-host, VPN SSH policy, and server logs."
            )
        }
        if contains(message, any: ["no route to host", "network is unreachable"]) {
            return NetworkDiagnosis(
                level: .warning,
                title: "SSH route unavailable",
                detail: "\(answered), but SSH used a route that is unavailable from this observer. Check the SSH alias and recovery routes."
            )
        }
        return NetworkDiagnosis(
            level: .warning,
            title: "Network reachable, SSH failed",
            detail: "\(answered), but SSH monitoring did not complete. Diagnose in Terminal to inspect the interactive error."
        )
    }

    private static func contains(_ message: String, any patterns: [String]) -> Bool {
        patterns.contains { message.contains($0) }
    }
}

public enum SSHConfigParser {
    public static func hostname(from output: String) -> String? {
        for line in output.split(whereSeparator: \Character.isNewline) {
            let fields = line.split(maxSplits: 1, whereSeparator: \Character.isWhitespace)
            if fields.count == 2, fields[0].lowercased() == "hostname" {
                let hostname = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return hostname.isEmpty ? nil : hostname
            }
        }
        return nil
    }
}

public enum ProbeParser {
    public static func snapshot(
        from result: CommandResult,
        route: SSHRoute? = nil,
        checkedAt: Date = Date()
    ) -> HostSnapshot {
        guard result.exitCode == 0, !result.timedOut else {
            return HostSnapshot(
                state: .unreachable,
                checkedAt: checkedAt,
                latencyMilliseconds: result.firstOutputMilliseconds,
                probeDurationMilliseconds: result.elapsedMilliseconds,
                routeName: route?.displayName,
                routeAlias: route?.alias,
                detail: failureDetail(from: result)
            )
        }

        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map(String.init)

        guard lines.first == "FLEETLIGHT_OK" else {
            return HostSnapshot(
                state: .unreachable,
                checkedAt: checkedAt,
                latencyMilliseconds: result.firstOutputMilliseconds,
                probeDurationMilliseconds: result.elapsedMilliseconds,
                routeName: route?.displayName,
                routeAlias: route?.alias,
                detail: "SSH answered without the Fleetlight verification marker"
            )
        }

        let os = value(after: "OS=", in: lines)
        let boot = value(after: "BOOT=", in: lines)
        let codexVersion = preferredCodexVersion(values(after: "CODEX=", in: lines))
        let codexDesktopAppVersion = value(after: "CODEX_APP_VERSION=", in: lines)
        let codexDesktopAppBuild = value(after: "CODEX_APP_BUILD=", in: lines)
        let codexDesktopAppPlatform = value(after: "CODEX_APP_PLATFORM=", in: lines)
            .flatMap(CodexDesktopAppPlatform.init(rawValue:))
        let codexDesktopAppUpdateProvider = value(after: "CODEX_APP_PROVIDER=", in: lines)
            .flatMap(CodexDesktopAppUpdateProvider.init(rawValue:))
        let codexDesktopAppAvailableVersion = value(after: "CODEX_APP_AVAILABLE_VERSION=", in: lines)
        let codexDesktopAppUpdateAvailable = value(after: "CODEX_APP_UPDATE_AVAILABLE=", in: lines).flatMap { value in
            switch value {
            case "1", "yes", "true": true
            case "0", "no", "false": false
            default: nil
            }
        }
        let diskText = value(after: "DISK=", in: lines)?.replacingOccurrences(of: "%", with: "")
        let disk = diskText.flatMap(Int.init)
        let memory = value(after: "MEM=", in: lines).flatMap(Int.init)
        let load = value(after: "LOAD=", in: lines).flatMap(Double.init)
        let claudeVersion = preferredClaudeVersion(values(after: "CLAUDE=", in: lines))
        let cpuCount = value(after: "CPUS=", in: lines).flatMap(Int.init)
        let swap = value(after: "SWAP=", in: lines).flatMap(Int.init)
        let temperature = value(after: "TEMP=", in: lines).flatMap(Int.init)
        let battery = value(after: "BATTERY=", in: lines).flatMap(Int.init)
        let batteryState = value(after: "BATTERY_STATE=", in: lines)?.lowercased()
        let failedUnits = value(after: "FAILED_UNITS=", in: lines).flatMap(Int.init)
        let topProcess = value(after: "TOP=", in: lines)
        let linuxRestartRequired = value(after: "RESTART_REQUIRED=", in: lines).flatMap { value in
            switch value {
            case "required": true
            case "not-required": false
            default: nil
            }
        }
        let services = lines.compactMap(parseService)
        let diskDetail = disk.map { "Root disk \($0)% used" } ?? "Disk usage unavailable"

        return HostSnapshot(
            state: .online,
            checkedAt: checkedAt,
            latencyMilliseconds: result.firstOutputMilliseconds ?? result.elapsedMilliseconds,
            probeDurationMilliseconds: result.elapsedMilliseconds,
            operatingSystem: os,
            operatingSystemRelease: value(after: "OS_RELEASE=", in: lines),
            bootDescription: normalizeBoot(boot),
            codexVersion: codexVersion,
            codexDesktopAppVersion: codexDesktopAppVersion,
            codexDesktopAppBuild: codexDesktopAppBuild,
            codexDesktopAppPlatform: codexDesktopAppPlatform,
            codexDesktopAppUpdateProvider: codexDesktopAppUpdateProvider,
            codexDesktopAppAvailableVersion: codexDesktopAppAvailableVersion,
            codexDesktopAppUpdateAvailable: codexDesktopAppUpdateAvailable,
            diskPercent: disk,
            memoryPercent: memory,
            loadAverage: load,
            claudeVersion: claudeVersion,
            cpuCount: cpuCount,
            swapPercent: swap,
            cpuTemperatureCelsius: temperature,
            batteryPercent: battery,
            batteryState: batteryState,
            failedUnitCount: failedUnits,
            topProcess: topProcess,
            linuxRestartRequired: linuxRestartRequired,
            routeName: route?.displayName,
            routeAlias: route?.alias,
            services: services,
            detail: diskDetail
        )
    }

    /// First real version among the `CLAUDE=` lines ("2.1.300 (Claude Code)" becomes "2.1.300").
    public static func preferredClaudeVersion(_ rawValues: [String]) -> String? {
        for raw in rawValues {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "not-installed", trimmed != "unavailable" else { continue }
            if let token = trimmed.split(separator: " ").first, token.first?.isNumber == true {
                return String(token)
            }
        }
        return nil
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func values(after prefix: String, in lines: [String]) -> [String] {
        lines.compactMap { line in
            guard line.hasPrefix(prefix) else { return nil }
            let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private static func parseService(_ line: String) -> ServiceSnapshot? {
        guard line.hasPrefix("SERVICE=") else { return nil }
        let fields = line.dropFirst("SERVICE=".count).split(separator: "|", maxSplits: 2).map(String.init)
        guard fields.count == 3,
              let kind = ServiceKind(rawValue: fields[0]),
              let state = ServiceState(rawValue: fields[1]) else { return nil }
        return ServiceSnapshot(kind: kind, state: state, detail: fields[2])
    }

    private static func failureDetail(from result: CommandResult) -> String {
        if result.timedOut {
            return "Timed out after \(max(1, result.elapsedMilliseconds / 1_000)) seconds"
        }

        let meaningful = result.stderr
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty })

        guard let meaningful else { return "SSH exited with code \(result.exitCode)" }
        return String(meaningful.prefix(120))
    }

    private static func normalizeCodexVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch raw.lowercased() {
        case "not-installed": return "Not installed"
        case "unavailable": return "Unavailable"
        default:
            for prefix in ["codex-cli ", "codex "] where raw.lowercased().hasPrefix(prefix) {
                return String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return raw
        }
    }

    private static func preferredCodexVersion(_ rawValues: [String]) -> String? {
        let normalized = rawValues.compactMap(normalizeCodexVersion)
        let installed = normalized.filter { codexVersionComponents($0) != nil }

        if let newest = installed.max(by: isOlderCodexVersion) {
            return newest
        }
        if normalized.contains("Unavailable") { return "Unavailable" }
        if normalized.contains("Not installed") { return "Not installed" }
        return normalized.first
    }

    private static func codexVersionComponents(_ value: String) -> [Int]? {
        let core = value.split(separator: "-", maxSplits: 1).first.map(String.init) ?? value
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        let components = parts.compactMap { Int($0) }
        return components.count == parts.count ? components : nil
    }

    private static func isOlderCodexVersion(_ lhs: String, _ rhs: String) -> Bool {
        guard let left = codexVersionComponents(lhs),
              let right = codexVersionComponents(rhs) else { return false }
        for index in 0..<max(left.count, right.count) {
            let leftPart = index < left.count ? left[index] : 0
            let rightPart = index < right.count ? right[index] : 0
            if leftPart != rightPart { return leftPart < rightPart }
        }
        return false
    }

    private static func normalizeBoot(_ raw: String?) -> String? {
        guard let raw else { return nil }

        if let range = raw.range(of: #"sec = ([0-9]+)"#, options: .regularExpression) {
            let match = raw[range]
            if let seconds = match.split(separator: "=").last?.trimmingCharacters(in: .whitespaces),
               let epoch = TimeInterval(seconds) {
                return Date(timeIntervalSince1970: epoch).formatted(date: .abbreviated, time: .shortened)
            }
        }

        return raw
    }
}

/// Reads the Udacity automation toolkit's bounded `/fleetlight-status` endpoint.
///
/// The toolkit reports `ok:false` whenever its own dashboard health is not "Healthy", which includes the
/// everyday idle state: queues switched off for the night and the dashboard tab closed, so the watcher
/// cannot observe the queues ("Mixed"). That is not a fleet incident, so a queue that is off is reported
/// healthy. Attention is reserved for a stale status cache, an unhealthy queue that is actually on, or
/// an endpoint that does not answer.
/// The endpoint may relay another Mac's response. Only label the reviewer identified by that response.
public enum UdacityServiceProbe {
    public static func shellCommand() -> String {
        #"""
        if command -v curl >/dev/null 2>&1; then
          payload=$(curl -fsS --max-time 2 http://127.0.0.1:8765/fleetlight-status 2>/dev/null)
          if [ $? -eq 0 ]; then
            udacity_server=''
            if printf '%s' "$payload" | grep -Eq '"reviewServer"[[:space:]]*:[[:space:]]*"airspiros"'; then udacity_server=' · AirSpiros'
            elif printf '%s' "$payload" | grep -Eq '"reviewServer"[[:space:]]*:[[:space:]]*"macmini"'; then udacity_server=' · Mac mini'; fi
            if printf '%s' "$payload" | grep -Eq '"on"[[:space:]]*:[[:space:]]*true'; then queue=on
            elif printf '%s' "$payload" | grep -Eq '"on"[[:space:]]*:[[:space:]]*false'; then queue=off
            else queue=unknown; fi
            if printf '%s' "$payload" | grep -Eq '"stale"[[:space:]]*:[[:space:]]*true'; then
              udacity_result='degraded|Status cache stale'
            elif [ "$queue" = off ]; then
              udacity_result='healthy|Queue off'
            elif printf '%s' "$payload" | grep -Eq '"ok"[[:space:]]*:[[:space:]]*false'; then
              if [ "$queue" = on ]; then udacity_result='degraded|Queue on, needs attention'
              else udacity_result='degraded|Needs attention'; fi
            elif [ "$queue" = on ]; then udacity_result='healthy|Queue on'
            else udacity_result='healthy|Status endpoint responding'; fi
            printf 'SERVICE=udacity|%s%s\n' "$udacity_result" "$udacity_server"
          else printf 'SERVICE=udacity|stopped|Status endpoint unavailable\n'; fi
        else printf 'SERVICE=udacity|unavailable|curl missing\n'; fi
        """#
    }
}

public enum TailscaleServiceProbe {
    public static func shellCommand() -> String {
        #"""
        if command -v tailscale >/dev/null 2>&1; then
          tailscale_json=$(tailscale status --json --peers=false 2>/dev/null)
          tailscale_rc=$?
          tailscale_backend=$(printf '%s\n' "$tailscale_json" | sed -n 's/.*"BackendState"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed -n '1p')
          tailscale_expiry=$(printf '%s\n' "$tailscale_json" | sed -n 's/.*"KeyExpiry"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | sed -n '1p')
          tailscale_expiry_state=none
          case "$tailscale_expiry" in
            ''|0001-01-01T00:00:00*) ;;
            *)
              tailscale_expiry_normalized=$(printf '%s' "$tailscale_expiry" | sed 's/\.[0-9][0-9]*Z$/Z/')
              tailscale_expiry_epoch=$(date -u -d "$tailscale_expiry_normalized" +%s 2>/dev/null || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$tailscale_expiry_normalized" +%s 2>/dev/null)
              tailscale_now_epoch=$(date -u +%s)
              if [ -z "$tailscale_expiry_epoch" ]; then tailscale_expiry_state=invalid
              elif [ "$tailscale_expiry_epoch" -le "$tailscale_now_epoch" ]; then tailscale_expiry_state=expired
              elif [ "$tailscale_expiry_epoch" -le "$((tailscale_now_epoch + 604800))" ]; then tailscale_expiry_state=soon
              else tailscale_expiry_state=future
              fi
              ;;
          esac
          if [ "$tailscale_expiry_state" = expired ]; then printf 'SERVICE=tailscale|stopped|Login expired\n'
          elif [ "$tailscale_expiry_state" = soon ]; then printf 'SERVICE=tailscale|degraded|Login expires within 7 days\n'
          elif [ "$tailscale_expiry_state" = invalid ]; then printf 'SERVICE=tailscale|degraded|Key expiry unreadable\n'
          elif [ "$tailscale_backend" = Running ]; then printf 'SERVICE=tailscale|healthy|Connected\n'
          elif [ "$tailscale_backend" = NeedsLogin ]; then printf 'SERVICE=tailscale|stopped|Sign in required\n'
          elif [ "$tailscale_backend" = Starting ]; then printf 'SERVICE=tailscale|degraded|Starting\n'
          elif [ "$tailscale_backend" = Stopped ] || [ "$tailscale_backend" = NoState ]; then printf 'SERVICE=tailscale|stopped|Backend stopped\n'
          elif [ "$tailscale_rc" -ne 0 ]; then printf 'SERVICE=tailscale|stopped|Backend unavailable\n'
          else printf 'SERVICE=tailscale|degraded|Status unreadable\n'; fi
        else printf 'SERVICE=tailscale|unavailable|CLI missing\n'; fi
        """#
    }
}

private let linuxDistributionFacts = """
distribution=$(awk -F= '/^PRETTY_NAME=/{value=$2; gsub(/^"|"$/,"",value); print value; exit}' /etc/os-release 2>/dev/null)
release_id=$(awk -F= '/^VERSION_ID=/{value=$2; gsub(/^"|"$/,"",value); print value; exit}' /etc/os-release 2>/dev/null)
case "$distribution" in
  *[0-9]*) ;;
  *) [ -n "$distribution" ] && [ -n "$release_id" ] && distribution="$distribution $release_id" ;;
esac
[ -n "$distribution" ] || distribution=$(uname -s)
"""

// Use the same test for monitoring, update checks, completed installs and restart preflight.
// Arch's kernel-modules-hook can leave an unowned copy of the old kernel after an upgrade.
private func linuxRestartCheck(_ prefix: String) -> String {
    """
    (
      restart=not-required
      marker="$HOME/.local/state/fleetlight/system-restart.json"
      if [ -f /var/run/reboot-required ] || [ -f /run/reboot-required ]; then
        restart=required
      elif [ -r "$marker" ] && command -v python3 >/dev/null 2>&1 &&
           python3 -IB -c 'import json,sys; boot=open("/proc/sys/kernel/random/boot_id").read().strip(); sys.exit(not (boot and json.load(open(sys.argv[1])).get("boot_id")==boot))' "$marker" 2>/dev/null; then
        restart=required
      elif command -v pacman >/dev/null 2>&1 && [ -d /usr/lib/modules ]; then
        release=$(uname -r 2>/dev/null)
        modules="/usr/lib/modules/$release"
        if [ -z "$release" ]; then
          restart=unknown
        elif [ ! -d "$modules" ]; then
          restart=required
        elif [ -r "$modules/pkgbase" ]; then
          base=$(cat "$modules/pkgbase" 2>/dev/null)
          if [ -n "$base" ] && pacman -Qq -- "$base" >/dev/null 2>&1 &&
             ! pacman -Qqo -- "$modules/vmlinuz" >/dev/null 2>&1; then
            restart=required
          fi
        fi
      fi
      if [ "$restart" = not-required ] && command -v needs-restarting >/dev/null 2>&1; then
        rc=0
        needs-restarting -r >/dev/null 2>&1 || rc=$?
        case "$rc" in 0) ;; 1) restart=required ;; *) restart=unknown ;; esac
      fi
      printf '\(prefix)%s\\n' "$restart"
    )
    """
}

public enum RemoteCommandBuilder {
    public static func build(services: [ServiceKind]) -> String {
        let marker = """
        printf 'FLEETLIGHT_OK\n'
        """
        let platformFacts = """
        (
        os=$(uname -s)
        if [ "$os" = Darwin ]; then
          release=$(/usr/bin/sw_vers -productVersion 2>/dev/null)
          [ -z "$release" ] || printf 'OS_RELEASE=macOS %s\n' "$release"
          boot=$(sysctl -n kern.boottime 2>/dev/null)
          load=$(sysctl -n vm.loadavg 2>/dev/null | awk '{gsub(/[{}]/,""); print $1}')
          mem=$(memory_pressure -Q 2>/dev/null | awk -F': ' '/free percentage/{gsub(/%/,"",$2); printf "%.0f",100-$2}')
        else
          boot=$(uptime -s 2>/dev/null || true)
          load=$(awk '{print $1}' /proc/loadavg 2>/dev/null)
          mem=$(awk '/MemTotal/{t=$2}/MemAvailable/{a=$2} END{if(t>0)printf "%.0f",(t-a)*100/t}' /proc/meminfo 2>/dev/null)
        fi
        disk=$(df -Pk / 2>/dev/null | awk 'NR==2 {print $5}')
        if [ "$os" = Linux ]; then
          \(linuxDistributionFacts)
          printf 'OS_RELEASE=%s\n' "$distribution"
          \(linuxRestartCheck("RESTART_REQUIRED="))
          printf 'CODEX_APP_PLATFORM=linux\n'
          codex_app_status=$(dpkg-query -W -f='${Status}' chatgpt 2>/dev/null || true)
          if [ "$codex_app_status" = 'install ok installed' ] && [ -x /usr/lib/chatgpt/ChatGPT ]; then
            codex_app_version=$(dpkg-query -W -f='${Version}' chatgpt 2>/dev/null)
            printf 'CODEX_APP_VERSION=%s\n' "$codex_app_version"
            codex_app_source=/etc/apt/sources.list.d/chatgpt.sources
            codex_app_keyring=/usr/share/keyrings/chatgpt-archive-keyring.gpg
            \(CodexDesktopAppLinuxFileTrustPolicy.shellValidationFunction(functionName: "codex_app_secure_root_file"))
            \(CodexDesktopAppLinuxSourcePolicy.shellValidationAssignment(sourceVariable: "codex_app_source", resultVariable: "codex_app_source_schema"))
            codex_app_types=$(sed -n 's/^Types:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_uri=$(sed -n 's/^URIs:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_suites=$(sed -n 's/^Suites:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_components=$(sed -n 's/^Components:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_architectures=$(sed -n 's/^Architectures:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_signed_by=$(sed -n 's/^Signed-By:[[:space:]]*//p' "$codex_app_source" 2>/dev/null)
            codex_app_primary_fingerprints=$(gpg --batch --no-default-keyring --keyring "$codex_app_keyring" --with-colons --fingerprint 2>/dev/null | awk -F: '$1 == "pub" { primary = 1; next } $1 == "sub" { primary = 0; next } $1 == "fpr" && primary { print $10; primary = 0 }')
            codex_app_metadata=/usr/lib/chatgpt/resources/linux-package-metadata.json
            if codex_app_secure_root_file "$codex_app_source" &&
               codex_app_secure_root_file "$codex_app_keyring" &&
               [ "$codex_app_source_schema" = valid ] &&
               [ "$codex_app_types" = deb ] &&
               [ "$codex_app_uri" = https://persistent.oaistatic.com/codex-app-prod/linux/deb ] &&
               [ "$codex_app_suites" = stable ] &&
               [ "$codex_app_components" = main ] &&
               [ "$codex_app_architectures" = amd64 ] &&
               [ "$codex_app_signed_by" = "$codex_app_keyring" ] &&
               [ "$codex_app_primary_fingerprints" = 3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4 ] &&
               grep -Eq '"codexAppBrand"[[:space:]]*:[[:space:]]*"chatgpt"' "$codex_app_metadata" 2>/dev/null &&
               grep -Eq '"codexBuildFlavor"[[:space:]]*:[[:space:]]*"prod"' "$codex_app_metadata" 2>/dev/null; then
              printf 'CODEX_APP_PROVIDER=linux-apt\n'
              codex_app_candidate=$(apt-cache -o Dir::Etc::sourcelist="$codex_app_source" -o Dir::Etc::sourceparts=- policy chatgpt 2>/dev/null | awk '/Candidate:/ {print $2; exit}')
              if [ -n "$codex_app_candidate" ] && [ "$codex_app_candidate" != '(none)' ]; then
                printf 'CODEX_APP_AVAILABLE_VERSION=%s\n' "$codex_app_candidate"
                if dpkg --compare-versions "$codex_app_version" lt "$codex_app_candidate"; then
                  printf 'CODEX_APP_UPDATE_AVAILABLE=1\n'
                else
                  printf 'CODEX_APP_UPDATE_AVAILABLE=0\n'
                fi
              fi
            fi
          elif command -v pacman >/dev/null 2>&1 &&
               command -v vercmp >/dev/null 2>&1 &&
               pacman -Q openai-codex-desktop >/dev/null 2>&1 &&
               [ -x /usr/lib/chatgpt/ChatGPT ] && [ -x /usr/bin/chatgpt ]; then
            codex_app_package=openai-codex-desktop
            codex_app_package_version=$(pacman -Q "$codex_app_package" 2>/dev/null | awk 'NF >= 2 {print $2; exit}')
            codex_app_metadata=/usr/lib/chatgpt/resources/linux-package-metadata.json
            codex_app_version=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p' "$codex_app_metadata" 2>/dev/null | head -n 1)
            codex_app_expected_version=${codex_app_package_version#*:}
            codex_app_expected_version=${codex_app_expected_version%-*}
            if [ -n "$codex_app_version" ] &&
               [ "$codex_app_version" = "$codex_app_expected_version" ] &&
               [ "$(pacman -Qoq /usr/lib/chatgpt/ChatGPT 2>/dev/null)" = "$codex_app_package" ] &&
               [ "$(pacman -Qoq /usr/bin/chatgpt 2>/dev/null)" = "$codex_app_package" ] &&
               [ "$(pacman -Qoq "$codex_app_metadata" 2>/dev/null)" = "$codex_app_package" ] &&
               grep -Eq '"codexAppBrand"[[:space:]]*:[[:space:]]*"chatgpt"' "$codex_app_metadata" 2>/dev/null &&
               grep -Eq '"codexBuildFlavor"[[:space:]]*:[[:space:]]*"prod"' "$codex_app_metadata" 2>/dev/null; then
              printf 'CODEX_APP_VERSION=%s\nCODEX_APP_PROVIDER=linux-pacman\n' "$codex_app_version"
              codex_app_candidate_package_version=$(pacman -Si "$codex_app_package" 2>/dev/null | awk -F: '/^Version[[:space:]]*:/ {value=$2; sub(/^[[:space:]]+/, "", value); print value; exit}')
              if [ -n "$codex_app_candidate_package_version" ]; then
                codex_app_candidate=${codex_app_candidate_package_version#*:}
                codex_app_candidate=${codex_app_candidate%-*}
                printf 'CODEX_APP_AVAILABLE_VERSION=%s\n' "$codex_app_candidate"
                codex_app_comparison=$(vercmp "$codex_app_package_version" "$codex_app_candidate_package_version" 2>/dev/null || true)
                if [ -n "$codex_app_comparison" ] && [ "$codex_app_comparison" -lt 0 ]; then
                  printf 'CODEX_APP_UPDATE_AVAILABLE=1\n'
                elif [ -n "$codex_app_comparison" ]; then
                  printf 'CODEX_APP_UPDATE_AVAILABLE=0\n'
                fi
              fi
            fi
          fi
        fi
        if [ "$os" = Darwin ]; then
          printf 'CODEX_APP_PLATFORM=macos\nCODEX_APP_PROVIDER=macos-appcast\n'
          codex_app_plist=/Applications/ChatGPT.app/Contents/Info.plist
          if [ -r "$codex_app_plist" ]; then
            codex_app_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$codex_app_plist" 2>/dev/null)
            if [ "$codex_app_id" = com.openai.codex ]; then
              codex_app_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$codex_app_plist" 2>/dev/null)
              codex_app_build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$codex_app_plist" 2>/dev/null)
              printf 'CODEX_APP_VERSION=%s\nCODEX_APP_BUILD=%s\n' "$codex_app_version" "$codex_app_build"
            fi
          fi
        fi
        cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || true)
        swap=''
        temp=''
        battery=''
        battery_state=''
        failed_units=''
        top_process=''
        if [ "$os" = Darwin ]; then
          swap=$(sysctl -n vm.swapusage 2>/dev/null | awk '{total=$3; used=$6; gsub(/[A-Za-z]/,"",total); gsub(/[A-Za-z]/,"",used); if (total+0 > 0) printf "%.0f", (used+0)*100/(total+0)}')
          battery_line=$(pmset -g batt 2>/dev/null | grep -i InternalBattery | head -n 1)
          if [ -n "$battery_line" ]; then
            battery=$(printf '%s' "$battery_line" | sed -n 's/.*[[:space:]]\\([0-9][0-9]*\\)%.*/\\1/p')
            battery_state=$(printf '%s' "$battery_line" | awk -F';' '{for (i = 2; i <= NF; i++) { f = $i; gsub(/^[[:space:]]+|[[:space:]]+$/, "", f); if (f ~ /charg/) { sub(/ present:.*/, "", f); print f; exit } }}')
          fi
          top_process=$(ps -Aro %cpu=,comm= 2>/dev/null | awk 'NR==1 && $1 >= 1 {cpu=$1; $1=""; name=$0; sub(/^[[:space:]]+/, "", name); sub(/.*\\//, "", name); sub(/[[:space:]].*/, "", name); sub(/:$/, "", name); printf "%s %.0f%%", name, cpu}')
        else
          swap=$(awk '/SwapTotal/{t=$2}/SwapFree/{f=$2} END{if(t>0)printf "%.0f",(t-f)*100/t}' /proc/meminfo 2>/dev/null)
          temp=$(
            {
              for hwmon in /sys/class/hwmon/hwmon*; do
                [ -r "$hwmon/name" ] || continue
                if cat "$hwmon/name" 2>/dev/null | grep -Eqx 'coretemp|k10temp|zenpower|cpu_thermal|soc_thermal|acpitz'; then
                  cat "$hwmon"/temp*_input 2>/dev/null
                fi
              done
              for zone in /sys/class/thermal/thermal_zone*; do
                [ -r "$zone/type" ] || continue
                if cat "$zone/type" 2>/dev/null | grep -Eqx 'x86_pkg_temp|cpu-thermal|cpu_thermal|soc_thermal|TCPU|acpitz'; then
                  cat "$zone/temp" 2>/dev/null
                fi
              done
            } | awk '$1 > 0 { v = $1 / 1000; if (v > max) max = v } END { if (max > 0 && max < 150) printf "%.0f", max }'
          )
          for supply in /sys/class/power_supply/BAT*; do
            if [ -r "$supply/capacity" ]; then
              battery=$(cat "$supply/capacity" 2>/dev/null)
              battery_state=$(cat "$supply/status" 2>/dev/null | tr 'A-Z' 'a-z')
              break
            fi
          done
          if command -v systemctl >/dev/null 2>&1; then
            failed_units=$(systemctl --failed --no-legend --plain 2>/dev/null | grep -c . || true)
          fi
          top_process=$(ps -eo etimes=,comm=,%cpu= --sort=-%cpu 2>/dev/null | awk '$1 >= 10 && $3 >= 1 {printf "%s %.0f%%", $2, $3; exit}')
        fi
        printf 'OS=%s\nBOOT=%s\nDISK=%s\nLOAD=%s\nMEM=%s\n' "$os" "$boot" "$disk" "$load" "$mem"
        printf 'CPUS=%s\nSWAP=%s\nTEMP=%s\nBATTERY=%s\nBATTERY_STATE=%s\nFAILED_UNITS=%s\nTOP=%s\n' "$cpus" "$swap" "$temp" "$battery" "$battery_state" "$failed_units" "$top_process"
        ) &
        """
        let codexFacts = """
        (
        if [ -n "${ZSH_VERSION:-}" ]; then setopt NULL_GLOB 2>/dev/null || true; fi
        codex_candidates=$(
          command -v codex 2>/dev/null || true
          for candidate in "$HOME/.local/bin/codex" "$HOME/.npm-global/bin/codex" /opt/homebrew/bin/codex /usr/local/bin/codex; do
            if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; fi
          done
          for candidate in "$HOME"/.nvm/versions/node/*/bin/codex; do
            if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; fi
          done
        )
        codex_versions=$(
          printf '%s\n' "$codex_candidates" | awk 'NF && !seen[$0]++' | while IFS= read -r codex_bin; do
            codex_version=$("$codex_bin" -V 2>/dev/null | sed -n '1p' | tr -d '\r')
            if [ -n "$codex_version" ]; then printf 'CODEX=%s\n' "$codex_version"; else printf 'CODEX=unavailable\n'; fi
          done
        )
        if [ -n "$codex_versions" ]; then printf '%s\n' "$codex_versions"; else printf 'CODEX=not-installed\n'; fi
        ) &
        """
        let claudeFacts = """
        (
        if [ -n "${ZSH_VERSION:-}" ]; then setopt NULL_GLOB 2>/dev/null || true; fi
        claude_candidates=$(
          command -v claude 2>/dev/null || true
          for candidate in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" "$HOME/.npm-global/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude "$HOME/.local/share/mise/shims/claude"; do
            if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; fi
          done
          for candidate in "$HOME"/.nvm/versions/node/*/bin/claude; do
            if [ -x "$candidate" ]; then printf '%s\n' "$candidate"; fi
          done
        )
        claude_versions=$(
          printf '%s\n' "$claude_candidates" | awk 'NF && !seen[$0]++' | while IFS= read -r claude_bin; do
            claude_version=$("$claude_bin" --version 2>/dev/null | sed -n '1p' | tr -d '\r')
            if [ -n "$claude_version" ]; then printf 'CLAUDE=%s\n' "$claude_version"; else printf 'CLAUDE=unavailable\n'; fi
          done
        )
        if [ -n "$claude_versions" ]; then printf '%s\n' "$claude_versions"; else printf 'CLAUDE=not-installed\n'; fi
        ) &
        """

        let concurrentServices = services.map { service in
            "(\n\(serviceCommand(service))\n) &"
        }
        return ([marker] + concurrentServices + [platformFacts, codexFacts, claudeFacts, "wait"]).joined(separator: "\n")
    }

    private static func serviceCommand(_ service: ServiceKind) -> String {
        switch service {
        case .tailscale:
            return TailscaleServiceProbe.shellCommand()
        case .docker:
            return """
            if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet docker 2>/dev/null; then printf 'SERVICE=docker|healthy|Daemon active\n'
            elif command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then printf 'SERVICE=docker|healthy|Daemon responding\n'
            elif command -v docker >/dev/null 2>&1; then printf 'SERVICE=docker|stopped|Daemon unavailable\n'
            else printf 'SERVICE=docker|unavailable|Docker missing\n'; fi
            """
        case .plex:
            return """
            if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet plexmediaserver 2>/dev/null; then printf 'SERVICE=plex|healthy|Server active\n'
            elif pgrep -f 'Plex Media Server' >/dev/null 2>&1; then printf 'SERVICE=plex|healthy|Process running\n'
            else printf 'SERVICE=plex|stopped|Server inactive\n'; fi
            """
        case .samba:
            return """
            if command -v systemctl >/dev/null 2>&1 && { systemctl is-active --quiet smbd 2>/dev/null || systemctl is-active --quiet smb 2>/dev/null; }; then printf 'SERVICE=samba|healthy|File sharing active\n'
            else printf 'SERVICE=samba|stopped|File sharing inactive\n'; fi
            """
        case .qbitVPN:
            return """
            if ! command -v systemctl >/dev/null 2>&1; then
              printf 'SERVICE=qbit-vpn|unavailable|Service manager unavailable\n'
            elif systemctl is-active --quiet qbit-tailscale-netns.service 2>/dev/null \
                && systemctl is-active --quiet tailscaled-qbit.service 2>/dev/null \
                && systemctl is-active --quiet qbittorrent-tailscale.service 2>/dev/null; then
              qbit_watchdog_result=$(systemctl show -p Result --value qbit-tailscale-watchdog.service 2>/dev/null || true)
              if ! systemctl is-active --quiet qbit-tailscale-watchdog.timer 2>/dev/null \
                  || [ "$qbit_watchdog_result" != "success" ]; then
                printf 'SERVICE=qbit-vpn|degraded|VPN route check unavailable\n'
              elif command -v curl >/dev/null 2>&1 \
                  && curl -fsS --max-time 2 http://127.0.0.1:8080/ >/dev/null 2>&1; then
                printf 'SERVICE=qbit-vpn|healthy|VPN route verified\n'
              else
                printf 'SERVICE=qbit-vpn|degraded|VPN active; Web UI unavailable\n'
              fi
            elif systemctl is-active --quiet qbitvpn-netns.service 2>/dev/null; then
              printf 'SERVICE=qbit-vpn|healthy|VPN namespace active\n'
            elif systemctl list-unit-files --no-legend 2>/dev/null | grep -Eq '^(qbit-tailscale-netns|tailscaled-qbit|qbittorrent-tailscale|qbitvpn-netns)\\.service'; then
              printf 'SERVICE=qbit-vpn|stopped|Protected service inactive\n'
            else
              printf 'SERVICE=qbit-vpn|unavailable|VPN service not configured\n'
            fi
            """
        case .udacity:
            return UdacityServiceProbe.shellCommand()
        }
    }
}

public enum ReleaseFeedRequestBuilder {
    public static func make(url: URL, accept: String, timeout: TimeInterval = 8) -> URLRequest {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        return request
    }
}

public enum CodexReleaseChecker {
    private struct ParsedVersion {
        let core: [Int]
        let prerelease: [String]?
    }

    public static func latestVersion(fromRegistryJSON json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let rawVersion = dictionary["version"] as? String else { return nil }
        return normalizedDisplayVersion(rawVersion)
    }

    public static func isUpdateAvailable(installedVersion: String?, latestVersion: String?) -> Bool {
        guard let installedVersion,
              let latestVersion,
              let installed = parse(installedVersion),
              let latest = parse(latestVersion) else { return false }
        return compare(installed, latest) < 0
    }

    public static func isComparableVersion(_ version: String?) -> Bool {
        guard let version else { return false }
        return parse(version) != nil
    }

    private static func normalizedDisplayVersion(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = value.lowercased()
        for prefix in ["codex-cli ", "codex "] where lowered.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        if value.lowercased().hasPrefix("v"), value.dropFirst().first?.isNumber == true {
            value.removeFirst()
        }
        return parse(value) == nil ? nil : value
    }

    private static func parse(_ raw: String) -> ParsedVersion? {
        guard let normalized = normalizedForParsing(raw) else { return nil }
        let withoutBuild = normalized.split(separator: "+", maxSplits: 1).first.map(String.init) ?? normalized
        let sections = withoutBuild.split(
            separator: "-",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        let coreParts = sections[0].split(separator: ".", omittingEmptySubsequences: false)
        guard !coreParts.isEmpty else { return nil }
        let core = coreParts.compactMap { Int($0) }
        guard core.count == coreParts.count else { return nil }

        var prerelease: [String]?
        if sections.count == 2 {
            let identifiers = sections[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !identifiers.isEmpty, identifiers.allSatisfy({ !$0.isEmpty }) else { return nil }
            prerelease = identifiers
        }
        return ParsedVersion(core: core, prerelease: prerelease)
    }

    private static func normalizedForParsing(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = value.lowercased()
        for prefix in ["codex-cli ", "codex "] where lowered.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        if value.lowercased().hasPrefix("v"), value.dropFirst().first?.isNumber == true {
            value.removeFirst()
        }
        return value.isEmpty ? nil : value
    }

    private static func compare(_ lhs: ParsedVersion, _ rhs: ParsedVersion) -> Int {
        for index in 0..<max(lhs.core.count, rhs.core.count) {
            let left = index < lhs.core.count ? lhs.core[index] : 0
            let right = index < rhs.core.count ? rhs.core[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return 0
        case (nil, _?):
            return 1
        case (_?, nil):
            return -1
        case let (left?, right?):
            for index in 0..<min(left.count, right.count) {
                let leftIdentifier = left[index]
                let rightIdentifier = right[index]
                if leftIdentifier == rightIdentifier { continue }
                switch (Int(leftIdentifier), Int(rightIdentifier)) {
                case let (leftNumber?, rightNumber?):
                    return leftNumber < rightNumber ? -1 : 1
                case (_?, nil):
                    return -1
                case (nil, _?):
                    return 1
                case (nil, nil):
                    return leftIdentifier < rightIdentifier ? -1 : 1
                }
            }
            if left.count == right.count { return 0 }
            return left.count < right.count ? -1 : 1
        }
    }
}

public enum CodexUpdateFailureReconciler {
    public static func verifiedCurrentDetail(
        installedVersion: String?,
        latestVersion: String?,
        isOnline: Bool,
        releaseCheckFailed: Bool
    ) -> String? {
        guard isOnline,
              !releaseCheckFailed,
              let installedVersion,
              CodexReleaseChecker.isComparableVersion(installedVersion),
              CodexReleaseChecker.isComparableVersion(latestVersion),
              !CodexReleaseChecker.isUpdateAvailable(
                installedVersion: installedVersion,
                latestVersion: latestVersion
              ) else { return nil }

        return "Codex \(installedVersion) is current · prior update warning cleared"
    }
}

/// Retires saved Codex operation results that later installs have overtaken.
///
/// A finished batch stays on screen as a "saved operation result" until it is cleared, so a row
/// could keep saying "Codex 0.156.1 is current" weeks after the standalone installer moved the
/// host to a newer release. Once a live probe reports a newer installed version than the result
/// recorded, the result is stale and must not be shown as the host's Codex state.
public enum CodexUpdateResultReconciler {
    public static let supersededSuffix = "updated since this result"

    /// The Codex version a saved per-host detail recorded, e.g. "0.156.1" from "Codex 0.156.1 is current".
    public static func recordedVersion(inDetail detail: String) -> String? {
        guard let match = detail.firstMatch(of: /Codex\s+(\d+\.\d+\.\d+[0-9A-Za-z.\-]*)/) else { return nil }
        return String(match.1)
    }

    /// True when the live installed version is newer than the version the saved detail recorded.
    public static func isSuperseded(detail: String, installedVersion: String?) -> Bool {
        guard let recorded = recordedVersion(inDetail: detail), let installedVersion else { return false }
        return CodexReleaseChecker.isUpdateAvailable(installedVersion: recorded, latestVersion: installedVersion)
    }

    public static func supersededDetail(installedVersion: String) -> String {
        "Codex \(installedVersion) is current · \(supersededSuffix)"
    }

    public static func isSupersededDetail(_ detail: String) -> Bool {
        detail.hasSuffix(supersededSuffix)
    }
}

public enum CodexUpdateResultPresentation {
    public static func summary(
        verifiedCount: Int,
        offlineCount: Int,
        failedCount: Int,
        pendingCount: Int,
        finishedAt: Date?,
        now: Date = Date()
    ) -> String? {
        var parts: [String] = []
        if verifiedCount > 0 { parts.append("\(verifiedCount) verified") }
        if offlineCount > 0 { parts.append("\(offlineCount) offline") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if pendingCount > 0 { parts.append("\(pendingCount) pending") }
        guard !parts.isEmpty else { return nil }

        let prefix = finishedAt.map { "Finished \(age(since: $0, now: now))" } ?? "Previous result"
        return ([prefix] + parts).joined(separator: " · ")
    }

    private static func age(since date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        switch elapsed {
        case ..<60:
            return "just now"
        case ..<3_600:
            return "\(max(1, Int(elapsed / 60)))m ago"
        case ..<86_400:
            return "\(max(1, Int(elapsed / 3_600)))h ago"
        default:
            return "\(max(1, Int(elapsed / 86_400)))d ago"
        }
    }
}

public struct LinuxPackageUpdate: Codable, Equatable, Sendable {
    public let name: String
    public let installedVersion: String?
    public let availableVersion: String?

    public init(name: String, installedVersion: String? = nil, availableVersion: String? = nil) {
        self.name = name
        self.installedVersion = installedVersion
        self.availableVersion = availableVersion
    }

    public var versionTransition: String {
        switch (installedVersion, availableVersion) {
        case let (installed?, available?): "\(installed) → \(available)"
        case let (nil, available?): "available \(available)"
        case let (installed?, nil): "installed \(installed)"
        case (nil, nil): "version unavailable"
        }
    }
}

public enum LinuxUpdateState: String, Codable, Sendable {
    case notChecked
    case checking
    case current
    case updateAvailable
    case offline
    case unsupported
    case failed
}

public struct LinuxUpdateSnapshot: Codable, Equatable, Sendable {
    public let state: LinuxUpdateState
    public let distribution: String?
    public let kernelVersion: String?
    public let packageManager: String?
    public let packageUpdateCount: Int
    public let securityUpdateCount: Int
    public let snapUpdateCount: Int
    public let flatpakUpdateCount: Int
    public let availablePackages: [LinuxPackageUpdate]
    public let rebootRequired: Bool
    public let restartCheckedAt: Date?
    public let checkedAt: Date?
    public let detail: String

    public var totalUpdateCount: Int {
        packageUpdateCount + snapUpdateCount + flatpakUpdateCount
    }

    public init(
        state: LinuxUpdateState = .notChecked,
        distribution: String? = nil,
        kernelVersion: String? = nil,
        packageManager: String? = nil,
        packageUpdateCount: Int = 0,
        securityUpdateCount: Int = 0,
        snapUpdateCount: Int = 0,
        flatpakUpdateCount: Int = 0,
        availablePackages: [LinuxPackageUpdate] = [],
        rebootRequired: Bool = false,
        restartCheckedAt: Date? = nil,
        checkedAt: Date? = nil,
        detail: String = "Updates have not been checked"
    ) {
        self.state = state
        self.distribution = distribution
        self.kernelVersion = kernelVersion
        self.packageManager = packageManager
        self.packageUpdateCount = packageUpdateCount
        self.securityUpdateCount = securityUpdateCount
        self.snapUpdateCount = snapUpdateCount
        self.flatpakUpdateCount = flatpakUpdateCount
        self.availablePackages = availablePackages
        self.rebootRequired = rebootRequired
        self.restartCheckedAt = restartCheckedAt
        self.checkedAt = checkedAt
        self.detail = detail
    }

    public func replacingRebootRequired(_ rebootRequired: Bool, checkedAt restartCheckedAt: Date? = nil) -> LinuxUpdateSnapshot {
        LinuxUpdateSnapshot(
            state: state,
            distribution: distribution,
            kernelVersion: kernelVersion,
            packageManager: packageManager,
            packageUpdateCount: packageUpdateCount,
            securityUpdateCount: securityUpdateCount,
            snapUpdateCount: snapUpdateCount,
            flatpakUpdateCount: flatpakUpdateCount,
            availablePackages: availablePackages,
            rebootRequired: rebootRequired,
            restartCheckedAt: restartCheckedAt ?? self.restartCheckedAt,
            checkedAt: checkedAt,
            detail: detail
        )
    }
}

public struct LinuxUpdatePresentation: Equatable, Sendable {
    public let connectionStatus: FleetConnectionStatus
    public let packageSnapshot: LinuxUpdateSnapshot

    public init(connectionStatus: FleetConnectionStatus, packageSnapshot: LinuxUpdateSnapshot) {
        self.connectionStatus = connectionStatus
        self.packageSnapshot = packageSnapshot
    }

    public var effectiveState: LinuxUpdateState {
        switch connectionStatus {
        case .online:
            packageSnapshot.state == .offline ? .failed : packageSnapshot.state
        case .offline:
            .offline
        case .accessIssue:
            .failed
        case .pending:
            .checking
        }
    }

    public var canUpdate: Bool {
        connectionStatus == .online && packageSnapshot.state == .updateAvailable
    }

    public var canRestart: Bool {
        connectionStatus == .online && packageSnapshot.rebootRequired
    }

    public var activeUpdateCount: Int {
        canUpdate ? packageSnapshot.totalUpdateCount : 0
    }

    public var displayDetail: String {
        switch connectionStatus {
        case .online:
            packageSnapshot.detail
        case .offline:
            "Machine offline · showing the last package check"
        case .accessIssue:
            "Monitoring access issue · showing the last package check"
        case .pending:
            "Checking machine connection · showing the last package check"
        }
    }

    public var wireState: String {
        switch connectionStatus {
        case .online:
            switch packageSnapshot.state {
            case .offline: "packageStale"
            case .checking: "packageChecking"
            default: packageSnapshot.state.rawValue
            }
        case .offline:
            "offline"
        case .accessIssue:
            "accessIssue"
        case .pending:
            "connectionChecking"
        }
    }

    public var effectiveSnapshot: LinuxUpdateSnapshot {
        LinuxUpdateSnapshot(
            state: effectiveState,
            distribution: packageSnapshot.distribution,
            kernelVersion: packageSnapshot.kernelVersion,
            packageManager: packageSnapshot.packageManager,
            packageUpdateCount: packageSnapshot.packageUpdateCount,
            securityUpdateCount: packageSnapshot.securityUpdateCount,
            snapUpdateCount: packageSnapshot.snapUpdateCount,
            flatpakUpdateCount: packageSnapshot.flatpakUpdateCount,
            availablePackages: packageSnapshot.availablePackages,
            rebootRequired: canRestart,
            restartCheckedAt: packageSnapshot.restartCheckedAt,
            checkedAt: packageSnapshot.checkedAt,
            detail: displayDetail
        )
    }
}

public enum LinuxUpdatePresentationResolver {
    public static func resolve(
        hostSnapshot: HostSnapshot?,
        packageSnapshot: LinuxUpdateSnapshot
    ) -> LinuxUpdatePresentation {
        let connectionStatus = hostSnapshot.map(FleetConnectionClassifier.status(for:)) ?? .pending
        return LinuxUpdatePresentation(
            connectionStatus: connectionStatus,
            packageSnapshot: packageSnapshot
        )
    }
}

public struct LinuxUpdateSummary: Equatable, Sendable {
    public let currentCount: Int
    public let updateAvailableCount: Int
    public let offlineCount: Int
    public let unavailableCount: Int
    public let totalPendingUpdates: Int

    public init(currentCount: Int, updateAvailableCount: Int, offlineCount: Int, unavailableCount: Int, totalPendingUpdates: Int) {
        self.currentCount = currentCount
        self.updateAvailableCount = updateAvailableCount
        self.offlineCount = offlineCount
        self.unavailableCount = unavailableCount
        self.totalPendingUpdates = totalPendingUpdates
    }
}

public enum LinuxUpdateSummaryText {
    public static func header(for summary: LinuxUpdateSummary) -> String {
        if summary.updateAvailableCount > 0 {
            return appendingCoverage(
                to: "\(summary.totalPendingUpdates) package update\(summary.totalPendingUpdates == 1 ? "" : "s") available",
                summary: summary
            )
        }
        if let coverage = coverageDetail(for: summary) {
            return "Update status incomplete · \(coverage)"
        }
        return "No known package updates"
    }

    public static func checkCompletion(for summary: LinuxUpdateSummary) -> String {
        if summary.updateAvailableCount > 0 {
            return appendingCoverage(
                to: "\(summary.totalPendingUpdates) Linux update\(summary.totalPendingUpdates == 1 ? "" : "s") available on \(summary.updateAvailableCount) machine\(summary.updateAvailableCount == 1 ? "" : "s")",
                summary: summary
            )
        }
        if let coverage = coverageDetail(for: summary) {
            return "Linux update check incomplete · \(coverage)"
        }
        return "Linux update check complete · no known updates"
    }

    public static func noAvailableAction(for summary: LinuxUpdateSummary) -> String {
        if summary.updateAvailableCount > 0 {
            return checkCompletion(for: summary)
        }
        if let coverage = coverageDetail(for: summary) {
            return "Linux update status incomplete · \(coverage)"
        }
        return "No Linux package updates are available"
    }

    private static func appendingCoverage(to message: String, summary: LinuxUpdateSummary) -> String {
        guard let coverage = coverageDetail(for: summary) else { return message }
        return "\(message) · \(coverage)"
    }

    private static func coverageDetail(for summary: LinuxUpdateSummary) -> String? {
        var parts: [String] = []
        if summary.offlineCount > 0 {
            parts.append("\(summary.offlineCount) machine\(summary.offlineCount == 1 ? "" : "s") offline")
        }
        if summary.unavailableCount > 0 {
            parts.append("\(summary.unavailableCount) machine\(summary.unavailableCount == 1 ? "" : "s") not verified")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

public enum LinuxRestartDetailReconciler {
    public static func clearingRestartRequirement(from detail: String) -> String {
        let repeatedRestartMessage = "Restart verified · Linux still requests another restart"
        if detail.compare(repeatedRestartMessage, options: .caseInsensitive) == .orderedSame {
            return "Restart verified · machine is back online"
        }

        let restartSuffix = " · restart required"
        if detail.lowercased().hasSuffix(restartSuffix) {
            return String(detail.dropLast(restartSuffix.count))
        }
        return detail
    }
}

public struct LinuxRestartVerificationSummary: Equatable, Sendable {
    public let recentCount: Int
    public let staleCount: Int
    public let unverifiedCount: Int
    public let requiredCount: Int
    public let lastVerifiedAt: Date?

    public init(recentCount: Int, staleCount: Int, unverifiedCount: Int, requiredCount: Int, lastVerifiedAt: Date?) {
        self.recentCount = recentCount
        self.staleCount = staleCount
        self.unverifiedCount = unverifiedCount
        self.requiredCount = requiredCount
        self.lastVerifiedAt = lastVerifiedAt
    }
}

public enum LinuxRestartVerificationAnalyzer {
    public static func summarize(
        hosts: [FleetHost],
        snapshots: [String: LinuxUpdateSnapshot],
        now: Date = Date(),
        freshnessInterval: TimeInterval = 5 * 60
    ) -> LinuxRestartVerificationSummary {
        let freshnessCutoff = now.addingTimeInterval(-freshnessInterval)
        var recentCount = 0
        var staleCount = 0
        var unverifiedCount = 0
        var requiredCount = 0
        var lastVerifiedAt: Date?

        for host in hosts {
            guard let snapshot = snapshots[host.id] else {
                unverifiedCount += 1
                continue
            }
            if snapshot.rebootRequired {
                requiredCount += 1
            }
            guard let restartCheckedAt = snapshot.restartCheckedAt else {
                unverifiedCount += 1
                continue
            }
            lastVerifiedAt = max(lastVerifiedAt ?? restartCheckedAt, restartCheckedAt)
            if restartCheckedAt >= freshnessCutoff {
                recentCount += 1
            } else {
                staleCount += 1
            }
        }

        return LinuxRestartVerificationSummary(
            recentCount: recentCount,
            staleCount: staleCount,
            unverifiedCount: unverifiedCount,
            requiredCount: requiredCount,
            lastVerifiedAt: lastVerifiedAt
        )
    }
}

public enum ObserverMaintenanceActivity: String, Codable, Sendable {
    case checkingLinuxUpdates
    case verifyingLinuxRestarts
    case updatingLinux
    case restartingLinux

    public var statusTitle: String {
        switch self {
        case .checkingLinuxUpdates: "Checking Linux updates"
        case .verifyingLinuxRestarts: "Verifying Linux restarts"
        case .updatingLinux: "Updating Linux"
        case .restartingLinux: "Restarting Linux"
        }
    }

    public var progressDescription: String {
        switch self {
        case .checkingLinuxUpdates: "checking Linux updates"
        case .verifyingLinuxRestarts: "verifying Linux restarts"
        case .updatingLinux: "updating Linux"
        case .restartingLinux: "restarting Linux"
        }
    }
}

public struct ObserverStatusSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let appVersion: String
    public let linuxHostCount: Int
    public let restartRequiredCount: Int
    public let recentVerificationCount: Int
    public let staleVerificationCount: Int
    public let unverifiedCount: Int
    public let maintenanceActivity: ObserverMaintenanceActivity?

    public init(
        generatedAt: Date = Date(),
        appVersion: String,
        linuxHostCount: Int,
        restartRequiredCount: Int,
        recentVerificationCount: Int,
        staleVerificationCount: Int,
        unverifiedCount: Int,
        maintenanceActivity: ObserverMaintenanceActivity? = nil
    ) {
        schemaVersion = 1
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.linuxHostCount = linuxHostCount
        self.restartRequiredCount = restartRequiredCount
        self.recentVerificationCount = recentVerificationCount
        self.staleVerificationCount = staleVerificationCount
        self.unverifiedCount = unverifiedCount
        self.maintenanceActivity = maintenanceActivity
    }
}

public enum ObserverStatusFetchState: String, Codable, Sendable {
    case available
    case missing
    case offline
    case invalid
}

public struct ObserverStatusFetchOutcome: Equatable, Sendable {
    public let state: ObserverStatusFetchState
    public let snapshot: ObserverStatusSnapshot?
    public let detail: String

    public init(state: ObserverStatusFetchState, snapshot: ObserverStatusSnapshot? = nil, detail: String) {
        self.state = state
        self.snapshot = snapshot
        self.detail = detail
    }
}

public enum ObserverStatusRefreshPolicy {
    public static let heartbeatInterval: TimeInterval = 60

    public static func remoteCacheInterval(
        expectedCount: Int,
        outcomes: [String: ObserverStatusFetchOutcome],
        now: Date = Date(),
        freshnessInterval: TimeInterval
    ) -> TimeInterval {
        guard expectedCount > 0, outcomes.count == expectedCount else {
            return 45
        }

        let freshnessCutoff = now.addingTimeInterval(-freshnessInterval)
        let snapshots = outcomes.values.compactMap { outcome -> ObserverStatusSnapshot? in
            guard outcome.state == .available, let snapshot = outcome.snapshot else {
                return nil
            }
            guard snapshot.generatedAt >= freshnessCutoff, snapshot.maintenanceActivity == nil else {
                return nil
            }
            return snapshot
        }
        guard snapshots.count == expectedCount else { return 45 }

        let appVersions = Set(snapshots.map(\.appVersion))
        let linuxHostCounts = Set(snapshots.map(\.linuxHostCount))
        let requiredCounts = Set(snapshots.map(\.restartRequiredCount))
        let coverage = Set(snapshots.map {
            "\($0.recentVerificationCount):\($0.staleVerificationCount + $0.unverifiedCount)"
        })
        let allObserversAgree = appVersions.count == 1
            && linuxHostCounts.count == 1
            && requiredCounts.count == 1
            && coverage.count == 1
        return allObserversAgree ? 240 : 45
    }
}

public struct ObserverStatusDiagnostic: Equatable, Sendable {
    public let state: ObserverStatusFetchState
    public let statusTitle: String
    public let generatedAt: Date?
    public let appVersion: String?
    public let restartDescription: String
    public let verificationDescription: String
    public let detail: String

    public init(
        state: ObserverStatusFetchState,
        statusTitle: String,
        generatedAt: Date?,
        appVersion: String?,
        restartDescription: String,
        verificationDescription: String,
        detail: String
    ) {
        self.state = state
        self.statusTitle = statusTitle
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.restartDescription = restartDescription
        self.verificationDescription = verificationDescription
        self.detail = detail
    }
}

public enum ObserverStatusDiagnosticBuilder {
    public static func build(from outcome: ObserverStatusFetchOutcome?) -> ObserverStatusDiagnostic {
        guard let outcome else {
            return ObserverStatusDiagnostic(
                state: .missing,
                statusTitle: "Waiting",
                generatedAt: nil,
                appVersion: nil,
                restartDescription: "No observer report",
                verificationDescription: "Waiting for the first comparison",
                detail: "Observer status has not been checked yet"
            )
        }

        guard let snapshot = outcome.snapshot, outcome.state == .available else {
            let statusTitle: String
            switch outcome.state {
            case .available: statusTitle = "Incomplete"
            case .missing: statusTitle = "Not published"
            case .offline: statusTitle = "Offline"
            case .invalid: statusTitle = "Invalid data"
            }
            return ObserverStatusDiagnostic(
                state: outcome.state,
                statusTitle: statusTitle,
                generatedAt: nil,
                appVersion: nil,
                restartDescription: "No usable observer report",
                verificationDescription: "Verification coverage unavailable",
                detail: outcome.detail
            )
        }

        let restartDescription: String
        switch snapshot.restartRequiredCount {
        case 0: restartDescription = "No restart required"
        case 1: restartDescription = "1 restart required"
        default: restartDescription = "\(snapshot.restartRequiredCount) restarts required"
        }
        let verificationDescription = [
            "\(snapshot.linuxHostCount) Linux",
            "\(snapshot.recentVerificationCount) recent",
            "\(snapshot.staleVerificationCount) stale",
            "\(snapshot.unverifiedCount) unverified",
        ].joined(separator: " · ")
        return ObserverStatusDiagnostic(
            state: .available,
            statusTitle: snapshot.maintenanceActivity?.statusTitle ?? "Reporting",
            generatedAt: snapshot.generatedAt,
            appVersion: snapshot.appVersion,
            restartDescription: restartDescription,
            verificationDescription: verificationDescription,
            detail: outcome.detail
        )
    }
}

public enum ObserverStatusCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_OBSERVER_STATUS\n'
        status_file="$HOME/Library/Application Support/Fleetlight/observer-status.json"
        if [ ! -r "$status_file" ]; then
          printf 'STATUS:missing\n'
          exit 4
        fi
        printf 'STATUS:available\n'
        cat "$status_file"
        printf '\n'
        """
    }
}

public enum ObserverStatusParser {
    public static func outcome(from result: CommandResult) -> ObserverStatusFetchOutcome {
        if result.timedOut {
            return ObserverStatusFetchOutcome(state: .offline, detail: "Observer check timed out")
        }
        if result.exitCode == 255 || result.exitCode == -1 {
            return ObserverStatusFetchOutcome(state: .offline, detail: "Observer is unreachable")
        }
        guard result.stdout.contains("FLEETLIGHT_OBSERVER_STATUS") else {
            return ObserverStatusFetchOutcome(state: .invalid, detail: "Observer response was not verified")
        }
        if result.stdout.contains("STATUS:missing") {
            return ObserverStatusFetchOutcome(state: .missing, detail: "Observer has not published status yet")
        }
        guard result.stdout.contains("STATUS:available"),
              let jsonStart = result.stdout.firstIndex(of: "{") else {
            return ObserverStatusFetchOutcome(state: .invalid, detail: "Observer status is incomplete")
        }
        let json = String(result.stdout[jsonStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = json.data(using: .utf8),
              let snapshot = try? JSONDecoder().decode(ObserverStatusSnapshot.self, from: data),
              snapshot.schemaVersion == 1 else {
            return ObserverStatusFetchOutcome(state: .invalid, detail: "Observer status could not be read")
        }
        return ObserverStatusFetchOutcome(state: .available, snapshot: snapshot, detail: "Observer status received")
    }
}

public enum ObserverConsistencyState: String, Codable, Sendable {
    case insufficient
    case consistent
    case maintenance
    case disagreement
    case stale
    case unavailable
}

public struct ObserverConsistencySummary: Equatable, Sendable {
    public let state: ObserverConsistencyState
    public let expectedCount: Int
    public let availableCount: Int
    public let detail: String

    public init(state: ObserverConsistencyState, expectedCount: Int, availableCount: Int, detail: String) {
        self.state = state
        self.expectedCount = expectedCount
        self.availableCount = availableCount
        self.detail = detail
    }
}

public enum ObserverConsistencyAnalyzer {
    public static func summarize(
        expectedObserverIDs: [String],
        outcomes: [String: ObserverStatusFetchOutcome],
        now: Date = Date(),
        freshnessInterval: TimeInterval = 5 * 60
    ) -> ObserverConsistencySummary {
        let expectedCount = expectedObserverIDs.count
        guard expectedCount >= 2 else {
            return ObserverConsistencySummary(
                state: .insufficient,
                expectedCount: expectedCount,
                availableCount: outcomes.values.compactMap(\.snapshot).count,
                detail: "Observer comparison needs two Macs"
            )
        }

        let available = expectedObserverIDs.compactMap { outcomes[$0]?.snapshot }
        guard available.count == expectedCount else {
            return ObserverConsistencySummary(
                state: .unavailable,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "Observer status available from \(available.count) of \(expectedCount) Macs"
            )
        }

        let freshnessCutoff = now.addingTimeInterval(-freshnessInterval)
        let maintenanceActivities = available.compactMap { snapshot in
            snapshot.generatedAt >= freshnessCutoff ? snapshot.maintenanceActivity : nil
        }
        if !maintenanceActivities.isEmpty {
            let detail: String
            if maintenanceActivities.count == 1, let activity = maintenanceActivities.first {
                detail = "1 observer is \(activity.progressDescription) · comparison resumes automatically"
            } else {
                detail = "\(maintenanceActivities.count) observers are running Linux maintenance · comparison resumes automatically"
            }
            return ObserverConsistencySummary(
                state: .maintenance,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: detail
            )
        }

        let staleCount = available.filter { $0.generatedAt < freshnessCutoff }.count
        guard staleCount == 0 else {
            return ObserverConsistencySummary(
                state: .stale,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "\(staleCount) observer report\(staleCount == 1 ? " is" : "s are") stale"
            )
        }

        let appVersions = Set(available.map(\.appVersion))
        if appVersions.count > 1 {
            return ObserverConsistencySummary(
                state: .disagreement,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "Observers run different Fleetlight versions"
            )
        }

        let linuxHostCounts = Set(available.map(\.linuxHostCount))
        if linuxHostCounts.count > 1 {
            return ObserverConsistencySummary(
                state: .disagreement,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "Observers monitor different Linux machine counts"
            )
        }

        let requiredCounts = Set(available.map(\.restartRequiredCount))
        if requiredCounts.count > 1 {
            let values = requiredCounts.sorted().map(String.init).joined(separator: " vs ")
            return ObserverConsistencySummary(
                state: .disagreement,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "Observers disagree on restarts: \(values) required"
            )
        }

        let coverage = Set(available.map {
            "\($0.recentVerificationCount):\($0.staleVerificationCount + $0.unverifiedCount)"
        })
        if coverage.count > 1 {
            return ObserverConsistencySummary(
                state: .disagreement,
                expectedCount: expectedCount,
                availableCount: available.count,
                detail: "Observers disagree on restart verification freshness"
            )
        }

        let reference = available[0]
        let required = reference.restartRequiredCount
        let nonRecent = reference.staleVerificationCount + reference.unverifiedCount
        let coverageDetail = nonRecent == 0 && reference.recentVerificationCount == reference.linuxHostCount
            ? ""
            : " · \(reference.recentVerificationCount) of \(reference.linuxHostCount) restart checks recent"
        return ObserverConsistencySummary(
            state: .consistent,
            expectedCount: expectedCount,
            availableCount: available.count,
            detail: "\(available.count) observers agree\(coverageDetail) · \(required) restart required"
        )
    }
}

public enum LinuxUpdateAnalyzer {
    public static func summarize(hosts: [FleetHost], snapshots: [String: LinuxUpdateSnapshot]) -> LinuxUpdateSummary {
        var currentCount = 0
        var updateAvailableCount = 0
        var offlineCount = 0
        var unavailableCount = 0
        var totalPendingUpdates = 0

        for host in hosts {
            let snapshot = snapshots[host.id] ?? LinuxUpdateSnapshot()
            switch snapshot.state {
            case .current: currentCount += 1
            case .updateAvailable:
                updateAvailableCount += 1
                totalPendingUpdates += snapshot.totalUpdateCount
            case .offline: offlineCount += 1
            case .notChecked, .checking, .unsupported, .failed: unavailableCount += 1
            }
        }

        return LinuxUpdateSummary(
            currentCount: currentCount,
            updateAvailableCount: updateAvailableCount,
            offlineCount: offlineCount,
            unavailableCount: unavailableCount,
            totalPendingUpdates: totalPendingUpdates
        )
    }

    public static func availableHosts(hosts: [FleetHost], snapshots: [String: LinuxUpdateSnapshot]) -> [FleetHost] {
        hosts.filter { snapshots[$0.id]?.state == .updateAvailable }
    }

    public static func restartRequiredHosts(hosts: [FleetHost], snapshots: [String: LinuxUpdateSnapshot]) -> [FleetHost] {
        hosts.filter { snapshots[$0.id]?.rebootRequired == true }
    }
}

public enum UpdateMachineFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all
    case current
    case updates
    case offline
    case unknown
    case missing
    case restart

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: "All"
        case .current: "Current"
        case .updates: "Updates"
        case .offline: "Offline"
        case .unknown: "Unknown"
        case .missing: "Missing"
        case .restart: "Restart"
        }
    }
}

public enum UpdateMachineFilterMatcher {
    public static func matches(
        codexCLIState state: CodexFleetVersionState,
        filter: UpdateMachineFilter
    ) -> Bool {
        switch (filter, state) {
        case (.all, _), (.current, .current), (.updates, .updateAvailable),
             (.offline, .offline), (.unknown, .unavailable):
            true
        default:
            false
        }
    }

    public static func matches(
        desktopAppState state: CodexDesktopAppReleaseState,
        filter: UpdateMachineFilter
    ) -> Bool {
        switch (filter, state) {
        case (.all, _), (.current, .current), (.updates, .updateAvailable),
             (.offline, .offline), (.unknown, .unavailable), (.missing, .missing):
            true
        default:
            false
        }
    }

    public static func matches(
        linuxSnapshot snapshot: LinuxUpdateSnapshot,
        filter: UpdateMachineFilter
    ) -> Bool {
        switch filter {
        case .all:
            return true
        case .current:
            return snapshot.state == .current
        case .updates:
            return snapshot.state == .updateAvailable
        case .offline:
            return snapshot.state == .offline
        case .unknown:
            switch snapshot.state {
            case .notChecked, .checking, .unsupported, .failed:
                return true
            case .current, .updateAvailable, .offline:
                return false
            }
        case .missing:
            return false
        case .restart:
            return snapshot.rebootRequired
        }
    }
}

public enum LinuxUpdateCheckRetryPolicy {
    public static func shouldRetry(state: LinuxUpdateState) -> Bool {
        state == .offline || state == .failed
    }
}

public enum LinuxUpdateRecoveryPlanner {
    public static func hostsToRecheck(
        hosts: [FleetHost],
        hostSnapshots: [String: HostSnapshot],
        updateSnapshots: [String: LinuxUpdateSnapshot],
        now: Date = Date(),
        retryInterval: TimeInterval = 15 * 60
    ) -> [FleetHost] {
        let retryCutoff = now.addingTimeInterval(-retryInterval)
        return hosts.filter { host in
            guard hostSnapshots[host.id]?.state == .online,
                  let updateSnapshot = updateSnapshots[host.id],
                  updateSnapshot.state == .offline else { return false }
            guard let checkedAt = updateSnapshot.checkedAt else { return true }
            return checkedAt <= retryCutoff
        }
    }
}

public enum RefreshRequestDecision: Equatable, Sendable {
    case startNow
    case queued
    case alreadyQueued
}

public struct RefreshRequestQueue: Equatable, Sendable {
    public private(set) var isQueued: Bool

    public init(isQueued: Bool = false) {
        self.isQueued = isQueued
    }

    @discardableResult
    public mutating func request(isBlocked: Bool) -> RefreshRequestDecision {
        guard isBlocked else {
            isQueued = false
            return .startNow
        }
        guard !isQueued else { return .alreadyQueued }
        isQueued = true
        return .queued
    }

    @discardableResult
    public mutating func takeIfReady(isBlocked: Bool) -> Bool {
        guard isQueued, !isBlocked else { return false }
        isQueued = false
        return true
    }
}


public enum LinuxUpdateCheckCommandBuilder {
    public static func build(refreshMetadata: Bool = true) -> String {
        """
        printf 'FLEETLIGHT_LINUX_UPDATE_CHECK\n'
        refresh_metadata=\(refreshMetadata ? 1 : 0)
        if [ "$(uname -s 2>/dev/null)" != "Linux" ]; then
          printf 'STATUS:not-linux\n'
          exit 3
        fi

        \(linuxDistributionFacts)
        printf 'DISTRIBUTION:%s\nKERNEL:%s\n' "$distribution" "$(uname -r 2>/dev/null)"

        if [ "$refresh_metadata" -eq 0 ]; then
          run_privileged() { "$@"; }
        elif command -v pacman >/dev/null 2>&1; then
          run_privileged() { "$@"; }
        elif [ "$(id -u)" -eq 0 ]; then
          run_privileged() { "$@"; }
        elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
          run_privileged() { sudo -n "$@"; }
        else
          printf 'STATUS:privilege-required\n'
          exit 4
        fi

        package_file=$(mktemp /tmp/fleetlight-linux-packages.XXXXXX)
        metadata_log=$(mktemp /tmp/fleetlight-linux-metadata.XXXXXX)
        package_audit_log=$(mktemp /tmp/fleetlight-linux-audit.XXXXXX)
        cleanup_linux_check() { rm -f "$package_file" "$package_file.clean" "$package_file.plan" "$package_file.installable" "$package_file.filtered" "$package_file.user" "$package_file.system" "$metadata_log" "$package_audit_log" "$package_file.aur" "$package_file.mise" "$package_file.migrations"; [ -z "${pacman_check_db:-}" ] || rm -rf "$pacman_check_db"; }
        trap cleanup_linux_check EXIT
        package_manager=
        package_count=0
        security_count=0

        if command -v apt-get >/dev/null 2>&1; then
          package_manager=apt
          if [ "$refresh_metadata" -eq 1 ] && ! run_privileged apt-get -o APT::Update::Error-Mode=any update >"$metadata_log" 2>&1; then
            printf 'PKG_MGR:%s\nSTATUS:metadata-failed\nERROR:%s\n' "$package_manager" "$(tail -n 1 "$metadata_log" | tr -d '\r')"
            exit 5
          fi
          if [ "$refresh_metadata" -eq 1 ]; then
            if ! run_privileged dpkg --audit >"$package_audit_log" 2>&1; then
              printf 'PKG_MGR:%s\nSTATUS:package-audit-failed\nERROR:Package health check failed\n' "$package_manager"
              exit 5
            fi
            if grep -q '[^[:space:]]' "$package_audit_log"; then
              printf 'PKG_MGR:%s\nSTATUS:package-state-broken\nERROR:Package configuration is incomplete\n' "$package_manager"
              exit 7
            fi
          fi
          if ! apt list --upgradable >"$package_file.clean" 2>"$metadata_log"; then
            printf 'PKG_MGR:%s\nSTATUS:package-check-failed\nERROR:APT update verification failed\n' "$package_manager"
            exit 5
          fi
          tail -n +2 "$package_file.clean" >"$package_file"
          # Count only packages apt would install right now. Ubuntu phased updates are
          # listed by `apt list --upgradable` but deferred by `apt-get upgrade`, so counting
          # them disagreed with the machines' own Fleetlight checks (2026-10-09).
          if apt-get -s full-upgrade >"$package_file.plan" 2>/dev/null; then
            awk '/^Inst /{print $2}' "$package_file.plan" | sort -u >"$package_file.installable"
            awk -F/ 'NR==FNR {want[$1]=1; next} ($1 in want)' "$package_file.installable" "$package_file" >"$package_file.filtered"
            mv "$package_file.filtered" "$package_file"
          fi
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          security_count=$(grep -c -- '-security' "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file" | while IFS= read -r line; do
            [ -n "$line" ] || continue
            name=$(printf '%s\n' "$line" | cut -d/ -f1)
            available=$(printf '%s\n' "$line" | awk '{print $2}')
            installed=$(printf '%s\n' "$line" | sed -n 's/.*upgradable from: \\([^]]*\\).*/\\1/p')
            printf 'PACKAGE:%s|%s|%s\n' "$name" "$installed" "$available"
          done
        elif command -v dnf >/dev/null 2>&1; then
          package_manager=dnf
          if [ "$refresh_metadata" -eq 1 ] && ! run_privileged dnf -q makecache --refresh >"$metadata_log" 2>&1; then
            printf 'PKG_MGR:%s\nSTATUS:metadata-failed\nERROR:%s\n' "$package_manager" "$(tail -n 1 "$metadata_log" | tr -d '\r')"
            exit 5
          fi
          if [ "$refresh_metadata" -eq 1 ]; then
            dnf -q check-update >"$package_file" 2>/dev/null
          else
            dnf -q -C check-update >"$package_file" 2>/dev/null
          fi
          check_status=$?
          if [ "$check_status" -ne 0 ] && [ "$check_status" -ne 100 ]; then
            printf 'PKG_MGR:%s\nSTATUS:check-failed\n' "$package_manager"
            exit 5
          fi
          awk 'NF >= 3 && $1 !~ /^(Last|Obsoleting)/ {print}' "$package_file" >"$package_file.clean"
          mv "$package_file.clean" "$package_file"
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file" | awk '{printf "PACKAGE:%s||%s\\n",$1,$3}'
        elif command -v yum >/dev/null 2>&1; then
          package_manager=yum
          if [ "$refresh_metadata" -eq 1 ]; then
            run_privileged yum -q makecache >"$metadata_log" 2>&1 || true
            yum -q check-update >"$package_file" 2>/dev/null
          else
            yum -q -C check-update >"$package_file" 2>/dev/null
          fi
          check_status=$?
          if [ "$check_status" -ne 0 ] && [ "$check_status" -ne 100 ]; then
            printf 'PKG_MGR:%s\nSTATUS:check-failed\n' "$package_manager"
            exit 5
          fi
          awk 'NF >= 3 && $1 !~ /^(Loaded|Loading|Last|Obsoleting)/ {print}' "$package_file" >"$package_file.clean"
          mv "$package_file.clean" "$package_file"
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file" | awk '{printf "PACKAGE:%s||%s\\n",$1,$2}'
        elif command -v pacman >/dev/null 2>&1; then
          package_manager=pacman
          if [ "$refresh_metadata" -eq 1 ]; then
            if ! command -v checkupdates >/dev/null 2>&1; then
              printf 'PKG_MGR:pacman\nSTATUS:package-check-failed\nERROR:Install pacman-contrib to check updates\n'; exit 5
            fi
            pacman_check_db=$(mktemp -d /tmp/fleetlight-pacman-check.XXXXXX) || exit 5
            CHECKUPDATES_DB="$pacman_check_db/db" checkupdates --nocolor >"$package_file" 2>"$metadata_log"
            check_status=$?
            if [ "$check_status" -ne 0 ] && [ "$check_status" -ne 2 ]; then
              printf 'PKG_MGR:pacman\nSTATUS:metadata-failed\nERROR:Pacman repository refresh failed\n'; exit 5
            fi
          else
            pacman -Qu >"$package_file" 2>"$metadata_log"
            check_status=$?
            if [ "$check_status" -gt 1 ]; then
              printf 'PKG_MGR:pacman\nSTATUS:package-check-failed\n'; exit 5
            fi
          fi
          \(OmarchyCommands.availability)
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file" | awk '{printf "PACKAGE:%s|%s|%s\\n",$1,$2,$4}'
        elif command -v zypper >/dev/null 2>&1; then
          package_manager=zypper
          if [ "$refresh_metadata" -eq 1 ] && ! run_privileged zypper --non-interactive refresh >"$metadata_log" 2>&1; then
            printf 'PKG_MGR:%s\nSTATUS:metadata-failed\nERROR:%s\n' "$package_manager" "$(tail -n 1 "$metadata_log" | tr -d '\r')"
            exit 5
          fi
          zypper --non-interactive --no-refresh list-updates >"$package_file" 2>/dev/null || true
          awk -F'|' '$1 ~ /v/ {for(i=1;i<=NF;i++){gsub(/^[ \t]+|[ \t]+$/,"",$i)}; printf "PACKAGE:%s|%s|%s\\n",$3,$4,$5}' "$package_file" >"$package_file.clean"
          mv "$package_file.clean" "$package_file"
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file"
        elif command -v apk >/dev/null 2>&1; then
          package_manager=apk
          if [ "$refresh_metadata" -eq 1 ] && ! run_privileged apk update >"$metadata_log" 2>&1; then
            printf 'PKG_MGR:%s\nSTATUS:metadata-failed\nERROR:%s\n' "$package_manager" "$(tail -n 1 "$metadata_log" | tr -d '\r')"
            exit 5
          fi
          apk version -l '<' >"$package_file" 2>/dev/null || true
          package_count=$(grep -c . "$package_file" 2>/dev/null || true)
          head -n 12 "$package_file" | awk '{printf "PACKAGE:%s||%s\\n",$1,$3}'
        else
          printf 'STATUS:unsupported-package-manager\n'
          exit 6
        fi

        printf 'PKG_MGR:%s\nPACKAGE_COUNT:%s\nSECURITY_COUNT:%s\n' "$package_manager" "$package_count" "$security_count"

        snap_count=0
        if command -v snap >/dev/null 2>&1; then
          if ! snap refresh --list >"$package_file" 2>"$metadata_log"; then
            printf 'STATUS:snap-check-failed\nERROR:Snap update verification failed\n'
            exit 5
          fi
          if ! grep -qi 'All snaps up to date' "$package_file"; then
            snap_count=$(tail -n +2 "$package_file" | grep -c . 2>/dev/null || true)
          fi
        fi
        printf 'SNAP_COUNT:%s\n' "$snap_count"

        flatpak_count=0
        if command -v flatpak >/dev/null 2>&1; then
          if ! flatpak remote-ls --updates --user --columns=application >"$package_file.user" 2>"$metadata_log"; then
            printf 'STATUS:flatpak-user-check-failed\nERROR:Flatpak user update verification failed\n'
            exit 5
          fi
          if ! flatpak remote-ls --updates --system --columns=application >"$package_file.system" 2>"$metadata_log"; then
            printf 'STATUS:flatpak-system-check-failed\nERROR:Flatpak system update verification failed\n'
            exit 5
          fi
          flatpak_user_count=$(grep -c . "$package_file.user" 2>/dev/null || true)
          flatpak_system_count=$(grep -c . "$package_file.system" 2>/dev/null || true)
          flatpak_count=$((flatpak_user_count + flatpak_system_count))
        fi
        printf 'FLATPAK_COUNT:%s\n' "$flatpak_count"
        \(linuxRestartCheck("REBOOT:"))
        printf 'STATUS:ok\n'
        """
    }
}

public enum LinuxUpdateCheckParser {
    public static func snapshot(from result: CommandResult, checkedAt: Date = Date()) -> LinuxUpdateSnapshot {
        let lines = normalizedLines(result.stdout)
        let distribution = value(after: "DISTRIBUTION:", in: lines)
        let kernel = value(after: "KERNEL:", in: lines)
        let packageManager = value(after: "PKG_MGR:", in: lines)

        if result.timedOut {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Update check timed out")
        }
        if isOfflineFailure(result) {
            return LinuxUpdateSnapshot(state: .offline, checkedAt: checkedAt, detail: offlineDetail(result))
        }
        if lines.contains("STATUS:not-linux") {
            return LinuxUpdateSnapshot(state: .unsupported, distribution: distribution, kernelVersion: kernel, checkedAt: checkedAt, detail: "Machine is not running Linux")
        }
        if lines.contains("STATUS:privilege-required") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Passwordless sudo is required")
        }
        if lines.contains("STATUS:package-state-broken") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Package configuration is incomplete · run sudo dpkg --configure -a")
        }
        if lines.contains("STATUS:package-check-failed") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "APT update verification failed")
        }
        if lines.contains("STATUS:snap-check-failed") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Snap update verification failed")
        }
        if lines.contains("STATUS:flatpak-user-check-failed") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Flatpak user update verification failed")
        }
        if lines.contains("STATUS:flatpak-system-check-failed") {
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: "Flatpak system update verification failed")
        }
        guard result.exitCode == 0, lines.first == "FLEETLIGHT_LINUX_UPDATE_CHECK", lines.contains("STATUS:ok") else {
            let error = value(after: "ERROR:", in: lines) ?? value(after: "STATUS:", in: lines) ?? "Update check failed"
            return LinuxUpdateSnapshot(state: .failed, distribution: distribution, kernelVersion: kernel, packageManager: packageManager, checkedAt: checkedAt, detail: error.replacingOccurrences(of: "-", with: " ").capitalized)
        }

        let packageCount = value(after: "PACKAGE_COUNT:", in: lines).flatMap(Int.init) ?? 0
        let securityCount = value(after: "SECURITY_COUNT:", in: lines).flatMap(Int.init) ?? 0
        let snapCount = value(after: "SNAP_COUNT:", in: lines).flatMap(Int.init) ?? 0
        let flatpakCount = value(after: "FLATPAK_COUNT:", in: lines).flatMap(Int.init) ?? 0
        let packages = lines.compactMap(parsePackage)
        let rebootRequired = lines.contains("REBOOT:required")
        let total = packageCount + snapCount + flatpakCount
        let detail = total == 0 ? "System packages are current" : "\(total) update\(total == 1 ? "" : "s") available"

        return LinuxUpdateSnapshot(
            state: total > 0 ? .updateAvailable : .current,
            distribution: distribution,
            kernelVersion: kernel,
            packageManager: packageManager,
            packageUpdateCount: packageCount,
            securityUpdateCount: securityCount,
            snapUpdateCount: snapCount,
            flatpakUpdateCount: flatpakCount,
            availablePackages: packages,
            rebootRequired: rebootRequired,
            restartCheckedAt: lines.contains("REBOOT:unknown") ? nil : checkedAt,
            checkedAt: checkedAt,
            detail: detail
        )
    }

    private static func parsePackage(_ line: String) -> LinuxPackageUpdate? {
        guard line.hasPrefix("PACKAGE:") else { return nil }
        let fields = line.dropFirst("PACKAGE:".count).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 3, !fields[0].isEmpty else { return nil }
        return LinuxPackageUpdate(name: fields[0], installedVersion: fields[1].isEmpty ? nil : fields[1], availableVersion: fields[2].isEmpty ? nil : fields[2])
    }

    private static func normalizedLines(_ output: String) -> [String] {
        output.split(whereSeparator: \Character.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func isOfflineFailure(_ result: CommandResult) -> Bool {
        if result.exitCode == 255 { return true }
        let message = (result.stderr + "\n" + result.stdout).lowercased()
        return message.contains("no ssh route configured")
            || message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
    }

    private static func offlineDetail(_ result: CommandResult) -> String {
        let detail = result.stderr.split(whereSeparator: \Character.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.last(where: { !$0.isEmpty })
        return detail.map { String($0.prefix(120)) } ?? "Machine is offline"
    }
}


public enum LinuxUpdateStatus: Equatable, Sendable {
    case succeeded
    case offline
    case failed
}

public struct LinuxUpdateOutcome: Equatable, Sendable {
    public let status: LinuxUpdateStatus
    public let rebootRequired: Bool
    public let detail: String

    public init(status: LinuxUpdateStatus, rebootRequired: Bool, detail: String) {
        self.status = status
        self.rebootRequired = rebootRequired
        self.detail = detail
    }
}

public enum LinuxUpdateCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_LINUX_UPDATE\n'
        if [ "$(uname -s 2>/dev/null)" != "Linux" ]; then
          printf 'UPDATE:not-linux\n'
          exit 3
        fi

        if [ "$(id -u)" -eq 0 ]; then
          run_privileged() { "$@"; }
        elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
          run_privileged() { sudo -n "$@"; }
        else
          printf 'UPDATE:privilege-required\n'
          exit 4
        fi

        update_log=$(mktemp /tmp/fleetlight-linux-update.XXXXXX)
        cleanup_linux_update() { rm -f "$update_log"; }
        trap cleanup_linux_update EXIT
        status=0
        emit_update_error() {
          error_kind=$1
          error_id=$2
          printf 'ERROR_KIND:%s\n' "$error_kind"
          case "$error_id" in
            ""|*[!A-Za-z0-9._+:-]*) ;;
            *) printf 'ERROR_ID:%s\n' "$error_id" ;;
          esac
        }

        if command -v apt-get >/dev/null 2>&1; then
          package_manager=apt
          apt_status=0
          run_privileged apt-get -o APT::Update::Error-Mode=any update >"$update_log" 2>&1 \
            && run_privileged env DEBIAN_FRONTEND=noninteractive apt-get -y -o APT::Get::Always-Include-Phased-Updates=true full-upgrade >>"$update_log" 2>&1 \
            && run_privileged apt-get -y autoremove >>"$update_log" 2>&1 || apt_status=1
          if [ "$apt_status" -ne 0 ]; then
            status=1
            if grep -Eqi 'bad return status for module build|dkms.*failed' "$update_log"; then
              dkms_module=$(grep -Eio '/var/lib/dkms/[A-Za-z0-9._+-]+|failed for [A-Za-z0-9._+-]+' "$update_log" | tail -n 1 | sed 's#^.*/##; s/^failed for //')
              emit_update_error dkms "$dkms_module"
            elif grep -qi 'dpkg: error processing package' "$update_log"; then
              dpkg_package=$(grep -Eio 'dpkg: error processing package [A-Za-z0-9._+:-]+' "$update_log" | tail -n 1 | awk '{print $5}')
              emit_update_error dpkg "$dpkg_package"
            elif grep -Eqi 'could not get lock|unable to acquire the dpkg frontend lock' "$update_log"; then
              emit_update_error package-manager-busy ""
            elif grep -qi 'no space left on device' "$update_log"; then
              emit_update_error disk-full ""
            else
              emit_update_error apt ""
            fi
          fi
        elif command -v dnf >/dev/null 2>&1; then
          package_manager=dnf
          run_privileged dnf -y upgrade --refresh >"$update_log" 2>&1 || status=1
        elif command -v yum >/dev/null 2>&1; then
          package_manager=yum
          run_privileged yum -y update >"$update_log" 2>&1 || status=1
        elif command -v pacman >/dev/null 2>&1; then
          package_manager=pacman
          \(OmarchyCommands.install)
        elif command -v zypper >/dev/null 2>&1; then
          package_manager=zypper
          run_privileged zypper --non-interactive refresh >"$update_log" 2>&1 \
            && run_privileged zypper --non-interactive update >>"$update_log" 2>&1 || status=1
        elif command -v apk >/dev/null 2>&1; then
          package_manager=apk
          run_privileged apk update >"$update_log" 2>&1 \
            && run_privileged apk upgrade >>"$update_log" 2>&1 || status=1
        else
          printf 'UPDATE:unsupported-package-manager\n'
          exit 5
        fi
        printf 'PKG_MGR:%s\n' "$package_manager"

        if command -v snap >/dev/null 2>&1; then
          snap_ok=0
          snap_attempt=1
          while [ "$snap_attempt" -le 3 ]; do
            if run_privileged snap refresh >>"$update_log" 2>&1; then snap_ok=1; break; fi
            [ "$snap_attempt" -ge 3 ] || sleep $((snap_attempt * 5))
            snap_attempt=$((snap_attempt + 1))
          done
          [ "$snap_ok" -eq 1 ] || status=1
        fi

        if command -v flatpak >/dev/null 2>&1; then
          flatpak_user_ok=0
          flatpak_attempt=1
          while [ "$flatpak_attempt" -le 3 ]; do
            if flatpak update -y --noninteractive --user >>"$update_log" 2>&1; then flatpak_user_ok=1; break; fi
            [ "$flatpak_attempt" -ge 3 ] || sleep $((flatpak_attempt * 5))
            flatpak_attempt=$((flatpak_attempt + 1))
          done
          [ "$flatpak_user_ok" -eq 1 ] || status=1

          flatpak_system_ok=0
          flatpak_attempt=1
          while [ "$flatpak_attempt" -le 3 ]; do
            if run_privileged flatpak update -y --noninteractive --system >>"$update_log" 2>&1; then flatpak_system_ok=1; break; fi
            [ "$flatpak_attempt" -ge 3 ] || sleep $((flatpak_attempt * 5))
            flatpak_attempt=$((flatpak_attempt + 1))
          done
          [ "$flatpak_system_ok" -eq 1 ] || status=1
        fi

        \(linuxRestartCheck("REBOOT:"))
        if [ "$status" -eq 0 ]; then printf 'UPDATE:ok\n'; exit 0; fi
        tail -n 20 "$update_log" 2>/dev/null || true
        printf 'UPDATE:failed\n'
        exit 1
        """
    }
}

public enum LinuxUpdateParser {
    public static func outcome(from result: CommandResult) -> LinuxUpdateOutcome {
        let lines = result.stdout.split(whereSeparator: \Character.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let rebootRequired = lines.contains("REBOOT:required")

        if result.timedOut {
            return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: "Linux update timed out")
        }
        if result.exitCode == 255 || result.stderr.lowercased().contains("no route to host") {
            return LinuxUpdateOutcome(status: .offline, rebootRequired: rebootRequired, detail: "Machine went offline")
        }
        if lines.contains("UPDATE:privilege-required") {
            return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: "Passwordless sudo is required")
        }
        if result.exitCode == 0, lines.contains("UPDATE:ok") {
            return LinuxUpdateOutcome(status: .succeeded, rebootRequired: rebootRequired, detail: rebootRequired ? "Update completed · restart required" : "Update completed")
        }
        if lines.contains("UPDATE:not-linux") {
            return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: "Machine is not running Linux")
        }
        if lines.contains("UPDATE:unsupported-package-manager") {
            return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: "Package manager is not supported")
        }
        if let detail = actionableFailureDetail(lines: lines, stderr: result.stderr) {
            return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: detail)
        }
        return LinuxUpdateOutcome(status: .failed, rebootRequired: rebootRequired, detail: "Linux update failed")
    }

    private static func actionableFailureDetail(lines: [String], stderr: String) -> String? {
        let stderrLines = stderr.split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let diagnosticLines = lines + stderrLines
        let lowercased = diagnosticLines.map { $0.lowercased() }

        if lowercased.contains("error_kind:dkms") {
            if let module = structuredErrorIdentifier(in: lowercased) {
                return "Kernel module \(module) failed to build (DKMS)"
            }
            return "A kernel module failed to build (DKMS)"
        }
        if lowercased.contains("error_kind:dpkg") {
            if let package = structuredErrorIdentifier(in: lowercased) {
                return "Package \(package) could not be configured (dpkg)"
            }
            return "Package configuration failed (dpkg)"
        }
        if lowercased.contains("error_kind:omarchy-missing") {
            return "Omarchy is installed but its native updater is missing"
        }
        if lowercased.contains("error_kind:package-manager-busy") {
            return "Package manager is busy · try again when the other update finishes"
        }
        if lowercased.contains("error_kind:disk-full") {
            return "Linux update failed · disk is full"
        }
        if lowercased.contains("error_kind:apt") {
            return "APT update failed"
        }

        let hasDKMSFailure = lowercased.contains {
            ($0.contains("dkms") && $0.contains("failed"))
                || $0.contains("bad return status for module build")
        }
        if hasDKMSFailure {
            if let module = dkmsModuleName(in: lowercased) {
                return "Kernel module \(module) failed to build (DKMS)"
            }
            return "A kernel module failed to build (DKMS)"
        }

        if let package = packageNameAfterDPKGError(in: lowercased) {
            return "Package \(package) could not be configured (dpkg)"
        }
        if lowercased.contains(where: { $0.contains("sub-process /usr/bin/dpkg returned an error code") }) {
            return "Package configuration failed (dpkg)"
        }
        if lowercased.contains(where: { $0.contains("could not get lock") || $0.contains("unable to acquire the dpkg frontend lock") }) {
            return "Package manager is busy · try again when the other update finishes"
        }
        if lowercased.contains(where: { $0.contains("no space left on device") }) {
            return "Linux update failed · disk is full"
        }
        return nil
    }

    private static func structuredErrorIdentifier(in lines: [String]) -> String? {
        for line in lines {
            if let identifier = safeIdentifier(after: "error_id:", in: line) {
                return identifier
            }
        }
        return nil
    }

    private static func dkmsModuleName(in lines: [String]) -> String? {
        for line in lines {
            if line.contains("dkms"), let module = safeIdentifier(after: "failed for ", in: line) {
                return module
            }
            if let module = safeIdentifier(after: "/var/lib/dkms/", in: line) {
                return module
            }
        }
        return nil
    }

    private static func packageNameAfterDPKGError(in lines: [String]) -> String? {
        for line in lines {
            if let package = safeIdentifier(after: "dpkg: error processing package ", in: line) {
                return package
            }
        }
        return nil
    }

    private static func safeIdentifier(after marker: String, in line: String) -> String? {
        guard let range = line.range(of: marker) else { return nil }
        let suffix = line[range.upperBound...].drop(while: { $0.isWhitespace })
        let identifier = suffix.prefix {
            $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "+" || $0 == "-" || $0 == ":"
        }
        guard !identifier.isEmpty else { return nil }
        return String(identifier.prefix(80))
    }
}


public enum LinuxRestartRequirementStatus: Equatable, Sendable {
    case required
    case notRequired
    case offline
    case unsupported
    case failed
}

public struct LinuxRestartRequirementOutcome: Equatable, Sendable {
    public let status: LinuxRestartRequirementStatus
    public let detail: String

    public init(status: LinuxRestartRequirementStatus, detail: String) {
        self.status = status
        self.detail = detail
    }
}

public enum LinuxRestartRequirementCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_LINUX_RESTART_REQUIREMENT\n'
        if [ "$(uname -s 2>/dev/null)" != "Linux" ]; then
          printf 'RESTART_REQUIREMENT:not-linux\n'
          exit 3
        fi
        \(linuxRestartCheck("RESTART_REQUIREMENT:"))
        """
    }
}

public enum LinuxRestartRequirementParser {
    public static func outcome(from result: CommandResult) -> LinuxRestartRequirementOutcome {
        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if result.timedOut {
            return LinuxRestartRequirementOutcome(status: .failed, detail: "Restart requirement check timed out")
        }
        if result.exitCode == 255 || isOfflineMessage(result.stderr) {
            return LinuxRestartRequirementOutcome(status: .offline, detail: "Machine is offline")
        }
        guard lines.first == "FLEETLIGHT_LINUX_RESTART_REQUIREMENT" else {
            return LinuxRestartRequirementOutcome(status: .failed, detail: "Restart requirement marker was not returned")
        }
        if lines.contains("RESTART_REQUIREMENT:required") {
            return LinuxRestartRequirementOutcome(status: .required, detail: "Restart required")
        }
        if lines.contains("RESTART_REQUIREMENT:not-required") {
            return LinuxRestartRequirementOutcome(status: .notRequired, detail: "Restart not required")
        }
        if lines.contains("RESTART_REQUIREMENT:not-linux") {
            return LinuxRestartRequirementOutcome(status: .unsupported, detail: "Machine is not running Linux")
        }
        return LinuxRestartRequirementOutcome(status: .failed, detail: "Restart requirement check failed")
    }

    private static func isOfflineMessage(_ message: String) -> Bool {
        let message = message.lowercased()
        return message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
    }
}


public enum LinuxRestartStatus: Equatable, Sendable {
    case scheduled
    case offline
    case failed
}

public struct LinuxRestartOutcome: Equatable, Sendable {
    public let status: LinuxRestartStatus
    public let bootDescriptionBeforeRestart: String?
    public let detail: String

    public init(status: LinuxRestartStatus, bootDescriptionBeforeRestart: String? = nil, detail: String) {
        self.status = status
        self.bootDescriptionBeforeRestart = bootDescriptionBeforeRestart
        self.detail = detail
    }
}

public enum LinuxRestartCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_LINUX_RESTART\n'
        if [ "$(uname -s 2>/dev/null)" != "Linux" ]; then
          printf 'RESTART:not-linux\n'
          exit 3
        fi

        if [ "$(id -u)" -eq 0 ]; then
          run_privileged() { "$@"; }
        elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
          run_privileged() { sudo -n "$@"; }
        else
          printf 'RESTART:privilege-required\n'
          exit 4
        fi

        boot_before=$(uptime -s 2>/dev/null || true)
        [ -n "$boot_before" ] || boot_before=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)
        printf 'BOOT_BEFORE:%s\n' "$boot_before"

        restart_command="sleep 2; if command -v systemctl >/dev/null 2>&1 && systemctl reboot; then exit 0; fi; if command -v shutdown >/dev/null 2>&1; then shutdown -r now; else reboot; fi"
        if run_privileged /bin/sh -c "nohup /bin/sh -c '$restart_command' >/dev/null 2>&1 </dev/null &"; then
          printf 'RESTART:scheduled\n'
          exit 0
        fi

        printf 'RESTART:failed\n'
        exit 1
        """
    }
}

public enum LinuxRestartParser {
    public static func outcome(from result: CommandResult) -> LinuxRestartOutcome {
        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let bootBefore = value(after: "BOOT_BEFORE:", in: lines)

        if lines.first == "FLEETLIGHT_LINUX_RESTART", lines.contains("RESTART:scheduled") {
            return LinuxRestartOutcome(
                status: .scheduled,
                bootDescriptionBeforeRestart: bootBefore,
                detail: "Restart issued · waiting for the machine to return"
            )
        }
        if result.timedOut {
            return LinuxRestartOutcome(status: .failed, bootDescriptionBeforeRestart: bootBefore, detail: "Restart command timed out")
        }
        if result.exitCode == 255 || isOfflineMessage(result.stderr) {
            return LinuxRestartOutcome(status: .offline, bootDescriptionBeforeRestart: bootBefore, detail: "Machine is offline")
        }
        if lines.contains("RESTART:privilege-required") {
            return LinuxRestartOutcome(status: .failed, bootDescriptionBeforeRestart: bootBefore, detail: "Passwordless sudo is required")
        }
        if lines.contains("RESTART:not-linux") {
            return LinuxRestartOutcome(status: .failed, bootDescriptionBeforeRestart: bootBefore, detail: "Machine is not running Linux")
        }
        return LinuxRestartOutcome(status: .failed, bootDescriptionBeforeRestart: bootBefore, detail: "Restart command failed")
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func isOfflineMessage(_ message: String) -> Bool {
        let message = message.lowercased()
        return message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
    }
}


public enum CodexUpdatePlanner {
    public static func availableHosts(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        latestVersion: String?
    ) -> [FleetHost] {
        hosts.filter { host in
            let snapshot = snapshots[host.id]
            return snapshot?.state == .online
                && CodexReleaseChecker.isUpdateAvailable(
                    installedVersion: snapshot?.codexVersion,
                    latestVersion: latestVersion
                )
        }
    }
}

public enum CodexFleetVersionState: String, Sendable {
    case current
    case updateAvailable
    case offline
    case unavailable
}

public struct CodexFleetVersionSummary: Equatable, Sendable {
    public let currentCount: Int
    public let updateAvailableCount: Int
    public let offlineCount: Int
    public let unavailableCount: Int

    public init(
        currentCount: Int,
        updateAvailableCount: Int,
        offlineCount: Int,
        unavailableCount: Int
    ) {
        self.currentCount = currentCount
        self.updateAvailableCount = updateAvailableCount
        self.offlineCount = offlineCount
        self.unavailableCount = unavailableCount
    }
}

public enum CodexFleetVersionAnalyzer {
    public static func state(
        snapshot: HostSnapshot,
        latestVersion: String?
    ) -> CodexFleetVersionState {
        if snapshot.state == .unreachable {
            return .offline
        }
        guard snapshot.state == .online,
              CodexReleaseChecker.isComparableVersion(snapshot.codexVersion),
              CodexReleaseChecker.isComparableVersion(latestVersion) else {
            return .unavailable
        }
        return CodexReleaseChecker.isUpdateAvailable(
            installedVersion: snapshot.codexVersion,
            latestVersion: latestVersion
        ) ? .updateAvailable : .current
    }

    public static func summarize(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        latestVersion: String?
    ) -> CodexFleetVersionSummary {
        var currentCount = 0
        var updateAvailableCount = 0
        var offlineCount = 0
        var unavailableCount = 0

        for host in hosts {
            switch state(
                snapshot: snapshots[host.id] ?? HostSnapshot(),
                latestVersion: latestVersion
            ) {
            case .current:
                currentCount += 1
            case .updateAvailable:
                updateAvailableCount += 1
            case .offline:
                offlineCount += 1
            case .unavailable:
                unavailableCount += 1
            }
        }

        return CodexFleetVersionSummary(
            currentCount: currentCount,
            updateAvailableCount: updateAvailableCount,
            offlineCount: offlineCount,
            unavailableCount: unavailableCount
        )
    }
}

public enum CodexUpdateRecoveryPlanner {
    public static func retryHostIDs(
        orderedHostIDs: [String],
        problemHostIDs: Set<String>,
        onlineHostIDs: Set<String>
    ) -> [String] {
        orderedHostIDs.filter { hostID in
            problemHostIDs.contains(hostID) && onlineHostIDs.contains(hostID)
        }
    }
}

public enum CodexUpdateStatus: Equatable, Sendable {
    case succeeded
    case offline
    case failed
}

public struct CodexUpdateOutcome: Equatable, Sendable {
    public let status: CodexUpdateStatus
    public let activeVersion: String?
    public let detail: String

    public var succeeded: Bool { status == .succeeded }

    public init(status: CodexUpdateStatus, activeVersion: String?, detail: String) {
        self.status = status
        self.activeVersion = activeVersion
        self.detail = detail
    }
}

public enum CodexUpdateCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_CODEX_UPDATE\n'
        shell_bin=${SHELL:-/bin/sh}
        interactive_before=$("$shell_bin" -ic 'codex -V 2>/dev/null' 2>/dev/null)
        before_version=$(printf '%s\n' "$interactive_before" | sed -n 's/^codex-cli //p' | tail -n 1 | tr -d '\r')
        interactive_codex_bin=$("$shell_bin" -ic 'command -v codex 2>/dev/null' 2>/dev/null | tail -n 1 | tr -d '\r')
        update_mode=interactive
        codex_bin=
        mise_bin=$(command -v mise 2>/dev/null || true)
        mise_codex_bin=
        if [ -n "$mise_bin" ]; then
          mise_codex_bin=$("$mise_bin" which codex 2>/dev/null || true)
          case "$interactive_codex_bin" in
            "$mise_codex_bin"|*/mise/shims/codex|*/mise/installs/codex/*) update_mode=mise ;;
          esac
        fi
        if [ -z "$before_version" ]; then
          update_mode=binary
          interactive_path=$("$shell_bin" -ic 'printf "FLEETLIGHT_PATH=%s\n" "$PATH"' 2>/dev/null | sed -n 's/^FLEETLIGHT_PATH=//p' | tail -n 1 | tr -d '\r')
          old_ifs=$IFS
          IFS=:
          for directory in $interactive_path; do
            if [ -n "$directory" ] && [ -x "$directory/codex" ]; then codex_bin="$directory/codex"; break; fi
          done
          IFS=$old_ifs
        fi
        if [ -z "$codex_bin" ]; then
          for candidate in "$HOME/.local/bin/codex" "$HOME/.npm-global/bin/codex" /opt/homebrew/bin/codex /usr/local/bin/codex /usr/bin/codex; do
            if [ -x "$candidate" ]; then codex_bin=$candidate; break; fi
          done
        fi
        if [ -z "$codex_bin" ] && [ -d "$HOME/.nvm/versions/node" ]; then
          codex_bin=$(find "$HOME/.nvm/versions/node" -type f -path '*/bin/codex' 2>/dev/null | sed -n '1p')
        fi
        if [ "$update_mode" = binary ] && { [ -z "$codex_bin" ] || [ ! -x "$codex_bin" ]; }; then
          printf 'UPDATE:missing\nVERIFY:failed\n'
          exit 2
        fi

        if [ "$update_mode" = binary ]; then
          PATH=$(dirname "$codex_bin"):$PATH
          export PATH
          before_version=$("$codex_bin" -V 2>/dev/null | sed -n 's/^codex-cli //p' | tail -n 1 | tr -d '\r')
        fi
        printf 'BEFORE_VERSION:%s\n' "$before_version"
        update_log=$(mktemp "${TMPDIR:-/tmp}/fleetlight-codex-update.XXXXXX")
        target_version=
        if [ "$update_mode" = mise ]; then
          printf 'UPDATE_MODE:mise\n'
          target_version=$("$shell_bin" -ic 'npm view @openai/codex version 2>/dev/null' 2>/dev/null | tail -n 1 | tr -d '\r')
          printf 'TARGET_VERSION:%s\n' "$target_version"
          if ! printf '%s\n' "$target_version" | grep -Eq '^[0-9]+(\\.[0-9]+){2}([.-][0-9A-Za-z.-]+)?$'; then
            printf 'The npm registry returned an invalid Codex version.\n' >"$update_log"
            update_status=2
          else
            "$mise_bin" install -y "codex@$target_version" >"$update_log" 2>&1
            update_status=$?
            if [ "$update_status" -eq 0 ]; then "$mise_bin" reshim >>"$update_log" 2>&1; update_status=$?; fi
          fi
        elif [ "$update_mode" = interactive ]; then
          "$shell_bin" -ic 'codex update' >"$update_log" 2>&1
          update_status=$?
        else
          "$codex_bin" update >"$update_log" 2>&1
          update_status=$?
        fi
        tail -n 12 "$update_log" 2>/dev/null || true
        rm -f "$update_log"

        interactive_after=$("$shell_bin" -ic 'codex -V 2>/dev/null' 2>/dev/null)
        active_version=$(printf '%s\n' "$interactive_after" | sed -n 's/^codex-cli //p' | tail -n 1 | tr -d '\r')
        if [ -z "$active_version" ] && [ -n "$codex_bin" ]; then
          active_version=$("$codex_bin" -V 2>/dev/null | sed -n 's/^codex-cli //p' | tail -n 1 | tr -d '\r')
        fi
        printf 'ACTIVE_VERSION:%s\n' "$active_version"
        if [ "$update_status" -eq 0 ] && [ -n "$active_version" ] &&
           { [ "$update_mode" != mise ] || [ "$active_version" = "$target_version" ]; }; then
          printf 'UPDATE:ok\nVERIFY:ok\n'
          exit 0
        fi
        printf 'UPDATE:failed:%s\nVERIFY:failed\n' "$update_status"
        exit 1
        """
    }
}

public enum CodexUpdateParser {
    public static func outcome(from result: CommandResult) -> CodexUpdateOutcome {
        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let activeVersion = value(after: "ACTIVE_VERSION:", in: lines).flatMap(normalizeVersion)

        if result.timedOut {
            return CodexUpdateOutcome(
                status: .failed,
                activeVersion: activeVersion,
                detail: "Update timed out"
            )
        }

        if isOfflineFailure(result) {
            return CodexUpdateOutcome(
                status: .offline,
                activeVersion: activeVersion,
                detail: offlineDetail(for: result)
            )
        }

        if result.exitCode == 0, lines.contains("VERIFY:ok") {
            let detail = activeVersion.map { "Codex \($0) is current" } ?? "Codex update completed"
            return CodexUpdateOutcome(status: .succeeded, activeVersion: activeVersion, detail: detail)
        }

        if lines.contains("UPDATE:missing") {
            return CodexUpdateOutcome(
                status: .failed,
                activeVersion: nil,
                detail: "Codex is not installed"
            )
        }

        if let activeVersion {
            return CodexUpdateOutcome(
                status: .failed,
                activeVersion: activeVersion,
                detail: "Update failed; still using Codex \(activeVersion)"
            )
        }

        let errorLine = result.stderr
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last(where: { !$0.isEmpty })
            ?? lines.last(where: { line in
                !line.hasPrefix("FLEETLIGHT_")
                    && !line.hasPrefix("BEFORE_VERSION:")
                    && !line.hasPrefix("UPDATE:")
                    && !line.hasPrefix("VERIFY:")
            })
        return CodexUpdateOutcome(
            status: .failed,
            activeVersion: nil,
            detail: errorLine.map { String($0.prefix(140)) } ?? "Codex update failed"
        )
    }

    private static func isOfflineFailure(_ result: CommandResult) -> Bool {
        if result.exitCode == 255 { return true }
        let message = (result.stderr + "\n" + result.stdout).lowercased()
        return message.contains("no ssh route configured")
            || message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
            || message.contains("connection closed")
    }

    private static func offlineDetail(for result: CommandResult) -> String {
        let message = (result.stderr + "\n" + result.stdout).lowercased()
        if message.contains("no ssh route configured") { return "Offline — no SSH route configured" }
        if message.contains("could not resolve hostname") { return "Offline — SSH host was not found" }
        if message.contains("connection refused") { return "Offline — SSH connection was refused" }
        if message.contains("timed out") { return "Offline — SSH timed out" }
        if message.contains("no route to host") || message.contains("network is unreachable") {
            return "Offline — network route unavailable"
        }
        return "Offline — SSH connection unavailable"
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func normalizeVersion(_ raw: String) -> String? {
        let value = raw.lowercased().hasPrefix("codex-cli ")
            ? String(raw.dropFirst("codex-cli ".count))
            : raw
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}

public enum CodexDesktopAppReleaseCheckStatus: Equatable, Sendable {
    case current
    case updateAvailable
    case missing
    case unsupported
    case offline
    case failed
}

public struct CodexDesktopAppReleaseCheckOutcome: Equatable, Sendable {
    public let status: CodexDesktopAppReleaseCheckStatus
    public let platform: CodexDesktopAppPlatform?
    public let provider: CodexDesktopAppUpdateProvider?
    public let installedVersion: String?
    public let installedBuild: String?
    public let availableVersion: String?
    public let checkedAt: Date
    public let detail: String

    public var succeeded: Bool {
        status == .current || status == .updateAvailable || status == .missing
    }

    public var updateAvailable: Bool { status == .updateAvailable }

    public init(
        status: CodexDesktopAppReleaseCheckStatus,
        platform: CodexDesktopAppPlatform? = nil,
        provider: CodexDesktopAppUpdateProvider? = nil,
        installedVersion: String? = nil,
        installedBuild: String? = nil,
        availableVersion: String? = nil,
        checkedAt: Date = Date(),
        detail: String
    ) {
        self.status = status
        self.platform = platform
        self.provider = provider
        self.installedVersion = installedVersion
        self.installedBuild = installedBuild
        self.availableVersion = availableVersion
        self.checkedAt = checkedAt
        self.detail = detail
    }
}

public enum CodexDesktopAppReleaseCheckCommandBuilder {
    public static let linuxPackageID = "chatgpt"
    public static let linuxRepositoryURL = "https://persistent.oaistatic.com/codex-app-prod/linux/deb"
    public static let linuxRepositoryKeyFingerprint = "3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4"

    public static func build(refreshMetadata: Bool = true) -> String {
        let metadataRefresh = refreshMetadata ? """
        if ! sudo -n true >/dev/null 2>&1; then
          printf 'CHECK:permission-required\nVERIFY:failed\n'
          exit 3
        fi
        check_log=$(mktemp "${TMPDIR:-/tmp}/fleetlight-chatgpt-check.XXXXXX") || {
          printf 'CHECK:staging-failed\nVERIFY:failed\n'
          exit 3
        }
        cleanup() { rm -f "$check_log"; }
        trap cleanup EXIT HUP INT TERM
        if ! sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -q -o APT::Update::Error-Mode=any update \\
          -o Dir::Etc::sourcelist="$source_file" \\
          -o Dir::Etc::sourceparts=- \\
          -o APT::Get::List-Cleanup=0 \\
          -o Acquire::Languages=none \\
          -o Acquire::Retries=2 \\
          -o Acquire::http::Timeout=15 \\
          -o Acquire::https::Timeout=15 \\
          -o DPkg::Lock::Timeout=30 >"$check_log" 2>&1; then
          tail -n 8 "$check_log" 2>/dev/null || true
          printf 'CHECK:refresh-failed\nVERIFY:failed\n'
          exit 3
        fi
        printf 'METADATA:refreshed\n'
        """ : """
        printf 'METADATA:reused\n'
        """
        let pacmanMetadataRefresh = refreshMetadata ? """
        pacman_check_db=$(mktemp -d "${TMPDIR:-/tmp}/fleetlight-chatgpt-pacman.XXXXXX") || {
          printf 'CHECK:staging-failed\nVERIFY:failed\n'
          exit 3
        }
        pacman_check_log="$pacman_check_db/check.log"
        cleanup_pacman_check() { rm -rf "$pacman_check_db"; }
        trap cleanup_pacman_check EXIT HUP INT TERM
        CHECKUPDATES_DB="$pacman_check_db/db" checkupdates --nocolor >"$pacman_check_log" 2>&1
        pacman_refresh_status=$?
        if [ "$pacman_refresh_status" -ne 0 ] && [ "$pacman_refresh_status" -ne 2 ]; then
          tail -n 8 "$pacman_check_log" 2>/dev/null || true
          printf 'CHECK:refresh-failed\nVERIFY:failed\n'
          exit 3
        fi
        pacman_db_path="$pacman_check_db/db"
        printf 'METADATA:refreshed\n'
        """ : """
        pacman_db_path=
        printf 'METADATA:reused\n'
        """

        return """
        printf 'FLEETLIGHT_CODEX_APP_RELEASE_CHECK\n'
        platform=$(uname -s 2>/dev/null)
        if [ "$platform" = Darwin ]; then
          printf 'PLATFORM:macos\nPROVIDER:macos-appcast\nCHECK:external\nVERIFY:delegated\n'
          exit 0
        fi
        if [ "$platform" != Linux ]; then
          printf 'CHECK:unsupported\nVERIFY:failed\n'
          exit 2
        fi
        printf 'PLATFORM:linux\n'

        if command -v pacman >/dev/null 2>&1 &&
           command -v vercmp >/dev/null 2>&1 &&
           pacman -Q openai-codex-desktop >/dev/null 2>&1; then
          package=openai-codex-desktop
          installed_package_version=$(pacman -Q "$package" 2>/dev/null | awk 'NF >= 2 {print $2; exit}')
          installed_version=${installed_package_version#*:}
          installed_version=${installed_version%-*}
          printf 'INSTALLED_VERSION:%s\n' "$installed_version"
          \(CodexDesktopAppLinuxPacmanInstallationPolicy.shellValidationFunction(functionName: "verify_chatgpt_pacman_installation", requirePackageIntegrity: false))
          if ! verify_chatgpt_pacman_installation "$installed_package_version" "$installed_version"; then
            printf 'CHECK:installation-invalid\nVERIFY:failed\n'
            exit 3
          fi
          printf 'PROVIDER:linux-pacman\n'
          if ! pacman -Qkk "$package" >/dev/null 2>&1; then
            printf 'INSTALLATION:modified\n'
          fi
          if ! command -v checkupdates >/dev/null 2>&1 || ! command -v fakeroot >/dev/null 2>&1; then
            printf 'CHECK:source-missing\nVERIFY:failed\n'
            exit 3
          fi
          \(pacmanMetadataRefresh)
          if [ -n "$pacman_db_path" ]; then
            candidate_package_version=$(pacman -Si --dbpath "$pacman_db_path" "$package" 2>/dev/null | awk -F: '/^Version[[:space:]]*:/ {value=$2; sub(/^[[:space:]]+/, "", value); print value; exit}')
          else
            candidate_package_version=$(pacman -Si "$package" 2>/dev/null | awk -F: '/^Version[[:space:]]*:/ {value=$2; sub(/^[[:space:]]+/, "", value); print value; exit}')
          fi
          if [ -z "$candidate_package_version" ]; then
            printf 'CHECK:candidate-missing\nVERIFY:failed\n'
            exit 3
          fi
          available_version=${candidate_package_version#*:}
          available_version=${available_version%-*}
          printf 'AVAILABLE_VERSION:%s\n' "$available_version"
          comparison=$(vercmp "$installed_package_version" "$candidate_package_version" 2>/dev/null || true)
          if [ -z "$comparison" ]; then
            printf 'CHECK:candidate-invalid\nVERIFY:failed\n'
            exit 3
          elif [ "$comparison" -lt 0 ]; then
            printf 'UPDATE_AVAILABLE:1\nCHECK:update-available\nVERIFY:ok\n'
          else
            printf 'UPDATE_AVAILABLE:0\nCHECK:current\nVERIFY:ok\n'
          fi
          exit 0
        fi

        package=chatgpt
        source_file=/etc/apt/sources.list.d/chatgpt.sources
        keyring=/usr/share/keyrings/chatgpt-archive-keyring.gpg
        expected_repo=https://persistent.oaistatic.com/codex-app-prod/linux/deb
        expected_fingerprint=3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4

        package_status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)
        if [ "$package_status" != 'install ok installed' ]; then
          printf 'CHECK:missing\nVERIFY:ok\n'
          exit 0
        fi
        installed_version=$(dpkg-query -W -f='${Version}' "$package" 2>/dev/null)
        printf 'INSTALLED_VERSION:%s\n' "$installed_version"
        \(CodexDesktopAppLinuxInstallationPolicy.shellValidationFunction(functionName: "verify_chatgpt_installation"))
        if ! verify_chatgpt_installation "$installed_version"; then
          printf 'CHECK:installation-invalid\nVERIFY:failed\n'
          exit 3
        fi

        if [ ! -r "$source_file" ] || [ ! -r "$keyring" ] || ! command -v gpg >/dev/null 2>&1; then
          printf 'CHECK:source-missing\nVERIFY:failed\n'
          exit 3
        fi
        \(CodexDesktopAppLinuxFileTrustPolicy.shellValidationFunction(functionName: "secure_root_file"))
        if ! secure_root_file "$source_file" || ! secure_root_file "$keyring"; then
          printf 'CHECK:source-invalid\nVERIFY:failed\n'
          exit 3
        fi
        \(CodexDesktopAppLinuxSourcePolicy.shellValidationAssignment(sourceVariable: "source_file", resultVariable: "source_schema"))
        source_types=$(sed -n 's/^Types:[[:space:]]*//p' "$source_file")
        source_uri=$(sed -n 's/^URIs:[[:space:]]*//p' "$source_file")
        source_suites=$(sed -n 's/^Suites:[[:space:]]*//p' "$source_file")
        source_components=$(sed -n 's/^Components:[[:space:]]*//p' "$source_file")
        source_architectures=$(sed -n 's/^Architectures:[[:space:]]*//p' "$source_file")
        source_keyring=$(sed -n 's/^Signed-By:[[:space:]]*//p' "$source_file")
        primary_fingerprints=$(gpg --batch --no-default-keyring --keyring "$keyring" --with-colons --fingerprint 2>/dev/null | awk -F: '$1 == "pub" { primary = 1; next } $1 == "sub" { primary = 0; next } $1 == "fpr" && primary { print $10; primary = 0 }')
        if [ "$source_schema" != valid ] ||
           [ "$source_types" != deb ] ||
           [ "$source_uri" != "$expected_repo" ] ||
           [ "$source_suites" != stable ] ||
           [ "$source_components" != main ] ||
           [ "$source_architectures" != amd64 ] ||
           [ "$source_keyring" != "$keyring" ] ||
           [ "$primary_fingerprints" != "$expected_fingerprint" ]; then
          printf 'CHECK:source-invalid\nVERIFY:failed\n'
          exit 3
        fi
        printf 'PROVIDER:linux-apt\n'
        \(metadataRefresh)

        available_version=$(apt-cache \
          -o Dir::Etc::sourcelist="$source_file" \
          -o Dir::Etc::sourceparts=- \
          policy "$package" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')
        if [ -z "$available_version" ] || [ "$available_version" = '(none)' ]; then
          printf 'CHECK:candidate-missing\nVERIFY:failed\n'
          exit 3
        fi
        printf 'AVAILABLE_VERSION:%s\n' "$available_version"
        if dpkg --compare-versions "$installed_version" lt "$available_version"; then
          printf 'UPDATE_AVAILABLE:1\nCHECK:update-available\nVERIFY:ok\n'
        else
          printf 'UPDATE_AVAILABLE:0\nCHECK:current\nVERIFY:ok\n'
        fi
        """
    }
}

public enum CodexDesktopAppReleaseCheckParser {
    public static func outcome(
        from result: CommandResult,
        checkedAt: Date = Date()
    ) -> CodexDesktopAppReleaseCheckOutcome {
        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let platform = value(after: "PLATFORM:", in: lines).flatMap(CodexDesktopAppPlatform.init(rawValue:))
        let provider = value(after: "PROVIDER:", in: lines).flatMap(CodexDesktopAppUpdateProvider.init(rawValue:))
        let installedVersion = value(after: "INSTALLED_VERSION:", in: lines)
        let installedBuild = value(after: "INSTALLED_BUILD:", in: lines)
        let availableVersion = value(after: "AVAILABLE_VERSION:", in: lines)

        func make(
            _ status: CodexDesktopAppReleaseCheckStatus,
            _ platform: CodexDesktopAppPlatform?,
            _ provider: CodexDesktopAppUpdateProvider?,
            _ installedVersion: String?,
            _ installedBuild: String?,
            _ availableVersion: String?,
            _ detail: String
        ) -> CodexDesktopAppReleaseCheckOutcome {
            CodexDesktopAppReleaseCheckOutcome(
                status: status,
                platform: platform,
                provider: provider,
                installedVersion: installedVersion,
                installedBuild: installedBuild,
                availableVersion: availableVersion,
                checkedAt: checkedAt,
                detail: detail
            )
        }

        if result.timedOut {
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "Desktop app update check timed out")
        }
        if isOfflineFailure(result) {
            return make(.offline, platform, provider, installedVersion, installedBuild, availableVersion, "Offline — SSH connection unavailable")
        }
        guard lines.first == "FLEETLIGHT_CODEX_APP_RELEASE_CHECK" else {
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "Desktop app check returned no verification marker")
        }
        if result.exitCode == 0, lines.contains("CHECK:external"), lines.contains("VERIFY:delegated") {
            return make(.unsupported, platform, provider, installedVersion, installedBuild, availableVersion, "macOS release checks use the signed appcast")
        }
        if result.exitCode == 0, lines.contains("CHECK:missing"), lines.contains("VERIFY:ok") {
            return make(.missing, platform, provider, nil, nil, availableVersion, "ChatGPT desktop app is not installed")
        }
        if result.exitCode == 0, lines.contains("CHECK:update-available"), lines.contains("VERIFY:ok") {
            var detail = availableVersion.map { "ChatGPT desktop app \($0) is available" } ?? "ChatGPT desktop app update available"
            if lines.contains("INSTALLATION:modified") {
                detail += " · local package changes detected; updates require review"
            }
            return make(.updateAvailable, platform, provider, installedVersion, installedBuild, availableVersion, detail)
        }
        if result.exitCode == 0, lines.contains("CHECK:current"), lines.contains("VERIFY:ok") {
            var detail = installedVersion.map { "ChatGPT desktop app \($0) is current" } ?? "ChatGPT desktop app is current"
            if lines.contains("INSTALLATION:modified") {
                detail += " · local package changes detected; updates require review"
            }
            return make(.current, platform, provider, installedVersion, installedBuild, availableVersion, detail)
        }
        if lines.contains("CHECK:unsupported") {
            return make(.unsupported, platform, provider, installedVersion, installedBuild, availableVersion, "Desktop app updates are unsupported on this platform")
        }
        if lines.contains("CHECK:permission-required") {
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "Passwordless sudo is required to check the ChatGPT package source")
        }
        if lines.contains("CHECK:installation-invalid") {
            return make(.failed, platform, nil, installedVersion, installedBuild, availableVersion, "The installed ChatGPT package failed executable, official prod metadata, or package-integrity verification")
        }
        if lines.contains("CHECK:source-missing") {
            let detail = provider == .linuxPacman
                ? "pacman-contrib is required to safely refresh the ChatGPT package candidate"
                : "The official ChatGPT APT source or signing key is missing"
            return make(.failed, platform, provider == .linuxPacman ? provider : nil, installedVersion, installedBuild, availableVersion, detail)
        }
        if lines.contains("CHECK:source-invalid") {
            return make(.failed, platform, nil, installedVersion, installedBuild, availableVersion, "The ChatGPT APT source or signing key does not match the official provider")
        }
        if lines.contains("CHECK:refresh-failed") {
            let source = provider == .linuxPacman ? "configured pacman repositories" : "official ChatGPT APT repository"
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "Could not refresh the \(source)")
        }
        if lines.contains("CHECK:candidate-missing") {
            let source = provider == .linuxPacman ? "configured pacman repository" : "official ChatGPT APT repository"
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "The \(source) returned no ChatGPT candidate version")
        }
        if lines.contains("CHECK:candidate-invalid") {
            return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "The ChatGPT package candidate could not be compared safely")
        }
        return make(.failed, platform, provider, installedVersion, installedBuild, availableVersion, "Desktop app update check did not complete")
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func isOfflineFailure(_ result: CommandResult) -> Bool {
        if result.exitCode == 255 { return true }
        let message = (result.stderr + "\n" + result.stdout).lowercased()
        return message.contains("no ssh route configured")
            || message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
            || message.contains("connection closed")
    }
}


public enum CodexDesktopAppUpdateStatus: Equatable, Sendable {
    case current
    case updated
    case offline
    case failed
}

public struct CodexDesktopAppUpdateOutcome: Equatable, Sendable {
    public let status: CodexDesktopAppUpdateStatus
    public let activeVersion: String?
    public let activeBuild: String?
    public let detail: String
    public let platform: CodexDesktopAppPlatform?
    public let provider: CodexDesktopAppUpdateProvider?
    public let availableVersion: String?

    public var succeeded: Bool { status == .current || status == .updated }

    public init(
        status: CodexDesktopAppUpdateStatus,
        activeVersion: String?,
        activeBuild: String?,
        detail: String,
        platform: CodexDesktopAppPlatform? = nil,
        provider: CodexDesktopAppUpdateProvider? = nil,
        availableVersion: String? = nil
    ) {
        self.status = status
        self.activeVersion = activeVersion
        self.activeBuild = activeBuild
        self.detail = detail
        self.platform = platform
        self.provider = provider
        self.availableVersion = availableVersion
    }
}

public enum CodexDesktopAppUpdateCommandBuilder {
    public static func build() -> String {
        """
        printf 'FLEETLIGHT_CODEX_APP_UPDATE\n'
        platform=$(uname -s 2>/dev/null)
        if [ "$platform" = Linux ]; then
          printf 'PLATFORM:linux\n'
          if command -v pacman >/dev/null 2>&1 &&
             command -v vercmp >/dev/null 2>&1 &&
             pacman -Q openai-codex-desktop >/dev/null 2>&1; then
            package=openai-codex-desktop
            before_package_version=$(pacman -Q "$package" 2>/dev/null | awk 'NF >= 2 {print $2; exit}')
            before_version=${before_package_version#*:}
            before_version=${before_version%-*}
            printf 'BEFORE_VERSION:%s\n' "$before_version"
            \(CodexDesktopAppLinuxPacmanInstallationPolicy.shellValidationFunction(functionName: "verify_chatgpt_pacman_installation"))
            if ! verify_chatgpt_pacman_installation "$before_package_version" "$before_version"; then
              printf 'UPDATE:installation-invalid\nVERIFY:failed\n'
              exit 3
            fi
            printf 'PROVIDER:linux-pacman\nSYSTEM_UPGRADE:1\n'
            if ! command -v checkupdates >/dev/null 2>&1 || ! command -v fakeroot >/dev/null 2>&1; then
              printf 'UPDATE:source-missing\nVERIFY:failed\n'
              exit 3
            fi
            pacman_work=$(mktemp -d "${TMPDIR:-/tmp}/fleetlight-chatgpt-pacman-update.XXXXXX") || {
              printf 'UPDATE:staging-failed\nVERIFY:failed\n'
              exit 3
            }
            pacman_check_log="$pacman_work/check.log"
            update_log="$pacman_work/update.log"
            cleanup_pacman_update() { rm -rf "$pacman_work"; }
            trap cleanup_pacman_update EXIT HUP INT TERM
            CHECKUPDATES_DB="$pacman_work/db" checkupdates --nocolor >"$pacman_check_log" 2>&1
            pacman_refresh_status=$?
            if [ "$pacman_refresh_status" -ne 0 ] && [ "$pacman_refresh_status" -ne 2 ]; then
              tail -n 10 "$pacman_check_log" 2>/dev/null || true
              printf 'UPDATE:refresh-failed\nVERIFY:failed\n'
              exit 3
            fi
            target_package_version=$(pacman -Si --dbpath "$pacman_work/db" "$package" 2>/dev/null | awk -F: '/^Version[[:space:]]*:/ {value=$2; sub(/^[[:space:]]+/, "", value); print value; exit}')
            if [ -z "$target_package_version" ]; then
              printf 'UPDATE:candidate-missing\nVERIFY:failed\n'
              exit 3
            fi
            target_version=${target_package_version#*:}
            target_version=${target_version%-*}
            printf 'TARGET_VERSION:%s\nAVAILABLE_VERSION:%s\n' "$target_version" "$target_version"
            comparison=$(vercmp "$before_package_version" "$target_package_version" 2>/dev/null || true)
            if [ -z "$comparison" ]; then
              printf 'UPDATE:candidate-invalid\nVERIFY:failed\n'
              exit 3
            elif [ "$comparison" -ge 0 ]; then
              printf 'AFTER_VERSION:%s\nRELAUNCH:not-needed\nUPDATE:current\nVERIFY:current\n' "$before_version"
              exit 0
            fi
            if ! sudo -n true >/dev/null 2>&1; then
              printf 'UPDATE:permission-required\nVERIFY:failed\n'
              exit 3
            fi

            main_pattern='^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)'
            was_running=0
            if pgrep -f "$main_pattern" >/dev/null 2>&1; then was_running=1; fi
            run_privileged() { sudo -n "$@"; }
            status=0
            \(OmarchyCommands.install)
            if [ "$status" -ne 0 ]; then
              printf 'UPDATE:install-failed\nVERIFY:failed\n'
              exit 3
            fi
            after_package_version=$(pacman -Q "$package" 2>/dev/null | awk 'NF >= 2 {print $2; exit}')
            after_version=${after_package_version#*:}
            after_version=${after_version%-*}
            installed_comparison=$(vercmp "$after_package_version" "$target_package_version" 2>/dev/null || true)
            if [ -z "$installed_comparison" ] || [ "$installed_comparison" -lt 0 ] ||
               ! verify_chatgpt_pacman_installation "$after_package_version" "$after_version"; then
              printf 'AFTER_VERSION:%s\nUPDATE:post-install-invalid\nVERIFY:failed\n' "$after_version"
              exit 3
            fi

            relaunch=not-needed
            if [ "$was_running" -eq 1 ]; then
              relaunch=failed
              main_pids=$(pgrep -f "$main_pattern" 2>/dev/null || true)
              if [ -n "$main_pids" ]; then kill -TERM $main_pids >/dev/null 2>&1 || true; fi
              stop_attempt=0
              while pgrep -f "$main_pattern" >/dev/null 2>&1 && [ "$stop_attempt" -lt 20 ]; do
                sleep 1
                stop_attempt=$((stop_attempt + 1))
              done
              if ! pgrep -f "$main_pattern" >/dev/null 2>&1 &&
                 command -v systemd-run >/dev/null 2>&1 &&
                 systemctl --user show-environment 2>/dev/null | grep -Eq '^(DISPLAY|WAYLAND_DISPLAY)='; then
                launch_unit=fleetlight-chatgpt-$(date +%s)-$$
                if systemd-run --user --collect --no-block --unit="$launch_unit" /usr/bin/chatgpt >/dev/null 2>&1; then
                  launch_attempt=0
                  while [ "$launch_attempt" -lt 15 ]; do
                    if pgrep -f "$main_pattern" >/dev/null 2>&1; then relaunch=ok; break; fi
                    sleep 1
                    launch_attempt=$((launch_attempt + 1))
                  done
                fi
              fi
            fi
            printf 'AFTER_VERSION:%s\nRELAUNCH:%s\nUPDATE:ok\nVERIFY:updated\n' "$after_version" "$relaunch"
            exit 0
          fi

          package=chatgpt
          source_file=/etc/apt/sources.list.d/chatgpt.sources
          keyring=/usr/share/keyrings/chatgpt-archive-keyring.gpg
          expected_repo=https://persistent.oaistatic.com/codex-app-prod/linux/deb
          expected_fingerprint=3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4

          package_status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)
          if [ "$package_status" != 'install ok installed' ]; then
            printf 'UPDATE:missing\nVERIFY:failed\n'
            exit 2
          fi
          before_version=$(dpkg-query -W -f='${Version}' "$package" 2>/dev/null)
          printf 'BEFORE_VERSION:%s\n' "$before_version"
          \(CodexDesktopAppLinuxInstallationPolicy.shellValidationFunction(functionName: "verify_chatgpt_installation"))

          if [ ! -r "$source_file" ] || [ ! -r "$keyring" ] || ! command -v gpg >/dev/null 2>&1; then
            printf 'UPDATE:source-missing\nVERIFY:failed\n'
            exit 3
          fi
          \(CodexDesktopAppLinuxFileTrustPolicy.shellValidationFunction(functionName: "secure_root_file"))
          if ! secure_root_file "$source_file" || ! secure_root_file "$keyring"; then
            printf 'UPDATE:source-invalid\nVERIFY:failed\n'
            exit 3
          fi
          \(CodexDesktopAppLinuxSourcePolicy.shellValidationAssignment(sourceVariable: "source_file", resultVariable: "source_schema"))
          source_types=$(sed -n 's/^Types:[[:space:]]*//p' "$source_file")
          source_uri=$(sed -n 's/^URIs:[[:space:]]*//p' "$source_file")
          source_suites=$(sed -n 's/^Suites:[[:space:]]*//p' "$source_file")
          source_components=$(sed -n 's/^Components:[[:space:]]*//p' "$source_file")
          source_architectures=$(sed -n 's/^Architectures:[[:space:]]*//p' "$source_file")
          source_keyring=$(sed -n 's/^Signed-By:[[:space:]]*//p' "$source_file")
          primary_fingerprints=$(gpg --batch --no-default-keyring --keyring "$keyring" --with-colons --fingerprint 2>/dev/null | awk -F: '$1 == "pub" { primary = 1; next } $1 == "sub" { primary = 0; next } $1 == "fpr" && primary { print $10; primary = 0 }')
          if [ "$source_schema" != valid ] ||
             [ "$source_types" != deb ] ||
             [ "$source_uri" != "$expected_repo" ] ||
             [ "$source_suites" != stable ] ||
             [ "$source_components" != main ] ||
             [ "$source_architectures" != amd64 ] ||
             [ "$source_keyring" != "$keyring" ] ||
             [ "$primary_fingerprints" != "$expected_fingerprint" ]; then
            printf 'UPDATE:source-invalid\nVERIFY:failed\n'
            exit 3
          fi
          printf 'PROVIDER:linux-apt\n'
          if ! sudo -n true >/dev/null 2>&1; then
            printf 'UPDATE:permission-required\nVERIFY:failed\n'
            exit 3
          fi

          update_log=$(mktemp "${TMPDIR:-/tmp}/fleetlight-chatgpt-update.XXXXXX") || {
            printf 'UPDATE:staging-failed\nVERIFY:failed\n'
            exit 3
          }
          cleanup_linux_update() { rm -f "$update_log"; }
          trap cleanup_linux_update EXIT HUP INT TERM
          if ! sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -q -o APT::Update::Error-Mode=any update \
            -o Dir::Etc::sourcelist="$source_file" \
            -o Dir::Etc::sourceparts=- \
            -o APT::Get::List-Cleanup=0 \
            -o Acquire::Languages=none \
            -o Acquire::Retries=2 \
            -o Acquire::http::Timeout=15 \
            -o Acquire::https::Timeout=15 \
            -o DPkg::Lock::Timeout=30 >"$update_log" 2>&1; then
            tail -n 10 "$update_log" 2>/dev/null || true
            printf 'UPDATE:refresh-failed\nVERIFY:failed\n'
            exit 3
          fi

          target_version=$(apt-cache \
            -o Dir::Etc::sourcelist="$source_file" \
            -o Dir::Etc::sourceparts=- \
            policy "$package" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')
          if [ -z "$target_version" ] || [ "$target_version" = '(none)' ]; then
            printf 'UPDATE:candidate-missing\nVERIFY:failed\n'
            exit 3
          fi
          printf 'TARGET_VERSION:%s\nAVAILABLE_VERSION:%s\n' "$target_version" "$target_version"
          if ! dpkg --compare-versions "$before_version" lt "$target_version"; then
            if ! verify_chatgpt_installation "$before_version"; then
              printf 'AFTER_VERSION:%s\nRELAUNCH:not-needed\nUPDATE:installation-invalid\nVERIFY:failed\n' "$before_version"
              exit 3
            fi
            printf 'AFTER_VERSION:%s\nRELAUNCH:not-needed\nUPDATE:current\nVERIFY:current\n' "$before_version"
            exit 0
          fi

          was_running=0
          if pgrep -f '^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)' >/dev/null 2>&1; then was_running=1; fi
          if ! sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -y \
            --only-upgrade \
            --no-install-recommends \
            -o Dir::Etc::sourcelist="$source_file" \
            -o Dir::Etc::sourceparts=- \
            -o APT::Get::List-Cleanup=0 \
            -o Acquire::Languages=none \
            -o DPkg::Lock::Timeout=60 \
            install "$package=$target_version" >"$update_log" 2>&1; then
            tail -n 12 "$update_log" 2>/dev/null || true
            printf 'UPDATE:install-failed\nVERIFY:failed\n'
            exit 3
          fi

          after_version=$(dpkg-query -W -f='${Version}' "$package" 2>/dev/null || true)
          if [ "$after_version" != "$target_version" ] ||
             ! verify_chatgpt_installation "$target_version"; then
            printf 'AFTER_VERSION:%s\nUPDATE:post-install-invalid\nVERIFY:failed\n' "$after_version"
            exit 3
          fi

          relaunch=not-needed
          if [ "$was_running" -eq 1 ]; then
            relaunch=failed
            main_pids=$(pgrep -f '^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)' 2>/dev/null || true)
            if [ -n "$main_pids" ]; then kill -TERM $main_pids >/dev/null 2>&1 || true; fi
            stop_attempt=0
            while pgrep -f '^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)' >/dev/null 2>&1 && [ "$stop_attempt" -lt 20 ]; do
              sleep 1
              stop_attempt=$((stop_attempt + 1))
            done
            if ! pgrep -f '^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)' >/dev/null 2>&1 &&
               command -v systemd-run >/dev/null 2>&1 &&
               systemctl --user show-environment 2>/dev/null | grep -Eq '^(DISPLAY|WAYLAND_DISPLAY)='; then
              launch_unit=fleetlight-chatgpt-$(date +%s)-$$
              if systemd-run --user --collect --no-block --unit="$launch_unit" /usr/bin/chatgpt >/dev/null 2>&1; then
                launch_attempt=0
                while [ "$launch_attempt" -lt 15 ]; do
                  if pgrep -f '^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)' >/dev/null 2>&1; then
                    relaunch=ok
                    break
                  fi
                  sleep 1
                  launch_attempt=$((launch_attempt + 1))
                done
              fi
            fi
          fi
          printf 'AFTER_VERSION:%s\nRELAUNCH:%s\nUPDATE:ok\nVERIFY:updated\n' "$after_version" "$relaunch"
          exit 0
        fi
        if [ "$platform" != Darwin ]; then
          printf 'UPDATE:unsupported\nVERIFY:failed\n'
          exit 2
        fi
        printf 'PLATFORM:macos\nPROVIDER:macos-appcast\n'

        app=/Applications/ChatGPT.app
        plist="$app/Contents/Info.plist"
        if [ ! -r "$plist" ]; then
          printf 'UPDATE:missing\nVERIFY:failed\n'
          exit 2
        fi
        bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)
        if [ "$bundle_id" != com.openai.codex ]; then
          printf 'UPDATE:wrong-app\nVERIFY:failed\n'
          exit 2
        fi

        read_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null; }
        read_build() { /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$1/Contents/Info.plist" 2>/dev/null; }
        before_version=$(read_version "$app")
        before_build=$(read_build "$app")
        printf 'BEFORE_VERSION:%s\nBEFORE_BUILD:%s\n' "$before_version" "$before_build"

        feed=https://persistent.oaistatic.com/codex-app-prod/appcast.xml
        work=$(/usr/bin/mktemp -d /tmp/fleetlight-codex-update.XXXXXX) || {
          printf 'UPDATE:staging-failed\nVERIFY:failed\n'
          exit 3
        }
        archive="$work/ChatGPT.zip"
        staged="$work/ChatGPT.app"
        feed_file="$work/appcast.xml"
        cleanup() { /bin/rm -rf "$work"; }
        trap cleanup EXIT HUP INT TERM

        if ! /usr/bin/curl -fsSL --connect-timeout 15 --max-time 60 --retry 2 "$feed" -o "$feed_file"; then
          printf 'UPDATE:feed-failed\nVERIFY:failed\n'
          exit 3
        fi

        target_version=$(/usr/bin/xmllint --xpath 'string((//*[local-name()="item"])[1]/*[local-name()="shortVersionString"])' "$feed_file" 2>/dev/null)
        target_build=$(/usr/bin/xmllint --xpath 'string((//*[local-name()="item"])[1]/*[local-name()="version"])' "$feed_file" 2>/dev/null)
        target_url=$(/usr/bin/xmllint --xpath 'string((//*[local-name()="item"])[1]/*[local-name()="enclosure" and not(ancestor::*[local-name()="deltas"])][1]/@url)' "$feed_file" 2>/dev/null)
        case "$target_version:$target_build" in
          *[!0-9.:]*|:*|*:) printf 'UPDATE:feed-invalid\nVERIFY:failed\n'; exit 3 ;;
        esac
        case "$target_url" in
          https://persistent.oaistatic.com/codex-app-prod/ChatGPT-darwin-arm64-*.zip) ;;
          *) printf 'UPDATE:feed-invalid\nVERIFY:failed\n'; exit 3 ;;
        esac
        printf 'TARGET_VERSION:%s\nTARGET_BUILD:%s\n' "$target_version" "$target_build"

        if [ "$before_build" = "$target_build" ] && [ "$before_version" = "$target_version" ]; then
          printf 'AFTER_VERSION:%s\nAFTER_BUILD:%s\nUPDATE:current\nVERIFY:current\n' "$before_version" "$before_build"
          exit 0
        fi
        case "$before_build:$target_build" in
          *[!0-9:]*|:*|*:) printf 'UPDATE:feed-invalid\nVERIFY:failed\n'; exit 3 ;;
        esac
        if [ "$before_build" -gt "$target_build" ]; then
          printf 'AFTER_VERSION:%s\nAFTER_BUILD:%s\nUPDATE:current\nVERIFY:current\n' "$before_version" "$before_build"
          exit 0
        fi

        if ! /usr/bin/curl -fL --connect-timeout 15 --retry 3 --retry-delay 2 "$target_url" -o "$archive"; then
          printf 'UPDATE:download-failed\nVERIFY:failed\n'
          exit 3
        fi
        if ! /usr/bin/ditto -x -k "$archive" "$work" || [ ! -d "$staged" ]; then
          printf 'UPDATE:archive-invalid\nVERIFY:failed\n'
          exit 3
        fi
        staged_plist="$staged/Contents/Info.plist"
        staged_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$staged_plist" 2>/dev/null)
        staged_version=$(read_version "$staged")
        staged_build=$(read_build "$staged")
        staged_team=$(/usr/bin/codesign -dv --verbose=4 "$staged" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')
        if [ "$staged_id" != com.openai.codex ] || [ "$staged_version" != "$target_version" ] || [ "$staged_build" != "$target_build" ] || [ "$staged_team" != 2DC432GLL2 ] || ! /usr/bin/codesign --verify --deep --strict "$staged" >/dev/null 2>&1; then
          printf 'UPDATE:signature-invalid\nVERIFY:failed\n'
          exit 3
        fi

        /usr/bin/pkill -TERM -x ChatGPT >/dev/null 2>&1 || true
        stop_attempt=0
        while /usr/bin/pgrep -x ChatGPT >/dev/null 2>&1 && [ "$stop_attempt" -lt 20 ]; do
          sleep 1
          stop_attempt=$((stop_attempt + 1))
        done
        if /usr/bin/pgrep -x ChatGPT >/dev/null 2>&1; then
          printf 'UPDATE:app-busy\nVERIFY:failed\n'
          exit 3
        fi

        backup=/Applications/.Fleetlight-ChatGPT-backup.$$
        restore_previous_app() {
          /bin/rm -rf "$app"
          /bin/mv "$backup" "$app" >/dev/null 2>&1
        }
        if ! /bin/mv "$app" "$backup"; then
          printf 'UPDATE:backup-failed\nVERIFY:failed\n'
          exit 3
        fi
        # The staged app and /Applications live on the macOS data volume, so
        # moving the verified bundle makes the replacement nearly instant.
        # This avoids a long partial-copy window for large Electron releases.
        if ! /bin/mv "$staged" "$app"; then
          if restore_previous_app; then
            printf 'UPDATE:replace-failed\nVERIFY:failed\n'
          else
            printf 'UPDATE:rollback-failed\nVERIFY:failed\n'
          fi
          exit 3
        fi
        after_version=$(read_version "$app")
        after_build=$(read_build "$app")
        after_team=$(/usr/bin/codesign -dv --verbose=4 "$app" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')
        if [ "$after_version" != "$target_version" ] || [ "$after_build" != "$target_build" ] || [ "$after_team" != 2DC432GLL2 ] || ! /usr/bin/codesign --verify --deep --strict "$app" >/dev/null 2>&1; then
          if restore_previous_app; then
            printf 'UPDATE:post-install-invalid\nVERIFY:failed\n'
          else
            printf 'UPDATE:rollback-failed\nVERIFY:failed\n'
          fi
          exit 3
        fi
        /bin/rm -rf "$backup"
        relaunch_ok=0
        launch_attempt=1
        while [ "$launch_attempt" -le 3 ] && [ "$relaunch_ok" -eq 0 ]; do
          case "$launch_attempt" in
            1) /usr/bin/open -gj "$app" >/dev/null 2>&1 || true ;;
            2) /bin/launchctl asuser "$(id -u)" /usr/bin/open -gj "$app" >/dev/null 2>&1 || true ;;
            3) /usr/bin/open -gj -b com.openai.codex >/dev/null 2>&1 || true ;;
          esac
          launch_wait=0
          while [ "$launch_wait" -lt 10 ]; do
            if /usr/bin/pgrep -x ChatGPT >/dev/null 2>&1; then
              relaunch_ok=1
              break
            fi
            sleep 1
            launch_wait=$((launch_wait + 1))
          done
          launch_attempt=$((launch_attempt + 1))
        done
        if [ "$relaunch_ok" -eq 1 ]; then
          relaunch=ok
        else
          relaunch=failed
        fi
        printf 'AFTER_VERSION:%s\nAFTER_BUILD:%s\nRELAUNCH:%s\nUPDATE:ok\nVERIFY:updated\n' "$after_version" "$after_build" "$relaunch"
        """
    }
}

public enum CodexDesktopAppUpdateParser {
    public static func outcome(from result: CommandResult) -> CodexDesktopAppUpdateOutcome {
        let lines = result.stdout
            .split(whereSeparator: \Character.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let activeVersion = value(after: "AFTER_VERSION:", in: lines)
            ?? value(after: "BEFORE_VERSION:", in: lines)
        let activeBuild = value(after: "AFTER_BUILD:", in: lines)
            ?? value(after: "BEFORE_BUILD:", in: lines)
        let platform = value(after: "PLATFORM:", in: lines).flatMap(CodexDesktopAppPlatform.init(rawValue:))
        let provider = value(after: "PROVIDER:", in: lines).flatMap(CodexDesktopAppUpdateProvider.init(rawValue:))
        let availableVersion = value(after: "AVAILABLE_VERSION:", in: lines)
            ?? value(after: "TARGET_VERSION:", in: lines)

        if result.timedOut {
            return outcome(.failed, activeVersion, activeBuild, "Desktop app update timed out", platform, provider, availableVersion)
        }
        if isOfflineFailure(result) {
            return outcome(.offline, activeVersion, activeBuild, "Offline — SSH connection unavailable", platform, provider, availableVersion)
        }
        guard lines.first == "FLEETLIGHT_CODEX_APP_UPDATE" else {
            return outcome(.failed, activeVersion, activeBuild, "Desktop app update returned no verification marker", platform, provider, availableVersion)
        }
        if result.exitCode == 0, lines.contains("VERIFY:updated") {
            let prefix = platform == .linux ? "Updated ChatGPT desktop app to" : "Updated Codex app to"
            var detail = versionDetail(prefix: prefix, version: activeVersion, build: activeBuild)
            if provider == .linuxPacman, lines.contains("SYSTEM_UPGRADE:1") {
                detail += lines.contains("SYSTEM_UPDATER:omarchy")
                    ? " · Omarchy system update completed"
                    : " · full pacman system upgrade completed"
            }
            if lines.contains("RELAUNCH:failed") {
                return outcome(
                    .failed,
                    activeVersion,
                    activeBuild,
                    detail + " · installed, but the app did not reopen",
                    platform,
                    provider,
                    availableVersion
                )
            }
            return outcome(.updated, activeVersion, activeBuild, detail, platform, provider, availableVersion)
        }
        if result.exitCode == 0, lines.contains("VERIFY:current") {
            let prefix = platform == .linux ? "ChatGPT desktop app is current at" : "Codex app is current at"
            return outcome(.current, activeVersion, activeBuild, versionDetail(prefix: prefix, version: activeVersion, build: activeBuild), platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:missing") {
            return outcome(.failed, nil, nil, "ChatGPT desktop app is not installed", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:unsupported") {
            return outcome(.failed, nil, nil, "Desktop app updates are unsupported on this platform", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:permission-required") {
            return outcome(.failed, activeVersion, activeBuild, "Passwordless sudo is required to update ChatGPT", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:installation-invalid") {
            return outcome(.failed, activeVersion, activeBuild, "The installed ChatGPT package is current by version but failed executable, official prod metadata, or package-integrity verification", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:source-missing") {
            let detail = provider == .linuxPacman
                ? "pacman-contrib is required to safely update ChatGPT"
                : "The official ChatGPT APT source or signing key is missing"
            return outcome(.failed, activeVersion, activeBuild, detail, platform, provider == .linuxPacman ? provider : nil, availableVersion)
        }
        if lines.contains("UPDATE:source-invalid") {
            return outcome(.failed, activeVersion, activeBuild, "The ChatGPT APT source or signing key does not match the official provider", platform, nil, availableVersion)
        }
        if lines.contains("UPDATE:refresh-failed") {
            let source = provider == .linuxPacman ? "configured pacman repositories" : "official ChatGPT APT repository"
            return outcome(.failed, activeVersion, activeBuild, "Could not refresh the \(source)", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:candidate-missing") {
            let source = provider == .linuxPacman ? "configured pacman repository" : "official ChatGPT APT repository"
            return outcome(.failed, activeVersion, activeBuild, "The \(source) returned no ChatGPT candidate version", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:candidate-invalid") {
            return outcome(.failed, activeVersion, activeBuild, "The ChatGPT package candidate could not be compared safely", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:install-failed") {
            let detail: String
            if lines.contains("ERROR_KIND:omarchy-missing") {
                detail = "Omarchy is installed but its native updater is missing"
            } else if lines.contains("ERROR_KIND:package-manager-busy") {
                detail = "Another Omarchy update is running. Check again when it finishes."
            } else if lines.contains("SYSTEM_UPDATER:omarchy") {
                detail = "The Omarchy update failed before Fleetlight could verify ChatGPT"
            } else if provider == .linuxPacman {
                detail = "The pacman system upgrade failed before Fleetlight could verify ChatGPT"
            } else {
                detail = "The ChatGPT package update failed; the installed version was preserved"
            }
            return outcome(.failed, activeVersion, activeBuild, detail, platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:feed-failed") {
            return outcome(.failed, activeVersion, activeBuild, "Could not check the official Codex app update feed", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:download-failed") {
            return outcome(.failed, activeVersion, activeBuild, "Could not download the Codex app update", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:signature-invalid") || lines.contains("UPDATE:archive-invalid") || lines.contains("UPDATE:feed-invalid") {
            return outcome(.failed, activeVersion, activeBuild, "The Codex app update could not be verified", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:app-busy") {
            return outcome(.failed, activeVersion, activeBuild, "Close Codex and try the update again", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:backup-failed") {
            return outcome(.failed, activeVersion, activeBuild, "Could not prepare the Codex app for replacement; the installed version was left unchanged", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:replace-failed") {
            return outcome(.failed, activeVersion, activeBuild, "The Codex app update could not be installed; the previous version was preserved", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:post-install-invalid") {
            let detail = platform == .linux
                ? "The installed ChatGPT package did not pass post-update verification"
                : "The installed Codex app did not pass verification; the previous version was restored"
            return outcome(.failed, activeVersion, activeBuild, detail, platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:rollback-failed") {
            return outcome(.failed, activeVersion, activeBuild, "The Codex app update and automatic rollback both failed; reinstall Codex manually", platform, provider, availableVersion)
        }
        if lines.contains("UPDATE:staging-failed") {
            return outcome(.failed, activeVersion, activeBuild, "Could not create a secure staging area for the desktop app update", platform, provider, availableVersion)
        }

        let error = value(after: "ERROR:", in: lines)
        return outcome(.failed, activeVersion, activeBuild, error.map { String($0.prefix(160)) } ?? "Desktop app update did not complete", platform, provider, availableVersion)
    }

    private static func outcome(
        _ status: CodexDesktopAppUpdateStatus,
        _ version: String?,
        _ build: String?,
        _ detail: String,
        _ platform: CodexDesktopAppPlatform?,
        _ provider: CodexDesktopAppUpdateProvider?,
        _ availableVersion: String?
    ) -> CodexDesktopAppUpdateOutcome {
        CodexDesktopAppUpdateOutcome(
            status: status,
            activeVersion: version,
            activeBuild: build,
            detail: detail,
            platform: platform,
            provider: provider,
            availableVersion: availableVersion
        )
    }

    private static func versionDetail(prefix: String, version: String?, build: String?) -> String {
        guard let version else { return prefix }
        return build.map { "\(prefix) \(version) (build \($0))" } ?? "\(prefix) \(version)"
    }

    private static func value(after prefix: String, in lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func isOfflineFailure(_ result: CommandResult) -> Bool {
        if result.exitCode == 255 { return true }
        let message = (result.stderr + "\n" + result.stdout).lowercased()
        return message.contains("no ssh route configured")
            || message.contains("connection refused")
            || message.contains("connection timed out")
            || message.contains("operation timed out")
            || message.contains("no route to host")
            || message.contains("could not resolve hostname")
            || message.contains("network is unreachable")
    }
}

public enum FleetReportBuilder {
    public static func build(
        hosts: [FleetHost],
        snapshots: [String: HostSnapshot],
        thresholds: PerformanceThresholds = .default,
        generatedAt: Date = Date(),
        observerName: String = FleetObserver.currentDisplayName,
        appVersion: String = FleetlightVersion.currentDisplayLabel
    ) -> String {
        var lines = [
            "Fleetlight full diagnosis — \(generatedAt.formatted(date: .abbreviated, time: .standard))",
            "Observer: \(observerName) · Fleetlight \(appVersion)",
        ]

        for host in hosts {
            let snapshot = snapshots[host.id] ?? HostSnapshot()
            let connectionLabel = switch FleetConnectionClassifier.status(for: snapshot) {
            case .pending: snapshot.state.rawValue.capitalized
            case .online: "Online"
            case .accessIssue: "Access issue"
            case .offline: "Offline"
            }
            var facts = [connectionLabel]
            if let os = snapshot.operatingSystem { facts.append(os) }
            if let codexVersion = snapshot.codexVersion { facts.append("Codex \(codexVersion)") }
            if let appVersion = snapshot.codexDesktopAppVersion {
                let build = snapshot.codexDesktopAppBuild.map { " (build \($0))" } ?? ""
                facts.append("Codex app \(appVersion)\(build)")
            }
            if let disk = snapshot.diskPercent { facts.append("disk \(disk)%") }
            if let memory = snapshot.memoryPercent { facts.append("memory \(memory)%") }
            if let load = snapshot.loadAverage { facts.append(String(format: "load %.2f", load)) }
            if let ping = snapshot.pingMilliseconds { facts.append("ping \(ping) ms") }
            if let minimum = snapshot.pingMinimumMilliseconds,
               let maximum = snapshot.pingMaximumMilliseconds {
                facts.append("ping range \(minimum)-\(maximum) ms")
            }
            if let jitter = snapshot.pingJitterMilliseconds { facts.append("jitter \(jitter) ms") }
            if let loss = snapshot.packetLossPercent { facts.append(String(format: "loss %.1f%%", loss)) }
            if let latency = snapshot.latencyMilliseconds { facts.append("ready \(latency) ms") }
            if let duration = snapshot.probeDurationMilliseconds { facts.append("probe \(duration) ms") }
            if let work = snapshot.probeWorkMilliseconds { facts.append("checks \(work) ms") }
            if let route = snapshot.routeName { facts.append("route \(route)") }
            if let boot = snapshot.bootDescription { facts.append("boot \(boot)") }
            lines.append("• \(host.displayName) [\(host.id)]: \(facts.joined(separator: " · ")) — \(snapshot.detail)")

            if let diagnosis = NetworkDiagnoser.diagnose(snapshot: snapshot) {
                lines.append("  - Network diagnosis: \(diagnosis.title) — \(diagnosis.detail)")
            }

            for warning in PerformanceEvaluator.warnings(snapshot: snapshot, thresholds: thresholds) {
                lines.append("  - Performance warning: \(warning.kind.displayName) — \(warning.detail)")
            }

            for service in snapshot.services {
                lines.append("  - \(service.kind.displayName): \(service.state.rawValue) — \(service.detail)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
