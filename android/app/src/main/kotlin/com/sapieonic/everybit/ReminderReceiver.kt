package com.sapieonic.everybit

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Rebuilds the reminders, with the app closed, when something changed that they
 * depend on. Runs rebuildReminders in lib/platform/reminder_background.dart.
 *
 * Reminders are set as moments. After a change of the time zone or the clock,
 * a reminder for 09:00 would otherwise come at some other time. Android reports
 * a switch between the 12 and the 24 hour clock as a change of the time too, and
 * the words of the reminders follow it.
 */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            // The notification plugin has its own receiver for the first two,
            // which sets all reminders again, overdue ones too. That one needs
            // no saved data, so it always works. This run then shows what was
            // missed today, and clears reminders for days gone by. Either may
            // go first.
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> Unit
            else -> return
        }
        val app = context.applicationContext
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val engine = FlutterEngine(app)

        // Until this is finished, Android keeps the app awake. It allows only
        // about ten seconds, far more than this takes.
        var broadcast: PendingResult? = goAsync()
        fun finish() {
            broadcast?.finish()
            broadcast = null
        }
        val main = Handler(Looper.getMainLooper())
        main.postDelayed(::finish, LONGEST_MS)

        ReminderAlarms.listen(app, engine.dartExecutor.binaryMessenger) {
            finish()
            // After this call has returned, as it came through the engine.
            main.post { engine.destroy() }
        }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "package:everybit/platform/reminder_background.dart",
                "rebuildReminders",
            ),
        )
    }

    private companion object {
        const val LONGEST_MS = 9_000L
    }
}
