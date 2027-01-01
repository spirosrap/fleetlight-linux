package app.fleetlight.mobile.alerts

import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.MobileFeed
import java.time.Duration
import java.time.Instant

/** What is wrong with one machine right now. [keys] identify the problems; [lines] say them. */
data class HostProblems(
    val hostId: String,
    val hostName: String,
    val keys: Set<String>,
    val lines: List<String>,
)

data class AlertNotice(
    val hostId: String,
    val hostName: String,
    val lines: List<String>,
)

/**
 * The outcome of one background check: notifications to [post], machines whose notification goes away
 * ([cancel]), and the problems to [remember] for the next check.
 */
data class AlertDecision(
    val post: List<AlertNotice> = emptyList(),
    val cancel: List<String> = emptyList(),
    val remember: Map<String, Set<String>>? = null,
)

/** Services in one of these states are fine; the same list the Fleet tab uses. */
internal val HEALTHY_SERVICE_STATES = setOf("running", "active", "ok", "online", "healthy", "up", "enabled", "unsupported")

/** A feed older than this says nothing about the fleet now, so a check that gets one changes nothing. */
val ALERT_FEED_MAX_AGE: Duration = Duration.ofMinutes(10)

private const val MAX_NOTICE_LINES = 3
private val DIGITS = Regex("[0-9]+")
private val SPACES = Regex("\\s+")

/** A problem's identity: its wording without the numbers, so "Disk 91% full" and "Disk 92% full" are one problem. */
internal fun problemKey(line: String): String =
    line.replace(DIGITS, "").replace(SPACES, " ").trim().lowercase()

/**
 * What a machine's state says is wrong, or null when the feed cannot tell (not checked yet, or a machine that is
 * often away, such as a laptop asleep): its earlier problems are then neither new nor gone.
 */
internal fun problemsOf(host: FleetHost): HostProblems? {
    val lines = when (host.state) {
        HostState.OFFLINE -> if (host.usuallyOnline == true) listOf("Offline") else return null
        HostState.ACCESS -> if (host.usuallyOnline == true) listOf("Cannot be reached for checks") else return null
        HostState.UNKNOWN -> return null
        HostState.ATTENTION -> {
            val services = host.services
                .filter { it.state.trim().lowercase() !in HEALTHY_SERVICE_STATES }
                .map { service -> service.detail?.let { "${service.name}: $it" } ?: "${service.name} ${service.state.trim().lowercase()}" }
            val warnings = host.warnings.map { warning -> warning.detail?.let { "${warning.title}: $it" } ?: warning.title }
            (services + warnings).distinct().ifEmpty { listOf(host.detail ?: "Needs attention") }
        }
        HostState.ONLINE, HostState.SLOW -> emptyList()
    }
    return HostProblems(host.id, host.name, lines.mapTo(linkedSetOf(), ::problemKey), lines)
}

/** Every machine with something wrong, in feed order. */
fun currentProblems(feed: MobileFeed): List<HostProblems> =
    feed.hosts.mapNotNull(::problemsOf).filter { it.lines.isNotEmpty() }

/**
 * Compares the feed with the problems remembered from the previous check.
 *
 * [previous] is null on the first check after alerts were switched on: that check only records what is already
 * wrong. A machine is announced when it has a problem it did not have before, and its notification is withdrawn
 * once nothing is wrong with it. A stale feed leaves everything as it was.
 */
fun decideAlerts(previous: Map<String, Set<String>>?, feed: MobileFeed, now: Instant): AlertDecision {
    if (Duration.between(feed.generatedAt, now) > ALERT_FEED_MAX_AGE) return AlertDecision(remember = previous)

    val remembered = linkedMapOf<String, Set<String>>()
    val post = mutableListOf<AlertNotice>()
    val cancel = mutableListOf<String>()
    for (host in feed.hosts) {
        val before = previous?.get(host.id).orEmpty()
        val problems = problemsOf(host)
        if (problems == null) {
            if (before.isNotEmpty()) remembered[host.id] = before
            continue
        }
        if (problems.keys.isNotEmpty()) remembered[host.id] = problems.keys
        if (previous == null) continue
        val fresh = problems.keys - before
        when {
            fresh.isNotEmpty() -> {
                // The new problems first, so the notification leads with what changed.
                val ordered = problems.lines.sortedBy { problemKey(it) !in fresh }
                post += AlertNotice(host.id, host.name, ordered.take(MAX_NOTICE_LINES))
            }
            problems.keys.isEmpty() && before.isNotEmpty() -> cancel += host.id
        }
    }
    // A machine removed from the fleet takes its notification with it.
    previous?.keys.orEmpty().filter { id -> feed.hosts.none { it.id == id } }.forEach { cancel += it }
    return AlertDecision(post = post, cancel = cancel, remember = remembered)
}
