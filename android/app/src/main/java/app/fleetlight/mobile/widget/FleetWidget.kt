package app.fleetlight.mobile.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import androidx.core.graphics.createBitmap
import androidx.core.os.BundleCompat
import app.fleetlight.mobile.R
import app.fleetlight.mobile.alerts.AlertNotifier
import app.fleetlight.mobile.alerts.FleetCheckScheduler
import app.fleetlight.mobile.data.FeedParser
import app.fleetlight.mobile.data.FileFeedCache
import app.fleetlight.mobile.data.MobileFeed
import java.time.Instant
import kotlin.math.min
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * The home-screen widget: how many computers are online, which need attention and, where there is room, every
 * computer by name, agent quota and the latest events, from the last feed.
 */
object FleetWidget {
    fun present(context: Context): Boolean = widgetIds(context).isNotEmpty()

    /** Redraws every widget from the last good feed kept on the phone. */
    suspend fun refresh(context: Context) {
        if (!present(context)) return
        val feed = runCatching {
            FileFeedCache(context.applicationContext).read()?.let { FeedParser().parse(it.raw) }
        }.getOrNull()
        render(context, feed)
    }

    /** Redraws every widget from [feed]; null draws the "no feed yet" state. */
    fun render(context: Context, feed: MobileFeed?) {
        val ids = widgetIds(context)
        if (ids.isEmpty()) return
        val snapshot = feed?.let { widgetSnapshot(it, Instant.now()) } ?: emptyWidgetSnapshot()
        val manager = AppWidgetManager.getInstance(context)
        ids.forEach { id ->
            runCatching { manager.updateAppWidget(id, views(context, snapshot, manager.getAppWidgetOptions(id))) }
        }
    }

    private fun widgetIds(context: Context): IntArray = runCatching {
        AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, FleetWidgetProvider::class.java))
    }.getOrNull() ?: IntArray(0)

    /**
     * The launcher reports the sizes the widget takes (upright and sideways); each gets a drawing with as many
     * rows and columns as it has room for, and the launcher shows the one that fits.
     */
    private fun views(context: Context, snapshot: WidgetSnapshot, options: Bundle?): RemoteViews {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && options != null) {
            val sizes = BundleCompat.getParcelableArrayList(options, AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
            if (!sizes.isNullOrEmpty()) {
                return RemoteViews(
                    sizes.distinct().associateWith { size -> views(context, snapshot, size.width.toInt(), size.height.toInt()) },
                )
            }
        }
        // Before Android 12 the bounds describe both orientations: upright is the narrower, taller one.
        val upright = context.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        val widthKey = if (upright) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH
        val heightKey = if (upright) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
        return views(
            context,
            snapshot,
            options?.getInt(widthKey)?.takeIf { it > 0 } ?: DEFAULT_WIDTH_DP,
            options?.getInt(heightKey)?.takeIf { it > 0 } ?: DEFAULT_HEIGHT_DP,
        )
    }

    private fun views(context: Context, snapshot: WidgetSnapshot, width: Int, height: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_fleet)
        views.setTextViewText(R.id.widget_title, snapshot.title)
        views.setTextViewText(R.id.widget_headline, snapshot.headline)
        tint(
            context, views, R.id.widget_headline,
            when {
                snapshot.outdated -> R.color.widget_muted
                snapshot.attention -> R.color.widget_attention
                else -> R.color.widget_good
            },
        )
        val lines = linesThatFit(height, context.resources.configuration.fontScale)
        views.removeAllViews(R.id.widget_body)
        widgetBody(snapshot, lines, columnsThatFit(width)).forEach { row ->
            views.addView(
                R.id.widget_body,
                when (row) {
                    is WidgetRow.Line -> line(context, row)
                    is WidgetRow.Hosts -> hosts(context, row, snapshot.outdated)
                },
            )
        }
        views.setViewVisibility(R.id.widget_footer, if (height >= FOOTER_FROM_DP) View.VISIBLE else View.GONE)
        views.setTextViewText(R.id.widget_footer, snapshot.footer)
        views.setImageViewBitmap(R.id.widget_ring, ring(context, snapshot))
        views.setOnClickPendingIntent(R.id.widget_root, AlertNotifier.openHost(context, null))
        return views
    }

    private fun line(context: Context, row: WidgetRow.Line): RemoteViews =
        RemoteViews(context.packageName, R.layout.widget_line).apply {
            setTextViewText(R.id.widget_line, row.text)
            tint(
                context, this, R.id.widget_line,
                when (row.kind) {
                    WidgetLineKind.PROBLEM, WidgetLineKind.NOTE -> R.color.widget_text
                    WidgetLineKind.WARNING -> R.color.widget_attention
                    WidgetLineKind.INFO -> R.color.widget_muted
                },
            )
        }

    /** Computers side by side, each a dot in its state's colour and its name; an empty cell keeps the columns even. */
    private fun hosts(context: Context, row: WidgetRow.Hosts, outdated: Boolean): RemoteViews =
        RemoteViews(context.packageName, R.layout.widget_host_row).apply {
            row.cells.forEach { host ->
                val cell = RemoteViews(context.packageName, R.layout.widget_host_cell)
                if (host != null) {
                    cell.setTextViewText(R.id.widget_host_cell, host.name)
                    cell.setTextViewCompoundDrawablesRelative(
                        R.id.widget_host_cell,
                        when {
                            outdated -> R.drawable.widget_dot_away
                            host.tone == WidgetTone.GOOD -> R.drawable.widget_dot_good
                            host.tone == WidgetTone.ATTENTION -> R.drawable.widget_dot_attention
                            else -> R.drawable.widget_dot_away
                        },
                        0, 0, 0,
                    )
                    if (outdated || host.tone == WidgetTone.AWAY || host.tone == WidgetTone.UNKNOWN) {
                        tint(context, cell, R.id.widget_host_cell, R.color.widget_muted)
                    }
                }
                addView(R.id.widget_host_row, cell)
            }
        }

    /** A colour that follows the phone's light or dark theme where Android can resolve it when drawing. */
    private fun tint(context: Context, views: RemoteViews, id: Int, color: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            views.setColor(id, "setTextColor", color)
        } else {
            views.setTextColor(id, context.getColor(color))
        }
    }

    /** One arc for each computer round a light, as in the app's icon. */
    private fun ring(context: Context, snapshot: WidgetSnapshot): Bitmap {
        val size = (RING_DP * context.resources.displayMetrics.density).toInt().coerceAtLeast(48)
        val bitmap = createBitmap(size, size)
        val canvas = Canvas(bitmap)
        val stroke = size * 0.13f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = stroke
            strokeCap = Paint.Cap.ROUND
        }
        val box = RectF(stroke / 2 + 1, stroke / 2 + 1, size - stroke / 2 - 1, size - stroke / 2 - 1)
        val tones = snapshot.ring.ifEmpty { listOf(WidgetTone.UNKNOWN) }.take(MAX_RING_SEGMENTS)
        val sweep = 360f / tones.size
        // Round caps reach half a stroke past each end, so the gap leaves room for both.
        val gap = if (tones.size == 1) 0f else min(sweep * 0.55f, Math.toDegrees((stroke * 1.35f / (box.width() / 2)).toDouble()).toFloat())
        tones.forEachIndexed { index, tone ->
            paint.color = context.getColor(colorOf(tone, snapshot.outdated))
            canvas.drawArc(box, -90f + index * sweep + gap / 2, sweep - gap, false, paint)
        }
        val light = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = context.getColor(
                when {
                    snapshot.outdated -> R.color.widget_ring_away
                    snapshot.attention -> R.color.widget_attention
                    else -> R.color.widget_good
                },
            )
        }
        canvas.drawCircle(size / 2f, size / 2f, size * 0.13f, light)
        return bitmap
    }

    private fun colorOf(tone: WidgetTone, outdated: Boolean): Int = when {
        outdated -> R.color.widget_ring_away
        tone == WidgetTone.GOOD -> R.color.widget_good
        tone == WidgetTone.ATTENTION -> R.color.widget_attention
        else -> R.color.widget_ring_away
    }

    /**
     * How many body rows a widget of this height (in dp) has room for between its heading and its footer.
     * Text grows with the phone's font size, so larger type leaves room for fewer rows.
     */
    internal fun linesThatFit(heightDp: Int, fontScale: Float = 1f): Int {
        val scale = fontScale.coerceAtLeast(0.5f)
        val heading = maxOf(RING_DP.toFloat(), HEADING_TEXT_SP * scale)
        val footer = if (heightDp >= FOOTER_FROM_DP) FOOTER_SP * scale else 0f
        val room = heightDp - PADDING_DP - heading - BODY_GAP_DP - footer
        return (room / (LINE_SP * scale + LINE_GAP_DP)).toInt().coerceIn(0, MAX_LINES)
    }

    /** How many computers go side by side in a widget this wide (in dp). */
    internal fun columnsThatFit(widthDp: Int): Int = when {
        widthDp < TWO_COLUMNS_FROM_DP -> 1
        widthDp < THREE_COLUMNS_FROM_DP -> 2
        else -> 3
    }

    private const val MAX_LINES = 24
    private const val RING_DP = 44
    private const val MAX_RING_SEGMENTS = 24
    private const val DEFAULT_WIDTH_DP = 180
    private const val DEFAULT_HEIGHT_DP = 110
    private const val FOOTER_FROM_DP = 84

    // The layout's measurements: its padding above and below, the two heading lines, the gap over the body,
    // the footer line, and one body line with the space under it.
    private const val PADDING_DP = 20
    private const val HEADING_TEXT_SP = 42f
    private const val BODY_GAP_DP = 6
    private const val FOOTER_SP = 15f
    private const val LINE_SP = 14.2f
    private const val LINE_GAP_DP = 2f
    private const val TWO_COLUMNS_FROM_DP = 190
    private const val THREE_COLUMNS_FROM_DP = 350
}

class FleetWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        FleetCheckScheduler.sync(context)
        redraw(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle?) {
        redraw(context)
    }

    override fun onEnabled(context: Context) {
        FleetCheckScheduler.sync(context)
        FleetCheckScheduler.checkNow(context)
    }

    override fun onDisabled(context: Context) {
        FleetCheckScheduler.sync(context)
    }

    private fun redraw(context: Context) {
        val pending = goAsync()
        scope.launch {
            try {
                FleetWidget.refresh(context.applicationContext)
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    }
}
