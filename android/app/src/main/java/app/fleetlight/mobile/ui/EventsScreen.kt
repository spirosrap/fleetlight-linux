package app.fleetlight.mobile.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.BugReport
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.DownloadDone
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Timelapse
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.MobileFeed
import app.fleetlight.mobile.data.isBrief
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal enum class EventFilter(val label: String) {
    ALL("All"),
    ATTENTION("Needs attention"),
    INFO("Info"),
    INSTALLS("Installs"),
    CRASHES("Crashes"),
    BRIEF("Brief"),
}

/**
 * What happened, as far as the Events tab draws it differently. An older observer only sends status changes.
 * [BRIEF] is a problem that cleared before the observer alerted for it.
 */
internal enum class EventKind { STATUS, RECOVERED, INSTALLED, CRASHED, RESTARTED, BRIEF }

internal fun eventKind(incident: FleetIncident): EventKind {
    val kind = incident.kind.trim().lowercase()
    return when {
        incident.isBrief -> EventKind.BRIEF
        kind == "installed" || kind == "updated" -> EventKind.INSTALLED
        kind == "crashed" || kind == "crash" -> EventKind.CRASHED
        kind == "restarted" || kind == "rebooted" -> EventKind.RESTARTED
        kind.contains("recover") || kind.contains("restor") -> EventKind.RECOVERED
        else -> EventKind.STATUS
    }
}

internal enum class EventSeverity { INFO, WARNING, CRITICAL }

internal fun eventSeverity(incident: FleetIncident): EventSeverity = when (incident.severity.trim().lowercase()) {
    "critical", "error", "fatal" -> EventSeverity.CRITICAL
    "warning", "warn" -> EventSeverity.WARNING
    else -> EventSeverity.INFO
}

/** A warning or worse that was alerted for. A brief problem never counts, whatever severity it carries. */
internal fun eventNeedsAttention(incident: FleetIncident): Boolean =
    !incident.isBrief && eventSeverity(incident) != EventSeverity.INFO

/** Brief problems are neither problems nor news: they show under All and their own filter only. */
internal fun EventFilter.matches(incident: FleetIncident): Boolean = when (this) {
    EventFilter.ALL -> true
    EventFilter.ATTENTION -> eventNeedsAttention(incident)
    EventFilter.INFO -> !incident.isBrief && eventSeverity(incident) == EventSeverity.INFO
    EventFilter.INSTALLS -> eventKind(incident) == EventKind.INSTALLED
    EventFilter.CRASHES -> eventKind(incident) == EventKind.CRASHED
    EventFilter.BRIEF -> incident.isBrief
}

/** The filters worth offering: Installs, Crashes and Brief only once the observer has sent such an event. */
internal fun availableEventFilters(incidents: List<FleetIncident>): List<EventFilter> = EventFilter.entries.filter { filter ->
    when (filter) {
        EventFilter.INSTALLS, EventFilter.CRASHES, EventFilter.BRIEF -> incidents.any(filter::matches)
        else -> true
    }
}

/** Newest first, grouped by calendar day in the device zone. */
internal fun groupEventsByDay(
    incidents: List<FleetIncident>,
    zone: ZoneId = ZoneId.systemDefault(),
): List<Pair<LocalDate, List<FleetIncident>>> = incidents
    .sortedByDescending(FleetIncident::startedAt)
    .groupBy { it.startedAt.atZone(zone).toLocalDate() }
    .toList()

internal fun dayLabel(date: LocalDate, today: LocalDate = LocalDate.now()): String = when (date) {
    today -> "Today"
    today.minusDays(1) -> "Yesterday"
    else -> date.format(DateTimeFormatter.ofPattern(if (date.year == today.year) "EEEE, MMM d" else "EEE, MMM d, yyyy"))
}

private fun timeOfDay(instant: Instant): String = DateTimeFormatter.ofPattern("HH:mm")
    .withZone(ZoneId.systemDefault())
    .format(instant)

@Composable
internal fun EventsScreen(feed: MobileFeed?) {
    if (feed == null) {
        EmptyState(Icons.Outlined.Event, "No events yet", "Connect a feed to see confirmed incidents and recoveries.")
        return
    }
    var chosen by rememberSaveable { mutableStateOf(EventFilter.ALL) }
    val filters = remember(feed.incidents) { availableEventFilters(feed.incidents) }
    val filter = chosen.takeIf { it in filters } ?: EventFilter.ALL
    val attentionCount = remember(feed.incidents) { feed.incidents.count(::eventNeedsAttention) }
    val visible = remember(feed.incidents, filter) { feed.incidents.filter { filter.matches(it) } }
    val groups = remember(visible) { groupEventsByDay(visible) }

    LazyColumn(
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item {
            SectionHeading(
                "Events",
                buildString {
                    append("${feed.incidents.size} recent event${if (feed.incidents.size == 1) "" else "s"}")
                    if (attentionCount > 0) append(" · $attentionCount need${if (attentionCount == 1) "s" else ""} attention")
                },
            )
        }
        item {
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                filters.forEach { candidate ->
                    FilterChip(
                        selected = filter == candidate,
                        onClick = { chosen = candidate },
                        label = { Text(candidate.label) },
                    )
                }
            }
        }
        if (visible.isEmpty()) {
            item { InlineEmpty(if (feed.incidents.isEmpty()) "No confirmed incidents" else "No events match this filter") }
        }
        groups.forEach { (date, dayEvents) ->
            item(key = "day-$date") {
                Text(
                    dayLabel(date),
                    modifier = Modifier.padding(top = 6.dp),
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            items(dayEvents, key = FleetIncident::id) { EventCard(it) }
        }
        item { Spacer(Modifier.height(8.dp)) }
    }
}

@Composable
private fun severityColor(severity: EventSeverity): Color = when (severity) {
    EventSeverity.CRITICAL -> MaterialTheme.colorScheme.error
    EventSeverity.WARNING -> MaterialTheme.colorScheme.tertiary
    EventSeverity.INFO -> MaterialTheme.colorScheme.secondary
}

internal fun eventIcon(severity: EventSeverity, kind: EventKind): ImageVector = when {
    kind == EventKind.BRIEF -> Icons.Outlined.Timelapse
    kind == EventKind.INSTALLED -> Icons.Outlined.DownloadDone
    kind == EventKind.CRASHED -> Icons.Outlined.BugReport
    kind == EventKind.RESTARTED -> Icons.Outlined.RestartAlt
    severity == EventSeverity.CRITICAL -> Icons.Outlined.ErrorOutline
    severity == EventSeverity.WARNING -> Icons.Outlined.WarningAmber
    kind == EventKind.RECOVERED -> Icons.Outlined.CheckCircle
    else -> Icons.Outlined.Info
}

/**
 * Installs and restarts are news, not recoveries, so they take the app's accent rather than the recovery green.
 * A brief problem is muted grey: neither the warning amber nor the recovery green.
 */
@Composable
internal fun eventColor(severity: EventSeverity, kind: EventKind): Color = when {
    kind == EventKind.BRIEF -> MaterialTheme.colorScheme.onSurfaceVariant
    severity != EventSeverity.INFO -> severityColor(severity)
    kind == EventKind.INSTALLED || kind == EventKind.RESTARTED -> MaterialTheme.colorScheme.primary
    else -> severityColor(severity)
}

/** The word in an event's pill: what happened for the new kinds, how serious it is for a status change. */
internal fun eventPillLabel(incident: FleetIncident): String = when (eventKind(incident)) {
    EventKind.INSTALLED -> "Installed"
    EventKind.CRASHED -> "Crash"
    EventKind.RESTARTED -> "Restarted"
    EventKind.BRIEF -> "Brief"
    EventKind.RECOVERED, EventKind.STATUS -> incident.severity.replaceFirstChar(Char::uppercase)
}

@Composable
private fun EventCard(event: FleetIncident) {
    val severity = eventSeverity(event)
    val kind = eventKind(event)
    val color = eventColor(severity, kind)
    FleetCard {
        Row(modifier = Modifier.padding(14.dp), verticalAlignment = Alignment.Top) {
            Surface(shape = CircleShape, color = color.copy(alpha = 0.14f), modifier = Modifier.size(38.dp)) {
                Icon(
                    eventIcon(severity, kind),
                    contentDescription = null,
                    tint = color,
                    modifier = Modifier.padding(9.dp),
                )
            }
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    Text(
                        event.title,
                        modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = if (kind == EventKind.BRIEF) FontWeight.Medium else FontWeight.SemiBold,
                        color = if (kind == EventKind.BRIEF) MaterialTheme.colorScheme.onSurfaceVariant else Color.Unspecified,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        timeOfDay(event.startedAt),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Text(
                    if (kind == EventKind.STATUS || kind == EventKind.RECOVERED) "${event.hostName} · ${humanizeKind(event.kind)}" else event.hostName,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                event.detail?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
                StatusPill(eventPillLabel(event), color)
            }
        }
    }
}
