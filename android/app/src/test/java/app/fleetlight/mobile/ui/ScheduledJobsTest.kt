package app.fleetlight.mobile.ui

import app.fleetlight.mobile.data.FeedParser
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScheduledJobsTest {
    private fun parse(rows: String) = FeedParser().parse(
        """{"schemaVersion":1,"generatedAt":"2026-01-15T12:00:00Z",
           "hosts":[{"id":"server","scheduledJobs":[$rows]},{"id":"older"}]}""",
    )

    @Test
    fun backupPointsStayIndependentFromLastCheckAndFromOtherDestinations() {
        val jobs = parse("""
            {"id":"cloud","state":"failed","alerting":true,"backup":{"kind":"provider","status":"overdue",
             "backupAt":"2026-01-10T12:00:00Z","verifiedAt":"2026-01-11T12:00:00Z","checkedAt":"2026-01-15T12:00:00Z"}},
            {"id":"disk","state":"ok","backup":{"kind":"copy","status":"verified",
             "backupAt":"2026-01-15T02:00:00Z","verifiedAt":"2026-01-15T12:00:00Z","checkedAt":"2026-01-15T12:00:00Z"}},
            {"id":"bad","state":"ok","backup":{"kind":"copy","status":"verified","backupAt":"bad"}},
            {"id":"legacy","state":"ok"}
        """).hosts.first().scheduledJobs
        assertEquals(listOf("Overdue", "Verified", "Unverified", "Succeeded"), jobs.map { it.statusText() })
        assertTrue(jobs.first().alerting)
        assertEquals(Instant.parse("2026-01-10T12:00:00Z"), jobs.first().backup?.backupAt)
        assertEquals(Instant.parse("2026-01-11T12:00:00Z"), jobs.first().backup?.verifiedAt)
        assertNull(jobs.last().backup)
    }

    @Test
    fun showsARealFailureBeforeMutedAndRunningJobsWithoutChangingHostHealth() {
        val feed = parse(
            """
            {"id":"copy","state":"failed","quiet":true,"alerting":true},
            {"id":"sync","state":"running","lastResult":"failed","runningLong":true},
            {"id":"check","name":"Weekly check","state":"failed","alerting":true,"custom":true,
             "schedule":"Sundays at 04:30","detail":"Failed today","reason":"A required mount was unavailable.",
             "lastRunAt":"2026-01-11T02:35:47Z","nextRunAt":"2026-01-18T02:40:45Z",
             "lastSuccessAt":"2026-01-04T02:38:35Z","failuresInARow":2}
            """,
        )
        val jobs = feed.hosts.first().scheduledJobs.sortedBy { it.priority() }
        assertEquals(listOf("check", "sync", "copy"), jobs.map { it.id })
        val check = jobs.first()
        assertEquals("Failed", check.statusText())
        assertEquals(true, check.custom)
        assertEquals("Weekly check", check.name)
        assertEquals("Sundays at 04:30", check.schedule)
        assertEquals("Failed today", check.detail)
        assertEquals("A required mount was unavailable.", check.reason)
        assertEquals(2, check.failuresInARow)
        assertEquals(Instant.parse("2026-01-11T02:35:47Z"), check.lastRunAt)
        assertEquals(Instant.parse("2026-01-18T02:40:45Z"), check.nextRunAt)
        assertEquals(Instant.parse("2026-01-04T02:38:35Z"), check.lastSuccessAt)
        assertEquals("Running long", jobs[1].statusText())
        assertEquals("failed", jobs[1].lastResult)
        assertTrue(jobs[2].quiet)
        assertFalse(jobs[2].alerting)
        assertTrue(feed.hosts.last().scheduledJobs.isEmpty())
        assertTrue(feed.hosts.first().issueTypes.isEmpty())
        assertTrue(feed.jobs.isEmpty())
    }

    @Test
    fun ignoresBadRowsAndNeverProjectsStoppedTimersIntoTheFuture() {
        val jobs = parse(
            """null,12,{},{"id":""},{"id":"timer","scheduled":false,"alerting":true,
               "nextRunAt":"2026-01-16T00:00:00Z","lastRunAt":"bad","failuresInARow":-1},
               {"id":"older","state":"ok"}""",
        ).hosts.first().scheduledJobs
        assertEquals(2, jobs.size)
        val stopped = jobs.first()
        assertEquals("timer", stopped.name)
        assertEquals("Stopped", stopped.statusText())
        assertFalse(stopped.alerting)
        assertNull(stopped.nextRunAt)
        assertNull(stopped.lastRunAt)
        assertNull(stopped.failuresInARow)
        assertNull(jobs.last().custom)
        assertEquals("Succeeded", jobs.last().statusText())
    }
}
