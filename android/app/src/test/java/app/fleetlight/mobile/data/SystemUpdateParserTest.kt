package app.fleetlight.mobile.data

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SystemUpdateParserTest {
    private val feed = FeedParser().parse(
        checkNotNull(javaClass.classLoader?.getResource("system-update-feed.json")).readText(),
    )

    private fun update(hostId: String): SystemUpdate = checkNotNull(feed.hosts.first { it.id == hostId }.systemUpdate)

    @Test
    fun aMacObserverFeedKeepsDarwinAsThePlatformAndTheReleaseAsTheSystem() {
        val mac = feed.hosts.first { it.id == "studio-mac" }
        assertEquals("Darwin", mac.platform)
        assertEquals("macOS 27.3", mac.operatingSystem)
        val current = checkNotNull(mac.systemUpdate)
        assertEquals("macOS 27.3", current.release)
        assertEquals(SystemUpdateState.CURRENT, current.state)
        assertEquals("Up to date", current.summary)
        assertEquals("macOS 27.3 · Software Update has nothing to install", current.detail)
        assertEquals(Instant.parse("2026-12-21T14:33:50Z"), current.checkedAt)
        assertFalse(current.needsInstall)
        assertFalse(current.restartRequired)
        assertTrue(current.items.isEmpty())
    }

    @Test
    fun readsEveryKeyOfAnUpdateThatInstallsItself() {
        val desk = update("desk")
        assertEquals("Omarchy 4.6.1", desk.release)
        assertEquals(SystemUpdateState.AVAILABLE, desk.state)
        assertTrue(desk.automatic)
        assertEquals("Fleetlight", desk.installer)
        assertEquals(2, desk.count)
        assertEquals("Omarchy 4.7.0", desk.newRelease)
        assertTrue(desk.restartRequired)
        assertEquals("Omarchy 4.7.0 ready", desk.summary)
        assertEquals("Omarchy 4.7.0 · 2 package updates", desk.detail)
        assertEquals(Instant.parse("2026-12-21T14:30:00Z"), desk.checkedAt)
        assertTrue(desk.needsInstall)
    }

    @Test
    fun readsAMacUpdateThatNeedsTheUser() {
        val office = update("office-mac")
        assertEquals(SystemUpdateState.AVAILABLE, office.state)
        assertFalse(office.automatic)
        assertNull(office.installer)
        assertEquals(listOf("macOS Tahoe 27.3.1", "Safari"), office.items)
        assertEquals("macOS 27.3.1 · install it in Software Update", office.summary)
        assertTrue(office.needsInstall)
    }

    @Test
    fun readsEveryState() {
        assertEquals(SystemUpdateState.UNKNOWN, update("server").state)
        assertEquals("Check failed", update("server").summary)
        assertFalse(update("server").needsInstall)
        assertEquals(SystemUpdateState.RESTART, update("garage").state)
        assertTrue(update("garage").needsInstall)
        assertEquals(SystemUpdateState.BLOCKED, update("kiosk").state)
        assertEquals("Protected install", update("kiosk").summary)
        assertTrue(update("kiosk").needsInstall)
    }

    @Test
    fun missingKeysFallBackAndNonsenseIsDropped() {
        val garage = update("garage")
        assertFalse(garage.automatic)
        assertNull(garage.count)
        assertNull(garage.detail)
        assertNull(garage.checkedAt)
        assertEquals("Restart to finish", garage.summary)

        // An unknown state reads as unknown; a negative count and a bad timestamp are dropped.
        val spare = update("spare")
        assertEquals(SystemUpdateState.UNKNOWN, spare.state)
        assertNull(spare.release)
        assertNull(spare.count)
        assertNull(spare.checkedAt)
        assertEquals(listOf("Kernel", "Firmware"), spare.items)
        assertEquals("Not checked", spare.summary)
        assertFalse(spare.needsInstall)

        // Waiting without saying who installs it means it needs the user.
        val attic = update("attic")
        assertFalse(attic.automatic)
        assertEquals("3 updates · needs you", attic.summary)
    }

    @Test
    fun anAbsentOrMalformedObjectLeavesTheHostWithout() {
        assertNull(feed.hosts.first { it.id == "old-mac" }.systemUpdate)
        assertNull(feed.hosts.first { it.id == "lab" }.systemUpdate)
        val older = FeedParser().parse(checkNotNull(javaClass.classLoader?.getResource("demo-feed.json")).readText())
        assertTrue(older.hosts.all { it.systemUpdate == null })
    }

    @Test
    fun defaultSummariesSayWhatIsWaiting() {
        assertEquals("Up to date", defaultSystemUpdateSummary(SystemUpdateState.CURRENT, false, null, null))
        assertEquals(
            "Omarchy 4.7.0 · installs automatically",
            defaultSystemUpdateSummary(SystemUpdateState.AVAILABLE, true, "Omarchy 4.7.0", 2),
        )
        assertEquals("1 update · needs you", defaultSystemUpdateSummary(SystemUpdateState.AVAILABLE, false, null, 1))
        assertEquals("Updates · needs you", defaultSystemUpdateSummary(SystemUpdateState.AVAILABLE, false, null, 0))
        assertEquals("Restart to finish", defaultSystemUpdateSummary(SystemUpdateState.RESTART, false, null, null))
        assertEquals("Can't update", defaultSystemUpdateSummary(SystemUpdateState.BLOCKED, false, null, null))
        assertEquals("Not checked", defaultSystemUpdateSummary(SystemUpdateState.UNKNOWN, false, null, null))
        assertEquals(SystemUpdateState.AVAILABLE, SystemUpdateState.fromWire(" Available "))
        assertEquals(SystemUpdateState.UNKNOWN, SystemUpdateState.fromWire(null))
    }
}
