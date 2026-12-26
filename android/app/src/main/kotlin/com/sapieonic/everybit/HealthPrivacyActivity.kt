package com.sapieonic.everybit

import io.flutter.embedding.android.FlutterFragmentActivity

/**
 * Opened by Android from the Health Connect permission screens, to say what Everybit reads and that
 * it stays on the phone. It runs only that page (healthPrivacyMain in main.dart), so it never opens
 * the saved data a second time.
 */
class HealthPrivacyActivity : FlutterFragmentActivity() {
    override fun getDartEntrypointFunctionName() = "healthPrivacyMain"
}
