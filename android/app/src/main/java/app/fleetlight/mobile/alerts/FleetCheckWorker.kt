package app.fleetlight.mobile.alerts

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import app.fleetlight.mobile.data.EndpointStore
import app.fleetlight.mobile.data.FeedRefreshResult
import app.fleetlight.mobile.data.FeedRepository
import app.fleetlight.mobile.data.FileFeedCache
import app.fleetlight.mobile.data.HttpsFeedSource
import app.fleetlight.mobile.widget.FleetWidget
import java.time.Duration
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * The check Fleetlight makes while it is closed: it loads the feed as the app does, announces machines that newly
 * need attention when Alerts is on, and redraws the home-screen widget.
 */
class FleetCheckWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val context = applicationContext
        val endpoints = EndpointStore(context).endpoints()
        if (endpoints.isNotEmpty()) {
            val repository = FeedRepository(source = HttpsFeedSource(), cache = FileFeedCache(context))
            val result = runCatching { repository.refresh(endpoints) }.getOrNull()
            val store = AlertStore.get(context)
            // Only a feed fetched just now counts; the last good copy on the phone says nothing new.
            if (result is FeedRefreshResult.Success && !result.fromCache && store.settings.value.enabled) {
                val now = Instant.now()
                val decision = decideAlerts(store.problems(), result.feed, now)
                val notifier = AlertNotifier(context)
                decision.cancel.forEach(notifier::cancel)
                decision.post.forEach(notifier::post)
                // A stale feed decided nothing, so it does not count as a check either.
                if (Duration.between(result.feed.generatedAt, now) <= ALERT_FEED_MAX_AGE) {
                    decision.remember?.let { store.recordCheck(it, now) }
                }
            }
        }
        FleetWidget.refresh(context)
        return Result.success()
    }
}

/** Keeps the background check scheduled exactly while something needs it: Alerts, or a widget on the home screen. */
object FleetCheckScheduler {
    private const val PERIODIC = "fleet-check"
    private const val ONCE = "fleet-check-now"
    private const val INTERVAL_MINUTES = 15L

    private val connected = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    fun sync(context: Context) {
        val manager = runCatching { WorkManager.getInstance(context.applicationContext) }.getOrNull() ?: return
        val wanted = AlertStore.get(context).settings.value.enabled || FleetWidget.present(context)
        if (wanted) {
            val request = PeriodicWorkRequestBuilder<FleetCheckWorker>(INTERVAL_MINUTES, TimeUnit.MINUTES)
                .setConstraints(connected)
                .build()
            manager.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.KEEP, request)
        } else {
            manager.cancelUniqueWork(PERIODIC)
        }
    }

    /** One check as soon as there is a connection, so a change in Settings shows without a 15-minute wait. */
    fun checkNow(context: Context) {
        val manager = runCatching { WorkManager.getInstance(context.applicationContext) }.getOrNull() ?: return
        val request = OneTimeWorkRequestBuilder<FleetCheckWorker>().setConstraints(connected).build()
        manager.enqueueUniqueWork(ONCE, ExistingWorkPolicy.REPLACE, request)
    }
}
