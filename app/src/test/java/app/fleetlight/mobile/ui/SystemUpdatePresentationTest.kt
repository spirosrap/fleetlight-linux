package app.fleetlight.mobile.ui

import app.fleetlight.mobile.data.FeedParser
import app.fleetlight.mobile.data.FleetHost
import app.fleetlight.mobile.data.HostState
import app.fleetlight.mobile.data.SystemUpdate
import app.fleetlight.mobile.data.SystemUpdateState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SystemUpdatePresentationTest {
    private val hosts = FeedParser().parse(
        checkNotNull(javaClass.classLoader?.getResource("system-update-feed.json")).readText(),
    ).hosts

    private fun host(id: String): FleetHost = hosts.first { it.id == id }
    private fun update(id: String): SystemUpdate = checkNotNull(host(id).systemUpdate)

    @Test
    fun eachStateHasTheToneOfTheSchema() {
        assertEquals(SystemUpdateTone.GOOD, systemUpdateTone(update("studio-mac")))
        assertEquals(SystemUpdateTone.ACCENT, systemUpdateTone(update("desk")))
        assertEquals(SystemUpdateTone.ACCENT, systemUpdateTone(update("laptop")))
        assertEquals(SystemUpdateTone.WARNING, systemUpdateTone(update("office-mac")))
        assertEquals(SystemUpdateTone.WARNING, systemUpdateTone(update("attic")))
        assertEquals(SystemUpdateTone.ACCENT, systemUpdateTone(update("garage")))
        assertEquals(SystemUpdateTone.WARNING, systemUpdateTone(update("kiosk")))
        assertEquals(SystemUpdateTone.MUTED, systemUpdateTone(update("server")))
        assertEquals(SystemUpdateTone.MUTED, systemUpdateTone(update("spare")))
    }

    @Test
    fun machineCardsNameTheReleaseAndWhetherItNeedsAnInstall() {
        assertEquals(SystemStatusLine("macOS 27.3", "Up to date", SystemUpdateTone.GOOD), systemStatusLine(host("studio-mac")))
        assertEquals(
            SystemStatusLine("Omarchy 4.6.1", "Omarchy 4.7.0 ready", SystemUpdateTone.ACCENT),
            systemStatusLine(host("desk")),
        )
        assertEquals(
            SystemStatusLine("macOS 27.3", "macOS 27.3.1 needs you", SystemUpdateTone.WARNING),
            systemStatusLine(host("office-mac")),
        )
        assertEquals("macOS 27.3.1 ready", systemStatusLine(host("laptop"))?.status)
        assertEquals(SystemStatusLine("Linux Mint 22.3", "Check failed", SystemUpdateTone.MUTED), systemStatusLine(host("server")))
        assertEquals("Restart to finish", systemStatusLine(host("garage"))?.status)
        assertEquals("Can't update", systemStatusLine(host("kiosk"))?.status)
        assertEquals("3 updates need you", systemStatusLine(host("attic"))?.status)
        // Without a release of its own, the card falls back to the platform.
        assertEquals(SystemStatusLine("Linux", "Not checked", SystemUpdateTone.MUTED), systemStatusLine(host("spare")))
        // An older observer leaves the card as it was.
        assertNull(systemStatusLine(host("old-mac")))
        assertNull(systemStatusLine(host("lab")))
    }

    @Test
    fun countsReadInTheRightNumber() {
        val one = SystemUpdate(state = SystemUpdateState.AVAILABLE, count = 1)
        assertEquals("1 update needs you", systemUpdateStatus(one))
        assertEquals("1 update ready", systemUpdateStatus(one.copy(automatic = true)))
        assertEquals("Updates need you", systemUpdateStatus(SystemUpdate(state = SystemUpdateState.AVAILABLE)))
        assertEquals("2 updates available", systemUpdateHeadline(SystemUpdate(state = SystemUpdateState.AVAILABLE, count = 2)))
    }

    @Test
    fun theMachinePageSaysWhoInstallsIt() {
        assertEquals("Installs automatically · macOS", systemUpdateInstaller(update("laptop")))
        assertEquals("Fleetlight installs it", systemUpdateInstaller(update("desk")))
        assertEquals("Needs you", systemUpdateInstaller(update("office-mac")))
        assertEquals(
            "Installs automatically",
            systemUpdateInstaller(SystemUpdate(state = SystemUpdateState.AVAILABLE, automatic = true)),
        )
        assertNull(systemUpdateInstaller(update("studio-mac")))
        assertNull(systemUpdateInstaller(update("garage")))

        assertEquals("macOS 27.3.1 available", systemUpdateHeadline(update("office-mac")))
        assertEquals("Up to date", systemUpdateHeadline(update("studio-mac")))
        assertEquals("Check failed", systemUpdateHeadline(update("server")))
        assertEquals(
            "macOS Tahoe 27.3.1, Safari · restarts the Mac · Install it from Software Update on the Mac",
            systemUpdateNote(update("office-mac")),
        )
        assertEquals("Package metadata refresh failed; check repository or network errors", systemUpdateNote(update("server")))
        // A summary that only repeats the status is not shown twice.
        assertNull(systemUpdateNote(update("garage")))
        assertEquals("Protected install", systemUpdateNote(SystemUpdate(state = SystemUpdateState.BLOCKED, summary = "Protected install")))
    }

    @Test
    fun theMachinePageHeaderDoesNotRepeatThePlatform() {
        assertEquals("macOS 27.3", hostSystemLabel(host("studio-mac")))
        assertEquals("Linux · Omarchy 4.6.1", hostSystemLabel(host("desk")))
        assertEquals("macOS", hostSystemLabel(host("old-mac")))
        assertEquals("Linux", hostSystemLabel(host("spare")))
        val olderLinux = FleetHost("x", "X", "Linux", HostState.ONLINE, "online", operatingSystem = "Omarchy 4.6.1")
        assertEquals("Linux · Omarchy 4.6.1", hostSystemLabel(olderLinux))
    }

    @Test
    fun aMacObserverFeedIsStillFilteredAsMacOSAndTheReleaseIsSearchable() {
        val mac = host("studio-mac")
        assertEquals("macOS", mac.platformLabel)
        assertTrue(mac.isMacOS)
        assertTrue(FleetFilter.MACOS.matches(mac))
        assertTrue(!FleetFilter.LINUX.matches(mac))
        assertEquals(listOf("garage"), filterFleetHosts(hosts, query = "4.7.0", sort = FleetSort.NAME).map { it.id })
        assertEquals(listOf("kiosk"), filterFleetHosts(hosts, query = "silverblue").map { it.id })
    }

    @Test
    fun theUpdatesTabListsThoseThatNeedAnInstallFirst() {
        val overview = checkNotNull(systemUpdatesOverview(hosts))
        assertEquals(
            listOf("attic", "kiosk", "office-mac", "desk", "garage", "laptop", "server", "spare", "studio-mac"),
            overview.hosts.map { it.id },
        )
        assertEquals("6 computers need a system install", overview.headline)
        assertEquals(
            "2 install themselves · 2 need you · 1 needs a restart · 1 can't update · 1 up to date · 2 not checked",
            overview.detail,
        )
        assertEquals(SystemUpdateTone.WARNING, overview.tone)
        assertEquals(
            "macOS 27.3 · macOS Tahoe 27.3.1, Safari · restarts the Mac · Install it from Software Update on the Mac",
            systemUpdateRowDetail(host("office-mac")),
        )
        assertEquals("Omarchy 4.6.1", systemUpdateRowDetail(host("desk")))
        assertEquals("macOS 27.3", systemUpdateRowDetail(host("studio-mac")))
    }

    @Test
    fun theUpdatesTabSummarySplitsWhatInstallsItselfFromWhatNeedsYou() {
        val real = hosts.filter { it.id in setOf("studio-mac", "desk", "office-mac", "server") }
        val overview = checkNotNull(systemUpdatesOverview(real))
        assertEquals("2 computers need a system install", overview.headline)
        assertEquals("1 installs itself · 1 needs you · 1 up to date · 1 not checked", overview.detail)

        val onTheWay = checkNotNull(systemUpdatesOverview(hosts.filter { it.id == "desk" }))
        assertEquals("1 computer needs a system install", onTheWay.headline)
        assertEquals("1 installs itself", onTheWay.detail)
        assertEquals(SystemUpdateTone.ACCENT, onTheWay.tone)

        val current = checkNotNull(systemUpdatesOverview(hosts.filter { it.id == "studio-mac" }))
        assertEquals("All computers up to date", current.headline)
        assertEquals("", current.detail)
        assertEquals(SystemUpdateTone.GOOD, current.tone)

        val partly = checkNotNull(systemUpdatesOverview(hosts.filter { it.id in setOf("studio-mac", "server") }))
        assertEquals("1 of 2 computers up to date", partly.headline)
        assertEquals("1 not checked", partly.detail)
        assertEquals(SystemUpdateTone.MUTED, partly.tone)

        val none = checkNotNull(systemUpdatesOverview(hosts.filter { it.id == "server" }))
        assertEquals("System updates not checked", none.headline)

        assertNull(systemUpdatesOverview(hosts.filter { it.systemUpdate == null }))
        assertNull(systemUpdatesOverview(emptyList()))
    }
}
