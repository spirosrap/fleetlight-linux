# Fleetlight

Fleetlight is a native macOS menu-bar dashboard for monitoring Macs and Linux machines over SSH. It keeps its configuration, metrics, and incident history on your Mac and does not require a server or cloud account.

The public edition starts with one safe entry—This Mac. It contains no bundled hostnames, IP addresses, SSH usernames, private keys, service endpoints, recovery routes, or telemetry.

## Screenshots

The menu bar panel shows a fictional fleet of six computers. Select a screenshot to see the details.

<p align="center">
  <a href="docs/screenshots/fleet.png"><img src="docs/screenshots/fleet.png" width="49%" alt="Fleet status with six computers online and a service alert on Home Server"></a>
  <a href="docs/screenshots/trends.png"><img src="docs/screenshots/trends.png" width="49%" alt="Trends for Home Server with 24 hours of ping, jitter and packet loss measurements"></a>
</p>

<p align="center">
  <a href="docs/screenshots/compare.png"><img src="docs/screenshots/compare.png" width="49%" alt="Compare showing five remote computers ranked by ping time"></a>
  <a href="docs/screenshots/services.png"><img src="docs/screenshots/services.png" width="49%" alt="Services showing eight healthy checks and a stopped Plex service on Home Server"></a>
</p>

## Requirements

- macOS 14 or newer
- Swift 6 / Xcode command-line tools
- Key-based SSH aliases in `~/.ssh/config` for remote machines

Fleetlight runs SSH non-interactively with strict timeouts. It never stores SSH passwords or reads/exports private keys; OpenSSH keeps the dedicated key in `~/.ssh` and macOS Keychain protects its passphrase.

## Build and run

```sh
swift run Fleetlight
```

Run the self-test suite:

```sh
swift run FleetlightSelfTest
```

Build a signed `.app` bundle. Without `APP_IDENTITY`, the script uses ad-hoc signing:

```sh
./Scripts/build_app.sh
```

To use a Developer ID or local development certificate:

```sh
APP_IDENTITY="Your Signing Identity" ./Scripts/build_app.sh
```

Install or replace the app with a clean menu-scene handoff, then verify that its panel is genuinely rendered on screen:

```sh
./Scripts/install_and_launch.sh
./Scripts/verify_menu_panel.sh
```

The optional panel smoke test uses System Events and therefore needs Accessibility permission for the terminal running it; Fleetlight itself does not.

## Configure your fleet

On first launch Fleetlight creates:

```text
~/Library/Application Support/Fleetlight Public/fleet.json
```

Click the labeled **Settings** button in Fleetlight's footer, then use **Machines on this observer** to add, edit, test, hide, or remove machines with validation and a confirmation before destructive changes. The Advanced buttons still let you open or reload `fleet.json` directly, and a documented generic template is included as [`fleet.example.json`](fleet.example.json).

Each observer Mac keeps its own machine configuration. Apply the same changes on every observer to keep their reports and the Android companion consistent.

Version 1.64 moves all public-edition state into `Fleetlight Public` so it cannot read or overwrite a private Fleetlight installation. Legacy `Fleetlight` data is deliberately not imported automatically because that folder may contain a private fleet; review and copy only the configuration you intend to use.

When a configured machine ID matches the current Mac's localized computer name or hostname, Fleetlight automatically treats that entry as This Mac and moves the previously local entry back to its SSH route. This DNS-resistant check lets one fleet configuration travel between Macs without making either machine SSH into itself.

Remote routes are SSH aliases, not addresses or credentials. For example:

```sshconfig
Host home-server
  HostName server.example.net
  User operator
  IdentityFile ~/.ssh/id_ed25519
```

For a new machine, **Settings → Machines on this observer → Set Up Access** can create a private SSH alias, generate a dedicated per-observer key, and open Terminal for any key-passphrase, remote-password, and host-fingerprint prompts. The optional Full Administrator step installs a validated passwordless-sudo rule for unattended updates and restarts only after a separate warning and confirmation. Fleetlight never enables operating-system auto-login, root login, or relaxed host-key checking.

Supported machine fields:

- `id`: stable unique identifier
- `displayName`: label shown in Fleetlight
- `systemImage`: optional SF Symbol name
- `isLocal`: use a local process instead of SSH; at most one entry may be local
- `codexDesktopApp`: set to `true` to opt a machine into ChatGPT desktop version checks and verified updates
- `codexDesktopAppPlatform`: for an opted-in machine, set to `macos` or `linux` to select its platform-specific provider; existing configurations without this field keep their inferred platform
- `fleetlightObserver`: set to `true` only when that Mac also runs Fleetlight and should participate in observer-agreement checks
- `linuxUpdates`: set to `true` on Linux hosts to keep them visible in the Linux Update Center even while offline
- `services`: optional checks for `tailscale`, `docker`, `plex`, or `samba`
- `routes`: one or more SSH aliases tried in order
- `wakeMACAddress`: optional MAC address enabling Wake-on-LAN
- `wakeBroadcastAddress`: optional IPv4 broadcast address; defaults to `255.255.255.255`

## Features

- Always-visible Fleetlight version and build badge sourced directly from the running app bundle
- Self-repairing launch-at-login registration with a verifiable per-user startup-agent fallback; it defaults existing installs on, preserves explicit opt-outs, and links directly to Login Items when macOS approval is required
- Observer provenance in the header, Settings, and copied diagnostics, including the monitoring Mac and last completed refresh time
- Concurrent local and SSH health checks with verification markers and hard timeouts
- Manual refreshes requested during Linux checks, updates, verification, or restarts are visibly queued, coalesced, and run automatically after the complete maintenance workflow finishes
- Progressive per-machine results with preserved card data, parallel SSH, ping, and service work, cancellable fallback routes, secure short-lived SSH connection reuse, non-blocking background cold validation, instrumented first-result timing, and visible end-to-end timing
- Online, Offline, Access, Slow, Alerts, and All Issues drill-down filters; a ping-reachable machine with failed SSH monitoring is an Access issue instead of being mislabeled offline
- One combined menu-bar label that preserves simultaneous states, such as `1 offline · 1 access issue · 2 slow · 1 alert`
- Persistent pinned machines plus Issues First, Lowest Health, Ping, and Name sorting
- Fleet-wide Services dashboard grouped by check type, with Healthy, Attention, and Unavailable totals plus clear per-machine reasons
- Tailscale service checks with seven-day renewal warnings that distinguish a connected node from an expired login, required sign-in, starting backend, stopped backend, or missing CLI instead of treating every successful status command as healthy
- Clickable service-status filters, per-machine check times, manual refresh, and a copyable fleet service report with observer and app-version provenance
- Ping, jitter, packet loss, SSH-ready time, full-probe time, disk, memory, load, and uptime
- Current Codex CLI version for every online machine, choosing the newest user-level or NVM installation when duplicates exist
- Optional ChatGPT desktop app reporting and updating for configured macOS and Linux hosts
- Separate Desktop App and CLI views in the Codex dashboard, opening on Desktop App so platform, provider, installed version, and available version are immediately visible
- Cross-platform desktop app summaries for current, update available, offline, missing, and unknown states, with explicit per-machine last-check times and a copyable report
- Cached checks of OpenAI’s official macOS appcast plus per-machine Linux APT or configured pacman candidates, with targeted updates for outdated machines only
- Optional one-time alerts when a new Codex CLI or ChatGPT desktop app release affects an online machine, with visible check freshness and per-release deduplication
- Unified Codex Update Center with an explicitly read-only **Check All** action that refreshes installed versions, release sources, Linux package metadata, and the mobile feed with visible progress and a timestamped result; its separate confirmed update action still runs outdated CLI machines first and desktop apps second
- Clickable Current, Updates, Offline, Unknown, Missing, and Restart counters that filter visible update rows without narrowing fleet-wide maintenance actions
- Linux System Update Center with distro and kernel versions, pending system/Snap/Flatpak counts, and installed-to-available package versions
- Package-health checks that detect incomplete `dpkg` configuration even when no upgrades remain, plus actionable DKMS, package, lock, and disk failure details
- Confirmed per-machine updates or restart-safe sequential fleet updates through apt, dnf, yum, pacman, zypper, or apk, followed by availability verification
- Automatic revalidation of saved Linux update failures after a machine is repaired, clearing obsolete red results only after a fresh package check verifies the system is current
- Explicit restart-required results without automatic reboots; Linux checks, updates, and user-confirmed restarts require non-interactive passwordless sudo on remote hosts
- Confirmed per-machine and sequential Restart Required actions that wait for shutdown, verify SSH recovery or a changed boot time, and recheck the Linux restart flag
- Bidirectional live restart verification during every normal fleet refresh, so multiple Fleetlight observers detect new restart requirements, clear stale badges and completed-operation wording, and show when each restart status was verified
- A lightweight **Verify Now** action and restart freshness summary that separates recently verified, stale, unverified, and restart-required Linux machines without refreshing package metadata
- Privacy-safe observer snapshots, one-minute heartbeats, and a visible agreement check, so two Macs running Fleetlight expose genuinely stale or contradictory restart summaries instead of silently showing different answers
- An atomic, versioned mobile feed for the Fleetlight Android companion, designed for tailnet-only delivery without placing fleet SSH keys or sudo credentials on the phone
- Per-Mac Fleetlight versions and pinned-machine priority in the mobile feed, so Android mirrors the observer identity and ordering chosen on macOS
- Explicit 24-hour metric coverage and effective published sampling cadence for mobile Trends, enabling truthful freshness measurement and gap-safe charts after downsampling
- Controller-computed timing aggregates for Android comparisons, so 1-hour, 6-hour, and 24-hour changes use full verified history instead of chart-selected points
- Optional Android maintenance control through one designated Mac observer, with short-lived pairing, per-device credentials, explicit target confirmation, idempotent jobs, sequential Codex CLI/ChatGPT desktop app/Linux OS execution, confirmed individual Linux restarts, and live per-machine results
- Authenticated read-only Android rechecks for one machine or the visible fleet, with fresh Online or Offline results and one atomic feed publication without package or release audits
- Shared local and authenticated Android read-only update checks that asynchronously force fresh installed-version probes, npm, macOS appcast, and Linux desktop-package lookups, Linux package checks with one retry for transient connection failures, and mobile-feed publication without installing, updating, or restarting anything
- Neutral live maintenance reporting during long Linux operations, with prompt recovery checks when work finishes instead of a persistent stale-observer warning
- Expandable per-observer diagnostics with Fleetlight version, report age, restart count, verification coverage, and an on-demand **Fetch Reports** action
- Automatic lightweight package revalidation after a previously offline Linux machine is reachable again, replacing stale red warnings with current package status while respecting a retry cooldown
- Confirmed per-machine and fleet-wide ChatGPT desktop app updates through the verified macOS appcast, Linux APT, or configured pacman provider, with automatic relaunch and post-update verification
- Dedicated Codex dashboard with fleet-wide Current, Updates, Offline, and Unknown counts plus per-machine versions and direct update actions
- Cached checks of npm's stable Codex release, with per-machine update badges and a fleet-level available-version summary
- Smart Codex updates that target only outdated online machines by default, with a manual latest-version check and an explicit Update All override
- Persistent Codex update results with separate verified, offline, and failed totals plus reachable-only retries that keep unresolved machines listed
- Automatic reconciliation of saved Codex update failures after a fresh online probe and successful release check verify that the installed CLI is current
- Time-stamped previous Codex operation results, explicit historical row labels, and a Clear Result action that never changes live version status
- Confirmed one-click Codex updates across the fleet, including native support for mise-managed installations, with restart-safe resume, sequential progress, exact target-version verification, and individual update actions
- Clear Codex update outcomes for not-yet-attempted, offline, failed, and verified machines, including shell-wrapper-aware updates
- Configurable performance-warning thresholds
- Runtime host detection for portable fleet configurations, with direct local monitoring and no SSH loopback on whichever configured Mac is running Fleetlight
- Seven-day local metric history with 1-hour, 6-hour, 24-hour, and 7-day charts
- Gap-safe linear trend segments that leave outages, missing values, and long collection gaps visibly blank instead of bridging them with invented curves
- Non-blocking Keychain initialization so the menu and health endpoint become ready even when macOS is awaiting credential approval
- Launch-time history hydration runs alongside live probes, with an off-main-thread per-host index and no redundant global sample copy
- Indexed windows, one-pass cached statistics, binary cursor lookup, lazy chart construction, and event-aware 360-point rendering keep seven-day Trends smooth without hiding outages, packet loss, or timing spikes
- Live and verified 1-hour, 6-hour, and 24-hour fleet timing comparisons with period-over-period faster, about-same, and slower badges, sample evidence, and honest offline-current context
- Historical comparisons can rank by current Speed or period-over-period Change, with material improvement and slowdown callouts backed by paired samples
- Evidence-strength labels distinguish strong, fair, limited, and unpaired period changes using verified sample counts plus current/previous window coverage
- Actionable SSH diagnosis for authentication, host-key, DNS, refused, timeout, route, and early-close errors, plus interactive Terminal troubleshooting from Access-state cards
- Thirty-day incident history with restart-safe active issue reconstruction
- Optional notifications for confirmed outages, recoveries, and service transitions
- Multiple SSH recovery routes per machine
- Generic Wake-on-LAN followed by verified SSH recovery checks
- CSV history export and copyable fleet diagnostics
- Optional launch at login

## Android companion feed

After each reconciled refresh, Fleetlight atomically writes a read-only mobile snapshot to `~/Library/Application Support/Fleetlight Public/mobile/mobile-feed.json`. A loopback-only server exposes that file at `http://127.0.0.1:8797/mobile-feed.json`; it contains display-ready fleet health but no SSH keys, credentials, commands, usernames, or IP addresses.

To expose that directory only to devices already authorized on the same Tailscale network:

```sh
./Scripts/configure_mobile_feed.sh
```

The script health-checks the local feed, preserves existing Tailscale Serve routes, proxies it under `/fleetlight`, and prints the HTTPS endpoint to enter in the Android app. Configure both Mac observers in Android for automatic freshest-report failover.

Android update control is disabled by default. In Fleetlight Settings, enable **Android control** on exactly one always-on observer, create an eight-digit pairing code, and pair that observer from the Android app while both devices are on the same tailnet. The paired phone can request a lightweight read-only health recheck for one or more machines, the same fresh read-only **Check All** pipeline available in the Mac app, Fleetlight's predefined Codex CLI, ChatGPT desktop app, and Linux OS update workflows, or a confirmed restart for one Linux machine that currently requires it; it cannot send commands, SSH routes, package names, or credentials. A health recheck runs the same live probes as the Mac interface and publishes one new mobile snapshot; an Offline result is a successful fresh observation, not a failed control job. Check All additionally reports bounded progress for installed versions, Linux packages, and publication; it refreshes the npm Codex CLI release, OpenAI's macOS appcast, and Linux desktop-package candidates, retries a transient failed Linux source once, and then publishes a new mobile feed. Checks are asynchronous and idempotent, cannot overlap maintenance, and never install, update, or restart anything. Every maintenance request shows the exact target machines for confirmation, is deduplicated by request ID, and continues sequentially on the Mac if the phone disconnects. Before an Android-requested restart, Fleetlight rechecks the live Linux reboot flag and never reboots if that check is cleared or inconclusive. Linux updates never reboot a machine automatically.

## Privacy

Fleetlight has no analytics, telemetry, account system, or hosted backend. Configuration and monitoring history remain under `~/Library/Application Support/Fleetlight Public/`, isolated from the private edition. Routine refreshes cache HTTPS requests to npm's public `@openai/codex` metadata and OpenAI’s public macOS appcast for up to 15 minutes; configured Linux machines query their signed package sources for ChatGPT candidates. A local or authenticated Android **Check All** intentionally refreshes those sources, checks configured machines, and republishes the local mobile feed. It never installs or restarts anything. Fleetlight sends no fleet configuration or machine measurements to release sources. Exported diagnostics can contain your machine labels and network measurements, so review them before sharing.

ChatGPT desktop app updates keep platform trust boundaries intact. On macOS, Fleetlight uses OpenAI's official appcast and verifies the bundle identifier, version, Developer ID team, and complete code signature before an atomic replacement and relaunch. On Linux, it supports the verified `chatgpt` APT package or the `openai-codex-desktop` package supplied by a configured pacman repository. It validates package ownership, official production metadata, candidate versions, and the active version after installation. Arch-family machines use a full `pacman -Syu` system upgrade, with an explicit warning that other packages may also update, rather than an unsafe partial upgrade. It never substitutes a generic download URL. No Automation or Accessibility permission is required.

## License

MIT. See [`LICENSE`](LICENSE).

### Omarchy updates

Omarchy checks include refreshed repository packages, AUR updates, mise tools, and pending migrations. Repository failures are reported as failed checks rather than zero updates. Android receives these results from its Mac controller; an Android app upgrade is not required for this change.

Omarchy system updates use `omarchy-update -y` so snapshots, keyrings, migrations and hooks are preserved. Remote jobs decline extra confirmation prompts (including reboots) and make sudo fail instead of waiting for input. If `sudo -n true` succeeds but `sudo -n -v` fails, the user must authorize validation separately before unattended Omarchy updates can run. The administrator can choose a user-scoped `verifypw=never` sudoers setting; Fleetlight never installs that setting itself.
