package app.fleetlight.mobile.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.HostApplication
import app.fleetlight.mobile.data.HostPresence
import app.fleetlight.mobile.data.CrashedProgram
import app.fleetlight.mobile.data.HostStability
import app.fleetlight.mobile.data.LinuxUpdate
import app.fleetlight.mobile.data.PressureRow
import app.fleetlight.mobile.data.ProgramUse
import app.fleetlight.mobile.data.StorageVolume
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

// ---------------------------------------------------------------------------
// Wording
// ---------------------------------------------------------------------------

/** "14.1 GB", "512 MB": sizes as the desktop app writes them, in powers of 1024. */
internal fun formatBytes(bytes: Long): String {
    val units = listOf("B", "KB", "MB", "GB", "TB", "PB")
    var value = bytes.coerceAtLeast(0).toDouble()
    var unit = 0
    while (value >= 1024.0 && unit < units.lastIndex) {
        value /= 1024.0
        unit++
    }
    return if (unit == 0 || value >= 100.0) {
        "${value.roundToInt()} ${units[unit]}"
    } else {
        String.format(Locale.US, "%.1f %s", value, units[unit])
    }
}

/** "3d 4h", "5h 12m", "42m": the two largest parts of a duration. */
internal fun formatSpan(seconds: Long): String {
    val total = seconds.coerceAtLeast(0)
    val days = total / 86_400
    val hours = total % 86_400 / 3_600
    val minutes = total % 3_600 / 60
    return when {
        days > 0 -> "${days}d ${hours}h"
        hours > 0 -> "${hours}h ${minutes}m"
        minutes > 0 -> "${minutes}m"
        else -> "under a minute"
    }
}

internal fun dayTime(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofPattern("EEE HH:mm", Locale.US).withZone(zone).format(instant)

internal fun dayDate(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofPattern("EEE d MMM", Locale.US).withZone(zone).format(instant)

/** When an allowance comes back: "resets in 4h 2m · Fri 03:59", or just the day once it is more than two days off. */
internal fun resetText(resetAt: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
    val seconds = Duration.between(now, resetAt).seconds
    return when {
        seconds <= 0 -> "reset due"
        seconds < 2 * 86_400 -> "resets in ${formatSpan(seconds)} · ${dayTime(resetAt, zone)}"
        else -> "resets in ${formatSpan(seconds)} · ${dayDate(resetAt, zone)}"
    }
}

/** "96% · not charging · 41 °C", from whatever the observer reported about the battery. */
internal fun batteryText(host: FleetHost): String? {
    val percent = host.batteryPercent ?: return null
    return buildList {
        add("${percent.roundToInt()}%")
        host.batteryState?.let(::add)
        host.batteryTemperatureCelsius?.let { add("${it.roundToInt()} °C") }
    }.joinToString(" · ")
}

/** The quiet line under a healthy machine: who is using it and how busy it is. */
internal fun hostFootnote(host: FleetHost): String = buildList {
    host.presence?.summary?.let(::add)
    host.loadAverage?.let { add("load ${formatDecimal(it)}") }
    host.uptimeSeconds?.let { add("up ${formatSpan(it)}") }
}.joinToString(" · ")

internal fun applicationToneLabel(tone: String): String = when (tone) {
    "current" -> "Current"
    "ready" -> "Update on the way"
    "waiting" -> "Waiting for publisher"
    "stuck" -> "Not updating"
    "absent" -> "Not installed"
    "offline" -> "Offline"
    else -> "Not checked"
}

@Composable
internal fun applicationToneColor(tone: String): Color = when (tone) {
    "current" -> MaterialTheme.colorScheme.secondary
    "ready" -> MaterialTheme.colorScheme.primary
    "waiting" -> MaterialTheme.colorScheme.onSurfaceVariant
    "stuck" -> MaterialTheme.colorScheme.error
    else -> MaterialTheme.colorScheme.onSurfaceVariant
}

internal fun applicationToneIcon(tone: String): ImageVector = when (tone) {
    "current" -> Icons.Outlined.CheckCircle
    "ready" -> Icons.Outlined.Schedule
    "waiting" -> Icons.Outlined.HourglassEmpty
    "stuck" -> Icons.Outlined.ErrorOutline
    else -> Icons.Outlined.HourglassEmpty
}

@Composable
internal fun levelColor(level: String): Color = when (level) {
    "bad" -> MaterialTheme.colorScheme.error
    "warning" -> MaterialTheme.colorScheme.tertiary
    else -> MaterialTheme.colorScheme.secondary
}

/** How much of an allowance is left reads the other way round from usage: little left is the bad end. */
@Composable
internal fun remainingColor(percent: Int): Color = when {
    percent < 10 -> MaterialTheme.colorScheme.error
    percent < 30 -> MaterialTheme.colorScheme.tertiary
    else -> MaterialTheme.colorScheme.secondary
}

// ---------------------------------------------------------------------------
// Small pieces
// ---------------------------------------------------------------------------

@Composable
internal fun ThinBar(fraction: Float, color: Color, modifier: Modifier = Modifier, height: Dp = 6.dp) {
    LinearProgressIndicator(
        progress = { fraction.coerceIn(0f, 1f) },
        modifier = modifier
            .fillMaxWidth()
            .height(height)
            .clip(RoundedCornerShape(999.dp)),
        color = color,
        trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
        strokeCap = StrokeCap.Round,
        gapSize = 0.dp,
        drawStopIndicator = {},
    )
}

/** Usage bar with a note under it, such as "14.1 GB of 30.5 GB". */
@Composable
internal fun UsageBarWithNote(label: String, percent: Double, note: String?) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        UsageBar(label, percent)
        if (note != null) {
            Text(note, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The last day in hourly slices: green reached, amber partly, red not reached, grey not checked. */
@Composable
internal fun AvailabilityStrip(shares: List<Double?>, modifier: Modifier = Modifier, height: Dp = 6.dp) {
    Row(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        shares.forEach { share ->
            val color = when {
                share == null -> MaterialTheme.colorScheme.surfaceContainerHighest
                share >= 0.99 -> MaterialTheme.colorScheme.secondary
                share >= 0.5 -> MaterialTheme.colorScheme.tertiary
                else -> MaterialTheme.colorScheme.error
            }
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(height)
                    .clip(RoundedCornerShape(2.dp))
                    .background(color),
            )
        }
    }
}

/**
 * The last day in words, over the hours that were checked at all. A day with one missed check must not read as
 * "100%", so anything short of every check keeps a decimal.
 */
internal fun availabilityText(shares: List<Double?>): String? {
    val checked = shares.filterNotNull()
    if (checked.isEmpty()) return null
    if (checked.all { it >= 0.9999 }) return "Reached on every check"
    val percent = (checked.average() * 100).coerceAtMost(99.9)
    return "Reached on ${String.format(Locale.US, "%.1f", percent)}% of checks"
}

/** Whether a pressure row has anything to say: all its figures are zero when nothing waited. */
internal fun pressureQuiet(row: PressureRow): Boolean =
    (row.percent ?: 0.0) == 0.0 && Regex("""\d+(?:\.\d+)?%""").findAll(row.detail.orEmpty()).all { it.value.trimEnd('%').toDouble() == 0.0 }

@Composable
private fun Dot(color: Color) {
    Box(
        modifier = Modifier
            .size(9.dp)
            .background(color, CircleShape),
    )
}

/** A row with a state dot, a title, a line of detail and a value at the end. */
@Composable
internal fun DotRow(
    title: String,
    detail: String?,
    color: Color,
    trailing: String? = null,
    trailingColor: Color = color,
    detailLines: Int = 3,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Dot(color)
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
            if (!detail.isNullOrBlank()) {
                Text(
                    detail,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = detailLines,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (trailing != null) {
            Spacer(Modifier.width(10.dp))
            Text(trailing, style = MaterialTheme.typography.labelMedium, color = trailingColor, fontWeight = FontWeight.SemiBold)
        }
    }
}

// ---------------------------------------------------------------------------
// Sections of a machine's page
// ---------------------------------------------------------------------------

@Composable
internal fun ActivitySection(presence: HostPresence) {
    DetailSection("Activity") {
        presence.summary?.let { summary ->
            Text(
                if (presence.inUse) "$summary · a restart or an update would interrupt this" else summary,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        presence.rows.forEach { row ->
            DotRow(
                title = row.title,
                detail = row.detail,
                color = if (row.active) MaterialTheme.colorScheme.secondary else MaterialTheme.colorScheme.outline,
            )
        }
    }
}

@Composable
internal fun PressureSection(rows: List<PressureRow>) {
    DetailSection("Pressure") {
        rows.forEach { row ->
            val color = levelColor(row.level)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(row.name, style = MaterialTheme.typography.bodyMedium)
                    row.percent?.let {
                        Text(
                            "${formatDecimal(it)}%",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = color,
                        )
                    }
                }
                row.percent?.let { ThinBar((it / 100.0).toFloat(), color) }
                (if (pressureQuiet(row)) "Nothing waited in the last five minutes" else row.detail)?.let {
                    Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
internal fun StorageSection(volumes: List<StorageVolume>) {
    DetailSection("Storage") {
        volumes.forEach { volume ->
            val free = volume.freeBytes
            val total = volume.totalBytes
            UsageBarWithNote(
                label = volume.mount,
                percent = volume.percent,
                note = listOfNotNull(
                    if (free != null && total != null) "${formatBytes(free)} free of ${formatBytes(total)}" else null,
                    if (volume.memory) "in memory" else null,
                ).joinToString(" · ").ifBlank { null },
            )
        }
    }
}

@Composable
private fun ProgramColumn(title: String, programs: List<ProgramUse>, valueOf: (ProgramUse) -> String, weightOf: (ProgramUse) -> Double) {
    val ceiling = programs.maxOfOrNull(weightOf)?.takeIf { it > 0.0 } ?: 1.0
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        programs.forEach { program ->
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(modifier = Modifier.fillMaxWidth()) {
                    Text(
                        if (program.count > 1) "${program.name} ×${program.count}" else program.name,
                        modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.bodyMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        valueOf(program),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                ThinBar((weightOf(program) / ceiling).toFloat(), MaterialTheme.colorScheme.primary, height = 3.dp)
            }
        }
    }
}

@Composable
internal fun ProgramsSection(cpu: List<ProgramUse>, memory: List<ProgramUse>) {
    DetailSection("Top programs") {
        if (cpu.isNotEmpty()) {
            ProgramColumn("CPU · share of one core", cpu, { "${formatDecimal(it.percent ?: 0.0)}%" }, { it.percent ?: 0.0 })
        }
        if (memory.isNotEmpty()) {
            ProgramColumn("Memory", memory, { formatBytes(it.bytes ?: 0L) }, { (it.bytes ?: 0L).toDouble() })
        }
    }
}

/**
 * A crashed program as the machine page lists it: its name and last crash, then, where the observer knows,
 * what it was running and where it was started and how it ended.
 */
internal fun crashLines(crash: CrashedProgram, zone: ZoneId = ZoneId.systemDefault()): List<String> {
    val heading = buildString {
        append(crash.name)
        if (crash.count > 1) append(" ×${crash.count}")
        crash.lastAt?.let { append(" · last ${dayTime(it, zone)}") }
    }
    val cause = listOfNotNull(crash.origin?.let { "from $it" }, crash.reason).joinToString(" · ")
    return listOfNotNull(
        heading,
        crash.command,
        cause.takeIf(String::isNotEmpty)?.replaceFirstChar(Char::uppercase),
    )
}

@Composable
internal fun StabilitySection(stability: HostStability) {
    DetailSection(stability.since?.let { "Stability · since boot ${dayTime(it)}" } ?: "Stability") {
        stability.crashCount?.let { count ->
            val dismissed = stability.crashesDismissedAt?.takeIf { !stability.crashAlert && count > 0 }
            DotRow(
                title = "Crashed programs",
                detail = listOfNotNull(
                    "None since boot".takeIf { stability.crashes.isEmpty() },
                    dismissed?.let { "Dismissed ${dayTime(it)}; a new crash alerts again" },
                ).joinToString("\n").ifBlank { null },
                color = when {
                    stability.crashAlert -> MaterialTheme.colorScheme.tertiary
                    count == 0 -> MaterialTheme.colorScheme.secondary
                    else -> MaterialTheme.colorScheme.outline
                },
                trailing = "$count",
            )
            if (stability.crashes.isNotEmpty()) {
                // Under the title, clear of the dot: each program, then what it ran and how it ended.
                Column(modifier = Modifier.padding(start = 19.dp, end = 28.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    stability.crashes.forEach { crash ->
                        val lines = crashLines(crash)
                        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Text(lines.first(), style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium)
                            lines.drop(1).forEach { line ->
                                Text(
                                    line,
                                    modifier = Modifier.padding(start = 10.dp),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
        }
        stability.oomKills?.let { kills ->
            DotRow(
                title = "Out-of-memory kills",
                detail = when {
                    stability.oomLastAt != null -> "Last seen ${dayTime(stability.oomLastAt)}"
                    kills > 0 -> "Programs the system ended to free memory"
                    else -> "None; memory never ran out"
                },
                color = when {
                    stability.oomLastAt != null -> MaterialTheme.colorScheme.tertiary
                    kills == 0 -> MaterialTheme.colorScheme.secondary
                    else -> MaterialTheme.colorScheme.outline
                },
                trailing = "$kills",
            )
        }
        stability.loggedErrors?.let { errors ->
            DotRow(
                title = "Logged errors",
                detail = (stability.loggedErrorSources?.let { "Most from $it" } ?: "None at error level") +
                    " · usually harmless noise; shown, not alerted",
                color = MaterialTheme.colorScheme.outline,
                trailing = "$errors" + if (stability.loggedErrorsCapped) "+" else "",
                trailingColor = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
internal fun ApplicationsSection(applications: List<HostApplication>) {
    DetailSection("Applications") {
        applications.forEach { application ->
            val color = applicationToneColor(application.tone)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    applicationToneIcon(application.tone),
                    contentDescription = applicationToneLabel(application.tone),
                    tint = color,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(application.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                    val note = if (application.tone == "current") application.method else application.detail
                    if (!note.isNullOrBlank()) {
                        Text(
                            note,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Spacer(Modifier.width(10.dp))
                Column(horizontalAlignment = Alignment.End) {
                    Text(
                        application.installed ?: "—",
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold,
                    )
                    if (application.tone != "current") {
                        Text(applicationToneLabel(application.tone), style = MaterialTheme.typography.labelSmall, color = color)
                    }
                }
            }
        }
    }
}

@Composable
internal fun LinuxUpdateSection(update: LinuxUpdate) {
    DetailSection("Linux updates") {
        KeyValueRow(
            "System packages",
            update.detail ?: linuxUpdateStateLabel(update.state),
            valueColor = if (update.availableCount > 0) MaterialTheme.colorScheme.primary else Color.Unspecified,
        )
        if (update.restartRequired || update.restartDetail != null) {
            KeyValueRow(
                "Restart",
                update.restartDetail ?: "Required",
                valueColor = if (update.restartRequired) MaterialTheme.colorScheme.tertiary else Color.Unspecified,
            )
        }
        if (update.packages.isNotEmpty()) {
            Text(
                "Waiting to install",
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                update.packages.take(PACKAGE_CHIPS).forEach { name -> MiniMetric("", name) }
                if (update.availableCount > PACKAGE_CHIPS) {
                    MiniMetric("", "+${update.availableCount - PACKAGE_CHIPS} more")
                }
            }
        }
        update.held.forEach { held ->
            DotRow(
                title = "${held.change} · held back",
                detail = held.reason?.let { "$it. It is installed as soon as it can be." },
                color = MaterialTheme.colorScheme.outline,
            )
        }
        update.checkedAt?.let {
            Text(
                "Packages checked ${relativeTime(it)}",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
internal fun RecentChangesSection(incidents: List<FleetIncident>) {
    DetailSection("Recent changes") {
        incidents.forEach { incident ->
            val severity = eventSeverity(incident)
            val kind = eventKind(incident)
            Row(verticalAlignment = Alignment.Top) {
                Icon(
                    eventIcon(severity, kind),
                    contentDescription = null,
                    tint = eventColor(severity, kind),
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(incident.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                    incident.detail?.takeIf(String::isNotBlank)?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                Spacer(Modifier.width(10.dp))
                Text(
                    dayTime(incident.startedAt),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

private const val PACKAGE_CHIPS = 24
