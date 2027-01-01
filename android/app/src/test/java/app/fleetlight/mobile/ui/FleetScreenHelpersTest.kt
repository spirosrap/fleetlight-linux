package app.fleetlight.mobile.ui

import app.fleetlight.mobile.data.AgentQuota
import app.fleetlight.mobile.data.FeedObserver
import app.fleetlight.mobile.data.HostPresence
import app.fleetlight.mobile.data.PressureRow
import app.fleetlight.mobile.data.QuotaWindow
import app.fleetlight.mobile.data.RunningJob
import app.fleetlight.mobile.data.WatchedSite
import app.fleetlight.mobile.data.CrashedProgram
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.FleetIncident
import app.fleetlight.mobile.data.FleetSummary
import app.fleetlight.mobile.data.HostService
import app.fleetlight.mobile.data.HostWarning
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.MobileFeed
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FleetScreenHelpersTest {
    private val hosts = listOf(
        FleetHost("a", "Alpha", "macOS", HostState.ONLINE, "online", pingMs = 30.0, health = 90),
        FleetHost("b", "Bravo", "Linux", HostState.OFFLINE, "offline", pingMs = null, health = null),
        FleetHost("c", "Charlie", "Linux", HostState.ONLINE, "online", pingMs = 5.0, health = 100, isPinned = true),
        FleetHost("d", "Delta", "macOS", HostState.SLOW, "slow", issueTypes = listOf("High latency"), pingMs = 120.0, health = 70),
    )

    @Test
    fun `a healthy machine's card says who is using it and how busy it is`() {
        val quiet = FleetHost(
            "desk", "Desk", "Linux", HostState.ONLINE, "online", detail = "Root disk 39% used",
            loadAverage = 2.79, uptimeSeconds = 29_079, presence = HostPresence(summary = "Desktop unlocked", inUse = true),
        )
        assertEquals("Desktop unlocked · load 2.8 · up 8h 4m", hostCardLine(quiet))
        // Without what a newer observer adds, the card keeps the line it always had.
        assertEquals("Root disk 39% used", hostCardLine(FleetHost("old", "Old", "Linux", HostState.ONLINE, "online", detail = "Root disk 39% used")))
        val pending = quiet.copy(issueTypes = listOf("updates"))
        assertEquals("updates · Root disk 39% used", hostCardLine(pending))
        val warned = quiet.copy(state = HostState.ATTENTION, warnings = listOf(HostWarning("alert", "Memory usage is high")))
        assertEquals("Memory usage is high · Root disk 39% used", hostCardLine(warned))
        assertEquals(
            "Updating Claude CLI · Installing 2.1.331",
            hostCardLine(warned, RunningJob("desk", "Desk", "claude", "Claude CLI", "Installing 2.1.331")),
        )
        assertEquals("Restarting · Waiting for it to come back", hostCardLine(quiet, RunningJob("desk", "Desk", "restart", "software", "Waiting for it to come back")))
    }

    @Test
    fun `sizes spans and reset times read as the desktop app writes them`() {
        assertEquals("512 B", formatBytes(512))
        assertEquals("14.0 GB", formatBytes(14L * 1024 * 1024 * 1024))
        assertEquals("952 GB", formatBytes(1_022_042_832_896))
        assertEquals("1.5 MB", formatBytes(1_572_864))
        assertEquals("3d 4h", formatSpan(3 * 86_400 + 4 * 3_600 + 59))
        assertEquals("5h 12m", formatSpan(5 * 3_600 + 12 * 60))
        assertEquals("42m", formatSpan(42 * 60 + 5))
        assertEquals("under a minute", formatSpan(30))
        val now = Instant.parse("2026-12-03T22:00:00Z")
        assertEquals("resets in 4h 2m · Fri 02:02", resetText(Instant.parse("2026-12-04T02:02:00Z"), now, ZoneOffset.UTC))
        assertEquals("resets in 4d 13h · Tue 8 Dec", resetText(Instant.parse("2026-12-08T11:42:00Z"), now, ZoneOffset.UTC))
        assertEquals("reset due", resetText(Instant.parse("2026-12-03T21:00:00Z"), now, ZoneOffset.UTC))
        assertEquals("Reached on 75.0% of checks", availabilityText(listOf(1.0, null, 0.5, null)))
        assertEquals("Reached on every check", availabilityText(listOf(1.0, null, 1.0)))
        // One missed check in a day is not every check, however it rounds.
        assertEquals("Reached on 99.9% of checks", availabilityText(List(23) { 1.0 } + 0.99))
        assertNull(availabilityText(listOf(null, null)))
        assertTrue(pressureQuiet(PressureRow("Memory", 0.0, "Some waiting: 10 s 0.0% · 1 min 0.0% · 5 min 0.0% · all stalled 0.0% over 1 min")))
        assertTrue(!pressureQuiet(PressureRow("CPU", 0.0, "Some waiting: 10 s 1.2% · 1 min 0.0% · 5 min 0.0%")))
        assertTrue(!pressureQuiet(PressureRow("CPU", 2.5, "Some waiting: 10 s 0.0% · 1 min 2.5% · 5 min 0.0%")))
        assertEquals("96% · not charging · 41 °C", batteryText(FleetHost("d", "D", batteryPercent = 96.0, batteryState = "not charging", batteryTemperatureCelsius = 40.6)))
        assertNull(batteryText(FleetHost("d", "D", batteryState = "full")))
    }

    @Test
    fun `an agent's plan and trouble are named in one line each`() {
        val claude = AgentQuota("claude", "Claude", "ok", plan = "Max 5x", remainingPercent = 76)
        assertEquals("Max 5x", agentPlanLine(claude))
        assertNull(agentTrouble(claude))
        assertNull(agentPlanLine(AgentQuota("cursor", "Cursor", "ok")))
        assertEquals("Showing the last reading · Token expired", agentTrouble(claude.copy(stale = "Token expired")))
        assertEquals("Sign in again", agentTrouble(AgentQuota("codex", "Codex", "error", detail = "Sign in again")))
        assertEquals("Not available", agentTrouble(AgentQuota("codex", "Codex", "checking")))
        assertEquals("Update on the way", applicationToneLabel("ready"))
        assertEquals("Not updating", applicationToneLabel("stuck"))
        assertEquals("Not checked", applicationToneLabel("something new"))
        val windows = listOf(QuotaWindow("5h", 64), QuotaWindow("weekly", 95), QuotaWindow("weekly Fable", 90))
        assertEquals("5h", tightestWindow(claude.copy(windows = windows))?.label)
        assertNull(tightestWindow(claude))
        assertEquals("Updated 51m ago", siteDetail(WatchedSite("shop", "Shop", "ok", detail = "Shop updated 51m ago")))
        assertEquals("Last full refresh via direct API", siteMethodLine("direct_api"))
        assertEquals("Last full refresh via Firefox fallback", siteMethodLine("firefox_fallback"))
        assertNull(siteMethodLine(null))
        assertNull(siteMethodLine("unknown"))
        assertEquals("Could not be reached", siteDetail(WatchedSite("shop", "Shop", "unavailable", detail = "Could not be reached")))
    }

    @Test
    fun `issue line names degraded services before generic issue types`() {
        val host = FleetHost(
            "backup", "Backup Server", "Linux", HostState.ATTENTION, "attention",
            detail = "Root disk 17% used",
            issueTypes = listOf("alerts"),
            services = listOf(
                HostService("tailscale", "Tailscale", "degraded", "Login expires within 7 days"),
                HostService("service", "docker", "active"),
            ),
        )
        assertEquals("Tailscale: Login expires within 7 days · Root disk 17% used", hostIssueLine(host))
        val warned = host.copy(services = emptyList(), warnings = listOf(HostWarning(title = "Battery", detail = "12% left")))
        assertEquals("Battery: 12% left · Root disk 17% used", hostIssueLine(warned))
        val stopped = host.copy(services = listOf(HostService("service", "sshd", "failed")), detail = null)
        assertEquals("sshd failed", hostIssueLine(stopped))
        assertEquals("alerts · Root disk 17% used", hostIssueLine(host.copy(services = emptyList())))
        assertEquals("", hostIssueLine(FleetHost("a", "Alpha", "macOS", HostState.ONLINE, "online")))
    }

    @Test
    fun `priority is issues first then name, ignoring observer pins`() {
        assertEquals(listOf("b", "d", "a", "c"), filterFleetHosts(hosts).map(FleetHost::id))
    }

    @Test
    fun `custom order follows the saved list and appends unknown machines`() {
        val ordered = filterFleetHosts(hosts, sort = FleetSort.CUSTOM, customOrder = listOf("d", "a", "zzz"))
        assertEquals(listOf("d", "a", "b", "c"), ordered.map(FleetHost::id))
        assertEquals(listOf("b", "d", "a", "c"), filterFleetHosts(hosts, sort = FleetSort.CUSTOM).map(FleetHost::id))
    }

    @Test
    fun `moving a machine swaps it with its neighbour and clamps at the ends`() {
        val shown = listOf("a", "b", "c")
        assertEquals(listOf("b", "a", "c"), movedOrder(shown, "b", -1))
        assertEquals(listOf("a", "c", "b"), movedOrder(shown, "b", +1))
        assertEquals(shown, movedOrder(shown, "a", -1))
        assertEquals(shown, movedOrder(shown, "c", +1))
        assertEquals(shown, movedOrder(shown, "missing", +1))
    }

    @Test
    fun `issues filter drops healthy machines`() {
        assertEquals(listOf("b", "d"), filterFleetHosts(hosts, filter = FleetFilter.ISSUES).map(FleetHost::id))
    }

    @Test
    fun `platform filters match case-insensitively`() {
        assertEquals(setOf("a", "d"), filterFleetHosts(hosts, filter = FleetFilter.MACOS).map(FleetHost::id).toSet())
        assertEquals(setOf("b", "c"), filterFleetHosts(hosts, filter = FleetFilter.LINUX).map(FleetHost::id).toSet())
    }

    @Test
    fun `query matches names platforms and issue types`() {
        assertEquals(listOf("d"), filterFleetHosts(hosts, query = "latency").map(FleetHost::id))
        assertEquals(listOf("b", "c"), filterFleetHosts(hosts, query = " LINUX ", sort = FleetSort.NAME).map(FleetHost::id))
        assertTrue(filterFleetHosts(hosts, query = "zzz").isEmpty())
    }

    @Test
    fun `latency and health sorts put unknown values last`() {
        assertEquals(listOf("c", "a", "d", "b"), filterFleetHosts(hosts, sort = FleetSort.LATENCY).map(FleetHost::id))
        assertEquals(listOf("d", "a", "c", "b"), filterFleetHosts(hosts, sort = FleetSort.HEALTH).map(FleetHost::id))
    }

    @Test
    fun `fleet summary text lists machines with markers`() {
        val feed = MobileFeed(
            schemaVersion = 1,
            generatedAt = Instant.parse("2026-01-15T12:00:00Z"),
            observer = FeedObserver(name = "Observer"),
            summary = FleetSummary(total = 4, online = 2, offline = 1, slowConnections = 1),
            hosts = hosts,
            linuxUpdates = emptyList(),
            incidents = emptyList(),
            metrics = emptyList(),
        )
        val text = fleetStatusSummary(FleetUiState(feed = feed), now = Instant.parse("2026-01-15T12:05:00Z"))
        assertNotNull(text)
        assertTrue(text!!.startsWith("Fleetlight · Observer"))
        assertTrue(text.contains("[OFFLINE] Bravo · Linux"))
        assertTrue(text.contains("[SLOW] Delta · macOS · 120 ms · health 70 · High latency"))
        assertTrue(text.contains("2 of 4 online · 2 signals need attention"))
        assertNull(fleetStatusSummary(FleetUiState()))
    }

    @Test
    fun `host summary includes key rows`() {
        val text = hostSummary(hosts[3])
        assertTrue(text.startsWith("Delta · macOS · Slow"))
        assertTrue(text.contains("Ping: 120 ms"))
        assertTrue(text.contains("Signals: High latency"))
    }

    @Test
    fun `events group newest first by local day`() {
        val zone = ZoneId.of("UTC")
        val incidents = listOf(
            FleetIncident("1", title = "Old", startedAt = Instant.parse("2026-01-14T23:30:00Z")),
            FleetIncident("2", title = "Newer", startedAt = Instant.parse("2026-01-15T08:00:00Z")),
            FleetIncident("3", title = "Newest", startedAt = Instant.parse("2026-01-15T09:00:00Z"), severity = "critical"),
        )
        val groups = groupEventsByDay(incidents, zone)
        assertEquals(listOf(LocalDate.of(2026, 1, 15), LocalDate.of(2026, 1, 14)), groups.map { it.first })
        assertEquals(listOf("3", "2"), groups.first().second.map(FleetIncident::id))
        assertEquals(EventSeverity.CRITICAL, eventSeverity(incidents[2]))
        assertEquals(EventSeverity.INFO, eventSeverity(incidents[0]))
        assertTrue(EventFilter.ATTENTION.matches(incidents[2]))
        assertTrue(!EventFilter.ATTENTION.matches(incidents[0]))
    }

    @Test
    fun `installs crashes and restarts are told apart and only warnings need attention`() {
        val at = Instant.parse("2026-01-15T09:00:00Z")
        val installed = FleetIncident("i", kind = "installed", severity = "info", title = "Claude 2.1.331 installed", startedAt = at)
        val crashed = FleetIncident("c", kind = "crashed", severity = "warning", title = "quickshell crashed 8 times", startedAt = at)
        val restarted = FleetIncident("r", kind = "restarted", severity = "info", title = "Restarted", startedAt = at)
        val recovered = FleetIncident("h", kind = "recovered", severity = "info", title = "Healthy again", startedAt = at)
        val status = FleetIncident("s", kind = "attention", severity = "warning", title = "Memory usage is high", startedAt = at)
        assertEquals(
            listOf(EventKind.INSTALLED, EventKind.CRASHED, EventKind.RESTARTED, EventKind.RECOVERED, EventKind.STATUS),
            listOf(installed, crashed, restarted, recovered, status).map(::eventKind),
        )
        assertTrue(!EventFilter.ATTENTION.matches(installed))
        assertTrue(!EventFilter.ATTENTION.matches(restarted))
        assertTrue(EventFilter.ATTENTION.matches(crashed))
        assertTrue(EventFilter.INSTALLS.matches(installed))
        assertTrue(!EventFilter.INSTALLS.matches(crashed))
        assertTrue(EventFilter.CRASHES.matches(crashed))
        assertEquals(listOf("Installed", "Crash", "Restarted", "Info", "Warning"), listOf(installed, crashed, restarted, recovered, status).map(::eventPillLabel))
        assertEquals(
            listOf(EventFilter.ALL, EventFilter.ATTENTION, EventFilter.INFO),
            availableEventFilters(listOf(recovered, status)),
        )
        assertEquals(EventFilter.entries - EventFilter.BRIEF, availableEventFilters(listOf(installed, crashed)))
    }

    @Test
    fun `a crashed program lists what it ran where it started and how it ended`() {
        val zone = ZoneId.of("UTC")
        val crash = CrashedProgram(
            "quickshell", count = 8, lastAt = Instant.parse("2026-01-15T04:53:00Z"),
            command = "quickshell -n -p /usr/share/omarchy/shell/restart-cover.qml",
            origin = "a login session (terminal or SSH)", reason = "stopped itself (abort)",
        )
        val lines = crashLines(crash, zone)
        assertEquals(3, lines.size)
        assertTrue(lines[0].startsWith("quickshell ×8 · last "))
        assertEquals("quickshell -n -p /usr/share/omarchy/shell/restart-cover.qml", lines[1])
        assertEquals("From a login session (terminal or SSH) · stopped itself (abort)", lines[2])
        assertEquals(1, crashLines(CrashedProgram("adb"), zone).size)
        assertEquals(listOf("adb", "Stopped itself (abort)"), crashLines(CrashedProgram("adb", reason = "stopped itself (abort)"), zone))
    }

    @Test
    fun `platform labels and kinds read naturally`() {
        val mac = FleetHost("m", "Mini", "Darwin", HostState.ONLINE, "online", operatingSystem = "Darwin")
        assertEquals("macOS", mac.platformLabel)
        assertNull(mac.distinctOperatingSystem)
        val linux = FleetHost("l", "Box", "Linux", HostState.ONLINE, "online", operatingSystem = "Pop!_OS 22.04")
        assertEquals("Linux", linux.platformLabel)
        assertEquals("Pop!_OS 22.04", linux.distinctOperatingSystem)
        assertEquals("Route changed", humanizeKind("RouteChanged"))
        assertEquals("Service recovered", humanizeKind("service_recovered"))
        assertEquals("Status", humanizeKind("status"))
    }

    @Test
    fun `day labels use today and yesterday`() {
        val today = LocalDate.of(2026, 1, 15)
        assertEquals("Today", dayLabel(today, today))
        assertEquals("Yesterday", dayLabel(today.minusDays(1), today))
        assertEquals("Monday, Jan 12", dayLabel(LocalDate.of(2026, 1, 12), today))
        assertEquals("Wed, Dec 31, 2025", dayLabel(LocalDate.of(2025, 12, 31), today))
        assertTrue(ZoneOffset.UTC.id.isNotEmpty())
    }
}
