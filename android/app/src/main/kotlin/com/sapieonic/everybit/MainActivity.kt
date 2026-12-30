package com.sapieonic.everybit

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// Health Connect's permission screen needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    private var phoneAi: PhoneAi? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Android makes this activity anew when you come back after it stopped
        // the app, with the tap that first started it: on a reminder or on the
        // widget. That one was dealt with then, perhaps on another day.
        if (savedInstanceState != null) {
            intent = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        phoneAi = PhoneAi(this, messenger)
        HealthConnectSettings(this).listen(messenger)
        ReminderAlarms.listen(this, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        phoneAi?.close()
        phoneAi = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // Any app may start this activity. It must not choose the screen that opens.
    // The widget's own links go through HomeScreenTarget, a fixed list.
    override fun getInitialRoute(): String? = null

    override fun shouldHandleDeeplinking(): Boolean = false
}
