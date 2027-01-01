package app.fleetlight.mobile.widget

import app.fleetlight.mobile.data.AgentQuota
import app.fleetlight.mobile.data.FeedObserver
import app.fleetlight.mobile.data.FeedParser
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.FleetSummary
import app.fleetlight.mobile.data.HostReachability
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.HostWarning
import app.fleetlight.mobile.data.MobileFeed
import app.fleetlight.mobile.data.ReachabilityState
import app.fleetlight.mobile.data.SettlingProblem
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetSnapshotTest {
    private val now = Instant.parse("2026-12-04T10:00:00Z")

    private fun feed(hosts: List<FleetHost>, generatedAt: Instant = now.minusSeconds(40), online: Int = hosts.size) = MobileFeed(
        schemaVersion = 1,
        generatedAt = generatedAt,
        observer = FeedObserver(name = "Desk"),
        summary = FleetSummary(total = hosts.size, online = online),
        hosts = hosts,
        linuxUpdates = emptyList(),
        incidents = emptyList(),
        metrics = emptyList(),
    )

    private fun troubled(id: String, vararg lines: String) = FleetHost(
        id, id.replaceFirstChar(Char::uppercase), state = HostState.ATTENTION,
        warnings = lines.map { HostWarning(title = it) },
    )

    @Test
    fun `a healthy fleet says so`() {
        val hosts = listOf(
            FleetHost("a", "A", state = HostState.ONLINE),
            FleetHost("b", "B", state = HostState.ONLINE),
            FleetHost("c", "C", state = HostState.OFFLINE),
        )
        val snapshot = widgetSnapshot(feed(hosts, online = 2), now, ZoneOffset.UTC)
        assertEquals("2/3 online", snapshot.title)
        assertEquals("All healthy", snapshot.headline)
        assertFalse(snapshot.attention)
        assertTrue(snapshot.problems.isEmpty())
        assertEquals("Updated 09:59 · Desk", snapshot.footer)
        assertFalse(snapshot.outdated)
        assertEquals(listOf(WidgetTone.GOOD, WidgetTone.GOOD, WidgetTone.AWAY), snapshot.ring)
        assertEquals(
            listOf(WidgetHost("A", WidgetTone.GOOD), WidgetHost("B", WidgetTone.GOOD), WidgetHost("C", WidgetTone.AWAY)),
            snapshot.hosts,
        )
    }

    @Test
    fun `machines needing attention are counted and named with their first problem`() {
        val hosts = listOf(
            troubled("dell", "quickshell crashed at 04:53", "Memory usage is high"),
            FleetHost("ok", "Ok", state = HostState.ONLINE),
            troubled("pop", "chromium crashed at 03:44"),
            troubled("three", "Root disk is nearly full"),
            troubled("four", "Memory usage is high"),
            FleetHost("server", "Server", state = HostState.OFFLINE, usuallyOnline = true),
        )
        val snapshot = widgetSnapshot(feed(hosts, online = 5), now, ZoneOffset.UTC)
        assertEquals("5/6 online", snapshot.title)
        assertEquals("5 need attention", snapshot.headline)
        assertTrue(snapshot.attention)
        assertEquals(
            listOf("Dell · quickshell crashed at 04:53", "Pop · chromium crashed at 03:44", "Three · Root disk is nearly full"),
            snapshot.problems.take(3),
        )
        assertEquals(5, snapshot.problems.size)
        assertEquals(WidgetHost("Dell", WidgetTone.ATTENTION), snapshot.hosts.first())
        assertEquals(WidgetTone.ATTENTION, snapshot.ring.last())
        assertEquals("1 needs attention", widgetSnapshot(feed(listOf(hosts[0])), now, ZoneOffset.UTC).headline)
    }

    @Test
    fun `updates and restarts waiting are noted`() {
        val hosts = listOf(FleetHost("a", "A", state = HostState.ONLINE), troubled("dell", "Memory usage is high"))
        val base = feed(hosts)
        val busy = base.copy(summary = base.summary.copy(updatesAvailable = 3, restartRequired = 1))
        assertEquals(listOf("3 computers have updates ready", "1 computer needs a restart"), widgetSnapshot(busy, now, ZoneOffset.UTC).notes)
        assertEquals(
            listOf("1 computer has updates ready"),
            widgetNotes(base.copy(summary = base.summary.copy(updatesAvailable = 1))),
        )
        assertTrue(widgetNotes(base).isEmpty())
    }

    @Test
    fun `quota is one line with the agent closest to running out first`() {
        val base = feed(listOf(FleetHost("a", "A", state = HostState.ONLINE)))
        val comfortable = base.copy(
            agents = listOf(
                AgentQuota("codex", "Codex", remainingPercent = 98),
                AgentQuota("unknown", "Other"),
                AgentQuota("claude", "Claude", remainingPercent = 68),
            ),
        )
        assertEquals(WidgetQuota("Claude 68% · Codex 98% left", low = false), widgetSnapshot(comfortable, now, ZoneOffset.UTC).quota)
        val low = base.copy(agents = listOf(AgentQuota("codex", "Codex", remainingPercent = 64), AgentQuota("claude", "Claude", remainingPercent = 12)))
        assertEquals(WidgetQuota("Claude 12% · Codex 64% left", low = true), widgetQuota(low))
        assertNull(widgetQuota(base))
        assertNull(widgetQuota(base.copy(agents = listOf(AgentQuota("x", "X")))))
    }

    @Test
    fun `the busiest computer is the reachable one using most of its processor`() {
        val hosts = listOf(
            FleetHost("a", "Laptop", state = HostState.ONLINE, cpuPercent = 20.4, cpuTemperatureCelsius = 49.6),
            FleetHost("b", "Server", state = HostState.ONLINE, cpuPercent = 3.0),
            FleetHost("c", "Gone", state = HostState.OFFLINE, cpuPercent = 99.0),
            FleetHost("d", "Quiet", state = HostState.ONLINE),
        )
        assertEquals("Busiest: Laptop · CPU 20% · 50 °C", widgetSnapshot(feed(hosts), now, ZoneOffset.UTC).busiest)
        assertEquals("Busiest: Server · CPU 3%", widgetBusiest(hosts.drop(1)))
        assertNull(widgetBusiest(hosts.drop(2)))
    }

    @Test
    fun `the latest events are newest first and name the day once it is not today`() {
        fun incident(id: String, host: String, title: String, at: String) =
            FleetIncident(id = id, hostName = host, title = title, startedAt = Instant.parse(at))
        val base = feed(listOf(FleetHost("a", "A", state = HostState.ONLINE)))
        val eventful = base.copy(
            incidents = listOf(
                incident("1", "Server", "Restarted", "2026-12-03T21:10:00Z"),
                incident("2", "4 computers", "1 package updated", "2026-12-04T06:56:30Z"),
                incident("3", "Old", "Came back online", "2026-11-20T08:00:00Z"),
                incident("4", "Clock", "From the future", "2026-12-04T11:00:00Z"),
            ),
        )
        assertEquals(
            listOf("06:56 · 4 computers · 1 package updated", "Thu 21:10 · Server · Restarted"),
            widgetSnapshot(eventful, now, ZoneOffset.UTC).latest,
        )
        assertTrue(widgetSnapshot(base, now, ZoneOffset.UTC).latest.isEmpty())
    }

    @Test
    fun `figures of the moment are left out of an old snapshot`() {
        val hosts = listOf(FleetHost("a", "A", state = HostState.ONLINE, cpuPercent = 20.0))
        val old = feed(hosts, generatedAt = now.minusSeconds(3 * 3600)).copy(
            agents = listOf(AgentQuota("claude", "Claude", remainingPercent = 68)),
            incidents = listOf(FleetIncident(id = "1", hostName = "A", title = "Restarted", startedAt = now.minusSeconds(4 * 3600))),
        )
        val snapshot = widgetSnapshot(old, now, ZoneOffset.UTC)
        assertNull(snapshot.quota)
        assertNull(snapshot.busiest)
        assertEquals(listOf("06:00 · A · Restarted"), snapshot.latest)
        assertEquals(listOf(WidgetHost("A", WidgetTone.GOOD)), snapshot.hosts)
    }

    private fun full(hosts: Int = 5, quotaLow: Boolean = false) = WidgetSnapshot(
        title = "5/5 online",
        headline = "All healthy",
        attention = false,
        problems = listOf("P1", "P2", "P3", "P4"),
        notes = listOf("N1", "N2"),
        hosts = (1..hosts).map { WidgetHost("H$it", WidgetTone.GOOD) },
        quota = WidgetQuota("Q", quotaLow),
        busiest = "B",
        latest = listOf("E1", "E2", "E3"),
        footer = "Updated",
    )

    private fun texts(rows: List<WidgetRow>): List<String> = rows.map { row ->
        when (row) {
            is WidgetRow.Line -> row.text
            is WidgetRow.Hosts -> row.cells.joinToString("|") { it?.name ?: "-" }
        }
    }

    @Test
    fun `a roomy widget shows everything in order`() {
        assertEquals(
            listOf("P1", "P2", "P3", "N1", "N2", "H1|H2", "H3|H4", "H5|-", "Q", "B", "E1", "E2", "E3"),
            texts(widgetBody(full(), 20, 2)),
        )
        assertEquals(listOf("H1|H2|H3", "H4|H5|-"), texts(widgetBody(full().copy(problems = emptyList(), notes = emptyList()), 2, 3)))
        assertEquals(listOf("H1", "H2"), texts(widgetBody(full(hosts = 2).copy(problems = emptyList(), notes = emptyList()), 2, 1)))
    }

    @Test
    fun `a healthy fleet fills the room with computers quota and events`() {
        val healthy = full(hosts = 10).copy(problems = emptyList(), notes = emptyList())
        assertEquals(listOf("H1|H2", "H3|H4", "H5|H6", "H7|H8", "H9|H10", "Q", "E1"), texts(widgetBody(healthy, 7, 2)))
        assertEquals(listOf("H1|H2", "H3|H4", "H5|H6", "H7|H8", "H9|H10", "Q", "B", "E1"), texts(widgetBody(healthy, 8, 2)))
        assertEquals(listOf("H1|H2", "H3|H4", "H5|H6", "H7|H8", "H9|H10", "Q"), texts(widgetBody(healthy, 6, 2)))
        assertEquals(listOf("H1|H2", "H3|H4", "H5|H6", "H7|H8", "H9|H10"), texts(widgetBody(healthy, 5, 2)))
    }

    @Test
    fun `the list of computers is shown whole or not at all`() {
        val healthy = full(hosts = 10).copy(problems = emptyList(), notes = emptyList())
        assertEquals(listOf("Q", "B", "E1", "E2"), texts(widgetBody(healthy, 4, 2)))
        assertEquals(listOf("Q", "E1"), texts(widgetBody(healthy, 2, 2)))
        assertTrue(widgetBody(healthy, 0, 2).isEmpty())
        assertTrue(widgetBody(healthy, -3, 2).isEmpty())
    }

    @Test
    fun `problems come before everything and a nearly used up quota before the computers`() {
        assertEquals(listOf("P1", "P2"), texts(widgetBody(full(), 2, 2)))
        assertEquals(listOf("P1", "P2", "P3", "N1"), texts(widgetBody(full(), 4, 2)))
        val low = full(hosts = 4, quotaLow = true).copy(problems = emptyList(), notes = emptyList())
        val rows = widgetBody(low, 2, 2)
        assertEquals(listOf("Q", "E1"), texts(rows))
        assertEquals(WidgetLineKind.WARNING, (rows.first() as WidgetRow.Line).kind)
        assertEquals(listOf("H1|H2", "H3|H4", "Q"), texts(widgetBody(low, 3, 2)))
        assertEquals(listOf("H1|H2", "H3|H4"), texts(widgetBody(low.copy(quota = WidgetQuota("Q", false)), 2, 2)))
    }

    @Test
    fun `an old snapshot says it is out of date`() {
        val hosts = listOf(FleetHost("a", "A", state = HostState.ONLINE))
        val snapshot = widgetSnapshot(feed(hosts, generatedAt = now.minusSeconds(45 * 60)), now, ZoneOffset.UTC)
        assertTrue(snapshot.outdated)
        assertEquals("Out of date · last update 09:15", snapshot.footer)
        val older = widgetSnapshot(feed(hosts, generatedAt = now.minusSeconds(30 * 3600)), now, ZoneOffset.UTC)
        assertEquals("Out of date · last update Thu 04:00", older.footer)
        assertFalse(widgetSnapshot(feed(hosts, generatedAt = now.minusSeconds(29 * 60)), now, ZoneOffset.UTC).outdated)
    }

    @Test
    fun `without a feed the widget asks for one`() {
        val snapshot = emptyWidgetSnapshot()
        assertEquals("No feed yet", snapshot.headline)
        assertTrue(snapshot.outdated)
    }

    @Test
    fun `a taller widget has room for more rows and larger type for fewer`() {
        assertEquals(0, FleetWidget.linesThatFit(60))
        assertEquals(0, FleetWidget.linesThatFit(84))
        assertEquals(1, FleetWidget.linesThatFit(110))
        assertEquals(7, FleetWidget.linesThatFit(203))
        assertEquals(5, FleetWidget.linesThatFit(203, 1.3f))
        assertEquals(13, FleetWidget.linesThatFit(300))
    }

    @Test
    fun `a wider widget puts more computers side by side`() {
        assertEquals(1, FleetWidget.columnsThatFit(110))
        assertEquals(2, FleetWidget.columnsThatFit(190))
        assertEquals(2, FleetWidget.columnsThatFit(276))
        assertEquals(3, FleetWidget.columnsThatFit(373))
    }

    @Test
    fun `a computer waiting out the hold or being retried is not a problem and stays green`() {
        val watched = FleetHost(
            "desk", "Desk", state = HostState.ONLINE, usuallyOnline = true,
            settling = listOf(SettlingProblem("Disk I/O stalled tasks 36% of the last minute", now.minusSeconds(120))),
            reachability = HostReachability(ReachabilityState.RETRYING, now.minusSeconds(100), "SSH connection unavailable"),
        )
        val snapshot = widgetSnapshot(feed(listOf(watched)), now, ZoneOffset.UTC)
        assertEquals("All healthy", snapshot.headline)
        assertFalse(snapshot.attention)
        assertTrue(snapshot.problems.isEmpty())
        assertEquals(listOf(WidgetTone.GOOD), snapshot.ring)
        assertEquals(listOf(WidgetHost("Desk", WidgetTone.GOOD)), snapshot.hosts)
    }

    @Test
    fun `brief events stay out of the latest lines`() {
        val parsed = FeedParser().parse(checkNotNull(javaClass.classLoader?.getResource("alert-hold-feed.json")).readText())
        val snapshot = widgetSnapshot(parsed, parsed.generatedAt.plusSeconds(20), ZoneOffset.UTC)
        assertEquals("2 need attention", snapshot.headline)
        assertEquals(listOf("Garage · Root disk is nearly full: 94% used", "Lab · Offline"), snapshot.problems)
        assertEquals(
            listOf(
                WidgetTone.GOOD, WidgetTone.GOOD, WidgetTone.ATTENTION, WidgetTone.GOOD, WidgetTone.GOOD,
                WidgetTone.ATTENTION, WidgetTone.GOOD,
            ),
            snapshot.ring,
        )
        assertEquals(listOf("12:38 · Garage · Garage needs attention", "02:05 · Server · Server is healthy again"), snapshot.latest)
    }
}
