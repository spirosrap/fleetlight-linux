package app.fleetlight.mobile.widget

import app.fleetlight.mobile.alerts.currentProblems
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.MobileFeed
import app.fleetlight.mobile.data.isBrief
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

/** How one machine is drawn in the widget's ring and in its list of computers. */
enum class WidgetTone { GOOD, ATTENTION, AWAY, UNKNOWN }

/** One computer in the widget's list: its name and the dot beside it. */
data class WidgetHost(val name: String, val tone: WidgetTone)

/** What the agents have left, lowest first; [low] when one of them is nearly used up. */
data class WidgetQuota(val text: String, val low: Boolean)

/** Everything the home-screen widget shows, worked out from the last feed the phone has. */
data class WidgetSnapshot(
    val title: String,
    val headline: String,
    val attention: Boolean,
    /** One line for each computer that needs attention. */
    val problems: List<String> = emptyList(),
    /** Updates waiting and restarts needed. */
    val notes: List<String> = emptyList(),
    val hosts: List<WidgetHost> = emptyList(),
    val quota: WidgetQuota? = null,
    val busiest: String? = null,
    /** What happened most recently, newest first. */
    val latest: List<String> = emptyList(),
    val footer: String,
    val outdated: Boolean = false,
    val ring: List<WidgetTone> = emptyList(),
)

/** How one line of the widget's body is drawn. */
enum class WidgetLineKind { PROBLEM, NOTE, WARNING, INFO }

/** One row of the widget's body: a line of text, or computers side by side. */
sealed interface WidgetRow {
    data class Line(val text: String, val kind: WidgetLineKind) : WidgetRow

    /** [cells] always holds one entry for each column; null leaves the column empty. */
    data class Hosts(val cells: List<WidgetHost?>) : WidgetRow
}

/** A snapshot older than this is shown as out of date rather than as the fleet's state now. */
val WIDGET_MAX_AGE: Duration = Duration.ofMinutes(30)

private const val MAX_PROBLEM_LINES = 3
private const val MAX_NOTE_LINES = 2
private const val MAX_LATEST_LINES = 4

fun emptyWidgetSnapshot(): WidgetSnapshot = WidgetSnapshot(
    title = "Fleetlight",
    headline = "No feed yet",
    attention = false,
    footer = "Open Fleetlight to connect a feed",
    outdated = true,
)

fun widgetSnapshot(feed: MobileFeed, now: Instant, zone: ZoneId = ZoneId.systemDefault()): WidgetSnapshot {
    val total = feed.summary.total.takeIf { it > 0 } ?: feed.hosts.size
    val online = if (feed.summary.total > 0) feed.summary.online else feed.hosts.count { it.state in REACHABLE }
    val problems = currentProblems(feed)
    val troubled = problems.mapTo(hashSetOf()) { it.hostId }
    val age = Duration.between(feed.generatedAt, now)
    val outdated = age > WIDGET_MAX_AGE
    val time = DateTimeFormatter.ofPattern(if (age > Duration.ofHours(20)) "EEE HH:mm" else "HH:mm").withZone(zone)
        .format(feed.generatedAt)
    val tones = feed.hosts.map { host ->
        when {
            host.id in troubled -> WidgetTone.ATTENTION
            host.state in REACHABLE -> WidgetTone.GOOD
            host.state == HostState.UNKNOWN -> WidgetTone.UNKNOWN
            else -> WidgetTone.AWAY
        }
    }
    return WidgetSnapshot(
        title = "$online/$total online",
        headline = when {
            problems.isEmpty() -> "All healthy"
            problems.size == 1 -> "1 needs attention"
            else -> "${problems.size} need attention"
        },
        attention = problems.isNotEmpty(),
        problems = problems.map { "${it.hostName} · ${it.lines.first()}" },
        notes = widgetNotes(feed),
        hosts = feed.hosts.mapIndexed { index, host -> WidgetHost(host.name, tones[index]) },
        // Figures that only describe the moment they were read are left out once the feed is old.
        quota = if (outdated) null else widgetQuota(feed),
        busiest = if (outdated) null else widgetBusiest(feed.hosts),
        latest = widgetLatest(feed, now, zone),
        footer = if (outdated) "Out of date · last update $time" else "Updated $time · ${feed.observer.name}",
        outdated = outdated,
        ring = tones,
    )
}

/** What is waiting on the fleet when nothing is wrong: updates and restarts. */
internal fun widgetNotes(feed: MobileFeed): List<String> = buildList {
    feed.summary.updatesAvailable.takeIf { it > 0 }?.let { add(if (it == 1) "1 computer has updates ready" else "$it computers have updates ready") }
    feed.summary.restartRequired.takeIf { it > 0 }?.let { add(if (it == 1) "1 computer needs a restart" else "$it computers need a restart") }
}

/** Each agent's remaining quota on one line, the one closest to running out first. */
internal fun widgetQuota(feed: MobileFeed): WidgetQuota? {
    val known = feed.agents.mapNotNull { agent -> agent.remainingPercent?.let { agent.name to it } }.sortedBy { it.second }
    if (known.isEmpty()) return null
    return WidgetQuota(
        text = known.joinToString(" · ") { (name, percent) -> "$name $percent%" } + " left",
        low = known.first().second <= LOW_QUOTA_PERCENT,
    )
}

/** The reachable computer working hardest, with its processor use and temperature. */
internal fun widgetBusiest(hosts: List<FleetHost>): String? {
    val host = hosts.filter { it.state in REACHABLE && it.cpuPercent != null }.maxByOrNull { it.cpuPercent ?: 0.0 } ?: return null
    val temperature = host.cpuTemperatureCelsius?.let { " · ${it.roundToInt()} °C" }.orEmpty()
    return "Busiest: ${host.name} · CPU ${host.cpuPercent?.roundToInt()}%$temperature"
}

/**
 * The most recent events as "time · computer · what happened"; the day is named once it is not today. Problems that
 * cleared before they alerted stay in the app's Events, so blips do not crowd out what happened.
 */
internal fun widgetLatest(feed: MobileFeed, now: Instant, zone: ZoneId): List<String> {
    val today = now.atZone(zone).toLocalDate()
    return feed.incidents
        .filter { !it.isBrief && !it.startedAt.isAfter(now) && Duration.between(it.startedAt, now) <= LATEST_MAX_AGE }
        .sortedByDescending { it.startedAt }
        .take(MAX_LATEST_LINES)
        .map { incident ->
            val pattern = if (incident.startedAt.atZone(zone).toLocalDate() == today) "HH:mm" else "EEE HH:mm"
            "${DateTimeFormatter.ofPattern(pattern).withZone(zone).format(incident.startedAt)} · ${incident.hostName} · ${incident.title}"
        }
}

/**
 * Lays the body out in the [lines] a widget has room for, [columns] computers to a row.
 *
 * Problems come first, then what is waiting, then the computers by name, quota, the busiest computer and the
 * latest events. When room is short the first event is kept ahead of the busiest computer, a nearly used up
 * quota is kept ahead of the list of computers, and the list is shown whole or not at all.
 */
fun widgetBody(snapshot: WidgetSnapshot, lines: Int, columns: Int): List<WidgetRow> {
    var room = lines.coerceAtLeast(0)
    fun take(wanted: Int): Int = wanted.coerceIn(0, room).also { room -= it }

    val problems = snapshot.problems.take(take(minOf(snapshot.problems.size, MAX_PROBLEM_LINES)))
    val notes = snapshot.notes.take(take(minOf(snapshot.notes.size, MAX_NOTE_LINES)))
    val urgentQuota = snapshot.quota?.takeIf { it.low && take(1) == 1 }
    val grid = snapshot.hosts.chunked(columns.coerceAtLeast(1)).takeIf { it.isNotEmpty() && it.size <= room }
        ?.also { room -= it.size }
    val quota = urgentQuota ?: snapshot.quota?.takeIf { take(1) == 1 }
    val firstEvent = snapshot.latest.take(take(minOf(snapshot.latest.size, 1)))
    val busiest = snapshot.busiest?.takeIf { take(1) == 1 }
    val events = firstEvent + snapshot.latest.drop(1).take(take(snapshot.latest.size - 1))

    return buildList {
        problems.forEach { add(WidgetRow.Line(it, WidgetLineKind.PROBLEM)) }
        notes.forEach { add(WidgetRow.Line(it, WidgetLineKind.NOTE)) }
        grid?.forEach { row -> add(WidgetRow.Hosts(List(columns.coerceAtLeast(1)) { row.getOrNull(it) })) }
        quota?.let { add(WidgetRow.Line(it.text, if (it.low) WidgetLineKind.WARNING else WidgetLineKind.INFO)) }
        busiest?.let { add(WidgetRow.Line(it, WidgetLineKind.INFO)) }
        events.forEach { add(WidgetRow.Line(it, WidgetLineKind.INFO)) }
    }
}

private const val LOW_QUOTA_PERCENT = 20
private val LATEST_MAX_AGE: Duration = Duration.ofDays(7)

private val REACHABLE = setOf(HostState.ONLINE, HostState.SLOW, HostState.ATTENTION)
