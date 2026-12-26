package com.sapieonic.everybit

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import es.antonborri.home_widget.HomeWidgetBackgroundReceiver
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * The widget on the home screen. It only draws, and passes taps on to
 * homeScreenTapped in lib/platform/home_screen.dart, which does the saving.
 */
class EverybitWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_LOG -> onTap(context, intent, R.string.widget_saving)
            ACTION_UNDO -> onTap(context, intent, R.string.widget_removing)
            // The day may have changed, or how the phone writes the time.
            ACTION_REDRAW, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> redraw(context)
            else -> super.onReceive(context, intent)
        }
    }

    // Android also calls this after a restart and after an update of the app,
    // both of which drop the alarm that redraw sets.
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = redraw(context)

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) = redraw(context)

    /** The first widget was added. Nothing is stored for it yet. */
    override fun onEnabled(context: Context) {
        // Without this the app has never been opened, so there is nothing to ask.
        if (HomeWidgetPlugin.getDispatcherHandle(context) != 0L) ask(context, "refresh")
    }

    /** The last widget was removed, so nothing may stay behind outside the locked database. */
    override fun onDisabled(context: Context) {
        WidgetState.clear(context)
        context.getSystemService(AlarmManager::class.java).cancel(redrawIntent(context))
    }

    private fun onTap(context: Context, intent: Intent, waiting: Int) {
        val tapped = intent.data ?: return
        // A shaky double tap logs once, as on the Add screen.
        val last = lastTaps[tapped]
        if (last != null && SystemClock.elapsedRealtime() - last < DOUBLE_TAP_MILLIS) return
        val at = System.currentTimeMillis()

        WidgetState.waitFor(context, context.getString(waiting))
        redraw(context)
        when (intent.action) {
            ACTION_LOG -> ask(context, "log", "code" to tapped.schemeSpecificPart, "at" to at.toString())
            ACTION_UNDO -> ask(context, "undo", "entry" to tapped.schemeSpecificPart)
        }
        // Taken at the end, because a second tap waits while Flutter loads.
        lastTaps[tapped] = SystemClock.elapsedRealtime()
    }

    /** Runs homeScreenTapped, which works with the app closed. */
    private fun ask(context: Context, what: String, vararg details: Pair<String, String>) {
        val uri = Uri.Builder().scheme("everybit").authority("widget").appendPath(what)
        for ((name, value) in details) uri.appendQueryParameter(name, value)
        // Called directly, so that home_widget's receiver needs no place in the
        // manifest and nothing else can reach it.
        HomeWidgetBackgroundReceiver().onReceive(context, Intent().setData(uri.build()))
    }

    companion object {
        const val ACTION_LOG = "com.sapieonic.everybit.widget.LOG"
        const val ACTION_UNDO = "com.sapieonic.everybit.widget.UNDO"
        private const val ACTION_REDRAW = "com.sapieonic.everybit.widget.REDRAW"
        private const val DOUBLE_TAP_MILLIS = 500L

        /** When each button was last tapped. Only ever used on the main thread. */
        private val lastTaps = HashMap<Uri, Long>()

        fun redraw(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, EverybitWidget::class.java))
            if (ids.isEmpty()) return
            val state = WidgetState.read(context)
            for (id in ids) {
                manager.updateAppWidget(id, WidgetViews(context, state).forWidget(manager.getAppWidgetOptions(id)))
            }
            // Not exact, and it does not wake the phone: it only has to be right
            // by the time you look. One alarm serves both the end of a message
            // and the start of a new day.
            context.getSystemService(AlarmManager::class.java)
                .set(AlarmManager.RTC, state.redrawAt.toEpochMilli(), redrawIntent(context))
        }

        private fun redrawIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, EverybitWidget::class.java).setAction(ACTION_REDRAW),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
