package app.fleetlight.mobile.data

import java.time.Instant

/** Snapshot creation, successful verification and the latest attempt are independent clocks. */
data class BackupCheck(
    val kind: String,
    val status: String,
    val backupAt: Instant?,
    val verifiedAt: Instant?,
    val checkedAt: Instant?,
)

/** A timer or scheduled agent observed on one host. Separate from update operations in progress. */
data class ScheduledJob(
    val id: String,
    val name: String,
    val state: String = "unknown",
    val lastResult: String? = null,
    val custom: Boolean? = null,
    val scheduled: Boolean? = null,
    val alerting: Boolean = false,
    val quiet: Boolean = false,
    val runningLong: Boolean = false,
    val schedule: String? = null,
    val detail: String? = null,
    val reason: String? = null,
    val lastRunAt: Instant? = null,
    val nextRunAt: Instant? = null,
    val lastSuccessAt: Instant? = null,
    val failuresInARow: Int? = null,
    val backup: BackupCheck? = null,
)

/**
 * What an observer shows beyond a machine's state: who is using it, what it is busy with, what is installed.
 * Every part is optional in the feed, so an older observer simply leaves these empty.
 */
data class HostPresence(
    val summary: String? = null,
    val inUse: Boolean = false,
    val rows: List<PresenceRow> = emptyList(),
)

data class PresenceRow(
    val title: String,
    val detail: String? = null,
    val active: Boolean = false,
)

/** How long tasks waited for a resource. [level] is "ok", "warning" or "bad". */
data class PressureRow(
    val name: String,
    val percent: Double? = null,
    val detail: String? = null,
    val level: String = "ok",
)

data class StorageVolume(
    val mount: String,
    val percent: Double,
    val freeBytes: Long? = null,
    val totalBytes: Long? = null,
    val memory: Boolean = false,
)

/** A program among the busiest ([percent] of one core) or the largest ([bytes] of memory). */
data class ProgramUse(
    val name: String,
    val percent: Double? = null,
    val bytes: Long? = null,
    val count: Int = 1,
)

/**
 * A program that crashed since boot. A newer observer also says what it was running ([command]), where it was
 * started ([origin]) and how it ended ([reason]).
 */
data class CrashedProgram(
    val name: String,
    val count: Int = 1,
    val lastAt: Instant? = null,
    val command: String? = null,
    val origin: String? = null,
    val reason: String? = null,
)

data class HostStability(
    val since: Instant? = null,
    val crashCount: Int? = null,
    val crashes: List<CrashedProgram> = emptyList(),
    val crashAlert: Boolean = false,
    val crashesDismissedAt: Instant? = null,
    val oomKills: Int? = null,
    val oomLastAt: Instant? = null,
    val loggedErrors: Int? = null,
    val loggedErrorsCapped: Boolean = false,
    val loggedErrorSources: String? = null,
)

/**
 * One program on one machine. [tone] is the observer's verdict: "current", "ready" (an update is on its way),
 * "waiting" (released, but not yet offered to this machine), "stuck" (nothing is going to install it),
 * "absent" or "unknown".
 */
data class HostApplication(
    val kind: String,
    val name: String,
    val installed: String? = null,
    val latest: String? = null,
    val tone: String = "unknown",
    val detail: String? = null,
    val method: String? = null,
    val since: Instant? = null,
)

data class QuotaWindow(
    val label: String,
    val remainingPercent: Int,
    val resetAt: Instant? = null,
)

/** Remaining allowance of a coding agent signed in on the observer. */
data class AgentQuota(
    val id: String,
    val name: String,
    val state: String = "unknown",
    val plan: String? = null,
    val remainingPercent: Int? = null,
    val detail: String? = null,
    val stale: String? = null,
    val windows: List<QuotaWindow> = emptyList(),
    val renewalAt: Instant? = null,
    val renewalEnds: Boolean = false,
    val checkedAt: Instant? = null,
)

data class WatchedSite(
    val id: String,
    val name: String,
    val state: String = "unknown",
    val detail: String? = null,
    val issues: List<String> = emptyList(),
    val checkedAt: Instant? = null,
    val generatedAt: Instant? = null,
    val productCount: Int? = null,
    val collectionMethod: String? = null,
)

data class SoftwareGroup(
    val name: String,
    val latest: String? = null,
    val detail: String? = null,
    val reason: String? = null,
    val hosts: List<String> = emptyList(),
    val installed: List<String> = emptyList(),
    val since: Instant? = null,
)

data class RecentInstall(
    val title: String,
    val hosts: List<String> = emptyList(),
    val at: Instant? = null,
    val packages: Int? = null,
)

/** The observer's software table in brief. [tone] is "ok", "attention" or "offline". */
data class SoftwareSummary(
    val headline: String,
    val tone: String = "ok",
    val summary: String? = null,
    val current: Int = 0,
    val ready: Int = 0,
    val waiting: Int = 0,
    val stuck: Int = 0,
    val stuckGroups: List<SoftwareGroup> = emptyList(),
    val readyGroups: List<SoftwareGroup> = emptyList(),
    val waitingGroups: List<SoftwareGroup> = emptyList(),
    val recent: List<RecentInstall> = emptyList(),
)

/** An update or restart the observer is carrying out right now. */
data class RunningJob(
    val hostId: String,
    val hostName: String,
    val kind: String = "",
    val name: String = "software",
    val phase: String? = null,
    val startedAt: Instant? = null,
)

data class HeldPackage(
    val change: String,
    val reason: String? = null,
)

/** Whether a computer's operating system has something to install. Anything the app does not know reads as [UNKNOWN]. */
enum class SystemUpdateState {
    /** Nothing to install. */
    CURRENT,

    /** Updates are waiting; [SystemUpdate.automatic] says whether something installs them without the user. */
    AVAILABLE,

    /** Installed; a restart finishes it. */
    RESTART,

    /** The package manager cannot update, for example a protected or modified install. */
    BLOCKED,

    /** Not checked yet, or the check failed. */
    UNKNOWN;

    companion object {
        fun fromWire(raw: String?): SystemUpdateState = when (raw?.trim()?.lowercase()) {
            "current" -> CURRENT
            "available" -> AVAILABLE
            "restart" -> RESTART
            "blocked" -> BLOCKED
            else -> UNKNOWN
        }
    }
}

/**
 * The operating system release a computer runs and whether it has something to install (Fleetlight for Linux 0.17
 * and Fleetlight for Mac 5.7). [installer] is who installs it when [automatic]: "macOS" or "Fleetlight". [summary]
 * is a short line ready to show as it is; [items] are update titles, Macs only for now.
 */
data class SystemUpdate(
    val release: String? = null,
    val state: SystemUpdateState = SystemUpdateState.UNKNOWN,
    val automatic: Boolean = false,
    val installer: String? = null,
    val count: Int? = null,
    val newRelease: String? = null,
    val items: List<String> = emptyList(),
    val restartRequired: Boolean = false,
    val summary: String = defaultSystemUpdateSummary(state, automatic, newRelease, count),
    val detail: String? = null,
    val checkedAt: Instant? = null,
) {
    /** Available, waiting for a restart or blocked: what the Updates tab counts as needing a system install. */
    val needsInstall: Boolean
        get() = state == SystemUpdateState.AVAILABLE || state == SystemUpdateState.RESTART || state == SystemUpdateState.BLOCKED
}

/** What is waiting, in a few words: the new release when known, otherwise how many updates. */
fun systemUpdateWhat(newRelease: String?, count: Int?): String = newRelease
    ?: count?.takeIf { it > 0 }?.let { "$it update${if (it == 1) "" else "s"}" }
    ?: "Updates"

/** The line shown when an observer leaves out its own summary. */
fun defaultSystemUpdateSummary(
    state: SystemUpdateState,
    automatic: Boolean,
    newRelease: String?,
    count: Int?,
): String = when (state) {
    SystemUpdateState.CURRENT -> "Up to date"
    SystemUpdateState.AVAILABLE -> systemUpdateWhat(newRelease, count) +
        if (automatic) " · installs automatically" else " · needs you"
    SystemUpdateState.RESTART -> "Restart to finish"
    SystemUpdateState.BLOCKED -> "Can't update"
    SystemUpdateState.UNKNOWN -> "Not checked"
}

/**
 * A problem the latest check saw that has not lasted the observer's alert hold yet (Fleetlight for Linux 0.18 and
 * Fleetlight for Mac 5.9). It is not a warning: it changes nothing about the computer's state and never notifies.
 */
data class SettlingProblem(
    val title: String,
    /** When the observer first saw it; null when the observer does not say. */
    val since: Instant? = null,
)

/** Why the latest check did not reach a computer that has not counted as offline yet. Only retrying exists. */
enum class ReachabilityState {
    /** The check failed, and it is retried until the alert hold runs out; only then is the computer offline. */
    RETRYING;

    companion object {
        /** A state the app does not know is ignored, which leaves the computer as its last good check shows it. */
        fun fromWire(raw: String?): ReachabilityState? = when (raw?.trim()?.lowercase()) {
            "retrying" -> RETRYING
            else -> null
        }
    }
}

/** A computer the latest check could not reach. [since] is the first failed check; [detail] says why it failed. */
data class HostReachability(
    val state: ReachabilityState,
    val since: Instant? = null,
    val detail: String? = null,
)
