package app.fleetlight.mobile.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.ReachabilityState
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// ---------------------------------------------------------------------------
// Wording, the same as Fleetlight for Linux and Fleetlight for Mac
// ---------------------------------------------------------------------------

/** How long something has lasted: "under a minute", "1 min", "12 min", "1 h", "1 h 5 min". */
internal fun lastedFor(duration: Duration): String {
    val minutes = duration.seconds.coerceAtLeast(0) / 60
    return when {
        minutes < 1 -> "under a minute"
        minutes < 60 -> "$minutes min"
        minutes % 60 == 0L -> "${minutes / 60} h"
        else -> "${minutes / 60} h ${minutes % 60} min"
    }
}

private fun lastedFor(since: Instant, now: Instant): String = lastedFor(Duration.between(since, now))

private fun clockTime(instant: Instant, zone: ZoneId): String = DateTimeFormatter.ofPattern("HH:mm").withZone(zone).format(instant)

/**
 * The muted line on a machine card while problems wait out the alert hold, measured to [now] (the feed's time):
 * "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min", with "· 1 more" when there are several.
 */
internal fun settlingLine(host: FleetHost, now: Instant): String? {
    val first = host.settling.firstOrNull() ?: return null
    return buildList {
        add("Watching: ${first.title}")
        first.since?.let { add("for ${lastedFor(it, now)}") }
        if (host.settling.size > 1) add("${host.settling.size - 1} more")
    }.joinToString(" · ")
}

/**
 * "Retrying connection · since 18:20" while the observer retries a computer it could not reach, which keeps the
 * look of its last good check until the hold runs out. Null otherwise, and once the computer counts as offline.
 */
internal fun retryingLine(host: FleetHost, zone: ZoneId = ZoneId.systemDefault()): String? {
    val reachability = host.reachability?.takeIf { it.state == ReachabilityState.RETRYING } ?: return null
    if (host.state == HostState.OFFLINE) return null
    return listOfNotNull("Retrying connection", reachability.since?.let { "since ${clockTime(it, zone)}" }).joinToString(" · ")
}

/** One row of a machine's Watching section. */
internal data class WatchingRow(val title: String, val detail: String?)

/** The connection being retried first, then each problem not alerted yet with how long it has been seen. */
internal fun watchingRows(host: FleetHost, now: Instant, zone: ZoneId = ZoneId.systemDefault()): List<WatchingRow> = buildList {
    retryingLine(host, zone)?.let { line ->
        add(WatchingRow(line, listOfNotNull(host.reachability?.detail, "Showing its last good check").joinToString(" · ")))
    }
    host.settling.forEach { problem ->
        add(WatchingRow(problem.title, problem.since?.let { "seen for ${lastedFor(it, now)}" }))
    }
}

/** "Fleetlight alerts once a problem lasts 5 min.", or null when the observer alerts right away or does not say. */
internal fun alertHoldNote(holdSeconds: Int?): String? = holdSeconds?.takeIf { it > 0 }?.let {
    "Fleetlight alerts once a problem lasts ${lastedFor(Duration.ofSeconds(it.toLong()))}."
}

/**
 * The Alerts setting's line about the observer's hold: "Alerts wait 5 min before notifying (set in Fleetlight on
 * Desk)" or "Alerts notify right away". Null for an older observer, which says nothing about it.
 */
internal fun alertHoldSetting(holdSeconds: Int?, observerName: String?): String? = when {
    holdSeconds == null -> null
    holdSeconds <= 0 -> "Alerts notify right away"
    else -> {
        val where = observerName?.trim()?.takeIf { it.isNotEmpty() && !it.equals("Fleetlight", ignoreCase = true) }
            ?.let { "Fleetlight on $it" } ?: "Fleetlight on the observer"
        "Alerts wait ${lastedFor(Duration.ofSeconds(holdSeconds.toLong()))} before notifying (set in $where)"
    }
}

// ---------------------------------------------------------------------------
// A machine's page
// ---------------------------------------------------------------------------

/** What the observer is watching on this computer but has not alerted for: muted, never amber. */
@Composable
internal fun WatchingSection(rows: List<WatchingRow>, holdNote: String?) {
    DetailSection("Watching") {
        rows.forEach { DotRow(title = it.title, detail = it.detail, color = MaterialTheme.colorScheme.outline) }
        holdNote?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
