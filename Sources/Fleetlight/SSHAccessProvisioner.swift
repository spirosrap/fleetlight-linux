import AppKit
import Foundation
import FleetlightCore

struct SSHResolvedConfiguration {
    let hostname: String
    let username: String
    let port: Int
    let isManagedByFleetlight: Bool
}

enum SSHAccessProvisioner {
    private static let includeLine = "Include ~/.ssh/fleetlight-public.conf"
    private static let keyPath = "$HOME/.ssh/id_ed25519_fleetlight_public"

    static func resolvedConfiguration(for alias: String) async -> SSHResolvedConfiguration? {
        guard isValidAlias(alias), let output = await sshConfigurationOutput(for: alias) else { return nil }
        let values = parsedSSHConfiguration(output)
        guard let hostname = values["hostname"]?.first,
              let username = values["user"]?.first,
              let portValue = values["port"]?.first,
              let port = Int(portValue) else { return nil }
        let managed = (try? String(contentsOf: managedConfigurationURL, encoding: .utf8))?
            .contains(managedStartMarker(alias)) == true
        return SSHResolvedConfiguration(
            hostname: hostname,
            username: username,
            port: port,
            isManagedByFleetlight: managed
        )
    }

    static func configureAlias(alias: String, hostname: String, username: String, port: Int) async throws {
        guard isValidAlias(alias) else { throw ProvisioningError.invalidAlias }
        guard isValidHostname(hostname) else { throw ProvisioningError.invalidHostname }
        guard isValidUsername(username) else { throw ProvisioningError.invalidUsername }
        guard (1...65_535).contains(port) else { throw ProvisioningError.invalidPort }

        try prepareSSHDirectory()
        try validateOwnedRegularFileIfPresent(configurationURL)
        try validateOwnedRegularFileIfPresent(managedConfigurationURL)

        let oldConfiguration = try dataIfPresent(at: configurationURL)
        let oldManagedConfiguration = try dataIfPresent(at: managedConfigurationURL)
        let currentConfiguration = try decodedUTF8(oldConfiguration, name: "config")
        let currentManaged = try decodedUTF8(oldManagedConfiguration, name: "fleetlight-public.conf")

        let updatedConfiguration = placingManagedIncludeFirst(in: currentConfiguration)
        let updatedManaged = replacingManagedBlock(
            in: currentManaged,
            alias: alias,
            hostname: hostname,
            username: username,
            port: port
        )

        if oldConfiguration != nil, !FileManager.default.fileExists(atPath: backupConfigurationURL.path) {
            try oldConfiguration?.write(to: backupConfigurationURL, options: .atomic)
            try setPermissions(0o600, at: backupConfigurationURL)
        }

        do {
            try Data(updatedConfiguration.utf8).write(to: configurationURL, options: .atomic)
            try Data(updatedManaged.utf8).write(to: managedConfigurationURL, options: .atomic)
            try setPermissions(0o600, at: configurationURL)
            try setPermissions(0o600, at: managedConfigurationURL)
            guard let output = await sshConfigurationOutput(for: alias),
                  generatedConfigurationMatches(
                    parsedSSHConfiguration(output),
                    hostname: hostname,
                    username: username,
                    port: port
                  ) else {
                throw ProvisioningError.invalidGeneratedConfiguration
            }
        } catch {
            try? restore(oldConfiguration, at: configurationURL)
            try? restore(oldManagedConfiguration, at: managedConfigurationURL)
            throw error
        }
    }

    static func openAutomaticSSHSetup(for alias: String) throws {
        guard isValidAlias(alias) else { throw ProvisioningError.invalidAlias }
        let observer = FleetObserver.currentDisplayName
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
        let script = """
        #!/bin/zsh
        set -eu
        destination=\(shellQuote(alias))
        key=\"\(keyPath)\"

        finish() {
          status=$?
          trap - EXIT
          echo
          if [ \"$status\" -eq 0 ]; then
            echo \"Fleetlight automatic SSH is ready. Return to Fleetlight and press Verify.\"
          else
            echo \"Setup did not finish. The SSH alias or dedicated key may remain in ~/.ssh; rerun setup or review those files.\"
          fi
          echo
          read -r \"?Press Return to close this window…\" || true
          rm -f -- \"$0\"
          exit \"$status\"
        }
        trap finish EXIT

        umask 077
        /usr/bin/install -d -m 700 \"$HOME/.ssh\"
        echo \"Setting up a dedicated Fleetlight SSH key for $destination\"
        if [ ! -f \"$key\" ]; then
          /usr/bin/ssh-keygen -t ed25519 -a 64 -f \"$key\" -C \(shellQuote("fleetlight-public@\(observer)"))
        fi
        if [ ! -f \"$key.pub\" ]; then
          /usr/bin/ssh-keygen -y -f \"$key\" > \"$key.pub\"
        fi
        /usr/bin/ssh-add --apple-use-keychain \"$key\"

        echo
        echo \"Confirm the host fingerprint, then enter the remote account password once.\"
        /usr/bin/ssh-copy-id \
          -i \"$key.pub\" \
          -o StrictHostKeyChecking=ask \
          -o PreferredAuthentications=publickey,password,keyboard-interactive \
          -o PasswordAuthentication=yes \
          \"$destination\"

        /usr/bin/ssh -T \
          -o BatchMode=yes \
          -o IdentitiesOnly=yes \
          -i \"$key\" \
          -o PasswordAuthentication=no \
          -o KbdInteractiveAuthentication=no \
          -o StrictHostKeyChecking=yes \
          -o ConnectTimeout=8 \
          -o ConnectionAttempts=1 \
          -o ForwardAgent=no \
          -o ClearAllForwardings=yes \
          -- \"$destination\" 'printf "FLEETLIGHT_ACCESS_V1\\n"; id -u; uname -s'
        """
        try openTerminalScript(script, prefix: "automatic-ssh")
    }

    static func openFullAdministratorSetup(for alias: String) throws {
        guard isValidAlias(alias) else { throw ProvisioningError.invalidAlias }
        let script = terminalScript(
            alias: alias,
            title: "Granting full administrator access",
            remoteBody: """
            set -eu
            remote_uid=$(id -u)
            case "$remote_uid" in
              ''|*[!0-9]*) echo "Unsupported remote user ID" >&2; exit 2 ;;
            esac
            principal="#$remote_uid"
            case "$(uname -s)" in
              Darwin) rule="$principal ALL=(ALL) NOPASSWD: ALL" ;;
              Linux) rule="$principal ALL=(ALL:ALL) NOPASSWD: ALL" ;;
              *) echo "Only macOS and Linux are supported" >&2; exit 2 ;;
            esac
            marker='# Managed by Fleetlight Public administrator access v1'
            expected=$(printf '%s\n%s' "$marker" "$rule")
            is_owned_rule() {
              candidate_content=$1
              [ "$(printf '%s\n' "$candidate_content" | wc -l | tr -d ' ')" -eq 2 ] || return 1
              first_line=$(printf '%s\n' "$candidate_content" | sed -n '1p')
              second_line=$(printf '%s\n' "$candidate_content" | sed -n '2p')
              [ "$first_line" = "$marker" ] || return 1
              printf '%s\n' "$second_line" | grep -Eq '^#[0-9]+ ALL=\\(ALL(:ALL)?\\) NOPASSWD: ALL$'
            }
            target=/etc/sudoers.d/90-fleetlight-public-admin
            candidate=$(mktemp /tmp/fleetlight-sudoers.XXXXXX)
            backup=$(mktemp /tmp/fleetlight-sudoers-backup.XXXXXX)
            had_previous=0
            cleanup() { rm -f "$candidate" "$backup"; }
            trap cleanup EXIT HUP INT TERM
            printf '%s\n%s\n' "$marker" "$rule" > "$candidate"
            sudo -k
            sudo -v
            sudo /usr/sbin/visudo -cf "$candidate"
            sudo mkdir -p /etc/sudoers.d
            if sudo test -f "$target"; then
              existing=$(sudo cat "$target")
              if ! is_owned_rule "$existing"; then
                echo "Refusing to replace an administrator rule not owned by Fleetlight" >&2
                exit 4
              fi
              sudo cp "$target" "$backup"
              had_previous=1
            fi
            rollback() {
              if [ "$had_previous" -eq 1 ]; then
                sudo /usr/bin/install -o 0 -g 0 -m 0440 "$backup" "$target"
              else
                sudo rm -f "$target"
              fi
            }
            sudo /usr/bin/install -o 0 -g 0 -m 0440 "$candidate" "$target"
            if ! sudo /usr/sbin/visudo -cf "$target"; then
              rollback
              exit 3
            fi
            sudo -k
            if ! sudo -n /bin/sh -c 'test "$(id -u)" -eq 0'; then
              echo "The installed rule did not provide non-interactive administrator access; restoring the previous state." >&2
              sudo -v
              rollback
              sudo -k
              exit 3
            fi
            sudo -k
            printf 'FLEETLIGHT_ADMIN_V1\n'
            """
        )
        try openTerminalScript(script, prefix: "full-admin")
    }

    static func openAdministratorRevocation(for alias: String) throws {
        guard isValidAlias(alias) else { throw ProvisioningError.invalidAlias }
        let script = terminalScript(
            alias: alias,
            title: "Removing Fleetlight administrator access",
            remoteBody: """
            set -eu
            remote_uid=$(id -u)
            case "$remote_uid" in
              ''|*[!0-9]*) echo "Unsupported remote user ID" >&2; exit 2 ;;
            esac
            principal="#$remote_uid"
            case "$(uname -s)" in
              Darwin) rule="$principal ALL=(ALL) NOPASSWD: ALL" ;;
              Linux) rule="$principal ALL=(ALL:ALL) NOPASSWD: ALL" ;;
              *) echo "Only macOS and Linux are supported" >&2; exit 2 ;;
            esac
            marker='# Managed by Fleetlight Public administrator access v1'
            expected=$(printf '%s\n%s' "$marker" "$rule")
            is_owned_rule() {
              candidate_content=$1
              [ "$(printf '%s\n' "$candidate_content" | wc -l | tr -d ' ')" -eq 2 ] || return 1
              first_line=$(printf '%s\n' "$candidate_content" | sed -n '1p')
              second_line=$(printf '%s\n' "$candidate_content" | sed -n '2p')
              [ "$first_line" = "$marker" ] || return 1
              printf '%s\n' "$second_line" | grep -Eq '^#[0-9]+ ALL=\\(ALL(:ALL)?\\) NOPASSWD: ALL$'
            }
            target=/etc/sudoers.d/90-fleetlight-public-admin
            sudo -k
            sudo -v
            if ! sudo test -e "$target"; then
              echo "No Fleetlight administrator rule is installed."
              sudo -k
              exit 0
            fi
            existing=$(sudo cat "$target")
            if ! is_owned_rule "$existing"; then
              echo "Refusing to remove an administrator rule not owned by Fleetlight" >&2
              sudo -k
              exit 4
            fi
            sudo rm "$target"
            if sudo test -e "$target"; then
              echo "Administrator rule still exists" >&2
              exit 3
            fi
            sudo -k
            printf 'FLEETLIGHT_ADMIN_REMOVED_V1\n'
            """
        )
        try openTerminalScript(script, prefix: "revoke-admin")
    }

    static func isValidAlias(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"#, options: .regularExpression) != nil
    }

    static func isValidHostname(_ value: String) -> Bool {
        guard value.count <= 255, !value.hasPrefix("-") else { return false }
        return value.range(of: #"^[A-Za-z0-9][A-Za-z0-9.:%_-]*$"#, options: .regularExpression) != nil
    }

    static func isValidUsername(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z_][A-Za-z0-9._-]{0,63}$"#, options: .regularExpression) != nil
    }

    private static var sshDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
    }

    private static var configurationURL: URL { sshDirectoryURL.appendingPathComponent("config") }
    private static var managedConfigurationURL: URL { sshDirectoryURL.appendingPathComponent("fleetlight-public.conf") }
    private static var backupConfigurationURL: URL { sshDirectoryURL.appendingPathComponent("config.fleetlight-public-backup") }

    private static func prepareSSHDirectory() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: sshDirectoryURL.path) {
            let attributes = try manager.attributesOfItem(atPath: sshDirectoryURL.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
                throw ProvisioningError.unsafeSSHDirectory
            }
        } else {
            try manager.createDirectory(at: sshDirectoryURL, withIntermediateDirectories: false)
        }
        try setPermissions(0o700, at: sshDirectoryURL)
    }

    private static func validateOwnedRegularFileIfPresent(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
            throw ProvisioningError.unsafeSSHFile(url.lastPathComponent)
        }
    }

    private static func placingManagedIncludeFirst(in configuration: String) -> String {
        let retainedLines = configuration.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\t", with: " ")
            return normalized != includeLine && normalized != "Include fleetlight-public.conf"
        }
        let retained = retainedLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return retained.isEmpty ? "\(includeLine)\n" : "\(includeLine)\n\(retained)\n"
    }

    private static func replacingManagedBlock(
        in configuration: String,
        alias: String,
        hostname: String,
        username: String,
        port: Int
    ) -> String {
        let start = managedStartMarker(alias)
        let end = managedEndMarker(alias)
        var lines = configuration.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let startIndex = lines.firstIndex(of: start),
           let endIndex = lines[startIndex...].firstIndex(of: end) {
            lines.removeSubrange(startIndex...endIndex)
            while startIndex < lines.count, lines[startIndex].isEmpty { lines.remove(at: startIndex) }
        }
        let block = [
            start,
            "Host \(alias)",
            "  HostName \(hostname)",
            "  User \(username)",
            "  Port \(port)",
            "  IdentityFile ~/.ssh/id_ed25519_fleetlight_public",
            // Do not suppress a working pre-existing agent identity before the
            // dedicated key has been installed. The Terminal verifier forces
            // IdentitiesOnly=yes with this key after ssh-copy-id succeeds.
            "  IdentitiesOnly no",
            "  AddKeysToAgent yes",
            "  UseKeychain yes",
            "  ForwardAgent no",
            // Keep interactive authentication available if setup is cancelled or
            // the remote key changes. Fleetlight probes still force BatchMode and
            // explicitly disable password prompts.
            "  PasswordAuthentication yes",
            "  KbdInteractiveAuthentication yes",
            "  StrictHostKeyChecking ask",
            end,
        ]
        var normalized = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
        if !normalized.isEmpty { normalized += "\n\n" }
        return "IgnoreUnknown UseKeychain\n\n\(normalized)\(block.joined(separator: "\n"))\n"
            .replacingOccurrences(of: "IgnoreUnknown UseKeychain\n\nIgnoreUnknown UseKeychain\n\n", with: "IgnoreUnknown UseKeychain\n\n")
    }

    private static func managedStartMarker(_ alias: String) -> String { "# Fleetlight Public managed: \(alias)" }
    private static func managedEndMarker(_ alias: String) -> String { "# End Fleetlight Public managed: \(alias)" }

    private static func decodedUTF8(_ data: Data?, name: String) throws -> String {
        guard let data else { return "" }
        guard let decoded = String(data: data, encoding: .utf8) else {
            throw ProvisioningError.invalidTextEncoding(name)
        }
        return decoded
    }

    private static func parsedSSHConfiguration(_ output: String) -> [String: [String]] {
        var values: [String: [String]] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let pieces = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard pieces.count == 2 else { continue }
            values[pieces[0].lowercased(), default: []].append(pieces[1])
        }
        return values
    }

    private static func generatedConfigurationMatches(
        _ values: [String: [String]],
        hostname: String,
        username: String,
        port: Int
    ) -> Bool {
        values["hostname"]?.first?.caseInsensitiveCompare(hostname) == .orderedSame
            && values["user"]?.first == username
            && values["port"]?.first == String(port)
            && values["identityfile"]?.contains("~/.ssh/id_ed25519_fleetlight_public") == true
            && values["identitiesonly"]?.first == "no"
            && values["forwardagent"]?.first == "no"
            && values["passwordauthentication"]?.first == "yes"
            && values["kbdinteractiveauthentication"]?.first == "yes"
            && ["ask", "true"].contains(values["stricthostkeychecking"]?.first ?? "")
    }

    private static func terminalScript(alias: String, title: String, remoteBody: String) -> String {
        """
        #!/bin/zsh
        set -eu
        destination=\(shellQuote(alias))
        finish() {
          status=$?
          trap - EXIT
          echo
          if [ \"$status\" -eq 0 ]; then
            echo \"Completed successfully.\"
          else
            echo \"The operation did not complete.\"
          fi
          echo
          read -r \"?Press Return to close this window…\" || true
          rm -f -- \"$0\"
          exit \"$status\"
        }
        trap finish EXIT
        echo \(shellQuote(title))
        echo "Target: $destination"
        remote_script=$(cat <<'FLEETLIGHT_REMOTE'
        \(remoteBody)
        FLEETLIGHT_REMOTE
        )
        /usr/bin/ssh -tt \
          -o ConnectTimeout=10 \
          -o ConnectionAttempts=1 \
          -o ForwardAgent=no \
          -o ClearAllForwardings=yes \
          -- \"$destination\" \"$remote_script\"
        """
    }

    private static func openTerminalScript(_ contents: String, prefix: String) throws {
        let fleetlightDirectory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("Fleetlight Public", isDirectory: true)
        try prepareOwnedPrivateDirectory(fleetlightDirectory)
        let directory = fleetlightDirectory.appendingPathComponent("Access Setup", isDirectory: true)
        try prepareOwnedPrivateDirectory(directory)
        let url = directory.appendingPathComponent("\(prefix)-\(UUID().uuidString).command")
        try Data(contents.utf8).write(to: url, options: .atomic)
        try validateOwnedRegularFileIfPresent(url)
        try setPermissions(0o700, at: url)
        guard NSWorkspace.shared.open(url) else {
            try? FileManager.default.removeItem(at: url)
            throw ProvisioningError.couldNotOpenTerminal
        }
    }

    private static func prepareOwnedPrivateDirectory(_ url: URL) throws {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            try manager.createDirectory(
                at: url,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let owner = try manager.attributesOfItem(atPath: url.path)[.ownerAccountID] as? NSNumber
        guard values.isDirectory == true,
              values.isSymbolicLink != true,
              owner?.uint32Value == getuid() else {
            throw ProvisioningError.unsafeAccessSetupDirectory
        }
        try setPermissions(0o700, at: url)
    }

    private static func sshConfigurationOutput(for alias: String) async -> String? {
        let result = await CommandRunner.runBufferedAsync(
            executable: "/usr/bin/ssh",
            arguments: ["-G", "--", alias],
            timeout: 2
        )
        guard result.exitCode == 0, !result.timedOut else { return nil }
        return result.stdout
    }

    private static func dataIfPresent(at url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private static func restore(_ data: Data?, at url: URL) throws {
        if let data {
            try data.write(to: url, options: .atomic)
            try setPermissions(0o600, at: url)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func setPermissions(_ permissions: Int, at url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private enum ProvisioningError: LocalizedError {
    case invalidAlias
    case invalidHostname
    case invalidUsername
    case invalidPort
    case unsafeSSHDirectory
    case unsafeSSHFile(String)
    case unsafeAccessSetupDirectory
    case invalidGeneratedConfiguration
    case invalidTextEncoding(String)
    case couldNotOpenTerminal

    var errorDescription: String? {
        switch self {
        case .invalidAlias: "Use a simple SSH alias containing letters, numbers, dots, underscores, or hyphens"
        case .invalidHostname: "Enter a valid host name or IP address"
        case .invalidUsername: "Enter a valid remote user name"
        case .invalidPort: "SSH port must be between 1 and 65535"
        case .unsafeSSHDirectory: "~/.ssh is not a private directory owned by this account"
        case let .unsafeSSHFile(name): "~/.ssh/\(name) must be a regular file owned by this account"
        case .unsafeAccessSetupDirectory: "Fleetlight’s Access Setup folder is not a private directory owned by this account"
        case .invalidGeneratedConfiguration: "The generated SSH configuration did not pass ssh -G validation"
        case let .invalidTextEncoding(name): "~/.ssh/\(name) is not valid UTF-8 and was left unchanged"
        case .couldNotOpenTerminal: "Fleetlight could not open the setup in Terminal"
        }
    }
}
