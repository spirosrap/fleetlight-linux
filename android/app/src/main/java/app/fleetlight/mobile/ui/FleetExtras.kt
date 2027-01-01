package app.fleetlight.mobile.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.fleetlight.mobile.data.AgentQuota
import app.fleetlight.mobile.data.QuotaWindow
import app.fleetlight.mobile.data.RunningJob
import app.fleetlight.mobile.data.SoftwareGroup
import app.fleetlight.mobile.data.SoftwareSummary
import app.fleetlight.mobile.data.WatchedSite
import java.time.Instant

/** One line for an agent's plan: "Max 5x $100 · renews Wed 9 Dec". */
internal fun agentPlanLine(agent: AgentQuota): String? = listOfNotNull(
    agent.plan,
    agent.renewalAt?.let { (if (agent.renewalEnds) "ends " else "renews ") + dayDate(it) },
).joinToString(" · ").ifBlank { null }

/** Why an agent's figures cannot be trusted as they stand, if they cannot. */
internal fun agentTrouble(agent: AgentQuota): String? = when {
    agent.stale != null -> "Showing the last reading · ${agent.stale}"
    agent.state != "ok" -> agent.detail ?: "Not available"
    else -> null
}

/** The window that runs out first: the one an agent's headline figure is about. */
internal fun tightestWindow(agent: AgentQuota): QuotaWindow? = agent.windows.minByOrNull(QuotaWindow::remainingPercent)

/**
 * Remaining allowance of each coding agent, as the cards at the top of the desktop app. Closed, each agent is one
 * line about the window that runs out first; a tap opens every window with its plan and renewal.
 */
@Composable
internal fun AgentQuotaCard(agents: List<AgentQuota>, observerName: String, now: Instant = Instant.now()) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    FleetCard(onClick = { expanded = !expanded }, modifier = Modifier.animateContentSize()) {
        Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(if (expanded) 14.dp else 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Overline("Agent quota", color = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.weight(1f))
                agents.mapNotNull(AgentQuota::checkedAt).maxOrNull()?.let {
                    Text(
                        "$observerName · ${relativeTime(it, now)}",
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Spacer(Modifier.width(6.dp))
                Icon(
                    if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                    contentDescription = if (expanded) "Show less" else "Show every window",
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp),
                )
            }
            agents.forEachIndexed { index, agent ->
                if (expanded && index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
                if (expanded) AgentQuotaDetail(agent, now) else AgentQuotaLine(agent, now)
            }
        }
    }
}

@Composable
private fun AgentQuotaLine(agent: AgentQuota, now: Instant) {
    val window = tightestWindow(agent)
    val percent = agent.remainingPercent ?: window?.remainingPercent
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(agent.name, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.width(10.dp))
            Text(
                agentTrouble(agent)?.takeIf { window == null }
                    ?: listOfNotNull(window?.label, window?.resetAt?.let { resetText(it, now) }).joinToString(" · "),
                modifier = Modifier.weight(1f),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (percent != null) {
                Spacer(Modifier.width(10.dp))
                Text(
                    "$percent% left",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = remainingColor(percent),
                )
            }
        }
        if (percent != null) ThinBar(percent / 100f, remainingColor(percent), height = 5.dp)
        agentTrouble(agent)?.takeIf { window != null }?.let {
            Text(
                it,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.tertiary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun AgentQuotaDetail(agent: AgentQuota, now: Instant) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f)) {
                Text(agent.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                agentPlanLine(agent)?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            agent.remainingPercent?.let { percent ->
                Column(horizontalAlignment = Alignment.End) {
                    Text(
                        "$percent%",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = remainingColor(percent),
                    )
                    Text("left", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        agent.windows.forEach { window ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(
                        window.label,
                        modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.bodySmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(
                        listOfNotNull("${window.remainingPercent}% left", window.resetAt?.let { resetText(it, now) })
                            .joinToString(" · "),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                    )
                }
                ThinBar(window.remainingPercent / 100f, remainingColor(window.remainingPercent))
            }
        }
        agentTrouble(agent)?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary)
        }
    }
}

/** Updates and restarts the observer is carrying out at the moment. */
@Composable
internal fun RunningJobsCard(jobs: List<RunningJob>, now: Instant = Instant.now()) {
    FleetCard(containerColor = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.45f)) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            jobs.forEach { job ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            (if (job.kind == "restart") "Restarting " else "Updating ${job.name} on ") + job.hostName,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Text(
                            listOfNotNull(job.phase, job.startedAt?.let { "started ${relativeTime(it, now)}" }).joinToString(" · "),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

internal fun siteHealthy(site: WatchedSite): Boolean = site.state == "ok"

internal fun siteMethodLine(method: String?): String? = when (method) {
    "direct_api" -> "Last full refresh via direct API"
    "firefox_fallback" -> "Last full refresh via Firefox fallback"
    else -> null
}

/** The observer's line about a site, without repeating the name the row is already titled with. */
internal fun siteDetail(site: WatchedSite): String? = site.detail?.let { detail ->
    if (detail.startsWith(site.name + " ")) detail.removePrefix(site.name + " ").replaceFirstChar(Char::uppercase) else detail
}

/** Websites the observer watches, with whether each is fresh. */
@Composable
internal fun SitesCard(sites: List<WatchedSite>) {
    FleetCard {
        Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Overline("Websites")
            sites.forEach { site ->
                val healthy = siteHealthy(site)
                val unchecked = site.state == "unknown"
                DotRow(
                    title = site.name,
                    detail = listOfNotNull(
                        siteMethodLine(site.collectionMethod),
                        siteDetail(site),
                        site.productCount?.let { "$it products" },
                        site.checkedAt?.let { "checked ${relativeTime(it)}" },
                    ).joinToString(" · "),
                    color = when {
                        unchecked -> MaterialTheme.colorScheme.outline
                        healthy -> MaterialTheme.colorScheme.secondary
                        else -> MaterialTheme.colorScheme.error
                    },
                    trailing = when {
                        unchecked -> "Not checked"
                        healthy -> "Fresh"
                        site.state == "stale" -> "Stale"
                        else -> "Unavailable"
                    },
                )
            }
        }
    }
}

@Composable
private fun SoftwareGroupRows(title: String, note: String, groups: List<SoftwareGroup>, warning: Boolean) {
    if (groups.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column {
            Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        groups.forEach { group ->
            Row(verticalAlignment = Alignment.Top) {
                Icon(
                    if (warning) Icons.Outlined.WarningAmber else applicationToneIcon("ready"),
                    contentDescription = null,
                    tint = if (warning) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        listOfNotNull(group.name, group.latest).joinToString(" "),
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Medium,
                    )
                    Text(
                        group.hosts.joinToString(", "),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    (group.reason ?: group.detail)?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

/** The observer's Software page in brief: what is not updating, what is on its way, what a publisher still owes. */
@Composable
internal fun SoftwareSummaryCard(software: SoftwareSummary, automaticUpdates: Boolean?) {
    val attention = software.tone == "attention" || software.stuck > 0
    FleetCard {
        Column(modifier = Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Overline("Software", color = if (attention) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.secondary)
                Text(software.headline, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text(
                    listOfNotNull(
                        "${software.current} current",
                        software.ready.takeIf { it > 0 }?.let { "$it on the way" },
                        software.waiting.takeIf { it > 0 }?.let { "$it waiting" },
                        software.stuck.takeIf { it > 0 }?.let { "$it not updating" },
                        automaticUpdates?.let { if (it) "automatic updates on" else "automatic updates off" },
                    ).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            SoftwareGroupRows(
                "Not updating",
                "A newer release exists and nothing is going to install it",
                software.stuckGroups,
                warning = true,
            )
            SoftwareGroupRows(
                "On the way",
                if (automaticUpdates == false) "Ready to install" else "Installed at the next automatic update",
                software.readyGroups,
                warning = false,
            )
            SoftwareGroupRows(
                "Waiting for a publisher",
                "Released, but not yet offered where these machines install from",
                software.waitingGroups,
                warning = false,
            )
            if (software.recent.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Recently installed", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    software.recent.forEach { install ->
                        Row(verticalAlignment = Alignment.Top) {
                            Icon(
                                Icons.Outlined.CheckCircle,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.secondary,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(Modifier.width(10.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    install.title + (install.packages?.let { " · $it package" + if (it == 1) "" else "s" } ?: ""),
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.Medium,
                                )
                                Text(
                                    install.hosts.joinToString(", "),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            install.at?.let {
                                Spacer(Modifier.width(10.dp))
                                Text(
                                    relativeTime(it),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
