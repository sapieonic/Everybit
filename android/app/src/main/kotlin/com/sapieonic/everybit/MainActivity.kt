package com.sapieonic.everybit

import io.flutter.embedding.android.FlutterFragmentActivity

// Health Connect's permission screen needs a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    // Any app may start this activity. It must not choose the screen that opens.
    // The widget's own links go through HomeScreenTarget, a fixed list.
    override fun getInitialRoute(): String? = null

    override fun shouldHandleDeeplinking(): Boolean = false
}
