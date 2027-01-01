package app.fleetlight.mobile.alerts

import app.fleetlight.mobile.data.FeedObserver
import app.fleetlight.mobile.data.FeedParser
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.FleetSummary
import app.fleetlight.mobile.data.HostReachability
import app.fleetlight.mobile.data.HostService
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.HostWarning
import app.fleetlight.mobile.data.MobileFeed
import app.fleetlight.mobile.data.ReachabilityState
import app.fleetlight.mobile.data.SettlingProblem
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertPolicyTest {
    private val now = Instant.parse("2026-12-04T10:00:00Z")

    private fun feed(vararg hosts: FleetHost, generatedAt: Instant = now.minusSeconds(30)) = MobileFeed(
        schemaVersion = 1,
        generatedAt = generatedAt,
        observer = FeedObserver(name = "Observer"),
        summary = FleetSummary(total = hosts.size),
        hosts = hosts.toList(),
        linuxUpdates = emptyList(),
        incidents = emptyList(),
        metrics = emptyList(),
    )

    private fun healthy(id: String = "desk") = FleetHost(id, id.replaceFirstChar(Char::uppercase), state = HostState.ONLINE)

    private fun troubled(id: String = "desk", vararg warnings: String) = FleetHost(
        id,
        id.replaceFirstChar(Char::uppercase),
        state = HostState.ATTENTION,
        warnings = warnings.map { HostWarning(kind = "alert", title = it) },
    )

    @Test
    fun `the first check only records what is already wrong`() {
        val decision = decideAlerts(null, feed(troubled("desk", "Root disk is nearly full"), healthy("mini")), now)
        assertTrue(decision.post.isEmpty())
        assertTrue(decision.cancel.isEmpty())
        assertEquals(mapOf("desk" to setOf("root disk is nearly full")), decision.remember)
    }

    @Test
    fun `a new problem is announced once with the new line first`() {
        val before = mapOf("desk" to setOf("root disk is nearly full"))
        val current = feed(troubled("desk", "Root disk is nearly full", "quickshell crashed at 04:53"), healthy("mini"))
        val decision = decideAlerts(before, current, now)
        val notice = decision.post.single()
        assertEquals("desk", notice.hostId)
        assertEquals("Desk", notice.hostName)
        assertEquals(listOf("quickshell crashed at 04:53", "Root disk is nearly full"), notice.lines)

        val again = decideAlerts(decision.remember, current, now)
        assertTrue(again.post.isEmpty())
        assertTrue(again.cancel.isEmpty())
    }

    @Test
    fun `a first problem on a healthy machine is announced`() {
        val decision = decideAlerts(emptyMap(), feed(troubled("desk", "Memory usage is high")), now)
        assertEquals(listOf("Memory usage is high"), decision.post.single().lines)
    }

    @Test
    fun `numbers moving inside a problem do not announce it again`() {
        val before = decideAlerts(null, feed(troubled("desk", "/tmp is 91% full (memory-backed)")), now).remember
        val decision = decideAlerts(before, feed(troubled("desk", "/tmp is 94% full (memory-backed)")), now)
        assertTrue(decision.post.isEmpty())
        assertEquals("/tmp is % full (memory-backed)", problemKey("/tmp is 94% full (memory-backed)"))
    }

    @Test
    fun `an unhealthy service is a problem and a healthy or optional one is not`() {
        val host = FleetHost(
            "desk",
            "Desk",
            state = HostState.ATTENTION,
            services = listOf(
                HostService(name = "tailscaled", state = "healthy", detail = "Active"),
                HostService(name = "docker", state = "ok", detail = "Not running (optional)"),
                HostService(name = "nginx", state = "failed", detail = "Stopped"),
            ),
        )
        assertEquals(listOf("nginx: Stopped"), decideAlerts(emptyMap(), feed(host), now).post.single().lines)
    }

    @Test
    fun `at most three lines are shown`() {
        val decision = decideAlerts(emptyMap(), feed(troubled("desk", "One", "Two", "Three", "Four")), now)
        assertEquals(listOf("One", "Two", "Three"), decision.post.single().lines)
        assertEquals(4, decision.remember?.get("desk")?.size)
    }

    @Test
    fun `recovery withdraws the notification without a new one`() {
        val before = mapOf("desk" to setOf("memory usage is high"))
        val decision = decideAlerts(before, feed(healthy("desk")), now)
        assertTrue(decision.post.isEmpty())
        assertEquals(listOf("desk"), decision.cancel)
        assertEquals(emptyMap<String, Set<String>>(), decision.remember)
    }

    @Test
    fun `a machine that is usually online alerts when it goes offline`() {
        val server = FleetHost("server", "Server", state = HostState.OFFLINE, usuallyOnline = true)
        val decision = decideAlerts(emptyMap(), feed(server), now)
        assertEquals(listOf("Offline"), decision.post.single().lines)

        val back = decideAlerts(decision.remember, feed(healthy("server")), now)
        assertEquals(listOf("server"), back.cancel)
    }

    @Test
    fun `a machine that is often away never alerts for being offline and keeps its earlier problems`() {
        val before = mapOf("laptop" to setOf("root disk is nearly full"))
        for (usually in listOf(false, null)) {
            val asleep = FleetHost("laptop", "Laptop", state = HostState.OFFLINE, usuallyOnline = usually)
            val decision = decideAlerts(before, feed(asleep), now)
            assertTrue(decision.post.isEmpty())
            assertTrue(decision.cancel.isEmpty())
            assertEquals(before, decision.remember)
        }
        // Awake again with the same problem: nothing new to say.
        val awake = decideAlerts(before, feed(troubled("laptop", "Root disk is nearly full")), now)
        assertTrue(awake.post.isEmpty())
    }

    @Test
    fun `a machine not checked yet changes nothing`() {
        val before = mapOf("desk" to setOf("memory usage is high"))
        val decision = decideAlerts(before, feed(FleetHost("desk", "Desk", state = HostState.UNKNOWN)), now)
        assertTrue(decision.post.isEmpty())
        assertTrue(decision.cancel.isEmpty())
        assertEquals(before, decision.remember)
    }

    @Test
    fun `a stale feed changes nothing and notifies nothing`() {
        val before = mapOf("desk" to setOf("memory usage is high"))
        val stale = feed(troubled("desk", "Root disk is nearly full"), generatedAt = now.minusSeconds(11 * 60))
        val decision = decideAlerts(before, stale, now)
        assertTrue(decision.post.isEmpty())
        assertTrue(decision.cancel.isEmpty())
        assertEquals(before, decision.remember)
        assertNull(decideAlerts(null, stale, now).remember)
    }

    @Test
    fun `a machine removed from the fleet takes its notification with it`() {
        val before = mapOf("gone" to setOf("offline"), "desk" to emptySet())
        val decision = decideAlerts(before, feed(healthy("desk")), now)
        assertEquals(listOf("gone"), decision.cancel)
        assertEquals(emptyMap<String, Set<String>>(), decision.remember)
    }

    @Test
    fun `remembered problems survive being stored`() {
        val problems = mapOf("desk" to setOf("root disk is nearly full", "offline"), "mini" to emptySet())
        assertEquals(problems, decodeProblems(encodeProblems(problems)))
        assertNull(decodeProblems(null))
        assertNull(decodeProblems("not json"))
    }

    private fun watched(id: String = "desk") = FleetHost(
        id,
        id.replaceFirstChar(Char::uppercase),
        state = HostState.ONLINE,
        usuallyOnline = true,
        settling = listOf(SettlingProblem("Disk I/O stalled tasks 36% of the last minute", now.minusSeconds(120))),
        reachability = HostReachability(ReachabilityState.RETRYING, now.minusSeconds(100), "SSH connection unavailable"),
    )

    @Test
    fun `problems waiting out the hold and a connection being retried never notify`() {
        assertTrue(checkNotNull(problemsOf(watched())).lines.isEmpty())
        val first = decideAlerts(emptyMap(), feed(watched()), now)
        assertTrue(first.post.isEmpty())
        assertTrue(first.cancel.isEmpty())
        assertEquals(emptyMap<String, Set<String>>(), first.remember)

        // Once the hold runs out the observer sends the computer offline, and only then does it alert.
        val offline = FleetHost("desk", "Desk", state = HostState.OFFLINE, usuallyOnline = true)
        assertEquals(listOf("Offline"), decideAlerts(first.remember, feed(offline), now).post.single().lines)
    }

    @Test
    fun `a computer being retried keeps the problems of its last good check without repeating them`() {
        val before = mapOf("desk" to setOf("root disk is nearly full"))
        val retried = troubled("desk", "Root disk is nearly full").copy(
            reachability = HostReachability(ReachabilityState.RETRYING, now.minusSeconds(60)),
            settling = listOf(SettlingProblem("Swap use is high")),
        )
        val decision = decideAlerts(before, feed(retried), now)
        assertTrue(decision.post.isEmpty())
        assertTrue(decision.cancel.isEmpty())
        assertEquals(before, decision.remember)
    }

    @Test
    fun `brief events never notify`() {
        val brief = FleetIncident(
            "desk-brief", "desk", "Desk", kind = "brief", severity = "info", title = "Briefly unreachable",
            detail = "Back after 1 min, before it alerted", startedAt = now.minusSeconds(90),
        )
        val quiet = feed(healthy("desk")).copy(incidents = listOf(brief, brief.copy(id = "loud", severity = "warning")))
        val decision = decideAlerts(emptyMap(), quiet, now)
        assertTrue(decision.post.isEmpty())
        assertTrue(decision.cancel.isEmpty())
    }

    @Test
    fun `a feed from an observer that holds alerts back only alerts for confirmed problems`() {
        val parsed = FeedParser().parse(checkNotNull(javaClass.classLoader?.getResource("alert-hold-feed.json")).readText())
        val decision = decideAlerts(emptyMap(), parsed, parsed.generatedAt.plusSeconds(30))
        assertEquals(listOf("garage", "lab"), decision.post.map(AlertNotice::hostId))
        assertEquals(listOf("Root disk is nearly full: 94% used"), decision.post.first().lines)
        assertEquals(setOf("garage", "lab"), decision.remember?.keys)
    }
}
