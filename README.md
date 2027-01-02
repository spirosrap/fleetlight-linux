# Fleetlight

Fleetlight keeps an eye on a small fleet of computers over the SSH access you already have: whether each one is up, its disks, services, scheduled jobs and backups, what needs updating, and what happened while you were away. Checks are read-only; updates and restarts run only when you ask, or when you turn on automatic updates.

![Fleetlight for Linux, with fictional demo computers](linux/docs/screenshot.png)

| Folder | App | Version |
| --- | --- | --- |
| [`linux/`](linux) | **Fleetlight for Linux**, a GTK4/libadwaita dashboard. It can publish a feed for the phone apps. | 0.20.0 |
| [`macos/`](macos) | **Fleetlight for Mac**, a menu-bar app and dashboard. It publishes the same feed. | 5.12.0 |
| [`android/`](android) | **Fleetlight for Android**, a read-only companion with a home-screen widget, fed by either desktop app. | 1.22.0 |
| [`ios/`](ios) | **Fleetlight for iPhone**, a SwiftUI companion with a widget, fed by either desktop app. | 1.3.0 |

Each folder builds on its own and has its own README, tests and privacy check. The desktop apps share one read-only probe: `linux/fleetlight/probe.py`, embedded in the Mac app by `macos/Scripts/sync_shared_probe.sh` (its CI fails if the two differ). The phone apps read the feed format both desktop apps write.

CI runs per folder, only when that folder changes. A repository-wide privacy check (`scripts/privacy_check.py`) refuses private addresses, home paths, keys and runtime files anywhere in the tree. Screenshots and test fixtures use made-up machines.

The four apps used to live in separate repositories (fleetlight-linux, fleetlight-macos, fleetlight-android, fleetlight-ios). Their histories are kept here, each under its folder.

MIT licensed. See [LICENSE](LICENSE).
