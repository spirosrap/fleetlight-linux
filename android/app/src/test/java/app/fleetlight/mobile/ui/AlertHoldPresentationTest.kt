package app.fleetlight.mobile.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Timelapse
import app.fleetlight.mobile.data.FeedParser
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.HostReachability
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.ReachabilityState
import app.fleetlight.mobile.data.SettlingProblem
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertHoldPresentationTest {
    private val feed = FeedParser().parse(
        checkNotNull(javaClass.classLoader?.getResource("alert-hold-feed.json")).readText(),
    )
    private val now = feed.generatedAt

    private fun host(id: String): FleetHost = feed.hosts.first { it.id == id }
    private fun incident(id: String): FleetIncident = feed.incidents.first { it.id == id }

    @Test
    fun durationsReadAsTheDesktopAppsWriteThem() {
        assertEquals("under a minute", lastedFor(Duration.ZERO))
        assertEquals("under a minute", lastedFor(Duration.ofSeconds(59)))
        assertEquals("under a minute", lastedFor(Duration.ofSeconds(-30)))
        assertEquals("1 min", lastedFor(Duration.ofSeconds(60)))
        assertEquals("2 min", lastedFor(Duration.ofSeconds(128)))
        assertEquals("59 min", lastedFor(Duration.ofMinutes(59)))
        assertEquals("1 h", lastedFor(Duration.ofMinutes(60)))
        assertEquals("1 h 5 min", lastedFor(Duration.ofMinutes(65)))
        assertEquals("26 h 1 min", lastedFor(Duration.ofMinutes(26 * 60 + 1)))
    }

    @Test
    fun aMachineCardSaysWhatIsBeingWatchedAndForHowLong() {
        assertEquals(
            "Watching: Disk I/O stalled tasks 36% of the last minute · for 2 min · 1 more",
            settlingLine(host("desk"), now),
        )
        assertEquals("Watching: Swap use is high · for 3 min", settlingLine(host("garage"), now))
        // Without a time the line only names the problem.
        assertEquals("Watching: Fan is stuck", settlingLine(host("laptop"), now))
        assertNull(settlingLine(host("server"), now))
        assertNull(settlingLine(host("old"), now))

        val several = FleetHost(
            "box", "Box", state = HostState.ONLINE,
            settling = listOf(SettlingProblem("A", now.minusSeconds(30)), SettlingProblem("B"), SettlingProblem("C")),
        )
        assertEquals("Watching: A · for under a minute · 2 more", settlingLine(several, now))
    }

    @Test
    fun aRetryingMachineSaysSinceWhenInLocalTime() {
        assertEquals("Retrying connection · since 12:38", retryingLine(host("server"), ZoneOffset.UTC))
        assertEquals("Retrying connection · since 14:38", retryingLine(host("server"), ZoneId.of("Europe/Athens")))
        assertEquals("Retrying connection", retryingLine(host("attic"), ZoneOffset.UTC))
        assertNull(retryingLine(host("desk"), ZoneOffset.UTC))
        assertNull(retryingLine(host("laptop"), ZoneOffset.UTC))

        // Once the hold runs out the observer sends it offline; a stray reachability entry then says nothing.
        val offline = host("server").copy(state = HostState.OFFLINE, status = "offline")
        assertNull(retryingLine(offline, ZoneOffset.UTC))
    }

    @Test
    fun aRetryingOrSettlingMachineKeepsItsNormalTone() {
        for (id in listOf("desk", "server", "attic", "laptop")) {
            assertFalse(id, host(id).hasIssue)
            assertFalse(id, FleetFilter.ISSUES.matches(host(id)))
        }
        // The card's issue line is still the healthy footnote, not the watched problem.
        assertFalse(hostCardLine(host("desk")).contains("Disk I/O"))
        assertTrue(host("garage").hasIssue)
        assertEquals("Root disk is nearly full: 94% used", hostIssueLine(host("garage")))
    }

    @Test
    fun aMachinesPageListsTheRetryAndEachProblemWithHowLongItHasBeenSeen() {
        assertEquals(
            listOf(WatchingRow("Retrying connection · since 12:38", "SSH connection unavailable · Showing its last good check")),
            watchingRows(host("server"), now, ZoneOffset.UTC),
        )
        assertEquals(
            listOf(
                WatchingRow("Disk I/O stalled tasks 36% of the last minute", "seen for 2 min"),
                WatchingRow("Memory pressure is high", "seen for under a minute"),
            ),
            watchingRows(host("desk"), now, ZoneOffset.UTC),
        )
        assertEquals(listOf(WatchingRow("Retrying connection", "Showing its last good check")), watchingRows(host("attic"), now, ZoneOffset.UTC))
        assertEquals(listOf(WatchingRow("Fan is stuck", null)), watchingRows(host("laptop"), now, ZoneOffset.UTC))
        assertTrue(watchingRows(host("lab"), now, ZoneOffset.UTC).isEmpty())
        assertTrue(watchingRows(host("old"), now, ZoneOffset.UTC).isEmpty())

        val both = FleetHost(
            "box", "Box", state = HostState.ONLINE,
            settling = listOf(SettlingProblem("Swap use is high", now.minusSeconds(65 * 60))),
            reachability = HostReachability(ReachabilityState.RETRYING, now.minusSeconds(90)),
        )
        assertEquals(
            listOf(
                WatchingRow("Retrying connection · since 12:40", "Showing its last good check"),
                WatchingRow("Swap use is high", "seen for 1 h 5 min"),
            ),
            watchingRows(both, now, ZoneOffset.UTC),
        )
    }

    @Test
    fun thePageSaysHowLongTheObserverWaitsUnlessItAlertsRightAway() {
        assertEquals("Fleetlight alerts once a problem lasts 5 min.", alertHoldNote(feed.alertHoldSeconds))
        assertEquals("Fleetlight alerts once a problem lasts 1 min.", alertHoldNote(60))
        assertEquals("Fleetlight alerts once a problem lasts 15 min.", alertHoldNote(900))
        assertNull(alertHoldNote(0))
        assertNull(alertHoldNote(null))
    }

    @Test
    fun alertSettingsNameTheHoldAndWhereItIsSet() {
        assertEquals(
            "Alerts wait 5 min before notifying (set in Fleetlight on Desk)",
            alertHoldSetting(feed.alertHoldSeconds, feed.observer.name),
        )
        assertEquals("Alerts wait 10 min before notifying (set in Fleetlight on Desk)", alertHoldSetting(600, " Desk "))
        assertEquals("Alerts notify right away", alertHoldSetting(0, "Desk"))
        // An observer that leaves out its name falls back to "Fleetlight"; say where without repeating it.
        assertEquals("Alerts wait 3 min before notifying (set in Fleetlight on the observer)", alertHoldSetting(180, "Fleetlight"))
        assertEquals("Alerts wait 3 min before notifying (set in Fleetlight on the observer)", alertHoldSetting(180, null))
        // An older observer says nothing about it, so neither does the app.
        assertNull(alertHoldSetting(null, "Desk"))
    }

    @Test
    fun briefEventsAreMutedAndNeverCountAsProblems() {
        val brief = incident("desk-brief-1798115982543")
        assertEquals(EventKind.BRIEF, eventKind(brief))
        assertEquals(EventKind.BRIEF, eventKind(incident("server-brief-1798099000000")))
        assertEquals("Brief", eventPillLabel(brief))
        assertEquals(Icons.Outlined.Timelapse, eventIcon(eventSeverity(brief), EventKind.BRIEF))
        assertFalse(eventNeedsAttention(brief))
        assertFalse(EventFilter.ATTENTION.matches(brief))
        assertFalse(EventFilter.INFO.matches(brief))
        assertTrue(EventFilter.ALL.matches(brief))
        assertTrue(EventFilter.BRIEF.matches(brief))

        // Even a brief event an observer marks as a warning stays out of Needs attention.
        val loud = brief.copy(severity = "warning")
        assertEquals(EventKind.BRIEF, eventKind(loud))
        assertFalse(eventNeedsAttention(loud))
        assertFalse(EventFilter.ATTENTION.matches(loud))

        val warning = incident("garage-attention-1798115900000")
        val recovered = incident("server-recovered-1798099500000")
        assertTrue(eventNeedsAttention(warning))
        assertFalse(EventFilter.BRIEF.matches(warning))
        assertFalse(EventFilter.BRIEF.matches(recovered))
        assertTrue(EventFilter.INFO.matches(recovered))
        assertEquals(1, feed.incidents.count(::eventNeedsAttention))
    }

    @Test
    fun theBriefFilterAppearsOnlyOnceTheObserverSendsBriefEvents() {
        assertEquals(
            listOf(EventFilter.ALL, EventFilter.ATTENTION, EventFilter.INFO, EventFilter.BRIEF),
            availableEventFilters(feed.incidents),
        )
        val older = feed.incidents.filterNot { eventKind(it) == EventKind.BRIEF }
        assertEquals(listOf(EventFilter.ALL, EventFilter.ATTENTION, EventFilter.INFO), availableEventFilters(older))
    }

    @Test
    fun aSharedMachineSummaryMentionsTheRetryAndWhatIsWatched() {
        val server = hostSummary(host("server"))
        assertTrue(server, server.contains("Retrying connection · since "))
        val desk = hostSummary(host("desk"))
        assertTrue(desk, desk.contains("Watching: Disk I/O stalled tasks 36% of the last minute"))
        assertTrue(desk, desk.contains("Watching: Memory pressure is high"))
        assertFalse(hostSummary(host("old")).contains("Watching"))
    }
}
