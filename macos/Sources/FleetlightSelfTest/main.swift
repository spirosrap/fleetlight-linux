import Darwin
import Foundation
import FleetlightCore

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
test.require(FleetlightVersion.displayLabel(version: "1.32", build: "36") == "v1.32 (36)", "app version labels should show both release and build")
test.require(FleetlightVersion.displayLabel(version: "1.32", build: nil) == "v1.32", "app version labels should support a missing build")
test.require(FleetlightVersion.displayLabel(version: nil, build: "36") == "Build 36", "app version labels should support a build-only bundle")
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
test.require(FleetObserver.displayName(localizedName: " studio ", hostname: "provider.example.net") == "studio", "observer identity should prefer the localized Mac name")
test.require(FleetObserver.displayName(localizedName: nil, hostname: "workstation.example.net") == "workstation", "observer identity should shorten DNS hostnames")
test.require(FleetObserver.displayName(localizedName: " ", hostname: nil) == "This Mac", "observer identity should provide a safe fallback")
let route = SSHRoute(alias: "example-via-relay", displayName: "Via Relay")
let verified = CommandResult(
    exitCode: 0,
    stdout: """
    FLEETLIGHT_OK
    OS=Linux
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
    observerName: "studio",
    appVersion: "v1.17 (21)"
)
test.require(report.contains("Observer: studio · Fleetlight v1.17 (21)"), "reports should identify their observer and Fleetlight build")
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

let command = RemoteCommandBuilder.build(services: [.tailscale, .plex, .samba])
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
test.require(command.contains("SERVICE=samba"), "remote command should include Samba")
test.require(!command.contains("SERVICE=docker"), "remote command should exclude unconfigured services")
test.require(command.range(of: "SERVICE=tailscale")!.lowerBound < command.range(of: "os=$(uname -s)")!.lowerBound, "service checks should launch before slower platform facts")
test.require(command.hasSuffix("wait"), "remote command should wait for all concurrent fact and service checks")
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
test.require(CodexReleaseChecker.latestVersion(fromRegistryJSON: #"{"version":"v0.145.0"}"#) == "0.145.0", "published Codex versions should normalize an optional v prefix")
test.require(CodexReleaseChecker.latestVersion(fromRegistryJSON: #"{"version":"invalid"}"#) == nil, "invalid registry versions should be rejected")
test.require(CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.144.2", latestVersion: "0.144.3"), "older Codex installations should show an available update")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.144.3", latestVersion: "0.144.3"), "the published Codex version should be reported as current")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.145.0-alpha.1", latestVersion: "0.144.3"), "newer prerelease installations should not be offered a downgrade")
test.require(CodexReleaseChecker.isUpdateAvailable(installedVersion: "0.145.0-alpha.1", latestVersion: "0.145.0"), "a stable release should supersede the matching prerelease")
test.require(!CodexReleaseChecker.isUpdateAvailable(installedVersion: "Not installed", latestVersion: "0.144.3"), "non-version installation states should not produce false update badges")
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
let recoveredLinuxCheckCommand = LinuxUpdateCheckCommandBuilder.build(refreshMetadata: false)
test.require(recoveredLinuxCheckCommand.contains("refresh_metadata=0"), "recovered machines should use a lightweight cached-metadata recheck")
test.require(recoveredLinuxCheckCommand.contains("if [ \"$refresh_metadata\" -eq 0 ]"), "lightweight recovery checks should not require package-manager privileges")
let normalizedRecoveredLinuxCheckCommand = recoveredLinuxCheckCommand.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
test.require(normalizedRecoveredLinuxCheckCommand.contains("if [ \"$refresh_metadata\" -eq 1 ]; then if ! run_privileged dpkg --audit"), "dpkg audits should run only during privileged full package checks")

let linuxUpdateCommand = LinuxUpdateCommandBuilder.build()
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
test.require(
    LinuxUpdateCheckRetryPolicy.maximumRetryCount == 1
        && LinuxUpdateCheckRetryPolicy.shouldRetry(state: .offline, completedRetryCount: 0)
        && LinuxUpdateCheckRetryPolicy.shouldRetry(state: .failed, completedRetryCount: 0)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .offline, completedRetryCount: 1)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .current, completedRetryCount: 0)
        && !LinuxUpdateCheckRetryPolicy.shouldRetry(state: .updateAvailable, completedRetryCount: 0),
    "full Linux package checks should retry only one transient failed or offline result"
)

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
    appVersion: "v1.32 (36)",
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
test.require(observerDiagnostic.statusTitle == "Reporting" && observerDiagnostic.appVersion == "v1.32 (36)", "observer details should expose the reporting Fleetlight version")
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
    appVersion: "v1.31 (35)",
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
let splitStaleObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(20),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 5,
    staleVerificationCount: 1,
    unverifiedCount: 0
)
let splitUnverifiedObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(25),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 5,
    staleVerificationCount: 0,
    unverifiedCount: 1
)
let splitCoverageOutcomes = [
    "first": ObserverStatusFetchOutcome(state: .available, snapshot: splitStaleObserver, detail: "Available"),
    "second": ObserverStatusFetchOutcome(state: .available, snapshot: splitUnverifiedObserver, detail: "Available"),
]
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: splitCoverageOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 240,
    "observers should use the healthy cache interval when only stale versus unverified classification differs"
)
let splitCoverageConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: splitCoverageOutcomes,
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(
    splitCoverageConsistency.state == .consistent
        && splitCoverageConsistency.detail.contains("5 of 6 restart checks recent")
        && splitCoverageConsistency.detail.contains("0 restart required"),
    "equivalent recent coverage should agree while truthfully describing the non-recent check"
)
let lowerRecentCoverageObserver = ObserverStatusSnapshot(
    generatedAt: observerGeneratedAt.addingTimeInterval(25),
    appVersion: observerStatus.appVersion,
    linuxHostCount: 6,
    restartRequiredCount: 0,
    recentVerificationCount: 4,
    staleVerificationCount: 1,
    unverifiedCount: 1
)
let recentCoverageDisagreementOutcomes = [
    "first": splitCoverageOutcomes["first"]!,
    "second": ObserverStatusFetchOutcome(state: .available, snapshot: lowerRecentCoverageObserver, detail: "Available"),
]
test.require(
    ObserverStatusRefreshPolicy.remoteCacheInterval(
        expectedCount: 2,
        outcomes: recentCoverageDisagreementOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ) == 45,
    "a genuine recent-verification coverage difference should use the recovery cache interval"
)
test.require(
    ObserverConsistencyAnalyzer.summarize(
        expectedObserverIDs: ["first", "second"],
        outcomes: recentCoverageDisagreementOutcomes,
        now: observerGeneratedAt.addingTimeInterval(30),
        freshnessInterval: 300
    ).state == .disagreement,
    "a genuine recent-verification coverage difference should remain a disagreement"
)
let observerConsistency = ObserverConsistencyAnalyzer.summarize(
    expectedObserverIDs: ["first", "second"],
    outcomes: observerOutcomes,
    now: observerGeneratedAt.addingTimeInterval(30),
    freshnessInterval: 300
)
test.require(observerConsistency.state == .consistent && observerConsistency.detail.contains("2 observers agree"), "fresh matching observers should report agreement")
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

let defaultHost = FleetHost.defaults.first!
test.require(FleetHost.defaults.count == 1, "the public default fleet should contain only this Mac")
test.require(defaultHost.id == "local" && defaultHost.isLocal, "the public default should not contain a private SSH target")
test.require(defaultHost.services.isEmpty, "the public default should not reveal configured services")
test.require(defaultHost.supportsCodexDesktopApp, "the safe local default should expose Codex desktop app updates")

let portableHosts = [
    FleetHost(
        id: "workstation",
        displayName: "This Mac",
        systemImage: "laptopcomputer",
        isLocal: true,
        routes: [SSHRoute(alias: "local", displayName: "Local process")]
    ),
    FleetHost(
        id: "studio",
        displayName: "Studio",
        systemImage: "desktopcomputer",
        routes: [SSHRoute(alias: "studio", displayName: "Direct")]
    ),
]
let studioResolvedHosts = FleetHost.resolvingLocalHost(in: portableHosts, hostname: "STUDIO.example.net")
let resolvedStudio = studioResolvedHosts.first(where: { $0.id == "studio" })!
let resolvedWorkstation = studioResolvedHosts.first(where: { $0.id == "workstation" })!
test.require(studioResolvedHosts.filter(\.isLocal).map(\.id) == ["studio"], "the running Mac should become the only local host")
test.require(resolvedStudio.displayName == "This Mac" && resolvedStudio.routes.first?.alias == "local", "the running Mac should use the local process route")
test.require(resolvedWorkstation.displayName == "Workstation" && resolvedWorkstation.routes.first?.alias == "workstation", "the previous local Mac should become a named SSH host")
test.require(FleetHost.resolvingLocalHost(in: portableHosts, hostname: "unknown") == portableHosts, "an unknown hostname should preserve the configured local host")
test.require(
    FleetHost.resolvingLocalHost(in: portableHosts, hostnames: ["customer.example.net", "studio"]).first(where: { $0.id == "studio" })!.isLocal,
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
test.require(remoteProbeCommand.contains("RESTART_REQUIRED=required"), "the primary probe should check Linux restart state")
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

let thisMac = FleetHost.defaults.first(where: { $0.id == "local" })!
test.require(thisMac.isLocal, "This Mac should use a local probe")
test.require(thisMac.routes.first?.alias == "local", "This Mac should not SSH into itself")
test.require(FleetConfiguration.default.validationErrors.isEmpty, "the default public fleet configuration should validate")

let configuredServer = FleetHost(
    id: "example-server",
    displayName: "Example Server",
    systemImage: "server.rack",
    wakeMACAddress: "00:11:22:33:44:55",
    supportsLinuxUpdates: true,
    services: [.tailscale, .docker],
    routes: [SSHRoute(alias: "example-server", displayName: "Direct")]
)
let publicConfiguration = FleetConfiguration(hosts: [thisMac, configuredServer])
test.require(publicConfiguration.validationErrors.isEmpty, "a generic public fleet configuration should validate")
test.require(configuredServer.canWake, "a configured MAC address should enable Wake-on-LAN")
test.require(!configuredServer.supportsCodexDesktopApp, "remote hosts should opt in to Codex desktop app updates")
test.require(configuredServer.supportsLinuxUpdates, "configured Linux hosts should opt in to system updates")
let configurationRoundTrip = try decoder.decode(FleetConfiguration.self, from: encoder.encode(publicConfiguration))
test.require(configurationRoundTrip == publicConfiguration, "fleet configuration should round-trip through JSON")
let configurationJSON = String(decoding: try encoder.encode(publicConfiguration), as: UTF8.self)
test.require(configurationJSON.contains(#""fleetlightObserver":true"#), "public configuration should use the documented observer key")
let configuredLinuxDesktop = FleetHost(
    id: "linux-desktop",
    displayName: "Linux Desktop",
    systemImage: "desktopcomputer",
    supportsCodexDesktopApp: true,
    supportsLinuxUpdates: true
)
let configuredLinuxDesktopRoundTrip = try decoder.decode(FleetHost.self, from: encoder.encode(configuredLinuxDesktop))
test.require(
    configuredLinuxDesktopRoundTrip.codexDesktopAppPlatform == .linux
        && configuredLinuxDesktopRoundTrip.codexDesktopAppUpdateProvider == .linuxAPT,
    "public configuration should preserve an explicit Linux desktop app provider"
)
let legacyDesktopLinuxHost = try decoder.decode(
    FleetHost.self,
    from: Data(#"{"id":"legacy-desktop","displayName":"Legacy Desktop","codexDesktopApp":true,"linuxUpdates":true}"#.utf8)
)
test.require(
    legacyDesktopLinuxHost.codexDesktopAppPlatform == .linux,
    "existing public configurations should infer Linux desktop support without a new required key"
)
let legacyLinuxHost = try decoder.decode(
    FleetHost.self,
    from: Data(#"{"id":"legacy","displayName":"Legacy","systemImage":"server.rack"}"#.utf8)
)
test.require(!legacyLinuxHost.supportsLinuxUpdates, "older fleet configurations should remain compatible without the Linux update flag")
let duplicateConfiguration = FleetConfiguration(hosts: [thisMac, thisMac])
test.require(duplicateConfiguration.validationErrors.contains("Machine IDs must be unique"), "duplicate machine IDs should be rejected")
let unsafeSSHConfiguration = FleetConfiguration(hosts: [
    thisMac,
    FleetHost(
        id: "unsafe-route",
        displayName: "Unsafe Route",
        systemImage: "server.rack",
        routes: [SSHRoute(alias: "-oProxyCommand=bad", displayName: "Unsafe")]
    ),
])
test.require(unsafeSSHConfiguration.validationErrors.contains(where: { $0.contains("invalid SSH route alias") }), "option-like SSH destinations should be rejected")
let excessiveRoutesHost = FleetHost(
    id: "too-many-routes",
    displayName: "Too Many Routes",
    systemImage: "server.rack",
    routes: (0...FleetConfiguration.maximumRoutesPerHost).map {
        SSHRoute(alias: "route-\($0)", displayName: "Route \($0)")
    }
)
let excessiveRoutesConfiguration = FleetConfiguration(hosts: [thisMac, excessiveRoutesHost])
test.require(
    excessiveRoutesConfiguration.validationErrors.contains(where: { $0.contains("at most \(FleetConfiguration.maximumRoutesPerHost) SSH routes") }),
    "public configurations should reject route fan-out above the safe limit"
)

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

let sshConfig = "user operator\nhostname 192.0.2.10\nport 22\n"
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
let serviceMissingHost = FleetHost(id: "service-missing", displayName: "Missing Host", systemImage: "server.rack", services: [.tailscale])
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
    appVersion: "v1.32 (36)"
)
test.require(serviceReport.contains("Observer: Test Observer · Fleetlight v1.32 (36)"), "service reports should identify their observer and Fleetlight build")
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

let checkRequestID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
let checkRequest = MobileControlCheckRequest(requestId: checkRequestID)
let checkRequestData = try JSONEncoder().encode(checkRequest)
let checkBody = String(decoding: checkRequestData, as: UTF8.self)
let checkPOSTText = "POST /control/v1/checks HTTP/1.1\r\nHost: controller\r\nContent-Type: application/json\r\nIdempotency-Key: \(checkRequestID.uuidString)\r\nContent-Length: \(checkBody.utf8.count)\r\n\r\n\(checkBody)"
guard case let .complete(checkPOST) = MobileControlHTTPRequestParser.parse(Data(checkPOSTText.utf8)) else {
    fatalError("complete mobile update-check POST should parse")
}
test.require(
    checkPOST.path == "/control/v1/checks"
        && checkPOST.header("idempotency-key") == checkRequestID.uuidString,
    "mobile live checks should preserve the authenticated idempotency key"
)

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

let controlCheck = MobileControlCheck(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000020")!,
    requestId: checkRequestID,
    state: .running,
    phase: "checking-linux-packages",
    detail: "Checking Linux package sources",
    startedAt: mobileFeedCheckedAt
)
let controlCheckData = try controlEncoder.encode(controlCheck)
let controlCheckJSON = String(decoding: controlCheckData, as: UTF8.self)
let decodedControlCheck = try controlDecoder.decode(MobileControlCheck.self, from: controlCheckData)
test.require(
    decodedControlCheck == controlCheck
        && decodedControlCheck.schemaVersion == 1
        && decodedControlCheck.completed == 0
        && decodedControlCheck.total == 3
        && decodedControlCheck.progress?.map(\.id) == ["fleet", "linux", "publishing"]
        && controlCheckJSON.contains(#""requestId""#)
        && controlCheckJSON.contains(#""startedAt""#)
        && controlCheckJSON.contains(#""finishedAt""#) == false,
    "mobile live checks should round-trip their stable asynchronous wire fields"
)
let progressItemData = try JSONEncoder().encode(MobileControlCheckProgressPlan.initial()[0])
let progressItemObject = try JSONSerialization.jsonObject(with: progressItemData) as? [String: Any]
test.require(
    Set(progressItemObject?.keys.map { $0 } ?? []) == Set(["id", "name", "category", "state", "detail"]),
    "mobile check progress items should expose exactly the five additive wire fields"
)
test.require(
    MobileControlCheckProgressPlan.stepIDs == ["fleet", "linux", "publishing"]
        && MobileControlCheckProgressPlan.initial().map(\.id) == MobileControlCheckProgressPlan.stepIDs
        && MobileControlCheckProgressPlan.initial().map(\.name) == ["Installed versions", "Linux packages", "Publish results"]
        && MobileControlCheckProgressPlan.initial().map(\.category) == ["fleet", "linux", "publishing"]
        && MobileControlCheckProgressPlan.initial().allSatisfy { $0.state == "queued" },
    "mobile checks should use three stable ordered progress stages"
)
let unsafeProgress = [
    MobileControlCheckProgressItem(
        id: "fleet",
        name: "Private machine",
        category: "secret",
        state: "unknown",
        detail: "Contact admin@example.net at https://private.invalid/\nnow"
    ),
    MobileControlCheckProgressItem(id: "extra", name: "Extra", category: "extra", state: "running", detail: "Extra"),
]
let normalizedProgress = MobileControlCheckProgressPlan.normalized(unsafeProgress)
test.require(
    normalizedProgress.count == 3
        && normalizedProgress[0].name == "Installed versions"
        && normalizedProgress[0].category == "fleet"
        && normalizedProgress[0].state == "queued"
        && !normalizedProgress[0].detail.contains("admin@example.net")
        && !normalizedProgress[0].detail.contains("https://")
        && !normalizedProgress[0].detail.contains("\n")
        && !normalizedProgress.contains(where: { $0.id == "extra" }),
    "mobile check progress should be canonical, bounded, and privacy-sanitized"
)
let completedFleetProgress = MobileControlCheckProgressPlan.updating(
    MobileControlCheckProgressPlan.initial(),
    id: "fleet",
    state: .succeeded,
    detail: "Installed versions checked"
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
let legacyControlCheckData = Data(#"{"schemaVersion":1,"id":"00000000-0000-0000-0000-000000000022","requestId":"00000000-0000-0000-0000-000000000002","state":"succeeded","phase":"complete","detail":"Checked"}"#.utf8)
let legacyControlCheck = try controlDecoder.decode(MobileControlCheck.self, from: legacyControlCheckData)
test.require(
    legacyControlCheck.completed == nil && legacyControlCheck.total == nil && legacyControlCheck.progress == nil,
    "mobile check journals written before additive progress fields should still decode"
)
let futureControlCheckData = Data(#"{"schemaVersion":2,"id":"00000000-0000-0000-0000-000000000022","requestId":"00000000-0000-0000-0000-000000000002","state":"succeeded","phase":"complete","detail":"Checked"}"#.utf8)
test.require(
    (try? controlDecoder.decode(MobileControlCheck.self, from: futureControlCheckData)) == nil,
    "mobile checks should reject unsupported record schemas instead of changing their wire meaning"
)
let oversizedControlCheckData = Data(#"{"schemaVersion":1,"id":"00000000-0000-0000-0000-000000000023","requestId":"00000000-0000-0000-0000-000000000002","state":"running","phase":"fleet","detail":"Checking","completed":99,"total":99,"progress":[{"id":"fleet","name":"Wrong","category":"wrong","state":"running","detail":"Checking"},{"id":"extra","name":"Extra","category":"extra","state":"running","detail":"Extra"}]}"#.utf8)
let boundedControlCheck = try controlDecoder.decode(MobileControlCheck.self, from: oversizedControlCheckData)
test.require(
    boundedControlCheck.completed == 3
        && boundedControlCheck.total == 3
        && boundedControlCheck.progress?.count == 3
        && boundedControlCheck.progress?.map(\.id) == ["fleet", "linux", "publishing"],
    "decoded mobile check progress should be bounded to the canonical three stages"
)
let canonicalTotalCheck = MobileControlCheck(
    requestId: checkRequestID,
    completed: 99,
    total: 1,
    progress: unsafeProgress
)
test.require(
    canonicalTotalCheck.completed == 3
        && canonicalTotalCheck.total == 3
        && canonicalTotalCheck.progress?.first?.state == "queued",
    "any present mobile check total should canonicalize to the shared three-stage contract"
)
test.require(
    MobileControlCheckOutcome.state(successfulComponents: 4, failedComponents: 0) == .succeeded
        && MobileControlCheckOutcome.state(successfulComponents: 3, failedComponents: 1) == .partial
        && MobileControlCheckOutcome.state(successfulComponents: 0, failedComponents: 2) == .failed
        && MobileControlCheckOutcome.state(successfulComponents: 0, failedComponents: 0) == .failed,
    "mobile live checks should distinguish complete, partial, and failed source results"
)
let publishedFailure = MobileControlCheckCompletionPlanner.plan(
    successfulSources: 0,
    failedSources: 4,
    feedPublished: true
)
let unpublishedPartial = MobileControlCheckCompletionPlanner.plan(
    successfulSources: 4,
    failedSources: 0,
    feedPublished: false
)
let publishedPartial = MobileControlCheckCompletionPlanner.plan(
    successfulSources: 3,
    failedSources: 1,
    feedPublished: true
)
test.require(
    publishedFailure.state == .failed
        && publishedFailure.detail.contains("Failure results published")
        && unpublishedPartial.state == .partial
        && unpublishedPartial.detail.contains("couldn't be published")
        && !unpublishedPartial.detail.contains("Fresh results published")
        && publishedPartial.state == .partial
        && publishedPartial.detail == "Fresh results published · some checks couldn't complete",
    "mobile check completion should keep source success separate from truthful feed publication"
)
let refreshOwnerID = UUID(uuidString: "00000000-0000-0000-0000-000000000021")!
test.require(
    MobileControlRefreshOwnership.permits(activeCheckId: nil, requestedCheckId: nil)
        && MobileControlRefreshOwnership.permits(activeCheckId: refreshOwnerID, requestedCheckId: refreshOwnerID)
        && !MobileControlRefreshOwnership.permits(activeCheckId: refreshOwnerID, requestedCheckId: nil)
        && !MobileControlRefreshOwnership.permits(activeCheckId: nil, requestedCheckId: refreshOwnerID),
    "fleet refreshes should run only without an active check or for the owning live check"
)
let releaseURL = URL(string: "https://example.invalid/latest")!
let freshReleaseRequest = MobileControlReleaseRequestPolicy.request(
    url: releaseURL,
    accept: "application/json",
    bypassCaches: true
)
let routineReleaseRequest = MobileControlReleaseRequestPolicy.request(
    url: releaseURL,
    accept: "application/json",
    bypassCaches: false
)
test.require(
    freshReleaseRequest.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData
        && freshReleaseRequest.value(forHTTPHeaderField: "Cache-Control") == "no-cache"
        && freshReleaseRequest.value(forHTTPHeaderField: "Pragma") == "no-cache"
        && freshReleaseRequest.value(forHTTPHeaderField: "Accept") == "application/json"
        && routineReleaseRequest.cachePolicy == .useProtocolCachePolicy
        && routineReleaseRequest.value(forHTTPHeaderField: "Cache-Control") == nil,
    "explicit release checks should bypass URL caches while routine polling retains protocol caching"
)
let completedChecks = (0..<102).map { index in
    MobileControlCheck(
        requestId: UUID(),
        state: .succeeded,
        phase: "complete",
        detail: "Checked",
        startedAt: Date(timeIntervalSince1970: TimeInterval(index)),
        finishedAt: Date(timeIntervalSince1970: TimeInterval(index))
    )
}
let activeCheck = MobileControlCheck(requestId: UUID(), state: .running, phase: "publishing")
let retainedChecks = MobileControlCheckRetention.retained(completedChecks + [activeCheck])
test.require(
    retainedChecks.count == 101
        && retainedChecks.contains(where: { $0.id == activeCheck.id })
        && retainedChecks.contains(where: { $0.id == completedChecks.last?.id })
        && !retainedChecks.contains(where: { $0.id == completedChecks.first?.id }),
    "mobile check journals should retain every active check and only the latest 100 read-only results"
)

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
    restartRequired: true,
    linuxCheckedAt: mobileFeedCheckedAt,
    codexDesktopAppState: "current",
    codexDesktopAppCheckedAt: mobileDesktopAppCheckedAt
)
let restartCapabilityData = try controlEncoder.encode(restartCapability)
let decodedRestartCapability = try controlDecoder.decode(MobileControlHostCapability.self, from: restartCapabilityData)
test.require(
    decodedRestartCapability == restartCapability
        && decodedRestartCapability.restartRequired
        && decodedRestartCapability.linuxCheckedAt == mobileFeedCheckedAt
        && decodedRestartCapability.codexDesktopAppCheckedAt == mobileDesktopAppCheckedAt
        && decodedRestartCapability.codexDesktopAppState == "current"
        && decodedRestartCapability.actions.contains(.refreshHosts)
        && decodedRestartCapability.actions.contains(.restartLinux),
    "mobile capabilities should expose supported actions and restart-required state independently"
)

let controlStatus = MobileControlStatus(
    generatedAt: mobileFeedCheckedAt,
    controllerId: "example-controller",
    controllerName: "Example Controller",
    appVersion: "v1.0 (1)",
    commandAuthorityEnabled: true,
    jobJournalAvailable: true,
    pairedDeviceCount: 1,
    busy: true,
    activeJobId: nil,
    checkingUpdates: true,
    activeCheckId: controlCheck.id,
    latestCodexCliVersion: "0.145.0",
    codexCliCheckedAt: mobileFeedCheckedAt,
    codexCliCheckFailed: false,
    latestCodexMacAppVersion: "26.708.10000",
    latestCodexMacAppBuild: "5220",
    codexMacAppCheckedAt: mobileFeedCheckedAt,
    codexMacAppCheckFailed: false,
    capabilities: [restartCapability],
    recentJobs: []
)
let controlStatusJSON = String(decoding: try controlEncoder.encode(controlStatus), as: UTF8.self)
test.require(
    controlStatusJSON.contains(#""checkingUpdates":true"#)
        && controlStatusJSON.contains(#""activeCheckId""#)
        && controlStatusJSON.contains(#""latestCodexCliVersion":"0.145.0""#)
        && controlStatusJSON.contains(#""codexCliCheckedAt""#)
        && controlStatusJSON.contains(#""latestCodexMacAppVersion":"26.708.10000""#)
        && controlStatusJSON.contains(#""codexMacAppCheckedAt""#)
        && controlStatusJSON.contains(#""linuxCheckedAt""#)
        && controlStatusJSON.contains(#""codexDesktopAppCheckedAt""#),
    "mobile status should expose live-check activity, latest releases, and per-Linux-host freshness"
)
let legacyControlCapabilityData = Data(#"{"hostId":"legacy","hostName":"Legacy","state":"online","actions":[],"codexCliUpdateAvailable":false,"codexMacAppUpdateAvailable":false,"linuxUpdateAvailable":false,"restartRequired":false}"#.utf8)
let legacyControlCapability = try controlDecoder.decode(MobileControlHostCapability.self, from: legacyControlCapabilityData)
test.require(legacyControlCapability.codexDesktopAppCheckedAt == nil && legacyControlCapability.codexDesktopAppState == nil, "older mobile control capabilities should decode without desktop release metadata")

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

print("Fleetlight self-test: \(test.count) checks passed")
