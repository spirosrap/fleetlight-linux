package app.fleetlight.mobile.alerts

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import app.fleetlight.mobile.MainActivity
import app.fleetlight.mobile.R

/** Posts one notification per machine that newly needs attention, and withdraws it when the machine is well. */
class AlertNotifier(private val context: Context) {
    private val manager = NotificationManagerCompat.from(context)

    /** False when Android will not show Fleetlight's notifications (permission refused or switched off). */
    fun allowed(): Boolean {
        val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        return granted && manager.areNotificationsEnabled()
    }

    fun post(notice: AlertNotice) {
        if (!allowed()) return
        ensureChannel()
        val text = notice.lines.joinToString("\n")
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_fleetlight)
            .setColor(ACCENT)
            .setContentTitle("${notice.hostName} needs attention")
            .setContentText(notice.lines.firstOrNull().orEmpty())
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(openHost(context, notice.hostId))
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setAutoCancel(true)
            .setOnlyAlertOnce(false)
            .build()
        try {
            manager.notify(notice.hostId, NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // The permission was withdrawn between the check above and now.
        }
    }

    fun cancel(hostId: String) {
        manager.cancel(hostId, NOTIFICATION_ID)
    }

    private fun ensureChannel() {
        val channel = NotificationChannel(CHANNEL_ID, "Fleet alerts", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "A computer in your fleet newly needs attention"
        }
        context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }

    companion object {
        const val CHANNEL_ID = "fleet_alerts"
        private const val NOTIFICATION_ID = 1
        private const val ACCENT = 0xFF0B5FD0.toInt()

        /** The link a notification or the widget opens: the app, on one machine's page when [hostId] is given. */
        fun hostLink(hostId: String?): Uri = Uri.Builder().scheme("fleetlight").authority("host")
            .apply { if (hostId != null) appendQueryParameter("id", hostId) }
            .build()

        fun openHost(context: Context, hostId: String?): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .setData(hostLink(hostId))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
