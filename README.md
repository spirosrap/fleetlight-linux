# Fleetlight for Android

Fleetlight is a fast Android companion for the Fleetlight macOS fleet monitor. It shows current machine health, simultaneous issue types, update status, incidents, and recent metrics. An explicitly paired controller can also initiate allowlisted Codex CLI, ChatGPT Desktop App, and Linux OS update jobs or restart an eligible Linux machine without placing SSH keys or administrative credentials on the phone. Desktop-app status and updates cover both macOS and Linux machines.

This repository is the sanitized public edition. It contains no fleet names, addresses, endpoint defaults, tailnet details, device identifiers, or private credentials.

## Screenshots

Check fleet health, compare response times and inspect a single reading on the Trends chart. These screenshots use a fictional fleet.

<p align="center">
  <a href="docs/screenshots/fleet.png"><img src="docs/screenshots/fleet.png" width="32%" alt="Fleet overview showing four computers online, agent quotas and a failed backup on Home Server"></a>
  <a href="docs/screenshots/compare.png"><img src="docs/screenshots/compare.png" width="32%" alt="Three remote computers ranked by ping time in the Insights tab"></a>
  <a href="docs/screenshots/trends.png"><img src="docs/screenshots/trends.png" width="32%" alt="Six hours of ping and jitter on Home Server with one check selected"></a>
</p>

## Highlights

- **Backups** (1.22). Open a computer to see its provider restore point, independent copies and archives. Each card shows when the data was saved, when verification succeeded and when a later check failed. Expand it for the schedule and failure details. Works with [configured backup checks](https://github.com/spirosrap/fleetlight-linux#backup-checks) on Linux 0.20 or Mac 5.11. Older observers keep their usual scheduled jobs list.

- **Alerts that wait** (1.21). Most problems clear by themselves within a minute or two, so a newer observer waits before it alerts (5 minutes unless you pick another time in Fleetlight on that computer). Until then a machine card says what is being watched in muted text, for example "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min", and a computer that did not answer one check says "Retrying connection · since 18:20" instead of turning offline. Its page lists each problem with how long it has been seen. A problem that cleared before it alerted is kept as a grey Brief event, with its own filter; it never notifies, never counts as needing attention and stays off the widget. Settings → Alerts says how long alerts wait. This needs Fleetlight for Linux 0.18 or Fleetlight for Mac 5.9 or newer; with older observers nothing changes.

- **Operating systems** (1.20). Each machine card names the computer's operating system release and whether it has something to install, for example "macOS 27.3 · Up to date" or "Omarchy 4.6.1 · Omarchy 4.7.0 ready". A computer's page has a System section that says what is waiting, whether it installs automatically or needs you, and whether it needs a restart. Updates lists every computer's system, those that need an install first. This needs Fleetlight for Linux 0.17 or Fleetlight for Mac 5.7 or newer; with older observers nothing changes.

- **Scheduled jobs** (1.19). Open a computer to see its custom jobs, failed system jobs and unusually long runs. Active failures open first. Tap a job for its schedule, last and next runs, last success, failure count and reason when available. Muted jobs stay visible. The section names the observer because each computer running Fleetlight keeps its own alert settings. This read-only section uses the optional `scheduledJobs` feed from Fleetlight for Linux 0.15+ or macOS 5.6+.

- Alerts and a home-screen widget (1.18): with Alerts on in Settings the app checks the feed about every 15 minutes while closed (Android picks the moment) and notifies you when a computer has a new problem, or when one that is normally always on goes offline; a laptop that sleeps never alerts for being away, numbers moving inside a problem do not repeat it, and the notification goes away by itself once the computer is well. The widget shows how many computers are online and which need attention, and says so when its figures are old. Since 1.18.1 it uses the room it is given: every computer by name with a dot for its state, what each agent has left, the latest events and the busiest computer, with more rows and columns as you make it larger
- With Fleetlight for Linux 0.14 or newer: what each crashed program was running, where it was started and how it ended, on the machine's page; and installs, crashes and restarts among the Events, with their own filters
- More of what a Linux observer's own pages show (1.17, with Fleetlight for Linux 0.13 or newer): agent quota for Codex, Claude and Cursor on the Fleet tab, one line each for the window that runs out first and every window with its reset time on a tap; watched websites; updates and restarts in progress
- Machine cards with CPU, memory, disk, temperature and battery, who is using the machine, and its reachability over the last day by the hour
- A machine's page with CPU, swap and sizes beside the bars, uptime, kernel, activity, pressure, storage, the busiest and largest programs, crashes and out-of-memory kills, every tracked application with whether an update is on its way, waiting for a publisher or not happening, the packages waiting to be installed, failed units and its recent changes
- The observer's software table in brief at the top of Updates: what is not updating and why, what is on its way, what a publisher still owes, and what the fleet installed lately
- Refreshed visual design (1.16): Fleetlight brand palette with light, dark and optional wallpaper (Material You) colours, a fleet overview card with an online ring and signal tiles, status rails on machine cards, and grouped machine details with disk and memory bars
- Fleet search, filters (Issues, macOS, Linux) and pull-to-refresh
- Share a plain-text fleet summary or a single machine's details from the share sheet; jump from a machine straight to its Trends
- Events grouped by day with a needs-attention filter
- Native Kotlin and Jetpack Compose Material 3 interface with light, dark, and dynamic color
- Issue-first Fleet view with separate Offline, Slow, Access, Alert, Update, and Restart signals
- Fleet sorting by priority, name, latency or health, plus a Custom order you arrange on the phone with a reorder mode (observer pins are not shown)
- Per-machine details for latency, health, resources, services, warnings, software versions, and restart status
- Native Insights tab with Now, 1h, 6h, and 24h fleet rankings for Ping, SSH-ready, Checks, and Full probe timing, including Speed or Change ordering, current-vs-previous badges, evidence counts, and truthful biggest-improvement/slowdown callouts
- Cadence-aware gap-safe charts with shared tap-or-drag inspection for exact timestamps and values
- Always-visible per-machine installed versions and availability for Codex CLI, ChatGPT Desktop App on macOS and Linux, and Linux OS, with individual Install or Update controls
- Concise Update Center totals that keep actionable update operations, restart requests, offline machines, and machines needing a check distinct
- Authenticated **Check all** audit with determinate stage progress on compatible controllers, exact latest Codex versions, check freshness, Linux verification coverage, and resilient process-death recovery
- Sequential Update all for eligible updates, plus Linux restart controls that intentionally operate on exactly one machine at a time
- Exact confirmation before every update or restart, durable job progress, partial-result reporting, and idempotent recovery
- Read-only fleet-wide and per-machine rechecks, including offline targets, without installing or restarting anything
- Read-only recent operation receipts with timestamps and per-machine outcomes from the paired controller journal
- Read-only status and Events remain available without command pairing
- Up to four runtime-configured HTTPS endpoints, Mac or Linux observers; the app shows one live observer and moves to another only when that one stops answering or falls more than 150 seconds behind
- Lightweight fleet-snapshot refresh every 60 seconds, manual snapshot refresh, serialized crash-safe atomic last-good caching, and clear stale/offline state
- Controller-owned machine membership, so additions and confirmed removals from the Mac machine manager appear automatically after the next verified live feed
- Safe retry of transient controller timeouts and rate limits using the original idempotency identity
- Failure-isolated controller notices, so a healthy fallback feed stays live while an unavailable paired update controller is explained only in Updates and Settings
- `fleetlight://configure` endpoint links without compiling private addresses into the app
- Optional stable release signing from an ignored properties file or environment variables

- Version: **1.22.0 (43)**
- Application ID: `app.fleetlight.mobile`
- Minimum Android: 8.0 / API 26
- Compile and target SDK: 36

## Configure a feed

Open **Settings**, add one or more complete HTTPS feed URLs, then choose **Save & refresh**. HTTP, URL credentials, and fragments are rejected.

Endpoints can also be proposed with a private deep link. Repeat `endpoint` for fallbacks:

```text
fleetlight://configure?endpoint=https%3A%2F%2Fobserver.example%2Fmobile-feed.json&endpoint=https%3A%2F%2Fbackup.example%2Fmobile-feed.json
```

Fleetlight always shows an in-app confirmation before a deep-link endpoint is saved or contacted. No endpoint is included in the application package. Endpoint settings and cached feeds stay in Android internal app storage.

## Pair update controls

Enable Android command authority in Fleetlight on the observer Mac and generate an 8-digit, short-lived pairing code. In Android **Settings → Update controller**, enter that observer's feed endpoint and the code. Fleetlight shows an explicit confirmation before exchanging it.

The app derives the same-origin control route while preserving the feed prefix: `/fleetlight/mobile-feed.json` becomes `/fleetlight/control/v1`. The paired controller is pinned independently from whichever observer supplies the freshest status feed, so feed failover never redirects a command.

Each update sends one fixed action (`codex-cli`, the backward-compatible `codex-mac-app` desktop-app action, or `linux-os`) and an exact list of eligible machine IDs. The desktop-app action covers supported macOS and Linux targets; Android also accepts the generic `codex-desktop-app` spelling in controller responses. Linux providers include verified APT packages and packages from configured pacman repositories. Before a pacman-backed desktop-app update, Android explains that the controller will perform a full system upgrade and may update other packages. “Update all” is one server-side sequential job. A Linux restart uses the separate `restart-linux` action and is accepted only for exactly one machine that currently reports restart required; there is deliberately no restart-all control. Before restarting, Fleetlight names the target and warns that active work and services will be interrupted while the controller waits for the machine to go offline and return. A UUID request is persisted before submission; if a response is lost, recovery uses the same idempotency key rather than creating a second job.

Modern controllers report desktop platform, provider, installed version, candidate version, explicit state, nullable availability, and per-machine check time. The state distinguishes Current, Update available, Not installed, Offline, and Unavailable; if both generic state and availability are missing or null, Android keeps the machine at **Check required** and excludes it from Update all. Update rows prefer the controller capability's `codexDesktopAppCheckedAt` and fall back to the feed host timestamp. Older controllers remain compatible: their explicit legacy `codexMacAppUpdateAvailable: false` continues to mean Current.

**Recheck fleet** and each machine's **Recheck** button use the separate read-only `refresh-hosts` action. Rechecks run through the same durable idempotent job journal, but they only request fresh probes; offline machines remain eligible and a fresh offline result is still a completed recheck. Because the action cannot install software or restart a machine, it starts directly without update or restart confirmation copy.

The top **Reload** button only downloads the latest lightweight fleet snapshot; it does not probe machines. **Recheck fleet** requests fresh host probes. **Updates → Check all** starts a separate authenticated, read-only controller audit that freshly probes installed versions, the Codex CLI registry, official ChatGPT Desktop App release sources for macOS and Linux, and configured Linux package sources. The controller-wide latest desktop version/build describes the macOS appcast; Linux candidates are reported per machine because package repositories may differ. Compatible controllers report three bounded stages—Installed versions, Linux packages, and Publish results—so Android can show determinate completed/total progress and the current stage. Older controllers remain compatible and use indeterminate progress. Android polls the same idempotent request across disconnects or process restarts, safely retries transient timeouts and rate limits, and reloads the paired controller's exact feed before reporting completion. Neither rechecks nor the audit install an update or restart a machine.

## Feed contract

The app accepts lower-camel-case JSON with these top-level fields:

```json
{
  "schemaVersion": 1,
  "generatedAt": "2026-01-15T12:00:00Z",
  "metricsWindowHours": 24,
  "metricsSampleIntervalSeconds": 1800,
  "observer": {},
  "summary": {},
  "hosts": [],
  "linuxUpdates": [],
  "incidents": [],
  "timingComparisons": [
    {
      "hostId": "generic-host",
      "metric": "ping",
      "windowHours": 6,
      "currentAverageMs": 24,
      "currentSampleCount": 12,
      "currentCoverageSeconds": 16200,
      "previousAverageMs": 31,
      "previousSampleCount": 12,
      "previousCoverageSeconds": 14400
    }
  ],
  "metrics": []
}
```

`schemaVersion` and a valid ISO-8601 `generatedAt` are required. `metricsWindowHours` reports how much history the observer intends to publish, and `metricsSampleIntervalSeconds` reports the effective cadence of the published, potentially downsampled series. Trends uses both with the samples' real timestamps to measure coverage, report freshness, and avoid drawing through missing intervals.

`timingComparisons` is optional. Each entry identifies one host, one metric (`ping`, `sshReady`, `checks`, or `fullProbe`), and a `windowHours` value. It carries the controller's verified average, sample count, and optional timestamp coverage in seconds for the selected interval ending at `generatedAt`, plus the immediately previous equal interval. Insights prefers coherent controller aggregates because a chart-oriented sample series may be downsampled; malformed average/count/coverage pairs fall back to raw history. Older aggregates without coverage remain compatible, but are visibly classified as Limited evidence rather than Strong.

Historical comparisons classify paired evidence as **Limited**, **Fair**, or **Strong**. Both periods need a valid average and positive sample count. Either period having fewer than two samples, unknown coverage, or less than 25% coverage is Limited; fewer than four samples or less than 65% coverage is Fair; otherwise it is Strong. Missing period pairs are Unpaired. With older feeds lacking controller aggregates, Insights falls back to `metrics`, treats a later duplicate host/timestamp as a correction, and uses non-overlapping current `[end-window, end]` and previous `[end-2window, end-window)` intervals. Raw coverage spans the earliest to latest canonical valid online sample in each period, is zero below two samples, and is clamped to the period length. Values and coverage must be finite and nonnegative; Checks also requires full-probe time to be at least SSH-ready time. Raw fallbacks visibly warn when declared history is short or unknown.

Hosts may set `isPinned: true`; pinned hosts appear first and retain issue-first ordering within the pinned group. Optional `codexDesktopAppPlatform`, `codexDesktopAppProvider`, `codexDesktopAppVersion`, `codexDesktopAppBuild`, `codexDesktopAppAvailableVersion`, `codexDesktopAppState`, tri-state `codexDesktopAppUpdateAvailable`, and `codexDesktopAppCheckedAt` fields describe the installed ChatGPT Desktop App on either macOS or Linux. Desktop state accepts `current`, `update-available`, `missing`, `offline`, or `unavailable`; only the explicit `missing` state is presented as **Not installed**. When generic state and availability are absent, null, or unrecognized, Android presents **Check required**. Provider values `macos-appcast`, `linux-apt`, and `linux-pacman` are shown as friendly signed-appcast, APT-repository, and configured-pacman-repository labels. Legacy `codexMacAppVersion`, `codexMacAppBuild`, and explicit `codexMacAppUpdateAvailable` booleans remain accepted, with an explicit legacy `false` still presented as Current. Feeds dated more than five minutes in the future are rejected so a misconfigured or untrusted observer cannot indefinitely outrank healthy sources. Incidents are immutable event-log entries rather than active/resolved records. Unknown fields are ignored and optional fields default safely. See [`fixtures/demo-feed.json`](fixtures/demo-feed.json) for a complete generic example.

A Linux observer (Fleetlight for Linux 0.13 or newer) adds optional fields, all of which an observer may leave out. Per host: `cpuPercent`, `cpuCount`, `cpuTemperatureCelsius`, `swapPercent`, `uptimeSeconds`, `kernel`, `architecture`, byte counts for memory, root disk and swap, `batteryPercent`, `batteryState`, `batteryTemperatureCelsius`, `fan`, `networkInterface`, `claudeCliVersion`, `failedUnits`, `presence` (a summary and rows, without account names or addresses), `pressure`, `storage`, `topCpu`, `topMemory`, `stability`, `applications` (each with the observer's verdict: `current`, `ready`, `waiting`, `stuck`) and `availability` (the share of checks that reached the machine in each hour of the last day). Per `linuxUpdates` entry: `packages`, `held` and `restartDetail`. At the top level: `agents` (remaining allowance and each window's `resetAt`), `sites`, `software`, `jobs`, `automaticUpdates` and `checkIntervalSeconds`. Values outside their range (a percentage above 100, a negative size) are dropped, never shown.

Fleetlight for Linux 0.14 or newer adds, again optionally: `usuallyOnline` on a host (true when it answered nearly every check over the past week; only such a host alerts for going offline); `command`, `origin` and `reason` on each entry of `stability.crashes` (what the program was running, where it was started, how it ended); and the incident kinds `installed`, `crashed` and `restarted` beside `attention` and `recovered`. Only a `warning` or more severe incident counts as needing attention.

Fleetlight for Linux 0.17 and Fleetlight for Mac 5.7 add an optional `systemUpdate` object on each online host: `release`, `state` (`current`, `available`, `restart`, `blocked` or `unknown`; anything else reads as `unknown`), `automatic` and `installer` (who installs a waiting update without the user), `count`, `newRelease`, `items`, `restartRequired`, `summary`, `detail` and `checkedAt`. A Mac observer now sends the release as `operatingSystem` ("macOS 27.3") and keeps `platform` as `Darwin` or `Linux`; the app tells macOS from Linux by `platform` first.

Fleetlight for Linux 0.18 and Fleetlight for Mac 5.9 add, again optionally: a top-level `alertHoldSeconds` (how long a new problem must last before it alerts; 0 alerts right away); on a host, `settling` (problems the latest check saw that have not lasted that long, each a `title` and `since`; they are not in `warnings` and change nothing else) and `reachability` (`state` `retrying`, `since` and `detail` while the computer could not be reached for less than the hold; the rest of the entry is its last good check; any other state is ignored); and the incident kind `brief` for a problem that cleared before it alerted. None of them ever notifies.

## Build and test

Use JDK 17 and Android SDK 36:

```bash
export JAVA_HOME=/path/to/jdk-17
export ANDROID_HOME=/path/to/android-sdk
./gradlew --no-daemon testDebugUnitTest lintDebug assembleDebug
./scripts/privacy-check.sh
```

The debug APK is written to `app/build/outputs/apk/debug/app-debug.apk`.

## Stable release signing

Debug builds and CI do not require a keystore. Device releases must use the same stable signing key so updates preserve app data and encrypted controller pairing. Configure ignored `keystore.properties`:

```properties
storeFile=/absolute/path/to/fleetlight-release.jks
storePassword=use-a-secret-store
keyAlias=fleetlight
keyPassword=use-a-secret-store
```

or provide all four environment variables:

```text
FLEETLIGHT_ANDROID_KEYSTORE
FLEETLIGHT_ANDROID_STORE_PASSWORD
FLEETLIGHT_ANDROID_KEY_ALIAS
FLEETLIGHT_ANDROID_KEY_PASSWORD
```

Then run `./gradlew assembleRelease`. The release task fails if stable signing is absent; it never silently emits an unsigned device APK. Keystores, properties, APKs, AABs, runtime feeds, and endpoint configuration are ignored by Git.

## Privacy and security model

Fleet status uses credential-free HTTPS snapshots. Update control is optional and requires an explicit pairing confirmation. The resulting scoped bearer is encrypted with AES-GCM using a non-exportable Android Keystore key, bound to the exact controller base and controller identity, and excluded from Android backups. Control requests reject redirects and never fail over to another observer. The Mac accepts only known action enums and machine IDs; it retains all SSH keys, sudo access, package commands, and raw command output.

Every update and restart requires an exact in-app confirmation. Restart is independently constrained to one eligible Linux machine, with no fleet-wide restart action. Controls are disabled for cached or unavailable feeds, unpaired controllers, ineligible targets, and while a controller job is busy. Pairing codes are single-use and server-enforced with a short expiry and attempt limit. **Forget controller on this phone** removes the local encrypted credential; revoke the Android device in Fleetlight on the Mac to invalidate the server-side token.

The privacy check rejects common secrets, private/tailnet addressing, home-directory paths, tailnet domains, keystores, runtime feeds, and endpoint configuration. GitHub Actions runs the privacy gate, unit tests, lint, and a debug build for every change.

## License

MIT. See [`LICENSE`](LICENSE).
