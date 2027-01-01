package app.fleetlight.mobile.data

import java.time.Instant
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlin.math.roundToInt

class FeedParseException(message: String, cause: Throwable? = null) : Exception(message, cause)

class FeedParser(
    private val json: Json = Json { ignoreUnknownKeys = true },
) {
    fun parse(raw: String): MobileFeed {
        val root = try {
            json.parseToJsonElement(raw).jsonObject
        } catch (error: Exception) {
            throw FeedParseException("Feed is not valid JSON", error)
        }

        val schemaVersion = root.int("schemaVersion")
            ?: throw FeedParseException("Feed is missing schemaVersion")
        if (schemaVersion != 1) {
            throw FeedParseException("Unsupported feed schema $schemaVersion")
        }
        val generatedAt = root.instant("generatedAt")
            ?: throw FeedParseException("Feed is missing a valid generatedAt timestamp")

        return MobileFeed(
            schemaVersion = schemaVersion,
            generatedAt = generatedAt,
            metricsWindowHours = root.int("metricsWindowHours")?.takeIf { it > 0 },
            metricsSampleIntervalSeconds = root.int("metricsSampleIntervalSeconds")?.takeIf { it > 0 },
            observer = parseObserver(root["observer"]),
            summary = parseSummary(root.obj("summary")),
            hosts = root.array("hosts").mapIndexedNotNull(::parseHost),
            linuxUpdates = root.array("linuxUpdates").mapIndexedNotNull(::parseLinuxUpdate),
            incidents = root.array("incidents").mapIndexedNotNull(::parseIncident),
            metrics = root.array("metrics").mapIndexedNotNull(::parseMetric),
            timingComparisons = root.array("timingComparisons").mapNotNull(::parseTimingComparison),
            agents = root.array("agents").mapNotNull(::parseAgent),
            sites = root.array("sites").mapNotNull(::parseSite),
            software = root.obj("software")?.let(::parseSoftware),
            jobs = root.array("jobs").mapNotNull(::parseJob),
            automaticUpdates = root.bool("automaticUpdates"),
            checkIntervalSeconds = root.int("checkIntervalSeconds")?.takeIf { it > 0 },
            alertHoldSeconds = root.int("alertHoldSeconds")?.takeIf { it >= 0 },
        ).withReconciledLinuxReachability().withDerivedSummary()
    }

    private fun parseObserver(element: JsonElement?): FeedObserver {
        if (element is JsonPrimitive) {
            return FeedObserver(name = element.contentOrNull?.ifBlank { "Fleetlight" } ?: "Fleetlight")
        }
        val objectValue = element as? JsonObject ?: return FeedObserver()
        return FeedObserver(
            id = objectValue.string("id", "hostId") ?: "",
            name = objectValue.string("name", "hostName") ?: "Fleetlight",
            appVersion = objectValue.string("appVersion", "version"),
            status = objectValue.string("status", "state"),
            lastRefreshDurationMilliseconds = objectValue.int("lastRefreshDurationMilliseconds", "refreshDurationMs"),
        )
    }

    private fun parseSummary(value: JsonObject?): FleetSummary {
        if (value == null) return FleetSummary()
        return FleetSummary(
            total = value.int("total", "hostCount") ?: 0,
            online = value.int("online", "onlineCount") ?: 0,
            offline = value.int("offline", "offlineCount") ?: 0,
            slowConnections = value.int("slowConnections", "slow", "slowCount") ?: 0,
            accessIssues = value.int("accessIssues", "accessIssueCount") ?: 0,
            alerts = value.int("alerts", "alertCount", "warningCount") ?: 0,
            updatesAvailable = value.int("updatesAvailable", "updatesAvailableCount", "updateCount") ?: 0,
            restartRequired = value.int("restartRequired", "restartRequiredCount") ?: 0,
        )
    }

    private fun parseHost(index: Int, element: JsonElement): FleetHost? {
        val value = element as? JsonObject ?: return null
        val id = value.string("id", "hostId") ?: "host-$index"
        val rawState = value.string("state") ?: value.string("status")
        val hasCodexDesktopAppMetadata = GENERIC_DESKTOP_FEED_KEYS.any(value::containsKey)
        return FleetHost(
            id = id,
            name = value.string("name", "hostName") ?: id,
            platform = value.string("platform", "os", "operatingSystem") ?: "Unknown",
            state = HostState.from(rawState),
            status = value.string("status") ?: rawState ?: "unknown",
            detail = value.string("detail", "message"),
            checkedAt = value.instant("checkedAt", "lastCheckedAt", "updatedAt"),
            issueTypes = value.stringArray("issueTypes", "issues", "attentionReasons"),
            health = value.int("health", "healthScore"),
            pingMs = value.double("pingMs", "latencyMs", "pingMilliseconds"),
            jitterMs = value.double("jitterMs", "jitterMilliseconds"),
            packetLossPercent = value.double("packetLossPercent", "lossPercent", "packetLoss"),
            sshReadyMs = value.double("sshReadyMs", "readyMs", "connectionReadyMs"),
            fullProbeMs = value.double("fullProbeMs", "probeMs", "fullProbeMilliseconds"),
            operatingSystem = value.string("operatingSystem", "osVersion", "systemVersion"),
            codexCliVersion = value.string("codexCliVersion", "codexVersion"),
            fleetlightVersion = value.string("fleetlightVersion", "appVersion"),
            diskPercent = value.double("diskPercent", "diskUsedPercent", "rootDiskPercent"),
            memoryPercent = value.double("memoryPercent", "memoryUsedPercent"),
            loadAverage = value.double("loadAverage", "load", "load1"),
            bootDescription = value.string("bootDescription", "boot", "uptime"),
            restartRequired = value.bool("restartRequired", "rebootRequired") ?: false,
            services = value.serviceArray("services"),
            warnings = value.warningArray("warnings", "alerts"),
            codexDesktopAppPlatform = value.string("codexDesktopAppPlatform"),
            codexDesktopAppProvider = value.string("codexDesktopAppProvider"),
            codexDesktopAppVersion = value.string(
                "codexDesktopAppVersion",
                "codexMacAppVersion",
                "codexAppVersion",
            ),
            codexDesktopAppBuild = value.string(
                "codexDesktopAppBuild",
                "codexMacAppBuild",
                "codexAppBuild",
            ),
            codexDesktopAppAvailableVersion = value.string("codexDesktopAppAvailableVersion"),
            codexDesktopAppState = CodexDesktopAppState.fromWire(value.string("codexDesktopAppState")),
            codexDesktopAppUpdateAvailable = if (hasCodexDesktopAppMetadata) {
                value.bool("codexDesktopAppUpdateAvailable")
            } else {
                value.bool("codexMacAppUpdateAvailable")
            },
            codexDesktopAppCheckedAt = value.instant("codexDesktopAppCheckedAt"),
            isPinned = value.bool("isPinned", "pinned") ?: false,
            claudeCliVersion = value.string("claudeCliVersion", "claudeVersion"),
            cpuPercent = value.percent("cpuPercent"),
            cpuCount = value.int("cpuCount", "cpus")?.takeIf { it > 0 },
            cpuTemperatureCelsius = value.double("cpuTemperatureCelsius"),
            swapPercent = value.percent("swapPercent"),
            uptimeSeconds = value.long("uptimeSeconds")?.takeIf { it >= 0 },
            kernel = value.string("kernel"),
            architecture = value.string("architecture"),
            memoryUsedBytes = value.bytes("memoryUsedBytes"),
            memoryTotalBytes = value.bytes("memoryTotalBytes"),
            diskFreeBytes = value.bytes("diskFreeBytes"),
            diskTotalBytes = value.bytes("diskTotalBytes"),
            swapUsedBytes = value.bytes("swapUsedBytes"),
            swapTotalBytes = value.bytes("swapTotalBytes"),
            batteryPercent = value.percent("batteryPercent"),
            batteryState = value.string("batteryState"),
            batteryTemperatureCelsius = value.double("batteryTemperatureCelsius"),
            fan = value.string("fan"),
            networkInterface = value.string("networkInterface"),
            networkWireless = value.bool("networkWireless"),
            topProcess = value.string("topProcess"),
            failedUnitCount = value.int("failedUnitCount")?.takeIf { it >= 0 },
            failedUnits = value.stringArray("failedUnits"),
            scheduledJobs = value.array("scheduledJobs").mapNotNull(::parseScheduledJob),
            presence = value.obj("presence")?.let(::parsePresence),
            pressure = value.array("pressure").mapNotNull(::parsePressure),
            storage = value.array("storage").mapNotNull(::parseVolume),
            topCpu = value.array("topCpu").mapNotNull(::parseProgram),
            topMemory = value.array("topMemory").mapNotNull(::parseProgram),
            stability = value.obj("stability")?.let(::parseStability),
            applications = value.array("applications").mapNotNull(::parseApplication),
            availability = value.array("availability").map { element ->
                (element as? JsonPrimitive)?.doubleOrNull?.takeIf { it.isFinite() }?.coerceIn(0.0, 1.0)
            },
            usuallyOnline = value.bool("usuallyOnline"),
            systemUpdate = value.obj("systemUpdate")?.let(::parseSystemUpdate),
            settling = value.array("settling").mapNotNull(::parseSettling),
            reachability = value.obj("reachability")?.let(::parseReachability),
        )
    }

    private fun parseLinuxUpdate(index: Int, element: JsonElement): LinuxUpdate? {
        val value = element as? JsonObject ?: return null
        val hostId = value.string("hostId", "id") ?: "update-$index"
        return LinuxUpdate(
            hostId = hostId,
            hostName = value.string("hostName", "name") ?: hostId,
            state = value.string("state", "status", "phase") ?: "unknown",
            detail = value.string("detail", "message"),
            packageManager = value.string("packageManager"),
            availableCount = value.int("availableCount", "updateCount", "packagesAvailable") ?: 0,
            securityCount = value.int("securityCount") ?: 0,
            snapCount = value.int("snapCount") ?: 0,
            flatpakCount = value.int("flatpakCount") ?: 0,
            restartRequired = value.bool("restartRequired", "rebootRequired") ?: false,
            checkedAt = value.instant("checkedAt", "updatedAt"),
            packages = value.stringArray("packages"),
            held = value.array("held").mapNotNull { element ->
                val item = element as? JsonObject ?: return@mapNotNull null
                HeldPackage(change = item.string("change", "name") ?: return@mapNotNull null, reason = item.string("reason"))
            },
            restartDetail = value.string("restartDetail"),
        )
    }

    private fun parseIncident(index: Int, element: JsonElement): FleetIncident? {
        val value = element as? JsonObject ?: return null
        val startedAt = value.instant("startedAt", "timestamp", "occurredAt", "date") ?: return null
        val kind = value.string("kind", "category") ?: "status"
        return FleetIncident(
            id = value.string("id") ?: "incident-$index-${startedAt.toEpochMilli()}",
            hostId = value.string("hostId"),
            hostName = value.string("hostName", "name") ?: "Fleet",
            kind = kind,
            severity = value.string("severity", "level") ?: "info",
            title = value.string("title", "summary") ?: kind.replaceFirstChar(Char::uppercase),
            detail = value.string("detail", "message"),
            startedAt = startedAt,
        )
    }

    private fun parseMetric(index: Int, element: JsonElement): HostMetric? {
        val value = element as? JsonObject ?: return null
        val hostId = value.string("hostId", "id") ?: "metric-$index"
        val capturedAt = value.instant("capturedAt", "timestamp", "checkedAt") ?: return null
        return HostMetric(
            hostId = hostId,
            capturedAt = capturedAt,
            state = value.string("state", "status") ?: "unknown",
            pingMs = value.double("pingMs", "latencyMs", "pingMilliseconds"),
            jitterMs = value.double("jitterMs", "jitterMilliseconds"),
            packetLossPercent = value.double("packetLossPercent", "lossPercent", "packetLoss"),
            sshReadyMs = value.double("sshReadyMs", "readyMs", "connectionReadyMs"),
            fullProbeMs = value.double("fullProbeMs", "probeMs", "fullProbeMilliseconds"),
            health = value.int("health", "healthScore"),
            diskPercent = value.double("diskPercent", "diskUsedPercent"),
            memoryPercent = value.double("memoryPercent", "memoryUsedPercent"),
            loadAverage = value.double("loadAverage", "load", "load1"),
        )
    }

    private fun parseTimingComparison(element: JsonElement): TimingComparison? {
        val value = element as? JsonObject ?: return null
        val hostId = value.string("hostId")?.takeIf(String::isNotBlank) ?: return null
        val metric = value.string("metric")
            ?.takeIf(SUPPORTED_TIMING_COMPARISON_METRICS::contains)
            ?: return null
        val windowHours = value.int("windowHours")?.takeIf { it > 0 } ?: return null
        val currentSampleCount = value.optionalNonnegativeInt("currentSampleCount") ?: return null
        val previousSampleCount = value.optionalNonnegativeInt("previousSampleCount") ?: return null
        val currentAverage = value.optionalVerifiedTiming("currentAverageMs") ?: return null
        val previousAverage = value.optionalVerifiedTiming("previousAverageMs") ?: return null
        val currentCoverage = value.optionalVerifiedCoverage("currentCoverageSeconds") ?: return null
        val previousCoverage = value.optionalVerifiedCoverage("previousCoverageSeconds") ?: return null
        if (!coherentAggregatePeriod(currentAverage.value, currentSampleCount.value)) return null
        if (!coherentAggregatePeriod(previousAverage.value, previousSampleCount.value)) return null
        return TimingComparison(
            hostId = hostId,
            metric = metric,
            windowHours = windowHours,
            currentAverageMs = currentAverage.value,
            currentSampleCount = currentSampleCount.value,
            currentCoverageSeconds = currentCoverage.value,
            previousAverageMs = previousAverage.value,
            previousSampleCount = previousSampleCount.value,
            previousCoverageSeconds = previousCoverage.value,
        )
    }
}

private fun parsePresence(value: JsonObject): HostPresence = HostPresence(
    summary = value.string("summary"),
    inUse = value.bool("inUse") ?: false,
    rows = value.array("rows").mapNotNull { element ->
        val row = element as? JsonObject ?: return@mapNotNull null
        PresenceRow(
            title = row.string("title") ?: return@mapNotNull null,
            detail = row.string("detail"),
            active = row.bool("active") ?: false,
        )
    },
)

private fun parsePressure(element: JsonElement): PressureRow? {
    val value = element as? JsonObject ?: return null
    return PressureRow(
        name = value.string("name") ?: return null,
        percent = value.percent("percent"),
        detail = value.string("detail"),
        level = value.string("level")?.lowercase()?.takeIf { it in PRESSURE_LEVELS } ?: "ok",
    )
}

private fun parseVolume(element: JsonElement): StorageVolume? {
    val value = element as? JsonObject ?: return null
    return StorageVolume(
        mount = value.string("mount") ?: return null,
        percent = value.percent("percent") ?: return null,
        freeBytes = value.bytes("freeBytes"),
        totalBytes = value.bytes("totalBytes"),
        memory = value.bool("memory") ?: false,
    )
}

private fun parseProgram(element: JsonElement): ProgramUse? {
    val value = element as? JsonObject ?: return null
    val percent = value.double("percent")?.takeIf { it.isFinite() && it >= 0.0 }
    val bytes = value.bytes("bytes")
    if (percent == null && bytes == null) return null
    return ProgramUse(
        name = value.string("name") ?: return null,
        percent = percent,
        bytes = bytes,
        count = value.int("count")?.takeIf { it > 0 } ?: 1,
    )
}

private fun parseBackup(item: JsonObject): BackupCheck? {
    val kind = item.string("kind")?.takeIf { it in setOf("provider", "copy", "archive", "source") } ?: return null
    val point = item.instant("backupAt")
    val checked = item.instant("checkedAt")
    val verified = item.instant("verifiedAt")?.takeIf { checked != null && point != null && it <= checked }
    val status = item.string("status")?.takeUnless { it == "verified" && verified == null } ?: "unknown"
    return BackupCheck(kind, status, point, verified, checked)
}

private fun parseScheduledJob(element: JsonElement): ScheduledJob? {
    val item = element as? JsonObject ?: return null
    val id = item.string("id") ?: return null
    val quiet = item.bool("quiet") == true
    val scheduled = item.bool("scheduled")
    val lastResult = item.string("lastResult")
    return ScheduledJob(
        id = id,
        name = item.string("name") ?: id,
        state = item.string("state") ?: lastResult ?: "unknown",
        lastResult = lastResult,
        custom = item.bool("custom"),
        scheduled = scheduled,
        quiet = quiet,
        alerting = !quiet && scheduled != false && item.bool("alerting") == true,
        runningLong = item.bool("runningLong") == true,
        schedule = item.string("schedule"),
        detail = item.string("detail"),
        reason = item.string("reason"),
        lastRunAt = item.instant("lastRunAt"),
        nextRunAt = item.instant("nextRunAt")?.takeUnless { scheduled == false },
        lastSuccessAt = item.instant("lastSuccessAt"),
        backup = (item["backup"] as? JsonObject)?.let(::parseBackup),
        failuresInARow = item.int("failuresInARow")?.takeIf { it > 0 },
    )
}

/** A computer's operating system and its updates; a state the app does not know reads as unknown. */
private fun parseSystemUpdate(value: JsonObject): SystemUpdate {
    val state = SystemUpdateState.fromWire(value.string("state"))
    val automatic = value.bool("automatic") ?: false
    val newRelease = value.string("newRelease")
    val count = value.int("count")?.takeIf { it >= 0 }
    return SystemUpdate(
        release = value.string("release"),
        state = state,
        automatic = automatic,
        installer = value.string("installer"),
        count = count,
        newRelease = newRelease,
        items = value.stringArray("items"),
        restartRequired = value.bool("restartRequired") ?: false,
        summary = value.string("summary") ?: defaultSystemUpdateSummary(state, automatic, newRelease, count),
        detail = value.string("detail"),
        checkedAt = value.instant("checkedAt"),
    )
}

/** A problem that has not lasted the alert hold yet; one without a title is dropped. */
private fun parseSettling(element: JsonElement): SettlingProblem? {
    val value = element as? JsonObject ?: return null
    return SettlingProblem(title = value.string("title") ?: return null, since = value.instant("since"))
}

/** A computer the latest check could not reach; a state the app does not know is ignored. */
private fun parseReachability(value: JsonObject): HostReachability? {
    val state = ReachabilityState.fromWire(value.string("state")) ?: return null
    return HostReachability(state = state, since = value.instant("since"), detail = value.string("detail"))
}

private fun parseStability(value: JsonObject): HostStability = HostStability(
    since = value.instant("since"),
    crashCount = value.int("crashCount")?.takeIf { it >= 0 },
    crashes = value.array("crashes").mapNotNull { element ->
        val item = element as? JsonObject ?: return@mapNotNull null
        CrashedProgram(
            name = item.string("name") ?: return@mapNotNull null,
            count = item.int("count")?.takeIf { it > 0 } ?: 1,
            lastAt = item.instant("lastAt"),
            command = item.string("command"),
            origin = item.string("origin"),
            reason = item.string("reason"),
        )
    },
    crashAlert = value.bool("crashAlert") ?: false,
    crashesDismissedAt = value.instant("crashesDismissedAt"),
    oomKills = value.int("oomKills")?.takeIf { it >= 0 },
    oomLastAt = value.instant("oomLastAt"),
    loggedErrors = value.int("loggedErrors")?.takeIf { it >= 0 },
    loggedErrorsCapped = value.bool("loggedErrorsCapped") ?: false,
    loggedErrorSources = value.string("loggedErrorSources"),
)

private fun parseApplication(element: JsonElement): HostApplication? {
    val value = element as? JsonObject ?: return null
    val kind = value.string("kind") ?: return null
    return HostApplication(
        kind = kind,
        name = value.string("name") ?: kind,
        installed = value.string("installed"),
        latest = value.string("latest"),
        tone = value.string("tone")?.lowercase() ?: "unknown",
        detail = value.string("detail"),
        method = value.string("method"),
        since = value.instant("since"),
    )
}

private fun parseAgent(element: JsonElement): AgentQuota? {
    val value = element as? JsonObject ?: return null
    val id = value.string("id") ?: return null
    return AgentQuota(
        id = id,
        name = value.string("name") ?: id.replaceFirstChar(Char::uppercase),
        state = value.string("state")?.lowercase() ?: "unknown",
        plan = value.string("plan"),
        remainingPercent = value.percent("remainingPercent")?.roundToInt(),
        detail = value.string("detail"),
        stale = value.string("stale"),
        windows = value.array("windows").mapNotNull { item ->
            val window = item as? JsonObject ?: return@mapNotNull null
            QuotaWindow(
                label = window.string("label") ?: return@mapNotNull null,
                remainingPercent = window.percent("remainingPercent")?.roundToInt() ?: return@mapNotNull null,
                resetAt = window.instant("resetAt"),
            )
        },
        renewalAt = value.instant("renewalAt"),
        renewalEnds = value.bool("renewalEnds") ?: false,
        checkedAt = value.instant("checkedAt"),
    )
}

private fun parseSite(element: JsonElement): WatchedSite? {
    val value = element as? JsonObject ?: return null
    val id = value.string("id") ?: return null
    return WatchedSite(
        id = id,
        name = value.string("name") ?: id,
        state = value.string("state")?.lowercase() ?: "unknown",
        detail = value.string("detail"),
        issues = value.stringArray("issues"),
        checkedAt = value.instant("checkedAt"),
        generatedAt = value.instant("generatedAt"),
        productCount = value.int("productCount")?.takeIf { it >= 0 },
        collectionMethod = value.string("collectionMethod"),
    )
}

private fun parseSoftware(value: JsonObject): SoftwareSummary? {
    val counts = value.obj("counts")
    fun groups(key: String): List<SoftwareGroup> = value.array(key).mapNotNull { element ->
        val item = element as? JsonObject ?: return@mapNotNull null
        SoftwareGroup(
            name = item.string("name") ?: return@mapNotNull null,
            latest = item.string("latest"),
            detail = item.string("detail"),
            reason = item.string("reason"),
            hosts = item.stringArray("hosts"),
            installed = item.stringArray("installed"),
            since = item.instant("since"),
        )
    }
    return SoftwareSummary(
        headline = value.string("headline") ?: return null,
        tone = value.string("tone")?.lowercase() ?: "ok",
        summary = value.string("summary"),
        current = counts?.int("current")?.coerceAtLeast(0) ?: 0,
        ready = counts?.int("ready")?.coerceAtLeast(0) ?: 0,
        waiting = counts?.int("waiting")?.coerceAtLeast(0) ?: 0,
        stuck = counts?.int("stuck")?.coerceAtLeast(0) ?: 0,
        stuckGroups = groups("stuck"),
        readyGroups = groups("ready"),
        waitingGroups = groups("waiting"),
        recent = value.array("recent").mapNotNull { element ->
            val item = element as? JsonObject ?: return@mapNotNull null
            RecentInstall(
                title = item.string("title") ?: return@mapNotNull null,
                hosts = item.stringArray("hosts"),
                at = item.instant("at"),
                packages = item.int("packages")?.takeIf { it > 0 },
            )
        },
    )
}

private fun parseJob(element: JsonElement): RunningJob? {
    val value = element as? JsonObject ?: return null
    val hostId = value.string("hostId") ?: return null
    return RunningJob(
        hostId = hostId,
        hostName = value.string("hostName") ?: hostId,
        kind = value.string("kind") ?: "",
        name = value.string("name") ?: "software",
        phase = value.string("phase"),
        startedAt = value.instant("startedAt"),
    )
}

private val PRESSURE_LEVELS = setOf("ok", "warning", "bad")
private val SUPPORTED_TIMING_COMPARISON_METRICS = setOf("ping", "sshReady", "checks", "fullProbe")
private val GENERIC_DESKTOP_FEED_KEYS = setOf(
    "codexDesktopAppPlatform",
    "codexDesktopAppProvider",
    "codexDesktopAppVersion",
    "codexDesktopAppBuild",
    "codexDesktopAppAvailableVersion",
    "codexDesktopAppState",
    "codexDesktopAppUpdateAvailable",
    "codexDesktopAppCheckedAt",
)

private data class OptionalNumber(val value: Double?)
private data class OptionalCount(val value: Int)

private fun JsonObject.optionalVerifiedTiming(key: String): OptionalNumber? = optionalVerifiedNumber(key)
private fun JsonObject.optionalVerifiedCoverage(key: String): OptionalNumber? = optionalVerifiedNumber(key)

private fun JsonObject.optionalVerifiedNumber(key: String): OptionalNumber? {
    val element = this[key] ?: return OptionalNumber(null)
    if (element is JsonNull) return OptionalNumber(null)
    val value = (element as? JsonPrimitive)?.doubleOrNull ?: return null
    return value.takeIf { it.isFinite() && it >= 0.0 }?.let(::OptionalNumber)
}

private fun JsonObject.optionalNonnegativeInt(key: String): OptionalCount? {
    val element = this[key] ?: return OptionalCount(0)
    if (element is JsonNull) return OptionalCount(0)
    val value = (element as? JsonPrimitive)?.intOrNull ?: return null
    return value.takeIf { it >= 0 }?.let(::OptionalCount)
}

private fun coherentAggregatePeriod(average: Double?, count: Int): Boolean = when {
    count == 0 -> average == null
    count > 0 -> average?.let { it.isFinite() && it >= 0.0 } == true
    else -> false
}

private fun JsonObject.obj(key: String): JsonObject? = this[key] as? JsonObject
private fun JsonObject.array(key: String): JsonArray = this[key] as? JsonArray ?: JsonArray(emptyList())

private fun JsonObject.string(vararg keys: String): String? = keys.firstNotNullOfOrNull { key ->
    (this[key] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
}

private fun JsonObject.int(vararg keys: String): Int? = keys.firstNotNullOfOrNull { key ->
    (this[key] as? JsonPrimitive)?.intOrNull
}

private fun JsonObject.double(vararg keys: String): Double? = keys.firstNotNullOfOrNull { key ->
    (this[key] as? JsonPrimitive)?.doubleOrNull
}

private fun JsonObject.bool(vararg keys: String): Boolean? = keys.firstNotNullOfOrNull { key ->
    (this[key] as? JsonPrimitive)?.booleanOrNull
}

private fun JsonObject.long(vararg keys: String): Long? = keys.firstNotNullOfOrNull { key ->
    (this[key] as? JsonPrimitive)?.takeUnless { it.isString }?.longOrNull
}

/** A size in bytes; negative or non-numeric values are dropped. */
private fun JsonObject.bytes(key: String): Long? = long(key)?.takeIf { it >= 0 }

/** A share between 0 and 100; anything else is dropped. */
private fun JsonObject.percent(key: String): Double? =
    (this[key] as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull?.takeIf { it.isFinite() && it in 0.0..100.0 }

private fun JsonObject.instant(vararg keys: String): Instant? = string(*keys)?.let { raw ->
    runCatching { Instant.parse(raw) }.getOrNull()
}

private fun JsonObject.stringArray(vararg keys: String): List<String> {
    val element = keys.firstNotNullOfOrNull { this[it] } ?: return emptyList()
    return when (element) {
        is JsonArray -> element.mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.trim() }.filter(String::isNotEmpty)
        is JsonPrimitive -> element.contentOrNull?.split(',')?.map(String::trim)?.filter(String::isNotEmpty).orEmpty()
        else -> emptyList()
    }
}

private fun JsonObject.serviceArray(key: String): List<HostService> {
    val values = this[key] as? JsonArray ?: return emptyList()
    return values.mapNotNull { element ->
        when (element) {
            is JsonPrimitive -> element.contentOrNull?.takeIf(String::isNotBlank)?.let { HostService(name = it) }
            is JsonObject -> {
                val name = element.string("name", "id", "label") ?: return@mapNotNull null
                HostService(
                    kind = element.string("kind", "type") ?: "service",
                    name = name,
                    state = element.string("state", "status") ?: "unknown",
                    detail = element.string("detail", "message"),
                )
            }
            else -> null
        }
    }
}

private fun JsonObject.warningArray(vararg keys: String): List<HostWarning> {
    val values = keys.firstNotNullOfOrNull { this[it] as? JsonArray } ?: return emptyList()
    return values.mapNotNull { element ->
        when (element) {
            is JsonPrimitive -> element.contentOrNull?.takeIf(String::isNotBlank)?.let { HostWarning(title = it) }
            is JsonObject -> {
                val title = element.string("title", "name", "kind") ?: return@mapNotNull null
                HostWarning(
                    kind = element.string("kind", "type") ?: "warning",
                    title = title,
                    detail = element.string("detail", "message"),
                )
            }
            else -> null
        }
    }
}
