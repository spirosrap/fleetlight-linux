# Fleetlight for iPhone

A native SwiftUI companion for the [Fleetlight](https://github.com/spirosrap/fleetlight-linux) fleet monitor: your computers' health, what needs attention, updates, scheduled jobs and recent events, read from an observer's phone feed. It is the iPhone sibling of [Fleetlight for Android](https://github.com/spirosrap/fleetlight-android) and reads the same feed.

This repository is the public edition. It contains no fleet names, addresses, endpoint defaults, tailnet details, team identifiers or credentials.

## Screenshots

Follow a failed backup from the fleet overview to the computer that needs attention, or browse recent events. These screenshots use a fictional fleet.

<p align="center">
  <a href="docs/screenshots/fleet.png"><img src="docs/screenshots/fleet.png" width="32%" alt="Fleet overview with four computers online, a failed scheduled job and agent quotas"></a>
  <a href="docs/screenshots/computer.png"><img src="docs/screenshots/computer.png" width="32%" alt="Home Server showing the failed backup, hourly reachability, CPU, memory and disk use"></a>
  <a href="docs/screenshots/events.png"><img src="docs/screenshots/events.png" width="32%" alt="Events grouped by day, including updates, a restart and a crash"></a>
</p>

## What's new in 1.3

- A computer’s **Backups** section separates provider restore points, independent copies and archives. Each row shows the date of the saved data and its last successful verification. A later failed attempt appears separately, including on the fleet’s failing-jobs card.
- Requires [configured backup checks](https://github.com/spirosrap/fleetlight-linux#backup-checks) on Linux 0.20 or Mac 5.11. Existing jobs and alerts work with older observers.

## What's new in 1.2

- Alerts that wait. The observer holds a new problem back until it has lasted a few minutes (5 by default, set in Fleetlight on the observer), so a blip that clears on its own no longer brings a needs-attention and a healthy-again notification. Crashes and out-of-memory kills still alert at once.
- Until then the fleet list shows it in grey under the computer, for example "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min", and a computer that does not answer reads "Retrying connection · since 18:20" and keeps its colour: it is not offline yet. A computer's page lists each problem being watched with how long it has been seen, and how long the observer waits before alerting.
- A problem that cleared before it alerted is a grey brief event in Events, under All only. It never notifies and is not counted as a problem, here or on the widget.
- Settings › Alerts says how long alerts wait, and on which observer that is set.
- It needs an observer running Fleetlight for Linux 0.18 or Fleetlight for Mac 5.9 or newer. With an older observer the app alerts as before.

## What's new in 1.1

- Every computer's operating system release, and whether the system has something to install, Macs included: for example "macOS 27.3 · Up to date", "Omarchy 4.6.1 · Omarchy 4.7.0 ready" or "macOS 27.3 · macOS 27.3.1 needs you". Green is up to date, blue is on its way (macOS or Fleetlight installs it, or a restart finishes it), amber needs you.
- The fleet list shows it under each computer's name. A computer's page shows the release, what is waiting, who installs it, each update by name, whether a restart is needed and when it was checked.
- The Updates tab has an Operating systems section: how many computers need a system install, then every computer, those with something to install first. Tap one to open it.
- It needs an observer running Fleetlight for Linux 0.17 or Fleetlight for Mac 5.7 or newer. With an older observer the app shows the operating system as before.

## Highlights

- **Fleet**: an overview with one arc per computer round a light, how many are online, what needs attention, computers offline, updates and restarts waiting; agent quota for Codex, Claude and Cursor, with each window's reset time on a tap; watched websites; and a card for every computer with CPU, memory and disk, temperature, battery, who is using it, and its reachability over the last day by the hour. Problems come first. Search, and filter by issues, macOS or Linux.
- **A computer's page**: what needs attention; CPU, memory, disk and swap with their sizes; temperature, battery and fan; system, kernel, uptime and network; activity; pressure; every mounted disk; the busiest and largest programs; crashes with what they were running, where they were started and how they ended; out-of-memory kills; scheduled jobs with their schedule, next run, last result and why a failed run failed; every tracked application with whether an update is on its way; Linux packages waiting and held back; services and failed units; memory and disk over the last day; recent events; and a share sheet summary.
- **Scheduled jobs** (with Fleetlight for Linux 0.15 or newer): failing jobs across the fleet at the top of the Fleet tab, and every job on each computer's page.
- **Updates**: the observer's software table in brief (not updating and why, on the way, waiting for a publisher, installed lately), updates in progress, and Linux packages and restarts per computer.
- **Events**: problems, recoveries, crashes, installs and restarts grouped by day, with filters. Tap one to open the computer.
- **Alerts**: with Alerts on, the app checks the feed in the background when iOS lets it and notifies you when a computer has a new problem, or when one that is normally always on goes offline. A laptop that sleeps never alerts for being away, numbers moving inside a problem do not repeat it, and the notification goes away once the computer is well. The rules are the Android app's.
- **Home-screen widget** in three sizes, and on the lock screen: how many computers are online and which need attention, and with more room what is waiting, every computer by name with a dot for its state, agent quota, the busiest computer and the latest events. It says so when its figures are old.
- Up to four HTTPS feed addresses (Linux or Mac observers). The app shows one live observer and moves to another only when that one stops answering or falls more than 150 seconds behind. The last good feed is kept, so the app opens with it and says how old it is.
- Light, dark or system appearance in the Fleetlight palette.

Fleetlight for iPhone is read-only: it cannot start updates or restarts.

## Requirements

- iOS 17 or newer.
- An observer publishing the phone feed over HTTPS. With [Fleetlight for Linux](https://github.com/spirosrap/fleetlight-linux) turn on Settings › Monitoring › Publish a feed for the phone app and put a proxy in front, for example `tailscale serve --bg --set-path /fleetlight http://127.0.0.1:8787/fleetlight`. The address is then the computer's Tailscale HTTPS name followed by `/fleetlight/mobile-feed.json`, reachable while the iPhone's Tailscale is on.

## Add a feed

Open **Settings**, enter the complete HTTPS address and choose **Add and refresh**. HTTP addresses, addresses with a user name or password, and fragments are rejected.

A link can propose addresses too. Repeat `endpoint` for fallbacks:

```text
fleetlight://configure?endpoint=https%3A%2F%2Fobserver.example%2Fmobile-feed.json
```

The app always asks before a proposed address is saved or contacted. No address is built into the app; addresses and the last feed stay on the iPhone.

## Build and install

Builds on a Mac with Xcode 16 or newer (made with Xcode 27). The project is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`); the generated `Fleetlight.xcodeproj` is not kept in the repository.

1. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your Apple developer team and a bundle identifier of your own. The widget gets `<bundle identifier>.widget` and both share the app group `group.<bundle identifier>`.
2. Connect and unlock the iPhone, with Developer Mode on.
3. Run `scripts/build-device.sh`. It generates the project, builds a signed release with automatic signing, and installs it.

A free Apple ID (Personal Team) is enough: local notifications, background refresh, the widget and its app group all work. Apps signed by a free team stop opening after seven days and need building again, and a free team can have three of its apps on a device at a time.

## Test

The app's logic (reading the feed, choosing an observer, the alert rules, the widget's layout and the wording) lives in the `FleetlightCore` Swift package, which has no UI and builds on macOS, iOS and Linux:

```sh
cd FleetlightCore && swift test
```

The tests read `Fixtures/demo-feed.json`, the feed of Fleetlight for Linux's fictional demo fleet; `Fixtures/system-updates-feed.json`, a fictional fleet as a Mac observer publishes it with one computer in every system update state; and `Fixtures/alert-hold-feed.json`, a fictional fleet while its observer holds alerts back, with problems still settling, computers retrying their connection and brief events.

## Privacy and security

- Only HTTPS feed addresses, without credentials, are accepted; requests send no cookies and are not cached by the URL system.
- Addresses, the last feed and the problems remembered for alerts are stored on the iPhone only, in the app's own storage and its app group shared with the widget.
- `scripts/privacy-check.sh` refuses private addresses, home folders, tailnet names, Apple team identifiers and signing material in the repository.

## Related projects

- [Fleetlight for Linux](https://github.com/spirosrap/fleetlight-linux), the desktop dashboard and an observer that publishes the feed.
- [Fleetlight for Android](https://github.com/spirosrap/fleetlight-android).

## License

MIT
