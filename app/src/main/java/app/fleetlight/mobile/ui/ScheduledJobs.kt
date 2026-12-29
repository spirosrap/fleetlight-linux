package app.fleetlight.mobile.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.fleetlight.mobile.data.ScheduledJob

internal fun ScheduledJob.statusText(): String = when {
    scheduled == false -> "Stopped"
    runningLong -> "Running long"
    state == "running" -> if (backup != null) "Checking" else "Running"
    backup?.status == "overdue" -> "Overdue"
    backup?.status == "stale" -> "Check overdue"
    backup?.status == "stopped" -> "Checks stopped"
    backup?.status == "failed" -> "Check failed"
    backup != null && state != "failed" -> if (backup.status == "verified") "Verified" else "Unverified"
    state == "failed" -> "Failed"
    state == "ok" -> "Succeeded"
    else -> "No result"
}

internal fun ScheduledJob.priority(): Int = when {
    alerting -> 0
    runningLong -> 1
    state == "failed" -> 2
    state == "running" -> 3
    else -> 4
}

@Composable
internal fun ScheduledJobsSection(hostId: String, jobs: List<ScheduledJob>, observerName: String?) {
    val backups = jobs.filter { it.backup != null }.sortedBy { it.priority() }
    if (backups.isNotEmpty()) {
        DetailSection("Backups · ${backups.size}") {
            for (job in backups) {
                key(hostId, job.id) { ScheduledJobCard(job) }
            }
        }
    }
    val ordered = jobs.filter { it.backup == null }.sortedBy { it.priority() }
    if (ordered.isEmpty()) return
    val visible = maxOf(3, ordered.count { it.alerting || it.runningLong })
    var showAll by rememberSaveable(hostId) { mutableStateOf(false) }
    DetailSection("Scheduled jobs · ${ordered.size}") {
        observerName?.takeIf { it.isNotBlank() }?.let {
            Text(
                "Job status and alert settings from $it",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        for (job in if (showAll) ordered else ordered.take(visible)) {
            key(hostId, job.id) { ScheduledJobCard(job) }
        }
        if (ordered.size > visible) {
            TextButton(onClick = { showAll = !showAll }, modifier = Modifier.fillMaxWidth()) {
                Text(if (showAll) "Show fewer jobs" else "Show ${ordered.size - visible} more jobs")
            }
        }
    }
}

@Composable
private fun ScheduledJobCard(job: ScheduledJob) {
    var expanded by rememberSaveable(job.id, job.alerting) { mutableStateOf(job.alerting) }
    val colors = MaterialTheme.colorScheme
    val tone = when {
        job.alerting -> colors.error
        job.scheduled == false -> colors.onSurfaceVariant
        job.runningLong || job.state == "failed" -> colors.tertiary
        job.state == "running" -> colors.primary
        job.backup != null && job.backup.status != "verified" -> colors.onSurfaceVariant
        job.state == "ok" -> colors.secondary
        else -> colors.onSurfaceVariant
    }
    FleetCard(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth().animateContentSize()) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(job.name, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                Icon(
                    if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                    contentDescription = if (expanded) "Hide job details" else "Show job details",
                    modifier = Modifier.size(20.dp),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                StatusPill(job.statusText(), tone)
                val summary = listOfNotNull(job.schedule?.let { if (job.backup == null) it else "Check · $it" }, when {
                    job.quiet -> "Alerts muted"
                    job.alerting -> "Alert active"
                    else -> null
                }).joinToString(" · ")
                if (summary.isNotEmpty()) {
                    Text(summary, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
            }
            job.backup?.let { backup ->
                backup.backupAt?.let { KeyValueRow(if (backup.kind == "provider") "Restore point" else "Backup", dateTime(it)) }
                backup.verifiedAt?.let { KeyValueRow("Last verified", dateTime(it)) }
                backup.checkedAt?.takeIf { it != backup.verifiedAt }?.let { KeyValueRow("Last check", dateTime(it)) }
            }
            if (expanded) {
                HorizontalDivider()
                job.detail?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
                job.reason?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = tone) }
                if (job.backup == null) job.lastRunAt?.let { KeyValueRow("Last run", dateTime(it)) }
                job.nextRunAt?.let { KeyValueRow(if (job.backup == null) "Next run" else "Next check", dateTime(it)) }
                if (job.state == "running" || job.scheduled == false) {
                    when (job.lastResult) {
                        "failed" -> KeyValueRow("Last result", "Failed")
                        "ok" -> KeyValueRow("Last result", "Succeeded")
                    }
                }
                if (job.lastResult == "failed" || job.state == "failed") {
                    job.failuresInARow?.let { KeyValueRow("Consecutive failures", it.toString()) }
                    job.lastSuccessAt?.let { KeyValueRow("Last success", dateTime(it)) }
                }
                job.custom?.let { KeyValueRow("Type", if (it) "Custom job" else "System job") }
                if (job.id != job.name) {
                    Text(job.id, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
            }
        }
    }
}
