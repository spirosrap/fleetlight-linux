# Fleetlight

Fleetlight is a native macOS menu-bar command center for a small fleet of Macs and Linux machines reached over SSH. It checks each machine through non-interactive SSH and only reports a machine online after receiving a verification marker plus live machine facts.

## Your machines

Fleetlight keeps the fleet in `~/Library/Application Support/Fleetlight/fleet.json`, edited in the machine manager (**Settings** in the panel footer) or by hand. Each machine has an id, a name, an SF Symbol, its SSH routes (aliases from `~/.ssh/config`, tried in order) and the services to check. The Mac running Fleetlight finds itself in the list by hostname and is checked locally, without SSH. On first launch Fleetlight writes an example fleet of two Macs and five Linux machines; replace it with yours. A machine marked `canWake` is woken by `~/.codex/skills/ssh-fleet/scripts/wake_<id>.sh`, with hyphens in the id written as underscores.

## What's new in 5.12

- **Drag machines in the dashboard sidebar to change their order.** Drop a machine on the top or bottom half of another to place it above or below. On a machine's page, ⌥↑ and ⌥↓ move it one place. The order is saved in `fleet.json`, as in Fleetlight for Linux, and the phone feed lists machines in that order. The menu-bar list keeps its own sorting.
- A Mac that follows a primary observer takes the order from the primary, so there you reorder on the primary.

## What's new in 5.11.1

- The source is now public, in the `macos/` folder of the one Fleetlight repository. The built-in example fleet uses made-up machines; your own stays in `fleet.json`.
- Wake-on-LAN works for any machine with a wake script (`wake_<id>.sh`), no longer for one machine by name.
- Trends opens on the primary observer when no machine is chosen.

## What's new in 5.11

- **Scheduled jobs → Backups** lists backup checks by destination. A provider restore point stays separate from full server copies, website exports and archives. Failing checks remain in **Needs a look**, and every check appears on its computer's page.
- **Backup** or **Restore point** is the timestamp of the saved data. **Last verified** is when its check succeeded. When a later attempt fails, **Last check** appears separately. The check interval tells you how often the monitor runs. It does not schedule another backup.
- The Mac and Linux observers use the same optional [backup check configuration](../linux/README.md#backup-checks). Android 1.22 and iOS 1.3 read these dates from either observer. Existing notification settings are preserved.

## What's new in 5.10

- Services shows the selected review server alongside the Udacity queue status.

## What's new in 5.9

- **Alerts wait to be sure.** A machine that cannot be reached, a nearly full root disk or a service that needs attention notifies and turns the menu-bar dots amber only once it has lasted the alert delay: 5 minutes unless **Settings › Alert after a problem lasts** says otherwise (Right away, 1, 3, 5, 10 or 15 minutes). Problems already there when Fleetlight starts are not treated as new.
- Until then the panel row says *Retrying connection · since 18:20* or *Watching: …* in grey. A failed connection is tried once more, two seconds later, before it counts at all.
- Problems that clear before they alert are kept in the Timeline under Problems as quiet entries (*Back after 1 min, before it alerted*), one row per problem and day. They never notify.
- The phone feed this Mac publishes carries `alertHoldSeconds`, each machine's `settling` problems and `reachability`, and `brief` events, the same as Fleetlight for Linux 0.18.

## What's new in 5.8.1

- When Software Update finishes a download without a confirmation message, Fleetlight checks Apple's verified snapshot against the running build and the requested macOS version and build. A percentage alone cannot confirm a download. Only a successful installation that explicitly requests a restart enables **Restart…**.

## What's new in 5.8

- **Choose when to restart your Mac.** On the Mac that should prepare updates, enable **Prepare updates and wait for my restart** in Fleetlight settings. In System Settings under General → Software Update → Automatic Updates, leave downloads enabled and turn off **Install macOS updates** so Apple doesn't schedule an unattended restart. Keep security and system file updates enabled.
- While Fleetlight runs, it checks hourly and prepares recommended production patches for the installed major macOS release. This opt-in feature needs local noninteractive sudo for Apple's softwareupdate tool. Fleetlight never stores a password, accepts a licence, or passes restart or force flags during background preparation.
- Each Mac handles its own update. Both observers show progress and the next step on Software, Overview and the machine's System panel. **Finish & Restart…** opens Software Update on the selected Mac when Apple must complete installation or approve the update. **Restart…** requests a normal restart after confirmation only when installation explicitly reports that a restart is needed. An update offer by itself doesn't enable either control.

## What's new in 5.7.1

- Mac crash counts, alerts and new timeline entries exclude reports that macOS marks as simulated or non-fatal. Fleetlight uses the report's timestamp when available so touching an older file cannot trigger a new crash alert.

## What's new in 5.7

- **Each computer's system on the Software page.** Under every computer's name is the release it runs, such as macOS 27.3, Omarchy 4.6.1 or Linux Mint 22.3. A new **System** column shows whether the operating system has something to install. **Current** means nothing is waiting. A waiting macOS release shows by name, such as macOS 27.3.1, and Linux updates show as a count. The colour says whether it installs by itself: blue for Fleetlight's Linux updates, or a Mac set to install macOS updates automatically; orange when someone has to install it. Hover over the cell for the updates and the reason.
- The reading comes from Fleetlight for Linux 0.17, which now asks each Mac's Software Update hourly as well as checking the Linux packages. Without that feed, the column shows this Mac's own checks.
- The phone feed from this Mac names each computer's release instead of just "Darwin" or "Linux". It also carries the same `systemUpdate` entry as the Linux feed, so Fleetlight for Android 1.20 and iPhone 1.1 show the same thing whichever computer they read.

## What's new in 5.6.4

- Fleetlight keeps the same four dots in the Mac menu bar during checks, warnings and recovery. The dots turn amber for an unmuted warning and return to the standard menu-bar color when it clears. Click the dots for details.

## What's new in 5.6.3

- The Mac dashboard and menu bar now flag Linux computers that need a restart even when all packages are current. Fleetlight detects replaced Omarchy kernels, including old modules retained after an upgrade, and checks that a restart request still belongs to the current boot.

## What's new in 5.6.2

- The Software page and sidebar clear a pending update when a newer check on this Mac confirms the target version on that computer. Use **Check Installed Versions** to check immediately, even while the Linux updater is busy.

## What's new in 5.6.1

- Updating ChatGPT on Omarchy now runs the same native updater as a system update. Fleetlight checks the installed package and version again before reporting success.

## What's new in 5.5

- Both Codex cards show expiration dates in local time when Codex supplies them. If several banked resets have different dates, the card shows the first known date and how many expire then. Hover over the row for all known dates.
- The Codex card in Overview and the menu bar shows **Resets left** and **Credits left** when Codex reports them. The reset count is the number of earned resets you can use. The countdown still shows when your quota renews automatically. Both balances refresh with the existing five-minute quota check and stay on this Mac.

## What's new in 5.4

- Overview cards and machine pages show the installed macOS or Linux distribution release, the system update status and an **Install…** button when updates are available. Open a machine’s **System** panel to check again or see when it was last checked.
- On Linux, **Install…** confirms the selected machine and runs Fleetlight’s existing package updater. On a Mac, it opens Apple’s Software Update settings on that Mac to choose and authorize the installation.

## What's new in 5.3

- **Linux package status from the Fleetlight that installs it.** With the Linux app's feed set in Settings › Agent quota, the Updates page takes each Linux computer's system packages, and the ChatGPT app's repository check, from that Fleetlight. It checks every 15 minutes and installs the updates, so this Mac no longer refreshes apt on the same computers itself: two apps refreshing one computer's package lists at once made one of them fail on apt's lock, and this Mac's hourly reading still showed updates for up to an hour after they were installed. A reading reads "checked by Linux Laptop's Fleetlight", and an update "Linux Laptop's Fleetlight installs it". A computer that Fleetlight has no reading for, whose last check there failed, or whose reading is over two hours old (one hour for ChatGPT) is still checked from this Mac, and so is every computer once the feed stops being published for 20 minutes. Check buttons pressed on this Mac still check from here. The distribution, kernel and restart checks are this Mac's own, as before.

## What's new in 5.2

The Linux app's Scheduled jobs, Timeline and Software pages, its "while you were away" line, and crashes on each computer's page, read and worded the same way as there.

- **One probe for both apps.** Every five minutes Fleetlight runs the Linux app's own read-only probe (`fleetlight/probe.py`, embedded as `SharedProbeSource.swift`; refresh it with `sh Scripts/sync_shared_probe.sh`) on each computer that is online, over the SSH route the ordinary check found working, or directly on this Mac. It reports systemd timers and a Mac's scheduled launchd agents, crashes since start-up with what each program was running, the latest Linux package transaction, the start time and installed program versions. Python 3 is needed on each computer, as for the Linux app. Readings are kept in `~/Library/Application Support/Fleetlight/fleet-watch.json`.
- **Scheduled jobs** (⌘J). Every job on every computer: its schedule in words ("Daily at 03:30", "Sundays at 04:30", "Every 6 h"), its next run, and how the last run went, with a failure's exit status, runs in a row, last good run and the line of output most likely to say why. Failing and long-running jobs come first, followed by each computer’s **Custom jobs**. These are jobs configured on the computer, whoever set them up. The Android feed includes up to 24 custom, failed or unusually long jobs per computer, with current failures first. A failed job is listed in Overview › Worth a look and sends one notification (muting a machine silences it), unless the failure is over a week old, a job that runs every few minutes has failed only once, or it is running again; each job on a computer's page has a **Warn when it fails** switch. The wording is a port of the Linux app's `jobs.py`, checked line for line against it on real computers.
- **Crashes.** A computer's page lists the programs that crashed since it started: how each stopped, what it was running, where it was started, how often, with a Copy button that puts the crash in the clipboard as text. Crashes in the last day are in Worth a look until dismissed on the computer's page.
- **Timeline** (⌘T). What happened across the fleet by day for two weeks: problems that began and cleared (failing jobs, and the incidents this Mac records), crashes, installs (package transactions and programs whose version moved), restarts, and computers that went away and came back. The same thing repeating on one day is one row with a count; one release installed on several computers is one row naming them. Filter by kind or computer; select a row to open its computer.
- **While you were away.** Back at this Mac after a quarter of an hour or more (it was locked, its displays slept, it slept, or Fleetlight was not running), the Overview says in one line what happened meanwhile, and the Timeline marks the moment you left. The line stays for two hours or until dismissed.
- **Software** (⌘5). Each program's version on each computer, and what keeps one behind: on the way, waiting on its publisher, or not happening, with recent installs. Only the Fleetlight that installs updates knows whether a release will install by itself, so this page shows that Fleetlight's view, read from the phone feed set in Settings › Agent quota (the Linux app on the laptop). This Mac runs no automatic updates of its own: two Fleetlights updating one computer at once would race each other. Without that feed the page lists the versions this Mac's own readings found.

## What's new in 5.1

- **Agent quota like the Linux app's.** The cards now come in the Linux app's order (Codex, Grok or Cursor, Claude, Google AI) and in its layout: the plan's name, one row per usage window with its reset countdown and day, a bar with a model's or model group's own share drawn over it (Claude's weekly Fable budget, Google's Claude and GPT models), and the plan's renewal date. In the dashboard they sit in one row; in the menu-bar panel each window is one line, with its reset time in the tooltip.
- **Google AI quota.** A card for a Google AI subscription as the Antigravity CLI (`agy`) on this Mac reports it: the Gemini models' 5-hour and weekly windows with the Claude and GPT models folded into the same rows, and the plan's name ("Google AI Pro"). agy names the tier only when it opens a session, so every six hours Fleetlight opens one over the Agent Client Protocol, reads the tier and deletes that session again with `agy conversations clean`, by its exact id. Every agy run logs to `/dev/null`, so agy's own logs are untouched. A Mac without agy shows no Google AI card of its own.
- **Readings from another Fleetlight.** Subscriptions belong to the account, not the computer, so a card this Mac cannot read (no sign-in, an expired Claude token, agy signed out) can show what another Fleetlight read instead, such as the Linux app on the laptop. Set its phone-feed address in Settings › Agent quota (for the Linux app, its tailnet address ending in `/fleetlight/mobile-feed.json`). Such a card says where and when it was read, and turns orange after an hour. A reading made on this Mac always wins; it borrows only a plan name or a billing date it could not learn itself. Readings older than twelve hours are dropped.
- **Settings › Agent quota.** Show or hide each card (Grok and Cursor share one switch), and set the Claude and Google AI billing days: Google reports no renewal date, and Claude's is otherwise estimated from the subscription's start.
- Codex's ChatGPT Pro plan is named "Pro $200" again: the subscription now reports it as `chatgptpro`.

## What's new in 5.0

- **Dashboard window.** The menu-bar panel now has a full, resizable companion window (the **Dashboard** button or the window icon in the panel header). A sidebar lists every machine with its live status; the Overview shows fleet tiles, agent quota, a prioritised "Worth a look" list and a card per machine with a one-hour ping sparkline, disk and memory bars and its health score. Services, Updates, Compare, Trends and Events are available there too at full width.
- **Machine pages.** Each machine has its own page: health, 24-hour availability, ping and SSH-ready tiles; disk, memory and swap rings; gap-safe latency and disk/memory charts over 1 hour, 6 hours, 24 hours or 7 days; uptime timelines; services, recovery routes and recent events; and Refresh, SSH, Run, mute and diagnostics actions.
- **Fleet Run.** Run one shell command on any set of online machines in parallel and read each machine's output, exit status and duration side by side. It reuses the working monitoring route for each machine (batch-mode SSH, no TTY, no stdin, no stored credentials), runs this Mac's command locally, and has a per-machine timeout, Stop, built-in read-only snippets that work on macOS and Linux, your own saved snippets, command history and a copyable report. Commands that delete data, stop services, restart machines or use `sudo` are recognised and need an explicit confirmation naming the target machines. Every run is recorded in the activity log. Fleet Run exists only in the Mac app; the Android companion still cannot send commands.
- **Uptime.** A fleet availability page built from the local metric history: a 24-hour or 7-day timeline per machine (up, partly up, down, no checks), availability percentages, confirmed outages with start time and duration, total and longest downtime, and a copyable report. An outage needs two failed checks in a row, matching the incident policy; time when Fleetlight was not checking is shown as "no checks", never as downtime. Outages that most other machines shared are tagged **fleet-wide**, because the likely cause is this Mac's own network or tunnel rather than each machine.
- **Disk-fill forecast.** A least-squares fit of each machine's root-disk history projects when it will be full ("Full in about 12 days (+1.4%/day)"). It appears on the machine row, card and page, and in "Worth a look" when a disk is projected to fill within 30 days. No forecast is shown until there are at least 12 checks spanning six hours.
- **Mute alerts per machine.** Mute a machine for 1 hour, 4 hours, until tomorrow morning, or until you turn it back on, from any machine menu. Muted machines send no notifications and do not turn the menu-bar dots amber. The panel and dashboard still show their real state with a "Muted" badge. Mutes persist across restarts and expire on their own.
- **Command palette.** Press ⌘K in the dashboard to jump to a machine or page, run a snippet, open SSH, mute a machine, refresh, check for updates or copy reports. ⌘R refreshes, ⌘1–⌘4 switch between Overview, Fleet Run, Uptime and Updates.
- **Grok quota.** A third subscription card next to Codex and Claude, shown on any Mac where Grok Build (`grok`) is signed in: plan name, the remaining share of the shared weekly or monthly usage pool, its reset time, and which Grok products spent it. Fleetlight reads the sign-in Grok Build keeps in `~/.grok/auth.json` and asks the same proxy endpoint the CLI's own `/usage` uses; it writes nothing. The key lasts a few hours, so when it has lapsed Fleetlight runs `grok models` once, which lets Grok renew its own sign-in and spends no quota. A Mac without Grok Build shows no Grok card. The mobile feed carries it in `agentQuotas` like the others.
- **Redesigned menu panel.** A status-coloured header, an icon tab bar with live badges for issues, service alerts, available updates and active incidents, a machine filter field, machine rows with a ping sparkline and health ring, and a quieter footer whose secondary actions moved into one menu.

To open the dashboard from a script on the same Mac, post the distributed notification `com.spiros.fleetlight.open-dashboard`. Its object may name a page (`overview`, `fleet-run`, `uptime`, `updates`, `services`, `compare`, `trends`, `events`) or a machine (`machine:media-server`):

```sh
osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.spiros.fleetlight.open-dashboard", "uptime", $(), true)'
```

## Features

- Remaining Codex, Grok, Claude and Google AI subscription quota at the top of the Fleet tab (4.55, 5.0, 5.1), read from this Mac's own sign-ins the way fleetlight-linux does: plan name, a ring of the tightest window, every window's reset countdown and the renewal date. Codex is asked through `codex app-server`; Claude through the OAuth sign-in Claude Code keeps in the login keychain (allow `security` once with **Always Allow**). The feed carries the same `agentQuotas` for the Android app.
- A fleet health ring with the online count and attention summary above the machine list, thin disk and memory bars on every collapsed machine row, and circular disk, memory and swap gauges with load per core, CPU temperature, battery, failed systemd units, the busiest process and the installed Codex and Claude CLI versions when a machine is expanded (4.55). All of it is published in the mobile feed.
- Always-visible Fleetlight version and build badge sourced directly from the running app bundle
- Self-repairing launch-at-login registration with a verifiable per-user startup-agent fallback; it defaults existing installs on, preserves explicit opt-outs, and links directly to Login Items when macOS approval is required
- Observer provenance in the header, Settings, and copied diagnostics, including the monitoring Mac and last completed refresh time
- Concurrent reachability checks with hard timeouts
- Expiry-aware Tailscale checks with seven-day renewal warnings plus direct, local-network, and jump-host recovery routes, so one observer's expired tunnel cannot be mistaken for a fleet-wide shutdown
- Manual refreshes requested during Linux checks, updates, verification, or restarts are visibly queued, coalesced, and run automatically after the complete maintenance workflow finishes
- Progressive per-machine results with preserved card data, parallel SSH, ping, and service work, cancellable fallback routes, secure short-lived SSH connection reuse with periodic cold validation, instrumented first-result timing, and visible end-to-end timing
- Operating system, root-disk usage, memory usage, load, ping, jitter, packet loss, connection-ready time, full-probe duration, and boot time
- Current Codex CLI version for every online machine, choosing the newest user-level or NVM installation when duplicates exist
- ChatGPT desktop app versions across configured macOS and Linux machines, including signed macOS builds and Linux package candidates
- Separate Desktop App and CLI views in the Codex dashboard, opening on Desktop App so platform, provider, installed version, and available version are immediately visible
- Cross-platform desktop app summaries for current, update available, offline, missing, and unknown states, with explicit per-machine last-check times and a copyable report
- Cached checks of OpenAI’s official macOS appcast plus per-machine Linux APT or configured pacman candidates, with targeted updates for outdated machines only
- Optional one-time alerts when a new Codex CLI or ChatGPT desktop app release affects an online machine, with visible check freshness and per-release deduplication
- Unified Codex Update Center with concurrent release checks, a combined CLI/desktop-app update count, and one confirmed action that runs outdated CLI machines first and desktop apps second
- Clickable Current, Updates, Offline, Unknown, Missing, and Restart counters that filter visible update rows without narrowing fleet-wide maintenance actions
- One explicitly read-only **Check All** audit that refreshes installed fleet versions, Codex CLI and desktop app releases, Linux package availability, and the mobile feed with visible progress and a timestamped truthful result
- Linux System Update Center for every managed Linux machine, with distro and kernel versions, pending system/Snap/Flatpak counts, and installed-to-available package versions
- Package-health checks that detect incomplete `dpkg` configuration even when no upgrades remain, plus actionable DKMS, package, lock, and disk failure details
- Confirmed individual Linux updates or restart-safe sequential fleet updates using apt, dnf, yum, pacman, zypper, or apk, followed by per-machine availability verification
- Automatic revalidation of saved Linux update failures after a machine is repaired, clearing obsolete red results only after a fresh package check verifies the system is current
- Explicit restart-required results without automatic reboots, plus persisted check state and update progress across Fleetlight restarts
- Confirmed per-machine and sequential Restart Required actions that wait for shutdown, verify SSH recovery or a changed boot time, and recheck the Linux restart flag
- Bidirectional live restart verification during every normal fleet refresh, so both Macs detect new restart requirements, clear stale badges and completed-operation wording, and show when each restart status was verified
- A lightweight **Verify Now** action and restart freshness summary that separates recently verified, stale, unverified, and restart-required Linux machines without refreshing package metadata
- Privacy-safe observer snapshots, one-minute heartbeats, and a visible agreement check, so two Macs running Fleetlight expose genuinely stale or contradictory restart summaries instead of silently showing different answers
- An atomic, versioned mobile feed for the Fleetlight Android companion, designed for tailnet-only delivery without placing fleet SSH keys or sudo credentials on the phone
- Per-Mac Fleetlight versions and pinned-machine priority in the mobile feed, so Android mirrors the observer identity and ordering chosen on macOS
- Explicit 24-hour metric coverage and effective published sampling cadence for mobile Trends, enabling truthful freshness measurement and gap-safe charts after downsampling
- Controller-computed timing aggregates for Android comparisons, so 1-hour, 6-hour, and 24-hour changes use full verified history instead of chart-selected points
- Optional Android maintenance control through one designated Mac observer, with short-lived pairing, per-device credentials, explicit target confirmation, idempotent jobs, sequential Codex CLI/ChatGPT desktop app/Linux OS execution, confirmed individual Linux restarts, and live per-machine results
- Authenticated read-only Android rechecks for one machine or the visible fleet, with fresh Online or Offline results and one atomic feed publication without package or release audits
- Authenticated Android **Check for updates** requests that share the Mac's read-only audit pipeline, report bounded determinate Fleet/Linux/Publishing progress, force fresh installed-version probes plus npm, macOS appcast, and Linux desktop-package lookups, and retry a transient Linux package SSH failure once without installing, updating, or restarting anything
- Neutral live maintenance reporting during long Linux operations, with prompt recovery checks when work finishes instead of a persistent stale-observer warning
- Expandable per-observer diagnostics with Fleetlight version, report age, restart count, verification coverage, and an on-demand **Fetch Reports** action
- Automatic lightweight package revalidation after a previously offline Linux machine is reachable again, replacing stale red warnings with current package status while respecting a retry cooldown
- Confirmed per-machine and fleet-wide ChatGPT desktop app updates through the verified macOS appcast, Linux APT, or configured pacman provider, with automatic relaunch and post-update version verification
- Dedicated Codex dashboard with fleet-wide Current, Updates, Offline, and Unknown counts plus per-machine versions and direct update actions
- Cached checks of npm's stable Codex release, with per-machine update badges and a fleet-level available-version summary
- Smart Codex updates that target only outdated online machines by default, with a manual latest-version check and an explicit Update All override
- Persistent Codex update results with separate verified, offline, and failed totals plus reachable-only retries that keep unresolved machines listed
- Automatic reconciliation of saved Codex update failures after a fresh online probe and successful release check verify that the installed CLI is current
- Time-stamped previous Codex operation results, explicit historical row labels, and a Clear Result action that never changes live version status
- Confirmed one-click Codex updates across the fleet, including native support for mise-managed installations, with restart-safe resume, sequential progress, exact target-version verification, and individual update actions
- Clear Codex update outcomes for not-yet-attempted, offline, failed, and verified machines, including shell-wrapper-aware updates
- Expandable machine details and per-service health
- Fleet-wide Services dashboard grouped by check type, with Healthy, Attention, and Unavailable totals plus clear per-machine reasons
- Clickable service-status filters, per-machine check times, manual refresh, and a copyable fleet service report with observer and app-version provenance
- Live checks for Tailscale, Docker, Plex, Samba, qBittorrent VPN, and Udacity Automation where configured
- Verified recovery routes: a machine can list several SSH routes (direct, local network, through another machine), tried in order
- Optional macOS notifications after two consecutive failures, plus recovery and service-transition alerts
- Local seven-day metric history with selectable 1-hour, 6-hour, 24-hour, and 7-day views
- Gap-safe linear trend segments that leave outages, missing values, and long collection gaps visibly blank instead of bridging them with invented curves
- Non-blocking Keychain initialization so the menu and health endpoint become ready even when macOS is awaiting credential approval
- Launch-time history hydration runs alongside live probes, with an off-main-thread per-host index and no redundant global sample copy
- Indexed windows, one-pass cached statistics, binary cursor lookup, lazy chart construction, and event-aware 360-point rendering keep seven-day Trends smooth without hiding outages, packet loss, or timing spikes
- Fleet/Trends panel switch with native Swift Charts
- Separate network-quality, SSH-ready, and full-probe charts, with visible timestamps and pointer inspection for exact values, routes, and failure reasons
- Plain-language network diagnosis that distinguishes packet loss, jitter, elevated RTT, SSH failures, and remote-check overhead
- Actionable SSH diagnosis for authentication, host-key, DNS, refused, timeout, route, and early-close errors, plus interactive Terminal troubleshooting from Access-state cards
- Explicit linear Ping and Jitter chart series that never connect backward or exaggerate changes with curve smoothing
- Window-specific health and averages, date-aware axes, sample counts, and latest-versus-average comparisons
- Fixed chart time domains for every selected window, with explicit notices where older metric history is unavailable
- Defensive ping parsing that discards NaN, infinity, negative, and impossible values without terminating the app
- Dedicated Compare panel ranking every visible machine by Ping, SSH ready, Checks, or Full probe
- Selectable Now, 1-hour, 6-hour, and 24-hour comparisons with verified historical averages, sample counts, and honest offline-current context
- Historical comparisons can rank by current Speed or period-over-period Change, with material improvement and slowdown callouts backed by paired samples
- Evidence-strength labels distinguish strong, fair, limited, and unpaired period changes using verified sample counts plus current/previous window coverage
- Period-over-period badges and fleet summaries showing which machines became faster, stayed about the same, or became slower versus the previous equal window
- Fastest-machine badges, a typical median baseline, measured-machine coverage, proportional timing bars, gaps from best, live route context, and copyable comparison reports
- Configurable Ping, Jitter, Packet Loss, SSH-ready, and Full-probe warning thresholds
- Performance-aware attention filtering, warning colors, health scoring, host explanations, and copied diagnostics
- Confirmed performance incidents after two consecutive breaches, plus automatic recovery events without duplicate noise
- Events filtering by machine and Availability, Services, Performance, or System category
- Restart-safe reconstruction of active outages, service issues, and performance warnings from persisted Events
- Duplicate outage suppression across app restarts, correct post-restart recoveries, and an Active Issues-only Events filter
- Explicit Online, Offline, Access, Slow, and Alerts counters; a ping-reachable machine with failed SSH monitoring is an Access issue instead of being mislabeled offline
- A fixed-width four-dot menu icon with a combined warning summary in the panel and an accessible status label
- Clickable Online, Offline, Access, Slow, and Alerts counters for instant fleet drill-down, with persistent selection and tailored empty states
- All Issues filtering that counts each affected machine once even when it has multiple warning types
- Persistent pinned machines plus Issues First, Lowest Health, Ping, and Name sorting in the Fleet view
- Configurable 30-second, 1-minute, 2-minute, or 5-minute refresh intervals
- Per-host visibility controls in a native Settings window; hidden hosts continue monitoring
- DNS-resistant runtime host detection lets the same signed private app identify either managed Mac as This Mac, monitor it locally, and use SSH for the other Mac
- A native machine manager behind the labeled **Settings** footer button for validated add, edit, connection test, visibility, and confirmed removal without editing source code
- Guided Automatic SSH enrollment with a dedicated per-observer key, strict host-identity confirmation, and an explicit advanced full-administrator option for unattended updates and restarts; Fleetlight stores no passwords and never reads or exports the OpenSSH-managed private key
- Persistent 30-day incident timeline for confirmed outages, recoveries, service changes, route changes, disk warnings, and wake results
- Per-machine refresh and on-demand testing of every configured recovery route
- A 0–100 health score combining reachability, availability, resources, services, and fallback-route use
- CSV history export plus quick access to the local Fleetlight data folder
- Wake-on-LAN plus SSH verification for machines with a wake script
- Open SSH through the working route, copy per-host diagnostics, or copy a full fleet diagnosis
- Append-only activity log at `~/Library/Application Support/Fleetlight/activity.jsonl`
- Optional launch at login
- Native SwiftUI `MenuBarExtra`; no Electron or background server

Fleet alerts are disabled by default and can be enabled from the Fleetlight footer. Codex update alerts have their own switch in the Codex dashboard and Settings. Service checks are read-only. A host that is unreachable has unknown service state; Fleetlight does not report its individual services as stopped.

Metric history is retained locally for seven days at `~/Library/Application Support/Fleetlight/metrics.jsonl`. Confirmed events are retained for 30 days at `incidents.jsonl`. The Trends and Events views do not upload telemetry.

Timing is split deliberately: **Ping** is the average network round-trip time from three ICMP packets to the direct SSH target, **Jitter** is the variation between those packets, and **Loss** is the percentage that received no reply. **Ready** measures process start until Fleetlight receives the remote verification marker—opening a pooled SSH channel when a verified connection is reusable, or performing fresh SSH setup and authentication otherwise. Every ten minutes Fleetlight retires active pooled connections and performs a background cold validation, rebuilding a reusable pool only when retirement is confirmed. Manual recovery routes are always cold-tested, so pooling cannot hide a newly broken access path or periodically stall the visible refresh. **Full probe** covers the complete operation, and **Checks** is the time spent after readiness collecting metrics and service state. Network quality is collected independently in parallel with the read-only SSH probe, does not change the probe timings, and does not determine whether a host is online. History written before version 1.4 remains probe-duration data and is not reinterpreted as connection timing; ping history begins with version 1.7 and jitter/loss history with version 1.8.

Udacity Automation stays under the Mac mini in Services. When the toolkit reports the selected review server, Fleetlight shows it alongside the queue state, for example **Queue on · AirSpiros** or **Queue off · Mac mini**. The same detail appears in machine views and the mobile feed. Fleetlight reads the cached health endpoint and warns when that cache goes stale. Older endpoints keep their queue-only labels.

## Monitored services

Each machine lists its own services in `fleet.json`: `tailscale`, `docker`, `plex`, `samba`, `qbit-vpn` or `udacity`. The example fleet uses:

| Machine | Services |
| --- | --- |
| `mac-mini` | Udacity Automation |
| `media-server` | Tailscale, Plex, Samba, qBittorrent VPN |
| `office-pc` | Tailscale |
| `desk-pc` | Tailscale, Docker, Samba |
| `spare-pc` | Tailscale |
| `file-server` | Tailscale, Samba |

## Build and install

```sh
APP_IDENTITY='CodexBar Development' ./Scripts/install_and_launch.sh
```

The signed app is installed at `/Applications/Fleetlight.app`. The installer waits for the previous process and its menu-bar scene to finish closing, atomically swaps the bundle, and verifies the newly launched version. The same signed bundle can be copied to every Mac that runs Fleetlight; each one finds itself in the fleet at runtime.

ChatGPT desktop app updates keep platform trust boundaries intact. On macOS, Fleetlight uses OpenAI's official appcast and verifies the bundle identifier, version, Developer ID team, and complete code signature before an atomic replacement and relaunch. On Linux, it supports the verified `chatgpt` APT package or the `openai-codex-desktop` package supplied by a configured pacman repository. It validates package ownership, official production metadata, candidate versions, and the active version after installation. Fleetlight warns that an Arch system upgrade can change other packages. It runs `omarchy-update -y` on Omarchy and `pacman -Syu` on other Arch installations. It never substitutes a generic download URL. No Automation or Accessibility permission is required.

## Android companion feed

After each reconciled refresh, Fleetlight atomically writes a read-only mobile snapshot to `~/Library/Application Support/Fleetlight/mobile/mobile-feed.json`. A loopback-only server exposes that file at `http://127.0.0.1:8787/mobile-feed.json`; it contains display-ready fleet health but no SSH keys, credentials, commands, usernames, or IP addresses.

To expose that directory only to devices already authorized on the same Tailscale network:

```sh
./Scripts/configure_mobile_feed.sh
```

The script health-checks the local feed, preserves existing Tailscale Serve routes, proxies it under `/fleetlight`, and prints the HTTPS endpoint to enter in the Android app. Configure both Mac observers in Android for automatic freshest-report failover.

Android update control is disabled by default. In Fleetlight Settings, enable **Android control** on exactly one always-on observer, create an eight-digit pairing code, and pair that observer from the Android app while both devices are on the same tailnet. The paired phone can request a lightweight read-only health recheck for one or more machines, a fresh read-only update check, Fleetlight's predefined Codex CLI, ChatGPT desktop app, and Linux OS update workflows, or a confirmed restart for one Linux machine that currently requires it; it cannot send commands, SSH routes, package names, or credentials. A health recheck runs the same live probes as the Mac interface and publishes one new mobile snapshot; an Offline result is a successful fresh observation, not a failed control job. A live update check additionally refreshes installed versions, the npm Codex CLI release, OpenAI's macOS appcast, and configured Linux package sources, then publishes a new mobile feed. Checks are asynchronous and idempotent, cannot overlap maintenance, and never install, update, or restart anything. Every maintenance request shows the exact target machines for confirmation, is deduplicated by request ID, and continues sequentially on the Mac if the phone disconnects. Before an Android-requested restart, Fleetlight rechecks the live Linux reboot flag and never reboots if that check is cleared or inconclusive. Linux updates never reboot a machine automatically.

## Verify

```sh
swift run FleetlightSelfTest
python3 Scripts/test_omarchy_checks.py
codesign -dv --verbose=4 /Applications/Fleetlight.app 2>&1 | rg 'Signature=|Authority=|TeamIdentifier=|flags=0x'
pgrep -fl '/Applications/Fleetlight.app/Contents/MacOS/Fleetlight'
./Scripts/verify_menu_panel.sh
```

The optional panel smoke test uses System Events and therefore needs Accessibility permission for the terminal running it; Fleetlight itself does not.

### Omarchy updates

Omarchy checks include refreshed repository packages, AUR updates, mise tools, and pending migrations. Repository failures are reported as failed checks rather than zero updates. Android receives these results from its Mac controller; an Android app upgrade is not required for this change.

System and ChatGPT updates use `omarchy-update -y` to preserve snapshots, keyrings, migrations and hooks. If Fleetlight detects Omarchy but cannot find the native updater, it stops. A failed or busy native update never falls back to a direct pacman upgrade.

Fleetlight checks noninteractive command access with `sudo -n true` and keeps subsequent sudo calls noninteractive. It leaves sudo policy unchanged and declines reboot prompts. Over SSH it uses a UTF-8 locale for lock checks and looks for a Wayland socket. With no desktop session it skips the shell restart.
