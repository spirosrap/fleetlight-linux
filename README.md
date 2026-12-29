# Fleetlight for Linux

A native GTK4/libadwaita dashboard for your computers. Monitor Linux and macOS hosts from a Linux desktop, using the SSH access you already have.

Hosts marked `"local": true` refresh CPU use, memory, disk space, temperature, fan status, battery charge and uptime every two seconds. On Linux this lightweight refresh reads kernel files directly without launching commands. Full host checks, services and installed software retain the configured `refresh_seconds` interval (60 seconds by default); release checks and history writes keep their existing schedules. This applies to the current computer on every Linux installation configured with a local host.

![Fleet overview in dark mode, with fictional demo computers and agent quota](docs/screenshot.png)

All screenshots use fictional demo data. The parallel update view shows three simulated installers running on different computers.

**Light theme**

![Fleet overview in light mode](docs/screenshot-light.png)

**Computer details**

![Computer details with circular gauges, interactive resource history and top processes](docs/screenshot-computer.png)

**Software on every computer**

![The Software page: each program's installed version on each computer, with updates on the way, waiting on a publisher, or not happening](docs/screenshot-software.png)

**Backups and other scheduled jobs**

![The Scheduled jobs page: a failing nightly database dump with its reason, two jobs running (one much longer than usual) and each computer's custom jobs with their schedule, next run and last result](docs/screenshot-jobs.png)

**What happened, by day**

![The Timeline page: problems, crashes with what the program was running, installs and restarts across the fleet, with a marker at the moment you left the computer](docs/screenshot-timeline.png)

**Three simultaneous updates**

![Three computers updating concurrently, with their phases and the Stop queued updates control](docs/screenshot-parallel-updates.png)

## Version 0.20.0

- **Scheduled jobs → Backups** shows provider restore points and independent copies separately. Failing checks keep their place at the top. Open a computer to see its check history and alert settings.
- The snapshot timestamp, last successful verification and most recent attempt have separate labels. A failed check retains the previous dates. Android 1.22 and iOS 1.3 show the same information from Linux 0.20 or Mac 5.11.

### Backup checks

To opt in, create `~/.config/fleetlight/backup-checks.json` on the computer running the checks. Each key is an existing systemd service or scheduled launch agent label. Use display names suitable for your observers and phones.

```json
{
  "cloud-check.service": {
    "name": "Cloud restore point",
    "kind": "provider",
    "file": "my-monitor/status/cloud.json",
    "maxAgeHours": 28
  },
  "disk-check.service": {
    "name": "External drive",
    "kind": "copy",
    "file": "my-monitor/status/disk.json"
  }
}
```

The monitor writes a small JSON receipt below `~/.local/share/` in the form `monitor-name/status/check-name.json`. Use regular files owned by the account running the probe. Keep the configuration and receipts private. Supported kinds are `provider`, `copy`, `source` and `archive`.

```json
{"ok":false,"latest":1796000000,"verified":1796002400,"checked":1796200000}
```

Timestamps are Unix seconds. `latest` is the backup time. `checked` is the most recent verification attempt. On success it supplies the verification time. On failure keep the previous backup time and the optional `verified` time of the last successful check. A missing receipt or pending first backup cannot show as verified. Set `maxAgeHours` to match the monitor’s deadline if it has one. The existing job result and alert settings still control notifications.

The optional `scheduledJobs[].backup` object in the phone feed contains only `kind`, `status` and the available dates `backupAt`, `verifiedAt`, `checkedAt` in UTC. The collector never forwards receipt paths or arbitrary receipt text.

## Version 0.19.0

- **Udacity Automation** shows the queue state and selected review server in Services and the Android feed. A paused queue is healthy. A stale cache, an unhealthy running queue or an unavailable status endpoint still raises a warning.

## Version 0.18.0

- Alerts wait to be sure. A new problem notifies, turns its computer amber and reaches the history and the phone feed only once it has lasted the alert delay: 5 minutes unless Settings › Monitoring › *Alert after a problem lasts* says otherwise (Right away, 1, 3, 5, 10 or 15 minutes). Crashes and out-of-memory kills still alert at once, and problems already there when Fleetlight starts are not treated as new.
- Until then the computer's row says *Watching: …* and its page has a *Not alerting yet* section with how long each problem has been seen.
- A connection that fails is tried once more inside the same check. A computer that still cannot be reached reads *Retrying connection* and is shown from its last good check until the delay runs out; only then does it go offline.
- Problems that clear before they alert are kept in the timeline as quiet entries (*Cleared after 2 min, before it alerted*), one row per problem and day, under Problems.
- The phone feed carries `alertHoldSeconds`, each computer's `settling` problems and `reachability`, and `brief` events, so the phone apps show the same and never notify for them.

## Version 0.17.2

- Mac crash counts, alerts and new timeline entries exclude reports that macOS marks as simulated or non-fatal. Fleetlight uses the report's timestamp when available so touching an older file cannot trigger a new crash alert.

## Version 0.17.1

- Fleetlight can recognize disk waits from a dedicated Samba Time Machine share. During a backup, the Pressure row still shows the measured wait and names Time Machine. If another share is connected, a user or ordinary service is also held up, or the backup cannot be verified, the usual disk alert rules still apply. The desktop and phone feed use the same decision.

## Version 0.17.0

- **Every computer's system, Macs included.** The Software table's **System** column now covers Macs: Fleetlight asks each Mac's own Software Update, once an hour, what it would install. A Mac with nothing to install reads **Current**. A macOS release that is waiting shows by name, such as **macOS 27.3.1**. It is **on the way** when the Mac is set to install macOS updates by itself. Otherwise it is under **Not updating**, with the reason "Install it from Software Update on the Mac". Fleetlight never installs macOS updates. A Mac's page has a **macOS updates** section listing each update and whether it restarts the Mac.
- Linux System cells name the installed release, such as "Omarchy 4.6.1 · Linux packages are up to date". When the waiting packages include a new Omarchy release, the cell and the computer's page say so: "Omarchy 4.7.0 comes with the waiting packages".
- The phone feed gives every computer a `systemUpdate` entry: the release, the state (`current`, `available`, `restart`, `blocked` or `unknown`), whether something installs it without you (`automatic`, `installer`), the count, the new release, the update titles and when it was checked. Fleetlight for Mac 5.7, Android 1.20 and iPhone 1.1 show it.

## Version 0.16.7

- **Custom jobs** groups schedules configured on each computer, whoever set them up. The Android feed now identifies custom jobs and stopped timers. Existing alert preferences still apply.

## Version 0.16.6

- A past Mac application crash alone no longer sets the phone's live machine status to **Needs attention** or triggers a host alert. This keeps Linux and Mac observers in agreement. The crash stays in **Stability** and **Events** in the Linux feed. Desktop alerts, failed services and out-of-memory warnings are unchanged.

## Version 0.16.4

- A package check on a Debian or Ubuntu computer no longer fails when it meets another refresh of the package lists, such as the Fleetlight Mac observer's hourly check or apt's daily timer. `apt-get update` doesn't wait for that lock, so the ChatGPT repository check and the system package check now wait up to about 45 seconds for it, instead of greying out ChatGPT with "Package repository metadata could not be refreshed".

## Version 0.16.3

- When a new Tailscale is out but the computer's package repository doesn't have it yet, the Software page now says whose packages are behind and what they still offer ("1.106.4 is released · Omarchy's packages still offer 1.104.7"). Omarchy installs from its own frozen copy of the Arch repositories, so a release can wait days after Arch has it. The version offered is read from the cached package lists, without going online.
- A program updated outside Fleetlight shows its new version on the Software page as soon as the next minute's check sees it, instead of after the next release check (up to 15 minutes later).

## Version 0.16.2

- On The X Subscription, Grok and Cursor draw on one weekly pool, so the card read through Cursor's sign-in is now named **Grok** for such an account, with a tooltip saying the pool is shared with Cursor. A Cursor plan of its own keeps the Cursor name. The setting is now Show Cursor or Grok.

## Version 0.16.1

- The Google AI card names the subscription ("Google AI Pro", "Google AI Ultra"), narrowing to "AI PRO" and then "PRO" on a narrow card. agy reports the tier when it opens a session over the Agent Client Protocol, so Fleetlight opens one every six hours, reads the tier and has agy delete that session again (`agy conversations clean`, by its exact id), leaving the conversation list as it was.
- **Google AI billing day.** Google reports no renewal date, so Settings › Agent quota has a Google AI billing day (`google_billing_day` in `fleet.json`, a day of the month like Claude's), and the card then says when the plan renews.

## Version 0.16.0

- **Google AI quota.** A fourth agent card shows a Google AI subscription's allowance as the Antigravity CLI (`agy`) reports it: the Gemini models' 5-hour and weekly windows, with the Claude and GPT models Antigravity also offers folded into the same two rows as a second bar and percentage, so the row of cards keeps its height. A window nothing has used yet shows no reset time. It is read with `agy usage` every five minutes, without leaving a log file behind, and is off until you switch on Settings › Agent quota › Show Google AI (`"google": true` under `agents`). agy does not report the subscription's tier, so the card names no plan.
- Where a model's own share of a window is level with the window, the bar now keeps the window's colour on top.

## Version 0.15.2

- Claude Code updates follow Claude Code's own release channel, the one its built-in updater and installer read. npm's `latest` tag can trail it by days (2.1.339 sat under `next` while npm still named 2.1.337), so Fleetlight held every computer one release back while Claude Code itself kept saying an update was available. npm is now read only when that channel can't be.

## Version 0.15.1

- Cursor's plans are sold as tiers of The X Subscription (with Grok, Grok Bot and X) since October 2026, and for an account on it Cursor names only the tier. The agent quota card said "Premium", which read as the old X Premium; it now says "X Subscription Premium" (likewise Plus, Super and Ultra), and narrows to the tier when space is short. Plans bought before the change keep their own names and prices.

## Version 0.15.0

- **Scheduled jobs.** A new page (Ctrl+J) lists the jobs that run on a schedule across the fleet: systemd timers on Linux, the system's and the ones in your user session, and on a Mac the scheduled agents in `~/Library/LaunchAgents`. Each job shows its schedule in words ("Daily at 03:30", "Sundays at 04:30", "Every 6 h"), when it runs next, and how its last run went: when it ended, how long it took, or for a failure the exit status, how many runs in a row have failed, when the last good run was, and the line of its output most likely to say why ("Your data directory is invalid."). A job running far longer than it usually takes (three times as long, and half an hour more) is marked, without an alert. Failing and running jobs come first; custom jobs follow by computer, and the jobs that come with the system are a click away.
- **A failed scheduled job is a problem.** A backup that stops working used to be one line in a computer's list of failed units; now it puts the computer on the attention list and sends one notification, worded the same until the job succeeds again. A failure more than a week old is listed without an alert, as is a job that runs every few minutes until it has failed twice in a row. A job running again after a failure shows as running, not failed; it is a problem again only if that run fails too (jobs that run every few minutes stay a problem through their runs, or they would alert at every run). Each computer's page lists its jobs with a **Warn when it fails** switch, kept in the computer's `quiet_jobs` list.
- Runs are read from the journal: eight days of them for jobs that run daily or less often, a few hours for frequent ones, and for a failing job back to its last good run. Only custom jobs and failed ones are read; the rest is what systemd itself reports, so a check stays quick (0.1 to 0.4 s per computer here). A Mac reports each agent's last exit status; its last run is when it last wrote its log.
- The phone feed carries custom jobs and failed jobs on each computer (`scheduledJobs`), with home folders and addresses removed as elsewhere.

## Version 0.14.1

- A scheduled copy onto a slow disk no longer raises "Disk I/O stalled". On an otherwise idle computer one low-priority job waiting on its disk stalls "all tasks", because it is the only task there is. When the stall crosses the limit Fleetlight now reads who is waiting, per service, mounted disk and login session. If a low-priority job (nice 10 or more) is running and no session or ordinary service waits on the disk for a tenth of the minute, the Pressure row still shows the figure and says "Only background work is waiting" with the job's name, and no alert is raised. Anything else held up beside the job alerts as before.

## Version 0.14.0

- **Timeline.** A new page (Ctrl+T) lists what happened across the fleet, by day, for the last two weeks: problems that began and cleared, crashes, installs, restarts, and computers that went away and came back. The same thing repeating on one day is one row with a count, and a release installed on several computers is one row naming them. Filter by kind or by computer; select a row to open that computer.
- **While you were away.** When you come back to this computer after a quarter of an hour or more (it was locked, its displays were off, or it was asleep), the overview says in one line what happened meanwhile (new problems, crashes, updates installed, restarts), and the Timeline marks the moment you left. The line stays for two hours or until dismissed.
- **Crashes say what crashed.** Each crashed program on a computer's page now shows how it stopped, what it was running and where it was started from (a login session, or the service it ran in), read from the journal's own record of the crash. One program doing two different things is listed as two. A copy button puts the crash in the clipboard as text.
- The phone feed carries the crash causes, the Timeline's crashes, installs and restarts as events, and whether each computer is usually online (it answered at least nine checks in ten over the past week), which Fleetlight for Android 1.18 uses to decide whether a computer going away is worth an alert.

## Version 0.13.2

- An Omarchy computer left at its login screen no longer collects two quickshell crash reports with every update. Version 0.11.2 hands Omarchy's update the desktop session's display; with nobody logged in there is none to hand over, and the update's shell restart aborted and then waited a minute for a shell that could not start. Fleetlight now skips that restart for the run when no desktop session is open.

## Version 0.13.1

- On Linux a program's memory is now what its processes hold alone, with the part they share counted once. A browser runs dozens of processes that all map the same program file, and adding up their sizes counted that file once per process: the Top memory list and the "memory grew" warning could show about twice what the browser really held.

## Version 0.13.0

- The phone feed carries what the app's pages show, so the [Android companion](https://github.com/spirosrap/fleetlight-android) (1.17.0) can show it too. For each computer: CPU in use, temperature, fan, battery, swap, uptime, kernel, who is using it, pressure, storage, the busiest and largest programs, crashes and out-of-memory kills, failed units, every tracked program with its verdict from the Software table, the names of the packages waiting to be installed and the ones held back, and reachability over the last day by the hour.
- Beside the computers the feed now has the agent quota cards (remaining allowance, each window's reset time, plan and renewal), the watched websites, the Software page in brief (not updating, on the way, waiting for a publisher, recently installed) and the updates and restarts in progress.
- As before, addresses, account names and home folders are left out. The Activity rows say that a desktop is unlocked or that SSH terminals are open, never whose or from where; websites travel by name, without their addresses.
- Every addition is optional to a reader: an older phone app ignores what it does not know, and the feed's schema number is unchanged.

## Version 0.12.0

- **Software**, a new page under Fleet overview (Ctrl+S): one table with every program on every computer. Each cell is the installed version; under each program's name is its newest release. A version that is behind is marked by what will happen to it: an update on the way, waiting for a publisher (released, but the distribution or the App Store does not offer it yet), or not updating. Selecting a version opens that computer.
- Under the table the same facts are grouped in words: what is not updating and why, what is on the way (with an Update now button), what is waiting and on whom, and what the fleet installed lately, one line per release with the computers that took it.
- An update that is not going to happen is now a problem Fleetlight raises itself. An installation it cannot update ("requires a manual update"), an application the account cannot replace, or a release still waiting six hours after it appeared with automatic updates on, puts the computer on the attention list and sends one notification, worded so it is not sent again at every check. Twice this week Claude Code stopped updating on four computers and the only sign was a quiet line on each computer's page.
- Tailscale is tracked: its version on each computer against Tailscale's stable release, and where its updates come from (Linux packages, the Mac App Store, or Tailscale's own updater). Fleetlight does not install it; the page says whether the newer release is coming with the next package update or whether the channel has not published it yet. It has a row on each computer's page too.
- The Software entry in the sidebar sums the table up in a line and carries a badge when something is not updating.

## Version 0.11.4

- Omarchy 4.6.0rc3 moved its account dispatchers from `~/.local/share/omarchy/agent-accounts/bin` to `~/.local/state/omarchy/agent-accounts/bin`. Fleetlight knew the folder by its full path, so it took the dispatcher for the installation again and Claude Code stopped updating on those computers ("This installation method requires a manual update"). The folder is now known by the end of its path, the way Omarchy's own scripts pick it out, wherever it is kept.

## Version 0.11.3

- The "memory grew" warning was announcing ordinary use as a leak: a browser restoring its tabs, or a language model being loaded, on a computer with most of its memory free. Two conditions now have to hold as well. The growth is still going, with each third of the hour carrying a share of it, where a restore or a load jumps once and then holds. And it matters: at that pace the computer's free memory would be gone within three hours.
- That warning was also worded afresh at every check ("in 46 min", "in 48 min"), and each new wording counted as a new problem, so a notification arrived every minute. It is now worded once and stands until the program has grown another 1 GiB.

## Version 0.11.2

- Omarchy 4.6 restarts the desktop shell at the end of an update behind a still of the screen. A Fleetlight update arrives over SSH, where there is no display, so that cover aborted on start and so did Quickshell's crash reporter: two "quickshell crashed" reports on the computer after every update, with the desktop itself untouched. The system update and the ChatGPT desktop update now hand `omarchy-update` the desktop session's own display, so the cover works as it does for an update started at the computer.

## Version 0.11.1

- Omarchy 4.6 puts account dispatchers named `claude`, `codex` and `grok` first on `PATH`; they choose the subscription account and then run the real program. Fleetlight took the dispatcher for the installation, called it unknown and stopped updating Claude Code and the Grok CLI on those computers ("This installation method requires a manual update"). Checks and updates now look past the dispatchers at the program they run.
- The Claude Code updater finds `claude` the way the check does, with the `PATH` the job was started with; the worker's own puts `~/.local/bin` first. On a computer moved from the native installer to mise, the forgotten native copy was updated in place of the one a terminal runs, so the job reported success and the same release was offered again.

## Version 0.11.0

- The Antigravity CLI, OpenCode and the Grok CLI are now installed where they are missing, the way the Claude CLI already was. A computer without one lists it as an available update, and automatic updates install it. Where mise already lists the tool (Omarchy) it is installed through mise; elsewhere the publisher's official installer runs: `antigravity.google/cli/install.sh`, `opencode.ai/v2/install` and `x.ai/cli/install.sh`, the last two pinned to the release Fleetlight checked.
- The Antigravity CLI is left alone on an x86 computer whose processor lacks the `pclmul` feature it is built for (a 2008 Core i7 920, for one): Google's program cannot start there. The row says so, and nothing is installed or run.

## Version 0.10.1

- x.ai's Grok CLI (`grok`, Grok Build) joins the command-line agents Fleetlight keeps current, with its own row, an **Update all Grok CLI** button and a place in automatic updates. Releases come from x.ai's stable channel. A copy from x.ai's installer (`~/.grok/bin/grok`) is updated with `grok update --version <release>`, a mise copy through mise. As with the others, it is updated where it is installed and not installed elsewhere.

## Version 0.10.0

- Two more command-line agents are kept current beside Codex CLI and Claude CLI: Google's Antigravity CLI (`agy`) and OpenCode. Each computer's page lists the installed and latest release with an **Update** button, the overview has **Update all Antigravity CLI** and **Update all OpenCode**, and automatic updates include both.
- Both are updated where they are installed and never installed elsewhere. A copy from the tool's own installer (`~/.local/bin/agy`, `~/.opencode/bin/opencode`) is updated with its own `agy update` or `opencode upgrade`; a mise copy is updated through mise. An OpenCode distribution package is left to the Linux packages update.
- On Omarchy, mise lists both tools without downloading them until their first use. Those computers read "Not installed · mise downloads it on first use", and checking never runs the command, which would start that download.
- Grok Bot is found on Macs (`Grok Bot.app`), where it used to read "Not installed", and Fleetlight installs new releases there itself, also automatically. The download comes from x.ai's official release; the app must be that release, signed by the same developer and notarized by Apple, and the previous app is put back if the new one fails those checks. An open Grok Bot is closed and reopened.

## Version 0.9.0

- Fleetlight can publish the fleet's status for the [Android companion](https://github.com/spirosrap/fleetlight-android), in the same feed format as the Fleetlight Mac observer, so the phone no longer needs a Mac running. Turn on Settings › Monitoring › Publish a feed for the phone app (or `"mobile_feed": true`), then see [Phone feed](#phone-feed). The phone already uses whichever of its configured observers answers with the newest snapshot, so a Linux computer and the Macs can stand in for one another.
- A dismissed crash no longer writes a status event on every check. The event history compared the bare check results with what the window shows, so a computer with dismissed crashes logged the same line once a minute.

## Version 0.8.11

- A Mac no longer reports "Out of memory: a program was killed" every night. macOS gives some of its own background helpers a small memory limit of their own and ends them when they pass it; Spotlight's nightly indexers (`knowledgeconstructiond`, `spotlightknowledged.updater`) do so at 17 to 40 MB with gigabytes free, and macOS files the same report as for a real shortage. Fleetlight now reads why each program was ended and counts only the kills made because the computer was short of memory.

## Version 0.8.10

- A laptop's page shows the battery's temperature beside its charge, for example "81% · not charging · 47 °C". A lithium pack refuses to charge when it gets too hot (about 45 °C), which otherwise looks like a charger fault. The value comes from the kernel's `temp` attribute of the battery. Laptops whose firmware keeps it only in the embedded controller can publish it, in the same unit (tenths of a degree Celsius), in `/run/battery-temperature/<battery name>`, for example `/run/battery-temperature/BAT0`.

## Version 0.8.9

- Flatpak updates are installed automatically every time, not only the first time. Flatpak runtimes have no version number, so after one build of a runtime had been installed automatically, every later build looked like the one already done and was left as "1 package updates" until Fleetlight restarted (first seen with `org.gnome.Platform`, which Flathub rebuilds almost daily). The check now reads each Flatpak update's build, which also appears under What changed.

## Version 0.8.8

- An AUR package that can't be installed no longer fails the whole system update or leaves the computer on "needs attention". This happens on Omarchy when the AUR, which follows Arch, asks for a package that Omarchy's stable repositories don't carry yet (first seen with `python312` needing `openssl-3`). The check now looks up each pending AUR package's dependencies and holds back the ones nothing can supply. The computer's page lists them under Linux updates with the reason, and they are installed by themselves once the dependency arrives.
- An AUR package that fails to build during an update is set aside and the update runs once more without it, so the other packages and Omarchy's boot check still complete. It is tried again after 1, 2, 4 and then every 7 days, or as soon as the AUR publishes a new version.
- A failed automatic update is never abandoned until Fleetlight restarts. Network and download failures still retry after 30 minutes, 2 hours and 6 hours, then daily; other failures retry after 6 hours, then daily. Only failures a person has to fix (a modified ChatGPT installation, an unsupported installation, a failed rollback) are left alone.

## Version 0.8.7

- A system update that fails because a downloaded package doesn't pass its integrity check (`invalid or corrupted package`, apt `Hash Sum mismatch`) runs the installer once more straight away. This happens when a repository republishes a package under the same version: pacman removes the bad file, so the second run downloads the new one. If that fails as well, automatic updates try again after 30 minutes, 2 hours and 6 hours instead of waiting for Fleetlight to restart.

## Version 0.8.6

- Codex and Claude CLI updates on mise installations no longer fail while mise's versions host lags a new GitHub release. When mise can't find the release that way, the update retries directly from GitHub. If that fails too, automatic updates try again later instead of waiting for Fleetlight to restart.

## Version 0.8.5

- A restart no longer sits on "Updating" until the computer is back, blocking every check and every other restart in the meantime. Scheduling a restart makes the computer refuse new SSH logins (`/run/nologin`), so the receipt now comes back on the connection that requested it.
- A restart job that gets no answer for 10 minutes is closed with a message instead of holding up the fleet indefinitely.

## Version 0.8.4

- Automatic updates that fail because of the network or a stalled mirror (`failed retrieving file`, `Operation too slow`, apt/dnf fetch errors, repository refresh failures) are retried after 30 minutes, 2 hours and 6 hours. Installer failures are still not repeated until Fleetlight restarts or automatic updates are toggled.
- A computer's update check is re-run as soon as its package manager has finished a transaction that came after the last check (for example a manual `omarchy-update`), instead of waiting up to 15 minutes.
- "Restart required" now detects a replaced kernel on Arch systems with `kernel-modules-hook`, which keeps the running kernel's modules directory: the directory no longer belongs to the installed kernel package.

## Version 0.8.3

- "What changed" remembers whether you closed it. The choice applies to every computer's page and survives restarts (`~/.local/state/fleetlight/ui-state.json`); a finished update no longer reopens it. Until you toggle it, it opens only when there are changes to list.

## Version 0.8.2

- The Claude CLI is found again on computers that add `~/.local/bin` to `PATH` only for interactive shells (the Mac mini's `.zshrc`). The lookup tries the login shell, then the interactive shell, then the native installer's `~/.local/bin/claude`. Since 0.7.2 stopped leaking the Codex check's `PATH`, such computers showed "not detected".

## Version 0.8.1

- Crash alerts can be dismissed: **Dismiss crashes** in a computer's Needs attention card (or **Dismiss** on its Crashed programs row) acknowledges every crash and out-of-memory kill so far. The dismissal is saved on this computer and survives restarts; any later crash alerts again.

## Version 0.8.0

- **Activity**: each computer page says who is using it: the desktop session (locked, unlocked, displays off, idle time where the desktop reports it), a Moonlight client streaming from Sunshine (read from Sunshine's log), VNC, RDP or Screen Sharing viewers, and interactive SSH terminals. Fleetlight's own scripted SSH checks are not counted. The overview card shows it in place of "Healthy", and restart confirmations, single or batch, name computers that are in use.
- **Stability**: programs that crashed since boot (systemd-coredump on Linux, crash reports on macOS), out-of-memory kills (the kernel's `oom_kill` counter, Jetsam reports on macOS) and error-level journal messages grouped by program. A crash in the last 24 hours and a new out-of-memory kill raise an alert; logged errors are shown but never alerted, since most computers log harmless ones.
- **Pressure**: Linux pressure stall information (PSI) for CPU, memory and disk I/O, and macOS's memory pressure level. Alerts: memory fully stalled ≥10% of the last minute (thrashing), disk I/O fully stalled ≥30% (unless only low-priority work or a verified Time Machine backup is waiting), CPU waiting ≥80% of the last 5 minutes, or critical memory pressure on a Mac.

## Version 0.7.2

- Automatic updates no longer stall behind one computer whose update keeps reporting success while the next check still lists it. A release that was already installed automatically is not tried again until a newer one appears, so Linux package updates queued after it get their turn.
- The Claude CLI version is read with the computer's normal `PATH`. The Codex check used to leave `~/.local/bin` in front, so mise's `claude` wrapper ran an older native install there and reported its version.

## Version 0.7.1

- When the tray disappears, Fleetlight waits 20 seconds for it to come back before showing its window. `omarchy-update` restarts the bar, which used to pop the hidden window up on whichever monitor had focus.

## Version 0.7.0

- A stopped service gets a **Restart** button on the computer's Services card: it resets and restarts the systemd unit (user units directly, system units through passwordless `sudo -n systemctl`) or kickstarts the launchd job on a Mac, waits a few seconds and reports whether it runs again.
- Memory-backed filesystems (this user's `/run/user/<uid>`, `/tmp` and `/dev/shm`) are listed under Storage once half full and raise an alert at 90%, before a runaway log can make updates fail with "no space left on device".
- A program whose memory grows steadily for 45 minutes or more (by at least 1 GiB and half its size, to 15% of the computer's memory) is listed under **Needs attention**, such as `fseventsd memory grew from 1.0 GB to 4.3 GB in 55 min`.

## Version 0.6.0

- Services can be systemd user units (`user:<unit>`, such as Sunshine), launchd job labels on a Mac, `port:<number>` or an `http(s)://` address, all checked on the computer itself. Rows show a short name (`Sunshine` instead of `app-dev.lizardbyte.app.Sunshine.service`).
- A service that was running before a package update or restart and stops soon afterwards is reported as stopped since that update, naming its time and the upgraded packages (the likely one first), on the computer's Services card, under **Needs attention** and in the notification. Updates run by hand count too; Linux reads the pacman or dpkg log.
- A **Restart…** button on each online Linux computer's page restarts it on request, then verifies it came back on a new boot.
- Grok Bot is listed under Applications, with the official x.ai release checked beside the Omarchy package.
- Omarchy computers show their release beside the distribution name.
- Codex installed through mise's command wrappers (mise 2026.10.21 and later) updates automatically again instead of asking for a manual update; never-installed lazy mise tools no longer count as package updates.

## Version 0.5.0

- Circular CPU, memory, disk, temperature and agent quota gauges, a fleet health ring, and compact resource bars in the sidebar. Quota cards show each usage window and its reset time, and the date the plan renews (Codex and Cursor report it; Claude's is estimated from the subscription's start day unless you set the real billing day of the month in Settings › Agent quota, stored as `claude_billing_day` in `fleet.json`).
- Interactive resource history charts with live, one-hour, six-hour, one-day and one-week ranges, plus availability strips and recent activity. Existing history is migrated automatically.
- More computer details: memory and swap sizes, extra mounted disks, programs using the most CPU and memory, failed systemd units, battery charge and readable Linux fan speeds or ACPI fan state.
- Wake-on-LAN for offline computers using the hardware address from their last successful check. Wake support must be enabled on the computer, and its network must be reachable by broadcast.
- Automatic, dark and light appearance settings, numeric sidebar shortcuts, and notifications when an agent's quota runs low.
- Lower long-running memory use: shared HTTPS certificate contexts, drawing callbacks that let old widgets be released, compact history saved periodically, and live readings that update existing widgets.
- Computers can be reordered: drag them in the sidebar, press Alt+Up or Alt+Down on the open computer, or use the arrows in **Settings › Computers**. The order is saved in `hosts` and no longer forces this computer to the top.
- Fleet updates run on up to three different computers at once, with one installer per computer, independent progress and recovery, and cancellation of queued work. Computer restarts remain sequential.
- The Cursor quota card names the usage window Cursor's plan reports (weekly, daily or an hourly window) instead of a plain period, with the reset weekday like Codex, and keeps the plan renewal date separate. Plans without a named window are unchanged.
- Computers report their Tailscale login state, and a node key that expires within a week (or has expired, or is logged out) is listed under **Needs attention**, matching the Fleetlight Mac observer and the Android app.
- The tray icon is now three linked blue nodes instead of green lines, so it is no longer confused with other green bar-chart tray icons. While updates install, the same icon turns amber.

## Version 0.4.0

- Redesigned as a native libadwaita application: a navigation split view with proper header bars, boxed-list rows, and colours taken from the system theme and accent instead of a fixed palette. Dark mode is preferred but light themes now work.
- New **Fleet overview** landing page with status tiles (online, needs attention, updates available, restarts pending), a clickable card for every computer showing disk, memory and load, a **Needs attention** list, fleet-wide recent activity and the fleet update buttons. Agent quota stays at the top of every page; per-computer pages get the rest of the window back.
- Sidebar rows show a status dot, live disk and memory, the first problem in colour and an issue count. The attention filter is a toggle beside the search field.
- Computer pages show disk and memory trend sparklines from the local history, a CPU card with load per core and temperature, and uptime, hostname, kernel and architecture in the header.
- Desktop notifications when a computer goes offline, a service stops or the problem clears. On by default; **Settings › Desktop notifications** turns them off. Clicking a notification opens that computer.
- Settings is now a preferences page: check interval, notifications, start at login, automatic updates, agent toggles, remove buttons for computers and websites, and the JSON editor under **Configuration file**. **Add computer** gained a **Test connection** button that runs a read-only SSH check before saving.
- Main menu with keyboard shortcuts (Ctrl+R check, Ctrl+F find, Ctrl+Home overview, Ctrl+N add, Ctrl+, settings, Ctrl+? shortcuts, Ctrl+Q quit) and an About window. A banner shows running fleet updates on every page, with **Stop queued updates**.

## Version 0.3.11

- Keep Claude CLI current alongside Codex CLI and ChatGPT. A missing install is offered as an update and automatic updates install it. The official installer is pinned to the release Fleetlight checked.
- Show remaining Claude subscription quota (5-hour and weekly windows) next to Codex and Cursor, using this computer's Claude Code sign-in. Cursor now shows its plan name too. Settings can hide Claude like the other agents.

## Version 0.3.10

- The application update dropdown lists what each installation changed on every computer. Linux includes package upgrades. Macs list Codex CLI, Claude CLI and ChatGPT only. A newly added computer is included automatically. The list stays open while live metrics refresh.

## Version 0.3.9

- Alert when a configured website catalogue stops updating. Add HTTPS JSON status URLs to `sites` in your private configuration; Fleetlight checks them from this computer and shows them under **Needs attention** when the update time is older than usual or the refresh reports a failure.

## Version 0.3.8

- Show the Codex quota reset weekday, date and time next to the remaining-time countdown. Cursor is unchanged.

## Version 0.3.7

- Count Snap, Flatpak, mise and pending Omarchy migrations as Linux updates, matching the Android companion. Those computers now appear under **Needs attention** and **Update all Linux packages**.

## Version 0.3.6

- Optional automatic updates from Settings: Codex CLI, Claude CLI, ChatGPT and Linux packages install as soon as checks find them. Off by default. Computers are not restarted automatically.

## Version 0.3.5

- Show remaining Codex and Cursor quota from this computer’s signed-in sessions. Settings can show or hide each agent.

## Version 0.3.2

- Show CPU temperature in Celsius for Linux hosts with readable Intel/AMD CPU sensors or supported CPU thermal zones. Local readings update every two seconds; remote readings arrive with normal SSH checks. Missing sensors and macOS currently show “CPU sensor unavailable”; no privileged sensor commands are run.

- Refresh local memory, load, disk space and uptime every two seconds with lightweight collection.
- Show the current computer first in the fleet sidebar, preserving the other computers' order.

### Existing features

- A Wayland-native libadwaita application with a fleet overview page, a searchable fleet sidebar, attention filter, keyboard shortcuts and automatic checks.
- Desktop notifications for computers that go offline or recover, and for services that stop; optional and on by default.
- Circular resource gauges, interactive history charts and availability strips on each computer's page.
- Optional automatic Codex CLI, Claude CLI, ChatGPT and Linux package updates from Settings. Off by default; computers are not restarted automatically.
- Show remaining Codex, Cursor, Claude and Google AI quota from this computer's signed-in sessions, with Settings toggles for each agent (Google AI through the Antigravity CLI, off until switched on).
- Direct, concurrent SSH monitoring. The local computer is checked without SSH.
- CPU use, disks, memory and swap, uptime, temperature, fan status, battery charge, top processes, failed systemd units, configured services and application versions.
- Installed/latest application versions and in-app Codex CLI, Claude CLI and ChatGPT update buttons, including remote Apple Silicon Macs. Grok Bot (the Omarchy `grok-bot` package on Linux, `Grok Bot.app` on a Mac) is listed against the official x.ai release. On Linux it updates with the Linux packages, and the row says when x.ai has published a version Omarchy has not packaged yet; on a Mac Fleetlight installs the release itself.
- Fleet-wide Linux package updates and confirmed restarts, with new-boot verification.
- Durable update jobs with progress, verification and reconnect recovery.
- Per-service **Warn when stopped** preferences for optional services.
- Scheduled jobs (systemd timers, Mac launchd agents) with their schedule, next run and last result, and an alert when one fails, with a **Warn when it fails** switch per job.
- A local history of status and service transitions, with recent changes on each computer's page.
- Optional HTTPS website freshness checks for small JSON status documents, with **Needs attention** alerts when the catalogue is older than usual.
- Explicit terminal, SFTP and copy-diagnostics actions.
- System package updates in an interactive terminal after confirmation. Omarchy uses `omarchy update` (system packages, AUR, keyrings, migrations and mise). Other Arch hosts use a full `pacman -Syu`. APT and DNF are also supported. Fleetlight never answers the package manager's confirmation prompt.
- Editable private configuration, an add-computer dialog and optional start at login.
- A read-only JSON CLI for diagnostics, plus a fictional demo mode for screenshots.

- A tray icon on desktops with a tray (Omarchy, Waybar, KDE, GNOME with AppIndicator support): closing the window keeps Fleetlight checking in the background, a click shows or hides it, its icon changes to a download arrow while updates are being installed (the hover text names the computers), and its menu has the fleet summary, **Check now** and **Quit**. `fleetlight --background` starts hidden, as does start at login. Without a tray, closing the window quits as before.

The Linux edition does not yet provide Android controller pairing. The Linux app monitors hosts directly and does not depend on a Mac controller.

## Install

Requires Python 3.10+, GTK4, libadwaita 1.4+, Cairo bindings and OpenSSH. Remote computers require Python 3.9+ and a working, non-interactive SSH connection. Tested on Arch/Omarchy under Hyprland; CI uses Ubuntu 24.04 with Xvfb.

Arch / Omarchy:

```sh
sudo pacman -S --needed python python-gobject python-cairo gtk4 libadwaita openssh
```

Ubuntu 24.04+ / Debian with libadwaita 1.4+:

```sh
sudo apt install python3 python3-gi python3-gi-cairo gir1.2-gtk-4.0 gir1.2-adw-1 openssh-client
```

Then:

```sh
git clone https://github.com/spirosrap/fleetlight-linux.git
cd fleetlight-linux
bash scripts/install.sh
~/.local/bin/fleetlight
```

The installer does not need sudo. It installs the app, icon and desktop launcher under `~/.local/`. Existing user configuration stays intact; the previous installed source is retained in `~/.local/share/fleetlight.previous` after an upgrade. Choose **Fleetlight** in your desktop application launcher. A terminal such as foot, kitty, GNOME Terminal or Konsole is needed for terminal actions; SFTP browsing requires a compatible file manager.

For development, run `python3 -m fleetlight` from the checkout. Use your distribution's system Python so it can find PyGObject; an isolated pip virtual environment will not normally include the system GI bindings. See the [PyGObject installation guide](https://pygobject.gnome.org/getting_started.html) and [libadwaita documentation](https://gnome.pages.gitlab.gnome.org/libadwaita/doc/main/).

## Configure your fleet

The public app starts with **This Computer only**. It never imports or probes your SSH hosts automatically. Add machines with the **+** button, or edit **Settings**. Configuration lives in `$XDG_CONFIG_HOME/fleetlight/fleet.json` (normally `~/.config/fleetlight/fleet.json`):

```json
{
  "version": 1,
  "refresh_seconds": 60,
  "auto_updates": false,
  "notifications": true,
  "hosts": [
    {"id": "local", "name": "This Computer", "local": true, "services": []},
    {"id": "server", "name": "Home Server", "alias": "home-server", "services": ["tailscaled", "docker"]}
  ],
  "sites": [
    {"id": "status", "name": "Status page", "url": "https://example.com/status.json", "max_age_hours": 4}
  ]
}
```

SSH aliases are resolved by OpenSSH using your normal `~/.ssh/config`. Verify a new host's fingerprint and establish key-based authentication in your terminal before adding it. Fleetlight uses `BatchMode=yes` and `StrictHostKeyChecking=yes`; it never bypasses unknown or changed keys. Connection errors are shown separately from service failures.

Services can be systemd units, macOS launchd labels, ports or web addresses. A missing configured unit is reported as **not installed**. Host probes run at most eight at once, time out after 25 seconds and run without sudo by default. Codex version lookup follows common system, mise and nvm paths. Application release checks run separately and refresh package metadata.

To monitor Udacity Automation, add `http://127.0.0.1:8765/fleetlight-status` to the gateway computer's `services` list. For a direct check from this computer, use the gateway's private network address in place of `127.0.0.1` in the local host entry. Fleetlight only reads the status endpoint. It shows the selected server even while the queue is off and omits the server name if the gateway cannot identify it.

For a Linux host serving a dedicated Time Machine share, optionally set `"time_machine_share": "My Backups"` in that host's entry. When Samba's one-minute wait accounts for at least 90% of the system's disk stall, Fleetlight checks the share's `fruit:time machine` setting with `testparm` and verifies that it is the only connected share with `sudo -n /usr/bin/smbstatus --shares --json`. This read-only check uses existing permissions. Share names and client details stay out of the phone feed. A login session or ordinary service waiting at least 10% of the minute keeps the alert active.

Services are expected to run unless you turn off **Warn when stopped**. Optional services remain visible; inactive or uninstalled optional services are neutral, while an actual failed service still needs attention. Settings stores these preferences in each host's `optional_services` list.

Scheduled jobs are found without configuration. A job whose **Warn when it fails** switch is off is kept in the host's `quiet_jobs` list by its unit name or launchd label, for example `"quiet_jobs": ["certbot.service"]`. Reading the runs of system jobs needs read access to the system journal (members of `adm`, `wheel` or `systemd-journal` have it on most distributions); without it Fleetlight uses what systemd reports for the current boot.

Optional `sites` entries are checked from this computer over HTTPS. Point each one at a small JSON document with an update time such as `generated_at`. Fleetlight alerts when that time is older than `max_age_hours` (4 hours if omitted) or when the document reports a failed refresh. These checks do not use SSH.

For a catalogue, a successful receipt can include `collection_method` with the value `direct_api` or `firefox_fallback`. Fleetlight shows the method in the website entry. An optional `catalogue_metadata_url` can supply the method if a later receipt omits it. The metadata must describe a full catalogue with the same `generated_at` timestamp.

System updates can overwrite local application repairs. Confirmed terminal updates leave package selection, authentication and final confirmation to you. Unattended Linux package updates only run from **Update all Linux packages** or from Settings automatic updates, using existing passwordless sudo.

`appearance` selects `"auto"`, `"dark"` or `"light"`; automatic prefers dark unless the desktop asks for light.

`notifications` controls desktop notifications for status changes and low agent quota (default `true`). They use the desktop's notification service and never leave this computer.

History is stored locally in `$XDG_STATE_HOME/fleetlight/history.json`, with detailed checks for two hours, five-minute averages up to one day, fifteen-minute averages up to one week, and the last 100 events. It contains computer IDs, metrics and state changes. Diagnostics copied to the clipboard include computer names and should be reviewed before sharing.

## Phone feed

With `"mobile_feed": true` Fleetlight serves a read-only snapshot at `http://127.0.0.1:8787/fleetlight/mobile-feed.json` after every check: each computer's state, findings, services, package updates, recent status changes and a day of history, together with what its page shows (activity, pressure, storage, programs, stability, applications), the agent quota, the watched websites and the Software page in brief. It listens on this computer only, and addresses, account names and home folders are removed from the text it carries. The phone app accepts HTTPS addresses only, so put a proxy in front. With Tailscale:

```sh
tailscale serve --bg --set-path /fleetlight http://127.0.0.1:8787/fleetlight
```

and add `https://<this-computer>.<tailnet>.ts.net/fleetlight/mobile-feed.json` under Settings › Feed endpoints in the phone app. The feed is as old as the last check, and it stops when Fleetlight is closed; the phone then shows another observer, or its last snapshot marked as cached. Updates and restarts cannot be started from the phone through this feed.

A computer keeps its own order and comparisons on the phone by its ID. When another observer knows the same computer under a different ID, give it that ID here with `"feed_id"` in its entry.

## Application updates

**Check now** checks installed and available releases. Host monitoring runs every minute by default; automatic application release checks run every 15 minutes. Select a computer and press **Update** beside an available application release. ChatGPT asks for confirmation because it may close and reopen the app; Arch also requires a full system upgrade to avoid unsupported partial upgrades.

- **Codex CLI, Linux and macOS:** uses the active installation's standalone updater, npm or mise. Stable versions come from the official npm registry. Unknown installation methods require a manual update.
- **Claude CLI, Linux and macOS:** uses the active native installer, npm or mise. Stable versions come from the official npm registry. A missing install is installed with the official native installer pinned to that release.
- **Antigravity CLI (`agy`), OpenCode and Grok CLI, Linux and macOS:** use the program's own updater for a copy from its installer (`agy update` for `~/.local/bin/agy`, `opencode upgrade <release>` for `~/.opencode/bin/opencode`, `grok update --version <release>` for `~/.grok/bin/grok`), or mise. Antigravity releases come from Google's GitHub releases, OpenCode releases from the official npm registry (`@opencode/cli`), Grok CLI releases from x.ai's stable channel. `agy update` takes no version, so the result is checked against the release Fleetlight saw. A computer without one gets it from the publisher's official installer (through mise where mise already lists the tool). An OpenCode distribution package updates with the Linux packages; other installation methods require a manual update.
- **Grok Bot on macOS:** reads x.ai's official release for the Mac's processor, downloads the disk image and replaces `Grok Bot.app` only if it is that release, carries the app's identifier and developer signature and is notarized by Apple. The previous app is restored if the installed one fails the same checks. An open Grok Bot is closed first and reopened afterwards. On Linux the `grok-bot` package updates with the Linux packages.
- **ChatGPT on Apple Silicon macOS:** checks OpenAI's official appcast, verifies the downloaded bundle's identity, version and OpenAI signing team, and restores the previous bundle if replacement verification fails.
- **ChatGPT on Arch:** refreshes isolated package metadata, checks package integrity and runs a full `omarchy update` on Omarchy, or `pacman -Syu` on other Arch hosts, after confirmation. Modified packages are protected from this action.
- **ChatGPT on APT:** validates the supported official repository and installed package, refreshes metadata and upgrades the package. Linux installation requires existing passwordless sudo permission; Fleetlight does not collect passwords or configure sudo.

**Update all Codex CLI**, **Update all Claude CLI**, **Update all Antigravity CLI**, **Update all OpenCode**, **Update all Grok CLI**, **Update all ChatGPT** and **Update all Grok Bot** show the number of eligible fleet updates. Each button opens a review with the computers and versions to update, plus skipped computers (current, offline, protected or unchecked). Batches update up to three different computers simultaneously, with one installer per computer. As each update finishes, the next queued computer starts. Manual batches stop starting new updates if one fails; installers already running finish. **Stop queued updates** cancels remaining work without interrupting installers. The queue and all active jobs are saved and resume after a controller restart. Restart batches remain sequential, with the local controller scheduled last.

**Update all Linux packages** refreshes package metadata and upgrades eligible Omarchy, Arch, APT and DNF computers using existing passwordless sudo. APT uses `full-upgrade`, so kernel updates that install a new package are included, matching the Android companion. On Omarchy this is the full `omarchy update -y` path, including AUR packages, mise and pending migrations. Snap and Flatpak updates are included on every Linux host, matching the Android companion. Services may restart, but computers are never automatically rebooted by an update batch. When system updates are pending, locally modified ChatGPT packages protect the host from the batch; review those system upgrades manually.

**Automatically install all available updates** in Settings turns on unattended Codex CLI, Claude CLI, Antigravity CLI, OpenCode, Grok CLI, ChatGPT, Grok Bot (on Macs) and Linux package installs after the usual release checks. It stays off until you enable it. Keep Fleetlight open (start at login is useful). Automatic updates run one at a time, skip a computer that fails, and do not retry that same update until you restart Fleetlight or the available packages change. Restarts are never automatic.

**Restart required computers** reviews computers with an OS reboot flag, a replaced running Arch kernel, a `needs-restarting` request, or a core-package restart recommendation recorded by Fleetlight. Each confirmed restart is scheduled with a one-minute delay; the local controller goes last. Scheduling is not reported as a verified reboot: Fleetlight waits for the computer to return with a different Linux boot ID. Open Fleetlight again after restarting its own computer (or enable start at login) to see the verification. These checks cannot identify every third-party application's restart requirement.

Updates run one at a time in Fleetlight. Jobs continue after an SSH interruption or controller crash, and Fleetlight resumes watching the saved job when reopened. It verifies the active version before reporting success. Job state and logs are retained on each target at `~/.local/state/fleetlight/update-jobs`; controller receipts are in the local state folder. Do not remove these while a job is running. Package-manager locks also apply; do not run competing manual updates.

Fleetlight itself can be updated by pulling this repository and rerunning `bash scripts/install.sh` after closing the app. Its own updater is not yet integrated.

## Command line

```sh
python3 -m fleetlight --check
python3 -m fleetlight --config /path/to/private-config.json --check
python3 -m fleetlight --demo
python3 -m fleetlight --version
```

`--check` returns status 0 only when every configured host returns a verified probe receipt. It does not assert that every service is healthy. Demo mode performs no network checks and uses fictional data.

## Test

```sh
python3 -m unittest discover -s tests -v
python3 scripts/privacy_check.py
dbus-run-session -- xvfb-run -a python3 tests/gtk_smoke.py
```

The native smoke test needs Xvfb and a session D-Bus (`xvfb` and `dbus-x11` on Ubuntu). It exercises window construction, filtering, selection and configuration dialogs. The tests use isolated fake installers to exercise job locking, reconnect recovery and receipt verification; they do not install application updates.

## Privacy and security

No analytics, cloud accounts, API keys or bundled private fleet. Host connections go only to the computers you configure. Application checks also contact the official npm registry, OpenAI appcast and configured package repositories. Optional website checks contact only the HTTPS status URLs you add under `sites`. Codex remaining quota is read through the local Codex app-server; Cursor remaining quota and plan use this computer’s existing Cursor session against Cursor’s usage API. Claude remaining quota reads Claude Code’s sign-in from `~/.claude/.credentials.json` (read-only; Fleetlight never refreshes it) and asks Anthropic’s usage API. Fleetlight does not store those session tokens. SSH handles keys; Fleetlight does not read private-key contents. Probes use a fixed read-only collector and validate a per-request receipt. Host aliases and service names are validated, and update operations use a fixed allowlist of commands. Remote output is rendered as text, never executed as an action or treated as markup.

Keep personal `fleet.json`, history, keys and screenshots out of public commits. The public privacy check scans tracked source. See [SECURITY.md](SECURITY.md) for reporting concerns.

## Uninstall

Close Fleetlight and disable **Open Fleetlight when I log in** in Settings. Remove the `fleetlight` launcher from `~/.local/bin`, the `fleetlight` and `fleetlight.previous` app directories from `~/.local/share`, and the Fleetlight desktop/icon files. Keep `~/.config/fleetlight` and `~/.local/state/fleetlight` if you want to retain configuration and history.

## Related projects

[Fleetlight for macOS](https://github.com/spirosrap/fleetlight-macos) · [Fleetlight for Android](https://github.com/spirosrap/fleetlight-android)

MIT licensed. See [LICENSE](LICENSE).
