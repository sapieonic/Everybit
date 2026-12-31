package com.sapieonic.everybit

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.app.CoreComponentFactory
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver

/**
 * What a reminder says on a locked screen that hides private content.
 *
 * Android then leaves out the medicine's name and dose, and would show nothing
 * but "Everybit". It takes other words for that place, but the notification
 * plugin can't pass any on. So they are added to a reminder that has just come,
 * by showing the same one again. That makes no sound, as every reminder is set
 * to sound once.
 *
 * If this fails, the reminder is still there and still says "Everybit" on such
 * a screen. It never shows more there than it would without this.
 */
object LockScreenWords {
    /** Android needs a moment until it lists a new notification. */
    private const val SOON_MS = 500L

    /** An older one is left alone: showing it again would make it stay longer. */
    private const val JUST_NOW_MS = 5_000L

    fun addSoon(context: Context, onDone: () -> Unit = {}) {
        val app = context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                add(app)
            } catch (e: Exception) {
                Log.w("Everybit", "No words for the lock screen: ${e.javaClass.simpleName}")
            } finally {
                onDone()
            }
        }, SOON_MS)
    }

    private fun add(app: Context) {
        val manager = app.getSystemService(NotificationManager::class.java)
        val since = System.currentTimeMillis() - JUST_NOW_MS
        for (shown in manager.activeNotifications) {
            val reminder = shown.notification
            if (reminder.publicVersion != null || shown.postTime < since) continue
            // Only reminders of medicines are private. See _look in reminders.dart.
            // The one of the evening names nothing, and has no need of this.
            if (reminder.visibility != Notification.VISIBILITY_PRIVATE ||
                reminder.category != Notification.CATEGORY_REMINDER
            ) {
                continue
            }
            reminder.publicVersion = Notification.Builder(app, reminder.channelId)
                .setSmallIcon(reminder.smallIcon)
                .setContentTitle(app.getString(R.string.reminder_locked))
                .setWhen(reminder.`when`)
                .setShowWhen(true)
                .build()
            manager.notify(shown.tag, shown.id, reminder)
        }
    }
}

/** The plugin's own receiver, which shows a reminder when its time has come. */
class ReminderComes : ScheduledNotificationReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        LateEvening.fit(intent)
        super.onReceive(context, intent)
        // Keeps the app awake for this half a second.
        val broadcast = goAsync()
        LockScreenWords.addSoon(context) { broadcast?.finish() }
    }
}

/**
 * Puts [ReminderComes] in the place of the plugin's receiver. The plugin sets
 * its alarms for its own class by name, so the manifest can't do that. Android
 * asks this for every part of the app that it starts, from Android 9 on. All
 * others are made as before.
 */
@RequiresApi(Build.VERSION_CODES.P)
@SuppressLint("RestrictedApi")
class AppParts : CoreComponentFactory() {
    override fun instantiateReceiver(
        cl: ClassLoader,
        className: String,
        intent: Intent?,
    ): BroadcastReceiver =
        if (className == ScheduledNotificationReceiver::class.java.name) {
            ReminderComes()
        } else {
            super.instantiateReceiver(cl, className, intent)
        }
}
