package app.fleetlight.mobile.alerts

import android.content.Context
import androidx.core.content.edit
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull

data class AlertSettings(
    val enabled: Boolean = false,
    /** When a background check last got a live feed; null before the first one. */
    val lastCheckedAt: Instant? = null,
)

/** The Alerts switch and what the last background check found wrong. Lives in app-private storage only. */
class AlertStore(context: Context) {
    private val preferences = context.applicationContext.getSharedPreferences("alerts", Context.MODE_PRIVATE)
    private val mutable = MutableStateFlow(load())

    val settings: StateFlow<AlertSettings> = mutable.asStateFlow()

    /** Switching alerts on forgets earlier problems, so the next check only records what is already wrong. */
    fun setEnabled(enabled: Boolean) {
        preferences.edit {
            putBoolean(KEY_ENABLED, enabled)
            remove(KEY_PROBLEMS)
            remove(KEY_CHECKED_AT)
        }
        mutable.value = AlertSettings(enabled = enabled)
    }

    /** Problems by machine from the previous check; null when no check has run since alerts were switched on. */
    fun problems(): Map<String, Set<String>>? = decodeProblems(preferences.getString(KEY_PROBLEMS, null))

    fun recordCheck(problems: Map<String, Set<String>>, checkedAt: Instant) {
        preferences.edit {
            putString(KEY_PROBLEMS, encodeProblems(problems))
            putLong(KEY_CHECKED_AT, checkedAt.toEpochMilli())
        }
        mutable.value = mutable.value.copy(lastCheckedAt = checkedAt)
    }

    private fun load(): AlertSettings = AlertSettings(
        enabled = preferences.getBoolean(KEY_ENABLED, false),
        lastCheckedAt = preferences.getLong(KEY_CHECKED_AT, 0L).takeIf { it > 0L }?.let(Instant::ofEpochMilli),
    )

    companion object {
        private const val KEY_ENABLED = "enabled"
        private const val KEY_PROBLEMS = "problems"
        private const val KEY_CHECKED_AT = "checked_at"

        @Volatile
        private var shared: AlertStore? = null

        fun get(context: Context): AlertStore =
            shared ?: synchronized(this) { shared ?: AlertStore(context).also { shared = it } }
    }
}

internal fun encodeProblems(problems: Map<String, Set<String>>): String = buildJsonObject {
    problems.forEach { (hostId, keys) -> put(hostId, buildJsonArray { keys.forEach { add(JsonPrimitive(it)) } }) }
}.toString()

internal fun decodeProblems(raw: String?): Map<String, Set<String>>? {
    if (raw == null) return null
    val root = runCatching { Json.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return null
    return root.mapValues { (_, value) ->
        (value as? JsonArray).orEmpty().mapNotNullTo(linkedSetOf()) { (it as? JsonPrimitive)?.contentOrNull }
    }
}
