import Darwin
import Foundation
import FleetlightCore

// Scripts/test_omarchy_checks.py exercises the actual generated commands with local stubs.
if CommandLine.arguments.dropFirst().elementsEqual(["--print-update-commands"]) {
    let commands = [
        "check": LinuxUpdateCheckCommandBuilder.build(),
        "system": LinuxUpdateCommandBuilder.build(),
        "desktop": CodexDesktopAppUpdateCommandBuilder.build(),
        "restart": LinuxRestartRequirementCommandBuilder.build(),
        "probe": RemoteCommandBuilder.build(services: [.tailscale]),
    ]
    FileHandle.standardOutput.write(try JSONEncoder().encode(commands))
    exit(0)
}

private final class Harness {
    private(set) var count = 0

    func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
        count += 1
    }

    func requireValidShell(_ script: String, _ message: String) {
        let process = Process()
        let input = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-n"]
        process.standardInput = input
        process.standardError = errors
        do {
            try process.run()
            input.fileHandleForWriting.write(Data(script.utf8))
            input.fileHandleForWriting.closeFile()
            process.waitUntilExit()
        } catch {
            fputs("FAIL: \(message) (\(error))\n", stderr)
            exit(1)
        }
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            fputs("FAIL: \(message) (\(detail))\n", stderr)
            exit(1)
        }
        count += 1
    }

    func shellOutput(_ script: String, _ message: String) -> String {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            fputs("FAIL: \(message) (\(error))\n", stderr)
            exit(1)
        }
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            fputs("FAIL: \(message) (\(detail))\n", stderr)
            exit(1)
        }
        count += 1
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}

struct LegacyObserverStatusSnapshot: Decodable {
    let schemaVersion: Int
    let generatedAt: Date
    let appVersion: String
}

private let test = Harness()
test.require(FleetlightVersion.displayLabel(version: "4.16", build: "54") == "v4.16 (54)", "app version labels should show both release and build")
test.require(FleetlightVersion.displayLabel(version: "4.16", build: nil) == "v4.16", "app version labels should support a missing build")
test.require(FleetlightVersion.displayLabel(version: nil, build: "54") == "Build 54", "app version labels should support a build-only bundle")
test.require(FleetlightVersion.displayLabel(version: "  ", build: nil) == "Development", "app version labels should identify unbundled development runs")
test.require(
    SettingsWindowPresentationPolicy.steps(hasReusableWindow: false) == [
        .createWindow,
        .showWindow,
        .activateApplication,
        .orderFront,
        .repeatAfterCurrentEvent,
    ],
    "the first Settings click should create, activate, and front a retained window after the menu event"
)
test.require(
    SettingsWindowPresentationPolicy.steps(hasReusableWindow: true) == [
        .showWindow,
        .activateApplication,
        .orderFront,
        .repeatAfterCurrentEvent,
    ],
    "later Settings clicks should reopen the retained window instead of creating duplicates"
)
test.require(LaunchAtLoginPolicy.desiredEnabled(storedPreference: nil), "existing installs without a stored login preference should default to enabled")
test.require(!LaunchAtLoginPolicy.desiredEnabled(storedPreference: false), "an explicit launch-at-login opt-out should persist")
test.require(
    LaunchAtLoginPolicy.reconciliationAction(desiredEnabled: true, status: .notRegistered) == .register,
    "an enabled login preference should repair a missing registration"
)
test.require(
    LaunchAtLoginPolicy.reconciliationAction(desiredEnabled: true, status: .enabled) == .none,
    "an enabled login item should not be registered repeatedly"
)
test.require(
    LaunchAtLoginPolicy.reconciliationAction(desiredEnabled: true, status: .requiresApproval) == .none,
    "a login item awaiting approval should not trigger repeated registration prompts"
)
test.require(
    LaunchAtLoginPolicy.reconciliationAction(desiredEnabled: false, status: .enabled) == .unregister,
    "an explicit login opt-out should remove an enabled registration"
)
test.require(
    LaunchAtLoginPolicy.reconciliationAction(desiredEnabled: false, status: .requiresApproval) == .unregister,
    "an explicit login opt-out should remove an approval-pending registration"
)
test.require(
    LaunchAtLoginPolicy.statusLabel(desiredEnabled: true, status: .requiresApproval).contains("Approval required"),
    "login item status should expose required approval"
)
test.require(
    LaunchAtLoginPolicy.statusLabel(desiredEnabled: false, status: .notRegistered) == "Disabled",
    "login item status should distinguish an explicit disabled state"
)
test.require(
    LaunchAtLoginPolicy.statusLabel(desiredEnabled: false, status: .requiresApproval).contains("could not remove"),
    "login item status should not claim a pending registration was disabled"
)
let launchAgentSpecification = LaunchAtLoginAgentPolicy.specification(
    bundleIdentifier: "app.fleetlight.test",
    applicationPath: "/Applications/Fleetlight.app"
)
test.require(
    launchAgentSpecification?.label == "app.fleetlight.test.startup",
    "the startup agent should use a stable bundle-scoped label"
)
test.require(
    launchAgentSpecification?.programArguments == ["/usr/bin/open", "-g", "/Applications/Fleetlight.app"],
    "the startup agent should reopen the exact installed app without stealing focus"
)
test.require(
    LaunchAtLoginAgentPolicy.specification(bundleIdentifier: nil, applicationPath: "/Applications/Fleetlight.app") == nil,
    "the startup agent should reject an app without a bundle identifier"
)
test.require(
    LaunchAtLoginAgentPolicy.specification(bundleIdentifier: "app.fleetlight.test", applicationPath: "/tmp/Fleetlight") == nil,
    "the startup agent should reject an unbundled executable"
)
test.require(FleetObserver.displayName(localizedName: " laptop-mac ", hostname: "provider.example.net") == "laptop-mac", "observer identity should prefer the localized Mac name")
test.require(FleetObserver.displayName(localizedName: nil, hostname: "workstation.example.net") == "workstation", "observer identity should shorten DNS hostnames")
test.require(FleetObserver.displayName(localizedName: " ", hostname: nil) == "This Mac", "observer identity should provide a safe fallback")
let route = SSHRoute(alias: "example-via-relay", displayName: "Via Relay")
let verified = CommandResult(
    exitCode: 0,
    stdout: """
    FLEETLIGHT_OK
    OS=Linux
    OS_RELEASE=Linux Mint 22.3
    BOOT=2026-07-11 08:12:03
    CODEX=codex-cli 0.137.0
    CODEX=codex-cli 0.144.2
    CODEX_APP_VERSION=26.707.62119
    CODEX_APP_BUILD=5211
    CODEX_APP_PLATFORM=linux
    CODEX_APP_PROVIDER=linux-apt
    CODEX_APP_AVAILABLE_VERSION=26.803.81509
    CODEX_APP_UPDATE_AVAILABLE=1
    DISK=42%
    LOAD=0.73
    MEM=38
    RESTART_REQUIRED=required
    SERVICE=tailscale|healthy|Connected
    SERVICE=plex|stopped|Server inactive

    """,
    stderr: "",
    elapsedMilliseconds: 87,
    firstOutputMilliseconds: 23,
    timedOut: false
)
var verifiedSnapshot = ProbeParser.snapshot(from: verified, route: route)
verifiedSnapshot.pingMilliseconds = 42
verifiedSnapshot.pingMinimumMilliseconds = 35
verifiedSnapshot.pingMaximumMilliseconds = 51
verifiedSnapshot.pingJitterMilliseconds = 6
verifiedSnapshot.packetLossPercent = 0
test.require(verifiedSnapshot.state == .online, "verified probe should be online")
test.require(verifiedSnapshot.operatingSystem == "Linux", "OS should be parsed")
test.require(verifiedSnapshot.systemDisplayName == "Linux Mint 22.3", "machine pages should display the distribution release while keeping the kernel family for routing")
test.require(HostSnapshot(operatingSystem: "Darwin").systemDisplayName == "macOS", "older Mac readings should use the macOS product name")

do {
    let label = "macOS 27.3.1-26C91"
    let scan = """
        * Label: macOS 27.3.1-26C91
            Title: macOS 27.3.1, Version: 27.3.1, Size: 3023594KiB, Recommended: YES, Action: restart,
        """
    let boot = UUID()
    let stage = MacUpdateStage(boot: boot, source: "27.3", label: label, phase: .prepared, timestamp: 5000)
    test.require(MacUpdateStage.candidate(in: scan, from: "27.3") == label &&
                 MacUpdateStage.candidate(in: scan.replacingOccurrences(of: "* Label", with: "- Label"), from: "27.3") == nil &&
                 MacUpdateStage.candidate(in: scan.replacingOccurrences(of: "YES", with: "NO"), from: "27.3") == nil &&
                 MacUpdateStage.candidate(in: scan, from: "26.3") == nil &&
                 MacUpdateStage.candidate(in: scan, from: "27.3.1") == nil &&
                 MacUpdateStage.candidate(in: scan, from: "27.4") == nil &&
                 !MacUpdateStage.eligible("macOS 27.4-26D201a", from: "27.3") &&
                 !MacUpdateStage.eligible(label + "\n--restart", from: "27.3"),
                 "automatically select only the recommended, newer, same-major release with a production build")
    test.require(stage.matches(boot: boot, source: "27.3", now: 5400) &&
                 !stage.matches(boot: UUID(), source: "27.3", now: 5400) &&
                 !stage.matches(boot: boot, source: "27.3.1", now: 5400) &&
                 !stage.matches(boot: boot, source: "27.3", now: 700000) &&
                 !stage.matches(boot: boot, source: "27.3", now: 4000),
                 "receipts must belong to the same boot and release and must expire")
    func output(_ text: String, code: Int32 = 0, timedOut: Bool = false) -> CommandResult {
        CommandResult(exitCode: code, stdout: text, stderr: "", elapsedMilliseconds: 1, timedOut: timedOut)
    }
    let progress = "Downloading: 99.50%\rDownloading: 100.00%\r"
    test.require(MacUpdateStage.downloaded(output(progress + "Downloaded: macOS 27.3.1"), label: label) &&
                 MacUpdateStage.downloaded(output("Downloaded macOS 27.3.1"), label: label) &&
                 !MacUpdateStage.downloaded(output("Downloaded: macOS 27.4"), label: label) &&
                 !MacUpdateStage.downloaded(output(progress), label: label) &&
                 !MacUpdateStage.downloaded(output("Downloaded: macOS 27.3.1", code: 1), label: label),
                 "a successful process exit or a progress line cannot prove the download")
    func prepared(_ changes: [String: Any] = [:]) -> MacUpdateStage.PreparedUpdate? {
        var record: [String: Any] = [
            "BootedOSVersion": "26C62",
            "update-asset-attributes": ["OSVersion": "27.3.1", "Build": "26C91"],
            "is-minor-os-update": true,
            "system-volume-verify-done": true,
            "verified-snapshot": "com.apple.os.update-ABC123",
            "finalized-bootpolicy-changes": false
        ]
        record.merge(changes) { _, new in new }
        let data = try! PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        return MacUpdateStage.PreparedUpdate(record: data, runningBuild: "26C62")
    }
    let verified = prepared()
    test.require(MacUpdateStage.downloaded(output(progress), label: label, prepared: verified) &&
                 MacUpdateStage.afterInstall(output("Downloaded: macOS 27.3.1\nFailed to authenticate", code: 1)) == .prepared,
                 "a verified snapshot confirms the progress-only Mac download and still requires Apple approval")
    test.require(!MacUpdateStage.downloaded(output(progress), label: "macOS 27.3.1-26C92", prepared: verified) &&
                 !MacUpdateStage.downloaded(output(progress), label: "macOS 27.3.2-26C91", prepared: verified),
                 "the prepared version and build must both match the requested update")
    test.require(prepared(["BootedOSVersion": "26C60"]) == nil &&
                 prepared(["is-minor-os-update": false]) == nil &&
                 prepared(["system-volume-verify-done": false]) == nil &&
                 prepared(["verified-snapshot": ""]) == nil &&
                 prepared(["verified-snapshot": "com.apple.os.update-"]) == nil &&
                 prepared(["update-asset-attributes": ["OSVersion": "27.3.1"]]) == nil &&
                 MacUpdateStage.PreparedUpdate(record: Data(), runningBuild: "26C62") == nil,
                 "reject stale, incomplete, unverified or malformed update records")
    let truncated = CommandResult(exitCode: 0, stdout: progress, stderr: "", elapsedMilliseconds: 1,
                                  timedOut: false, outputTruncated: true)
    test.require([output(progress, code: 1), output(progress, timedOut: true), truncated,
                  output("No such update\nNo updates are available."), output("Download failed"),
                  output("Error: Cancelled"), output("Downloaded: macOS 27.4"),
                  output("Downloaded: macOS 27.4\nDownloaded: macOS 27.3.1")].allSatisfy {
                     !MacUpdateStage.downloaded($0, label: label, prepared: verified)
                 }, "an existing snapshot must not override a failed, incomplete or conflicting download result")
    test.require(MacUpdateStage.afterInstall(output("Please restart your computer to complete the update.")) == .restart &&
                 MacUpdateStage.afterInstall(output("Please restart your computer", code: 1)) != .restart &&
                 MacUpdateStage.afterInstall(output("Please restart your computer", timedOut: true)) != .restart &&
                 MacUpdateStage.afterInstall(output("Failed to authenticate", code: 1)) == .prepared &&
                 MacUpdateStage.afterInstall(output("Please use --restart to install this update.")) == .prepared &&
                 MacUpdateStage.afterInstall(output(scan)) != .restart &&
                 MacUpdateStage.afterInstall(output("No such update")) == .failed,
                 "only a successful explicit restart request enables a direct restart")
    let receipt = try! JSONDecoder().decode(MacUpdateStage.self, from: JSONEncoder().encode(stage))
    let update = receipt.systemUpdate(checkedAt: Date())
    test.require(receipt == stage && update.restartRequired == false && update.newRelease == "macOS 27.3.1" &&
                 update.automatic == false, "a downloaded update still needs Apple approval")
}

func appleUpdateResult(_ stdout: String = "", stderr: String = "", code: Int32 = 0, timedOut: Bool = false) -> MacSoftwareUpdateStatus {
    MacSoftwareUpdateStatus(result: CommandResult(exitCode: code, stdout: stdout, stderr: stderr, elapsedMilliseconds: 100, timedOut: timedOut))
}
test.require(appleUpdateResult("Software Update Tool", stderr: "No new software available.") == .current,
             "Software Update can report that the Mac is current on stderr")
test.require(appleUpdateResult("""
    Software Update found the following new or updated software:
    * Label: macOS 27.2-26B100
        Title: macOS 27.2, Version: 27.2, Recommended: YES, Action: restart,
    - Label: Command Line Tools for Xcode
    """) == .available(["macOS 27.2-26B100", "Command Line Tools for Xcode"]),
             "the install action should include recommended and optional Apple updates")
for unavailable in [appleUpdateResult("Finding available software"), appleUpdateResult(stderr: "No new software available.", code: 1),
                    appleUpdateResult("* Label: partial", timedOut: true)] {
    let failed: Bool = if case .failed = unavailable { true } else { false }
    test.require(failed, "an incomplete or failed scan must not enable Install or claim the Mac is current")
}
test.require(verifiedSnapshot.codexVersion == "0.144.2", "newest Codex CLI version should win when duplicate installs exist")
test.require(verifiedSnapshot.codexDesktopAppVersion == "26.707.62119", "Codex desktop app version should be parsed separately from the CLI")
test.require(verifiedSnapshot.codexDesktopAppBuild == "5211", "Codex desktop app build should be retained")
test.require(verifiedSnapshot.codexDesktopAppPlatform == .linux, "desktop app probes should retain the host platform")
test.require(verifiedSnapshot.codexDesktopAppUpdateProvider == .linuxAPT, "desktop app probes should retain the verified update provider")
test.require(verifiedSnapshot.codexDesktopAppAvailableVersion == "26.803.81509", "Linux desktop app probes should retain the scoped APT candidate")
test.require(verifiedSnapshot.codexDesktopAppUpdateAvailable == true, "Linux desktop app probes should retain dpkg's ordering result")
test.require(verifiedSnapshot.diskPercent == 42, "disk percentage should be parsed")
test.require(verifiedSnapshot.memoryPercent == 38, "memory percentage should be parsed")
test.require(verifiedSnapshot.loadAverage == 0.73, "load average should be parsed")
test.require(verifiedSnapshot.linuxRestartRequired == true, "primary probes should carry the Linux restart flag")
test.require(verifiedSnapshot.latencyMilliseconds == 23, "connection-ready time should use first output")
test.require(verifiedSnapshot.probeDurationMilliseconds == 87, "full probe duration should be retained")
test.require(verifiedSnapshot.probeWorkMilliseconds == 64, "probe work should exclude connection readiness")
test.require(verifiedSnapshot.pingMilliseconds == 42, "ping should remain separate from SSH readiness")
test.require(verifiedSnapshot.pingJitterMilliseconds == 6, "ping jitter should be retained")
test.require(verifiedSnapshot.routeName == "Via Relay", "route name should be retained")
test.require(verifiedSnapshot.routeAlias == "example-via-relay", "route alias should be retained")
test.require(verifiedSnapshot.services.count == 2, "service results should be parsed")
test.require(verifiedSnapshot.services[0].kind == .tailscale, "service kind should be parsed")
test.require(verifiedSnapshot.services[0].state == .healthy, "healthy service state should be parsed")
test.require(verifiedSnapshot.services[1].state == .stopped, "stopped service state should be parsed")
test.require(verifiedSnapshot.needsAttention, "stopped service should flag its host")

let unverified = CommandResult(
    exitCode: 0,
    stdout: "Linux\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
let unverifiedSnapshot = ProbeParser.snapshot(from: unverified)
test.require(unverifiedSnapshot.state == .unreachable, "missing verification marker must not be online")
test.require(unverifiedSnapshot.detail.contains("verification marker"), "missing marker should be explained")

let timeout = CommandResult(
    exitCode: 15,
    stdout: "",
    stderr: "",
    elapsedMilliseconds: 9_011,
    timedOut: true
)
let timeoutSnapshot = ProbeParser.snapshot(from: timeout)
test.require(timeoutSnapshot.state == .unreachable, "timeout should be unreachable")
test.require(timeoutSnapshot.detail == "Timed out after 9 seconds", "timeout should be truthful")
test.require(timeoutSnapshot.latencyMilliseconds == nil, "failed connections should not invent ready latency")
test.require(timeoutSnapshot.probeDurationMilliseconds == 9_011, "failed probes should retain total duration")

let host = FleetHost(
    id: "example",
    displayName: "Example",
    systemImage: "desktopcomputer",
    services: [.tailscale, .plex]
)
let report = FleetReportBuilder.build(
    hosts: [host],
    snapshots: [host.id: verifiedSnapshot],
    observerName: "laptop-mac",
    appVersion: "v4.1 (39)"
)
test.require(report.contains("Observer: laptop-mac · Fleetlight v4.1 (39)"), "reports should identify their observer and Fleetlight build")
test.require(report.contains("Example [example]: Online"), "report should identify the host")
test.require(report.contains("Codex 0.144.2"), "report should include the current Codex CLI version")
test.require(report.contains("Codex app 26.707.62119 (build 5211)"), "report should include the Codex desktop app version")
test.require(report.contains("disk 42%"), "report should include disk usage")
test.require(report.contains("memory 38%"), "report should include memory usage")
test.require(report.contains("load 0.73"), "report should include load average")
test.require(report.contains("ping 42 ms"), "report should include network ping")
test.require(report.contains("ping range 35-51 ms"), "report should include ping range")
test.require(report.contains("jitter 6 ms"), "report should include ping jitter")
test.require(report.contains("loss 0.0%"), "report should include packet loss")
test.require(report.contains("Network diagnosis:"), "report should include a plain-language network diagnosis")
test.require(report.contains("route Via Relay"), "report should include the working route")
test.require(report.contains("Plex: stopped"), "report should include service health")

let appHost = FleetHost(
    id: "example-mac",
    displayName: "Example Mac",
    systemImage: "desktopcomputer",
    supportsCodexDesktopApp: true
)
let offlineAppHost = FleetHost(
    id: "offline-mac",
    displayName: "Offline Mac",
    systemImage: "desktopcomputer",
    supportsCodexDesktopApp: true
)
let missingAppHost = FleetHost(
    id: "missing-mac",
    displayName: "Missing Mac",
    systemImage: "desktopcomputer",
    supportsCodexDesktopApp: true
)
let linuxAppHost = FleetHost(
    id: "example-linux",
    displayName: "Example Linux",
    systemImage: "desktopcomputer",
    supportsCodexDesktopApp: true,
    supportsLinuxUpdates: true
)
test.require(linuxAppHost.codexDesktopAppPlatform == .linux, "Linux desktop app hosts should infer their platform without breaking existing configuration files")
test.require(linuxAppHost.codexDesktopAppUpdateProvider == .linuxAPT, "Linux desktop app hosts should use the OpenAI APT provider")
test.require(appHost.codexDesktopAppPlatform == .macOS && appHost.codexDesktopAppUpdateProvider == .macOSAppcast, "existing desktop app hosts should retain the signed macOS provider")
let expectedLinuxAppKey = CodexDesktopAppLinuxSigningKeyPolicy.expectedPrimaryFingerprint
test.require(
    CodexDesktopAppLinuxSigningKeyPolicy.hasExactPrimaryFingerprintSet([expectedLinuxAppKey]),
    "the exact OpenAI Linux repository primary key should be accepted"
)
test.require(
    !CodexDesktopAppLinuxSigningKeyPolicy.hasExactPrimaryFingerprintSet([expectedLinuxAppKey, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"]),
    "the expected key plus an extra primary key must be rejected"
)
let officialLinuxAppSource = """
### THIS FILE IS AUTOMATICALLY CONFIGURED ###
# Benign comments and the official display-name extension are allowed.
X-Repolib-Name: ChatGPT
Types: deb
URIs: https://persistent.oaistatic.com/codex-app-prod/linux/deb
Suites: stable
Components: main
Architectures: amd64
Signed-By: /usr/share/keyrings/chatgpt-archive-keyring.gpg
"""
test.require(CodexDesktopAppLinuxSourcePolicy.validatesDeb822Schema(officialLinuxAppSource), "the official single-stanza ChatGPT source should pass its strict Deb822 allowlist")
for unsafeField in [
    "Trusted: yes",
    "Allow-Insecure: yes",
    "Allow-Weak: yes",
    "Allow-Downgrade-To-Insecure: yes",
    "Enabled: no",
] {
    test.require(
        !CodexDesktopAppLinuxSourcePolicy.validatesDeb822Schema(officialLinuxAppSource + "\n" + unsafeField),
        "the ChatGPT source must reject the security-affecting field \(unsafeField)"
    )
}
test.require(!CodexDesktopAppLinuxSourcePolicy.validatesDeb822Schema(officialLinuxAppSource + "\n\n" + officialLinuxAppSource), "the ChatGPT source must contain exactly one Deb822 stanza")
test.require(!CodexDesktopAppLinuxSourcePolicy.validatesDeb822Schema(officialLinuxAppSource + "\n Signed-By: /tmp/other.gpg"), "Deb822 continuation lines must not bypass the canonical field allowlist")
test.require(!CodexDesktopAppLinuxSourcePolicy.validatesDeb822Schema(officialLinuxAppSource + "\nTypes: deb"), "duplicate canonical Deb822 fields must be rejected")
test.require(CodexDesktopAppLinuxFileTrustPolicy.isSecure(ownerUID: 0, mode: 0o644, isRegularFile: true, isSymbolicLink: false), "root-owned non-writable regular provider files should be trusted")
test.require(!CodexDesktopAppLinuxFileTrustPolicy.isSecure(ownerUID: 501, mode: 0o644, isRegularFile: true, isSymbolicLink: false), "non-root-owned provider files must be rejected")
test.require(!CodexDesktopAppLinuxFileTrustPolicy.isSecure(ownerUID: 0, mode: 0o664, isRegularFile: true, isSymbolicLink: false), "group-writable provider files must be rejected")
test.require(!CodexDesktopAppLinuxFileTrustPolicy.isSecure(ownerUID: 0, mode: 0o644, isRegularFile: true, isSymbolicLink: true), "symlinked provider files must be rejected")
let officialLinuxAppMetadata = #"{"codexAppBrand":"chatgpt","codexBuildFlavor":"prod","version":"26.803.81509"}"#
test.require(CodexDesktopAppLinuxInstallationPolicy.validatesOfficialMetadata(officialLinuxAppMetadata, installedVersion: "26.803.81509"), "matching official prod metadata should verify")
test.require(!CodexDesktopAppLinuxInstallationPolicy.validatesOfficialMetadata(officialLinuxAppMetadata, installedVersion: "26.900.10000"), "metadata from a different installed version must fail verification")
test.require(!CodexDesktopAppLinuxInstallationPolicy.validatesOfficialMetadata(#"{"codexAppBrand":"chatgpt","codexBuildFlavor":"dev","version":"26.803.81509"}"#, installedVersion: "26.803.81509"), "non-production desktop metadata must fail verification")
let appCheckedAt = Date(timeIntervalSince1970: 1_782_900_000)
let appSnapshot = HostSnapshot(
    state: .online,
    checkedAt: appCheckedAt,
    codexDesktopAppVersion: "26.707.62119",
    codexDesktopAppBuild: "5211"
)
let appSnapshots = [
    appHost.id: appSnapshot,
    offlineAppHost.id: HostSnapshot(state: .unreachable),
    missingAppHost.id: HostSnapshot(state: .online)
]
let appSummary = CodexDesktopAppReportBuilder.summarize(
    hosts: [appHost, offlineAppHost, missingAppHost, host],
    snapshots: appSnapshots
)
test.require(appSummary.installedCount == 1, "Mac app summary should count installed versions")
test.require(appSummary.offlineCount == 1, "Mac app summary should count offline hosts")
test.require(appSummary.missingCount == 1, "Mac app summary should count missing installs")
test.require(appSummary.checkingCount == 0, "Mac app summary should ignore unsupported hosts")
let appReport = CodexDesktopAppReportBuilder.build(
    hosts: [appHost, offlineAppHost, missingAppHost, host],
    snapshots: appSnapshots,
    generatedAt: appCheckedAt
)
test.require(appReport.contains("Configured 3 · Installed 1 · Offline 1 · Missing 1"), "Mac app report should summarize fleet state")
test.require(appReport.contains("Fleetlight ChatGPT desktop app report"), "desktop app reports should use the cross-platform product name")
test.require(appReport.contains("Example Mac: Installed 26.707.62119 (build 5211)"), "Mac app report should include the signed version and build")
test.require(appReport.contains("checked"), "Mac app report should include the last check time")
test.require(appReport.contains("release not yet checked"), "desktop reports must not substitute the host-health timestamp for release freshness")
var releaseTimedAppSnapshot = appSnapshot
let appReleaseCheckedAt = appCheckedAt.addingTimeInterval(1_234)
releaseTimedAppSnapshot.codexDesktopAppReleaseCheckedAt = appReleaseCheckedAt
let releaseTimedAppReport = CodexDesktopAppReportBuilder.build(
    hosts: [appHost],
    snapshots: [appHost.id: releaseTimedAppSnapshot],
    generatedAt: appReleaseCheckedAt
)
test.require(
    releaseTimedAppReport.contains("release checked \(appReleaseCheckedAt.formatted(date: .abbreviated, time: .standard))"),
    "desktop reports should use the dedicated desktop release-check timestamp"
)

let appcastXML = """
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item>
      <title>26.708.10000</title>
      <sparkle:version>5220</sparkle:version>
      <sparkle:shortVersionString>26.708.10000</sparkle:shortVersionString>
    </item>
    <item>
      <sparkle:version>5211</sparkle:version>
      <sparkle:shortVersionString>26.707.62119</sparkle:shortVersionString>
    </item>
  </channel>
</rss>
"""
let latestAppRelease = CodexDesktopAppReleaseChecker.latestRelease(fromAppcastXML: appcastXML)
test.require(latestAppRelease == CodexDesktopAppRelease(version: "26.708.10000", build: "5220"), "Mac app release checks should use the newest appcast item")
test.require(CodexDesktopAppReleaseChecker.latestRelease(fromAppcastXML: "<rss></rss>") == nil, "invalid appcasts should not invent a release")
test.require(CodexDesktopAppReleaseChecker.state(snapshot: appSnapshot, latestRelease: latestAppRelease) == .updateAvailable, "older signed app builds should show an available update")
var currentAppSnapshot = appSnapshot
currentAppSnapshot.codexDesktopAppVersion = "26.708.10000"
currentAppSnapshot.codexDesktopAppBuild = "5220"
test.require(CodexDesktopAppReleaseChecker.state(snapshot: currentAppSnapshot, latestRelease: latestAppRelease) == .current, "matching signed app builds should be current")
test.require(CodexDesktopAppReleaseChecker.state(snapshot: HostSnapshot(state: .unreachable), latestRelease: latestAppRelease) == .offline, "unreachable Mac app hosts should remain offline")
test.require(CodexDesktopAppReleaseChecker.state(snapshot: HostSnapshot(state: .online), latestRelease: latestAppRelease) == .missing, "online hosts without the app should be missing")
let linuxUpdateSnapshot = HostSnapshot(
    state: .online,
    codexDesktopAppVersion: "26.803.81509",
    codexDesktopAppPlatform: .linux,
    codexDesktopAppUpdateProvider: .linuxAPT,
    codexDesktopAppAvailableVersion: "26.900.10000",
    codexDesktopAppUpdateAvailable: true,
    codexDesktopAppReleaseCheckedAt: appCheckedAt
)
test.require(
    CodexDesktopAppReleaseChecker.state(host: linuxAppHost, snapshot: linuxUpdateSnapshot, latestRelease: latestAppRelease) == .updateAvailable,
    "Linux desktop app release state should trust dpkg's provider-specific comparison"
)
var linuxCachedOnlySnapshot = linuxUpdateSnapshot
linuxCachedOnlySnapshot.codexDesktopAppReleaseCheckedAt = nil
test.require(
    CodexDesktopAppReleaseChecker.state(host: linuxAppHost, snapshot: linuxCachedOnlySnapshot, latestRelease: latestAppRelease) == .unavailable,
    "cached APT metadata must remain check-required until a dedicated desktop release check succeeds"
)
var failedLinuxReleaseSnapshot = linuxUpdateSnapshot
failedLinuxReleaseSnapshot.codexDesktopAppUpdateProvider = nil
failedLinuxReleaseSnapshot.codexDesktopAppAvailableVersion = nil
failedLinuxReleaseSnapshot.codexDesktopAppUpdateAvailable = nil
let mergedFailedLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: linuxUpdateSnapshot,
    previous: failedLinuxReleaseSnapshot
)
test.require(
    mergedFailedLinuxSnapshot.codexDesktopAppReleaseCheckedAt == appCheckedAt
        && mergedFailedLinuxSnapshot.codexDesktopAppUpdateProvider == nil
        && mergedFailedLinuxSnapshot.codexDesktopAppAvailableVersion == nil
        && mergedFailedLinuxSnapshot.codexDesktopAppUpdateAvailable == nil,
    "routine probes must not erase an authoritative Linux desktop release-check failure"
)
var unverifiedLinuxProbeSnapshot = linuxUpdateSnapshot
unverifiedLinuxProbeSnapshot.codexDesktopAppUpdateProvider = nil
let mergedUnverifiedLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: unverifiedLinuxProbeSnapshot,
    previous: linuxUpdateSnapshot
)
test.require(
    mergedUnverifiedLinuxSnapshot.codexDesktopAppUpdateProvider == nil
        && mergedUnverifiedLinuxSnapshot.codexDesktopAppAvailableVersion == nil
        && mergedUnverifiedLinuxSnapshot.codexDesktopAppUpdateAvailable == nil,
    "a routine probe that no longer verifies the Linux provider must invalidate a previous success"
)
var migratedPacmanProbeSnapshot = linuxUpdateSnapshot
migratedPacmanProbeSnapshot.codexDesktopAppUpdateProvider = .linuxPacman
let mergedPacmanProviderSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: migratedPacmanProbeSnapshot,
    previous: linuxUpdateSnapshot
)
test.require(
    mergedPacmanProviderSnapshot.codexDesktopAppUpdateProvider == .linuxPacman
        && mergedPacmanProviderSnapshot.codexDesktopAppAvailableVersion == nil
        && mergedPacmanProviderSnapshot.codexDesktopAppUpdateAvailable == nil
        && mergedPacmanProviderSnapshot.codexDesktopAppReleaseCheckedAt == nil,
    "a verified Linux provider migration should retain the new provider and invalidate the old candidate"
)
var transientlyOfflineLinuxProbe = HostSnapshot(
    state: .unreachable,
    detail: "Timed out"
)
transientlyOfflineLinuxProbe.codexDesktopAppPlatform = .linux
let mergedOfflineLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: transientlyOfflineLinuxProbe,
    previous: linuxUpdateSnapshot
)
test.require(
    mergedOfflineLinuxSnapshot.state == .unreachable
        && mergedOfflineLinuxSnapshot.codexDesktopAppVersion == linuxUpdateSnapshot.codexDesktopAppVersion
        && mergedOfflineLinuxSnapshot.codexDesktopAppUpdateProvider == .linuxAPT
        && mergedOfflineLinuxSnapshot.codexDesktopAppAvailableVersion == linuxUpdateSnapshot.codexDesktopAppAvailableVersion
        && mergedOfflineLinuxSnapshot.codexDesktopAppUpdateAvailable == true
        && mergedOfflineLinuxSnapshot.codexDesktopAppReleaseCheckedAt == appCheckedAt,
    "a transient disconnect should preserve the last authoritative desktop-app release result"
)
var recoveredLinuxProbe = linuxUpdateSnapshot
recoveredLinuxProbe.codexDesktopAppReleaseCheckedAt = nil
let mergedRecoveredLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: recoveredLinuxProbe,
    previous: mergedOfflineLinuxSnapshot
)
test.require(
    mergedRecoveredLinuxSnapshot.state == .online
        && mergedRecoveredLinuxSnapshot.codexDesktopAppUpdateAvailable == true
        && mergedRecoveredLinuxSnapshot.codexDesktopAppReleaseCheckedAt == appCheckedAt,
    "a same-version recovery should retain the release result preserved while offline"
)
var upgradedAfterOfflineLinuxProbe = recoveredLinuxProbe
upgradedAfterOfflineLinuxProbe.codexDesktopAppVersion = "26.900.10000"
let mergedUpgradedAfterOfflineLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: upgradedAfterOfflineLinuxProbe,
    previous: mergedOfflineLinuxSnapshot
)
test.require(
    mergedUpgradedAfterOfflineLinuxSnapshot.codexDesktopAppVersion == "26.900.10000"
        && mergedUpgradedAfterOfflineLinuxSnapshot.codexDesktopAppReleaseCheckedAt == nil
        && mergedUpgradedAfterOfflineLinuxSnapshot.codexDesktopAppAvailableVersion == nil
        && mergedUpgradedAfterOfflineLinuxSnapshot.codexDesktopAppUpdateAvailable == nil,
    "a version change discovered after recovery should invalidate the release result preserved while offline"
)
var changedLinuxInstallSnapshot = linuxUpdateSnapshot
changedLinuxInstallSnapshot.codexDesktopAppVersion = "26.900.10000"
let mergedChangedLinuxSnapshot = CodexDesktopAppSnapshotMerger.preservingReleaseCheck(
    probed: changedLinuxInstallSnapshot,
    previous: failedLinuxReleaseSnapshot
)
test.require(
    mergedChangedLinuxSnapshot.codexDesktopAppReleaseCheckedAt == nil
        && mergedChangedLinuxSnapshot.codexDesktopAppAvailableVersion == nil
        && mergedChangedLinuxSnapshot.codexDesktopAppUpdateAvailable == nil,
    "an installed desktop app version change should invalidate the previous release-check result"
)
var linuxCurrentSnapshot = linuxUpdateSnapshot
linuxCurrentSnapshot.codexDesktopAppUpdateAvailable = false
test.require(
    CodexDesktopAppReleaseChecker.state(host: linuxAppHost, snapshot: linuxCurrentSnapshot, latestRelease: latestAppRelease) == .current,
    "Linux desktop apps marked current by dpkg must not be compared with the macOS appcast"
)
var linuxUnverifiedOrderingSnapshot = linuxUpdateSnapshot
linuxUnverifiedOrderingSnapshot.codexDesktopAppUpdateAvailable = nil
test.require(
    CodexDesktopAppReleaseChecker.state(host: linuxAppHost, snapshot: linuxUnverifiedOrderingSnapshot, latestRelease: latestAppRelease) == .unavailable,
    "Fleetlight should not replace dpkg ordering with a lexical Linux version comparison"
)
let mixedReleaseSummary = CodexDesktopAppReleaseChecker.summarize(
    hosts: [appHost, linuxAppHost],
    snapshots: [appHost.id: appSnapshot, linuxAppHost.id: linuxUpdateSnapshot],
    latestRelease: latestAppRelease
)
test.require(
    mixedReleaseSummary.updateAvailableCount == 2
        && mixedReleaseSummary.macOSUpdateAvailableCount == 1
        && mixedReleaseSummary.linuxUpdateAvailableCount == 1,
    "desktop release summaries should separate macOS appcast and Linux APT updates"
)
let releaseReport = CodexDesktopAppReportBuilder.build(
    hosts: [appHost],
    snapshots: [appHost.id: appSnapshot],
    latestRelease: latestAppRelease,
    generatedAt: appCheckedAt
)
test.require(releaseReport.contains("macOS latest 26.708.10000 (build 5220)"), "Mac app reports should name the official latest release without applying it to Linux")
test.require(releaseReport.contains("update available"), "Mac app reports should mark outdated builds")

let freshnessNow = Date(timeIntervalSince1970: 10_000)
test.require(ReleaseCheckFreshness.label(checkedAt: nil, now: freshnessNow, failed: false) == "Not checked yet", "release freshness should identify missing checks")
test.require(ReleaseCheckFreshness.label(checkedAt: freshnessNow.addingTimeInterval(-45), now: freshnessNow, failed: false) == "Checked just now", "fresh release checks should read naturally")
test.require(ReleaseCheckFreshness.label(checkedAt: freshnessNow.addingTimeInterval(-125), now: freshnessNow, failed: true) == "Last attempt 2m ago", "failed release checks should label the attempt age")
test.require(ReleaseCheckFreshness.label(checkedAt: freshnessNow.addingTimeInterval(-7_200), now: freshnessNow, failed: false) == "Checked 2h ago", "older release checks should expose stale hours")

let cliUpdateAlert = CodexUpdateAlertPlanner.cliAlert(
    latestVersion: "0.145.0",
    updateCount: 2,
    lastNotifiedVersion: nil
)
test.require(cliUpdateAlert?.releaseKey == "0.145.0", "CLI update alerts should remember the published version")
test.require(cliUpdateAlert?.body.contains("2 machines") == true, "CLI update alerts should name the affected machine count")
test.require(CodexUpdateAlertPlanner.cliAlert(latestVersion: "0.145.0", updateCount: 2, lastNotifiedVersion: "0.145.0") == nil, "CLI update alerts should not repeat for the same release")
test.require(CodexUpdateAlertPlanner.cliAlert(latestVersion: "0.145.0", updateCount: 0, lastNotifiedVersion: nil) == nil, "CLI update alerts should require an outdated online machine")

let desktopUpdateAlert = CodexUpdateAlertPlanner.desktopAppAlert(
    latestRelease: latestAppRelease,
    updateCount: 1,
    lastNotifiedBuild: nil
)
test.require(desktopUpdateAlert?.releaseKey == "5220", "Mac app update alerts should deduplicate by signed build")
test.require(desktopUpdateAlert?.title == "ChatGPT macOS app update available", "macOS alerts should use the current ChatGPT product name")
test.require(desktopUpdateAlert?.body.contains("1 Mac") == true, "Mac app update alerts should name the affected Mac count")
test.require(CodexUpdateAlertPlanner.desktopAppAlert(latestRelease: latestAppRelease, updateCount: 1, lastNotifiedBuild: "5220") == nil, "Mac app update alerts should not repeat for the same build")
let linuxDesktopUpdateAlert = CodexUpdateAlertPlanner.linuxDesktopAppAlert(
    candidateVersionsByHost: ["second": "26.900.10000", "first": "26.900.10000"],
    lastNotifiedReleaseKey: nil
)
let reorderedLinuxDesktopUpdateAlert = CodexUpdateAlertPlanner.linuxDesktopAppAlert(
    candidateVersionsByHost: ["first": "26.900.10000", "second": "26.900.10000"],
    lastNotifiedReleaseKey: nil
)
test.require(linuxDesktopUpdateAlert?.releaseKey == reorderedLinuxDesktopUpdateAlert?.releaseKey, "Linux desktop alerts should have deterministic host/version release keys")
test.require(linuxDesktopUpdateAlert?.body.contains("2 Linux machines") == true, "Linux desktop alerts should identify only Linux targets")
test.require(
    CodexUpdateAlertPlanner.linuxDesktopAppAlert(
        candidateVersionsByHost: ["first": "26.900.10000", "second": "26.900.10000"],
        lastNotifiedReleaseKey: linuxDesktopUpdateAlert?.releaseKey
    ) == nil,
    "Linux desktop alerts should not repeat for the same host candidate set"
)

let updateCenterSummary = CodexUpdateCenterSummary(cliUpdateCount: 2, desktopAppUpdateCount: 1)
test.require(updateCenterSummary.totalUpdateCount == 3, "the Update Center should combine CLI and Mac app actions")
test.require(updateCenterSummary.detail == "2 CLI · 1 desktop app", "the Update Center should keep update types visible")
test.require(updateCenterSummary.confirmationTitle == "Run 3 Codex updates?", "combined updates should use a clear confirmation title")
test.require(updateCenterSummary.confirmationDetail.contains("2 CLI updates, then 1 desktop app update"), "combined updates should explain their execution order")
let emptyUpdateCenter = CodexUpdateCenterSummary(cliUpdateCount: -1, desktopAppUpdateCount: 0)
test.require(emptyUpdateCenter.totalUpdateCount == 0 && emptyUpdateCenter.detail == "No updates available", "the Update Center should clamp invalid counts and explain an empty plan")
test.require(CodexUpdateCenterSummary(cliUpdateCount: 1, desktopAppUpdateCount: 0).confirmationTitle == "Run 1 Codex update?", "single combined actions should use singular wording")

test.require(
    UpdateMachineFilter.allCases.map(\.displayName) == ["All", "Current", "Updates", "Offline", "Unknown", "Missing", "Restart"],
    "update filters should expose stable user-facing labels"
)
test.require(
    UpdateMachineFilterMatcher.matches(codexCLIState: .current, filter: .current)
        && UpdateMachineFilterMatcher.matches(codexCLIState: .updateAvailable, filter: .updates)
        && UpdateMachineFilterMatcher.matches(codexCLIState: .offline, filter: .offline)
        && UpdateMachineFilterMatcher.matches(codexCLIState: .unavailable, filter: .unknown)
        && !UpdateMachineFilterMatcher.matches(codexCLIState: .current, filter: .updates)
        && !UpdateMachineFilterMatcher.matches(codexCLIState: .offline, filter: .missing),
    "CLI filters should match the same mutually exclusive states shown by their counters"
)
test.require(
    UpdateMachineFilterMatcher.matches(desktopAppState: .current, filter: .current)
        && UpdateMachineFilterMatcher.matches(desktopAppState: .updateAvailable, filter: .updates)
        && UpdateMachineFilterMatcher.matches(desktopAppState: .offline, filter: .offline)
        && UpdateMachineFilterMatcher.matches(desktopAppState: .missing, filter: .missing)
        && UpdateMachineFilterMatcher.matches(desktopAppState: .unavailable, filter: .unknown)
        && !UpdateMachineFilterMatcher.matches(desktopAppState: .missing, filter: .unknown),
    "desktop app filters should preserve missing and unknown as distinct states"
)
let restartReadyCurrentLinux = LinuxUpdateSnapshot(state: .current, rebootRequired: true)
let unknownLinuxStates: [LinuxUpdateState] = [.notChecked, .checking, .unsupported, .failed]
test.require(
    UpdateMachineFilterMatcher.matches(linuxSnapshot: restartReadyCurrentLinux, filter: .current)
        && UpdateMachineFilterMatcher.matches(linuxSnapshot: restartReadyCurrentLinux, filter: .restart)
        && unknownLinuxStates.allSatisfy {
            UpdateMachineFilterMatcher.matches(
                linuxSnapshot: LinuxUpdateSnapshot(state: $0),
                filter: .unknown
            )
        }
        && UpdateMachineFilterMatcher.matches(
            linuxSnapshot: LinuxUpdateSnapshot(state: .updateAvailable),
            filter: .updates
        )
        && !UpdateMachineFilterMatcher.matches(linuxSnapshot: restartReadyCurrentLinux, filter: .missing),
    "Linux filters should match summary states while allowing restart to overlap package currency"
)

let command = RemoteCommandBuilder.build(services: [.tailscale, .plex, .qbitVPN])
test.require(command.hasPrefix("printf 'FLEETLIGHT_OK"), "remote command should emit the verification marker before metrics")
test.require(command.contains("CODEX=%s"), "remote command should emit Codex CLI status")
test.require(command.contains("CODEX_APP_VERSION=%s"), "remote command should emit the signed Codex desktop app version on macOS")
test.require(command.contains("CODEX_APP_PLATFORM=linux") && command.contains("CODEX_APP_PROVIDER=linux-apt"), "remote commands should identify verified Linux desktop app providers")
test.require(command.contains("dpkg --compare-versions"), "Linux desktop app probes should delegate Debian version ordering to dpkg")
test.require(command.contains("3BFA0E4AE8B8CC16A2D9BA684A3B4A566C4660E4"), "routine probes should verify the official Linux repository key before claiming its provider")
test.require(command.contains("$1 == \"pub\" { primary = 1") && command.contains("$1 == \"sub\" { primary = 0"), "routine probes should inspect every primary key while excluding subkey fingerprints")
test.require(!command.contains("{print $10; exit}"), "routine probes must not trust only the keyring's first fingerprint")
test.require(!command.contains("apt-get update"), "normal health probes must not block fleet publication on an APT metadata refresh")
test.require(command.contains("codex_app_source_schema") && command.contains("allowed[\"x-repolib-name\"]") && command.contains("stanzas == 1"), "routine probes should enforce the single-stanza canonical Deb822 allowlist")
test.require(command.contains("codex_app_secure_root_file") && command.contains("stat -c %u") && command.contains("0022"), "routine probes should trust only root-owned, non-symlink, non-writable provider files")
test.require(command.contains("\"$HOME\"/.nvm/versions/node/*/bin/codex"), "remote command should inspect every NVM Codex install with a bounded shallow glob")
test.require(command.contains("setopt NULL_GLOB"), "remote command should make an unmatched NVM glob safe under zsh")
test.require(!command.contains("find \"$HOME/.nvm/versions/node\""), "routine probes should not recursively scan the NVM tree")
test.require(command.contains("!seen[$0]++"), "remote command should avoid probing duplicate Codex paths")
test.require(command.contains("SERVICE=tailscale"), "remote command should include Tailscale")
test.require(command.contains("BackendState") && command.contains("KeyExpiry"), "Tailscale checks should inspect backend login state and key expiry")
test.require(command.contains("SERVICE=plex"), "remote command should include Plex")
test.require(command.contains("SERVICE=qbit-vpn"), "remote command should include qBittorrent VPN")
test.require(
    command.contains("qbit-tailscale-netns.service")
        && command.contains("tailscaled-qbit.service")
        && command.contains("qbittorrent-tailscale.service"),
    "qBittorrent VPN checks should verify the current protected service stack"
)
test.require(
    command.contains("qbit-tailscale-watchdog.timer")
        && command.contains("qbit-tailscale-watchdog.service")
        && command.contains("http://127.0.0.1:8080/"),
    "qBittorrent VPN checks should verify the route watchdog and Web UI"
)
test.require(command.contains("qbitvpn-netns.service"), "qBittorrent VPN checks should retain the legacy namespace fallback")
test.require(!command.contains("SERVICE=docker"), "remote command should exclude unconfigured services")
test.require(command.range(of: "SERVICE=tailscale")!.lowerBound < command.range(of: "os=$(uname -s)")!.lowerBound, "service checks should launch before slower platform facts")
test.require(command.hasSuffix("wait"), "remote command should wait for all concurrent fact and service checks")
test.requireValidShell(command, "remote health command should remain valid POSIX shell")
test.require(
    command.contains("CLAUDE=") && command.contains("FAILED_UNITS=") && command.contains("BATTERY_STATE=") && command.contains("TOP=") && command.contains("vm.swapusage"),
    "remote health command should collect Claude CLI versions, failed units, battery, busiest process and swap"
)

// Agent quota parsing (shared with fleetlight-linux's agents.py)
let codexLimits: [String: Any] = [
    "planType": "pro",
    "primary": ["usedPercent": 12.4, "windowDurationMins": 300, "resetsAt": 1_760_000_000],
    "secondary": ["usedPercent": 61, "windowDurationMins": 10080, "resetsAt": 1_760_300_000],
]
let codexWindows = AgentQuotaParser.codexWindows(rateLimits: codexLimits)
let codexAllowance = CodexAllowance(result: [
    "rateLimitResetCredits": ["availableCount": 3, "credits": [["id": "one-of-three"]]] as [String: Any],
    "rateLimits": ["credits": ["unlimited": false, "hasCredits": true, "balance": "12345.6789000"] as [String: Any]]
])
test.require(codexAllowance?.resets == 3 && codexAllowance?.credits?.formatted(locale: Locale(identifier: "en_US")) == "12,345.68",
             "Codex uses the complete reset count and formats its fractional credit balance")
let zeroAllowance = CodexAllowance(result: try JSONSerialization.jsonObject(with: Data(
    #"{"rateLimitResetCredits":{"availableCount":0,"credits":null},"rateLimits":{"credits":{"balance":0,"hasCredits":false}}}"#.utf8
)) as! [String: Any])
test.require(zeroAllowance?.resets == 0 && zeroAllowance?.credits == .balance(0), "Reported zeros are real balances")
let unlimitedAllowance = CodexAllowance(result: ["rateLimits": ["credits": ["unlimited": true, "balance": "0"] as [String: Any]]])
test.require(unlimitedAllowance?.resets == nil && unlimitedAllowance?.credits == .unlimited, "Unlimited credits override the balance")
test.require(CodexAllowance(result: ["rateLimitResetCredits": ["availableCount": 1]])?.resets == 1
             && CodexAllowance(result: ["rateLimits": codexLimits]) == nil,
             "Reset counts and windows are independent and older clients omit balances")
let invalidAllowance = CodexAllowance(result: ["rateLimitResetCredits": ["availableCount": false],
                                             "rateLimits": ["credits": ["balance": "nan"]]])
test.require(invalidAllowance == nil && CodexAllowance(result: ["rateLimitResetCredits": ["availableCount": -2],
                                                               "rateLimits": ["credits": ["balance": true]]]) == nil,
             "Malformed balances must not be presented as numbers")
test.require(CodexAllowance.Credits.balance(0.002).formatted(locale: Locale(identifier: "en_US")) == "<0.01",
             "A small positive credit balance must not be shown as zero")
let expiryNow = AgentQuotaParser.date(fromISO: "2026-12-01T12:00:00Z")!
let athensZone = TimeZone(identifier: "Europe/Athens")!
let resetDeadline = AgentQuotaParser.date(fromISO: "2026-12-20T09:30:00Z")!
let resetSeconds = Int(resetDeadline.timeIntervalSince1970)
let nextYearSeconds = Int(AgentQuotaParser.date(fromISO: "2027-01-03T11:00:00Z")!.timeIntervalSince1970)
func sampleResets(_ count: Int, _ details: [[String: Any]]) -> CodexAllowance? {
    CodexAllowance(result: ["rateLimitResetCredits": ["availableCount": count, "credits": details] as [String: Any]])
}
let expiringReset: [String: Any] = ["status": "available", "expiresAt": resetSeconds]
let singleGrant = sampleResets(1, [expiringReset, ["status": "redeemed", "expiresAt": resetSeconds - 60]])
test.require(singleGrant?.resetExpiry(at: expiryNow, timeZone: athensZone)?.label == "Expires 20 Dec 11:30",
             "Only an available banked reset supplies a deadline, displayed in local time")
test.require(singleGrant?.resetsLeft(at: resetDeadline) == 0 && singleGrant?.resetExpiry(at: resetDeadline) == nil,
             "A reset stops being available at its deadline, even between quota polls")
let mixedGrants = sampleResets(5, [["status": "available", "expiresAt": nextYearSeconds], expiringReset, expiringReset,
                                  ["status": "available", "expiresAt": NSNull()]])
let mixedExpiry = mixedGrants?.resetExpiry(at: expiryNow, timeZone: athensZone)
test.require(mixedExpiry?.label == "2 expire 20 Dec 11:30" && mixedExpiry?.help.contains("3 January 2027") == true
             && mixedExpiry?.help.contains("No expiry for 1") == true && mixedExpiry?.help.split(separator: "\n").count == 3,
             "List only confirmed reset details in the tooltip when the provider caps the list")
test.require(mixedGrants?.resetsLeft(at: resetDeadline) == 3
             && mixedGrants?.resetExpiry(at: resetDeadline, timeZone: athensZone)?.label == "1 expires 3 Jan 2027 13:00",
             "Roll forward to the next date without losing omitted or non-expiring resets")
test.require(sampleResets(1, [["status": "available", "expiresAt": NSNull()]])?.resetExpiry(at: expiryNow)?.label == "No expiry"
             && codexAllowance?.resetExpiry(at: expiryNow) == nil,
             "Only explicit null on a reset confirms it does not expire")
let malformedGrants = sampleResets(4, [["status": "available", "expiresAt": true], ["status": "available", "expiresAt": -1],
                                       ["status": "available", "expiresAt": 1_800_000_000_000], ["status": "available"]])
test.require(malformedGrants?.resetsLeft(at: expiryNow) == 4 && malformedGrants?.resetExpiry(at: expiryNow) == nil,
             "Invalid and missing timestamps cannot age out an available reset")
test.require(zeroAllowance?.resetExpiry(at: expiryNow) == nil && zeroAllowance?.creditExpiry(at: expiryNow) == nil
             && unlimitedAllowance?.creditExpiry(at: expiryNow) == nil, "Zero and unlimited balances need no expiry labels")
let separateDates = CodexAllowance(result: [
    "rateLimitResetCredits": ["availableCount": 1, "credits": [expiringReset]] as [String: Any],
    "rateLimits": ["primary": ["resetsAt": resetSeconds + 60], "credits": ["balance": "42"]]
])
test.require(separateDates?.credits == .balance(42) && separateDates?.creditExpiry(at: expiryNow) == nil
             && separateDates?.resetExpiry(at: expiryNow, timeZone: athensZone)?.label == "Expires 20 Dec 11:30",
             "Keep the credit balance and banked reset date visible without a credit expiry line")
let datedCredits = CodexAllowance(result: ["rateLimits": ["credits": ["balance": 42, "expiresAt": nextYearSeconds]]])
test.require(datedCredits?.creditExpiry(at: expiryNow, timeZone: athensZone)?.label == "Expires 3 Jan 2027 13:00",
             "An explicit balance deadline is independent of banked resets")
test.require(
    codexWindows.map(\.label) == ["5h", "weekly"] && codexWindows.map(\.remainingPercent) == [88, 39]
        && codexWindows[1].resetAt == Date(timeIntervalSince1970: 1_760_300_000),
    "Codex rate limits should become 5h and weekly windows with remaining percentages"
)
test.require(AgentQuotaParser.windowLabel(minutes: 1440) == "daily" && AgentQuotaParser.windowLabel(minutes: 120) == "2h" && AgentQuotaParser.windowLabel(minutes: nil) == "window", "window labels")
test.require(
    AgentQuotaParser.codexProductName(subscription: ["entitlement": ["subscription_plan": "chatgptprolite"]]) == "Pro $100"
        && AgentQuotaParser.codexRenewal(subscription: ["entitlement": ["cancels_at": "2026-11-13T00:00:00Z"]])?.ends == true
        && AgentQuotaParser.codexRenewal(subscription: ["entitlement": ["renews_at": "2026-11-13T00:00:00Z"]])?.ends == false,
    "Codex subscription payloads should name the product and the renewal"
)
let claudeUsage: [String: Any] = [
    "five_hour": ["utilization": 20, "resets_at": "2026-10-15T03:00:00Z"],
    "seven_day": ["utilization": 55.5, "resets_at": "2026-10-20T14:42:00Z"],
    "limits": [["kind": "weekly_scoped", "percent": 10, "resets_at": "2026-10-20T14:42:00Z", "scope": ["model": ["display_name": "Fable"]]]],
]
let claudeWindows = AgentQuotaParser.claudeWindows(usage: claudeUsage)
test.require(
    claudeWindows.map(\.label) == ["5h", "weekly", "weekly Fable"] && claudeWindows.map(\.remainingPercent) == [80, 44, 90],
    "Claude usage should become shared windows plus model-scoped weekly windows"
)
test.require(
    AgentQuotaParser.claudePlanName(subscription: "max", tier: "default_claude_max_20x") == "Max 20x $200"
        && AgentQuotaParser.claudePlanName(subscription: "claude_pro", tier: nil) == "Pro $20"
        && AgentQuotaParser.claudePlanName(subscription: nil, tier: nil) == nil,
    "Claude plan names"
)
let claudeCredentialJSON = Data(#"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-test","expiresAt":1760000000000,"subscriptionType":"max","rateLimitTier":"default_claude_max_5x"}}"#.utf8)
let claudeCredentials = ClaudeCredentials.parse(claudeCredentialJSON)
test.require(
    claudeCredentials?.accessToken == "sk-ant-oat01-test" && claudeCredentials?.rateLimitTier == "default_claude_max_5x"
        && claudeCredentials?.isExpired(now: Date(timeIntervalSince1970: 1_760_000_001)) == true
        && claudeCredentials?.isExpired(now: Date(timeIntervalSince1970: 1_759_000_000)) == false
        && ClaudeCredentials.parse(Data("{}".utf8)) == nil,
    "Claude Code keychain credentials should parse and report expiry"
)
test.require(CodexAuth.parse(Data(#"{"tokens":{"access_token":"t","account_id":"a"}}"#.utf8))?.accountID == "a" && CodexAuth.parse(Data("{}".utf8)) == nil, "Codex auth.json parsing")
let renewal = AgentQuotaParser.claudeRenewal(
    profile: ["organization": ["subscription_status": "active", "subscription_created_at": "2026-01-31T10:00:00Z"]],
    now: Date(timeIntervalSince1970: 1_791_536_000) // 2026-10-09
)
test.require(renewal?.estimated == true && renewal.map { Calendar(identifier: .gregorian).component(.month, from: $0.at) } == 10, "Claude renewal is the subscription start day in the coming month")
let quotaDescription = AgentQuotaParser.describe(
    AgentQuotaWindow(label: "5h", remainingPercent: 88, resetAt: Date(timeIntervalSince1970: 1_760_007_200)),
    now: Date(timeIntervalSince1970: 1_760_000_000)
)
test.require(quotaDescription.hasPrefix("88% 5h · 2h · "), "window descriptions carry the countdown: \(quotaDescription)")
let quotaFeed = MobileFeedDocument(
    observer: MobileFeedObserver(id: "test", name: "Test", appVersion: "4.55.3"),
    summary: MobileFeedSummary(total: 0, online: 0, offline: 0, accessIssues: 0, slowConnections: 0, alerts: 0, updatesAvailable: 0, restartRequired: 0),
    hosts: [],
    agentQuotas: [AgentQuota(id: "codex", name: "Codex", isAvailable: true, plan: "Pro $100", remainingPercent: 88, detail: "88% 5h", windows: codexWindows, codexAllowance: codexAllowance)]
)
if let encodedQuotaFeed = try? MobileFeedCodec.encode(quotaFeed), let decodedQuotaFeed = try? MobileFeedCodec.decode(encodedQuotaFeed) {
    test.require(decodedQuotaFeed.agentQuotas?.first?.plan == "Pro $100" && decodedQuotaFeed.agentQuotas?.first?.windows.count == 2, "agent quotas round-trip through the mobile feed")
    test.require(decodedQuotaFeed.agentQuotas?.first?.codexAllowance == nil && !String(decoding: encodedQuotaFeed, as: UTF8.self).contains("12345.6789"),
                 "Codex balances stay on the Mac")
} else {
    test.require(false, "mobile feed with agent quotas should encode and decode")
}
let claudeVersion = ProbeParser.preferredClaudeVersion(["unavailable", "2.1.300 (Claude Code)"])
test.require(claudeVersion == "2.1.300" && ProbeParser.preferredClaudeVersion(["not-installed"]) == nil, "Claude CLI version lines should reduce to the version number")
let tailscaleCommand = TailscaleServiceProbe.shellCommand()
test.requireValidShell(tailscaleCommand, "Tailscale health checks should remain valid POSIX shell")
@MainActor
func tailscaleProbeOutput(json: String, exitCode: Int = 0) -> String {
    test.shellOutput(
        """
        tailscale() {
          cat <<'FLEETLIGHT_TAILSCALE_JSON'
        \(json)
        FLEETLIGHT_TAILSCALE_JSON
          return \(exitCode)
        }
        \(tailscaleCommand)
        """,
        "Tailscale health probe should execute"
    )
}
let tailscaleNeedsLogin = tailscaleProbeOutput(json: #"{"BackendState":"NeedsLogin","Self":{"KeyExpiry":null}}"#)
test.require(
    tailscaleNeedsLogin.contains("SERVICE=tailscale|stopped|Sign in required")
        && !tailscaleNeedsLogin.contains("|healthy|"),
    "a successful Tailscale status command must not report NeedsLogin as healthy"
)
let tailscaleExpired = tailscaleProbeOutput(json: #"{"BackendState":"Running","Self":{"KeyExpiry":"2020-01-01T00:00:00Z"}}"#)
test.require(tailscaleExpired.contains("SERVICE=tailscale|stopped|Login expired"), "an expired Tailscale key should require attention even before the backend changes state")
let tailscaleSoonDate = ISO8601DateFormatter().string(from: Date().addingTimeInterval(24 * 60 * 60))
let tailscaleSoon = tailscaleProbeOutput(json: "{\"BackendState\":\"Running\",\"Self\":{\"KeyExpiry\":\"\(tailscaleSoonDate)\"}}")
test.require(tailscaleSoon.contains("SERVICE=tailscale|degraded|Login expires within 7 days"), "an imminent Tailscale key expiry should warn before connectivity is lost")
let tailscaleHealthy = tailscaleProbeOutput(json: #"{"BackendState":"Running","Self":{"KeyExpiry":"2099-01-01T00:00:00Z"}}"#)
test.require(tailscaleHealthy.contains("SERVICE=tailscale|healthy|Connected"), "a running Tailscale backend with a valid key should remain healthy")
let udacityProbeCommand = RemoteCommandBuilder.build(services: [.udacity])
test.require(udacityProbeCommand.contains("/fleetlight-status"), "Udacity monitoring should use the bounded cached health endpoint")
test.require(!udacityProbeCommand.contains("8765/status"), "routine fleet refreshes should not rebuild the full Udacity dashboard snapshot")
let udacityCommand = UdacityServiceProbe.shellCommand()
test.requireValidShell(udacityCommand, "Udacity health checks should remain valid POSIX shell")
@MainActor
func udacityProbeOutput(json: String, exitCode: Int = 0) -> String {
    test.shellOutput(
        """
        curl() {
          cat <<'FLEETLIGHT_UDACITY_JSON'
        \(json)
        FLEETLIGHT_UDACITY_JSON
          return \(exitCode)
        }
        \(udacityCommand)
        """,
        "Udacity health probe should execute"
    )
}
let udacityQueueOff = udacityProbeOutput(json: #"{"ok":false,"on":false,"stale":false,"checkedAt":"2026-10-27T07:02:39.817Z","cacheAgeMilliseconds":7900}"#)
test.require(udacityQueueOff.contains("SERVICE=udacity|healthy|Queue off"), "a queue that is switched off is the normal idle state, not a fleet alert")
let udacityQueueOn = udacityProbeOutput(json: #"{"ok":true,"on":true,"stale":false}"#)
test.require(udacityQueueOn.contains("SERVICE=udacity|healthy|Queue on"), "a healthy running queue should stay healthy")
let udacityQueueOnUnhealthy = udacityProbeOutput(json: #"{"ok":false,"on":true,"stale":false}"#)
test.require(udacityQueueOnUnhealthy.contains("SERVICE=udacity|degraded|Queue on, needs attention"), "an unhealthy running queue should still require attention")
let udacityStale = udacityProbeOutput(json: #"{"ok":false,"on":false,"stale":true}"#)
test.require(udacityStale.contains("SERVICE=udacity|degraded|Status cache stale"), "a stale status cache should require attention even when the queue is off")
let udacityDown = udacityProbeOutput(json: "", exitCode: 7)
test.require(udacityDown.contains("SERVICE=udacity|stopped|Status endpoint unavailable"), "an unreachable status endpoint should report the service stopped")
let udacityAir = udacityProbeOutput(json: #"{"ok":true,"on":true,"reviewServer":"airspiros","stale":false}"#)
test.require(udacityAir == "SERVICE=udacity|healthy|Queue on · AirSpiros\n", "a forwarded queue should name the Air as the reviewer")
let udacityMini = udacityProbeOutput(json: #"{"on":false,"ok":false,"reviewServer": "macmini"}"#)
test.require(udacityMini == "SERVICE=udacity|healthy|Queue off · Mac mini\n", "an idle queue should identify the selected reviewer")
let udacityDegradedAir = udacityProbeOutput(json: #"{"on":true,"ok":false,"reviewServer":"airspiros"}"#)
test.require(udacityDegradedAir == "SERVICE=udacity|degraded|Queue on, needs attention · AirSpiros\n", "reviewer details must preserve queue warnings")
let udacityStaleMini = udacityProbeOutput(json: #"{"on":false,"stale":true,"reviewServer":"macmini"}"#)
test.require(udacityStaleMini == "SERVICE=udacity|degraded|Status cache stale · Mac mini\n", "stale health still takes precedence over idle")
let udacityUnknown = udacityProbeOutput(json: #"{"ok":true,"on":true,"reviewServer":"airspiros|other"}"#)
test.require(udacityUnknown == udacityQueueOn && udacityQueueOn == "SERVICE=udacity|healthy|Queue on\n", "unknown or omitted reviewers should preserve the legacy detail")

let sshArguments = SSHCommandArguments.build(
    routeAlias: "example-route",
    command: "printf ready",
    connectTimeout: 5,
    serverAliveInterval: 15,
    serverAliveCountMax: 2
)
let sshOptions = sshArguments.joined(separator: " ")
test.require(Array(sshArguments.suffix(3)) == ["--", "example-route", "printf ready"], "pooled SSH arguments should terminate options and preserve the route and remote command")
test.require(sshOptions.contains("ControlMaster=auto") && sshOptions.contains("ControlPersist=120"), "routine SSH should reuse a short-lived connection pool")
test.require(sshOptions.contains("ForwardAgent=no") && sshOptions.contains("ClearAllForwardings=yes"), "background SSH pooling should disable inherited forwarding")
test.require(sshOptions.contains("ServerAliveInterval=15") && sshOptions.contains("ServerAliveCountMax=2"), "all pooled operations should share safe transport keepalives")
if let controlPath = SSHMultiplexing.controlPathPattern() {
    let expandedLength = controlPath.replacingOccurrences(of: "%C", with: String(repeating: "a", count: 40)).utf8.count
    test.require(expandedLength < 104, "the expanded SSH control socket path should remain below the macOS limit")
    let directory = URL(fileURLWithPath: controlPath).deletingLastPathComponent().path
    let attributes = try FileManager.default.attributesOfItem(atPath: directory)
    test.require(attributes[.type] as? FileAttributeType == .typeDirectory, "the SSH control path should use a real directory")
    test.require((attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(), "the SSH control directory should belong to the running user")
    test.require((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700, "the SSH control directory should be private")
    let retireArguments = SSHMultiplexing.retireArguments(routeAlias: "example-route") ?? []
    test.require(retireArguments.contains("-O") && retireArguments.contains("exit"), "background validation should explicitly retire an existing pooled connection")
    test.require(Array(retireArguments.suffix(2)) == ["--", "example-route"], "pool retirement should preserve the configured route alias")
}
test.require(SSHMultiplexing.retirementSucceeded(CommandResult(exitCode: 0, stdout: "", stderr: "", elapsedMilliseconds: 4, timedOut: false)), "a confirmed control-master exit may establish a new validated pool")
test.require(!SSHMultiplexing.retirementSucceeded(CommandResult(exitCode: 255, stdout: "", stderr: "missing socket", elapsedMilliseconds: 4, timedOut: false)), "a failed control-master exit should force unpooled validation")
test.require(!SSHMultiplexing.retirementSucceeded(CommandResult(exitCode: -1, stdout: "", stderr: "", elapsedMilliseconds: 2_000, timedOut: true)), "a timed-out control-master exit should force unpooled validation")
let unpooledSSH = SSHCommandArguments.build(
    routeAlias: "example-route",
    command: "true",
    connectTimeout: 5,
    serverAliveInterval: 15,
    serverAliveCountMax: 2,
    multiplex: false
)
test.require(unpooledSSH.joined(separator: " ").contains("ControlMaster=no"), "unpooled operations should override user SSH multiplexing settings")
test.require(!unpooledSSH.joined(separator: " ").contains("ControlMaster=auto"), "unpooled operations should never join Fleetlight's connection pool")
do {
    let muxFailure = "mux_client_request_session: send fds failed"
    func retryProbe(_ stderr: String, stdout: String = "", timedOut: Bool = false) -> Bool {
        SSHMultiplexing.shouldRetryProbeUnpooled(CommandResult(exitCode: 255, stdout: stdout, stderr: stderr,
                                                              elapsedMilliseconds: 12, timedOut: timedOut))
    }
    test.require(retryProbe(muxFailure), "retry the read-only probe directly when the local SSH socket cannot pass descriptors")
    test.require(!retryProbe("Permission denied (publickey)") && !retryProbe(muxFailure, stdout: "FLEETLIGHT_OK\n")
                 && !retryProbe(muxFailure, timedOut: true), "do not retry authentication failures, started commands or timeouts")
}

let noCodexResult = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_OK\nCODEX=not-installed\n",
    stderr: "",
    elapsedMilliseconds: 20,
    timedOut: false
)
test.require(ProbeParser.snapshot(from: noCodexResult).codexVersion == "Not installed", "missing Codex CLI should be explicit instead of unknown")

let latestCodexJSON = #"{"version":"0.144.3"}"#
test.require(CodexReleaseChecker.latestVersion(fromRegistryJSON: latestCodexJSON) == "0.144.3", "npm latest metadata should expose the published Codex version")
let freshReleaseRequest = ReleaseFeedRequestBuilder.make(
    url: URL(string: "https://example.invalid/releases")!,
    accept: "application/json"
)
test.require(
    freshReleaseRequest.cachePolicy == .reloadIgnoringLocalCacheData
        && freshReleaseRequest.value(forHTTPHeaderField: "Accept") == "application/json"
        && freshReleaseRequest.value(forHTTPHeaderField: "Cache-Control") == "no-cache"
        && freshReleaseRequest.value(forHTTPHeaderField: "Pragma") == "no-cache",
    "explicit release checks should bypass URLSession caches and request upstream revalidation"
)
test.require(CodexReleaseChecker.latestVersion(fromRegistryJSON: #"{"version":"v0.145.0"}"#) == "0.145.0", "published Codex versions should normalize an optional v prefix")
test.require(CodexReleaseChecker.latestVersion(fromRegistryJSON: #"{"version":"invalid"}"#) == nil, "invalid registry versions should be rejected")
test.require(CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.144.2", latestVersion: "0.144.3"), "older Codex installations should show an available update")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.144.3", latestVersion: "0.144.3"), "the published Codex version should be reported as current")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.145.0-alpha.1", latestVersion: "0.144.3"), "newer prerelease installations should not be offered a downgrade")
test.require(CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.145.0-alpha.1", latestVersion: "0.145.0"), "a stable release should supersede the matching prerelease")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "Not installed", latestVersion: "0.144.3"), "non-version installation states should not produce false update badges")
test.require(CodexUpdateResultReconciler.recordedVersion(inDetail: "Codex 0.156.1 is current") == "0.156.1", "a saved Codex result should expose the version it recorded")
test.require(CodexUpdateResultReconciler.recordedVersion(inDetail: "Codex update completed") == nil, "a saved result without a version cannot be compared")
test.require(CodexUpdateResultReconciler.isSuperseded(detail: "Codex 0.156.1 is current", installedVersion: "0.164.0"), "a newer installed Codex should supersede the saved result")
test.require(!CodexUpdateResultReconciler.isSuperseded(detail: "Codex 0.164.0 is current", installedVersion: "0.164.0"), "a saved result matching the installed Codex is still accurate")
test.require(!CodexUpdateResultReconciler.isSuperseded(detail: "Codex 0.164.0 is current", installedVersion: "0.156.1"), "an older installed Codex does not supersede the saved result")
test.require(!CodexUpdateResultReconciler.isSuperseded(detail: "Codex 0.156.1 is current", installedVersion: "Not installed"), "non-version installation states should not retire saved results")
let supersededDetail = CodexUpdateResultReconciler.supersededDetail(installedVersion: "0.164.0")
test.require(supersededDetail.hasPrefix("Codex 0.164.0 is current") && CodexUpdateResultReconciler.isSupersededDetail(supersededDetail), "a superseded result should read as the live version and be recognisable as retired")
test.require(CodexReleaseChecker.isComparableVersion("codex-cli 0.144.3"), "reported Codex CLI versions should be recognized as comparable")
test.require(!CodexReleaseChecker.isComparableVersion("Unavailable"), "non-version Codex states should not be treated as comparable")
test.require(
    CodexUpdateFailureReconciler.verifiedCurrentDetail(
        installedVersion: "0.144.3",
        latestVersion: "0.144.3",
        isOnline: true,
        releaseCheckFailed: false
    ) == "Codex 0.144.3 is current · prior update warning cleared",
    "a live current Codex version should clear a stale update failure"
)
test.require(
    CodexUpdateFailureReconciler.verifiedCurrentDetail(
        installedVersion: "0.144.2",
        latestVersion: "0.144.3",
        isOnline: true,
        releaseCheckFailed: false
    ) == nil,
    "an outdated Codex version must keep its update failure"
)
test.require(
    CodexUpdateFailureReconciler.verifiedCurrentDetail(
        installedVersion: "0.144.3",
        latestVersion: "0.144.3",
        isOnline: false,
        releaseCheckFailed: false
    ) == nil,
    "an offline machine must not clear an update failure"
)
test.require(
    CodexUpdateFailureReconciler.verifiedCurrentDetail(
        installedVersion: "0.144.3",
        latestVersion: "0.144.3",
        isOnline: true,
        releaseCheckFailed: true
    ) == nil,
    "a failed release check must not clear an update failure from stale release data"
)
let codexResultNow = Date(timeIntervalSince1970: 2_000_000)
test.require(
    CodexUpdateResultPresentation.summary(
        verifiedCount: 2,
        offlineCount: 0,
        failedCount: 1,
        pendingCount: 0,
        finishedAt: codexResultNow.addingTimeInterval(-125),
        now: codexResultNow
    ) == "Finished 2m ago · 2 verified · 1 failed",
    "completed Codex results should expose their age and outcome"
)
test.require(
    CodexUpdateResultPresentation.summary(
        verifiedCount: 0,
        offlineCount: 1,
        failedCount: 0,
        pendingCount: 0,
        finishedAt: nil,
        now: codexResultNow
    ) == "Previous result · 1 offline",
    "legacy Codex results without a completion time should still read as historical"
)
test.require(
    CodexUpdateResultPresentation.summary(
        verifiedCount: 0,
        offlineCount: 0,
        failedCount: 0,
        pendingCount: 0,
        finishedAt: codexResultNow,
        now: codexResultNow
    ) == nil,
    "empty Codex results should not create a historical banner"
)

let codexPlannerHosts = [
    FleetHost(id: "outdated", displayName: "Outdated", systemImage: "desktopcomputer"),
    FleetHost(id: "current", displayName: "Current", systemImage: "desktopcomputer"),
    FleetHost(id: "offline", displayName: "Offline", systemImage: "desktopcomputer"),
    FleetHost(id: "missing", displayName: "Missing", systemImage: "desktopcomputer"),
]
let codexPlannerSnapshots = [
    "outdated": HostSnapshot(state: .online, codexVersion: "0.144.2"),
    "current": HostSnapshot(state: .online, codexVersion: "0.144.3"),
    "offline": HostSnapshot(state: .unreachable, codexVersion: "0.140.0"),
    "missing": HostSnapshot(state: .online, codexVersion: "Not installed"),
]
let codexAvailableHosts = CodexUpdatePlanner.availableHosts(
    hosts: codexPlannerHosts,
    snapshots: codexPlannerSnapshots,
    latestVersion: "0.144.3"
)
test.require(codexAvailableHosts.map(\.id) == ["outdated"], "smart Codex updates should target only outdated online machines")
test.require(
    CodexUpdatePlanner.availableHosts(
        hosts: codexPlannerHosts,
        snapshots: codexPlannerSnapshots,
        latestVersion: nil
    ).isEmpty,
    "smart Codex updates should wait until the latest stable version is known"
)

test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: codexPlannerSnapshots["outdated"]!,
        latestVersion: "0.144.3"
    ) == .updateAvailable,
    "the Codex dashboard should classify older online installations as updateable"
)
test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: codexPlannerSnapshots["current"]!,
        latestVersion: "0.144.3"
    ) == .current,
    "the Codex dashboard should classify matching versions as current"
)
test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: HostSnapshot(state: .online, codexVersion: "0.145.0"),
        latestVersion: "0.144.3"
    ) == .current,
    "the Codex dashboard should not offer a downgrade to newer installations"
)
test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: codexPlannerSnapshots["offline"]!,
        latestVersion: "0.144.3"
    ) == .offline,
    "the Codex dashboard should keep connection failures separate from version state"
)
test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: codexPlannerSnapshots["missing"]!,
        latestVersion: "0.144.3"
    ) == .unavailable,
    "the Codex dashboard should identify missing installations as unavailable"
)
test.require(
    CodexFleetVersionAnalyzer.state(
        snapshot: codexPlannerSnapshots["current"]!,
        latestVersion: nil
    ) == .unavailable,
    "the Codex dashboard should avoid claiming current status before a release check"
)
let codexFleetVersionSummary = CodexFleetVersionAnalyzer.summarize(
    hosts: codexPlannerHosts,
    snapshots: codexPlannerSnapshots,
    latestVersion: "0.144.3"
)
test.require(
    codexFleetVersionSummary == CodexFleetVersionSummary(
        currentCount: 1,
        updateAvailableCount: 1,
        offlineCount: 1,
        unavailableCount: 1
    ),
    "the Codex dashboard summary should count every configured machine exactly once"
)

let retryableCodexHostIDs = CodexUpdateRecoveryPlanner.retryHostIDs(
    orderedHostIDs: ["offline", "current", "failed", "outdated"],
    problemHostIDs: ["offline", "failed"],
    onlineHostIDs: ["current", "failed", "outdated"]
)
test.require(retryableCodexHostIDs == ["failed"], "Codex recovery should retry only problem machines that are currently online")
test.require(
    CodexUpdateRecoveryPlanner.retryHostIDs(
        orderedHostIDs: ["failed", "offline"],
        problemHostIDs: ["failed", "offline"],
        onlineHostIDs: []
    ).isEmpty,
    "Codex recovery should keep unreachable problems pending instead of retrying them immediately"
)

let codexUpdateCommand = CodexUpdateCommandBuilder.build()
test.require(codexUpdateCommand.hasPrefix("printf 'FLEETLIGHT_CODEX_UPDATE"), "Codex updater should emit a verification marker before changing anything")
test.require(codexUpdateCommand.contains("$shell_bin\" -ic 'codex update'"), "Codex updater should honor interactive-shell functions and wrappers")
test.require(codexUpdateCommand.contains("FLEETLIGHT_PATH="), "Codex updater should capture the interactive PATH for executable fallback")
test.require(codexUpdateCommand.contains("[ -x \"$directory/codex\" ]"), "Codex updater should reject non-executable aliases and shell function names")
test.require(codexUpdateCommand.contains("\"$codex_bin\" update"), "Codex updater should retain a direct executable fallback")
test.require(
    codexUpdateCommand.contains("UPDATE_MODE:mise")
        && codexUpdateCommand.contains("mise_codex_bin=$(\"$mise_bin\" which codex")
        && codexUpdateCommand.contains("\"$mise_bin\" install -y \"codex@$target_version\"")
        && codexUpdateCommand.contains("\"$mise_bin\" reshim"),
    "Codex updater should recognize and update mise-managed installations through mise"
)
test.require(
    codexUpdateCommand.contains("npm view @openai/codex version")
        && codexUpdateCommand.contains("[ \"$active_version\" = \"$target_version\" ]")
        && !codexUpdateCommand.contains("mise use --global"),
    "mise updates should use a validated npm release, verify the active version, and preserve the user's config"
)

let successfulCodexUpdate = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_UPDATE\nBEFORE_VERSION:0.137.0\nACTIVE_VERSION:0.144.2\nUPDATE:ok\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 1_250,
    timedOut: false
)
let successfulCodexOutcome = CodexUpdateParser.outcome(from: successfulCodexUpdate)
test.require(successfulCodexOutcome.succeeded, "verified Codex updates should succeed")
test.require(successfulCodexOutcome.activeVersion == "0.144.2", "verified Codex updates should report the active version")

let successfulMiseCodexUpdate = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_UPDATE\nBEFORE_VERSION:0.153.2\nUPDATE_MODE:mise\nTARGET_VERSION:0.153.3\nACTIVE_VERSION:0.153.3\nUPDATE:ok\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 14_000,
    timedOut: false
)
let successfulMiseCodexOutcome = CodexUpdateParser.outcome(from: successfulMiseCodexUpdate)
test.require(
    successfulMiseCodexOutcome.succeeded && successfulMiseCodexOutcome.activeVersion == "0.153.3",
    "verified mise-managed Codex updates should report the activated target version"
)

let missingCodexUpdate = CommandResult(
    exitCode: 2,
    stdout: "FLEETLIGHT_CODEX_UPDATE\nUPDATE:missing\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
test.require(CodexUpdateParser.outcome(from: missingCodexUpdate).detail == "Codex is not installed", "missing Codex should have a clear update failure")

let timedOutCodexUpdate = CommandResult(
    exitCode: 15,
    stdout: "FLEETLIGHT_CODEX_UPDATE\n",
    stderr: "",
    elapsedMilliseconds: 300_000,
    timedOut: true
)
test.require(CodexUpdateParser.outcome(from: timedOutCodexUpdate).detail == "Update timed out", "Codex update timeouts should be explicit")

let offlineCodexUpdate = CommandResult(
    exitCode: 255,
    stdout: "",
    stderr: "ssh: connect to host example port 22: Connection timed out",
    elapsedMilliseconds: 12_000,
    timedOut: false
)
let offlineCodexOutcome = CodexUpdateParser.outcome(from: offlineCodexUpdate)
test.require(offlineCodexOutcome.status == .offline, "SSH connection failures should be separate from updater failures")
test.require(offlineCodexOutcome.detail == "Offline — SSH timed out", "offline Codex updates should explain the connection problem")

let linuxCheckCommand = LinuxUpdateCheckCommandBuilder.build()
test.require(linuxCheckCommand.hasPrefix("printf 'FLEETLIGHT_LINUX_UPDATE_CHECK"), "Linux checks should emit a verification marker")
test.require(linuxCheckCommand.contains("refresh_metadata=1"), "manual Linux checks should refresh package metadata")
test.require(linuxCheckCommand.contains("apt-get -o APT::Update::Error-Mode=any update"), "Linux checks should fail closed on every APT metadata download error")
test.require(linuxCheckCommand.contains("dpkg --audit"), "apt checks should detect incomplete package configuration even when no upgrades remain")
test.require(linuxCheckCommand.contains("STATUS:package-state-broken"), "broken apt package state should use a distinct structured status")
test.require(linuxCheckCommand.contains("ERROR:Package configuration is incomplete"), "apt package health failures should emit a concise privacy-safe error")
test.require(linuxCheckCommand.contains("snap refresh --list"), "Linux checks should include available Snap versions")
test.require(linuxCheckCommand.contains("flatpak remote-ls --updates"), "Linux checks should include available Flatpak versions")
test.require(linuxCheckCommand.contains("STATUS:package-check-failed"), "apt availability queries should fail closed instead of reporting a false current state")
test.require(linuxCheckCommand.contains("STATUS:snap-check-failed"), "Snap availability queries should fail closed instead of reporting zero updates")
test.require(linuxCheckCommand.contains("STATUS:flatpak-user-check-failed") && linuxCheckCommand.contains("STATUS:flatpak-system-check-failed"), "Flatpak availability queries should fail closed for both installations")
test.require(linuxCheckCommand.contains("CHECKUPDATES_DB=") && linuxCheckCommand.contains("checkupdates --nocolor"), "pacman checks should use isolated refreshed metadata")
test.require(!linuxCheckCommand.contains("checkupdates >\"$package_file\" 2>/dev/null || true"), "failed pacman checks must not become current")
test.require(linuxCheckCommand.contains("yay -Qua") && linuxCheckCommand.contains("mise outdated --json") && linuxCheckCommand.contains("omarchy-migrate --pending"), "Omarchy checks must include native update categories")
let recoveredLinuxCheckCommand = LinuxUpdateCheckCommandBuilder.build(refreshMetadata: false)
test.require(recoveredLinuxCheckCommand.contains("refresh_metadata=0"), "recovered machines should use a lightweight cached-metadata recheck")
test.require(recoveredLinuxCheckCommand.contains("if [ \"$refresh_metadata\" -eq 0 ]"), "lightweight recovery checks should not require package-manager privileges")
let normalizedRecoveredLinuxCheckCommand = recoveredLinuxCheckCommand.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
test.require(normalizedRecoveredLinuxCheckCommand.contains("if [ \"$refresh_metadata\" -eq 1 ]; then if ! run_privileged dpkg --audit"), "dpkg audits should run only during privileged full package checks")
test.require(
    LinuxUpdateCheckRetryPolicy.shouldRetry(state: .offline)
        && LinuxUpdateCheckRetryPolicy.shouldRetry(state: .failed)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .current)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .updateAvailable)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .unsupported)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .checking)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .notChecked),
    "full Linux checks should retry exactly transient offline or failed outcomes, never verified results"
)

let linuxUpdateCommand = LinuxUpdateCommandBuilder.build()
test.require(linuxUpdateCommand.contains("omarchy-update -y") && linuxUpdateCommand.contains("sudo -n true") && !linuxUpdateCommand.contains("sudo -n -v"), "Omarchy should check command authorization without requiring a separate sudo validation grant")
test.require(linuxUpdateCommand.contains("exec /usr/bin/sudo -n") && linuxUpdateCommand.contains("if [ \"$1\" = confirm ]; then"), "remote native updates must fail prompts closed and decline automatic restarts")
test.require(linuxUpdateCommand.hasPrefix("printf 'FLEETLIGHT_LINUX_UPDATE"), "Linux updates should emit a verification marker")
test.require(linuxUpdateCommand.contains("full-upgrade"), "apt updates should preserve the trusted fleet full-upgrade behavior")
test.require(linuxUpdateCommand.contains("APT::Update::Error-Mode=any"), "Linux updates should not continue from partially refreshed APT indexes")
test.require(linuxUpdateCommand.contains("dnf -y upgrade --refresh"), "Linux updates should support dnf")
test.require(linuxUpdateCommand.contains("pacman -Syu --noconfirm"), "Linux updates should support pacman")
test.require(linuxUpdateCommand.contains("snap refresh"), "Linux updates should refresh Snap packages")
test.require(linuxUpdateCommand.contains("flatpak update -y --noninteractive"), "Linux updates should refresh Flatpak packages")
test.require(linuxUpdateCommand.contains("emit_update_error dkms"), "apt updates should emit DKMS failure metadata before later package-manager output can bury the cause")
test.require(linuxUpdateCommand.contains("ERROR_KIND:%s"), "Linux update failure metadata should use a structured privacy-safe field")
test.require(!linuxUpdateCommand.contains("\nreboot") && !linuxUpdateCommand.contains("\nshutdown"), "Linux updates should never restart a machine automatically")

let linuxCheckedAt = Date(timeIntervalSince1970: 1_720_000_000)
let availableLinuxCheck = CommandResult(
    exitCode: 0,
    stdout: """
    FLEETLIGHT_LINUX_UPDATE_CHECK
    DISTRIBUTION:Ubuntu 24.04.2 LTS
    KERNEL:6.8.0-64-generic
    PACKAGE:curl|8.5.0-2ubuntu10.6|8.5.0-2ubuntu10.7
    PACKAGE:openssl|3.0.13-0ubuntu3.4|3.0.13-0ubuntu3.5
    PKG_MGR:apt
    PACKAGE_COUNT:2
    SECURITY_COUNT:1
    SNAP_COUNT:1
    FLATPAK_COUNT:1
    REBOOT:required
    STATUS:ok
    """,
    stderr: "",
    elapsedMilliseconds: 4_000,
    timedOut: false
)
let availableLinuxSnapshot = LinuxUpdateCheckParser.snapshot(from: availableLinuxCheck, checkedAt: linuxCheckedAt)
test.require(availableLinuxSnapshot.state == .updateAvailable, "pending Linux packages should be reported as updates available")
test.require(availableLinuxSnapshot.distribution == "Ubuntu 24.04.2 LTS", "Linux checks should retain the distribution version")
test.require(availableLinuxSnapshot.kernelVersion == "6.8.0-64-generic", "Linux checks should retain the current kernel version")
test.require(availableLinuxSnapshot.packageManager == "apt", "Linux checks should retain the detected package manager")
test.require(availableLinuxSnapshot.totalUpdateCount == 4, "Linux totals should include system, Snap, and Flatpak updates")
test.require(availableLinuxSnapshot.securityUpdateCount == 1, "Linux checks should retain security update counts where available")
test.require(availableLinuxSnapshot.availablePackages.first?.versionTransition == "8.5.0-2ubuntu10.6 → 8.5.0-2ubuntu10.7", "Linux checks should show installed and available package versions")
test.require(availableLinuxSnapshot.rebootRequired, "Linux checks should surface reboot-required state")
test.require(availableLinuxSnapshot.checkedAt == linuxCheckedAt, "Linux checks should retain freshness timestamps")
test.require(availableLinuxSnapshot.restartCheckedAt == linuxCheckedAt, "Linux package checks should timestamp their restart verification")
let reconciledLinuxSnapshot = availableLinuxSnapshot.replacingRebootRequired(false)
test.require(!reconciledLinuxSnapshot.rebootRequired, "live restart reconciliation should clear a stale restart flag")
test.require(reconciledLinuxSnapshot.totalUpdateCount == availableLinuxSnapshot.totalUpdateCount && reconciledLinuxSnapshot.checkedAt == availableLinuxSnapshot.checkedAt, "restart reconciliation should preserve package details and check freshness")
test.require(reconciledLinuxSnapshot.restartCheckedAt == linuxCheckedAt, "restart reconciliation should preserve an existing verification timestamp when no newer time is supplied")
test.require(LinuxRestartDetailReconciler.clearingRestartRequirement(from: "Verified current · restart required") == "Verified current", "restart reconciliation should clear stale update progress wording")
test.require(LinuxRestartDetailReconciler.clearingRestartRequirement(from: "Update completed · 2 still available · restart required") == "Update completed · 2 still available", "restart reconciliation should clear a restart suffix while preserving update detail")
test.require(LinuxRestartDetailReconciler.clearingRestartRequirement(from: "Restart verified · Linux still requests another restart") == "Restart verified · machine is back online", "restart reconciliation should correct a stale repeated-restart result")

let currentLinuxCheck = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Fedora Linux 42\nKERNEL:6.15.4\nPKG_MGR:dnf\nPACKAGE_COUNT:0\nSECURITY_COUNT:0\nSNAP_COUNT:0\nFLATPAK_COUNT:0\nREBOOT:not-required\nSTATUS:ok\n",
    stderr: "",
    elapsedMilliseconds: 2_000,
    timedOut: false
)
let currentLinuxSnapshot = LinuxUpdateCheckParser.snapshot(from: currentLinuxCheck)
test.require(currentLinuxSnapshot.state == .current, "zero pending packages should report a current Linux machine")
let liveRestartCheckedAt = Date(timeIntervalSince1970: 1_720_000_600)
let newlyRequiredLinuxSnapshot = currentLinuxSnapshot.replacingRebootRequired(true, checkedAt: liveRestartCheckedAt)
test.require(newlyRequiredLinuxSnapshot.rebootRequired && newlyRequiredLinuxSnapshot.restartCheckedAt == liveRestartCheckedAt, "lightweight checks should detect and timestamp a new restart requirement")
test.require(newlyRequiredLinuxSnapshot.checkedAt == currentLinuxSnapshot.checkedAt && newlyRequiredLinuxSnapshot.totalUpdateCount == currentLinuxSnapshot.totalUpdateCount, "lightweight restart checks should not rewrite package freshness or counts")

let legacyLinuxSnapshotJSON = Data(#"{"state":"current","distribution":"Linux","kernelVersion":"6.8","packageManager":"apt","packageUpdateCount":0,"securityUpdateCount":0,"snapUpdateCount":0,"flatpakUpdateCount":0,"availablePackages":[],"rebootRequired":false,"checkedAt":0,"detail":"System packages are current"}"#.utf8)
let legacyLinuxSnapshot = try? JSONDecoder().decode(LinuxUpdateSnapshot.self, from: legacyLinuxSnapshotJSON)
test.require(legacyLinuxSnapshot != nil && legacyLinuxSnapshot?.restartCheckedAt == nil, "saved Linux snapshots from earlier Fleetlight versions should remain readable")

let offlineLinuxCheck = CommandResult(
    exitCode: 255,
    stdout: "",
    stderr: "ssh: connect to host example port 22: Connection timed out",
    elapsedMilliseconds: 12_000,
    timedOut: false
)
let offlineLinuxSnapshot = LinuxUpdateCheckParser.snapshot(from: offlineLinuxCheck)
test.require(offlineLinuxSnapshot.state == .offline, "SSH failures should remain distinct from Linux package failures")

let privilegeLinuxCheck = CommandResult(
    exitCode: 4,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Debian GNU/Linux 12\nKERNEL:6.1.0\nSTATUS:privilege-required\n",
    stderr: "",
    elapsedMilliseconds: 100,
    timedOut: false
)
test.require(LinuxUpdateCheckParser.snapshot(from: privilegeLinuxCheck).detail == "Passwordless sudo is required", "Linux checks should explain missing update privileges")

let brokenPackageStateLinuxCheck = CommandResult(
    exitCode: 7,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Ubuntu 24.04 LTS\nKERNEL:7.0.0-28-generic\nPKG_MGR:apt\nSTATUS:package-state-broken\nERROR:Package configuration is incomplete\n",
    stderr: "",
    elapsedMilliseconds: 120,
    timedOut: false
)
let brokenPackageStateSnapshot = LinuxUpdateCheckParser.snapshot(from: brokenPackageStateLinuxCheck)
test.require(brokenPackageStateSnapshot.state == .failed, "incompletely configured apt packages should never be reported as current")
test.require(brokenPackageStateSnapshot.packageManager == "apt", "broken apt package state should retain the detected package manager")
test.require(brokenPackageStateSnapshot.detail == "Package configuration is incomplete · run sudo dpkg --configure -a", "broken apt package state should provide a concise recovery command")

let failedPackageQueryLinuxCheck = CommandResult(
    exitCode: 5,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Ubuntu 24.04 LTS\nKERNEL:6.8.0\nPKG_MGR:apt\nSTATUS:package-check-failed\nERROR:APT update verification failed\n",
    stderr: "",
    elapsedMilliseconds: 100,
    timedOut: false
)
test.require(LinuxUpdateCheckParser.snapshot(from: failedPackageQueryLinuxCheck).detail == "APT update verification failed", "failed apt availability queries should remain failed and actionable")

let failedSnapQueryLinuxCheck = CommandResult(
    exitCode: 5,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Ubuntu 24.04 LTS\nKERNEL:6.8.0\nPKG_MGR:apt\nSTATUS:snap-check-failed\nERROR:Snap update verification failed\n",
    stderr: "",
    elapsedMilliseconds: 100,
    timedOut: false
)
test.require(LinuxUpdateCheckParser.snapshot(from: failedSnapQueryLinuxCheck).detail == "Snap update verification failed", "failed Snap queries should never clear a saved update failure")

let failedFlatpakQueryLinuxCheck = CommandResult(
    exitCode: 5,
    stdout: "FLEETLIGHT_LINUX_UPDATE_CHECK\nDISTRIBUTION:Ubuntu 24.04 LTS\nKERNEL:6.8.0\nPKG_MGR:apt\nSTATUS:flatpak-system-check-failed\nERROR:Flatpak system update verification failed\n",
    stderr: "",
    elapsedMilliseconds: 100,
    timedOut: false
)
test.require(LinuxUpdateCheckParser.snapshot(from: failedFlatpakQueryLinuxCheck).detail == "Flatpak system update verification failed", "failed Flatpak queries should never clear a saved update failure")

let linuxUpdateHosts = [
    FleetHost(id: "updates", displayName: "Updates", systemImage: "server.rack", supportsLinuxUpdates: true),
    FleetHost(id: "current-linux", displayName: "Current", systemImage: "server.rack", supportsLinuxUpdates: true),
    FleetHost(id: "offline-linux", displayName: "Offline", systemImage: "server.rack", supportsLinuxUpdates: true),
]
let linuxSummary = LinuxUpdateAnalyzer.summarize(
    hosts: linuxUpdateHosts,
    snapshots: [
        "updates": availableLinuxSnapshot,
        "current-linux": currentLinuxSnapshot,
        "offline-linux": offlineLinuxSnapshot,
    ]
)
test.require(linuxSummary == LinuxUpdateSummary(currentCount: 1, updateAvailableCount: 1, offlineCount: 1, unavailableCount: 0, totalPendingUpdates: 4), "Linux update summaries should count each machine and pending package exactly once")
test.require(LinuxUpdateAnalyzer.availableHosts(hosts: linuxUpdateHosts, snapshots: ["updates": availableLinuxSnapshot]).map(\.id) == ["updates"], "sequential Linux updates should target only machines with known updates")
test.require(LinuxUpdateAnalyzer.restartRequiredHosts(hosts: linuxUpdateHosts, snapshots: ["updates": availableLinuxSnapshot, "current-linux": currentLinuxSnapshot]).map(\.id) == ["updates"], "Linux restarts should target only machines reporting restart required")

let offlineLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .unreachable, packetLossPercent: 100),
    packageSnapshot: availableLinuxSnapshot
)
test.require(
    offlineLinuxPresentation.connectionStatus == .offline
        && offlineLinuxPresentation.effectiveState == .offline
        && offlineLinuxPresentation.wireState == "offline"
        && offlineLinuxPresentation.activeUpdateCount == 0
        && !offlineLinuxPresentation.canUpdate
        && !offlineLinuxPresentation.canRestart
        && !offlineLinuxPresentation.effectiveSnapshot.rebootRequired,
    "live offline state should override cached package currency and disable Linux maintenance actions"
)
let accessIssueLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 12, packetLossPercent: 0),
    packageSnapshot: currentLinuxSnapshot
)
test.require(
    accessIssueLinuxPresentation.connectionStatus == .accessIssue
        && accessIssueLinuxPresentation.effectiveState == .failed
        && accessIssueLinuxPresentation.wireState == "accessIssue"
        && !accessIssueLinuxPresentation.canUpdate
        && !accessIssueLinuxPresentation.canRestart
        && accessIssueLinuxPresentation.displayDetail.contains("access issue"),
    "ping-reachable SSH failures should remain access issues instead of looking current or offline"
)
let pendingLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .waking),
    packageSnapshot: currentLinuxSnapshot
)
test.require(
    pendingLinuxPresentation.effectiveState == .checking
        && pendingLinuxPresentation.wireState == "connectionChecking"
        && !pendingLinuxPresentation.canUpdate
        && !pendingLinuxPresentation.canRestart,
    "checking and waking machines should not expose cached Linux actions"
)
let packageCheckingLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .online),
    packageSnapshot: LinuxUpdateSnapshot(
        state: .checking,
        checkedAt: Date(timeIntervalSince1970: 1_720_000_000),
        detail: "Refreshing package metadata…"
    )
)
test.require(
    packageCheckingLinuxPresentation.connectionStatus == .online
        && packageCheckingLinuxPresentation.effectiveState == .checking
        && packageCheckingLinuxPresentation.wireState == "packageChecking",
    "online package checks should remain distinct from connection checks"
)
let recoveredStaleLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .online),
    packageSnapshot: offlineLinuxSnapshot
)
test.require(
    recoveredStaleLinuxPresentation.connectionStatus == .online
        && recoveredStaleLinuxPresentation.effectiveState == .failed
        && recoveredStaleLinuxPresentation.wireState == "packageStale"
        && recoveredStaleLinuxPresentation.effectiveSnapshot.state == .failed
        && recoveredStaleLinuxPresentation.effectiveSnapshot.checkedAt == offlineLinuxSnapshot.checkedAt
        && !recoveredStaleLinuxPresentation.canUpdate
        && !recoveredStaleLinuxPresentation.canRestart
        && !UpdateMachineFilterMatcher.matches(
            linuxSnapshot: recoveredStaleLinuxPresentation.effectiveSnapshot,
            filter: .offline
        )
        && UpdateMachineFilterMatcher.matches(
            linuxSnapshot: recoveredStaleLinuxPresentation.effectiveSnapshot,
            filter: .unknown
        ),
    "a recovered online machine should expose a stale package check without remaining connectivity-offline"
)
let onlineLinuxPresentation = LinuxUpdatePresentationResolver.resolve(
    hostSnapshot: HostSnapshot(state: .online),
    packageSnapshot: availableLinuxSnapshot
)
test.require(
    onlineLinuxPresentation.effectiveState == .updateAvailable
        && onlineLinuxPresentation.activeUpdateCount == availableLinuxSnapshot.totalUpdateCount
        && onlineLinuxPresentation.canUpdate
        && onlineLinuxPresentation.canRestart,
    "online machines should preserve verified package and restart state"
)
let offlineCachedUpdateSummary = LinuxUpdateAnalyzer.summarize(
    hosts: [linuxUpdateHosts[0]],
    snapshots: ["updates": offlineLinuxPresentation.effectiveSnapshot]
)
test.require(
    offlineCachedUpdateSummary == LinuxUpdateSummary(
        currentCount: 0,
        updateAvailableCount: 0,
        offlineCount: 1,
        unavailableCount: 0,
        totalPendingUpdates: 0
    )
        && UpdateMachineFilterMatcher.matches(
            linuxSnapshot: offlineLinuxPresentation.effectiveSnapshot,
            filter: .offline
        ),
    "offline Linux rows should count and filter as offline without advertising cached pending packages"
)
let verifiedCurrentLinuxSummary = LinuxUpdateSummary(
    currentCount: 3,
    updateAvailableCount: 0,
    offlineCount: 0,
    unavailableCount: 0,
    totalPendingUpdates: 0
)
test.require(
    LinuxUpdateSummaryText.header(for: verifiedCurrentLinuxSummary) == "No known package updates"
        && LinuxUpdateSummaryText.checkCompletion(for: verifiedCurrentLinuxSummary) == "Linux update check complete · no known updates"
        && LinuxUpdateSummaryText.noAvailableAction(for: verifiedCurrentLinuxSummary) == "No Linux package updates are available",
    "fully verified current Linux fleets may report that no updates are known"
)
let incompleteLinuxSummary = LinuxUpdateSummary(
    currentCount: 2,
    updateAvailableCount: 0,
    offlineCount: 1,
    unavailableCount: 2,
    totalPendingUpdates: 0
)
let incompleteLinuxHeader = LinuxUpdateSummaryText.header(for: incompleteLinuxSummary)
let incompleteLinuxCompletion = LinuxUpdateSummaryText.checkCompletion(for: incompleteLinuxSummary)
test.require(
    incompleteLinuxHeader == "Update status incomplete · 1 machine offline · 2 machines not verified"
        && incompleteLinuxCompletion == "Linux update check incomplete · 1 machine offline · 2 machines not verified"
        && LinuxUpdateSummaryText.noAvailableAction(for: incompleteLinuxSummary) == "Linux update status incomplete · 1 machine offline · 2 machines not verified"
        && !incompleteLinuxHeader.lowercased().contains("no known updates")
        && !incompleteLinuxCompletion.lowercased().contains("no known updates"),
    "offline, access-issue, and pending Linux machines must prevent no-update claims"
)
test.require(
    LinuxUpdateSummaryText.header(for: linuxSummary) == "4 package updates available · 1 machine offline"
        && LinuxUpdateSummaryText.checkCompletion(for: linuxSummary) == "4 Linux updates available on 1 machine · 1 machine offline",
    "Linux update notices should retain coverage gaps alongside known updates"
)

var refreshRequestQueue = RefreshRequestQueue()
test.require(!refreshRequestQueue.isQueued, "refresh requests should not start queued")
test.require(refreshRequestQueue.request(isBlocked: false) == .startNow, "unblocked refresh requests should start immediately")
test.require(!refreshRequestQueue.isQueued, "an immediate refresh should not leave queued work")
test.require(refreshRequestQueue.request(isBlocked: true) == .queued, "blocked refresh requests should be queued")
test.require(refreshRequestQueue.isQueued, "queued refresh state should be observable")
test.require(refreshRequestQueue.request(isBlocked: true) == .alreadyQueued, "repeated blocked requests should coalesce")
test.require(!refreshRequestQueue.takeIfReady(isBlocked: true) && refreshRequestQueue.isQueued, "queued refreshes should remain pending while work is blocked")
test.require(refreshRequestQueue.takeIfReady(isBlocked: false), "a queued refresh should become runnable when blocking work finishes")
test.require(!refreshRequestQueue.isQueued && !refreshRequestQueue.takeIfReady(isBlocked: false), "a queued refresh should be consumed exactly once")
var staleRefreshRequestQueue = RefreshRequestQueue(isQueued: true)
test.require(staleRefreshRequestQueue.request(isBlocked: false) == .startNow && !staleRefreshRequestQueue.isQueued, "a direct ready request should consume stale queued state without scheduling a duplicate")

let recoveryNow = Date(timeIntervalSince1970: 1_720_000_900)
let recoverableOfflineSnapshot = LinuxUpdateSnapshot(
    state: .offline,
    checkedAt: recoveryNow.addingTimeInterval(-1_000),
    detail: "SSH timed out"
)
let recoveryHostSnapshots = [
    "updates": HostSnapshot(state: .online),
    "current-linux": HostSnapshot(state: .online),
    "offline-linux": HostSnapshot(state: .online),
]
test.require(
    LinuxUpdateRecoveryPlanner.hostsToRecheck(
        hosts: linuxUpdateHosts,
        hostSnapshots: recoveryHostSnapshots,
        updateSnapshots: [
            "updates": availableLinuxSnapshot,
            "current-linux": currentLinuxSnapshot,
            "offline-linux": recoverableOfflineSnapshot,
        ],
        now: recoveryNow,
        retryInterval: 900
    ).map(\.id) == ["offline-linux"],
    "an old offline package result should recheck automatically after normal monitoring proves the machine is online"
)
test.require(
    LinuxUpdateRecoveryPlanner.hostsToRecheck(
        hosts: linuxUpdateHosts,
        hostSnapshots: ["offline-linux": HostSnapshot(state: .unreachable)],
        updateSnapshots: ["offline-linux": recoverableOfflineSnapshot],
        now: recoveryNow,
        retryInterval: 900
    ).isEmpty,
    "offline machines should not run recovery package checks"
)
test.require(
    LinuxUpdateRecoveryPlanner.hostsToRecheck(
        hosts: linuxUpdateHosts,
        hostSnapshots: recoveryHostSnapshots,
        updateSnapshots: ["offline-linux": LinuxUpdateSnapshot(state: .offline, checkedAt: recoveryNow.addingTimeInterval(-60))],
        now: recoveryNow,
        retryInterval: 900
    ).isEmpty,
    "recent failed package checks should honor the retry cooldown"
)

let restartSummaryNow = Date(timeIntervalSince1970: 1_720_001_000)
let restartSummaryHosts = [
    FleetHost(id: "recent", displayName: "Recent", systemImage: "server.rack", supportsLinuxUpdates: true),
    FleetHost(id: "required", displayName: "Required", systemImage: "server.rack", supportsLinuxUpdates: true),
    FleetHost(id: "stale", displayName: "Stale", systemImage: "server.rack", supportsLinuxUpdates: true),
    FleetHost(id: "unverified", displayName: "Unverified", systemImage: "server.rack", supportsLinuxUpdates: true),
]
let restartVerificationSummary = LinuxRestartVerificationAnalyzer.summarize(
    hosts: restartSummaryHosts,
    snapshots: [
        "recent": LinuxUpdateSnapshot(state: .current, restartCheckedAt: restartSummaryNow.addingTimeInterval(-30)),
        "required": LinuxUpdateSnapshot(state: .current, rebootRequired: true, restartCheckedAt: restartSummaryNow.addingTimeInterval(-60)),
        "stale": LinuxUpdateSnapshot(state: .current, restartCheckedAt: restartSummaryNow.addingTimeInterval(-600)),
    ],
    now: restartSummaryNow,
    freshnessInterval: 300
)
test.require(restartVerificationSummary == LinuxRestartVerificationSummary(recentCount: 2, staleCount: 1, unverifiedCount: 1, requiredCount: 1, lastVerifiedAt: restartSummaryNow.addingTimeInterval(-30)), "restart verification summaries should separate recent, stale, unverified, and required machines")

let observerGeneratedAt = Date(timeIntervalSince1970: 1_720_001_100)
let observerStatus = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt,
    appVersion: "v4.16 (54)",
    linuxHostCount: 4,
    restartRequiredCount: 1,
    recentVerificationCount: 4,
    staleVerificationCount: 0,
    unverifiedCount: 0
)
let observerStatusData = try! JSONEncoder().encode(observerStatus)
let decodedObserverStatus = try! JSONDecoder().decode(ObserverStatusSnapshot.self, from: observerStatusData)
test.require(decodedObserverStatus == observerStatus && decodedObserverStatus.maintenanceActivity == nil, "legacy observer snapshots should decode without a maintenance field")
let observerCommand = ObserverStatusCommandBuilder.build()
test.require(observerCommand.contains("FLEETLIGHT_OBSERVER_STATUS") && observerCommand.contains("observer-status.json"), "observer checks should use a verified aggregate status file")
test.require(!observerCommand.contains("fleet.json") && !observerCommand.contains(".ssh"), "observer status checks should not read fleet configuration or SSH credentials")
let observerAvailableResult = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_OBSERVER_STATUS\nSTATUS:available\n\(String(data: observerStatusData, encoding: .utf8)!)\n",
    stderr: "",
    elapsedMilliseconds: 20,
    timedOut: false
)
test.require(ObserverStatusParser.outcome(from: observerAvailableResult).snapshot == observerStatus, "observer status responses should decode verified snapshots")
let observerMissingResult = CommandResult(exitCode: 4, stdout: "FLEETLIGHT_OBSERVER_STATUS\nSTATUS:missing\n", stderr: "", elapsedMilliseconds: 20, timedOut: false)
test.require(ObserverStatusParser.outcome(from: observerMissingResult).state == .missing, "observers that have not published yet should be distinct from offline observers")
let observerOfflineResult = CommandResult(exitCode: 255, stdout: "", stderr: "unreachable", elapsedMilliseconds: 20, timedOut: false)
test.require(ObserverStatusParser.outcome(from: observerOfflineResult).state == .offline, "unreachable observers should remain explicit")
let observerDiagnostic = ObserverStatusDiagnosticBuilder.build(
    from: ObserverStatusFetchOutcome(state: .available, snapshot: observerStatus, detail: "Available")
)
test.require(observerDiagnostic.statusTitle == "Reporting" && observerDiagnostic.appVersion == "v4.16 (54)", "observer details should expose the reporting Fleetlight version")
test.require(observerDiagnostic.restartDescription == "1 restart required", "observer details should use a readable singular restart count")
test.require(observerDiagnostic.verificationDescription == "4 Linux · 4 recent · 0 stale · 0 unverified", "observer details should summarize verification coverage")
let waitingObserverDiagnostic = ObserverStatusDiagnosticBuilder.build(from: nil)
test.require(waitingObserverDiagnostic.statusTitle == "Waiting" && waitingObserverDiagnostic.generatedAt == nil, "observer details should explain the pre-check state")
let offlineObserverDiagnostic = ObserverStatusDiagnosticBuilder.build(from: ObserverStatusFetchOutcome(state: .offline, detail: "Observer is unreachable"))
test.require(offlineObserverDiagnostic.statusTitle == "Offline" && offlineObserverDiagnostic.detail == "Observer is unreachable", "observer details should preserve an offline explanation")

let matchingObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(5),
    appVersion: observerStatus.appVersion,
    linuxHostCount: observerStatus.linuxHostCount,
    restartRequiredCount: observerStatus.restartRequiredCount,
    recentVerificationCount: observerStatus.recentVerificationCount,
    staleVerificationCount: observerStatus.staleVerificationCount,
    unverifiedCount: observerStatus.unverifiedCount
)
let maintenanceObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(350),
    appVersion: matchingObserver.appVersion,
    linuxHostCount: matchingObserver.linuxHostCount,
    restartRequiredCount: 2,
    recentVerificationCount: 2,
    staleVerificationCount: 1,
    unverifiedCount: 1,
    maintenanceActivity: .updatingLinux
)
let maintenanceObserverData = try! JSONEncoder().encode(maintenanceObserver)
test.require(try! JSONDecoder().decode(ObserverStatusSnapshot.self, from: maintenanceObserverData) == maintenanceObserver, "observer snapshots should preserve active maintenance without exposing fleet details")
let legacyMaintenanceDecode = try! JSONDecoder().decode(LegacyObserverStatusSnapshot.self, from: maintenanceObserverData)
test.require(legacyMaintenanceDecode.schemaVersion == 1 && legacyMaintenanceDecode.generatedAt == maintenanceObserver.generatedAt && legacyMaintenanceDecode.appVersion == maintenanceObserver.appVersion, "older observer decoders should ignore the additive maintenance field")
let maintenanceDiagnostic = ObserverStatusDiagnosticBuilder.build(
    from: ObserverStatusFetchOutcome(state: .available, snapshot: maintenanceObserver, detail: "Available")
)
test.require(maintenanceDiagnostic.statusTitle == "Updating Linux", "observer details should identify active Linux maintenance")
let observerOutcomes = [
    "first": ObserverStatusFetchOutcome(state: .available, snapshot: observerStatus, detail: "Available"),
    "second": ObserverStatusFetchOutcome(state: .available, snapshot: matchingObserver, detail: "Available"),
]
test.require(ObserverStatusRefreshPolicy.heartbeatInterval == 60, "observer heartbeats should remain frequent enough to detect local status changes")
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: observerOutcomes,
        now: observerGeneratedAt.addingTimeInterval(300),
        freshnessInterval: 300
    ) == 240,
    "complete observer results should use the healthy remote cache interval while every snapshot is fresh"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 3,
        outcomes: observerOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 45,
    "missing observer results should use the recovery cache interval"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: [
            "first": observerOutcomes["first"]!,
            "second": ObserverStatusFetchOutcome(state: .offline, detail: "Observer is unreachable"),
        ],
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 45,
    "unavailable observer results should use the recovery cache interval"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: observerOutcomes,
        now: observerGeneratedAt.addingTimeInterval(301),
        freshnessInterval: 300
    ) == 45,
    "stale observer snapshots should use the recovery cache interval"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 1,
        outcomes: ["first": ObserverStatusFetchOutcome(state: .available, detail: "Incomplete")],
        now: observerGeneratedAt,
        freshnessInterval: 300
    ) == 45,
    "available observer results without a snapshot should use the recovery cache interval"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 1,
        outcomes: ["first": ObserverStatusFetchOutcome(state: .available, snapshot: maintenanceObserver, detail: "Available")],
        now: observerGeneratedAt.addingTimeInterval(360),
        freshnessInterval: 300
    ) == 45,
    "active observer maintenance should use the recovery cache interval so completion is fetched promptly"
)
let mismatchedVersionObserver = ObserverStatusSnapshot(
    generatedAt: matchingObserver.generatedAt,
    appVersion: "v4.15 (53)",
    linuxHostCount: matchingObserver.linuxHostCount,
    restartRequiredCount: matchingObserver.restartRequiredCount,
    recentVerificationCount: matchingObserver.recentVerificationCount,
    staleVerificationCount: matchingObserver.staleVerificationCount,
    unverifiedCount: matchingObserver.unverifiedCount
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: [
            "first": observerOutcomes["first"]!,
            "second": ObserverStatusFetchOutcome(state: .available, snapshot: mismatchedVersionObserver, detail: "Available"),
        ],
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 45,
    "observer disagreements should use the recovery cache interval so rolling upgrades clear promptly"
)
let observerConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: observerOutcomes,
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(observerConsistency.state == .consistent && observerConsistency.detail.contains("2 observers agree"), "fresh matching observers should report agreement")
let staleCoverageObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(10),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 5,
    staleVerificationCount: 1,
    unverifiedCount: 0
)
let unverifiedCoverageObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(15),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 5,
    staleVerificationCount: 0,
    unverifiedCount: 1
)
let equivalentNonRecentCoverageOutcomes = [
    "first": ObserverStatusFetchOutcome(state: .available, snapshot: staleCoverageObserver, detail: "Available"),
    "second": ObserverStatusFetchOutcome(state: .available, snapshot: unverifiedCoverageObserver, detail: "Available"),
]
let equivalentNonRecentCoverage = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: equivalentNonRecentCoverageOutcomes,
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(
    equivalentNonRecentCoverage.state == .consistent
        && equivalentNonRecentCoverage.detail == "2 observers agree · 5 of 6 restart checks recent · 0 restart required",
    "observers should agree when stale versus unverified labels describe the same recent and non-recent coverage"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: equivalentNonRecentCoverageOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 240,
    "equivalent stale and unverified coverage should use the healthy observer cache interval"
)
let lowerRecentCoverageObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(20),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 4,
    staleVerificationCount: 1,
    unverifiedCount: 1
)
let differentRecentCoverageOutcomes = [
    "first": equivalentNonRecentCoverageOutcomes["first"]!,
    "second": ObserverStatusFetchOutcome(state: .available, snapshot: lowerRecentCoverageObserver, detail: "Available"),
]
test.require(
    ObserverConsistencyAnalyzer.summarize(
        expectedObserverIDs: ["first", "second"],
        outcomes: differentRecentCoverageOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ).state == .disagreement,
    "observers with different recent restart-check coverage should still disagree"
)
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: differentRecentCoverageOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 45,
    "different recent restart-check coverage should keep the recovery cache interval"
)
let maintenanceConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: [
        "first": observerOutcomes["first"]!,
        "second": ObserverStatusFetchOutcome(state: .available, snapshot: maintenanceObserver, detail: "Available"),
    ],
    now: observerGeneratedAt.addingTimeInterval(360),
    freshnessInterval: 300
)
test.require(maintenanceConsistency.state == .maintenance && maintenanceConsistency.detail.contains("comparison resumes automatically"), "fresh Linux maintenance should override a stale peer and transient restart disagreement")
let staleMaintenanceObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt,
    appVersion: maintenanceObserver.appVersion,
    linuxHostCount: maintenanceObserver.linuxHostCount,
    restartRequiredCount: maintenanceObserver.restartRequiredCount,
    recentVerificationCount: maintenanceObserver.recentVerificationCount,
    staleVerificationCount: maintenanceObserver.staleVerificationCount,
    unverifiedCount: maintenanceObserver.unverifiedCount,
    maintenanceActivity: .updatingLinux
)
let freshIdleObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(350),
    appVersion: observerStatus.appVersion,
    linuxHostCount: observerStatus.linuxHostCount,
    restartRequiredCount: observerStatus.restartRequiredCount,
    recentVerificationCount: observerStatus.recentVerificationCount,
    staleVerificationCount: observerStatus.staleVerificationCount,
    unverifiedCount: observerStatus.unverifiedCount
)
let expiredMaintenanceConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: [
        "first": ObserverStatusFetchOutcome(state: .available, snapshot: staleMaintenanceObserver, detail: "Available"),
        "second": ObserverStatusFetchOutcome(state: .available, snapshot: freshIdleObserver, detail: "Available"),
    ],
    now: observerGeneratedAt.addingTimeInterval(360),
    freshnessInterval: 300
)
test.require(expiredMaintenanceConsistency.state == .stale, "an expired maintenance report should remain stale when its peer is fresh")
let disagreeingObserver = ObserverStatusSnapshot(
    generatedAt: matchingObserver.generatedAt,
    appVersion: matchingObserver.appVersion,
    linuxHostCount: matchingObserver.linuxHostCount,
    restartRequiredCount: 0,
    recentVerificationCount: matchingObserver.recentVerificationCount,
    staleVerificationCount: matchingObserver.staleVerificationCount,
    unverifiedCount: matchingObserver.unverifiedCount
)
let disagreement = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: [
        "first": observerOutcomes["first"]!,
        "second": ObserverStatusFetchOutcome(state: .available, snapshot: disagreeingObserver, detail: "Available"),
    ],
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(disagreement.state == .disagreement && disagreement.detail.contains("0 vs 1"), "different restart counts should be called out as observer disagreement")
let staleConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: observerOutcomes,
    now: observerGeneratedAt.addingTimeInterval(600),
    freshnessInterval: 300
)
test.require(staleConsistency.state == .stale, "expired observer reports should not be presented as agreement")
let unavailableConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: ["first": observerOutcomes["first"]!],
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(unavailableConsistency.state == .unavailable, "missing observer reports should stay visible")
test.require(ObserverConsistencyAnalyzer.summarize(expectedObserverIDs: ["first"], outcomes: ["first": observerOutcomes["first"]!]).state == .insufficient, "single-Mac fleets should explain that comparison needs two observers")

let successfulLinuxUpdate = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_LINUX_UPDATE\nPKG_MGR:apt\nREBOOT:required\nUPDATE:ok\n",
    stderr: "",
    elapsedMilliseconds: 30_000,
    timedOut: false
)
let successfulLinuxOutcome = LinuxUpdateParser.outcome(from: successfulLinuxUpdate)
test.require(successfulLinuxOutcome.status == .succeeded && successfulLinuxOutcome.rebootRequired, "verified Linux update commands should retain reboot state")
test.require(successfulLinuxOutcome.detail.contains("restart required"), "successful Linux updates should explain when a restart remains")

let failedLinuxUpdate = CommandResult(
    exitCode: 4,
    stdout: "FLEETLIGHT_LINUX_UPDATE\nUPDATE:privilege-required\n",
    stderr: "",
    elapsedMilliseconds: 100,
    timedOut: false
)
test.require(LinuxUpdateParser.outcome(from: failedLinuxUpdate).detail == "Passwordless sudo is required", "Linux update failures should explain missing privileges")

let failedDKMSLinuxUpdate = CommandResult(
    exitCode: 1,
    stdout: """
    FLEETLIGHT_LINUX_UPDATE
    PKG_MGR:apt
    Error! Bad return status for module build on kernel: 7.0.0-28-generic (x86_64)
    Consult /var/lib/dkms/rtl8852bu/1.19.14-127/build/make.log for more information.
    dkms autoinstall on 7.0.0-28-generic/x86_64 failed for rtl8852bu(10)
    dpkg: error processing package linux-image-7.0.0-28-generic (--configure):
    UPDATE:failed
    """,
    stderr: "",
    elapsedMilliseconds: 60_000,
    timedOut: false
)
test.require(LinuxUpdateParser.outcome(from: failedDKMSLinuxUpdate).detail == "Kernel module rtl8852bu failed to build (DKMS)", "DKMS failures should identify the safe module name instead of collapsing to a generic update failure")

let structuredDKMSLinuxUpdate = CommandResult(
    exitCode: 1,
    stdout: "FLEETLIGHT_LINUX_UPDATE\nERROR_KIND:dkms\nERROR_ID:rtl8852bu\nPKG_MGR:apt\nLater Flatpak output\nUPDATE:failed\n",
    stderr: "",
    elapsedMilliseconds: 60_000,
    timedOut: false
)
test.require(LinuxUpdateParser.outcome(from: structuredDKMSLinuxUpdate).detail == "Kernel module rtl8852bu failed to build (DKMS)", "structured apt failure metadata should preserve the root cause after later update output")

let failedDPKGLinuxUpdate = CommandResult(
    exitCode: 1,
    stdout: "FLEETLIGHT_LINUX_UPDATE\nPKG_MGR:apt\ndpkg: error processing package linux-image-generic (--configure):\nUPDATE:failed\n",
    stderr: "",
    elapsedMilliseconds: 1_000,
    timedOut: false
)
test.require(LinuxUpdateParser.outcome(from: failedDPKGLinuxUpdate).detail == "Package linux-image-generic could not be configured (dpkg)", "dpkg failures should retain a safe actionable package name")

let linuxRestartRequirementCommand = LinuxRestartRequirementCommandBuilder.build()
test.require(linuxRestartRequirementCommand.hasPrefix("printf 'FLEETLIGHT_LINUX_RESTART_REQUIREMENT"), "restart requirement checks should emit a verification marker")
test.require(linuxRestartRequirementCommand.contains("/var/run/reboot-required"), "restart requirement checks should inspect the live Linux reboot flag")
test.require(!linuxRestartRequirementCommand.contains("sudo"), "restart requirement checks should not require elevated privileges")

let liveRestartRequired = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_LINUX_RESTART_REQUIREMENT\nRESTART_REQUIREMENT:required\n",
    stderr: "",
    elapsedMilliseconds: 30,
    timedOut: false
)
test.require(LinuxRestartRequirementParser.outcome(from: liveRestartRequired).status == .required, "live restart checks should retain a required flag")

let liveRestartCleared = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_LINUX_RESTART_REQUIREMENT\nRESTART_REQUIREMENT:not-required\n",
    stderr: "",
    elapsedMilliseconds: 30,
    timedOut: false
)
test.require(LinuxRestartRequirementParser.outcome(from: liveRestartCleared).status == .notRequired, "live restart checks should detect that a reboot flag cleared")

let offlineRestartRequirement = CommandResult(
    exitCode: 255,
    stdout: "",
    stderr: "ssh: connect to host example port 22: Connection timed out",
    elapsedMilliseconds: 8_000,
    timedOut: false
)
test.require(LinuxRestartRequirementParser.outcome(from: offlineRestartRequirement).status == .offline, "offline restart checks should not clear cached state")

let linuxRestartCommand = LinuxRestartCommandBuilder.build()
test.require(linuxRestartCommand.hasPrefix("printf 'FLEETLIGHT_LINUX_RESTART"), "Linux restarts should emit a verification marker")
test.require(linuxRestartCommand.contains("sudo -n"), "Linux restarts should require non-interactive privilege escalation")
test.require(linuxRestartCommand.contains("sleep 2"), "Linux restarts should acknowledge the request before disconnecting SSH")
test.require(linuxRestartCommand.contains("systemctl reboot"), "Linux restarts should prefer systemd where available")
test.require(linuxRestartCommand.contains("shutdown -r now"), "Linux restarts should include a portable shutdown fallback")

let scheduledLinuxRestart = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_LINUX_RESTART\nBOOT_BEFORE:2026-07-15 07:00:00\nRESTART:scheduled\n",
    stderr: "",
    elapsedMilliseconds: 80,
    timedOut: false
)
let scheduledLinuxRestartOutcome = LinuxRestartParser.outcome(from: scheduledLinuxRestart)
test.require(scheduledLinuxRestartOutcome.status == .scheduled, "acknowledged Linux restarts should be treated as scheduled")
test.require(scheduledLinuxRestartOutcome.bootDescriptionBeforeRestart == "2026-07-15 07:00:00", "Linux restart verification should retain the pre-restart boot time")

let disconnectedAfterSchedulingRestart = CommandResult(
    exitCode: 255,
    stdout: "FLEETLIGHT_LINUX_RESTART\nBOOT_BEFORE:2026-07-15 07:00:00\nRESTART:scheduled\n",
    stderr: "Connection to example closed by remote host.",
    elapsedMilliseconds: 2_100,
    timedOut: false
)
test.require(LinuxRestartParser.outcome(from: disconnectedAfterSchedulingRestart).status == .scheduled, "SSH closing after restart acknowledgement should not turn a scheduled restart into a failure")

let unauthorizedLinuxRestart = CommandResult(
    exitCode: 4,
    stdout: "FLEETLIGHT_LINUX_RESTART\nRESTART:privilege-required\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
test.require(LinuxRestartParser.outcome(from: unauthorizedLinuxRestart).detail == "Passwordless sudo is required", "Linux restart failures should explain missing privileges")


let desktopReleaseCheckCommand = CodexDesktopAppReleaseCheckCommandBuilder.build()
test.requireValidShell(desktopReleaseCheckCommand, "desktop app release check command should be valid POSIX shell")
test.require(desktopReleaseCheckCommand.hasPrefix("printf 'FLEETLIGHT_CODEX_APP_RELEASE_CHECK"), "desktop app release checks should emit a verification marker")
test.require(desktopReleaseCheckCommand.contains(CodexDesktopAppReleaseCheckCommandBuilder.linuxRepositoryURL), "Linux desktop checks should use only the official OpenAI repository")
test.require(desktopReleaseCheckCommand.contains(CodexDesktopAppReleaseCheckCommandBuilder.linuxRepositoryKeyFingerprint), "Linux desktop checks should pin the official repository signing key")
test.require(desktopReleaseCheckCommand.contains("Dir::Etc::sourcelist=\"$source_file\""), "Linux desktop checks should scope APT metadata refreshes to the ChatGPT source")
test.require(desktopReleaseCheckCommand.contains("dpkg --compare-versions"), "Linux desktop checks should use dpkg's Debian version ordering")
test.require(!desktopReleaseCheckCommand.contains("full-upgrade"), "desktop app checks should never run a general Linux system update")
test.require(desktopReleaseCheckCommand.contains("VERIFY:delegated"), "macOS release checks should remain delegated to the signed appcast")
test.require(desktopReleaseCheckCommand.contains("METADATA:refreshed") && desktopReleaseCheckCommand.contains("APT::Update::Error-Mode=any"), "standalone desktop release checks should fail closed on any scoped metadata download error")
test.require(desktopReleaseCheckCommand.contains("$1 == \"pub\" { primary = 1") && desktopReleaseCheckCommand.contains("$1 == \"sub\" { primary = 0"), "desktop release checks should validate the complete primary-key set without treating subkeys as extra primary keys")
test.require(desktopReleaseCheckCommand.contains("source_schema") && desktopReleaseCheckCommand.contains("allowed[\"x-repolib-name\"]") && desktopReleaseCheckCommand.contains("stanzas == 1"), "desktop release checks should reject extra Deb822 stanzas and non-allowlisted fields")
test.require(desktopReleaseCheckCommand.contains("secure_root_file") && desktopReleaseCheckCommand.contains("[ ! -L \"$secure_path\" ]"), "desktop release checks should reject symlinked or insecure source and keyring files")
test.require(desktopReleaseCheckCommand.contains("CHECK:installation-invalid") && desktopReleaseCheckCommand.contains("dpkg -V \"$package\""), "desktop release checks should fail closed on broken executable, prod metadata, version, or package integrity")
test.require(
    desktopReleaseCheckCommand.range(of: "printf 'PROVIDER:linux-apt")!.lowerBound
        > desktopReleaseCheckCommand.range(of: "[ \"$primary_fingerprints\" != \"$expected_fingerprint\" ]")!.lowerBound,
    "Linux release checks must not claim the APT provider before source and key verification"
)
let cachedDesktopReleaseCheckCommand = CodexDesktopAppReleaseCheckCommandBuilder.build(refreshMetadata: false)
test.requireValidShell(cachedDesktopReleaseCheckCommand, "cache-reusing desktop app release checks should be valid POSIX shell")
test.require(cachedDesktopReleaseCheckCommand.contains("METADATA:reused"), "Check All should be able to declare reuse of the freshly populated system APT cache")
test.require(!cachedDesktopReleaseCheckCommand.contains("apt-get") && !cachedDesktopReleaseCheckCommand.contains("sudo -n"), "cache-reusing desktop checks must not perform a second APT refresh or require another privileged round trip")
test.require(cachedDesktopReleaseCheckCommand.contains("apt-cache") && cachedDesktopReleaseCheckCommand.contains("dpkg --compare-versions"), "cache-reusing desktop checks should still query and compare the exact ChatGPT candidate")

let availableLinuxDesktopRelease = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nPROVIDER:linux-apt\nINSTALLED_VERSION:26.803.81509\nAVAILABLE_VERSION:26.900.10000\nUPDATE_AVAILABLE:1\nCHECK:update-available\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 900,
    timedOut: false
)
let desktopReleaseCheckedAt = Date(timeIntervalSince1970: 1_784_000_321)
let availableLinuxDesktopReleaseOutcome = CodexDesktopAppReleaseCheckParser.outcome(
    from: availableLinuxDesktopRelease,
    checkedAt: desktopReleaseCheckedAt
)
test.require(
    availableLinuxDesktopReleaseOutcome.status == .updateAvailable
        && availableLinuxDesktopReleaseOutcome.platform == .linux
        && availableLinuxDesktopReleaseOutcome.provider == .linuxAPT
        && availableLinuxDesktopReleaseOutcome.availableVersion == "26.900.10000"
        && availableLinuxDesktopReleaseOutcome.checkedAt == desktopReleaseCheckedAt,
    "verified Linux APT candidates should be exposed as desktop app updates"
)

let currentLinuxDesktopRelease = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nPROVIDER:linux-apt\nINSTALLED_VERSION:2:26.900-1\nAVAILABLE_VERSION:2:26.900-1\nUPDATE_AVAILABLE:0\nCHECK:current\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 900,
    timedOut: false
)
test.require(
    CodexDesktopAppReleaseCheckParser.outcome(from: currentLinuxDesktopRelease).status == .current,
    "Linux release parsing should accept dpkg's result for Debian epoch and revision versions"
)

let invalidLinuxDesktopSource = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nPROVIDER:linux-apt\nINSTALLED_VERSION:26.803.81509\nCHECK:source-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
let invalidLinuxDesktopSourceOutcome = CodexDesktopAppReleaseCheckParser.outcome(from: invalidLinuxDesktopSource)
test.require(
    invalidLinuxDesktopSourceOutcome.detail.contains("official provider")
        && invalidLinuxDesktopSourceOutcome.provider == nil,
    "mismatched Linux sources should be visible and must not claim the APT provider"
)
let invalidLinuxDesktopInstallation = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nINSTALLED_VERSION:26.803.81509\nCHECK:installation-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
let invalidLinuxDesktopInstallationOutcome = CodexDesktopAppReleaseCheckParser.outcome(from: invalidLinuxDesktopInstallation)
test.require(
    invalidLinuxDesktopInstallationOutcome.status == .failed
        && invalidLinuxDesktopInstallationOutcome.provider == nil
        && invalidLinuxDesktopInstallationOutcome.detail.contains("package-integrity"),
    "a broken installed ChatGPT package must never be reported current by its version alone"
)
let missingLinuxDesktopSource = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nPROVIDER:linux-apt\nINSTALLED_VERSION:26.803.81509\nCHECK:source-missing\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
test.require(
    CodexDesktopAppReleaseCheckParser.outcome(from: missingLinuxDesktopSource).provider == nil,
    "missing Linux source evidence must clear any untrusted provider marker"
)
let missingLinuxDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nPROVIDER:linux-apt\nCHECK:missing\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 50,
    timedOut: false
)
test.require(CodexDesktopAppReleaseCheckParser.outcome(from: missingLinuxDesktopApp).status == .missing, "missing Linux desktop apps should remain distinct from failed checks")
let unverifiedDesktopRelease = CommandResult(exitCode: 0, stdout: "CHECK:current\nVERIFY:ok\n", stderr: "", elapsedMilliseconds: 10, timedOut: false)
test.require(CodexDesktopAppReleaseCheckParser.outcome(from: unverifiedDesktopRelease).status == .failed, "desktop app release checks should require their verification marker")
for checkStatus in ["missing", "update-available", "current"] {
    let partialFailedRelease = CommandResult(
        exitCode: 3,
        stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nCHECK:\(checkStatus)\nVERIFY:ok\n",
        stderr: "local execution failed after partial output",
        elapsedMilliseconds: 10,
        timedOut: false
    )
    test.require(
        CodexDesktopAppReleaseCheckParser.outcome(from: partialFailedRelease).status == .failed,
        "nonzero desktop release checks must not accept partial \(checkStatus) success markers"
    )
}

let codexDesktopAppCommand = CodexDesktopAppUpdateCommandBuilder.build()
test.requireValidShell(codexDesktopAppCommand, "cross-platform desktop app update command should be valid POSIX shell")
test.require(codexDesktopAppCommand.hasPrefix("printf 'FLEETLIGHT_CODEX_APP_UPDATE"), "Codex app updater should emit a verification marker")
test.require(codexDesktopAppCommand.contains("if [ \"$platform\" = Linux ]"), "desktop app updates should dispatch to a Linux provider at runtime")
test.require(codexDesktopAppCommand.contains("Dir::Etc::sourcelist=\"$source_file\""), "Linux app updates should scope both refresh and installation to the official source")
test.require(codexDesktopAppCommand.contains("$1 == \"pub\" { primary = 1") && codexDesktopAppCommand.contains("$1 == \"sub\" { primary = 0"), "Linux app updates should reject keyrings with extra primary keys while allowing expected subkeys")
test.require(codexDesktopAppCommand.contains("source_schema") && codexDesktopAppCommand.contains("stanzas == 1"), "Linux app updates should enforce the same strict single-stanza Deb822 schema")
test.require(codexDesktopAppCommand.contains("APT::Update::Error-Mode=any"), "Linux app updates should not install from a partially refreshed ChatGPT index")
test.require(codexDesktopAppCommand.contains("secure_root_file") && codexDesktopAppCommand.contains("stat -c %a"), "Linux app updates should reject insecure source and keyring ownership or permissions before sudo APT operations")
test.require(
    codexDesktopAppCommand.range(of: "if ! verify_chatgpt_installation \"$before_version\"")!.lowerBound
        < codexDesktopAppCommand.range(of: "UPDATE:current", options: .backwards)!.lowerBound,
    "the updater's current fast path must run full installation integrity verification before reporting success"
)
test.require(codexDesktopAppCommand.contains("install \"$package=$target_version\""), "Linux app updates should request the exact verified ChatGPT candidate")
test.require(codexDesktopAppCommand.contains("--only-upgrade") && codexDesktopAppCommand.contains("dpkg -V \"$package\""), "Linux app updates should update only an existing package and verify it afterward")
test.require(codexDesktopAppCommand.contains("systemd-run --user --collect --no-block"), "a previously running Linux app should relaunch through its active user manager")
test.require(codexDesktopAppCommand.contains("main_pattern='^/usr/lib/chatgpt/ChatGPT([[:space:]]|$)'"), "Linux relaunch should target the ChatGPT main process even when it has arguments")
test.require(!codexDesktopAppCommand.contains("pkill -TERM -x codex"), "desktop app updates must not terminate independent Codex CLI processes")
test.require(codexDesktopAppCommand.contains("com.openai.codex"), "Codex app updater should verify the OpenAI bundle identifier")
test.require(codexDesktopAppCommand.contains("persistent.oaistatic.com/codex-app-prod/appcast.xml"), "Codex app updater should use the official update feed")
test.require(codexDesktopAppCommand.contains("TeamIdentifier") && codexDesktopAppCommand.contains("2DC432GLL2"), "Codex app updater should verify OpenAI's signing team")
test.require(codexDesktopAppCommand.contains("codesign --verify --deep --strict"), "Codex app updater should verify the downloaded app before installation")
test.require(codexDesktopAppCommand.contains("Fleetlight-ChatGPT-backup"), "Codex app updater should preserve a rollback copy during installation")
test.require(codexDesktopAppCommand.contains("/bin/mv \"$staged\" \"$app\""), "Codex app updater should replace the verified bundle with a fast same-volume move")
test.require(!codexDesktopAppCommand.contains("/usr/bin/ditto \"$staged\" \"$app\""), "Codex app updater should avoid a long partial copy into Applications")
test.require(codexDesktopAppCommand.contains("after_team=") && codexDesktopAppCommand.contains("UPDATE:rollback-failed"), "Codex app updater should recheck the signing team and report rollback failures precisely")
test.require(codexDesktopAppCommand.contains("launch_attempt") && codexDesktopAppCommand.contains("launchctl asuser") && codexDesktopAppCommand.contains("RELAUNCH:%s"), "Codex app updater should retry and verify that the app reopened")
test.require(!codexDesktopAppCommand.contains("System Events"), "Codex app updater should not require macOS UI automation permission")
test.require(codexDesktopAppCommand.contains("AFTER_BUILD:"), "Codex app updater should verify the installed build after relaunch")

let currentCodexDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nBEFORE_VERSION:26.707.62119\nBEFORE_BUILD:5211\nAFTER_VERSION:26.707.62119\nAFTER_BUILD:5211\nUPDATE:current\nVERIFY:current\n",
    stderr: "",
    elapsedMilliseconds: 1_500,
    timedOut: false
)
let currentCodexDesktopOutcome = CodexDesktopAppUpdateParser.outcome(from: currentCodexDesktopApp)
test.require(currentCodexDesktopOutcome.status == .current, "an up-to-date Codex app should be a successful current result")
test.require(currentCodexDesktopOutcome.activeBuild == "5211", "current Codex app results should retain the verified build")

let currentLinuxDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-apt\nBEFORE_VERSION:26.803.81509\nTARGET_VERSION:26.803.81509\nAVAILABLE_VERSION:26.803.81509\nAFTER_VERSION:26.803.81509\nRELAUNCH:not-needed\nUPDATE:current\nVERIFY:current\n",
    stderr: "",
    elapsedMilliseconds: 1_500,
    timedOut: false
)
let currentLinuxDesktopOutcome = CodexDesktopAppUpdateParser.outcome(from: currentLinuxDesktopApp)
test.require(
    currentLinuxDesktopOutcome.status == .current
        && currentLinuxDesktopOutcome.platform == .linux
        && currentLinuxDesktopOutcome.provider == .linuxAPT
        && currentLinuxDesktopOutcome.availableVersion == "26.803.81509",
    "current Linux ChatGPT packages should retain their verified provider and candidate"
)

let updatedCodexDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nBEFORE_VERSION:26.707.62119\nBEFORE_BUILD:5211\nAFTER_VERSION:26.708.10000\nAFTER_BUILD:5220\nRELAUNCH:ok\nUPDATE:ok\nVERIFY:updated\n",
    stderr: "",
    elapsedMilliseconds: 48_000,
    timedOut: false
)
let updatedCodexDesktopOutcome = CodexDesktopAppUpdateParser.outcome(from: updatedCodexDesktopApp)
test.require(updatedCodexDesktopOutcome.status == .updated, "a changed signed app build should be reported as updated")
test.require(updatedCodexDesktopOutcome.detail.contains("26.708.10000"), "updated Codex app results should name the installed version")

let updatedLinuxDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-apt\nBEFORE_VERSION:26.803.81509\nTARGET_VERSION:26.900.10000\nAVAILABLE_VERSION:26.900.10000\nAFTER_VERSION:26.900.10000\nRELAUNCH:ok\nUPDATE:ok\nVERIFY:updated\n",
    stderr: "",
    elapsedMilliseconds: 48_000,
    timedOut: false
)
let updatedLinuxDesktopOutcome = CodexDesktopAppUpdateParser.outcome(from: updatedLinuxDesktopApp)
test.require(
    updatedLinuxDesktopOutcome.status == .updated
        && updatedLinuxDesktopOutcome.activeVersion == "26.900.10000"
        && updatedLinuxDesktopOutcome.provider == .linuxAPT,
    "verified Linux package updates should retain their active version and provider"
)
for verification in ["current", "updated"] {
    let partialFailedUpdate = CommandResult(
        exitCode: 3,
        stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nAFTER_VERSION:26.900.10000\nVERIFY:\(verification)\n",
        stderr: "local execution failed after partial output",
        elapsedMilliseconds: 10,
        timedOut: false
    )
    test.require(
        CodexDesktopAppUpdateParser.outcome(from: partialFailedUpdate).status == .failed,
        "nonzero desktop updates must not accept partial \(verification) success markers"
    )
}

let updatedWithoutRelaunch = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nBEFORE_VERSION:26.707.62119\nBEFORE_BUILD:5211\nAFTER_VERSION:26.708.10000\nAFTER_BUILD:5220\nRELAUNCH:failed\nUPDATE:ok\nVERIFY:updated\n",
    stderr: "",
    elapsedMilliseconds: 78_000,
    timedOut: false
)
let updatedWithoutRelaunchOutcome = CodexDesktopAppUpdateParser.outcome(from: updatedWithoutRelaunch)
test.require(updatedWithoutRelaunchOutcome.status == .failed, "an app that did not reopen should remain visible as an incomplete operation")
test.require(updatedWithoutRelaunchOutcome.activeVersion == "26.708.10000", "relaunch failures should retain the successfully installed version")
test.require(updatedWithoutRelaunchOutcome.detail.contains("did not reopen"), "a relaunch failure should be visible instead of silently reported as complete")

let invalidLinuxUpdateSource = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-apt\nBEFORE_VERSION:26.803.81509\nUPDATE:source-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 400,
    timedOut: false
)
test.require(
    CodexDesktopAppUpdateParser.outcome(from: invalidLinuxUpdateSource).detail.contains("official provider")
        && CodexDesktopAppUpdateParser.outcome(from: invalidLinuxUpdateSource).provider == nil,
    "Linux desktop updates should explain a source identity mismatch"
)
let invalidCurrentLinuxInstallation = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-apt\nBEFORE_VERSION:26.803.81509\nAFTER_VERSION:26.803.81509\nUPDATE:installation-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 400,
    timedOut: false
)
let invalidCurrentLinuxInstallationOutcome = CodexDesktopAppUpdateParser.outcome(from: invalidCurrentLinuxInstallation)
test.require(
    invalidCurrentLinuxInstallationOutcome.status == .failed
        && invalidCurrentLinuxInstallationOutcome.activeVersion == "26.803.81509"
        && invalidCurrentLinuxInstallationOutcome.detail.contains("current by version"),
    "an updater no-op must expose failed integrity instead of falsely verifying the current version"
)

let invalidSignatureCodexDesktopApp = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nBEFORE_VERSION:26.707.62119\nBEFORE_BUILD:5211\nUPDATE:signature-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 400,
    timedOut: false
)
test.require(
    CodexDesktopAppUpdateParser.outcome(from: invalidSignatureCodexDesktopApp).detail.contains("verified"),
    "invalid Codex app downloads should report a verification failure"
)

let restoredCodexDesktopApp = CommandResult(
    exitCode: 3,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nBEFORE_VERSION:26.707.62119\nBEFORE_BUILD:5211\nUPDATE:post-install-invalid\nVERIFY:failed\n",
    stderr: "",
    elapsedMilliseconds: 400,
    timedOut: false
)
test.require(
    CodexDesktopAppUpdateParser.outcome(from: restoredCodexDesktopApp).detail.contains("previous version was restored"),
    "post-install verification failures should explain that rollback succeeded"
)

let macmini = FleetHost.canonicalDefaults.first(where: { $0.id == "mac-mini" })!
test.require(macmini.routes.count == 5, "Mac mini should have direct plus four recovery routes")
test.require(macmini.services == [.udacity], "Mac mini should monitor the live Udacity endpoint")
test.require(macmini.supportsCodexDesktopApp, "Mac mini should expose Codex desktop app updates")
let mediaHost = FleetHost.defaults.first(where: { $0.id == "media-server" })!
test.require(mediaHost.routes.map(\.alias) == ["media-server-direct", "media-server-via-desk-pc"], "Media Server should try direct Tailscale before the Desk PC recovery route")
let officeHost = FleetHost.defaults.first(where: { $0.id == "office-pc" })!
test.require(officeHost.routes.map(\.alias) == ["office-pc-direct", "office-pc-via-file-server", "office-pc-via-desk-pc"], "Office PC should retain independent direct, physical-LAN, and Desk PC routes")
let deskHost = FleetHost.defaults.first(where: { $0.id == "desk-pc" })!
test.require(deskHost.routes.map(\.alias) == ["desk-pc-direct", "desk-pc-lan-current"], "Desk PC should expose its direct and LAN routes separately")
let spareHost = FleetHost.defaults.first(where: { $0.id == "spare-pc" })!
test.require(spareHost.routes.map(\.alias) == ["spare-pc-direct", "spare-pc-lan-current", "spare-pc-via-desk-pc"], "Spare PC should prefer direct Tailscale while retaining LAN recovery")
let fileServerHost = FleetHost.defaults.first(where: { $0.id == "file-server" })!
test.require(fileServerHost.routes.map(\.alias) == ["file-server-direct", "file-server-via-office-pc", "file-server-via-desk-pc"], "File Server should retain Office PC and Desk PC recovery routes")
test.require(FleetHost.defaults.allSatisfy { $0.id != "retired-server" }, "removed machines must not return in the compiled fleet")
test.require(FleetHost.defaults.first(where: { $0.id == "laptop-mac" })!.supportsCodexDesktopApp, "This Mac should expose Codex desktop app updates")
test.require(FleetHost.defaults.filter { $0.codexDesktopAppPlatform == .linux }.count == 5, "all five configured Linux desktop installations should expose ChatGPT app updates")
test.require(FleetHost.defaults.filter(\.supportsLinuxUpdates).count == 5, "all five managed Linux machines should expose system updates")
test.require(!macmini.supportsLinuxUpdates, "macOS machines should not appear in Linux system updates")
test.require(Set(FleetHost.canonicalDefaults.filter(\.isFleetlightObserver).map(\.id)) == ["laptop-mac", "mac-mini"], "only the two Fleetlight Macs should participate in observer agreement")
test.require(FleetConfiguration.default.validationErrors.isEmpty, "the private canonical fleet configuration should validate")
let fleetConfigurationRoundTrip = try! JSONDecoder().decode(
    FleetConfiguration.self,
    from: JSONEncoder().encode(FleetConfiguration.default)
)
test.require(fleetConfigurationRoundTrip == FleetConfiguration.default, "fleet configuration should round-trip without resolving This Mac")
let duplicateFleetConfiguration = FleetConfiguration(hosts: [
    FleetHost.canonicalDefaults[0],
    FleetHost.canonicalDefaults[0],
])
test.require(duplicateFleetConfiguration.validationErrors.contains(where: { $0.contains("IDs must be unique") }), "duplicate machine IDs should be rejected")
let orderingConfiguration = FleetConfiguration(hosts: FleetHost.canonicalDefaults, primaryObserverID: "mac-mini")
let defaultOrder = orderingConfiguration.hosts.map(\.id)
func movedOrder(_ id: String, beside target: String, after: Bool) -> [String]? {
    orderingConfiguration.movingHost(id: id, beside: target, after: after)?.hosts.map(\.id)
}
let lastDefaultID = defaultOrder[defaultOrder.count - 1]
test.require(movedOrder(lastDefaultID, beside: defaultOrder[0], after: false) == [lastDefaultID] + defaultOrder.dropLast(),
             "a machine dropped on the top half of the first row goes first")
test.require(movedOrder(defaultOrder[0], beside: lastDefaultID, after: true) == Array(defaultOrder.dropFirst()) + [defaultOrder[0]],
             "a machine dropped on the bottom half of the last row goes last")
test.require(movedOrder(defaultOrder[0], beside: defaultOrder[1], after: false) == defaultOrder
             && movedOrder(defaultOrder[1], beside: defaultOrder[0], after: true) == defaultOrder,
             "dropping a machine beside its own place keeps the order")
test.require(movedOrder(defaultOrder[0], beside: defaultOrder[2], after: false) == [defaultOrder[1], defaultOrder[0]] + defaultOrder.dropFirst(2),
             "moving down lands just above the row it was dropped on")
test.require(movedOrder(defaultOrder[0], beside: defaultOrder[0], after: true) == nil
             && movedOrder("missing", beside: defaultOrder[0], after: false) == nil
             && movedOrder(defaultOrder[0], beside: "missing", after: false) == nil,
             "moving onto itself or with an unknown machine changes nothing")
test.require(orderingConfiguration.movingHost(id: defaultOrder[0], beside: lastDefaultID, after: true).map {
                 $0.primaryObserverID == "mac-mini" && $0.version == orderingConfiguration.version
                     && $0.validationErrors.isEmpty && Set($0.hosts) == Set(orderingConfiguration.hosts)
             } == true,
             "a reorder keeps every machine, the primary observer and a valid configuration")
let unsafeRouteConfiguration = FleetConfiguration(hosts: [
    FleetHost(
        id: "observer",
        displayName: "Observer",
        systemImage: "macmini",
        isFleetlightObserver: true,
        supportsCodexDesktopApp: true,
        routes: [SSHRoute(alias: "-oProxyCommand=bad", displayName: "Unsafe")]
    ),
])
test.require(unsafeRouteConfiguration.validationErrors.contains(where: { $0.contains("route alias") }), "option-like SSH destinations should be rejected")

let portableHosts = [
    FleetHost(
        id: "primary-mac",
        displayName: "This Mac",
        systemImage: "laptopcomputer",
        isLocal: true,
        routes: [SSHRoute(alias: "local", displayName: "Local process")]
    ),
    FleetHost(
        id: "studio-mac",
        displayName: "Studio Mac",
        systemImage: "macmini",
        routes: [SSHRoute(alias: "studio-mac", displayName: "Direct")]
    ),
]
let studioResolvedHosts = FleetHost.resolvingLocalHost(in: portableHosts, hostname: "STUDIO-MAC.example.net")
let resolvedStudio = studioResolvedHosts.first(where: { $0.id == "studio-mac" })!
let resolvedPrimary = studioResolvedHosts.first(where: { $0.id == "primary-mac" })!
test.require(studioResolvedHosts.filter(\.isLocal).map(\.id) == ["studio-mac"], "the running Mac should become the only local host")
test.require(resolvedStudio.displayName == "This Mac" && resolvedStudio.routes.first?.alias == "local", "the running Mac should use the local process route")
test.require(resolvedPrimary.displayName == "Primary Mac" && resolvedPrimary.routes.first?.alias == "primary-mac", "the previous local Mac should become a named SSH host")
test.require(FleetHost.resolvingLocalHost(in: portableHosts, hostname: "unknown-mac") == portableHosts, "an unknown hostname should preserve the configured local host")
test.require(
    FleetHost.resolvingLocalHost(in: portableHosts, hostnames: ["customer.example.net", "studio-mac"]).first(where: { $0.id == "studio-mac" })!.isLocal,
    "the localized Mac name should win when DNS reports an unrelated provider hostname"
)

let metricFromSnapshot = MetricSample(hostID: "example", snapshot: verifiedSnapshot)
test.require(metricFromSnapshot.routeName == "Via Relay", "metric samples should retain the route")
test.require(metricFromSnapshot.pingMilliseconds == 42, "metric samples should retain ping")
test.require(metricFromSnapshot.pingJitterMilliseconds == 6, "metric samples should retain jitter")
test.require(metricFromSnapshot.packetLossPercent == 0, "metric samples should retain packet loss")
test.require(metricFromSnapshot.serviceAttentionCount == 1, "metric samples should count service alerts")
test.require(metricFromSnapshot.detail == verifiedSnapshot.detail, "metric samples should retain probe details")

let history = [
    MetricSample(hostID: "example", state: .online, pingMilliseconds: 10, pingJitterMilliseconds: 2, packetLossPercent: 0, latencyMilliseconds: 100, probeDurationMilliseconds: 150),
    MetricSample(hostID: "example", state: .unreachable),
    MetricSample(hostID: "example", state: .online, pingMilliseconds: 20, pingJitterMilliseconds: 4, packetLossPercent: 0, latencyMilliseconds: 200, probeDurationMilliseconds: 250, serviceAttentionCount: 1),
    MetricSample(hostID: "example", state: .online, pingMilliseconds: 30, pingJitterMilliseconds: 6, packetLossPercent: 3, latencyMilliseconds: 300, probeDurationMilliseconds: 350),
    MetricSample(hostID: "example", state: .unreachable),
]
test.require(HistoryAnalyzer.availabilityPercent(samples: history) == 60, "availability should include unreachable samples")
test.require(HistoryAnalyzer.averageConnectionReadyMilliseconds(samples: history) == 200, "average ready time should use online samples")
test.require(HistoryAnalyzer.averagePingMilliseconds(samples: history) == 20, "average ping should use online samples")
test.require(HistoryAnalyzer.averagePingJitterMilliseconds(samples: history) == 4, "average jitter should use measured samples")
test.require(HistoryAnalyzer.averagePacketLossPercent(samples: history) == 1, "average packet loss should use measured samples")
test.require(HistoryAnalyzer.averageProbeDurationMilliseconds(samples: history) == 250, "average probe duration should remain separate")
test.require(HistoryAnalyzer.averageProbeWorkMilliseconds(samples: history) == 50, "average check work should remain separate")
test.require(HistoryAnalyzer.incidentCount(samples: history) == 2, "incident transitions should be counted")
test.require(HistoryAnalyzer.availabilityPercent(samples: []) == nil, "empty history should not invent availability")
let historySummary = HistoryAnalyzer.summary(samples: history)
test.require(historySummary.sampleCount == history.count, "one-pass history summaries should retain the sample count")
test.require(historySummary.availabilityPercent == HistoryAnalyzer.availabilityPercent(samples: history), "summary availability should match the established analyzer")
test.require(historySummary.averageConnectionReadyMilliseconds == HistoryAnalyzer.averageConnectionReadyMilliseconds(samples: history), "summary ready timing should match the established analyzer")
test.require(historySummary.averagePingMilliseconds == HistoryAnalyzer.averagePingMilliseconds(samples: history), "summary ping should match the established analyzer")
test.require(historySummary.averagePingJitterMilliseconds == HistoryAnalyzer.averagePingJitterMilliseconds(samples: history), "summary jitter should match the established analyzer")
test.require(historySummary.averagePacketLossPercent == HistoryAnalyzer.averagePacketLossPercent(samples: history), "summary loss should match the established analyzer")
test.require(historySummary.averageProbeDurationMilliseconds == HistoryAnalyzer.averageProbeDurationMilliseconds(samples: history), "summary probe timing should match the established analyzer")
test.require(historySummary.averageProbeWorkMilliseconds == HistoryAnalyzer.averageProbeWorkMilliseconds(samples: history), "summary work timing should match the established analyzer")
test.require(historySummary.incidentCount == HistoryAnalyzer.incidentCount(samples: history), "summary incidents should match the established analyzer")

let windowNow = ISO8601DateFormatter().date(from: "2026-07-12T12:00:00Z")!
let windowHistory = [
    MetricSample(timestamp: windowNow.addingTimeInterval(-7_200), hostID: "example", state: .online),
    MetricSample(timestamp: windowNow.addingTimeInterval(-1_800), hostID: "example", state: .online),
    MetricSample(timestamp: windowNow.addingTimeInterval(-3_600), hostID: "example", state: .online),
    MetricSample(timestamp: windowNow.addingTimeInterval(60), hostID: "example", state: .online),
]
let oneHourHistory = HistoryAnalyzer.recentSamples(windowHistory, hours: 1, now: windowNow)
test.require(oneHourHistory.count == 2, "one-hour trends should include the cutoff sample")
test.require(oneHourHistory.first?.timestamp == windowNow.addingTimeInterval(-3_600), "trend samples should remain chronological")
test.require(oneHourHistory.allSatisfy { $0.timestamp <= windowNow }, "trend windows should reject future-dated samples")
test.require(HistoryAnalyzer.recentSamples(windowHistory, hours: 6, now: windowNow).count == 3, "wider trend ranges should include older samples")
let sortedWindowHistory = windowHistory.sorted { $0.timestamp < $1.timestamp }
test.require(
    HistoryAnalyzer.recentSortedSamples(sortedWindowHistory, hours: 1, now: windowNow) == oneHourHistory,
    "indexed history windows should match the existing inclusive cutoff behavior"
)
test.require(
    HistoryAnalyzer.recentSortedSamples(sortedWindowHistory, hours: 1, now: windowNow).allSatisfy { $0.timestamp <= windowNow },
    "indexed trend windows should reject future-dated samples"
)
let indexedWindowHistory = HistoryIndexBuilder.build(samples: windowHistory + [
    MetricSample(timestamp: windowNow, hostID: "second", state: .online)
])
test.require(indexedWindowHistory["example"]?.map(\.timestamp) == sortedWindowHistory.map(\.timestamp), "history indexing should repair only an out-of-order host")
test.require(indexedWindowHistory["second"]?.count == 1, "history indexing should group samples by host")
test.require(HistoryAnalyzer.nearestSample(to: windowNow.addingTimeInterval(-10_000), in: sortedWindowHistory) == sortedWindowHistory.first, "nearest history lookup should clamp before the first sample")
test.require(HistoryAnalyzer.nearestSample(to: windowNow.addingTimeInterval(10_000), in: sortedWindowHistory) == sortedWindowHistory.last, "nearest history lookup should clamp after the last sample")
test.require(HistoryAnalyzer.nearestSample(to: sortedWindowHistory[1].timestamp, in: sortedWindowHistory) == sortedWindowHistory[1], "nearest history lookup should return an exact match")
let midpoint = sortedWindowHistory[0].timestamp.addingTimeInterval(sortedWindowHistory[1].timestamp.timeIntervalSince(sortedWindowHistory[0].timestamp) / 2)
test.require(HistoryAnalyzer.nearestSample(to: midpoint, in: sortedWindowHistory) == sortedWindowHistory[0], "equidistant history lookup should prefer the earlier point")
var largeTrendHistory: [MetricSample] = []
largeTrendHistory.reserveCapacity(10_000)
for index in 0..<10_000 {
    let state: HostState = index == 4_321 ? .unreachable : .online
    let ping = index == 7_654 ? 9_999 : 20 + index % 5
    largeTrendHistory.append(MetricSample(
        timestamp: windowNow.addingTimeInterval(Double(index)),
        hostID: "example",
        state: state,
        pingMilliseconds: ping,
        packetLossPercent: index == 6_543 ? 25 : 0,
        diskPercent: 40 + index % 3
    ))
}
let downsampledTrendHistory = TrendSampleDownsampler.downsample(largeTrendHistory, maxPoints: 360)
test.require(downsampledTrendHistory.count <= 360, "large trend charts should respect their rendering budget")
test.require(downsampledTrendHistory.first == largeTrendHistory.first && downsampledTrendHistory.last == largeTrendHistory.last, "trend downsampling should preserve endpoints")
test.require(downsampledTrendHistory.contains(where: { $0.pingMilliseconds == 9_999 }), "trend downsampling should preserve isolated timing spikes")
test.require(downsampledTrendHistory.contains(where: { $0.state == .unreachable }), "trend downsampling should preserve outages")
test.require(downsampledTrendHistory.contains(where: { ($0.packetLossPercent ?? 0) > 0 }), "trend downsampling should preserve packet loss")
test.require(TrendSampleDownsampler.downsample(Array(largeTrendHistory.prefix(50)), maxPoints: 600) == Array(largeTrendHistory.prefix(50)), "small trend sets should remain unchanged")
let segmentStart = windowNow.addingTimeInterval(-1_000)
let segmentSource = [
    MetricSample(timestamp: segmentStart, hostID: "example", state: .online, pingMilliseconds: 20),
    MetricSample(timestamp: segmentStart.addingTimeInterval(60), hostID: "example", state: .online, pingMilliseconds: 21),
    MetricSample(timestamp: segmentStart.addingTimeInterval(120), hostID: "example", state: .unreachable),
    MetricSample(timestamp: segmentStart.addingTimeInterval(180), hostID: "example", state: .online, pingMilliseconds: 22),
    MetricSample(timestamp: segmentStart.addingTimeInterval(240), hostID: "example", state: .online),
    MetricSample(timestamp: segmentStart.addingTimeInterval(300), hostID: "example", state: .online, pingMilliseconds: 23),
    MetricSample(timestamp: segmentStart.addingTimeInterval(700), hostID: "example", state: .online, pingMilliseconds: 24),
]
let segmentRendered = [segmentSource[0], segmentSource[1], segmentSource[3], segmentSource[5], segmentSource[6]]
let gapSafeSegments = TrendLineSegmenter.segments(
    source: segmentSource,
    rendered: segmentRendered,
    maximumGap: 180,
    isRenderable: { $0.state == .online && $0.pingMilliseconds != nil }
)
test.require(gapSafeSegments.map(\.count) == [2, 1, 1, 1], "trend lines should split at outages, missing metric values, and excessive time gaps")
test.require(gapSafeSegments.flatMap { $0 }.map(\.id) == segmentRendered.map(\.id), "gap-safe trend segments should preserve rendered point order and endpoints")
let continuousRendered = [segmentSource[0], segmentSource[3]]
let continuousSource = [segmentSource[0], segmentSource[1], MetricSample(timestamp: segmentStart.addingTimeInterval(120), hostID: "example", state: .online, pingMilliseconds: 21), segmentSource[3]]
test.require(
    TrendLineSegmenter.segments(source: continuousSource, rendered: continuousRendered, maximumGap: 180, isRenderable: { $0.pingMilliseconds != nil }).map(\.count) == [2],
    "downsampled points should remain connected when full-resolution samples prove continuity"
)
test.require(TrendLineSegmenter.segments(source: segmentSource, rendered: segmentRendered, maximumGap: 180, isRenderable: { _ in false }).isEmpty, "all-missing trend series should produce no line segments")
var sustainedLossHistory: [MetricSample] = []
sustainedLossHistory.reserveCapacity(10_000)
for index in 0..<10_000 {
    let loss: Double = (1_000..<9_000).contains(index) ? 10 : 0
    sustainedLossHistory.append(MetricSample(
        timestamp: windowNow.addingTimeInterval(Double(index)),
        hostID: "example",
        state: .online,
        pingMilliseconds: index == 5_000 ? 12_000 : 25,
        packetLossPercent: loss
    ))
}
let sustainedLossDownsample = TrendSampleDownsampler.downsample(sustainedLossHistory, maxPoints: 600)
test.require(sustainedLossDownsample.contains(where: { $0.pingMilliseconds == 12_000 }), "long incidents should not consume the budget reserved for timing extrema")
test.require(sustainedLossDownsample.contains(where: { $0.timestamp == sustainedLossHistory[1_000].timestamp }), "long packet-loss runs should retain their start boundary")
test.require(sustainedLossDownsample.contains(where: { $0.timestamp == sustainedLossHistory[8_999].timestamp }), "long packet-loss runs should retain their end boundary")
let remoteProbeCommand = RemoteCommandBuilder.build(services: [])
test.require(remoteProbeCommand.contains("RESTART_REQUIRED="), "the primary probe should check Linux restart state")
for script in [remoteProbeCommand, linuxRestartRequirementCommand, LinuxUpdateCheckCommandBuilder.build(), LinuxUpdateCommandBuilder.build()] {
    test.require(script.contains("pacman -Qqo") && script.contains("system-restart.json") && script.contains("/var/run/reboot-required"),
                 "probes, update checks, installs and restart preflight should use the same Linux restart signals")
}
test.require(!remoteProbeCommand.contains("sudo"), "restart-state probes should not require elevated privileges")

let fastHost = FleetHost(id: "fast", displayName: "Fast", systemImage: "desktopcomputer")
let slowHost = FleetHost(id: "slow", displayName: "Slow", systemImage: "desktopcomputer")
let offlineHost = FleetHost(id: "offline", displayName: "Offline", systemImage: "desktopcomputer")
let comparisonSnapshots = [
    "fast": HostSnapshot(state: .online, pingMilliseconds: 20, latencyMilliseconds: 200, probeDurationMilliseconds: 500),
    "slow": HostSnapshot(state: .online, pingMilliseconds: 80, latencyMilliseconds: 600, probeDurationMilliseconds: 1_500),
    "offline": HostSnapshot(state: .unreachable, pingMilliseconds: 10, probeDurationMilliseconds: 5_000),
]
let pingRanks = FleetTimingRanker.rank(
    hosts: [slowHost, offlineHost, fastHost],
    snapshots: comparisonSnapshots,
    metric: .ping
)
test.require(pingRanks.map(\.host.id) == ["fast", "slow", "offline"], "online machines should rank before unreachable machines")
test.require(pingRanks.map(\.valueMilliseconds) == [20, 80, 10], "timing rank should retain measured values")
let pingSummary = FleetTimingSummary(ranks: pingRanks)
test.require(pingSummary.measuredCount == 2, "timing summary should count only online measurements")
test.require(pingSummary.comparableCount == 3, "timing summary should count all remote comparison candidates")
test.require(pingSummary.bestMilliseconds == 20, "timing summary should retain the best measured value")
test.require(pingSummary.medianMilliseconds == 50, "timing summary should average the two middle values")
test.require(pingSummary.spreadMilliseconds == 60, "timing summary should measure the best-to-worst spread")
let readyRanks = FleetTimingRanker.rank(
    hosts: [slowHost, fastHost],
    snapshots: comparisonSnapshots,
    metric: .connectionReady
)
test.require(readyRanks.map(\.host.id) == ["fast", "slow"], "SSH-ready ranking should use connection timing")
let localComparisonHost = FleetHost(id: "local", displayName: "Local", systemImage: "laptopcomputer", isLocal: true)
let localComparison = FleetTimingRanker.rank(
    hosts: [localComparisonHost, fastHost],
    snapshots: [
        "local": HostSnapshot(state: .online, latencyMilliseconds: 1, probeDurationMilliseconds: 10),
        "fast": comparisonSnapshots["fast"]!,
    ],
    metric: .connectionReady
)
test.require(localComparison.first?.host.id == "fast", "local process startup must not outrank remote SSH timing")
test.require(localComparison.last?.valueMilliseconds == nil, "local timing should be marked not comparable")
let localComparisonSummary = FleetTimingSummary(ranks: localComparison)
test.require(localComparisonSummary.measuredCount == 1, "local observer timing should not be counted as a measurement")
test.require(localComparisonSummary.comparableCount == 1, "local observer should not be counted as a comparable machine")
let roundedMedianSummary = FleetTimingSummary(ranks: [
    FleetTimingRank(host: fastHost, snapshot: comparisonSnapshots["fast"]!, valueMilliseconds: 20),
    FleetTimingRank(host: slowHost, snapshot: comparisonSnapshots["slow"]!, valueMilliseconds: 81),
])
test.require(roundedMedianSummary.medianMilliseconds == 51, "an even median should round a half millisecond to the nearest whole millisecond")
let checkRanks = FleetTimingRanker.rank(
    hosts: [slowHost, fastHost],
    snapshots: comparisonSnapshots,
    metric: .checks
)
test.require(checkRanks.map(\.valueMilliseconds) == [300, 900], "check ranking should subtract SSH readiness from full probe")
let comparisonReport = FleetComparisonReportBuilder.build(metric: .ping, ranks: pingRanks, generatedAt: windowNow)
test.require(comparisonReport.contains("Fleetlight comparison — Ping"), "comparison report should identify the metric")
test.require(comparisonReport.contains("Ordering: Speed (fastest current timing first)"), "comparison report should state its speed ordering mode")
test.require(comparisonReport.contains("Fast: 20 ms · fastest"), "comparison report should mark the fastest machine")
test.require(comparisonReport.contains("Slow: 80 ms · +60 ms"), "comparison report should show the gap from fastest")
let guardedHistoryReference = FleetHistoryReferenceTimeResolver.resolve(
    lastRefresh: windowNow.addingTimeInterval(-60),
    newestSampleAt: windowNow.addingTimeInterval(86_400),
    now: windowNow
)
test.require(guardedHistoryReference == windowNow, "a future-dated history sample must not move comparison windows beyond now")
test.require(
    FleetHistoryReferenceTimeResolver.resolve(lastRefresh: nil, newestSampleAt: nil, now: windowNow) == windowNow,
    "history without refresh or samples should anchor comparisons to now"
)

let historicalPing = FleetTimingHistoryAnalyzer.summarize(
    samples: [
        MetricSample(timestamp: windowNow.addingTimeInterval(-1_800), hostID: "offline", state: .online, pingMilliseconds: 20),
        MetricSample(timestamp: windowNow.addingTimeInterval(-1_800), hostID: "offline", state: .online, pingMilliseconds: 22),
        MetricSample(timestamp: windowNow.addingTimeInterval(-1_200), hostID: "offline", state: .online, pingMilliseconds: 21),
        MetricSample(timestamp: windowNow.addingTimeInterval(-600), hostID: "offline", state: .online, pingMilliseconds: 99),
        MetricSample(timestamp: windowNow.addingTimeInterval(-600), hostID: "offline", state: .unreachable, pingMilliseconds: 1),
        MetricSample(timestamp: windowNow.addingTimeInterval(-300), hostID: "offline", state: .online, pingMilliseconds: -5),
        MetricSample(timestamp: windowNow.addingTimeInterval(60), hostID: "offline", state: .online, pingMilliseconds: 1),
    ],
    metric: .ping,
    endAt: windowNow
)
test.require(historicalPing.averageMilliseconds == 22, "historical comparison should keep the last valid correction per timestamp")
test.require(historicalPing.sampleCount == 2, "historical comparison should let an invalid last correction suppress an older duplicate sample")
let historicalChecks = FleetTimingHistoryAnalyzer.summarize(
    samples: [
        MetricSample(timestamp: windowNow.addingTimeInterval(-3), hostID: "fast", state: .online, latencyMilliseconds: 100, probeDurationMilliseconds: 250),
        MetricSample(timestamp: windowNow.addingTimeInterval(-2), hostID: "fast", state: .online, latencyMilliseconds: 300, probeDurationMilliseconds: 250),
        MetricSample(timestamp: windowNow.addingTimeInterval(-1), hostID: "fast", state: .online, latencyMilliseconds: 100, probeDurationMilliseconds: nil),
    ],
    metric: .checks,
    endAt: windowNow
)
test.require(historicalChecks.averageMilliseconds == 150, "historical checks should ignore incomplete and invalid timing pairs")
test.require(historicalChecks.sampleCount == 1, "historical checks should count only usable timing pairs")
let historicalRanks = FleetTimingRanker.rank(
    hosts: [offlineHost, localComparisonHost, fastHost],
    snapshots: [
        "offline": HostSnapshot(state: .unreachable, pingMilliseconds: 10, routeName: "current-route"),
        "local": HostSnapshot(state: .online),
        "fast": comparisonSnapshots["fast"]!,
    ],
    history: [
        "offline": FleetTimingHistoryMeasurement(averageMilliseconds: 10, sampleCount: 2),
        "local": FleetTimingHistoryMeasurement(averageMilliseconds: 1, sampleCount: 5),
        "fast": FleetTimingHistoryMeasurement(averageMilliseconds: 20, sampleCount: 1),
    ]
)
test.require(historicalRanks.map(\.host.id) == ["offline", "fast", "local"], "historical comparison should rank verified averages even when the fastest machine is currently offline")
test.require(historicalRanks[0].isMeasured, "current availability must not erase verified history")
test.require(historicalRanks.last?.valueMilliseconds == nil, "the local observer must remain excluded from historical SSH comparison")
let historicalSummary = FleetTimingSummary(ranks: historicalRanks)
test.require(historicalSummary.measuredCount == 2, "historical summary should count verified remote averages")
test.require(historicalSummary.medianMilliseconds == 15, "historical summary should calculate the rounded typical average")
let historicalReport = FleetComparisonReportBuilder.build(
    metric: .ping,
    ranks: historicalRanks,
    scopeLabel: "6h verified average",
    generatedAt: windowNow
)
test.require(historicalReport.contains("6h verified average"), "historical report should name its selected window")
test.require(historicalReport.contains("Offline: 10 ms · fastest · 2 verified samples · currently unreachable"), "historical report should include value, delta, evidence, and qualified current state")
test.require(!historicalReport.contains("current-route"), "historical reports must not attribute a current route to a window average")
test.require(historicalReport.contains("Local: unavailable · local observer excluded"), "historical reports should label the local observer without fake sample evidence")

let boundedPeriodComparison = FleetTimingHistoryAnalyzer.compare(
    samples: [
        MetricSample(timestamp: windowNow.addingTimeInterval(-7_201), hostID: "period", state: .online, pingMilliseconds: 1),
        MetricSample(timestamp: windowNow.addingTimeInterval(-7_200), hostID: "period", state: .online, pingMilliseconds: 100),
        MetricSample(timestamp: windowNow.addingTimeInterval(-5_400), hostID: "period", state: .online, pingMilliseconds: 120),
        MetricSample(timestamp: windowNow.addingTimeInterval(-5_400), hostID: "period", state: .online, pingMilliseconds: 140),
        MetricSample(timestamp: windowNow.addingTimeInterval(-4_500), hostID: "period", state: .online, pingMilliseconds: 90),
        MetricSample(timestamp: windowNow.addingTimeInterval(-4_500), hostID: "period", state: .unreachable, pingMilliseconds: 90),
        MetricSample(timestamp: windowNow.addingTimeInterval(-3_600), hostID: "period", state: .online, pingMilliseconds: 80),
        MetricSample(timestamp: windowNow.addingTimeInterval(-1_800), hostID: "period", state: .online, pingMilliseconds: 60),
        MetricSample(timestamp: windowNow.addingTimeInterval(-900), hostID: "period", state: .online, pingMilliseconds: -5),
        MetricSample(timestamp: windowNow, hostID: "period", state: .online, pingMilliseconds: 70),
        MetricSample(timestamp: windowNow.addingTimeInterval(1), hostID: "period", state: .online, pingMilliseconds: 1),
    ],
    metric: .ping,
    endAt: windowNow,
    windowHours: 1
)
test.require(boundedPeriodComparison.previous.averageMilliseconds == 120, "the previous comparison window should include its lower bound and keep the last raw correction per timestamp")
test.require(boundedPeriodComparison.previous.sampleCount == 2, "invalid last corrections should replace, rather than fall back to, earlier duplicate samples")
test.require(boundedPeriodComparison.current.averageMilliseconds == 70, "the current comparison window should include its lower and upper bounds")
test.require(boundedPeriodComparison.current.sampleCount == 3, "period comparison should reject invalid, outside-window, and future samples")
test.require(boundedPeriodComparison.deltaMilliseconds == -50, "period delta should be signed current minus previous")
test.require(abs((boundedPeriodComparison.percentChange ?? 0) - (-41.666_666_7)) < 0.001, "period percent change should use the previous average as its denominator")
test.require(boundedPeriodComparison.direction == .faster, "a material negative timing delta should be faster")
test.require(boundedPeriodComparison.previous.coverageDurationSeconds == 1_800, "previous-period coverage should span the earliest and latest canonical valid samples")
test.require(boundedPeriodComparison.current.coverageDurationSeconds == 3_600, "current-period coverage should include its exact lower and upper boundaries")
test.require(boundedPeriodComparison.previousCoverageRatio == 0.5 && boundedPeriodComparison.currentCoverageRatio == 1, "period coverage ratios should use the selected window duration")
test.require(boundedPeriodComparison.evidenceStrength == .fair, "two paired samples with adequate coverage should provide fair evidence")

let boundedChecksComparison = FleetTimingHistoryAnalyzer.compare(
    samples: [
        MetricSample(timestamp: windowNow.addingTimeInterval(-5_400), hostID: "checks", state: .online, latencyMilliseconds: 100, probeDurationMilliseconds: 250),
        MetricSample(timestamp: windowNow.addingTimeInterval(-4_500), hostID: "checks", state: .online, latencyMilliseconds: 300, probeDurationMilliseconds: 250),
        MetricSample(timestamp: windowNow.addingTimeInterval(-1_800), hostID: "checks", state: .online, latencyMilliseconds: 100, probeDurationMilliseconds: 260),
        MetricSample(timestamp: windowNow.addingTimeInterval(-900), hostID: "checks", state: .online, latencyMilliseconds: 100, probeDurationMilliseconds: nil),
    ],
    metric: .checks,
    endAt: windowNow,
    windowHours: 1
)
test.require(boundedChecksComparison.previous.averageMilliseconds == 150 && boundedChecksComparison.previous.sampleCount == 1, "previous checks comparison should ignore invalid timing pairs")
test.require(boundedChecksComparison.current.averageMilliseconds == 160 && boundedChecksComparison.current.sampleCount == 1, "current checks comparison should ignore incomplete timing pairs")
test.require(boundedChecksComparison.previous.coverageDurationSeconds == 0 && boundedChecksComparison.current.coverageDurationSeconds == 0, "a single canonical sample should have zero coverage duration")
test.require(boundedChecksComparison.evidenceStrength == .limited, "paired one-sample periods should be explicitly limited evidence")

let belowQuarterCoverage = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 24.99),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 4, coverageDurationSeconds: 80),
    windowDurationSeconds: 100
)
let exactQuarterCoverage = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 25),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 4, coverageDurationSeconds: 80),
    windowDurationSeconds: 100
)
let belowStrongCoverage = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 64.99),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 4, coverageDurationSeconds: 80),
    windowDurationSeconds: 100
)
let exactStrongCoverage = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 65),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 4, coverageDurationSeconds: 80),
    windowDurationSeconds: 100
)
let clampedCoverage = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 150),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 4, coverageDurationSeconds: 250),
    windowDurationSeconds: 100
)
let missingPairEvidence = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 90, sampleCount: 4, coverageDurationSeconds: 80),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0),
    windowDurationSeconds: 100
)
test.require(belowQuarterCoverage.evidenceStrength == .limited && belowQuarterCoverage.currentCoveragePercent == 24, "coverage below 25 percent should remain limited and display without rounding across the threshold")
test.require(exactQuarterCoverage.evidenceStrength == .fair && exactQuarterCoverage.currentCoveragePercent == 25, "coverage exactly at 25 percent should advance to fair evidence when sample counts are sufficient")
test.require(belowStrongCoverage.evidenceStrength == .fair && belowStrongCoverage.currentCoveragePercent == 64, "coverage below 65 percent should remain fair and display without rounding across the threshold")
test.require(exactStrongCoverage.evidenceStrength == .strong && exactStrongCoverage.currentCoveragePercent == 65, "coverage exactly at 65 percent should provide strong evidence with four paired samples")
test.require(clampedCoverage.currentCoverageRatio == 1 && clampedCoverage.previousCoveragePercent == 100, "coverage ratios and percentages should clamp malformed spans to the selected window")
test.require(missingPairEvidence.evidenceStrength == .none, "a missing current or previous average should be unpaired regardless of the remaining coverage")

let stableFivePercent = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 105, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 1)
)
let slowerBeyondTolerance = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 106, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 1)
)
let fasterBeyondTolerance = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 94, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 1)
)
let stableTwoMilliseconds = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 12, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 10, sampleCount: 1)
)
let zeroBaseline = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 3, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 0, sampleCount: 1)
)
test.require(stableFivePercent.direction == .stable, "a change exactly at the five-percent tolerance should be stable")
test.require(slowerBeyondTolerance.direction == .slower, "a material positive timing delta should be slower")
test.require(fasterBeyondTolerance.direction == .faster, "a material negative timing delta should be faster")
test.require(stableTwoMilliseconds.direction == .stable, "the absolute two-millisecond tolerance should suppress low-latency noise")
test.require(zeroBaseline.percentChange == nil, "period percent change should be unavailable for a zero baseline")

let baselineOnlyHost = FleetHost(id: "baseline-only", displayName: "Baseline only", systemImage: "desktopcomputer")
let noHistoryHost = FleetHost(id: "no-history", displayName: "No history", systemImage: "desktopcomputer")
let missingBaselineHost = FleetHost(id: "missing-baseline", displayName: "Missing baseline", systemImage: "desktopcomputer")
let stableHost = FleetHost(id: "stable", displayName: "Stable", systemImage: "desktopcomputer")
let emptyPeriodMeasurement = FleetTimingHistoryMeasurement(averageMilliseconds: nil, sampleCount: 0)
let periodRanks = FleetTimingRanker.rank(
    hosts: [
        localComparisonHost,
        noHistoryHost,
        stableHost,
        fastHost,
        baselineOnlyHost,
        offlineHost,
        missingBaselineHost,
        slowHost,
    ],
    snapshots: [
        "local": HostSnapshot(state: .online),
        "no-history": HostSnapshot(state: .online),
        "stable": HostSnapshot(state: .online),
        "fast": HostSnapshot(state: .online),
        "baseline-only": HostSnapshot(state: .unreachable),
        "offline": HostSnapshot(state: .unreachable),
        "missing-baseline": HostSnapshot(state: .online),
        "slow": HostSnapshot(state: .online),
    ],
    periodComparisons: [
        "local": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 1, sampleCount: 2),
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 1, sampleCount: 2)
        ),
        "stable": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 102, sampleCount: 2),
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 100, sampleCount: 2)
        ),
        "fast": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 30, sampleCount: 2),
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 60, sampleCount: 2)
        ),
        "baseline-only": FleetTimingPeriodComparison(
            current: emptyPeriodMeasurement,
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 5, sampleCount: 2)
        ),
        "offline": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 15, sampleCount: 2),
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 30, sampleCount: 2)
        ),
        "missing-baseline": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 40, sampleCount: 1),
            previous: emptyPeriodMeasurement
        ),
        "slow": FleetTimingPeriodComparison(
            current: FleetTimingHistoryMeasurement(averageMilliseconds: 20, sampleCount: 2),
            previous: FleetTimingHistoryMeasurement(averageMilliseconds: 10, sampleCount: 2)
        ),
    ]
)
test.require(
    periodRanks.map(\.host.id) == ["offline", "slow", "fast", "missing-baseline", "stable", "baseline-only", "no-history", "local"],
    "period ranks should use current averages, retain baseline-only evidence, and keep the local observer last"
)
test.require(periodRanks.first?.isMeasured == true && periodRanks.first?.snapshot.state == .unreachable, "verified period timing should remain ranked when a machine is currently offline")
let periodChangeSummary = FleetTimingChangeSummary(ranks: periodRanks)
test.require(periodChangeSummary.fasterCount == 2, "period summary should count faster machines")
test.require(periodChangeSummary.stableCount == 1, "period summary should count stable machines")
test.require(periodChangeSummary.slowerCount == 1, "period summary should count slower machines")
test.require(periodChangeSummary.comparedCount == 4, "period summary should count machines with two comparable windows")
test.require(periodChangeSummary.missingBaselineCount == 1, "period summary should count measured machines without a previous baseline")
test.require(periodChangeSummary.strongEvidenceCount == 0 && periodChangeSummary.fairEvidenceCount == 0 && periodChangeSummary.limitedEvidenceCount == 4 && periodChangeSummary.unpairedEvidenceCount == 3, "period summary should count each evidence-strength tier and every unpaired remote machine")
test.require(periodChangeSummary.biggestMaterialImprovement?.host.id == "fast", "the biggest improvement should use percent first and signed timing delta as its deterministic tie-break")
test.require(periodChangeSummary.biggestMaterialSlowdown?.host.id == "slow", "the biggest slowdown should identify the largest material finite-percent regression")

let zeroStableHost = FleetHost(id: "zero-stable", displayName: "Zero stable", systemImage: "desktopcomputer")
let zeroSlowerHost = FleetHost(id: "zero-slower", displayName: "Zero slower", systemImage: "desktopcomputer")
var changeComparisons = Dictionary(uniqueKeysWithValues: periodRanks.compactMap { rank in
    rank.periodComparison.map { (rank.host.id, $0) }
})
changeComparisons[zeroStableHost.id] = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 2, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 0, sampleCount: 1)
)
changeComparisons[zeroSlowerHost.id] = FleetTimingPeriodComparison(
    current: FleetTimingHistoryMeasurement(averageMilliseconds: 3, sampleCount: 1),
    previous: FleetTimingHistoryMeasurement(averageMilliseconds: 0, sampleCount: 1)
)
var changeSnapshots = Dictionary(uniqueKeysWithValues: periodRanks.map { ($0.host.id, $0.snapshot) })
changeSnapshots[zeroStableHost.id] = HostSnapshot(state: .online)
changeSnapshots[zeroSlowerHost.id] = HostSnapshot(state: .online)
let changeRanks = FleetTimingRanker.rank(
    hosts: periodRanks.map(\.host) + [zeroSlowerHost, zeroStableHost],
    snapshots: changeSnapshots,
    periodComparisons: changeComparisons,
    ordering: .change
)
test.require(
    changeRanks.map(\.host.id) == ["fast", "offline", "stable", "zero-stable", "slow", "zero-slower", "missing-baseline", "baseline-only", "no-history", "local"],
    "change ranking should group faster, stable, and slower pairs before current-only, previous-only, no-data, and the local observer"
)
test.require(changeRanks[0].periodComparison?.percentChange == -50, "change ranking should retain signed percent evidence")
test.require(changeRanks[2].periodComparison?.direction == .stable && changeRanks[3].periodComparison?.direction == .stable, "change ranking should keep finite and zero-baseline stable pairs together")
test.require(changeRanks[5].periodComparison?.percentChange == nil && changeRanks[5].periodComparison?.direction == .slower, "a material zero-baseline delay should be comparable without inventing a percentage")
let changeSummary = FleetTimingChangeSummary(ranks: changeRanks)
test.require(changeSummary.biggestMaterialImprovement?.host.id == "fast", "change summary should retain the largest material improvement after reordering")
test.require(changeSummary.biggestMaterialSlowdown?.host.id == "slow", "a zero-baseline delay should not eclipse a finite-percent slowdown callout")
let zeroOnlySummary = FleetTimingChangeSummary(ranks: [changeRanks[5]])
test.require(zeroOnlySummary.biggestMaterialSlowdown?.host.id == "zero-slower", "a zero-baseline material delay should be the slowdown fallback when no finite-percent regression exists")
let stableOnlySummary = FleetTimingChangeSummary(ranks: [changeRanks[2], changeRanks[3]])
test.require(stableOnlySummary.biggestMaterialImprovement == nil && stableOnlySummary.biggestMaterialSlowdown == nil, "stable evidence must not invent material mover callouts")
let malformedPairRank = FleetTimingRank(
    host: FleetHost(id: "malformed", displayName: "Malformed", systemImage: "desktopcomputer"),
    snapshot: HostSnapshot(state: .online),
    valueMilliseconds: 20,
    evidence: .history(sampleCount: 1),
    periodComparison: FleetTimingPeriodComparison(
        current: FleetTimingHistoryMeasurement(averageMilliseconds: 20, sampleCount: 1),
        previous: FleetTimingHistoryMeasurement(averageMilliseconds: 10, sampleCount: 0)
    )
)
let malformedPairSummary = FleetTimingChangeSummary(ranks: [malformedPairRank])
test.require(malformedPairSummary.comparedCount == 0 && malformedPairSummary.missingBaselineCount == 1, "an average without positive paired sample evidence must not count as a comparison")
test.require(malformedPairSummary.biggestMaterialSlowdown == nil, "malformed evidence must not produce a mover callout")

let periodReport = FleetComparisonReportBuilder.build(
    metric: .ping,
    ranks: periodRanks,
    scopeLabel: "1h vs previous 1h",
    generatedAt: windowNow
)
test.require(periodReport.contains("1h vs previous 1h"), "period report should identify both compared windows")
test.require(periodReport.contains("Offline: 15 ms · fastest · limited evidence · previous 30 ms · faster by 15 ms · coverage 0% current (2 samples) / 0% previous (2 samples) · currently unreachable"), "period report should include evidence strength, per-period coverage, sample counts, direction, and current state")
test.require(periodReport.contains("Slow: 20 ms · +5 ms · limited evidence · previous 10 ms · slower by 10 ms"), "period report should distinguish ranking delta from period change while retaining evidence quality")
test.require(periodReport.contains("Missing baseline: 40 ms · +25 ms · unpaired evidence · previous unavailable · coverage 0% current (1 sample) / 0% previous (0 samples)"), "period report should label a missing pair and retain truthful coverage evidence")
test.require(periodReport.contains("Baseline only: unavailable · unpaired evidence · previous 5 ms · coverage 0% current (0 samples) / 0% previous (2 samples)"), "period report should retain previous evidence and coverage when the current window is unavailable")
test.require(periodReport.contains("Local: unavailable · local observer excluded"), "period report should keep the local observer excluded")
test.require(!periodReport.contains("0 verified samples") && !periodReport.contains("0 previous verified"), "period report should not describe absent evidence as fake zero-sample evidence")

let changeReport = FleetComparisonReportBuilder.build(
    metric: .ping,
    ranks: changeRanks,
    scopeLabel: "1h vs previous 1h",
    ordering: .change,
    generatedAt: windowNow
)
test.require(changeReport.contains("Ordering: Change (faster, stable, then slower; signed percent within each group)"), "change report should state its ordering mode")
test.require(changeReport.contains("1. Fast:") && changeReport.contains("2. Offline:") && changeReport.contains("3. Stable:"), "change report ordinals should reflect the visible change order")
test.require(changeReport.contains("— Missing baseline:") && changeReport.contains("— Baseline only:") && changeReport.contains("— Local:"), "change reports should not assign comparison ordinals to unpaired or local rows")
test.require(changeReport.contains("Zero stable: 2 ms · fastest current timing"), "change reports should compute fastest current timing independently from display order")
test.require(changeReport.contains("Fast: 30 ms · current speed +28 ms from fastest"), "change reports should qualify speed gaps instead of treating the first change row as fastest")

let sortingSnapshots = [
    "fast": HostSnapshot(state: .online, pingMilliseconds: 20),
    "slow": HostSnapshot(state: .online, pingMilliseconds: 250),
    "offline": HostSnapshot(state: .unreachable),
]
let issueSortedHosts = FleetHostSorter.sort(
    hosts: [slowHost, fastHost, offlineHost],
    snapshots: sortingSnapshots,
    thresholds: .default,
    pinnedHostIDs: [],
    mode: .priority
)
test.require(issueSortedHosts.map(\.id) == ["offline", "slow", "fast"], "issues-first sorting should rank unreachable then warning then healthy machines")
let pinnedSortedHosts = FleetHostSorter.sort(
    hosts: [slowHost, fastHost, offlineHost],
    snapshots: sortingSnapshots,
    thresholds: .default,
    pinnedHostIDs: ["fast"],
    mode: .priority
)
test.require(pinnedSortedHosts.map(\.id) == ["fast", "offline", "slow"], "pinned machines should remain above the selected sort order")
test.require(
    FleetHostSorter.sort(hosts: [slowHost, offlineHost, fastHost], snapshots: sortingSnapshots, thresholds: .default, pinnedHostIDs: [], mode: .ping).map(\.id)
        == ["fast", "slow", "offline"],
    "ping sorting should place measured online machines first from fastest to slowest"
)
test.require(
    FleetHostSorter.sort(hosts: [slowHost, offlineHost, fastHost], snapshots: sortingSnapshots, thresholds: .default, pinnedHostIDs: [], mode: .name).map(\.id)
        == ["fast", "offline", "slow"],
    "name sorting should be alphabetical"
)
test.require(
    FleetHostSorter.sort(hosts: [fastHost, slowHost, offlineHost], snapshots: sortingSnapshots, thresholds: .default, pinnedHostIDs: [], mode: .health).map(\.id)
        == ["offline", "slow", "fast"],
    "health sorting should surface the lowest live health first"
)

let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
let roundTrippedMetric = try decoder.decode(MetricSample.self, from: encoder.encode(metricFromSnapshot))
test.require(roundTrippedMetric.id == metricFromSnapshot.id, "metric sample identity should round-trip through JSONL encoding")
test.require(roundTrippedMetric.hostID == metricFromSnapshot.hostID, "metric sample host should round-trip through JSONL encoding")
test.require(roundTrippedMetric.routeName == metricFromSnapshot.routeName, "metric sample route should round-trip through JSONL encoding")
test.require(roundTrippedMetric.pingMilliseconds == metricFromSnapshot.pingMilliseconds, "metric ping should round-trip through JSONL encoding")
test.require(roundTrippedMetric.pingJitterMilliseconds == metricFromSnapshot.pingJitterMilliseconds, "metric jitter should round-trip through JSONL encoding")
test.require(roundTrippedMetric.packetLossPercent == metricFromSnapshot.packetLossPercent, "metric packet loss should round-trip through JSONL encoding")
test.require(roundTrippedMetric.detail == metricFromSnapshot.detail, "metric sample detail should round-trip through JSONL encoding")

let thisMac = FleetHost.resolvingLocalHost(in: FleetHost.canonicalDefaults, hostname: "laptop-mac").first(where: { $0.id == "laptop-mac" })!
test.require(thisMac.isLocal, "This Mac should use a local probe")
test.require(thisMac.routes.first?.alias == "local", "This Mac should not SSH into itself")

test.require(HealthScorer.score(snapshot: verifiedSnapshot, availability: 100) == 80, "service alerts and fallback routes should reduce health score")
let unreachableHealth = HealthScorer.score(snapshot: timeoutSnapshot, availability: 99)
test.require(unreachableHealth == 0, "unreachable hosts should have zero health")

let incident = IncidentEvent(
    hostID: "example",
    kind: .routeChanged,
    title: "Route changed",
    detail: "Direct to relay"
)
let incidentRoundTrip = try decoder.decode(IncidentEvent.self, from: encoder.encode(incident))
test.require(incidentRoundTrip.id == incident.id, "incident identity should round-trip")
test.require(incidentRoundTrip.kind == .routeChanged, "incident kind should round-trip")
test.require(incident.kind.systemImage == "arrow.triangle.branch", "incident kind should expose its UI symbol")

let routeResult = RouteProbeResult(
    route: route,
    state: .reachable,
    latencyMilliseconds: 42,
    detail: "Verified"
)
test.require(routeResult.id == route.alias, "route results should use stable route identity")
test.require(routeResult.state == .reachable, "route result state should be retained")

let csvSample = MetricSample(
    hostID: "example",
    state: .online,
    pingMilliseconds: 21,
    pingMinimumMilliseconds: 17,
    pingMaximumMilliseconds: 27,
    pingJitterMilliseconds: 3,
    packetLossPercent: 0,
    latencyMilliseconds: 42,
    probeDurationMilliseconds: 84,
    routeName: "Via relay, north",
    detail: "Root disk 42% used"
)
let csv = HistoryCSVBuilder.build(samples: [csvSample])
test.require(csv.hasPrefix("timestamp,host,state"), "CSV export should include a header")
test.require(csv.contains("\"Via relay, north\""), "CSV export should quote commas")
test.require(csv.contains(",21,17,27,3,0.0,42,84,42,"), "CSV export should separate network quality and probe timings")
test.require(csv.contains("Root disk 42% used"), "CSV export should include probe details")

let legacyJSON = """
{"id":"00000000-0000-0000-0000-000000000001","timestamp":"2026-07-12T00:00:00Z","hostID":"legacy","state":"online","latencyMilliseconds":2200,"serviceAttentionCount":0}
""".data(using: .utf8)!
let legacySample = try decoder.decode(MetricSample.self, from: legacyJSON)
test.require(legacySample.connectionReadyMilliseconds == nil, "legacy probe time must not become connection latency")
test.require(legacySample.effectiveProbeDurationMilliseconds == 2_200, "legacy timing should remain probe duration")
test.require(legacySample.pingMilliseconds == nil, "legacy history should decode without invented ping")
test.require(legacySample.pingJitterMilliseconds == nil, "legacy history should decode without invented jitter")

let macPingOutput = """
3 packets transmitted, 3 packets received, 0.0% packet loss
round-trip min/avg/max/stddev = 74.667/89.517/98.463/10.574 ms
"""
test.require(PingParser.averageMilliseconds(from: macPingOutput) == 90, "macOS ping average should be parsed and rounded")
let macPing = PingParser.measurement(from: macPingOutput)
test.require(macPing?.minimumMilliseconds == 75, "ping minimum should be parsed")
test.require(macPing?.maximumMilliseconds == 98, "ping maximum should be parsed")
test.require(macPing?.jitterMilliseconds == 11, "ping jitter should be parsed")
test.require(macPing?.packetLossPercent == 0, "packet loss should be parsed")
let linuxPingOutput = "rtt min/avg/max/mdev = 10.100/12.600/15.200/1.000 ms"
test.require(PingParser.averageMilliseconds(from: linuxPingOutput) == 13, "Linux ping average should be parsed")
test.require(PingParser.averageMilliseconds(from: "100% packet loss") == nil, "packet loss should not invent ping")
test.require(PingParser.measurement(from: "3 packets transmitted, 0 packets received, 100.0% packet loss")?.packetLossPercent == 100, "total packet loss should still be recorded")

let nanPingOutput = """
3 packets transmitted, 3 packets received, 0.0% packet loss
round-trip min/avg/max/stddev = nan/nan/nan/nan ms
"""
let nanPing = PingParser.measurement(from: nanPingOutput)
test.require(nanPing?.averageMilliseconds == nil, "NaN ping must be discarded without crashing")
test.require(nanPing?.packetLossPercent == 0, "valid packet loss should survive invalid timing statistics")
test.require(PingParser.averageMilliseconds(from: "round-trip min/avg/max/stddev = 1/inf/3/4 ms") == nil, "infinite ping must be discarded")
test.require(PingParser.averageMilliseconds(from: "round-trip min/avg/max/stddev = -1/-2/-3/-4 ms") == nil, "negative ping statistics must be discarded")
test.require(PingParser.measurement(from: "3 packets transmitted, 0 received, nan% packet loss") == nil, "NaN packet loss must be discarded")

let sshConfig = "user example\nhostname 192.0.2.10\nport 22\n"
test.require(SSHConfigParser.hostname(from: sshConfig) == "192.0.2.10", "SSH config hostname should resolve the ping target")

let healthyNetwork = HostSnapshot(
    state: .online,
    pingMilliseconds: 50,
    pingJitterMilliseconds: 5,
    packetLossPercent: 0,
    latencyMilliseconds: 800,
    probeDurationMilliseconds: 1_900
)
let healthyDiagnosis = NetworkDiagnoser.diagnose(snapshot: healthyNetwork)
test.require(healthyDiagnosis?.level == .healthy, "healthy network should be distinguished from SSH and check work")
test.require(healthyDiagnosis?.detail.contains("SSH setup") == true, "healthy diagnosis should explain SSH overhead")

let lossyNetwork = HostSnapshot(state: .online, pingMilliseconds: 50, pingJitterMilliseconds: 5, packetLossPercent: 33.3)
test.require(NetworkDiagnoser.diagnose(snapshot: lossyNetwork)?.title == "Packet loss detected", "packet loss should take diagnostic priority")

let pingableSSHFailure = HostSnapshot(state: .unreachable, pingMilliseconds: 45, detail: "SSH timed out")
test.require(NetworkDiagnoser.diagnose(snapshot: pingableSSHFailure)?.title == "SSH connection timed out", "SSH timeouts should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: pingableSSHFailure)?.detail.contains("firewall") == true, "timeout guidance should name likely route and policy causes")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Permission denied (publickey)"))?.title == "SSH authentication rejected", "SSH authentication failures should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Host key verification failed"))?.title == "SSH host identity blocked", "SSH host-key failures should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Could not resolve hostname example"))?.title == "SSH name could not be resolved", "SSH DNS failures should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Connection refused"))?.title == "SSH service refused connection", "refused SSH services should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Connection closed by UNKNOWN port 65535"))?.title == "SSH connection closed early", "early SSH disconnects should be classified precisely")
test.require(NetworkDiagnoser.diagnose(snapshot: HostSnapshot(state: .unreachable, pingMilliseconds: 20, detail: "Unexpected SSH error"))?.detail.contains("Diagnose in Terminal") == true, "unknown SSH failures should provide an interactive next step")

let warningSnapshot = HostSnapshot(
    state: .online,
    pingMilliseconds: 250,
    pingJitterMilliseconds: 70,
    packetLossPercent: 2,
    latencyMilliseconds: 3_000,
    probeDurationMilliseconds: 6_000,
    detail: "Performance test"
)
let performanceWarnings = PerformanceEvaluator.warnings(
    snapshot: warningSnapshot,
    thresholds: .default
)
test.require(performanceWarnings.map(\.kind) == [.ping, .jitter, .packetLoss, .connectionReady, .fullProbe], "default thresholds should classify every timing layer")
test.require(PerformanceEvaluator.healthPenalty(for: performanceWarnings) == 30, "performance health penalty should be capped")
test.require(HealthScorer.score(snapshot: warningSnapshot, availability: 100) == 70, "performance warnings should reduce health")
test.require(PerformanceEvaluator.warnings(snapshot: pingableSSHFailure, thresholds: .default).isEmpty, "unreachable hosts should not duplicate performance warnings")

let relaxedThresholds = PerformanceThresholds(
    pingWarningMilliseconds: 500,
    jitterWarningMilliseconds: 100,
    packetLossWarningPercent: 5,
    connectionReadyWarningMilliseconds: 5_000,
    fullProbeWarningMilliseconds: 10_000
)
test.require(PerformanceEvaluator.warnings(snapshot: warningSnapshot, thresholds: relaxedThresholds).isEmpty, "custom thresholds should suppress lower values")
let thresholdRoundTrip = try decoder.decode(PerformanceThresholds.self, from: encoder.encode(relaxedThresholds))
test.require(thresholdRoundTrip == relaxedThresholds, "performance thresholds should persist through Codable")
let warningReport = FleetReportBuilder.build(hosts: [host], snapshots: [host.id: warningSnapshot])
test.require(warningReport.contains("Performance warning: High ping"), "diagnostic reports should include configured performance warnings")

let attentionOffline = FleetHost(id: "attention-offline", displayName: "Offline", systemImage: "desktopcomputer")
let attentionAccess = FleetHost(id: "attention-access", displayName: "Access", systemImage: "desktopcomputer")
let attentionSlow = FleetHost(id: "attention-slow", displayName: "Slow", systemImage: "desktopcomputer")
let attentionService = FleetHost(id: "attention-service", displayName: "Service", systemImage: "desktopcomputer")
let attentionBoth = FleetHost(id: "attention-both", displayName: "Both", systemImage: "desktopcomputer")
let stoppedDocker = ServiceSnapshot(kind: .docker, state: .stopped, detail: "Stopped")

let serviceHealthyHost = FleetHost(id: "service-healthy", displayName: "Healthy Host", systemImage: "server.rack", services: [.tailscale, .docker])
let serviceOfflineHost = FleetHost(id: "service-offline", displayName: "Offline Host", systemImage: "server.rack", services: [.plex])
let serviceAccessHost = FleetHost(id: "service-access", displayName: "Access Host", systemImage: "server.rack", services: [.samba])
let serviceMissingHost = FleetHost(id: "service-missing", displayName: "Missing Host", systemImage: "server.rack", services: [.qbitVPN])
let serviceCheckTime = Date(timeIntervalSince1970: 1_720_000_000)
let serviceDashboardSnapshots = [
    serviceHealthyHost.id: HostSnapshot(state: .online, checkedAt: serviceCheckTime, services: [
        ServiceSnapshot(kind: .tailscale, state: .healthy, detail: "Connected"),
        ServiceSnapshot(kind: .docker, state: .stopped, detail: "Stopped"),
    ]),
    serviceOfflineHost.id: HostSnapshot(state: .unreachable, checkedAt: serviceCheckTime),
    serviceAccessHost.id: HostSnapshot(state: .unreachable, checkedAt: serviceCheckTime, pingMilliseconds: 20, packetLossPercent: 0, detail: "Permission denied"),
    serviceMissingHost.id: HostSnapshot(state: .online, checkedAt: serviceCheckTime),
]
let serviceDashboardEntries = FleetServiceAnalyzer.entries(
    hosts: [serviceHealthyHost, serviceOfflineHost, serviceAccessHost, serviceMissingHost],
    snapshots: serviceDashboardSnapshots
)
let serviceDashboardSummary = FleetServiceAnalyzer.summarize(entries: serviceDashboardEntries)
test.require(serviceDashboardEntries.count == 5, "services dashboard should include every configured host service")
test.require(serviceDashboardSummary == FleetServiceSummary(healthyCount: 1, attentionCount: 1, unavailableCount: 3), "services dashboard should separate healthy, attention, and unavailable checks")
test.require(serviceDashboardEntries.first(where: { $0.hostID == serviceOfflineHost.id })?.detail == "Machine offline", "offline machines should not make their services look stopped")
test.require(serviceDashboardEntries.first(where: { $0.hostID == serviceAccessHost.id })?.detail == "Monitoring access issue", "access failures should explain why service state is unavailable")
test.require(serviceDashboardEntries.first(where: { $0.hostID == serviceMissingHost.id })?.detail == "No service result returned", "online hosts with missing checks should be explicit")
test.require(serviceDashboardEntries.first(where: { $0.hostID == serviceHealthyHost.id && $0.kind == .docker })?.state == .stopped, "live service failures should remain actionable")
test.require(serviceDashboardEntries.allSatisfy { $0.checkedAt == serviceCheckTime }, "service rows should retain their machine check time")
test.require(FleetServiceAnalyzer.filtered(entries: serviceDashboardEntries, by: .healthy).count == 1, "healthy service filtering should show only successful checks")
test.require(FleetServiceAnalyzer.filtered(entries: serviceDashboardEntries, by: .attention).map(\.kind) == [.docker], "attention filtering should include stopped and degraded services")
test.require(FleetServiceAnalyzer.filtered(entries: serviceDashboardEntries, by: .unavailable).count == 3, "unavailable filtering should retain unknown service states")
let serviceReport = FleetServiceReportBuilder.build(
    entries: serviceDashboardEntries,
    generatedAt: serviceCheckTime,
    observerName: "Test Observer",
    appVersion: "v4.16 (54)"
)
test.require(serviceReport.contains("Observer: Test Observer · Fleetlight v4.16 (54)"), "service reports should identify their observer and Fleetlight build")
test.require(serviceReport.contains("Configured 5 · Healthy 1 · Attention 1 · Unavailable 3"), "service reports should include unambiguous status totals")
test.require(serviceReport.contains("Docker — 0/1 healthy"), "service reports should group checks by service")
test.require(serviceReport.contains("Healthy Host [service-healthy]: Stopped · Stopped · checked"), "service reports should include machine state, details, and check freshness")
let attentionSnapshots = [
    attentionOffline.id: HostSnapshot(state: .unreachable),
    attentionAccess.id: HostSnapshot(state: .unreachable, pingMilliseconds: 38, packetLossPercent: 0, detail: "Permission denied"),
    attentionSlow.id: HostSnapshot(state: .online, pingMilliseconds: 250),
    attentionService.id: HostSnapshot(state: .online, services: [stoppedDocker]),
    attentionBoth.id: HostSnapshot(state: .online, pingMilliseconds: 300, services: [stoppedDocker]),
]
let attentionSummary = FleetAttentionAnalyzer.summarize(
    hosts: [attentionOffline, attentionAccess, attentionSlow, attentionService, attentionBoth],
    snapshots: attentionSnapshots,
    thresholds: .default
)
test.require(attentionSummary.onlineCount == 3, "attention summary should distinguish connected machines")
test.require(attentionSummary.unreachableCount == 1, "attention summary should reserve offline for machines without a network reply")
test.require(attentionSummary.monitoringAccessIssueCount == 1, "attention summary should separate ping-reachable SSH failures")
test.require(attentionSummary.performanceWarningCount == 2, "attention summary should count slow connected machines")
test.require(attentionSummary.serviceOrResourceAlertCount == 2, "attention summary should separate service and resource alerts")
test.require(attentionSummary.uniqueAttentionCount == 5, "overlapping warning categories should not double-count machines")
do {
    let pending = HostSnapshot(state: .online, linuxRestartRequired: true)
    let summary = FleetAttentionAnalyzer.summarize(hosts: [attentionService], snapshots: [attentionService.id: pending], thresholds: .default)
    test.require(pending.needsAttention && summary.uniqueAttentionCount == 1 && summary.restartCount == 1
                 && summary.compactDescription == "1 restart required" && summary.serviceOrResourceAlertCount == 0,
                 "restart-only machines should be visible without inventing a service outage")
    test.require(FleetAttentionAnalyzer.matches(snapshot: pending, thresholds: .default, filter: .attention)
                 && !FleetAttentionAnalyzer.matches(snapshot: pending, thresholds: .default, filter: .alerts)
                 && !HostSnapshot(state: .unreachable, linuxRestartRequired: true).restartPending,
                 "the issues filter includes live restart warnings and ignores stale offline flags")
}
test.require(attentionSummary.compactDescription == "1 offline · 1 access issue · 2 slow · 2 alerts", "menu status should retain every simultaneous attention category")
test.require(FleetAttentionSummary(onlineCount: 1, unreachableCount: 0, monitoringAccessIssueCount: 0, performanceWarningCount: 0, serviceOrResourceAlertCount: 0, uniqueAttentionCount: 0).compactDescription == nil, "healthy fleets should not add menu status text")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionOffline.id]!, thresholds: .default, filter: .offline), "offline filter should include unreachable machines")
test.require(!FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionAccess.id]!, thresholds: .default, filter: .offline), "offline filter should exclude ping-reachable access failures")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionAccess.id]!, thresholds: .default, filter: .access), "access filter should include ping-reachable SSH failures")
test.require(FleetConnectionClassifier.status(for: attentionSnapshots[attentionAccess.id]!) == .accessIssue, "connection classification should recognize monitoring access failures")
test.require(FleetConnectionClassifier.status(for: HostSnapshot(state: .unreachable, pingMilliseconds: 38, packetLossPercent: 100)) == .offline, "complete packet loss should remain offline")
test.require(HealthScorer.score(snapshot: attentionSnapshots[attentionAccess.id]!, availability: 100) == 15, "access failures should score above fully offline machines")
test.require(FleetReportBuilder.build(hosts: [attentionAccess], snapshots: attentionSnapshots).contains("Access issue"), "copied diagnostics should describe monitoring access failures accurately")
test.require(FleetReportBuilder.build(hosts: [attentionAccess], snapshots: attentionSnapshots).contains("SSH authentication rejected"), "copied diagnostics should retain the specific SSH failure diagnosis")
test.require(!FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionOffline.id]!, thresholds: .default, filter: .online), "online filter should exclude unreachable machines")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionSlow.id]!, thresholds: .default, filter: .slow), "slow filter should include connected performance warnings")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionService.id]!, thresholds: .default, filter: .alerts), "alerts filter should include service and resource issues")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionBoth.id]!, thresholds: .default, filter: .attention), "all-issues filter should include machines with overlapping warnings")
test.require(FleetAttentionAnalyzer.matches(snapshot: attentionSnapshots[attentionBoth.id]!, thresholds: .default, filter: .online), "connected machines with warnings should remain online")
test.require(!FleetAttentionAnalyzer.matches(snapshot: HostSnapshot(), thresholds: .default, filter: .attention), "checking machines should not appear as active issues")
let fleetFilterRoundTrip = try decoder.decode(FleetStatusFilter.self, from: encoder.encode(FleetStatusFilter.slow))
test.require(fleetFilterRoundTrip == .slow, "fleet status filters should persist through Codable")

let firstPerformanceCheck = PerformanceIncidentTracker.evaluate(previousCount: 0, hasWarnings: true)
test.require(firstPerformanceCheck == PerformanceIncidentDecision(newConsecutiveCount: 1, transition: .none), "first performance breach should remain unconfirmed")
let confirmedPerformanceCheck = PerformanceIncidentTracker.evaluate(previousCount: 1, hasWarnings: true)
test.require(confirmedPerformanceCheck.transition == .attention, "second consecutive breach should confirm a performance incident")
let sustainedPerformanceCheck = PerformanceIncidentTracker.evaluate(previousCount: 2, hasWarnings: true)
test.require(sustainedPerformanceCheck.transition == .none, "sustained breach should not duplicate incidents")
let recoveredPerformanceCheck = PerformanceIncidentTracker.evaluate(previousCount: 3, hasWarnings: false)
test.require(recoveredPerformanceCheck == PerformanceIncidentDecision(newConsecutiveCount: 0, transition: .recovered), "cleared sustained breach should record recovery")
test.require(IncidentKind.performanceAttention.category == .performance, "performance warning incidents should support category filtering")
test.require(IncidentKind.performanceRecovered.systemImage == "gauge.with.dots.needle.0percent", "performance recovery should expose its event symbol")
let performanceIncident = IncidentEvent(
    hostID: "example",
    kind: .performanceAttention,
    title: "Performance thresholds exceeded",
    detail: "High ping"
)
let performanceIncidentRoundTrip = try decoder.decode(IncidentEvent.self, from: encoder.encode(performanceIncident))
test.require(performanceIncidentRoundTrip.kind == .performanceAttention, "performance incidents should persist through JSONL encoding")

let oldDown = IncidentEvent(
    timestamp: windowNow.addingTimeInterval(-300),
    hostID: "offline",
    kind: .hostDown,
    title: "Offline is unreachable",
    detail: "First failure"
)
let latestDown = IncidentEvent(
    timestamp: windowNow.addingTimeInterval(-200),
    hostID: "offline",
    kind: .hostDown,
    title: "Offline is unreachable",
    detail: "Duplicate after restart"
)
let activePerformance = IncidentEvent(
    timestamp: windowNow.addingTimeInterval(-100),
    hostID: "slow",
    kind: .performanceAttention,
    title: "Performance thresholds exceeded",
    detail: "High ping"
)
let serviceAttention = IncidentEvent(
    timestamp: windowNow.addingTimeInterval(-90),
    hostID: "slow",
    kind: .serviceAttention,
    title: "Docker needs attention",
    detail: "Stopped"
)
let serviceRecovery = IncidentEvent(
    timestamp: windowNow.addingTimeInterval(-80),
    hostID: "slow",
    kind: .serviceRecovered,
    title: "Docker recovered",
    detail: "Active"
)
var activeState = ActiveIncidentState(
    events: [activePerformance, latestDown, serviceRecovery, oldDown, serviceAttention]
)
test.require(activeState.activeEvents.map(\.id) == [activePerformance.id, latestDown.id], "active incident reconstruction should keep only latest unresolved events")
test.require(activeState.hostDownHostIDs == ["offline"], "active outages should survive restart reconstruction")
test.require(activeState.performanceWarningHostIDs == ["slow"], "active performance warnings should survive restart reconstruction")
let recoveredDown = IncidentEvent(
    timestamp: windowNow,
    hostID: "offline",
    kind: .hostRecovered,
    title: "Offline recovered",
    detail: "Online"
)
activeState.apply(recoveredDown)
test.require(activeState.hostDownHostIDs.isEmpty, "recovery should clear persisted active outage state")
test.require(activeState.activeEvents == [activePerformance], "unrelated active warnings should remain after host recovery")

let mobileFeedCheckedAt = Date(timeIntervalSince1970: 1_720_000_000)
let mobileDesktopAppCheckedAt = mobileFeedCheckedAt.addingTimeInterval(17)
let mobileFeed = MobileFeedDocument(
    generatedAt: mobileFeedCheckedAt,
    metricsWindowHours: 24,
    metricsSampleIntervalSeconds: 1_800,
    observer: MobileFeedObserver(
        id: "observer-one",
        name: "Observer One",
        appVersion: "v1.0 (1)",
        lastRefreshDurationMilliseconds: 640
    ),
    summary: MobileFeedSummary(
        total: 2,
        online: 1,
        offline: 1,
        accessIssues: 0,
        slowConnections: 1,
        alerts: 1,
        updatesAvailable: 1,
        restartRequired: 1
    ),
    hosts: [
        MobileFeedHost(
            id: "example-host",
            name: "Example Host",
            platform: "Linux",
            state: "slow",
            status: "slow",
            detail: "Online with a timing warning",
            checkedAt: mobileFeedCheckedAt,
            issueTypes: ["slow", "alerts"],
            health: 91,
            pingMs: 42,
            jitterMs: 7,
            codexDesktopAppState: "current",
            codexDesktopAppCheckedAt: mobileDesktopAppCheckedAt,
            fleetlightVersion: "v1.0 (1)",
            isPinned: true,
            services: [
                MobileFeedService(kind: "example", name: "Example Service", state: "healthy", detail: "Active")
            ],
            warnings: [
                MobileFeedWarning(kind: "ping", title: "High ping", detail: "Example threshold exceeded")
            ]
        )
    ],
    linuxUpdates: [
        MobileFeedLinuxUpdate(
            hostId: "example-host",
            hostName: "Example Host",
            state: "updateAvailable",
            detail: "1 update available",
            packageManager: "apt",
            availableCount: 1,
            restartRequired: true,
            checkedAt: mobileFeedCheckedAt
        )
    ],
    timingComparisons: [
        MobileFeedTimingComparison(
            hostId: "example-host",
            metric: "ping",
            windowHours: 6,
            currentAverageMs: 40,
            currentSampleCount: 4,
            previousAverageMs: 50,
            previousSampleCount: 3,
            currentCoverageSeconds: 12_000,
            previousCoverageSeconds: 9_000
        )
    ]
)
let mobileFeedData = try MobileFeedCodec.encode(mobileFeed)
let decodedMobileFeed = try MobileFeedCodec.decode(mobileFeedData)
let mobileFeedJSON = String(decoding: mobileFeedData, as: UTF8.self)
test.require(decodedMobileFeed == mobileFeed && decodedMobileFeed.schemaVersion == 1 && decodedMobileFeed.metricsWindowHours == 24 && decodedMobileFeed.metricsSampleIntervalSeconds == 1_800, "mobile feed schema should round-trip explicit metric coverage and effective published cadence")
test.require(decodedMobileFeed.timingComparisons?.first?.currentAverageMs == 40 && decodedMobileFeed.timingComparisons?.first?.previousAverageMs == 50, "mobile feeds should round-trip controller-computed current and previous timing aggregates")
test.require(decodedMobileFeed.timingComparisons?.first?.currentCoverageSeconds == 12_000 && decodedMobileFeed.timingComparisons?.first?.previousCoverageSeconds == 9_000, "mobile feeds should round-trip additive per-period coverage durations")
test.require(decodedMobileFeed.summary.offline == 1 && decodedMobileFeed.summary.slowConnections == 1 && decodedMobileFeed.summary.alerts == 1, "mobile summaries should preserve simultaneous issue categories")
test.require(decodedMobileFeed.hosts.first?.fleetlightVersion == "v1.0 (1)" && decodedMobileFeed.hosts.first?.isPinned == true, "mobile feeds should expose observer versions and pinned-machine priority")
test.require(decodedMobileFeed.hosts.first?.codexDesktopAppCheckedAt == mobileDesktopAppCheckedAt && decodedMobileFeed.hosts.first?.codexDesktopAppState == "current", "mobile feeds should round-trip per-host desktop release freshness and state")
test.require(!mobileFeedJSON.contains("routeAlias") && !mobileFeedJSON.contains("ipAddress") && !mobileFeedJSON.contains("username") && !mobileFeedJSON.contains("command"), "mobile feeds should omit transport routes and fleet credentials")
var legacyMobileFeedObject = try JSONSerialization.jsonObject(with: mobileFeedData) as! [String: Any]
legacyMobileFeedObject.removeValue(forKey: "timingComparisons")
let legacyMobileFeedDocument = try MobileFeedCodec.decode(
    JSONSerialization.data(withJSONObject: legacyMobileFeedObject)
)
test.require(legacyMobileFeedDocument.timingComparisons == nil, "older mobile feed documents should decode without timing comparison aggregates")
let legacyTimingComparisonData = Data(#"{"hostId":"legacy","metric":"ping","windowHours":6,"currentAverageMs":40,"currentSampleCount":4,"previousAverageMs":50,"previousSampleCount":3}"#.utf8)
let legacyTimingComparison = try JSONDecoder().decode(MobileFeedTimingComparison.self, from: legacyTimingComparisonData)
test.require(legacyTimingComparison.currentCoverageSeconds == nil && legacyTimingComparison.previousCoverageSeconds == nil, "older timing-comparison feeds should decode without coverage-duration fields")
let legacyMobileHostData = Data(#"{"id":"legacy","name":"Legacy Host","platform":"Linux","state":"online","status":"online","detail":"Online","issueTypes":[],"services":[],"warnings":[]}"#.utf8)
let legacyMobileHost = try decoder.decode(MobileFeedHost.self, from: legacyMobileHostData)
test.require(legacyMobileHost.fleetlightVersion == nil && legacyMobileHost.isPinned == nil && legacyMobileHost.codexDesktopAppCheckedAt == nil, "older mobile feeds should decode without observer-version, pinned-priority, or desktop-check timestamp fields")
let redactedMobileDetail = MobileFeedSanitizer.redact("ssh failed for admin@example.net at 192.0.2.34; see /Users/example/.ssh/config and https://private.example/path")
test.require(!redactedMobileDetail.contains("admin@example.net") && !redactedMobileDetail.contains("192.0.2.34") && !redactedMobileDetail.contains("/Users/example") && !redactedMobileDetail.contains("https://"), "mobile feed details should redact addresses, accounts, private paths, and URLs")

let controlGETData = Data("GET /fleetlight/control/v1/status HTTP/1.1\r\nHost: controller\r\nAuthorization: Bearer example\r\n\r\n".utf8)
guard case let .complete(controlGET) = MobileControlHTTPRequestParser.parse(controlGETData) else {
    fatalError("complete mobile control GET should parse")
}
test.require(controlGET.method == "GET" && controlGET.path == "/fleetlight/control/v1/status", "mobile control parser should retain method and exact path")
test.require(controlGET.header("authorization") == "Bearer example", "mobile control parser should normalize header names")

let controlBody = #"{"requestId":"00000000-0000-0000-0000-000000000001","action":"linux-os","targetHostIds":["example-host"]}"#
let controlPOSTText = "POST /control/v1/jobs HTTP/1.1\r\nHost: controller\r\nContent-Type: application/json\r\nContent-Length: \(controlBody.utf8.count)\r\n\r\n\(controlBody)"
let controlPOSTData = Data(controlPOSTText.utf8)
test.require(MobileControlHTTPRequestParser.parse(controlPOSTData.prefix(controlPOSTData.count - 1)) == .incomplete, "mobile control parser should wait for the complete declared JSON body")
guard case let .complete(controlPOST) = MobileControlHTTPRequestParser.parse(controlPOSTData) else {
    fatalError("complete mobile control POST should parse")
}
test.require(String(decoding: controlPOST.body, as: UTF8.self) == controlBody, "mobile control parser should preserve an exact JSON body")

let duplicateHeaderRequest = Data("GET /control/v1/status HTTP/1.1\r\nHost: one\r\nHost: two\r\n\r\n".utf8)
test.require(MobileControlHTTPRequestParser.parse(duplicateHeaderRequest) == .failure(.malformedRequest), "mobile control parser should reject duplicate headers")
let chunkedRequest = Data("POST /control/v1/jobs HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)
test.require(MobileControlHTTPRequestParser.parse(chunkedRequest) == .failure(.unsupportedTransferEncoding), "mobile control parser should reject transfer encodings")
let oversizedBodyRequest = Data("POST /control/v1/jobs HTTP/1.1\r\nContent-Length: 32769\r\n\r\n".utf8)
test.require(MobileControlHTTPRequestParser.parse(oversizedBodyRequest) == .failure(.bodyTooLarge), "mobile control parser should cap JSON bodies at 32 KiB")

let controlJob = MobileControlJob(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!,
    requestId: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!,
    action: .codexCLI,
    targetHostIds: ["example-host"],
    state: .running,
    createdAt: mobileFeedCheckedAt,
    startedAt: mobileFeedCheckedAt,
    completed: 0,
    progress: [
        MobileControlHostProgress(hostId: "example-host", phase: "updating", detail: "Updating Codex")
    ]
)
let controlEncoder = JSONEncoder()
controlEncoder.dateEncodingStrategy = .iso8601
let controlDecoder = JSONDecoder()
controlDecoder.dateDecodingStrategy = .iso8601
let controlJobData = try controlEncoder.encode(controlJob)
let decodedControlJob = try controlDecoder.decode(MobileControlJob.self, from: controlJobData)
test.require(decodedControlJob == controlJob, "mobile control job schema should round-trip with request ID and host progress")

let restartJobRequest = MobileControlJobRequest(
    requestId: UUID(uuidString: "00000000-0000-0000-0000-000000000012")!,
    action: .restartLinux,
    targetHostIds: ["example-host"]
)
let restartJobRequestData = try controlEncoder.encode(restartJobRequest)
let restartJobRequestJSON = String(decoding: restartJobRequestData, as: UTF8.self)
let decodedRestartJobRequest = try controlDecoder.decode(MobileControlJobRequest.self, from: restartJobRequestData)
test.require(
    restartJobRequestJSON.contains(#""action":"restart-linux""#)
        && decodedRestartJobRequest == restartJobRequest,
    "mobile control should round-trip the typed restart-linux wire action"
)
test.require(
    MobileControlAction.allCases.map(\.rawValue) == ["refresh-hosts", "codex-cli", "codex-mac-app", "linux-os", "restart-linux"],
    "mobile control should publish the read-only refresh action and four maintenance actions"
)
test.require(
    MobileControlActionPolicy.acceptsTargetCount(action: .restartLinux, count: 1)
        && !MobileControlActionPolicy.acceptsTargetCount(action: .restartLinux, count: 0)
        && !MobileControlActionPolicy.acceptsTargetCount(action: .restartLinux, count: 2),
    "mobile Linux restarts should require exactly one target and reject restart-all"
)
test.require(
    MobileControlActionPolicy.acceptsTargetCount(action: .refreshHosts, count: 1)
        && MobileControlActionPolicy.acceptsTargetCount(action: .refreshHosts, count: 8)
        && !MobileControlActionPolicy.acceptsTargetCount(action: .refreshHosts, count: 0)
        && MobileControlActionPolicy.acceptsTargetCount(action: .codexCLI, count: 2)
        && MobileControlActionPolicy.acceptsTargetCount(action: .codexMacApp, count: 1)
        && MobileControlActionPolicy.acceptsTargetCount(action: .linuxOS, count: 3),
    "read-only refresh and existing update actions should accept one or more targets"
)

func refreshEligibility(online: Bool) -> Bool {
    MobileControlActionPolicy.isEligible(
        action: .refreshHosts,
        hostIsOnline: online,
        supportsCodexDesktopApp: false,
        supportsLinuxUpdates: false,
        codexCliUpdateAvailable: false,
        codexMacAppUpdateAvailable: false,
        linuxUpdateAvailable: false,
        restartRequired: false
    )
}
test.require(
    refreshEligibility(online: true)
        && refreshEligibility(online: false)
        && MobileControlActionPolicy.isSupported(
            action: .refreshHosts,
            hostIsOnline: false,
            supportsCodexDesktopApp: false,
            supportsLinuxUpdates: false
        ),
    "every configured host should support a read-only refresh even when its last result was offline"
)

let refreshStartedAt = mobileFeedCheckedAt
let onlineRefreshProgress = MobileControlRefreshProgress.completed(
    hostId: "online-host",
    state: .online,
    checkedAt: refreshStartedAt.addingTimeInterval(1),
    startedAt: refreshStartedAt
)
let offlineRefreshProgress = MobileControlRefreshProgress.completed(
    hostId: "offline-host",
    state: .unreachable,
    checkedAt: refreshStartedAt.addingTimeInterval(2),
    startedAt: refreshStartedAt
)
let staleRefreshProgress = MobileControlRefreshProgress.completed(
    hostId: "stale-host",
    state: .online,
    checkedAt: refreshStartedAt.addingTimeInterval(-1),
    startedAt: refreshStartedAt
)
test.require(
    onlineRefreshProgress.phase == "succeeded"
        && onlineRefreshProgress.detail.contains("Online")
        && offlineRefreshProgress.phase == "succeeded"
        && offlineRefreshProgress.detail.contains("Offline")
        && staleRefreshProgress.phase == "failed"
        && MobileControlRefreshProgress.publicationFailed(hostId: "example-host").phase == "failed",
    "refresh jobs should accept fresh offline results while rejecting stale or unpublished results"
)
test.require(
    MobileControlInterruption.detail(for: .refreshHosts).contains("fresh results"),
    "interrupted refresh jobs should retain truthful read-only recovery wording"
)

func restartEligibility(
    online: Bool = true,
    linux: Bool = true,
    required: Bool = true
) -> Bool {
    MobileControlActionPolicy.isEligible(
        action: .restartLinux,
        hostIsOnline: online,
        supportsCodexDesktopApp: false,
        supportsLinuxUpdates: linux,
        codexCliUpdateAvailable: false,
        codexMacAppUpdateAvailable: false,
        linuxUpdateAvailable: false,
        restartRequired: required
    )
}
test.require(
    restartEligibility()
        && !restartEligibility(online: false)
        && !restartEligibility(linux: false)
        && !restartEligibility(required: false),
    "restart eligibility should require an online Linux host with a live restart requirement"
)
test.require(
    MobileControlActionPolicy.isSupported(
        action: .restartLinux,
        hostIsOnline: true,
        supportsCodexDesktopApp: false,
        supportsLinuxUpdates: true
    )
        && MobileControlActionPolicy.isSupported(
            action: .restartLinux,
            hostIsOnline: false,
            supportsCodexDesktopApp: false,
            supportsLinuxUpdates: true
        )
        && !MobileControlActionPolicy.isSupported(
            action: .restartLinux,
            hostIsOnline: true,
            supportsCodexDesktopApp: false,
            supportsLinuxUpdates: false
        ),
    "restart-linux support should follow Linux maintenance capability rather than transient online state"
)
test.require(
    MobileControlActionPolicy.isSupported(
        action: .codexCLI,
        hostIsOnline: true,
        supportsCodexDesktopApp: false,
        supportsLinuxUpdates: false
    )
        && MobileControlActionPolicy.isSupported(
            action: .linuxOS,
            hostIsOnline: true,
            supportsCodexDesktopApp: false,
            supportsLinuxUpdates: true
        ),
    "supported actions should remain visible even when no update is currently available"
)
test.require(
    MobileControlActionPolicy.isEligible(
        action: .codexCLI,
        hostIsOnline: true,
        supportsCodexDesktopApp: false,
        supportsLinuxUpdates: true,
        codexCliUpdateAvailable: true,
        codexMacAppUpdateAvailable: false,
        linuxUpdateAvailable: false,
        restartRequired: false
    )
        && !MobileControlActionPolicy.isEligible(
            action: .linuxOS,
            hostIsOnline: true,
            supportsCodexDesktopApp: false,
            supportsLinuxUpdates: true,
            codexCliUpdateAvailable: false,
            codexMacAppUpdateAvailable: false,
            linuxUpdateAvailable: false,
            restartRequired: true
        ),
    "existing update jobs should remain gated by their per-host availability state"
)

let restartCapability = MobileControlHostCapability(
    hostId: "example-host",
    hostName: "Example Host",
    state: "online",
    actions: [.refreshHosts, .codexCLI, .linuxOS, .restartLinux],
    codexCliUpdateAvailable: false,
    codexMacAppUpdateAvailable: false,
    linuxUpdateAvailable: false,
    restartRequired: true
)
let restartCapabilityData = try controlEncoder.encode(restartCapability)
let decodedRestartCapability = try controlDecoder.decode(MobileControlHostCapability.self, from: restartCapabilityData)
test.require(
    decodedRestartCapability == restartCapability
        && decodedRestartCapability.restartRequired
        && decodedRestartCapability.actions.contains(.refreshHosts)
        && decodedRestartCapability.actions.contains(.restartLinux),
    "mobile capabilities should expose supported actions and restart-required state independently"
)

let liveRestartProgress = MobileControlProgressMapper.map(
    hostId: "example-host",
    phase: "waitingForOnline",
    detail: "Waiting for admin@example.net at 192.0.2.10"
)
test.require(
    liveRestartProgress.phase == "waitingForOnline"
        && liveRestartProgress.detail == "Waiting for [account] at [address]"
        && !MobileControlProgressMapper.isTerminal(liveRestartProgress),
    "restart progress mapping should preserve intermediate phases and redact transport details"
)
let finishedRestartProgress = MobileControlProgressMapper.map(
    hostId: "example-host",
    phase: "succeeded",
    detail: "Restart verified"
)
test.require(
    MobileControlProgressMapper.isTerminal(finishedRestartProgress)
        && MobileControlProgressMapper.map(hostId: "example-host", phase: nil, detail: nil).phase == "queued",
    "restart progress mapping should distinguish terminal results and provide a safe queued fallback"
)

test.require(
    MobileControlLinuxRestartPreflight.decision(for: .required) == .proceed
        && MobileControlLinuxRestartPreflight.decision(for: .notRequired) == .skipNoLongerRequired
        && MobileControlLinuxRestartPreflight.decision(for: .offline) == .failOffline
        && MobileControlLinuxRestartPreflight.decision(for: .unsupported) == .failVerification
        && MobileControlLinuxRestartPreflight.decision(for: .failed) == .failVerification,
    "mobile restart preflight should proceed only after an unambiguous live required result"
)
test.require(
    MobileControlLinuxRestartPreflight.postflightIsVerified(.current)
        && MobileControlLinuxRestartPreflight.postflightIsVerified(.updateAvailable)
        && !MobileControlLinuxRestartPreflight.postflightIsVerified(.failed)
        && !MobileControlLinuxRestartPreflight.postflightIsVerified(.offline),
    "mobile restart jobs should report success only after a conclusive post-reboot Linux status check"
)
test.require(
    MobileControlInterruption.detail(for: .restartLinux).contains("outcome unknown")
        && !MobileControlInterruption.detail(for: .codexCLI).contains("outcome unknown"),
    "interrupted restart jobs should preserve an explicit indeterminate result without replaying the reboot"
)

let checkRequestID = UUID(uuidString: "00000000-0000-0000-0000-000000000020")!
let checkRequest = MobileControlCheckRequest(requestId: checkRequestID)
let checkRequestData = try controlEncoder.encode(checkRequest)
let decodedCheckRequest = try controlDecoder.decode(MobileControlCheckRequest.self, from: checkRequestData)
test.require(
    decodedCheckRequest == checkRequest
        && String(decoding: checkRequestData, as: UTF8.self).contains(#""requestId""#),
    "mobile update-check requests should round-trip a UUID requestId"
)

let runningCheck = MobileControlCheck(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000021")!,
    requestId: checkRequestID,
    state: .running,
    phase: "linux",
    detail: "Checking admin@example.net at 192.0.2.10",
    startedAt: mobileFeedCheckedAt
)
let runningCheckData = try controlEncoder.encode(runningCheck)
let runningCheckJSON = String(decoding: runningCheckData, as: UTF8.self)
let decodedRunningCheck = try controlDecoder.decode(MobileControlCheck.self, from: runningCheckData)
test.require(
    decodedRunningCheck == runningCheck
        && runningCheck.schemaVersion == 1
        && runningCheck.detail == "Checking [account] at [address]"
        && runningCheckJSON.contains(#""phase":"linux""#)
        && runningCheckJSON.contains(#""state":"running""#),
    "mobile update-check state should round-trip progress metadata and redact private transport details"
)

let initialCheckProgress = MobileControlCheckProgressPlan.initialItems()
test.require(
    MobileControlCheckProgressPlan.total == 3
        && MobileControlCheckProgressPlan.stepIDs == ["fleet", "linux", "publishing"]
        && initialCheckProgress.map(\.id) == MobileControlCheckProgressPlan.stepIDs
        && initialCheckProgress.map(\.name) == ["Installed versions", "Linux packages", "Publish results"]
        && initialCheckProgress.map(\.category) == ["fleet", "linux", "publishing"]
        && initialCheckProgress.allSatisfy { $0.state == "queued" },
    "mobile update checks should expose exactly three stable determinate progress steps"
)
let completedFleetProgress = MobileControlCheckProgressPlan.updating(
    initialCheckProgress,
    stepID: "fleet",
    state: "succeeded",
    detail: "Checked admin@example.net at 192.0.2.10 " + String(repeating: "x", count: 300)
)
test.require(
    MobileControlCheckProgressPlan.completedCount(completedFleetProgress) == 1
        && completedFleetProgress.count == 3
        && completedFleetProgress[0].detail.contains("[account]")
        && completedFleetProgress[0].detail.contains("[address]")
        && completedFleetProgress[0].detail.count <= 240,
    "mobile update-check progress should stay bounded and privacy-sanitized"
)
let failedIncompleteProgress = MobileControlCheckProgressPlan.failingIncomplete(
    completedFleetProgress,
    detail: "Controller stopped at admin@example.net\nbefore completion"
)
test.require(
    failedIncompleteProgress.map(\.state) == ["succeeded", "failed", "failed"]
        && MobileControlCheckProgressPlan.completedCount(failedIncompleteProgress) == 3
        && failedIncompleteProgress[1].detail == "Controller stopped at [account] before completion",
    "terminal recovery should preserve completed work and fail every unfinished canonical stage"
)
let determinateCheck = MobileControlCheck(
    id: runningCheck.id,
    requestId: checkRequestID,
    state: .running,
    phase: "linux",
    detail: "Checking Linux packages",
    startedAt: mobileFeedCheckedAt,
    completed: 1,
    total: 3,
    progress: completedFleetProgress
)
let determinateCheckData = try controlEncoder.encode(determinateCheck)
let determinateCheckJSON = String(decoding: determinateCheckData, as: UTF8.self)
let decodedDeterminateCheck = try controlDecoder.decode(MobileControlCheck.self, from: determinateCheckData)
test.require(
    decodedDeterminateCheck == determinateCheck
        && decodedDeterminateCheck.completed == 1
        && decodedDeterminateCheck.total == 3
        && decodedDeterminateCheck.progress?.count == 3
        && determinateCheckJSON.contains(#""id":"fleet""#)
        && determinateCheckJSON.contains(#""name":"Installed versions""#)
        && determinateCheckJSON.contains(#""category":"fleet""#)
        && determinateCheckJSON.contains(#""state":"succeeded""#)
        && determinateCheckJSON.contains(#""detail":"Checked [account] at [address] "#),
    "new mobile update-check wire records should round-trip exact bounded progress fields"
)
let canonicalizedCheck = MobileControlCheck(
    requestId: checkRequestID,
    completed: 99,
    total: 1,
    progress: [
        MobileControlCheckProgressItem(id: "extra", name: "Extra", category: "extra", state: "running", detail: "Extra"),
        MobileControlCheckProgressItem(id: "fleet", name: "Wrong", category: "wrong", state: "future", detail: "Contact admin@example.net\nnow"),
    ]
)
test.require(
    canonicalizedCheck.completed == 3
        && canonicalizedCheck.total == 3
        && canonicalizedCheck.progress?.map(\.id) == ["fleet", "linux", "publishing"]
        && canonicalizedCheck.progress?.first?.name == "Installed versions"
        && canonicalizedCheck.progress?.first?.category == "fleet"
        && canonicalizedCheck.progress?.first?.state == "queued"
        && canonicalizedCheck.progress?.first?.detail == "Contact [account] now",
    "mobile check canonicalization should force the shared three-stage wire contract"
)
let legacyCheckJSON = #"{"schemaVersion":1,"id":"00000000-0000-0000-0000-000000000021","requestId":"00000000-0000-0000-0000-000000000020","state":"running","phase":"fleet","detail":"Legacy check"}"#
let decodedLegacyCheck = try controlDecoder.decode(MobileControlCheck.self, from: Data(legacyCheckJSON.utf8))
test.require(
    decodedLegacyCheck.completed == nil
        && decodedLegacyCheck.total == nil
        && decodedLegacyCheck.progress == nil
        && decodedLegacyCheck.phase == "fleet",
    "mobile update-check decoding should preserve journals written before determinate progress existed"
)
let futureCheckJSON = legacyCheckJSON.replacingOccurrences(of: #""schemaVersion":1"#, with: #""schemaVersion":2"#)
test.require(
    (try? controlDecoder.decode(MobileControlCheck.self, from: Data(futureCheckJSON.utf8))) == nil,
    "mobile update checks should reject unsupported record schemas instead of changing their wire meaning"
)

let finishedCheck = MobileControlCheck(
    id: runningCheck.id,
    requestId: checkRequestID,
    state: .partial,
    phase: "complete",
    detail: "One source unavailable",
    startedAt: mobileFeedCheckedAt,
    finishedAt: mobileFeedCheckedAt.addingTimeInterval(10)
)
let finishedCheckData = try controlEncoder.encode(finishedCheck)
let decodedFinishedCheck = try controlDecoder.decode(MobileControlCheck.self, from: finishedCheckData)
test.require(
    decodedFinishedCheck == finishedCheck
        && decodedFinishedCheck.state.isTerminal
        && decodedFinishedCheck.finishedAt != nil,
    "mobile update checks should publish terminal partial state and completion time"
)
test.require(
    [
        MobileControlJobState.queued,
        .running,
        .succeeded,
        .partial,
        .failed,
    ].map(\.rawValue) == ["queued", "running", "succeeded", "partial", "failed"]
        && MobileControlCheckInterruption.detail.contains("controller restarted"),
    "mobile update checks should keep stable lifecycle states and an explicit process-recovery result"
)
let activeRetainedCheck = MobileControlCheck(requestId: UUID(), state: .running, phase: "fleet")
let terminalRetentionChecks = (0..<102).map { index in
    MobileControlCheck(
        requestId: UUID(),
        state: .succeeded,
        phase: "complete",
        detail: "Completed \(index)",
        finishedAt: mobileFeedCheckedAt.addingTimeInterval(Double(-index))
    )
}
let retainedChecks = MobileControlCheckRetention.retained(
    [activeRetainedCheck] + terminalRetentionChecks
)
test.require(
    retainedChecks.count == MobileControlCheckRetention.terminalLimit + 1
        && retainedChecks.first == activeRetainedCheck
        && retainedChecks.filter { $0.state.isTerminal }.count == MobileControlCheckRetention.terminalLimit
        && !retainedChecks.contains(terminalRetentionChecks.last!),
    "mobile update-check history should preserve active work and cap completed entries"
)

test.require(
    MobileControlCheckPolicy.idempotencyKeyMatches(
        requestId: checkRequestID,
        header: checkRequestID.uuidString.lowercased()
    )
        && !MobileControlCheckPolicy.idempotencyKeyMatches(requestId: checkRequestID, header: nil)
        && !MobileControlCheckPolicy.idempotencyKeyMatches(requestId: checkRequestID, header: UUID().uuidString),
    "mobile update checks should require an Idempotency-Key matching requestId"
)
test.require(
    MobileControlCheckPolicy.acceptance(hasExistingRequest: true, controllerBusy: true) == .replay
        && MobileControlCheckPolicy.acceptance(hasExistingRequest: false, controllerBusy: true) == .busy
        && MobileControlCheckPolicy.acceptance(hasExistingRequest: false, controllerBusy: false) == .accept,
    "duplicate update checks should replay idempotently while new requests respect controller busy state"
)
test.require(
    MobileControlCheckPolicy.terminalState(successfulSources: 4, failedSources: 0) == .succeeded
        && MobileControlCheckPolicy.terminalState(successfulSources: 3, failedSources: 1) == .partial
        && MobileControlCheckPolicy.terminalState(successfulSources: 0, failedSources: 4) == .failed,
    "mobile update checks should distinguish succeeded, partial, and failed source outcomes"
)
let fullyPublishedCompletion = MobileControlCheckCompletion(
    successfulSources: 4,
    failedSources: 0,
    feedPublished: true
)
let unpublishedCompletion = MobileControlCheckCompletion(
    successfulSources: 4,
    failedSources: 0,
    feedPublished: false
)
let noUsableSourceCompletion = MobileControlCheckCompletion(
    successfulSources: 0,
    failedSources: 4,
    feedPublished: true
)
let mixedUnpublishedCompletion = MobileControlCheckCompletion(
    successfulSources: 3,
    failedSources: 2,
    feedPublished: false
)
test.require(
    fullyPublishedCompletion.state == .succeeded
        && fullyPublishedCompletion.detail == "Update check complete"
        && unpublishedCompletion.state == .partial
        && unpublishedCompletion.detail.contains("couldn't be published")
        && noUsableSourceCompletion.state == .failed
        && !noUsableSourceCompletion.detail.contains("published with")
        && mixedUnpublishedCompletion.state == .partial
        && mixedUnpublishedCompletion.detail.contains("Some checks couldn't complete")
        && mixedUnpublishedCompletion.detail.contains("couldn't be published"),
    "mobile update-check completion should separate source success from refreshed feed publication"
)
let liveCheckStartedAt = Date(timeIntervalSince1970: 1_725_000_000)
let staleCheckTime = liveCheckStartedAt.addingTimeInterval(-0.001)
let freshCheckTime = liveCheckStartedAt.addingTimeInterval(0.001)
test.require(
    MobileControlCheckFreshness.hostSucceeded(
        state: .online,
        checkedAt: liveCheckStartedAt,
        checkStartedAt: liveCheckStartedAt
    )
        && !MobileControlCheckFreshness.hostSucceeded(
            state: .online,
            checkedAt: staleCheckTime,
            checkStartedAt: liveCheckStartedAt
        )
        && !MobileControlCheckFreshness.hostSucceeded(
            state: .unreachable,
            checkedAt: freshCheckTime,
            checkStartedAt: liveCheckStartedAt
        ),
    "mobile live checks should accept only online host snapshots captured at or after check start"
)
test.require(
    MobileControlCheckFreshness.releaseSucceeded(
        failed: false,
        checkedAt: freshCheckTime,
        checkStartedAt: liveCheckStartedAt
    )
        && !MobileControlCheckFreshness.releaseSucceeded(
            failed: false,
            checkedAt: staleCheckTime,
            checkStartedAt: liveCheckStartedAt
        )
        && !MobileControlCheckFreshness.releaseSucceeded(
            failed: true,
            checkedAt: freshCheckTime,
            checkStartedAt: liveCheckStartedAt
        ),
    "mobile live checks should reject stale or failed CLI and Mac app release results"
)
test.require(
    MobileControlCheckFreshness.linuxSucceeded(
        state: .current,
        checkedAt: liveCheckStartedAt,
        checkStartedAt: liveCheckStartedAt
    )
        && MobileControlCheckFreshness.linuxSucceeded(
            state: .updateAvailable,
            checkedAt: freshCheckTime,
            checkStartedAt: liveCheckStartedAt
        )
        && !MobileControlCheckFreshness.linuxSucceeded(
            state: .current,
            checkedAt: staleCheckTime,
            checkStartedAt: liveCheckStartedAt
        )
        && !MobileControlCheckFreshness.linuxSucceeded(
            state: .failed,
            checkedAt: freshCheckTime,
            checkStartedAt: liveCheckStartedAt
        ),
    "mobile live checks should accept only fresh conclusive Linux package results"
)

test.require(
    MobileControlCheckRoute.checkID(fromCanonicalPath: "/control/v1/checks/\(runningCheck.id.uuidString)") == runningCheck.id
        && MobileControlCheckRoute.checkID(fromCanonicalPath: "/control/v1/checks/not-a-uuid") == nil
        && MobileControlCheckRoute.checkID(fromCanonicalPath: "/control/v1/checks/\(runningCheck.id.uuidString)/extra") == nil,
    "mobile control should recognize only exact UUID update-check resource routes"
)
test.require(
    MobileControlCheckRoute.requiresAuthentication(path: "/control/v1/checks")
        && MobileControlCheckRoute.requiresAuthentication(path: "/fleetlight/control/v1/checks/\(runningCheck.id.uuidString)")
        && !MobileControlCheckRoute.requiresAuthentication(path: "/control/v1/pair")
        && !MobileControlCheckRoute.requiresAuthentication(path: "/control/v1/checks-other"),
    "mobile update-check collection and resource routes should be classified as authenticated control routes"
)

let checkBody = String(decoding: checkRequestData, as: UTF8.self)
let checkHTTPText = "POST /fleetlight/control/v1/checks HTTP/1.1\r\nHost: controller\r\nAuthorization: Bearer example\r\nTailscale-User-Login: example@example.net\r\nIdempotency-Key: \(checkRequestID.uuidString)\r\nContent-Type: application/json\r\nContent-Length: \(checkBody.utf8.count)\r\n\r\n\(checkBody)"
guard case let .complete(checkHTTPRequest) = MobileControlHTTPRequestParser.parse(Data(checkHTTPText.utf8)) else {
    fatalError("complete authenticated update-check POST should parse")
}
test.require(
    checkHTTPRequest.path == MobileControlCheckRoute.prefixedCollectionPath
        && checkHTTPRequest.header("authorization") == "Bearer example"
        && checkHTTPRequest.header("idempotency-key") == checkRequestID.uuidString,
    "mobile update-check POST routes should preserve authentication and idempotency headers"
)

let checkMetadataTime = mobileFeedCheckedAt.addingTimeInterval(20)
let checkCapability = MobileControlHostCapability(
    hostId: "example-host",
    hostName: "Example Host",
    state: "online",
    actions: [.codexCLI, .linuxOS],
    codexCliUpdateAvailable: false,
    codexMacAppUpdateAvailable: false,
    linuxUpdateAvailable: true,
    restartRequired: false,
    linuxCheckedAt: checkMetadataTime,
    codexDesktopAppState: "current",
    codexDesktopAppCheckedAt: mobileDesktopAppCheckedAt
)
let checkStatus = MobileControlStatus(
    generatedAt: checkMetadataTime,
    controllerId: "example-controller",
    controllerName: "Example Controller",
    appVersion: "1.0 (1)",
    commandAuthorityEnabled: true,
    jobJournalAvailable: true,
    pairedDeviceCount: 1,
    busy: true,
    activeJobId: nil,
    checkingUpdates: true,
    activeCheckId: runningCheck.id,
    latestCodexCliVersion: "1.2.3",
    codexCliCheckedAt: checkMetadataTime,
    codexCliCheckFailed: false,
    latestCodexMacAppVersion: "26.1",
    latestCodexMacAppBuild: "1234",
    codexMacAppCheckedAt: checkMetadataTime,
    codexMacAppCheckFailed: false,
    capabilities: [checkCapability],
    recentJobs: []
)
let checkStatusData = try controlEncoder.encode(checkStatus)
let checkStatusJSON = String(decoding: checkStatusData, as: UTF8.self)
let decodedCheckStatus = try controlDecoder.decode(MobileControlStatus.self, from: checkStatusData)
test.require(
    decodedCheckStatus == checkStatus
        && decodedCheckStatus.capabilities.first?.linuxCheckedAt == checkMetadataTime
        && decodedCheckStatus.capabilities.first?.codexDesktopAppCheckedAt == mobileDesktopAppCheckedAt
        && decodedCheckStatus.capabilities.first?.codexDesktopAppState == "current"
        && checkStatusJSON.contains(#""checkingUpdates":true"#)
        && checkStatusJSON.contains(#""activeCheckId""#)
        && checkStatusJSON.contains(#""latestCodexCliVersion":"1.2.3""#)
        && checkStatusJSON.contains(#""codexCliCheckedAt""#)
        && checkStatusJSON.contains(#""codexCliCheckFailed":false"#)
        && checkStatusJSON.contains(#""latestCodexMacAppVersion":"26.1""#)
        && checkStatusJSON.contains(#""latestCodexMacAppBuild":"1234""#)
        && checkStatusJSON.contains(#""codexMacAppCheckedAt""#)
        && checkStatusJSON.contains(#""codexMacAppCheckFailed":false"#)
        && checkStatusJSON.contains(#""linuxCheckedAt""#)
        && checkStatusJSON.contains(#""codexDesktopAppCheckedAt""#),
    "mobile control status should publish release freshness, active-check, and per-host Linux check metadata"
)
let legacyControlCapabilityData = Data(#"{"hostId":"legacy","hostName":"Legacy","state":"online","actions":[],"codexCliUpdateAvailable":false,"codexMacAppUpdateAvailable":false,"linuxUpdateAvailable":false,"restartRequired":false}"#.utf8)
let legacyControlCapability = try controlDecoder.decode(MobileControlHostCapability.self, from: legacyControlCapabilityData)
test.require(legacyControlCapability.codexDesktopAppCheckedAt == nil && legacyControlCapability.codexDesktopAppState == nil, "older mobile control capabilities should decode without desktop release metadata")

let controlErrorData = try controlEncoder.encode(MobileControlAPIErrorBody(code: "controller-busy", message: "Another operation is running"))
let decodedControlError = try controlDecoder.decode(MobileControlAPIErrorBody.self, from: controlErrorData)
test.require(decodedControlError.error.code == "controller-busy" && decodedControlError.error.message == "Another operation is running", "mobile control errors should use the documented nested error schema")

test.require(
    CodexDesktopAppLinuxPacmanInstallationPolicy.applicationVersion(fromPackageVersion: "26.901.20858-1") == "26.901.20858"
        && CodexDesktopAppLinuxPacmanInstallationPolicy.applicationVersion(fromPackageVersion: "2:26.901.20858-3") == "26.901.20858"
        && CodexDesktopAppLinuxPacmanInstallationPolicy.applicationVersion(fromPackageVersion: "26.901.20858") == nil,
    "pacman package versions should be normalized without the epoch or package release"
)
test.require(
    CodexDesktopAppUpdateProvider.linuxPacman.displayName == "Configured pacman repository"
        && CodexDesktopAppUpdateProvider.linuxPacman.isLinuxPackageProvider,
    "the pacman provider should have a clear generic label and Linux-package semantics"
)
test.require(
    desktopReleaseCheckCommand.contains("checkupdates --nocolor")
        && desktopReleaseCheckCommand.contains("PROVIDER:linux-pacman")
        && desktopReleaseCheckCommand.contains("vercmp"),
    "desktop release checks should refresh and compare configured pacman repository metadata"
)
test.require(
    codexDesktopAppCommand.contains("pacman -Syu --noconfirm")
        && codexDesktopAppCommand.contains("SYSTEM_UPGRADE:1"),
    "Arch desktop app updates should use a verified full pacman system upgrade"
)

let currentPacmanDesktopRelease = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_RELEASE_CHECK\nPLATFORM:linux\nINSTALLED_VERSION:26.901.20858\nPROVIDER:linux-pacman\nAVAILABLE_VERSION:26.901.20858\nUPDATE_AVAILABLE:0\nCHECK:current\nVERIFY:ok\n",
    stderr: "",
    elapsedMilliseconds: 800,
    timedOut: false
)
let currentPacmanDesktopReleaseOutcome = CodexDesktopAppReleaseCheckParser.outcome(from: currentPacmanDesktopRelease)
test.require(
    currentPacmanDesktopReleaseOutcome.status == .current
        && currentPacmanDesktopReleaseOutcome.provider == .linuxPacman
        && currentPacmanDesktopReleaseOutcome.installedVersion == "26.901.20858",
    "verified pacman ChatGPT packages should parse as current"
)

let modifiedPacmanRelease = CommandResult(
    exitCode: 0,
    stdout: currentPacmanDesktopRelease.stdout + "INSTALLATION:modified\n",
    stderr: "", elapsedMilliseconds: 800, timedOut: false
)
let modifiedPacmanOutcome = CodexDesktopAppReleaseCheckParser.outcome(from: modifiedPacmanRelease)
test.require(
    modifiedPacmanOutcome.status == .current
        && modifiedPacmanOutcome.provider == .linuxPacman
        && modifiedPacmanOutcome.installedVersion == "26.901.20858"
        && modifiedPacmanOutcome.detail.contains("local package changes detected; updates require review"),
    "local application repairs should retain version detection and disclose modifications"
)
test.require(
    CodexDesktopAppLinuxPacmanInstallationPolicy.shellValidationFunction(functionName: "verify").contains("pacman -Qkk")
        && codexDesktopAppCommand.contains("UPDATE:installation-invalid"),
    "updates must retain strict package integrity validation after read-only detection changes"
)

let updatedPacmanDesktopApp = CommandResult(
    exitCode: 0,
    stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-pacman\nSYSTEM_UPGRADE:1\nBEFORE_VERSION:26.901.20858\nTARGET_VERSION:26.902.1\nAVAILABLE_VERSION:26.902.1\nAFTER_VERSION:26.902.1\nRELAUNCH:ok\nUPDATE:ok\nVERIFY:updated\n",
    stderr: "",
    elapsedMilliseconds: 120_000,
    timedOut: false
)
let updatedPacmanDesktopOutcome = CodexDesktopAppUpdateParser.outcome(from: updatedPacmanDesktopApp)
test.require(
    updatedPacmanDesktopOutcome.status == .updated
        && updatedPacmanDesktopOutcome.provider == .linuxPacman
        && updatedPacmanDesktopOutcome.detail.contains("full pacman system upgrade completed"),
    "successful pacman desktop updates should retain their provider and explain the system upgrade"
)

for script in [linuxUpdateCommand, codexDesktopAppCommand] {
    test.require(script.contains(OmarchyCommands.install), "Both Linux upgrade paths must dispatch through the shared Omarchy installer")
    test.require(script.contains("LC_ALL=C.UTF-8") && script.contains("OMARCHY_UPDATE_UNATTENDED=1"), "Remote updates must preserve the lock status JSON and decline unattended reboots")
    test.require(!script.contains("OMARCHY_ALLOW_DIRECT_PACMAN"), "Fleetlight must never bypass the Omarchy transaction guard")
}

let nativeDesktopUpdate = updatedPacmanDesktopApp.stdout.replacingOccurrences(
    of: "SYSTEM_UPGRADE:1", with: "SYSTEM_UPGRADE:1\nSYSTEM_UPDATER:omarchy"
)
let nativeOutcome = CodexDesktopAppUpdateParser.outcome(from: CommandResult(
    exitCode: 0, stdout: nativeDesktopUpdate, stderr: "", elapsedMilliseconds: 10, timedOut: false
))
test.require(nativeOutcome.status == .updated && nativeOutcome.provider == .linuxPacman && nativeOutcome.detail.contains("Omarchy system update completed"), "Omarchy succeeds only after verifying the ChatGPT package")
for (marker, expected) in [
    ("ERROR_KIND:omarchy-missing", "native updater is missing"),
    ("SYSTEM_UPDATER:omarchy\nERROR_KIND:package-manager-busy", "Another Omarchy update"),
    ("SYSTEM_UPDATER:omarchy", "Omarchy update failed")
] {
    let failed = CodexDesktopAppUpdateParser.outcome(from: CommandResult(
        exitCode: 3, stdout: "FLEETLIGHT_CODEX_APP_UPDATE\nPLATFORM:linux\nPROVIDER:linux-pacman\n\(marker)\nUPDATE:install-failed\nVERIFY:failed\n",
        stderr: "", elapsedMilliseconds: 10, timedOut: false
    ))
    test.require(failed.status == .failed && failed.detail.contains(expected), "Omarchy failures must identify the native updater and reason")
}

// MARK: - Grok quota

let grokAuthData = Data(#"""
{"https://other.example::1": {"key": "other-key", "user_id": "other-user"},
 "https://auth.x.ai::abc": {"key": "grok-key", "user_id": "grok-user", "expires_at": "2026-11-18T16:19:13.720288Z"}}
"""#.utf8)
let grokAuth = GrokAuth.parse(grokAuthData)
test.require(
    grokAuth?.key == "grok-key" && grokAuth?.userID == "grok-user"
        && (grokAuth?.expiresAt).map { abs($0.timeIntervalSince1970 - 1_795_018_753) < 1 } == true,
    "the x.ai sign-in is preferred and its microsecond expiry is read"
)
test.require(
    grokAuth?.isExpired(now: Date(timeIntervalSince1970: 1_795_018_000)) == false
        && grokAuth?.isExpired(now: Date(timeIntervalSince1970: 1_795_018_700)) == true
        && GrokAuth(key: "k", userID: "u", expiresAt: nil).isExpired() == false,
    "a Grok key counts as expired a minute early, and one without an expiry never does"
)
test.require(
    GrokAuth.parse(Data(#"{"https://auth.x.ai::abc": {"key": "", "user_id": "u"}}"#.utf8)) == nil
        && GrokAuth.parse(Data("not json".utf8)) == nil
        && GrokAuth.parse(Data("{}".utf8)) == nil,
    "an incomplete or unreadable Grok sign-in is not used"
)
let grokBilling: [String: Any] = ["config": [
    "currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "start": "2026-11-17T11:42:06.970+00:00", "end": "2026-11-24T11:42:06.970+00:00"],
    "creditUsagePercent": 8.0,
    "productUsage": [["product": "GrokChat", "usagePercent": 1.0], ["product": "GrokBot", "usagePercent": 7.0], ["product": "GrokImagine"]],
    "isUnifiedBillingUser": true,
]]
let grokWindows = AgentQuotaParser.grokWindows(billing: grokBilling)
test.require(
    grokWindows.count == 1 && grokWindows[0].label == "weekly" && grokWindows[0].remainingPercent == 92
        && grokWindows[0].resetAt.map { abs($0.timeIntervalSince1970 - 1_795_520_526) < 1 } == true,
    "Grok's shared weekly pool becomes one window that resets at the period end"
)
test.require(
    AgentQuotaParser.grokProductBreakdown(billing: grokBilling) == "Bot 7% · Chat 1%"
        && AgentQuotaParser.grokProductBreakdown(billing: ["config": [:] as [String: Any]]) == nil,
    "the Grok breakdown lists used products largest first"
)
test.require(
    AgentQuotaParser.grokWindows(billing: ["config": ["currentPeriod": ["type": "USAGE_PERIOD_TYPE_MONTHLY", "end": "2026-12-01T00:00:00Z"]]])
        .map { "\($0.label) \($0.remainingPercent)" } == ["monthly 100"],
    "an untouched Grok pool arrives without a percentage and is full"
)
test.require(
    AgentQuotaParser.grokWindows(billing: ["config": [
        "monthlyLimit": ["val": 2_000.0], "used": ["val": 500.0], "billingPeriodEnd": "2026-12-01T00:00:00Z",
    ]]).map { "\($0.label) \($0.remainingPercent)" } == ["monthly 75"]
        && AgentQuotaParser.grokWindows(billing: [:]).isEmpty
        && AgentQuotaParser.grokWindows(billing: ["config": [:] as [String: Any]]).isEmpty,
    "the older Grok budget in cents still yields a window, and an empty reply yields none"
)
test.require(
    AgentQuotaParser.grokPlanName(settings: ["subscription_tier_display": "SuperGrok", "subscription_tier": "x"]) == "SuperGrok"
        && AgentQuotaParser.grokPlanName(settings: ["subscription_tier": "heavy"]) == "heavy"
        && AgentQuotaParser.grokPlanName(settings: ["subscription_tier_display": " "]) == nil,
    "the Grok plan prefers the display name"
)

// MARK: - 5.0 insights: uptime, forecast, muting, fleet commands, fuzzy matching

let insightNow = Date(timeIntervalSince1970: 1_800_000_000)
func insightSample(
    minutesAgo: Double,
    state: HostState = .online,
    disk: Int? = nil,
    detail: String? = nil
) -> MetricSample {
    MetricSample(
        timestamp: insightNow.addingTimeInterval(-minutesAgo * 60),
        hostID: "insight-host",
        state: state,
        diskPercent: disk,
        detail: detail
    )
}

let steadyUptime = UptimeAnalyzer.report(
    samples: stride(from: 59.0, through: 0, by: -1).map { insightSample(minutesAgo: $0) },
    windowHours: 1,
    bucketCount: 6,
    now: insightNow,
    maximumGap: 180
)
test.require(
    steadyUptime.availabilityPercent == 100
        && steadyUptime.outages.isEmpty
        && steadyUptime.blipCount == 0
        && steadyUptime.buckets.count == 6
        && steadyUptime.buckets.allSatisfy { $0.state == .up },
    "an hour of successful checks should be fully available with no outages"
)
test.require(
    abs(steadyUptime.coveredHours - 59.0 / 60.0) < 0.001,
    "uptime coverage should sum the gaps between consecutive checks"
)

// 60 checks: minutes 30...21 ago are down (10 checks), minute 10 ago is a one-check blip.
let outageSamples: [MetricSample] = stride(from: 59.0, through: 0, by: -1).map { minute in
    let down = (21...30).contains(Int(minute)) || Int(minute) == 10
    return insightSample(minutesAgo: minute, state: down ? .unreachable : .online, detail: down ? "timed out" : nil)
}
let outageUptime = UptimeAnalyzer.report(
    samples: outageSamples, windowHours: 1, bucketCount: 6, now: insightNow, maximumGap: 180
)
test.require(
    outageUptime.outages.count == 1
        && outageUptime.outages[0].failedCheckCount == 10
        && outageUptime.outages[0].end != nil
        && outageUptime.outages[0].detail == "timed out"
        && outageUptime.blipCount == 1,
    "ten failed checks in a row are one outage and a lone failure is a blip"
)
test.require(
    abs(outageUptime.outages[0].duration(now: insightNow) - 600) < 1
        && outageUptime.longestOutage == outageUptime.totalDowntime,
    "an outage lasts from its first failed check to the first successful one"
)
test.require(
    abs((outageUptime.availabilityPercent ?? 0) - (49.0 * 100 / 60)) < 0.001,
    "availability is the share of successful checks"
)
test.require(
    outageUptime.buckets.map(\.state) == [.up, .up, .up, .down, .up, .degraded],
    "a bucket of only failed checks is down and one that mixes failed and successful checks is degraded"
)

let ongoingUptime = UptimeAnalyzer.report(
    samples: [
        insightSample(minutesAgo: 5),
        insightSample(minutesAgo: 4, state: .unreachable),
        insightSample(minutesAgo: 3, state: .unreachable),
        insightSample(minutesAgo: 2, state: .unreachable),
        insightSample(minutesAgo: 1, state: .unreachable),
    ],
    windowHours: 1, bucketCount: 4, now: insightNow, maximumGap: 180
)
test.require(
    ongoingUptime.outages.count == 1
        && ongoingUptime.outages[0].isOngoing
        && abs(ongoingUptime.outages[0].duration(now: insightNow) - 240) < 1,
    "an outage whose last check is recent is still ongoing and runs to now"
)

let pendingFailureUptime = UptimeAnalyzer.report(
    samples: [
        insightSample(minutesAgo: 2),
        insightSample(minutesAgo: 1, state: .unreachable),
    ],
    windowHours: 1, bucketCount: 4, now: insightNow, maximumGap: 180
)
let abandonedFailureUptime = UptimeAnalyzer.report(
    samples: [
        insightSample(minutesAgo: 50, state: .unreachable),
        insightSample(minutesAgo: 5),
    ],
    windowHours: 1, bucketCount: 4, now: insightNow, maximumGap: 180
)
test.require(
    pendingFailureUptime.blipCount == 0
        && pendingFailureUptime.outages.isEmpty
        && abandonedFailureUptime.blipCount == 0
        && abandonedFailureUptime.outages.isEmpty,
    "one failed check is a blip only once the next check succeeds"
)

let interruptedUptime = UptimeAnalyzer.report(
    samples: [
        insightSample(minutesAgo: 50, state: .unreachable),
        insightSample(minutesAgo: 49, state: .unreachable),
        insightSample(minutesAgo: 5),
    ],
    windowHours: 1, bucketCount: 4, now: insightNow, maximumGap: 180
)
test.require(
    interruptedUptime.outages.count == 1
        && !interruptedUptime.outages[0].isOngoing
        && abs(interruptedUptime.outages[0].duration(now: insightNow) - 60) < 1,
    "a monitoring gap must not be counted as downtime"
)
test.require(
    interruptedUptime.buckets.contains(where: { $0.state == .noData }),
    "time without checks is shown as no data"
)

let emptyUptime = UptimeAnalyzer.report(
    samples: [insightSample(minutesAgo: 10, state: .checking)],
    windowHours: 1, bucketCount: 4, now: insightNow, maximumGap: 180
)
test.require(
    !emptyUptime.hasData && emptyUptime.availabilityPercent == nil
        && UptimeAnalyzer.availabilityLabel(emptyUptime.availabilityPercent) == "No data",
    "in-progress checks are ignored and an empty window has no availability"
)
test.require(
    UptimeAnalyzer.availabilityLabel(100) == "100%"
        && UptimeAnalyzer.availabilityLabel(99.999) == "99.99%"
        && UptimeAnalyzer.availabilityLabel(99.5) == "99.50%"
        && UptimeAnalyzer.availabilityLabel(81.66) == "81.7%",
    "availability labels never round a miss up to 100%"
)
test.require(
    UptimeAnalyzer.durationLabel(42) == "42 sec"
        && UptimeAnalyzer.durationLabel(600) == "10 min"
        && UptimeAnalyzer.durationLabel(3_600) == "1 h"
        && UptimeAnalyzer.durationLabel(5_400) == "1 h 30 min"
        && UptimeAnalyzer.durationLabel(90_000) == "1 d 1 h",
    "outage durations use the largest sensible units"
)
let uptimeReportText = UptimeReportBuilder.build(
    rows: [(name: "Media Server", report: outageUptime), (name: "New box", report: emptyUptime)],
    windowLabel: "last hour", observer: "laptop-mac", version: "v5.0.1 (99)", now: insightNow
)
test.require(
    uptimeReportText.contains("Media Server: 81.7% · 60 checks · 1 outage · down 10 min · longest 10 min · 1 single-check blip")
        && uptimeReportText.contains("New box: no checks recorded")
        && uptimeReportText.contains("Observer: laptop-mac · v5.0.1 (99)"),
    "the copied uptime report lists availability, outages and provenance"
)

func correlationOutage(_ startMinutesAgo: Double, _ endMinutesAgo: Double?) -> OutageInterval {
    OutageInterval(
        start: insightNow.addingTimeInterval(-startMinutesAgo * 60),
        end: endMinutesAgo.map { insightNow.addingTimeInterval(-$0 * 60) },
        failedCheckCount: 3
    )
}
let sharedOutage = correlationOutage(30, 24)
test.require(
    OutageCorrelation.overlaps(sharedOutage, correlationOutage(26, 20), now: insightNow)
        && OutageCorrelation.overlaps(sharedOutage, correlationOutage(40, nil), now: insightNow)
        && !OutageCorrelation.overlaps(sharedOutage, correlationOutage(20, 10), now: insightNow)
        && !OutageCorrelation.overlaps(sharedOutage, correlationOutage(50, 31), now: insightNow),
    "outages overlap when their time ranges intersect, treating an ongoing one as running to now"
)
let overlappingMachines = OutageCorrelation.overlappingMachineCount(
    sharedOutage,
    others: [[correlationOutage(29, 25)], [correlationOutage(90, 80), correlationOutage(31, 23)], [], [correlationOutage(10, 5)]],
    now: insightNow
)
test.require(
    overlappingMachines == 2
        && OutageCorrelation.isFleetWide(overlapping: 2, otherMachineCount: 4)
        && !OutageCorrelation.isFleetWide(overlapping: 1, otherMachineCount: 4)
        && !OutageCorrelation.isFleetWide(overlapping: 1, otherMachineCount: 1),
    "an outage shared by half or more of the other machines is fleet-wide, and one peer is never enough"
)

// Disk rises one point every 12 hours over 3 days: 2%/day from 80% → 86%.
let fillingDisk = stride(from: 72.0, through: 0, by: -1).map { hour in
    insightSample(minutesAgo: hour * 60, disk: 80 + Int((72 - hour) / 12))
}
let fillingForecast = ResourceForecaster.diskForecast(samples: fillingDisk)
test.require(
    fillingForecast?.currentPercent == 86
        && abs((fillingForecast?.growthPercentPerDay ?? 0) - 2) < 0.15
        && fillingForecast?.trend == .filling,
    "a steadily growing disk should fit close to its real growth rate"
)
test.require(
    (fillingForecast?.daysUntilFull).map { $0 > 6 && $0 < 8 } == true
        && fillingForecast?.isUrgent(withinDays: 14) == true
        && fillingForecast?.isUrgent(withinDays: 3) == false
        && fillingForecast?.summary.hasPrefix("Full in about 7 days") == true,
    "the forecast should project the days left at the fitted rate"
)
let stableForecast = ResourceForecaster.diskForecast(
    samples: stride(from: 72.0, through: 0, by: -1).map { insightSample(minutesAgo: $0 * 60, disk: 55) }
)
test.require(
    stableForecast?.daysUntilFull == nil && stableForecast?.trend == .stable
        && stableForecast?.summary.hasPrefix("Stable") == true
        && stableForecast?.isUrgent() == false,
    "a flat disk is stable and never urgent"
)
let shrinkingForecast = ResourceForecaster.diskForecast(
    samples: stride(from: 72.0, through: 0, by: -1).map { insightSample(minutesAgo: $0 * 60, disk: 90 - Int((72 - $0) / 8)) }
)
test.require(
    shrinkingForecast?.trend == .shrinking && shrinkingForecast?.daysUntilFull == nil,
    "a disk that is being cleaned up reports shrinking usage"
)
test.require(
    ResourceForecaster.diskForecast(samples: Array(fillingDisk.suffix(5))) == nil
        && ResourceForecaster.diskForecast(
            samples: stride(from: 30.0, through: 0, by: -1).map { insightSample(minutesAgo: $0, disk: 70) }
        ) == nil,
    "too few checks or too short a span gives no forecast instead of a guess"
)
test.require(
    ResourceForecaster.diskForecast(
        samples: stride(from: 72.0, through: 0, by: -1).map {
            insightSample(minutesAgo: $0 * 60, state: .unreachable, disk: nil)
        }
    ) == nil,
    "offline checks carry no disk reading and cannot produce a forecast"
)

var utcCalendar = Calendar(identifier: .gregorian)
utcCalendar.timeZone = TimeZone(identifier: "UTC")!
// 2027-01-15 08:00:00 UTC
let snoozeNow = Date(timeIntervalSince1970: 1_800_000_000)
test.require(
    AlertSnoozeDuration.oneHour.expiry(from: snoozeNow, calendar: utcCalendar) == snoozeNow.addingTimeInterval(3_600)
        && AlertSnoozeDuration.fourHours.expiry(from: snoozeNow, calendar: utcCalendar) == snoozeNow.addingTimeInterval(14_400)
        && AlertSnoozeDuration.indefinitely.expiry(from: snoozeNow, calendar: utcCalendar) == nil,
    "timed mutes expire after their duration and a manual mute never does"
)
let tomorrowExpiry = AlertSnoozeDuration.untilTomorrow.expiry(from: snoozeNow, calendar: utcCalendar)
test.require(
    tomorrowExpiry.map { utcCalendar.component(.hour, from: $0) == 8 && $0 > snoozeNow && $0.timeIntervalSince(snoozeNow) <= 32 * 3_600 } == true,
    "muting until tomorrow ends at eight the next morning"
)
let timedSnooze = AlertSnooze(hostID: "media-server", until: snoozeNow.addingTimeInterval(3_600), createdAt: snoozeNow)
let manualSnooze = AlertSnooze(hostID: "desk-pc", until: nil, createdAt: snoozeNow)
test.require(
    AlertSnoozePolicy.isActive(timedSnooze, now: snoozeNow)
        && !AlertSnoozePolicy.isActive(timedSnooze, now: snoozeNow.addingTimeInterval(3_600))
        && AlertSnoozePolicy.isActive(manualSnooze, now: snoozeNow.addingTimeInterval(1_000_000))
        && !AlertSnoozePolicy.isActive(nil, now: snoozeNow),
    "a mute is active until its expiry and a manual mute stays active"
)
let prunedSnoozes = AlertSnoozePolicy.pruned(
    ["media-server": timedSnooze, "desk-pc": manualSnooze, "gone": manualSnooze],
    knownHostIDs: ["media-server", "desk-pc"],
    now: snoozeNow.addingTimeInterval(7_200)
)
test.require(
    prunedSnoozes.keys.sorted() == ["desk-pc"],
    "expired mutes and mutes for removed machines are dropped"
)
test.require(
    AlertSnoozePolicy.label(for: timedSnooze, now: snoozeNow.addingTimeInterval(1_800), calendar: utcCalendar) == "Muted for 30 min"
        && AlertSnoozePolicy.label(for: manualSnooze, now: snoozeNow, calendar: utcCalendar) == "Alerts muted"
        && AlertSnoozePolicy.label(
            for: AlertSnooze(hostID: "x", until: snoozeNow.addingTimeInterval(4 * 3_600), createdAt: snoozeNow),
            now: snoozeNow, calendar: utcCalendar
        ) == "Muted for 4 h"
        && AlertSnoozePolicy.label(
            for: AlertSnooze(hostID: "x", until: tomorrowExpiry, createdAt: snoozeNow),
            now: snoozeNow, calendar: utcCalendar
        ).hasPrefix("Muted until "),
    "mute labels describe the time left"
)
let snoozeRoundTrip = try? JSONDecoder().decode(
    [String: AlertSnooze].self,
    from: JSONEncoder().encode(["media-server": timedSnooze, "desk-pc": manualSnooze])
)
test.require(
    snoozeRoundTrip == ["media-server": timedSnooze, "desk-pc": manualSnooze],
    "mutes survive being saved and loaded"
)
var hiddenProblems: Set<String> = []
test.require(
    MutedAlertPolicy.disposition(event: "host-unreachable", isMuted: true, remembered: &hiddenProblems) == .suppress
        && MutedAlertPolicy.disposition(event: "disk-warning", isMuted: true, remembered: &hiddenProblems) == .suppress
        && MutedAlertPolicy.disposition(event: "service-ollama-attention", isMuted: true, remembered: &hiddenProblems) == .suppress
        && hiddenProblems == [MutedAlertPolicy.hostKey, MutedAlertPolicy.diskKey, MutedAlertPolicy.serviceKey("ollama")],
    "a mute remembers the problems it hides"
)
test.require(
    MutedAlertPolicy.disposition(event: "service-ollama-recovered", isMuted: true, remembered: &hiddenProblems) == .suppress
        && hiddenProblems == [MutedAlertPolicy.hostKey, MutedAlertPolicy.diskKey],
    "a problem that clears during the mute is forgotten"
)
test.require(
    MutedAlertPolicy.disposition(event: "host-recovered", isMuted: false, remembered: &hiddenProblems) == .suppress
        && hiddenProblems == [MutedAlertPolicy.diskKey]
        && MutedAlertPolicy.disposition(event: "host-recovered", isMuted: false, remembered: &hiddenProblems) == .send,
    "a recovery is announced only when its outage was"
)
test.require(
    MutedAlertPolicy.disposition(event: "disk-warning", isMuted: false, remembered: &hiddenProblems) == .send
        && hiddenProblems.isEmpty
        && MutedAlertPolicy.disposition(event: "wake-verified", isMuted: false, remembered: &hiddenProblems) == .send
        && MutedAlertPolicy.disposition(event: "wake-verified", isMuted: true, remembered: &hiddenProblems) == .suppress
        && hiddenProblems.isEmpty
        && MutedAlertPolicy.problem(forEvent: "service--attention") == nil,
    "alerts outside a mute go out and unrelated events are never remembered"
)

test.require(
    FleetCommandPolicy.normalized("  uptime \n") == "uptime"
        && FleetCommandPolicy.normalized("   \n") == nil
        && FleetCommandPolicy.normalized(String(repeating: "a", count: 4_001)) == nil
        && FleetCommandPolicy.normalized("echo \u{0}") == nil,
    "fleet commands are trimmed and empty, oversized or NUL-carrying input is rejected"
)
for command in [
    "rm -rf ~/build", "sudo rm -fr /var/tmp/x", "rm -r old", "mkfs.ext4 /dev/sdb1", "dd if=/dev/zero of=/dev/sda",
    "sudo reboot", "shutdown -h now", "systemctl stop docker", "systemctl poweroff", "pkill -f plex",
    "sudo apt-get -y purge nginx", "pacman -Rns foo", "echo x > /dev/sda", ":(){ :|:& };:",
    "chmod -R 777 /srv", "git reset --hard", "git push --force", "launchctl bootout gui/501/x", "truncate -s 0 log",
] {
    if case .destructive = FleetCommandPolicy.risk(of: command) {
        test.require(true, "destructive")
    } else {
        test.require(false, "'\(command)' should be flagged as destructive")
    }
}
for command in ["sudo systemctl status docker", "sudo -n true", "doas cat /etc/shadow"] {
    if case .elevated = FleetCommandPolicy.risk(of: command) {
        test.require(true, "elevated")
    } else {
        test.require(false, "'\(command)' should be flagged as elevated")
    }
}
for command in [
    "uptime", "df -h /", "who -b", "systemctl status docker", "docker ps", "ls -la ~/firmware",
    "grep -r reboot-required /var/run 2>/dev/null | head", "git status", "echo killer-app", "journalctl -n 20 --no-pager",
] {
    test.require(
        FleetCommandPolicy.risk(of: command) == .normal,
        "'\(command)' is read-only and should not ask for confirmation"
    )
}
for snippet in FleetCommandLibrary.builtIn {
    test.requireValidShell(snippet.command, "built-in snippet '\(snippet.title)' must be valid POSIX shell")
    test.require(
        FleetCommandPolicy.risk(of: snippet.command) == .normal
            && FleetCommandPolicy.normalized(snippet.command) == snippet.command,
        "built-in snippet '\(snippet.title)' must be read-only and already normalised"
    )
}
test.require(
    Set(FleetCommandLibrary.builtIn.map(\.id)).count == FleetCommandLibrary.builtIn.count,
    "built-in snippet identifiers must be unique"
)
func fleetResult(_ exitCode: Int32, timedOut: Bool = false) -> CommandResult {
    CommandResult(exitCode: exitCode, stdout: "", stderr: "", elapsedMilliseconds: 10, timedOut: timedOut)
}
test.require(
    FleetCommandPolicy.outcome(for: fleetResult(0), isLocal: false) == .succeeded
        && FleetCommandPolicy.outcome(for: fleetResult(2), isLocal: false) == .failed(exitCode: 2)
        && FleetCommandPolicy.outcome(for: fleetResult(255), isLocal: false) == .connectionFailed
        && FleetCommandPolicy.outcome(for: fleetResult(255), isLocal: true) == .failed(exitCode: 255)
        && FleetCommandPolicy.outcome(for: fleetResult(15, timedOut: true), isLocal: false) == .timedOut
        && FleetCommandPolicy.outcome(for: fleetResult(15), isLocal: false, cancelled: true) == .cancelled,
    "fleet command outcomes separate remote failures, SSH failures, timeouts and cancellation"
)
test.require(
    FleetCommandOutcome.failed(exitCode: 3).label == "Exit 3"
        && FleetCommandOutcome.succeeded.isSuccess && !FleetCommandOutcome.timedOut.isSuccess,
    "fleet command outcomes have readable labels"
)
let combinedOutput = FleetCommandPolicy.combinedOutput(stdout: "one\r\ntwo\n\n", stderr: "  warn: x\n")
test.require(
    combinedOutput.text == "one\ntwo\n\nwarn: x" && !combinedOutput.truncated,
    "stdout and stderr are joined and line endings normalised"
)
let cappedOutput = FleetCommandPolicy.combinedOutput(stdout: String(repeating: "é", count: 100), stderr: "", limitBytes: 51)
test.require(
    cappedOutput.truncated && cappedOutput.text.utf8.count == 50 && cappedOutput.text.count == 25,
    "oversized output is cut on a character boundary inside the byte limit"
)
test.require(
    FleetCommandPolicy.combinedOutput(stdout: "", stderr: "").text.isEmpty,
    "a silent command has empty output"
)
test.require(
    FleetCommandPolicy.history(adding: "b", to: ["a", "b", "c"]) == ["b", "a", "c"]
        && FleetCommandPolicy.history(adding: "d", to: ["a", "b", "c"], limit: 3) == ["d", "a", "b"],
    "command history is most-recent-first, de-duplicated and capped"
)
let fleetRunReport = FleetCommandPolicy.report(
    command: "uptime",
    results: [
        (name: "Media Server", outcome: "Exit 0", milliseconds: 412, output: "up 3 days"),
        (name: "Desk PC", outcome: "Timed out", milliseconds: nil, output: ""),
    ],
    observer: "laptop-mac", startedAt: insightNow
)
test.require(
    fleetRunReport.contains("$ uptime")
        && fleetRunReport.contains("── Media Server · Exit 0 · 412 ms\nup 3 days")
        && fleetRunReport.contains("── Desk PC · Timed out\n(no output)"),
    "the copied fleet run report shows each machine's outcome and output"
)

test.require(
    FuzzyMatcher.score(query: "med", candidate: "Media Server") != nil
        && FuzzyMatcher.score(query: "xyz", candidate: "Media Server") == nil
        && FuzzyMatcher.score(query: "", candidate: "anything") == 0
        && FuzzyMatcher.score(query: "longer than", candidate: "short") == nil,
    "fuzzy matching is a case-insensitive subsequence test"
)
test.require(
    (FuzzyMatcher.score(query: "mac", candidate: "Mac mini") ?? 0) > (FuzzyMatcher.score(query: "mac", candidate: "Go to Compare machines") ?? 0)
        && (FuzzyMatcher.score(query: "fr", candidate: "Fleet Run") ?? 0) > (FuzzyMatcher.score(query: "fr", candidate: "Refresh All") ?? 0),
    "prefix and word-start matches outrank scattered ones"
)
test.require(
    FuzzyMatcher.ranked(["Refresh All Machines", "Mac mini", "Desk PC", "Go to Compare"], query: "mac") { $0 }
        == ["Mac mini", "Refresh All Machines"]
        && FuzzyMatcher.ranked(["b", "a"], query: "  ") { $0 } == ["b", "a"],
    "ranking drops non-matches, keeps the best first, and leaves an empty query untouched"
)


// MARK: Google AI, borrowed readings and the Linux-style card layout (5.1)

let googleUsage: [String: Any] = ["status": "SUCCESS", "command": ["name": "usage", "data": ["groups": [
    ["name": "Claude and GPT models", "buckets": [
        ["window": "weekly", "remaining_fraction": 1],
        ["window": "5h", "remaining_fraction": 0.5, "reset_time": "2026-12-09T13:19:15Z"],
    ]],
    ["name": "Gemini Models", "buckets": [
        ["window": "weekly", "remaining_fraction": 0.9994787573814392, "reset_time": "2026-12-13T11:10:07Z"],
        ["window": "5h", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"],
    ]],
]]]]
let googleWindows = AgentQuotaParser.googleWindows(usage: googleUsage)
test.require(
    googleWindows.map(\.label) == ["5h", "weekly", "5h Claude/GPT", "weekly Claude/GPT"]
        && googleWindows.map(\.remainingPercent) == [100, 100, 50, 100]
        && googleWindows[0].resetAt == nil && googleWindows[1].resetAt != nil && googleWindows[3].resetAt == nil,
    "Google AI windows put the Gemini group first, 5h before weekly, and give an unstarted window no reset"
)
test.require(
    AgentQuotaParser.googleWindows(usage: ["status": "SUCCESS"]).isEmpty
        && AgentQuotaParser.googleGroupName("Claude and GPT models") == "Claude/GPT"
        && AgentQuotaParser.googleGroupName(nil) == "other",
    "Google AI group names shorten and an empty reply has no windows"
)
let googleRows = AgentQuotaParser.rows(googleWindows)
test.require(
    googleRows.count == 2 && googleRows[0].window.label == "5h"
        && googleRows[0].extras == [AgentQuotaParser.Share(name: "Claude/GPT", remainingPercent: 50)],
    "a group's or model's share folds into its window's row"
)
let claudeRows = AgentQuotaParser.rows([
    AgentQuotaWindow(label: "5h", remainingPercent: 88, resetAt: nil),
    AgentQuotaWindow(label: "weekly", remainingPercent: 73, resetAt: nil),
    AgentQuotaWindow(label: "weekly Fable", remainingPercent: 55, resetAt: nil),
    AgentQuotaWindow(label: "monthly Extra", remainingPercent: 10, resetAt: nil),
])
test.require(
    claudeRows.map(\.window.label) == ["5h", "weekly", "monthly Extra"] && claudeRows[1].extras.map(\.name) == ["Fable"],
    "a share without its window keeps a row of its own"
)
test.require(
    AgentQuotaParser.planWordings("Google AI Pro") == ["Google AI Pro", "AI Pro", "Pro"]
        && AgentQuotaParser.planWordings("Max 5x $100") == ["Max 5x $100", "Max 5x"]
        && AgentQuotaParser.planWordings("X Subscription Premium") == ["X Subscription Premium", "Premium"]
        && AgentQuotaParser.codexProductName(subscription: ["entitlement": ["subscription_plan": "chatgptpro"]]) == "Pro $200",
    "plan names narrow like the Linux app's, and chatgptpro is Pro $200"
)
var athens = Calendar(identifier: .gregorian)
athens.timeZone = TimeZone(identifier: "Europe/Athens")!
let billingNow = athens.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!
let billed = AgentQuotaParser.configuredRenewal(billingDay: 21, now: billingNow, calendar: athens)
let billedToday = AgentQuotaParser.configuredRenewal(billingDay: 9, now: billingNow, calendar: athens)
let billedFebruary = AgentQuotaParser.configuredRenewal(
    billingDay: 31, now: athens.date(from: DateComponents(year: 2027, month: 2, day: 1))!, calendar: athens)
test.require(
    billed.map { athens.dateComponents([.month, .day, .hour], from: $0.at) } == DateComponents(month: 12, day: 21, hour: 0)
        && billedToday.map { athens.dateComponents([.year, .month, .day], from: $0.at) } == DateComponents(year: 2027, month: 1, day: 9)
        && billedFebruary.map { athens.dateComponents([.month, .day], from: $0.at) } == DateComponents(month: 2, day: 28)
        && AgentQuotaParser.configuredRenewal(billingDay: 0, now: billingNow) == nil
        && billed?.estimated == false,
    "a billing day renews at local midnight, rolls past today and clamps to short months"
)

let linuxFeed: [String: Any] = [
    "generatedAt": "2026-12-09T08:17:51Z",
    "observer": ["id": "linux-laptop", "name": "Linux Laptop"],
    "agents": [
        ["id": "codex", "name": "Codex", "state": "ok", "plan": "Pro $200", "remainingPercent": 37,
         "renewalAt": "2026-12-25T20:38:01Z", "renewalEnds": false, "checkedAt": "2026-12-09T08:14:51Z",
         "windows": [["label": "weekly", "remainingPercent": 37, "resetAt": "2026-12-10T07:29:41Z"]]],
        ["id": "cursor", "name": "Grok", "state": "ok", "plan": "X Subscription Premium", "pool": "One weekly pool",
         "remainingPercent": 83, "checkedAt": "2026-12-09T08:14:51Z",
         "windows": [["label": "weekly", "remainingPercent": 83, "resetAt": "2026-12-15T11:42:06Z"]]],
        ["id": "claude", "name": "Claude", "state": "unavailable", "detail": "Open Claude Code to refresh its sign-in", "windows": []],
        ["id": "google", "name": "Google AI", "state": "ok", "plan": "Google AI Pro", "remainingPercent": 100,
         "renewalAt": "2026-12-20T22:00:00Z", "checkedAt": "2026-12-09T08:11:51Z",
         "windows": [["label": "5h", "remainingPercent": 100], ["label": "5h Claude/GPT", "remainingPercent": 100]]],
    ],
]
let borrowedFeed = AgentQuotaParser.borrowedQuotas(feed: linuxFeed)
test.require(
    borrowedFeed.source == "Linux Laptop"
        && borrowedFeed.quotas.map(\.id) == ["codex", "grok", "google"]
        && borrowedFeed.quotas.allSatisfy { $0.sourceName == "Linux Laptop" && $0.isAvailable }
        && borrowedFeed.quotas[1].name == "Grok" && borrowedFeed.quotas[1].pool == "One weekly pool"
        && borrowedFeed.quotas[2].renewal?.at == AgentQuotaParser.date(fromISO: "2026-12-20T22:00:00Z"),
    "the Linux feed's working cards are borrowed, Cursor's X Subscription card as Grok's"
)
let borrowedAt = AgentQuotaParser.date(fromISO: "2026-12-09T08:20:00Z")!
let myCodex = AgentQuota(id: "codex", name: "Codex", isAvailable: true, plan: nil, remainingPercent: 40, detail: "40% weekly",
                         windows: [AgentQuotaWindow(label: "weekly", remainingPercent: 40, resetAt: nil)], codexAllowance: codexAllowance)
let myGrok = AgentQuota(id: "grok", name: "Grok", isAvailable: true, plan: "SuperGrok", remainingPercent: 80, detail: "80% weekly",
                        windows: [AgentQuotaWindow(label: "weekly", remainingPercent: 80, resetAt: nil)])
let myClaude = AgentQuota.unavailable(id: "claude", name: "Claude", detail: "Open Claude Code to refresh its sign-in")
let myGoogle = AgentQuota(id: "google", name: "Google AI", isAvailable: true, remainingPercent: 90, detail: "90% 5h",
                          windows: [AgentQuotaWindow(label: "5h", remainingPercent: 90, resetAt: nil)],
                          renewal: AgentQuotaRenewal(at: borrowedAt, ends: false, estimated: true))
let mergedQuotas = AgentQuotaParser.merge(local: [myClaude, myGoogle, myCodex, myGrok], borrowed: borrowedFeed.quotas, now: borrowedAt)
test.require(
    mergedQuotas.map(\.id) == ["codex", "grok", "claude", "google"]
        && mergedQuotas[0].sourceName == nil && mergedQuotas[0].remainingPercent == 40 && mergedQuotas[0].plan == "Pro $200"
        && mergedQuotas[0].codexAllowance == codexAllowance
        && mergedQuotas[0].renewal?.at == AgentQuotaParser.date(fromISO: "2026-12-25T20:38:01Z")
        && mergedQuotas[1].plan == "SuperGrok" && mergedQuotas[1].sourceName == nil
        && mergedQuotas[2].isAvailable == false
        && mergedQuotas[3].remainingPercent == 90 && mergedQuotas[3].renewal?.estimated == false,
    "this Mac's readings win and borrow only a missing plan or a better billing date; a card nobody read stays as it is"
)
test.require(
    AgentQuotaParser.merge(local: [myClaude], borrowed: [borrowedFeed.quotas[0]], hidden: ["codex"], now: borrowedAt).map(\.id) == ["claude"]
        && AgentQuotaParser.merge(local: [], borrowed: borrowedFeed.quotas, now: borrowedAt.addingTimeInterval(13 * 3600)).isEmpty,
    "hidden cards and borrowed readings older than twelve hours are left out"
)
let canceledClaude = AgentQuotaParser.borrowedQuotas(feed: [
    "observer": ["name": "Linux observer"],
    "agents": [["id": "claude", "state": "unavailable", "plan": "Free", "subscriptionStatus": "canceled",
                "planCheckedAt": "2026-12-09T08:17:51Z", "detail": "Claude usage is rate limited", "windows": []]]
]).quotas
let oldPaidClaude = AgentQuota(id: "claude", name: "Claude", isAvailable: true, plan: "Max 5x $100",
                              remainingPercent: 77, detail: "Old usage", renewal: billed, checkedAt: borrowedAt)
test.require(canceledClaude.first?.isAvailable == false && canceledClaude.first?.allowsRenewal == false
             && canceledClaude.first?.remainingPercent == nil && canceledClaude.first?.plan == "Free",
             "a verified plan must travel through the feed even if Claude throttles usage")
test.require(AgentQuotaParser.merge(local: [oldPaidClaude], borrowed: canceledClaude, now: borrowedAt) == canceledClaude,
             "a verified cancellation must replace obsolete allowances and the old billing date")
test.require(AgentQuotaParser.claudePlanName(subscription: "claude_free", tier: "default_claude_max_5x") == "Free",
             "a historical allowance tier must not turn a free organization into a paid subscription")
let oldStyleQuota = try JSONDecoder().decode(AgentQuota.self, from: Data(#"{"id":"codex","name":"Codex","isAvailable":true,"detail":"x","windows":[],"checkedAt":0}"#.utf8))
test.require(oldStyleQuota.pool == nil && oldStyleQuota.sourceName == nil, "a quota saved before 5.1 still decodes")

// A fake agy: answers usage, opens and closes one ACP session, and records the clean command it is given.
let fakeAgyFolder = FileManager.default.temporaryDirectory.appendingPathComponent("fleetlight-fake-agy-" + UUID().uuidString)
try FileManager.default.createDirectory(at: fakeAgyFolder, withIntermediateDirectories: true)
let fakeAgy = fakeAgyFolder.appendingPathComponent("agy")
let fakeLog = fakeAgyFolder.appendingPathComponent("calls.log")
try """
#!/bin/sh
echo "$*" >> '\(fakeLog.path)'
case "$*" in
  *"usage --json"*) printf '%s\\n' '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.25,"reset_time":"2030-01-01T00:00:00Z"}]}]}}}' ;;
  *" acp"*)
    while IFS= read -r line; do
      case "$line" in
        *'"initialize"'*) printf '%s\\n' '{"jsonrpc":"2.0","method":"session/update","id":2,"params":{}}' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1}}' ;;
        *'"session/new"'*) printf '%s\\n' '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"0b1c2d3e-4f50-4617-8899-aabbccddeeff","_meta":{"antigravity":{"tier":{"name":"Google AI Pro"}}}}}' ;;
        *'"session/close"'*) printf '%s\\n' '{"jsonrpc":"2.0","id":3,"result":{}}' ;;
      esac
    done ;;
esac
""".write(to: fakeAgy, atomically: true, encoding: .utf8)
try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeAgy.path)
let fakeUsage = GoogleAIQuotaReader.usage(agy: fakeAgy.path)
let fakeTier = GoogleAIQuotaReader.tier(agy: fakeAgy.path, timeout: 10)
let fakeCalls = (try? String(contentsOf: fakeLog, encoding: .utf8)) ?? ""
test.require(
    fakeUsage.signedIn && fakeUsage.quota.remainingPercent == 25 && fakeUsage.quota.name == "Google AI",
    "Google AI usage is read from agy usage --json"
)
test.require(
    fakeTier == "Google AI Pro"
        && fakeCalls.contains("--log-file /dev/null usage --json")
        && fakeCalls.contains("--log-file /dev/null acp")
        && fakeCalls.contains("--log-file /dev/null conversations clean --yes 0b1c2d3e-4f50-4617-8899-aabbccddeeff"),
    "the tier comes from an ACP session that is then deleted by its exact id, a server request with a matching id notwithstanding"
)
test.require(
    GoogleAIQuotaReader.isSessionID("0b1c2d3e-4f50-4617-8899-aabbccddeeff") && !GoogleAIQuotaReader.isSessionID("--yes")
        && !GoogleAIQuotaReader.isSessionID("0b1c2d3e-4f50-4617-8899-aabbccddeeff --all"),
    "only an exact session id is passed to agy's clean command"
)
let signedOutAgy = fakeAgyFolder.appendingPathComponent("agy-signed-out")
try "#!/bin/sh\necho 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.' >&2\nexit 1\n"
    .write(to: signedOutAgy, atomically: true, encoding: .utf8)
try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: signedOutAgy.path)
let signedOut = GoogleAIQuotaReader.usage(agy: signedOutAgy.path)
test.require(
    !signedOut.signedIn && signedOut.quota.detail == "Sign in to the Antigravity CLI (agy) to read Google AI quota",
    "a signed-out agy says how to sign in"
)
try? FileManager.default.removeItem(at: fakeAgyFolder)


// MARK: Scheduled jobs, crashes, Timeline and Software (5.2)

var watchCalendar = Calendar(identifier: .gregorian)
watchCalendar.timeZone = TimeZone(identifier: "UTC")!
let watchNow = 1_796_810_000.0 // 2026-12-09 09:53:20 UTC
let probeLine = "noise\nFLEETLIGHT_V1=" + String(decoding: try JSONSerialization.data(withJSONObject: [
    "schema": 1, "nonce": "abc", "os": "Linux", "checked_at": watchNow, "uptime": 3600, "boot_id": "boot-2",
    "codex": "0.175.0", "claude": "2.1.340", "agy": "1.5.27", "chatgpt": ["version": "26.1204.51411"],
    "package_activity": ["at": watchNow - 600, "changes": ["linux 7.3.6-14 -> 7.3.6-15", "mesa 26.1 -> 26.2"], "count": 2],
    "crashes": ["since": watchNow - 3600, "count": 1, "oom_kills": 0,
                "items": [["at": watchNow - 120, "name": "qtest", "signal": 4, "command": "./qtest", "unit": "session-3.scope"]]],
    "scheduled_jobs": [
        ["id": "backup.service", "timer": "backup.timer", "scope": "user", "name": "Nightly backup", "own": true,
         "schedule": ["calendar": ["*-*-* 03:30:00"], "every": NSNull(), "after_start": false], "scheduled": true,
         "running": NSNull(), "state": "failed", "exit": 2, "ended": watchNow - 7000, "last": watchNow - 7100, "streak": 3,
         "last_success": watchNow - 3 * 86_400, "reason": "Your data directory is invalid.", "next": watchNow + 60_000],
        ["id": "com.spiros.sync", "scope": "launchd", "name": "com.spiros.sync", "own": true,
         "schedule": ["calendar": [["Hour": 4, "Minute": 30, "Weekday": 0]], "every": NSNull(), "after_start": false],
         "scheduled": true, "running": true, "state": "ok", "last": watchNow - 100],
        ["id": "pinger.service", "scope": "system", "name": "Pinger", "own": true,
         "schedule": ["calendar": [], "every": 120, "after_start": false], "scheduled": true, "running": NSNull(),
         "state": "failed", "streak": 1, "ended": watchNow - 60],
    ],
]), as: UTF8.self) + "\n"
test.require(FleetWatchReading.parse(output: probeLine, nonce: "other", hostID: "media-server") == nil, "a probe receipt with another nonce is refused")
let watchReading = FleetWatchReading.parse(output: probeLine, nonce: "abc", hostID: "media-server")!
let watchJobs = watchReading.jobs ?? []
let providerJob = ScheduledJob.parse([
    "id": "provider", "name": "Provider", "state": "failed", "own": true, "scheduled": true, "last": watchNow,
    "backup": ["kind": "provider", "status": "overdue", "latest": watchNow - 90000,
               "verified": watchNow - 85000, "checked": watchNow, "private": "excluded"] as [String: Any]
])!
let receiptRows = MobileFeedScheduledJob.rows([providerJob], quiet: [], now: watchNow)
test.require(receiptRows.first?.backup?.label == "Overdue" && receiptRows.first?.alerting == true &&
    receiptRows.first?.backup?.backupAt?.timeIntervalSince1970 == watchNow - 90000 &&
    receiptRows.first?.backup?.verifiedAt?.timeIntervalSince1970 == watchNow - 85000 &&
    receiptRows.first?.backup?.checkedAt?.timeIntervalSince1970 == watchNow,
    "backup, successful verification and failed attempt remain distinct")
let receiptSystemJob = ScheduledJob.parse([
    "id": "nightly.service", "state": "ok", "own": false,
    "backup": ["kind": "copy", "status": "stale", "latest": watchNow - 90000,
               "verified": watchNow - 85000, "checked": watchNow - 85000] as [String: Any]
])!
test.require(JobWording.tone(receiptSystemJob, now: watchNow) == .none &&
             MobileFeedScheduledJob.rows([receiptSystemJob], quiet: [], now: watchNow).count == 1,
             "an opted-in system backup is visible and a stale check never gets a green dot")
let receiptEncoder = JSONEncoder()
receiptEncoder.dateEncodingStrategy = .iso8601
let receiptJSON = String(decoding: try receiptEncoder.encode(receiptRows), as: UTF8.self)
test.require(receiptJSON.contains("verifiedAt") && !receiptJSON.contains("excluded"), "only safe backup metadata reaches phones")
test.require(ScheduledJob.parse(["id":"daily", "backup":["kind":"copy","status":"verified"]])?.backup?.label == "Unverified",
             "an empty success cannot stand in for a verified backup")
let mobileJobs = MobileFeedScheduledJob.rows(watchJobs, quiet: [], now: watchNow)
test.require(legacyMobileHost.scheduledJobs == nil, "old observers can omit scheduled jobs")
test.require(mobileJobs.count == 3 && mobileJobs[0].custom && mobileJobs[0].alerting
    && mobileJobs[0].schedule == "Daily at 03:30" && mobileJobs[0].failuresInARow == 3
    && mobileJobs[0].lastSuccessAt == Date(timeIntervalSince1970: watchNow - 3 * 86_400)
    && mobileJobs[1].state == "running" && mobileJobs[1].lastResult == "ok",
    "phone jobs keep last results, prioritize active failures and then running jobs")
let mobileJobData = try encoder.encode(mobileJobs)
let decodedJobs = try decoder.decode([MobileFeedScheduledJob].self, from: mobileJobData)
test.require(decodedJobs == mobileJobs, "scheduled job dates survive a phone feed round trip")
let missingDependency = ScheduledJob(id: "copy", name: "Copy", state: "failed", result: "dependency")
test.require(MobileFeedScheduledJob.rows([missingDependency], quiet: [], now: watchNow).first?.reason?.contains("mount") == true,
             "a failed dependency explains why a scheduled job never started")
let privateJobRows = MobileFeedScheduledJob.rows([
    ScheduledJob(id: "vendor", name: "Routine timer", state: "ok"),
    ScheduledJob(id: "stopped", name: "Sync /home/example", isOwn: true, next: watchNow + 3600,
                 scheduled: false, state: "failed", reason: "password=example"),
    ScheduledJob(id: "check", name: "Disk check", state: "failed", reason: "Could not reach 192.0.2.1"),
], quiet: ["check"], now: watchNow)
test.require(privateJobRows.count == 2 && privateJobRows.allSatisfy { !$0.alerting }
    && privateJobRows.contains { $0.quiet && !$0.custom && $0.reason == "Could not reach [address]" }
    && privateJobRows.contains { $0.name == "Sync /home/[user]" && $0.nextRunAt == nil && $0.reason == nil },
    "the phone skips routine system jobs, honors muted and stopped jobs and redacts details")
test.require(
    watchJobs.count == 3 && watchReading.versions["cli"] == "0.175.0" && watchReading.versions["desktop"] == "26.1204.51411"
        && watchReading.bootedAt == watchNow - 3600 && watchJobs[1].runningNow && watchJobs[1].runningSince == nil
        && watchJobs[0].exitCode == 2,
    "the shared probe's receipt is read: jobs, versions, start time, crashes"
)
test.require(
    JobWording.scheduleText(watchJobs[0]) == "Daily at 03:30"
        && JobWording.scheduleText(watchJobs[1]) == "Sundays at 04:30"
        && JobWording.scheduleText(watchJobs[2]) == "Every 2 min"
        && JobWording.calendarText("Mon..Fri *-*-* 09:00:00") == "Monday to Friday at 09:00"
        && JobWording.calendarText("*-*-01 04:00:00") == "Monthly on the 1st at 04:00"
        && JobWording.calendarText("*-*-* *:00/15:00") == "Every 15 min"
        && JobWording.everyText(3623) == "Every hour"
        && JobWording.title(watchJobs[1]) == "sync",
    "schedules read like the Linux app's"
)
test.require(
    JobWording.outcomeText(watchJobs[0], now: watchNow, calendar: watchCalendar)
        == "Failed today at 07:56 (exit status 2) · 3 runs in a row · last good run Sun at 09:53"
        && JobWording.outcomeText(watchJobs[1], now: watchNow, calendar: watchCalendar) == "Running now"
        && JobWording.alerting(watchJobs[0], now: watchNow)
        && !JobWording.alerting(watchJobs[0], quiet: ["backup.service"], now: watchNow)
        && !JobWording.alerting(watchJobs[2], now: watchNow)
        && JobWording.unwarned(watchJobs[2], now: watchNow) == "Not warned about until it fails twice in a row"
        && JobWording.reason(watchJobs[0]) == "Your data directory is invalid.",
    "a failed job alerts unless silenced, and a frequent job only after two failures"
)
let watchTable = JobTable(hosts: [JobHost(id: "media-server", name: "Media Server", quiet: [], jobs: watchJobs, stale: false)], now: watchNow)
test.require(
    watchTable.failed == 1 && watchTable.quiet == 1 && watchTable.running == 1 && watchTable.own == 3
        && watchTable.headline.text == "1 scheduled job is failing" && watchTable.summary(now: watchNow) == "1 failing"
        && JobTable(hosts: [JobHost(id: "media-server", name: "Media Server", quiet: [], jobs: watchJobs, stale: true)], now: watchNow).failed == 0,
    "the jobs table counts failures, and a computer out of reach raises none"
)
let crashGroups = CrashWording.groups(watchReading.crashes?.items ?? [])
test.require(
    crashGroups.count == 1 && CrashWording.cause(crashGroups[0]) == "invalid instruction · ./qtest · from a login session (terminal or SSH)"
        && CrashWording.origin(unit: "app-Hyprland-kitty@abc.scope") == "the desktop (Hyprland-kitty)"
        && CrashWording.recent(watchReading.crashes?.items ?? [], seenUntil: watchNow - 60, now: watchNow).isEmpty
        && CrashWording.report(hostName: "Media Server", system: "Linux", group: crashGroups[0], calendar: watchCalendar)
            .contains("It was running: ./qtest"),
    "crashes say how they stopped, what was running and where it was started, and dismissed ones stop counting"
)

var watchJournal = TimelineJournal()
var earlier = watchReading
earlier.checkedAt = watchNow - 3 * 86_400
earlier.uptime = 3600
earlier.bootID = "boot-1"
earlier.versions["cli"] = "0.174.0"
earlier.jobs = []
earlier.crashes = CrashSummary(since: nil, items: [], count: 0, oomKills: 0)
earlier.packages = nil
watchJournal.observe(earlier, now: watchNow, calendar: watchCalendar)
test.require(watchJournal.entries.isEmpty, "a computer's first reading writes no changes")
watchJournal.observe(watchReading, now: watchNow, calendar: watchCalendar)
watchJournal.observe(watchReading, now: watchNow, calendar: watchCalendar)
let journalKinds = watchJournal.entries.map(\.kind).sorted()
test.require(
    journalKinds == ["crash", "install", "install", "problem", "restart"]
        && watchJournal.entries.contains { $0.title == "Codex CLI 0.174.0 → 0.175.0" }
        && watchJournal.entries.contains { $0.title == "2 packages updated" && $0.detail == "linux 7.3.6-14 → 7.3.6-15, mesa 26.1 → 26.2" }
        && watchJournal.entries.contains { $0.title == "Scheduled job failed: Nightly backup" }
        && watchJournal.entries.contains { $0.kind == "restart" && $0.time == watchNow - 3600 },
    "the Timeline writes down each restart, crash, install and failing job once"
)
var recovered = watchReading
recovered.jobs = [watchJobs[1]]
watchJournal.observe(recovered, now: watchNow, calendar: watchCalendar)
test.require(watchJournal.entries.last?.title == "Cleared: Scheduled job failed: Nightly backup", "a job that stops failing is cleared")
let foldedRows = TimelineWording.fold(watchJournal.entries + [
    TimelineEntry(time: watchNow - 50, host: "desk-pc", kind: "install", title: "Codex CLI 0.174.0 → 0.175.0"),
], names: ["media-server": "Media Server", "desk-pc": "Desk PC"], calendar: watchCalendar)
test.require(
    foldedRows.contains { $0.title == "Codex CLI 0.174.0 → 0.175.0" && $0.hosts.count == 2 && $0.where_ == "Media Server, Desk PC" },
    "one release installed on several computers is one row naming them"
)
test.require(
    TimelineWording.digest(watchJournal.entries, since: watchNow - 86_400, names: ["media-server": "Media Server"])
        == ["1 new problem on Media Server", "1 crash on Media Server", "2 updates installed", "Media Server restarted"]
        && TimelineWording.digest([], since: 0, names: [:]).isEmpty
        && TimelineWording.dayLabel(JobWording.formatted(watchNow, "yyyy-MM-dd", watchCalendar), now: watchNow, calendar: watchCalendar) == "Today",
    "while you were away says what happened in a few phrases, and nothing when nothing did"
)

let companion = CompanionSoftware.parse(feed: [
    "generatedAt": "2026-12-09T08:17:51Z", "automaticUpdates": true,
    "observer": ["id": "linux-laptop", "name": "Linux Laptop"],
    "software": ["headline": "Everything published is installed", "tone": "ok",
                 "counts": ["current": 76, "ready": 0, "stuck": 0, "waiting": 5],
                 "waiting": [["name": "Tailscale", "latest": "1.106.4", "detail": "this computer's packages still offer 1.104.7",
                              "hosts": ["Desk PC"], "installed": ["1.104.7"]]],
                 "recent": [["at": "2026-12-09T02:07:07Z", "title": "Codex CLI 0.174.0 → 0.175.0", "hosts": ["Mac mini"]]]],
    "hosts": [["id": "mac-mini", "name": "Mac mini", "status": "online", "applications": [
        ["kind": "cli", "name": "Codex CLI", "installed": "0.175.0", "latest": "0.175.0", "tone": "current", "detail": "Up to date"],
    ]]],
])
test.require(
    companion?.source == "Linux Laptop" && companion?.automaticUpdates == true && companion?.waiting.first?.name == "Tailscale"
        && companion?.hosts.first?.cells["cli"]?.tone == "current" && companion?.shownColumns.map(\.kind) == ["cli"]
        && companion?.summary == "5 waiting" && companion?.recent.count == 1,
    "the Software page is read from the Fleetlight that runs updates"
)
do {
    // Fleetlight for Linux 0.17 gives every computer its release and system update, Macs included.
    let feed = CompanionSoftware.parse(feed: [
        "generatedAt": "2026-12-21T14:35:00Z",
        "software": ["headline": "1 update on the way", "counts": ["ready": 1]],
        "hosts": [
            ["id": "mac-mini", "name": "Mac mini", "status": "online", "operatingSystem": "macOS 27.3",
             "systemUpdate": ["release": "macOS 27.3", "state": "available", "automatic": true, "installer": "macOS", "count": 1,
                              "newRelease": "macOS 27.3.1", "items": ["macOS Tahoe 27.3.1"], "restartRequired": true,
                              "summary": "macOS 27.3.1 · macOS installs it", "checkedAt": "2026-12-21T14:33:50Z"]],
            ["id": "desk-pc", "name": "Desk PC", "status": "online", "operatingSystem": "Omarchy 4.6.1",
             "systemUpdate": ["release": "Omarchy 4.6.1", "state": "available", "count": 3, "automatic": false, "summary": "3 updates ready"]],
            ["id": "file-server", "name": "File Server", "status": "online", "operatingSystem": "Linux Mint 22.3",
             "systemUpdate": ["state": "sideways", "summary": "?"]],
        ],
    ])!
    let staged = MacUpdateStage(boot: UUID(), source: "27.3", label: "macOS 27.3.1-26C91", phase: .restart)
    let updated = feed.separatingMacUpdates(["mac-mini": staged])
    test.require(updated.hosts[0].system?.state == "restart" && updated.hosts[0].system?.restartRequired == true &&
                 updated.counts["ready"] == 0 && updated.hosts[1] == feed.hosts[1],
                 "the Mac receipt replaces only that Mac’s older companion status")
    let mac = feed.hosts[0].system
    test.require(feed.hosts[0].release == "macOS 27.3" && mac?.tone == "ready" && mac?.cellText == "macOS 27.3.1"
                 && mac?.items == ["macOS Tahoe 27.3.1"] && mac?.restartRequired == true && mac?.needsInstall == true
                 && mac?.checkedAt == AgentQuotaParser.date(fromISO: "2026-12-21T14:33:50Z"),
                 "a Mac's own Software Update reading arrives with the Linux feed")
    test.require(feed.hosts[1].system?.tone == "stuck" && feed.hosts[1].system?.cellText == "3 updates"
                 && feed.hosts[2].system == nil && feed.hosts[2].release == "Linux Mint 22.3",
                 "an update nothing installs reads as stuck, and an unknown state is not shown")
    test.require(SystemUpdateInfo.parse(["state": "current"])?.summary == "Up to date"
                 && SystemUpdateInfo.parse(["state": "restart"])?.cellText == "Restart"
                 && SystemUpdateInfo.parse(["state": "blocked"])?.tone == "stuck",
                 "every system update state has words and a tone")
    let own = SystemUpdateInfo.mac(release: "macOS 27.3", status: .available(["macOS Tahoe 27.3.1-26C70"]), checkedAt: nil)
    test.require(own?.state == "available" && own?.automatic == nil && own?.tone == "stuck" && own?.count == 1
                 && SystemUpdateInfo.mac(release: nil, status: .checking, checkedAt: nil) == nil
                 && SystemUpdateInfo.mac(release: "macOS 27.3", status: .current, checkedAt: nil)?.cellText == "Current",
                 "this Mac's own Software Update reading becomes a system update")
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let host = MobileFeedHost(id: "mac-mini", name: "Mac mini", platform: "Darwin", state: "online", status: "online", detail: "",
                              operatingSystem: "macOS 27.3", systemUpdate: mac)
    let encoded = (try? JSONSerialization.jsonObject(with: encoder.encode(host))) as? [String: Any]
    let republished = SystemUpdateInfo.parse(encoded?["systemUpdate"])
    test.require(encoded?["platform"] as? String == "Darwin" && encoded?["operatingSystem"] as? String == "macOS 27.3"
                 && republished == mac, "the phone feed carries the release and the system update unchanged")
}
do {
    // The updater republishes the same inventory while a different download is running.
    func pendingSoftware(status: String = "attention", secondName: String = "Desk PC") -> CompanionSoftware {
        let claude = ["kind": "claude", "name": "Claude CLI", "installed": "2.1.348", "latest": "2.1.351",
                      "tone": "stuck", "method": "mise"]
        let openCode = ["kind": "opencode", "name": "OpenCode", "installed": "2.5.1", "latest": "2.6.0", "tone": "ready"]
        return CompanionSoftware.parse(feed: [
            "generatedAt": "2026-12-17T09:17:20Z", "automaticUpdates": true,
            "software": ["headline": "1 update is not happening", "tone": "attention",
                         "counts": ["stuck": 1, "ready": 2, "current": 75],
                         "stuck": [["name": "Claude CLI", "latest": "2.1.351", "hosts": ["Laptop"], "installed": ["2.1.348"]]],
                         "ready": [["name": "OpenCode", "latest": "2.6.0", "hosts": ["Laptop", secondName],
                                    "installed": ["2.5.1", "2.5.0"]]]],
            "hosts": [
                ["id": "linux-laptop", "name": "Laptop", "status": status, "checkedAt": "2026-12-17T09:16:24Z",
                 "applications": [claude, openCode]],
                ["id": "desk-pc", "name": secondName, "status": "online",
                 "applications": [openCode.merging(["installed": "2.5.0"]) { _, new in new }]],
            ],
        ])!
    }
    let feed = pendingSoftware()
    let now = feed.generatedAt! + 300
    var reading = FleetWatchReading(hostID: "linux-laptop", checkedAt: feed.generatedAt! - 10, versions: ["claude": "2.1.351"])
    let verified = feed.reconciling(with: [reading.hostID: reading], now: now)
    let cell = verified.hosts.first?.cells["claude"]
    test.require(cell?.tone == "current" && cell?.installed == "2.1.351" && cell?.method == "mise"
                 && verified.stuck.isEmpty && verified.counts == ["stuck": 0, "ready": 2, "current": 76]
                 && !verified.attention && verified.headline.isEmpty && verified.summary == "2 on the way"
                 && verified.ready == feed.ready && verified.generatedAt == feed.generatedAt,
                 "a newer host check clears the old warning, badge and headline without changing unrelated updates")
    for rejected in [
        FleetWatchReading(hostID: reading.hostID, checkedAt: feed.hosts[0].checkedAt!, versions: reading.versions),
        FleetWatchReading(hostID: reading.hostID, checkedAt: now + 1, versions: reading.versions),
        FleetWatchReading(hostID: "other", checkedAt: now, versions: reading.versions),
        FleetWatchReading(hostID: reading.hostID, checkedAt: now, versions: ["claude": "2.1.350"]),
        FleetWatchReading(hostID: reading.hostID, checkedAt: now, versions: ["cli": "2.1.351"]),
    ] {
        test.require(feed.reconciling(with: [reading.hostID: rejected], now: now) == feed,
                     "unconfirmed versions and invalid observations cannot dismiss a software warning")
    }
    for ambiguous in [pendingSoftware(status: "offline"), pendingSoftware(secondName: "Laptop")] {
        test.require(ambiguous.reconciling(with: [reading.hostID: reading], now: now) == ambiguous,
                     "offline or ambiguous host groups are preserved")
    }
    reading.versions["opencode"] = "2.6.0"
    let partial = feed.reconciling(with: [reading.hostID: reading], now: now)
    test.require(partial.ready.first?.hosts == ["Desk PC"] && partial.ready.first?.installed == ["2.5.0"]
                 && partial.summary == "1 on the way", "a shared update group retains only the outstanding computers and versions")
    var dell = FleetWatchReading(hostID: "desk-pc", checkedAt: feed.generatedAt!, versions: ["opencode": "2.6.0"])
    test.require(partial.reconciling(with: [dell.hostID: dell], now: now) == partial,
                 "a missing host timestamp falls back to the feed time")
    dell.checkedAt = now
    let complete = partial.reconciling(with: [dell.hostID: dell, reading.hostID: reading], now: now)
    test.require(complete.counts["current"] == 78 && complete.ready.isEmpty && complete.summary == "All up to date",
                 "confirmed versions count once and the last pending group disappears")
}
let companionNow = AgentQuotaParser.date(fromISO: "2026-12-09T13:50:00Z")!
let companionFeed: [String: Any] = [
    "generatedAt": "2026-12-09T13:49:30Z",
    "observer": ["id": "linux-laptop", "name": "Linux Laptop"],
    "linuxUpdates": [
        ["hostId": "backup-server", "state": "updateAvailable", "detail": "3 package updates", "packageManager": "apt",
         "availableCount": 3, "snapCount": 0, "flatpakCount": 0, "restartRequired": false,
         "packages": ["thunderbird", "thunderbird-locale-en", "thunderbird-locale-en-us"], "checkedAt": "2026-12-09T13:40:39Z"],
        ["hostId": "desk-pc", "state": "current", "detail": "0 package updates", "packageManager": "omarchy",
         "availableCount": 0, "restartRequired": true, "checkedAt": "2026-12-09T13:40:23Z"],
        ["hostId": "office-pc", "state": "unknown", "detail": "Another package operation is running",
         "packageManager": "apt", "availableCount": 0, "checkedAt": "2026-12-09T13:40:36Z"],
        ["hostId": "media-server", "state": "current", "availableCount": 0, "checkedAt": "2026-12-09T10:00:00Z"],
    ],
    "hosts": [
        ["id": "backup-server", "codexDesktopAppPlatform": "linux", "codexDesktopAppProvider": "linux-apt",
         "codexDesktopAppState": "current", "codexDesktopAppVersion": "26.1204.51411",
         "codexDesktopAppAvailableVersion": "26.1204.51411", "codexDesktopAppCheckedAt": "2026-12-09T13:40:28Z"],
        ["id": "mac-mini", "codexDesktopAppPlatform": "macos", "codexDesktopAppProvider": "macos-appcast",
         "codexDesktopAppState": "current", "codexDesktopAppCheckedAt": "2026-12-09T13:40:19Z"],
    ],
]
let companionLinux = CompanionLinuxStatus.parse(feed: companionFeed)
do {
    let reading = companionLinux?.packageSnapshot(for: "desk-pc", previous: nil, now: companionNow)
    test.require(reading?.state == .current && reading?.rebootRequired == true
                 && reading?.restartCheckedAt == AgentQuotaParser.date(fromISO: "2026-12-09T13:40:23Z"),
                 "current Omarchy packages can still need a restart")
    let afterBoot = LinuxUpdateSnapshot(state: .current, rebootRequired: false, restartCheckedAt: companionNow)
    let replay = companionLinux?.packageSnapshot(for: "desk-pc", previous: afterBoot, now: companionNow)
    test.require(replay?.rebootRequired == false && replay?.restartCheckedAt == companionNow,
                 "an older Linux check cannot restore a restart cleared on this Mac")
    let aged = companionLinux?.packageSnapshot(for: "desk-pc", previous: nil, now: companionNow.addingTimeInterval(12 * 60))
    test.require(aged?.state == .current && aged?.rebootRequired == false && aged?.restartCheckedAt == nil,
                 "a stale restart reading cannot trigger a warning while the package list is still usable")
}
let macKnows = LinuxUpdateSnapshot(state: .current, distribution: "Linux Mint 22.3", kernelVersion: "6.8.0-155-generic",
                                   packageManager: "apt", rebootRequired: true,
                                   checkedAt: AgentQuotaParser.date(fromISO: "2026-12-09T13:11:07Z"), detail: "System packages are current")
let backupPackages = companionLinux?.packageSnapshot(for: "backup-server", previous: macKnows, now: companionNow)
test.require(
    backupPackages?.state == .updateAvailable && backupPackages?.packageUpdateCount == 3
        && backupPackages?.availablePackages.map(\.name) == ["thunderbird", "thunderbird-locale-en", "thunderbird-locale-en-us"]
        && backupPackages?.detail == "3 updates available · Linux Laptop's Fleetlight installs them"
        && backupPackages?.distribution == "Linux Mint 22.3" && backupPackages?.rebootRequired == true
        && backupPackages?.checkedAt == AgentQuotaParser.date(fromISO: "2026-12-09T13:40:39Z"),
    "a Linux computer's packages are read from the Fleetlight that checks and installs them, keeping what only the Mac reads"
)
test.require(
    companionLinux?.packageSnapshot(for: "desk-pc", previous: nil, now: companionNow)?.detail
        == "System packages are current · checked by Linux Laptop's Fleetlight"
        && companionLinux?.packageSnapshot(for: "desk-pc", previous: nil, now: companionNow)?.packageManager == "pacman",
    "a current reading names who checked it"
)
test.require(
    companionLinux?.packageSnapshot(for: "office-pc", previous: nil, now: companionNow) == nil
        && companionLinux?.packageSnapshot(for: "media-server", previous: nil, now: companionNow) == nil
        && companionLinux?.packageSnapshot(for: "spare-pc", previous: nil, now: companionNow) == nil,
    "a failed, stale or missing reading leaves the computer to the Mac's own check"
)
test.require(
    companionLinux?.packageSnapshot(for: "desk-pc", previous: nil, now: companionNow.addingTimeInterval(25 * 60)) == nil
        && companionLinux?.desktopOutcome(for: "backup-server", now: companionNow.addingTimeInterval(25 * 60)) == nil,
    "a feed that stopped being published stands in for nothing"
)
let backupDesktop = companionLinux?.desktopOutcome(for: "backup-server", now: companionNow)
test.require(
    backupDesktop?.status == .current && backupDesktop?.provider == .linuxAPT && backupDesktop?.platform == .linux
        && backupDesktop?.availableVersion == "26.1204.51411"
        && companionLinux?.desktopOutcome(for: "mac-mini", now: companionNow) == nil,
    "the ChatGPT repository check of a Linux computer is read from that Fleetlight too, a Mac's never"
)
test.require(CompanionLinuxStatus.parse(feed: ["generatedAt": "2026-12-09T13:49:30Z"]) == nil,
             "a feed without Linux readings gives none")

test.require(
    SharedProbeSource.text.contains("def scheduled_jobs(") && SharedProbeSource.text.contains("FLEETLIGHT_V1=")
        && SharedProbeSource.sha256.count == 64,
    "the Linux app's probe is embedded whole"
)


// MARK: Alerts that wait (5.9)
do {
    let start = Date(timeIntervalSince1970: 1_798_000_000)
    let stall = [AlertProblem(key: "service:docker", line: "Docker: Stopped")]
    var hold = AlertHoldTracker(holdSeconds: 300)
    let first = hold.observe(hostID: "pop", problems: stall, now: start)
    test.require(first.settling.isEmpty && first.newlyConfirmed.isEmpty && first.confirmed.count == 1,
                 "what the first check finds is not new: it alerts without a notification")
    var later = AlertHoldTracker(holdSeconds: 300)
    _ = later.observe(hostID: "pop", problems: [], now: start)
    let seen = later.observe(hostID: "pop", problems: stall, now: start.addingTimeInterval(60))
    test.require(seen.settling.map(\.key) == ["service:docker"] && seen.newlyConfirmed.isEmpty
                 && later.settlingKeys(hostID: "pop") == ["service:docker"],
                 "a new problem settles before it alerts")
    let still = later.observe(hostID: "pop", problems: stall, now: start.addingTimeInterval(300))
    test.require(still.newlyConfirmed.isEmpty && still.settling.count == 1, "four minutes is still inside a five-minute delay")
    let alerting = later.observe(hostID: "pop", problems: stall, now: start.addingTimeInterval(360))
    test.require(alerting.newlyConfirmed.map(\.key) == ["service:docker"] && alerting.settling.isEmpty,
                 "the problem alerts once it has lasted the delay")
    let recovered = later.observe(hostID: "pop", problems: [], now: start.addingTimeInterval(420))
    test.require(recovered.clearedConfirmed.map(\.key) == ["service:docker"] && recovered.brief.isEmpty,
                 "a problem that alerted recovers with a notification")

    var blip = AlertHoldTracker(holdSeconds: 300)
    _ = blip.observe(hostID: "air", problems: [], now: start)
    let away = blip.observe(hostID: "air", problems: [AlertProblem(key: AlertProblem.unreachableKey, line: "SSH connection unavailable")],
                            now: start.addingTimeInterval(60), partial: true)
    test.require(away.settling.first?.key == AlertProblem.unreachableKey && away.newlyConfirmed.isEmpty,
                 "an unreachable machine is retried before it alerts")
    let back = blip.observe(hostID: "air", problems: [], now: start.addingTimeInterval(130))
    test.require(back.brief.count == 1 && back.brief[0].title == "Briefly unreachable"
                 && back.brief[0].detail == "Back after 1 min, before it alerted" && back.clearedConfirmed.isEmpty,
                 "back within the delay is a quiet brief entry")

    var carried = AlertHoldTracker(holdSeconds: 60)
    _ = carried.observe(hostID: "mini", problems: [AlertProblem(key: AlertProblem.diskKey, line: "Root disk is 95% used")], now: start)
    let gone = carried.observe(hostID: "mini", problems: [AlertProblem(key: AlertProblem.unreachableKey, line: "Timed out")],
                               now: start.addingTimeInterval(60), partial: true)
    test.require(gone.clearedConfirmed.isEmpty && gone.brief.isEmpty, "while unreachable, earlier problems are neither gone nor new")

    var immediate = AlertHoldTracker(holdSeconds: 0)
    _ = immediate.observe(hostID: "x", problems: [], now: start)
    test.require(immediate.observe(hostID: "x", problems: stall, now: start.addingTimeInterval(60)).newlyConfirmed.count == 1,
                 "with no delay a problem alerts at once")

    test.require(AlertHoldSetting.normalized(nil) == 300 && AlertHoldSetting.normalized(61) == 300 && AlertHoldSetting.normalized(0) == 0
                 && AlertHoldSetting.label(60) == "1 minute" && AlertHoldSetting.label(600) == "10 minutes",
                 "the delay setting and its labels")
    test.require(AlertHoldWording.duration(30) == "under a minute" && AlertHoldWording.duration(3900) == "1 h 5 min"
                 && AlertHoldWording.sentence(holdSeconds: 300) == "Fleetlight alerts once a problem lasts 5 min."
                 && AlertHoldWording.sentence(holdSeconds: 0) == nil,
                 "the delay in words, as Linux says it")
    let utc = TimeZone(identifier: "UTC")!
    test.require(AlertHoldWording.retrying(since: Date(timeIntervalSince1970: 1_798_000_000), timeZone: utc) == "Retrying connection · since 04:26",
                 "retrying line: \(AlertHoldWording.retrying(since: Date(timeIntervalSince1970: 1_798_000_000), timeZone: utc))")
    test.require(AlertHoldWording.watching([HeldProblem(key: "disk", line: "Root disk is 91% used", since: start),
                                            HeldProblem(key: "service:ssh", line: "SSH: Stopped", since: start.addingTimeInterval(30))],
                                           now: start.addingTimeInterval(130)) == "Watching: Root disk is 91% used · for 2 min · 1 more",
                 "watching line")
    test.require(AlertProblem.problems(for: HostSnapshot(state: .online, diskPercent: 92, services: [stoppedDocker])).map(\.key)
                 == ["disk", "service:docker"], "alerts watch the disk and each service needing attention")

    let held = FleetAttentionAnalyzer.summarize(
        hosts: [attentionOffline, attentionService],
        snapshots: [attentionOffline.id: HostSnapshot(state: .unreachable),
                    attentionService.id: HostSnapshot(state: .online, services: [stoppedDocker])],
        thresholds: .default,
        settling: [attentionOffline.id: [AlertProblem.unreachableKey], attentionService.id: ["service:docker"]]
    )
    test.require(held.uniqueAttentionCount == 0 && held.compactDescription == nil,
                 "problems still inside the delay leave the menu-bar dots alone")

    let feed = MobileFeedDocument(
        observer: MobileFeedObserver(id: "test", name: "Test", appVersion: "5.9.0"),
        summary: MobileFeedSummary(total: 1, online: 1, offline: 0, accessIssues: 0, slowConnections: 0, alerts: 0, updatesAvailable: 0, restartRequired: 0),
        hosts: [MobileFeedHost(id: "a", name: "A", platform: "Linux", state: "online", status: "online", detail: "",
                               checkedAt: start, issueTypes: [],
                               settling: [MobileFeedSettling(title: "Docker: Stopped", since: start)],
                               reachability: MobileFeedReachability(since: start, detail: "SSH connection unavailable"))],
        alertHoldSeconds: 300
    )
    let encoded = String(decoding: try MobileFeedCodec.encode(feed), as: UTF8.self)
    test.require(encoded.contains(#""alertHoldSeconds":300"#) && encoded.contains(#""settling":[{"since":"#)
                 && encoded.contains(#""reachability":{"detail":"SSH connection unavailable","since":"#) && encoded.contains(#""state":"retrying""#),
                 "the phone feed carries the delay, settling problems and reachability as Linux sends them")

    let briefEntries = [
        TimelineEntry(time: 1_798_000_000, host: "pop", kind: "brief", title: "Docker: Stopped 3 times", detail: "Cleared after 2 min, before it alerted"),
        TimelineEntry(time: 1_798_000_600, host: "pop", kind: "brief", title: "Docker: Stopped 4 times", detail: "Cleared within a minute, before it alerted"),
    ]
    let briefRows = TimelineWording.fold(briefEntries, names: ["pop": "Pop"], calendar: Calendar(identifier: .gregorian))
    test.require(briefRows.count == 1 && TimelineWording.briefText(briefRows[0]).detail == "2 times, each cleared before it alerted"
                 && TimelineWording.matching(briefEntries, filter: "problem").count == 2,
                 "brief entries fold per problem and day and sit under Problems")
    test.require(IncidentKind.brief.rawValue == "brief" && IncidentKind.brief.displayName == "Cleared before alerting",
                 "brief incidents reach the phone as kind brief")
}

print("Fleetlight self-test: \(test.count) checks passed")
