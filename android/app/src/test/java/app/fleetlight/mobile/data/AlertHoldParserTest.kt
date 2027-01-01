package app.fleetlight.mobile.data

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertHoldParserTest {
    private val feed = FeedParser().parse(
        checkNotNull(javaClass.classLoader?.getResource("alert-hold-feed.json")).readText(),
    )

    private fun host(id: String): FleetHost = feed.hosts.first { it.id == id }

    @Test
    fun readsTheObserversAlertHold() {
        assertEquals(300, feed.alertHoldSeconds)
    }

    @Test
    fun readsEachSettlingProblemInFeedOrder() {
        assertEquals(
            listOf(
                SettlingProblem("Disk I/O stalled tasks 36% of the last minute", Instant.parse("2026-12-24T12:39:42Z")),
                SettlingProblem("Memory pressure is high", Instant.parse("2026-12-24T12:41:20Z")),
            ),
            host("desk").settling,
        )
    }

    @Test
    fun settlingProblemsLeaveTheStateWarningsAndSummaryAlone() {
        val desk = host("desk")
        assertEquals(HostState.ONLINE, desk.state)
        assertEquals("online", desk.status)
        assertTrue(desk.warnings.isEmpty())
        assertTrue(desk.issueTypes.isEmpty())

        // A computer that already needs attention keeps only its real warning; the settling one stays apart.
        val garage = host("garage")
        assertEquals(listOf("Root disk is nearly full"), garage.warnings.map(HostWarning::title))
        assertEquals(listOf("Swap use is high"), garage.settling.map(SettlingProblem::title))

        // The derived summary counts the one real warning only.
        assertEquals(1, feed.summary.alerts)
        assertEquals(5, feed.summary.online)
    }

    @Test
    fun aRetryingComputerKeepsItsLastGoodCheck() {
        val server = host("server")
        assertEquals(HostState.ONLINE, server.state)
        assertEquals(Instant.parse("2026-12-24T12:37:10Z"), server.checkedAt)
        assertEquals(61.0, server.diskPercent)
        assertEquals(
            HostReachability(ReachabilityState.RETRYING, Instant.parse("2026-12-24T12:38:10Z"), "SSH connection unavailable"),
            server.reachability,
        )
        // The state is read loosely; since and detail are optional.
        assertEquals(HostReachability(ReachabilityState.RETRYING), host("attic").reachability)
    }

    @Test
    fun unknownReachabilityStatesAndMalformedEntriesAreIgnored() {
        val laptop = host("laptop")
        assertNull(laptop.reachability)
        // No title, a bare string and a blank title are dropped; a bad timestamp only loses the time.
        assertEquals(listOf(SettlingProblem("Fan is stuck", since = null)), laptop.settling)

        val old = host("old")
        assertNull(old.reachability)
        assertTrue(old.settling.isEmpty())
        assertTrue(host("attic").settling.isEmpty())
        assertNull(host("lab").reachability)
        assertNull(ReachabilityState.fromWire("offline"))
        assertNull(ReachabilityState.fromWire(null))
    }

    @Test
    fun briefIncidentsAreReadAsTheirOwnKind() {
        val brief = feed.incidents.filter(FleetIncident::isBrief)
        assertEquals(
            listOf("desk-brief-1798115982543", "desk-brief-1798100000000", "server-brief-1798099000000"),
            brief.map(FleetIncident::id),
        )
        assertEquals("Cleared after 1 min, before it alerted", brief.first().detail)
        assertEquals("info", brief.first().severity)
        assertFalse(feed.incidents.first { it.id.startsWith("garage") }.isBrief)
        assertFalse(feed.incidents.first { it.kind == "recovered" }.isBrief)
    }

    @Test
    fun anOlderFeedBehavesAsBefore() {
        val older = FeedParser().parse(checkNotNull(javaClass.classLoader?.getResource("demo-feed.json")).readText())
        assertNull(older.alertHoldSeconds)
        assertTrue(older.hosts.all { it.settling.isEmpty() && it.reachability == null })
        assertTrue(older.incidents.none(FleetIncident::isBrief))
    }

    @Test
    fun aNegativeOrNonNumericHoldIsDroppedAndZeroIsKept() {
        fun hold(value: String): Int? = FeedParser().parse(
            """{"schemaVersion": 1, "generatedAt": "2026-12-24T12:00:00Z", "alertHoldSeconds": $value, "hosts": []}""",
        ).alertHoldSeconds
        assertEquals(0, hold("0"))
        assertEquals(600, hold("600"))
        assertNull(hold("-60"))
        assertNull(hold("\"five minutes\""))
    }
}
