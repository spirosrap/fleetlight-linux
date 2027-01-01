package app.fleetlight.mobile.data

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedParserTest {
    private val parser = FeedParser()

    @Test
    fun parsesSchemaOneFixtureWithoutCollapsingSignals() {
        val raw = checkNotNull(javaClass.classLoader?.getResource("demo-feed.json")).readText()
        val feed = parser.parse(raw)

        assertEquals(1, feed.schemaVersion)
        assertEquals(Instant.parse("2026-01-15T12:00:00Z"), feed.generatedAt)
        assertEquals(24, feed.metricsWindowHours)
        assertEquals(1800, feed.metricsSampleIntervalSeconds)
        assertEquals("Primary Observer", feed.observer.name)
        assertEquals(3, feed.hosts.size)
        assertEquals(1, feed.summary.offline)
        assertEquals(1, feed.summary.slowConnections)
        assertEquals(1, feed.summary.accessIssues)
        assertEquals(1, feed.summary.alerts)
        assertEquals(1, feed.summary.restartRequired)
        val workstation = feed.hosts.first()
        assertTrue(workstation.isPinned)
        assertEquals(44.0, workstation.diskPercent ?: -1.0, 0.0)
        assertEquals("macOS", workstation.codexDesktopAppPlatform)
        assertEquals("macos-appcast", workstation.codexDesktopAppProvider)
        assertEquals("1.0", workstation.codexDesktopAppVersion)
        assertEquals("100", workstation.codexDesktopAppBuild)
        assertEquals(CodexDesktopAppState.CURRENT, workstation.codexDesktopAppState)
        assertFalse(workstation.codexDesktopAppUpdateAvailable ?: true)
        assertEquals(Instant.parse("2026-01-15T11:59:30Z"), workstation.codexDesktopAppCheckedAt)
        val linux = feed.hosts.first { it.id == "media-server" }
        assertEquals("Linux", linux.codexDesktopAppPlatform)
        assertEquals("linux-apt", linux.codexDesktopAppProvider)
        assertEquals("1.0", linux.codexDesktopAppVersion)
        assertEquals("1.1", linux.codexDesktopAppAvailableVersion)
        assertEquals(CodexDesktopAppState.UPDATE_AVAILABLE, linux.codexDesktopAppState)
        assertTrue(linux.codexDesktopAppUpdateAvailable == true)
        assertEquals(Instant.parse("2026-01-15T11:59:00Z"), linux.codexDesktopAppCheckedAt)
        assertEquals("running", workstation.services.single().state)
        assertTrue(feed.linuxUpdates.single().restartRequired)
        assertEquals("Machine went offline", feed.incidents.single().title)
        val comparison = feed.timingComparisons.single()
        assertEquals("media-server", comparison.hostId)
        assertEquals("ping", comparison.metric)
        assertEquals(6, comparison.windowHours)
        assertEquals(74.0, comparison.currentAverageMs ?: -1.0, 0.0)
        assertEquals(12, comparison.currentSampleCount)
        assertEquals(16_200.0, comparison.currentCoverageSeconds ?: -1.0, 0.0)
        assertEquals(81.0, comparison.previousAverageMs ?: -1.0, 0.0)
        assertEquals(12, comparison.previousSampleCount)
        assertEquals(14_400.0, comparison.previousCoverageSeconds ?: -1.0, 0.0)
    }

    @Test
    fun liveReachabilityOverridesCachedLinuxPackageState() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-08-22T10:00:00Z",
              "summary": {"total": 4, "online": 1, "offline": 2, "accessIssues": 1, "updatesAvailable": 3, "restartRequired": 3},
              "hosts": [
                {"id": "offline", "name": "Offline", "state": "offline", "issueTypes": ["offline", "updates", "restart"], "restartRequired": true},
                {"id": "access", "name": "Access", "state": "access", "issueTypes": ["access", "updates", "restart"], "restartRequired": true},
                {"id": "online", "name": "Online", "state": "online", "issueTypes": ["updates", "restart"], "restartRequired": true},
                {"id": "desktop", "name": "Desktop", "state": "offline", "issueTypes": ["offline", "updates"]}
              ],
              "linuxUpdates": [
                {"hostId": "offline", "hostName": "Offline", "state": "updateAvailable", "availableCount": 2, "restartRequired": true},
                {"hostId": "access", "hostName": "Access", "state": "current", "restartRequired": true},
                {"hostId": "online", "hostName": "Online", "state": "updateAvailable", "availableCount": 4, "restartRequired": true}
              ]
            }""",
        )

        val offline = feed.linuxUpdates.first { it.hostId == "offline" }
        assertEquals("offline", offline.state)
        assertEquals(0, offline.availableCount)
        assertFalse(offline.restartRequired)
        assertTrue(offline.detail?.contains("last package check") == true)
        val offlineHost = feed.hosts.first { it.id == "offline" }
        assertFalse(offlineHost.restartRequired)
        assertEquals(listOf("offline"), offlineHost.issueTypes)

        val access = feed.linuxUpdates.first { it.hostId == "access" }
        assertEquals("accessIssue", access.state)
        assertFalse(access.restartRequired)
        val accessHost = feed.hosts.first { it.id == "access" }
        assertFalse(accessHost.restartRequired)
        assertEquals(listOf("access"), accessHost.issueTypes)

        val online = feed.linuxUpdates.first { it.hostId == "online" }
        assertEquals("updateAvailable", online.state)
        assertEquals(4, online.availableCount)
        assertTrue(online.restartRequired)
        val onlineHost = feed.hosts.first { it.id == "online" }
        assertTrue(onlineHost.restartRequired)
        assertEquals(listOf("updates", "restart"), onlineHost.issueTypes)
        val desktopHost = feed.hosts.first { it.id == "desktop" }
        assertEquals(listOf("offline", "updates"), desktopHost.issueTypes)
        assertEquals(1, feed.summary.updatesAvailable)
        assertEquals(1, feed.summary.restartRequired)
    }

    @Test
    fun recoveredPackageStatesStayDistinctFromConnectionChecking() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-08-22T10:00:00Z",
              "hosts": [
                {"id": "pending", "name": "Pending", "state": "unknown", "issueTypes": ["updates", "restart"], "restartRequired": true},
                {"id": "recovered", "name": "Recovered", "state": "online"},
                {"id": "checking", "name": "Checking", "state": "online"}
              ],
              "linuxUpdates": [
                {"hostId": "pending", "hostName": "Pending", "state": "current", "availableCount": 2, "restartRequired": true},
                {"hostId": "recovered", "hostName": "Recovered", "state": "offline", "availableCount": 3, "restartRequired": true},
                {"hostId": "checking", "hostName": "Checking", "state": "checking", "availableCount": 4}
              ]
            }""",
        )

        val pending = feed.linuxUpdates.first { it.hostId == "pending" }
        assertEquals("connectionChecking", pending.state)
        assertEquals(0, pending.availableCount)
        assertFalse(pending.restartRequired)
        val pendingHost = feed.hosts.first { it.id == "pending" }
        assertFalse(pendingHost.restartRequired)
        assertTrue(pendingHost.issueTypes.isEmpty())

        val recovered = feed.linuxUpdates.first { it.hostId == "recovered" }
        assertEquals("packageStale", recovered.state)
        assertEquals(0, recovered.availableCount)
        assertFalse(recovered.restartRequired)

        val checking = feed.linuxUpdates.first { it.hostId == "checking" }
        assertEquals("packageChecking", checking.state)
        assertEquals(0, checking.availableCount)
        assertEquals(0, feed.summary.updatesAvailable)
        assertEquals(0, feed.summary.restartRequired)
    }

    @Test
    fun toleratesMissingOptionalFieldsAndUnknownFields() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "futureField": {"anything": true},
              "hosts": [{"id": "generic", "name": "Generic Host", "future": 42}]
            }""",
        )

        assertEquals(1, feed.hosts.size)
        assertEquals(HostState.UNKNOWN, feed.hosts.single().state)
        assertFalse(feed.linuxUpdates.any())
        assertFalse(feed.hosts.single().isPinned)
        assertEquals(null, feed.metricsWindowHours)
        assertEquals(null, feed.metricsSampleIntervalSeconds)
        assertTrue(feed.timingComparisons.isEmpty())
    }

    @Test
    fun desktopAppFieldsPreferGenericValuesAndKeepLegacyFeedsCompatible() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "hosts": [
                {
                  "id": "generic",
                  "name": "Generic Linux",
                  "platform": "Linux",
                  "codexDesktopAppPlatform": "Linux",
                  "codexDesktopAppProvider": "linux-apt",
                  "codexDesktopAppVersion": "2.0",
                  "codexMacAppVersion": "legacy-wrong",
                  "codexDesktopAppBuild": "200",
                  "codexMacAppBuild": "legacy-build",
                  "codexDesktopAppAvailableVersion": "2.1",
                  "codexDesktopAppState": "current",
                  "codexDesktopAppUpdateAvailable": false,
                  "codexDesktopAppCheckedAt": "2026-01-01T00:01:00Z",
                  "codexMacAppUpdateAvailable": true
                },
                {
                  "id": "legacy",
                  "name": "Legacy Mac",
                  "platform": "macOS",
                  "codexMacAppVersion": "1.9",
                  "codexMacAppBuild": "190",
                  "codexMacAppUpdateAvailable": true
                }
              ]
            }""",
        )

        val generic = feed.hosts.first { it.id == "generic" }
        assertEquals("Linux", generic.codexDesktopAppPlatform)
        assertEquals("linux-apt", generic.codexDesktopAppProvider)
        assertEquals("2.0", generic.codexDesktopAppVersion)
        assertEquals("200", generic.codexDesktopAppBuild)
        assertEquals("2.1", generic.codexDesktopAppAvailableVersion)
        assertEquals(CodexDesktopAppState.CURRENT, generic.codexDesktopAppState)
        assertFalse(generic.codexDesktopAppUpdateAvailable ?: true)
        assertEquals(Instant.parse("2026-01-01T00:01:00Z"), generic.codexDesktopAppCheckedAt)

        val legacy = feed.hosts.first { it.id == "legacy" }
        assertEquals("1.9", legacy.codexDesktopAppVersion)
        assertEquals("190", legacy.codexDesktopAppBuild)
        assertTrue(legacy.codexDesktopAppUpdateAvailable == true)
        assertEquals(null, legacy.codexDesktopAppState)
        assertEquals(null, legacy.codexDesktopAppCheckedAt)
        assertEquals(null, legacy.codexDesktopAppPlatform)
        assertEquals(null, legacy.codexDesktopAppProvider)
    }

    @Test
    fun desktopAppStateDistinguishesMissingUnknownAndLegacyCurrent() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "hosts": [
                {
                  "id": "missing", "name": "Missing", "platform": "Linux",
                  "codexDesktopAppState": "missing", "codexMacAppUpdateAvailable": true
                },
                {
                  "id": "unknown", "name": "Unknown", "platform": "Linux",
                  "codexDesktopAppProvider": "linux-apt",
                  "codexDesktopAppState": null, "codexMacAppUpdateAvailable": false
                },
                {
                  "id": "legacy-current", "name": "Legacy", "platform": "macOS",
                  "codexMacAppUpdateAvailable": false
                }
              ]
            }""",
        )

        val missing = feed.hosts.first { it.id == "missing" }
        assertEquals(CodexDesktopAppState.MISSING, missing.codexDesktopAppState)
        assertEquals(null, missing.codexDesktopAppUpdateAvailable)

        val unknown = feed.hosts.first { it.id == "unknown" }
        assertEquals(null, unknown.codexDesktopAppState)
        assertEquals(null, unknown.codexDesktopAppUpdateAvailable)

        val legacyCurrent = feed.hosts.first { it.id == "legacy-current" }
        assertEquals(null, legacyCurrent.codexDesktopAppState)
        assertTrue(legacyCurrent.codexDesktopAppUpdateAvailable == false)
    }

    @Test
    fun ignoresMalformedTimingComparisonsIncludingNegativeCounts() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "timingComparisons": [
                {"hostId":"alpha","metric":"ping","windowHours":1,"currentAverageMs":12,"currentSampleCount":-2},
                {"hostId":"alpha","metric":"ping","windowHours":1,"currentAverageMs":12,"currentSampleCount":2,"currentCoverageSeconds":-1},
                {"hostId":"alpha","metric":"ping","windowHours":1,"currentAverageMs":12,"currentSampleCount":2,"previousCoverageSeconds":"wide"},
                {"hostId":"alpha","metric":"ping","windowHours":1,"currentAverageMs":12,"currentSampleCount":0},
                {"hostId":"alpha","metric":"futureMetric","windowHours":1},
                {"hostId":"alpha","metric":"checks","windowHours":0},
                {"metric":"ping","windowHours":1}
              ]
            }""",
        )

        assertTrue(feed.timingComparisons.isEmpty())
    }

    @Test
    fun keepsLegacyTimingComparisonsWithoutCoverageAsUnknown() {
        val feed = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "timingComparisons": [{
                "hostId":"alpha",
                "metric":"ping",
                "windowHours":1,
                "currentAverageMs":12,
                "currentSampleCount":4,
                "previousAverageMs":14,
                "previousSampleCount":4
              }]
            }""",
        )

        val comparison = feed.timingComparisons.single()
        assertEquals(12.0, comparison.currentAverageMs ?: -1.0, 0.0)
        assertEquals(14.0, comparison.previousAverageMs ?: -1.0, 0.0)
        assertEquals(null, comparison.currentCoverageSeconds)
        assertEquals(null, comparison.previousCoverageSeconds)
    }

    @Test
    fun readsWhatALinuxObserverShowsAboutAComputer() {
        val raw = checkNotNull(javaClass.classLoader?.getResource("linux-detail-feed.json")).readText()
        val feed = parser.parse(raw)
        val desk = feed.hosts.single()

        assertEquals(42.0, desk.cpuPercent ?: -1.0, 0.0)
        assertEquals(8, desk.cpuCount)
        assertEquals(53.0, desk.cpuTemperatureCelsius ?: -1.0, 0.0)
        assertEquals(10.0, desk.swapPercent ?: -1.0, 0.0)
        assertEquals(86_400L, desk.uptimeSeconds)
        assertEquals("7.3.6-11-omarchy", desk.kernel)
        assertEquals("x86_64", desk.architecture)
        assertEquals(14L * 1024 * 1024 * 1024, desk.memoryUsedBytes)
        assertEquals(96.0, desk.batteryPercent ?: -1.0, 0.0)
        assertEquals("not charging", desk.batteryState)
        assertEquals(41.0, desk.batteryTemperatureCelsius ?: -1.0, 0.0)
        assertEquals("2400 rpm", desk.fan)
        assertEquals("wlan0", desk.networkInterface)
        assertEquals(true, desk.networkWireless)
        assertEquals("2.1.330", desk.claudeCliVersion)
        assertEquals(1, desk.failedUnitCount)
        assertEquals(listOf("backup.service"), desk.failedUnits)
        assertEquals(24, desk.availability.size)
        assertEquals(1.0, desk.availability.last() ?: -1.0, 0.0)

        val presence = checkNotNull(desk.presence)
        assertEquals("Desktop unlocked", presence.summary)
        assertTrue(presence.inUse)
        assertEquals(listOf("Hyprland", "Sunshine stream", "SSH terminal"), presence.rows.map(PresenceRow::title))
        assertEquals(listOf(true, false, true), presence.rows.map(PresenceRow::active))

        assertEquals(listOf("CPU" to "ok", "Memory" to "warning"), desk.pressure.map { it.name to it.level })
        assertEquals(5.5, desk.pressure[1].percent ?: -1.0, 0.0)
        assertEquals(listOf("/", "/run/media/[user]/Backup", "/tmp"), desk.storage.map(StorageVolume::mount))
        assertEquals(listOf(false, false, true), desk.storage.map(StorageVolume::memory))
        assertEquals(ProgramUse("brave", percent = 38.5, count = 12), desk.topCpu.first())
        assertEquals(ProgramUse("brave", bytes = 3L * 1024 * 1024 * 1024, count = 12), desk.topMemory.single())

        val stability = checkNotNull(desk.stability)
        assertEquals(3, stability.crashCount)
        assertTrue(stability.crashAlert)
        assertEquals(listOf("agy" to 2, "adb" to 1), stability.crashes.map { it.name to it.count })
        assertEquals("agy --version", stability.crashes[0].command)
        assertEquals("a login session (terminal or SSH)", stability.crashes[0].origin)
        assertEquals("ran an instruction this processor lacks", stability.crashes[0].reason)
        assertEquals(null, stability.crashes[1].command)
        assertEquals("adb-server.service", stability.crashes[1].origin)
        assertEquals(true, desk.usuallyOnline)
        assertEquals(listOf("installed", "crashed", "restarted"), feed.incidents.map(FleetIncident::kind))
        assertEquals(listOf("info", "warning", "info"), feed.incidents.map(FleetIncident::severity))
        assertEquals("Claude 2.1.331 installed", feed.incidents.first().title)
        assertEquals(1, stability.oomKills)
        assertEquals(500, stability.loggedErrors)
        assertTrue(stability.loggedErrorsCapped)

        assertEquals(listOf("cli", "claude", "agy", "tailscale"), desk.applications.map(HostApplication::kind))
        val claude = desk.applications[1]
        assertEquals("Claude CLI", claude.name)
        assertEquals("stuck", claude.tone)
        assertEquals("2.1.331", claude.latest)

        val update = feed.linuxUpdates.single()
        assertEquals(listOf("linux", "chromium 131.0.6778.85-1"), update.packages)
        assertEquals("python312 3.12.16-1 → 3.12.16-2", update.held.single().change)
        assertEquals("Restart required: the kernel was updated", update.restartDetail)
    }

    @Test
    fun readsAgentsWebsitesSoftwareAndRunningJobs() {
        val raw = checkNotNull(javaClass.classLoader?.getResource("linux-detail-feed.json")).readText()
        val feed = parser.parse(raw)

        assertEquals(listOf("claude", "codex"), feed.agents.map(AgentQuota::id))
        val claude = feed.agents.first()
        assertEquals("Max 5x \$100", claude.plan)
        assertEquals(76, claude.remainingPercent)
        assertEquals(listOf("5h" to 76, "weekly" to 96), claude.windows.map { it.label to it.remainingPercent })
        assertEquals(Instant.parse("2026-11-18T15:08:40Z"), claude.windows.first().resetAt)
        assertFalse(claude.renewalEnds)
        val codex = feed.agents[1]
        assertEquals("error", codex.state)
        assertEquals("Token expired", codex.stale)

        val site = feed.sites.single()
        assertEquals("Shop", site.name)
        assertEquals("stale", site.state)
        assertEquals(412, site.productCount)
        assertEquals("firefox_fallback", site.collectionMethod)

        val software = checkNotNull(feed.software)
        assertEquals("2 updates are not happening", software.headline)
        assertEquals("attention", software.tone)
        assertEquals(2, software.stuck)
        assertEquals(listOf("Claude CLI", "Antigravity CLI"), software.stuckGroups.map(SoftwareGroup::name))
        assertEquals(listOf("Desk"), software.stuckGroups.first().hosts)
        assertEquals("Linux packages", software.readyGroups.single().name)
        assertEquals("Claude CLI 2.1.330", software.recent.single().title)

        val job = feed.jobs.single()
        assertEquals("desk", job.hostId)
        assertEquals("Claude CLI", job.name)
        assertEquals(true, feed.automaticUpdates)
        assertEquals(60, feed.checkIntervalSeconds)
    }

    @Test
    fun anOlderFeedLeavesTheNewPartsEmptyAndDropsNonsense() {
        val raw = checkNotNull(javaClass.classLoader?.getResource("demo-feed.json")).readText()
        val older = parser.parse(raw)
        assertTrue(older.agents.isEmpty())
        assertTrue(older.sites.isEmpty())
        assertEquals(null, older.software)
        assertTrue(older.jobs.isEmpty())
        assertEquals(null, older.hosts.first().presence)
        assertEquals(null, older.hosts.first().usuallyOnline)
        assertTrue(older.hosts.first().applications.isEmpty())

        val odd = parser.parse(
            """{
              "schemaVersion": 1,
              "generatedAt": "2026-01-01T00:00:00Z",
              "hosts": [{
                "id": "odd", "name": "Odd", "state": "online",
                "cpuPercent": 140, "memoryUsedBytes": -5, "uptimeSeconds": "long",
                "availability": [1, null, "x", 3],
                "storage": [{"mount": "/", "percent": 250}, {"percent": 10}],
                "topCpu": [{"name": "nothing"}],
                "pressure": [{"name": "CPU", "percent": 3, "level": "purple"}],
                "applications": [{"name": "No kind"}]
              }],
              "agents": [{"name": "No id"}, {"id": "x", "windows": [{"label": "weekly"}, {"label": "5h", "remainingPercent": 400}]}],
              "software": {"counts": {"stuck": 1}}
            }""",
        )
        val host = odd.hosts.single()
        assertEquals(null, host.cpuPercent)
        assertEquals(null, host.memoryUsedBytes)
        assertEquals(null, host.uptimeSeconds)
        assertEquals(listOf(1.0, null, null, 1.0), host.availability)
        assertTrue(host.storage.isEmpty())
        assertTrue(host.topCpu.isEmpty())
        assertEquals("ok", host.pressure.single().level)
        assertTrue(host.applications.isEmpty())
        assertEquals("x", odd.agents.single().id)
        assertTrue(odd.agents.single().windows.isEmpty())
        assertEquals(null, odd.software)
    }

    @Test
    fun rejectsUnsupportedOrMalformedFeeds() {
        assertThrows(FeedParseException::class.java) {
            parser.parse("""{"schemaVersion":2,"generatedAt":"2026-01-01T00:00:00Z"}""")
        }
        assertThrows(FeedParseException::class.java) { parser.parse("not-json") }
    }
}
