package app.fleetlight.mobile.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.SystemUpdate
import app.fleetlight.mobile.data.SystemUpdateState
import app.fleetlight.mobile.data.systemUpdateWhat

// ---------------------------------------------------------------------------
// Wording
// ---------------------------------------------------------------------------

/** Green for nothing to install, blue for on its way, amber for needs you, grey for not known. */
internal enum class SystemUpdateTone { GOOD, ACCENT, WARNING, MUTED }

internal fun systemUpdateTone(update: SystemUpdate): SystemUpdateTone = when (update.state) {
    SystemUpdateState.CURRENT -> SystemUpdateTone.GOOD
    SystemUpdateState.AVAILABLE -> if (update.automatic) SystemUpdateTone.ACCENT else SystemUpdateTone.WARNING
    SystemUpdateState.RESTART -> SystemUpdateTone.ACCENT
    SystemUpdateState.BLOCKED -> SystemUpdateTone.WARNING
    SystemUpdateState.UNKNOWN -> SystemUpdateTone.MUTED
}

@Composable
internal fun systemUpdateColor(tone: SystemUpdateTone): Color = when (tone) {
    SystemUpdateTone.GOOD -> MaterialTheme.colorScheme.secondary
    SystemUpdateTone.ACCENT -> MaterialTheme.colorScheme.primary
    SystemUpdateTone.WARNING -> MaterialTheme.colorScheme.tertiary
    SystemUpdateTone.MUTED -> MaterialTheme.colorScheme.onSurfaceVariant
}

/** The short status on a machine card and in Updates: "Up to date", "Omarchy 4.7.0 ready", "macOS 27.3.1 needs you". */
internal fun systemUpdateStatus(update: SystemUpdate): String = when (update.state) {
    SystemUpdateState.CURRENT -> "Up to date"
    SystemUpdateState.AVAILABLE -> {
        val what = systemUpdateWhat(update.newRelease, update.count)
        val plural = update.newRelease == null && update.count != 1
        when {
            update.automatic -> "$what ready"
            plural -> "$what need you"
            else -> "$what needs you"
        }
    }
    SystemUpdateState.RESTART -> "Restart to finish"
    SystemUpdateState.BLOCKED -> "Can't update"
    SystemUpdateState.UNKNOWN -> update.summary
}

/** The status on a machine's page, where the line under it says who installs it: "macOS 27.3.1 available". */
internal fun systemUpdateHeadline(update: SystemUpdate): String = when (update.state) {
    SystemUpdateState.AVAILABLE -> "${systemUpdateWhat(update.newRelease, update.count)} available"
    else -> systemUpdateStatus(update)
}

/** Who installs what is waiting: "Installs automatically · macOS", "Fleetlight installs it" or "Needs you". */
internal fun systemUpdateInstaller(update: SystemUpdate): String? {
    if (update.state != SystemUpdateState.AVAILABLE) return null
    if (!update.automatic) return "Needs you"
    val installer = update.installer
    return when {
        installer == null -> "Installs automatically"
        installer.equals("Fleetlight", ignoreCase = true) -> "Fleetlight installs it"
        else -> "Installs automatically · $installer"
    }
}

/** The observer's longer line, unless it only repeats what the page already says. */
internal fun systemUpdateNote(update: SystemUpdate): String? {
    val shown = listOfNotNull(systemUpdateHeadline(update), systemUpdateInstaller(update))
    return (update.detail ?: update.summary).takeUnless { note -> shown.any { it.equals(note, ignoreCase = true) } }
}

/** The release a machine runs, from the newest source that names it. */
internal fun systemRelease(host: FleetHost): String =
    host.systemUpdate?.release ?: host.distinctOperatingSystem ?: host.platformLabel

/** "macOS 27.3" rather than "macOS · macOS 27.3"; "Linux · Omarchy 4.6.1" where the release does not name the platform. */
internal fun hostSystemLabel(host: FleetHost): String {
    val release = host.systemUpdate?.release ?: host.distinctOperatingSystem ?: return host.platformLabel
    return if (release.startsWith(host.platformLabel, ignoreCase = true)) release else "${host.platformLabel} · $release"
}

internal data class SystemStatusLine(val release: String, val status: String, val tone: SystemUpdateTone)

/** What a machine card says about its system, or null for an observer that does not report it. */
internal fun systemStatusLine(host: FleetHost): SystemStatusLine? {
    val update = host.systemUpdate ?: return null
    return SystemStatusLine(systemRelease(host), systemUpdateStatus(update), systemUpdateTone(update))
}

/** Needs you first, then on its way, then not known, then up to date; by name within each. */
private fun systemUpdateRank(update: SystemUpdate): Int = when (update.state) {
    SystemUpdateState.AVAILABLE -> if (update.automatic) 1 else 0
    SystemUpdateState.BLOCKED -> 0
    SystemUpdateState.RESTART -> 1
    SystemUpdateState.UNKNOWN -> 2
    SystemUpdateState.CURRENT -> 3
}

internal data class SystemUpdatesOverview(
    val headline: String,
    val detail: String,
    val tone: SystemUpdateTone,
    val hosts: List<FleetHost>,
)

private fun plural(n: Int, one: String, many: String): String = "$n ${if (n == 1) one else many}"

/** The Updates tab's operating systems: a headline, the counts behind it, and every reporting computer in order. */
internal fun systemUpdatesOverview(hosts: List<FleetHost>): SystemUpdatesOverview? {
    val listed = hosts.filter { it.systemUpdate != null }.sortedWith(
        compareBy<FleetHost>({ it.systemUpdate?.let(::systemUpdateRank) }, { it.name.lowercase() }),
    )
    if (listed.isEmpty()) return null
    val updates = listed.mapNotNull(FleetHost::systemUpdate)
    val needing = updates.count(SystemUpdate::needsInstall)
    val itself = updates.count { it.state == SystemUpdateState.AVAILABLE && it.automatic }
    val needsYou = updates.count { it.state == SystemUpdateState.AVAILABLE && !it.automatic }
    val restart = updates.count { it.state == SystemUpdateState.RESTART }
    val blocked = updates.count { it.state == SystemUpdateState.BLOCKED }
    val current = updates.count { it.state == SystemUpdateState.CURRENT }
    val unknown = updates.count { it.state == SystemUpdateState.UNKNOWN }
    val headline = when {
        needing > 0 -> "${plural(needing, "computer needs", "computers need")} a system install"
        unknown == 0 -> "All computers up to date"
        current == 0 -> "System updates not checked"
        else -> "$current of ${listed.size} computers up to date"
    }
    val detail = buildList {
        if (itself > 0) add(plural(itself, "installs itself", "install themselves"))
        if (needsYou > 0) add(plural(needsYou, "needs you", "need you"))
        if (restart > 0) add(plural(restart, "needs a restart", "need a restart"))
        if (blocked > 0) add("$blocked can't update")
        if (needing > 0 && current > 0) add("$current up to date")
        if (unknown > 0) add("$unknown not checked")
    }.joinToString(" · ")
    val tone = when {
        needsYou > 0 || blocked > 0 -> SystemUpdateTone.WARNING
        needing > 0 -> SystemUpdateTone.ACCENT
        unknown == 0 -> SystemUpdateTone.GOOD
        else -> SystemUpdateTone.MUTED
    }
    return SystemUpdatesOverview(headline, detail, tone, listed)
}

/** A computer's line in Updates: its release, and for one that needs you or could not be checked, why. */
internal fun systemUpdateRowDetail(host: FleetHost): String {
    val update = host.systemUpdate
    val tone = update?.let(::systemUpdateTone)
    val why = update?.detail?.takeIf { tone == SystemUpdateTone.WARNING || tone == SystemUpdateTone.MUTED }
    return listOfNotNull(systemRelease(host), why).joinToString(" · ")
}

// ---------------------------------------------------------------------------
// A machine's page
// ---------------------------------------------------------------------------

@Composable
internal fun SystemUpdateSection(host: FleetHost, update: SystemUpdate) {
    val tone = systemUpdateTone(update)
    val color = systemUpdateColor(tone)
    DetailSection("System") {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                systemRelease(host),
                modifier = Modifier.weight(1f),
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
            )
            Spacer(Modifier.width(8.dp))
            StatusPill(systemUpdateHeadline(update), color)
        }
        systemUpdateInstaller(update)?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium,
                color = if (tone == SystemUpdateTone.WARNING) color else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        systemUpdateNote(update)?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (update.items.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                update.items.forEach { MiniMetric("", it) }
            }
        }
        if (update.restartRequired) {
            Text("Restart needed", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary)
        }
        update.checkedAt?.let {
            Text(
                "Checked ${relativeTime(it)}",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        host.kernel?.let { KeyValueRow("Kernel", it) }
        host.architecture?.let { KeyValueRow("Architecture", it) }
    }
}

// ---------------------------------------------------------------------------
// Updates tab
// ---------------------------------------------------------------------------

/** Every computer's operating system, those that need a system install first. */
@Composable
internal fun OperatingSystemsCard(overview: SystemUpdatesOverview) {
    FleetCard {
        Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Overline("Operating systems", color = systemUpdateColor(overview.tone))
                Text(overview.headline, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                if (overview.detail.isNotEmpty()) {
                    Text(
                        overview.detail,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                overview.hosts.forEach { host ->
                    val update = host.systemUpdate ?: return@forEach
                    val tone = systemUpdateTone(update)
                    DotRow(
                        title = host.name,
                        detail = systemUpdateRowDetail(host),
                        color = systemUpdateColor(tone),
                        trailing = systemUpdateStatus(update),
                    )
                }
            }
        }
    }
}
