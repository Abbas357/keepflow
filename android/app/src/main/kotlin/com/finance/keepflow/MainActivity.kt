package com.finance.keepflow

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.telephony.TelephonyManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

// A FragmentActivity: the phone's own check (local_auth) can only be shown over one.
class MainActivity : FlutterFragmentActivity() {
    private val capture = Capture(this)

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before the app starts: it asks at once what it was opened for.
        if (savedInstanceState == null) capture.came(intent, tell = false)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        capture.came(intent, tell = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        capture.attach(flutterEngine.dartExecutor.binaryMessenger)

        // Tells the app which country the phone is in, for the install count. None of this needs a permission.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.finance.keepflow/region")
            .setMethodCallHandler { call, result ->
                if (call.method != "hints") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val phone = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                result.success(
                    mapOf(
                        "sim" to phone?.simCountryIso,
                        "network" to phone?.networkCountryIso,
                        "zone" to TimeZone.getDefault().id,
                    ),
                )
            }

        // Secure: an empty card in the app switcher, and no screenshots, while the lock is on.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.finance.keepflow/screen")
            .setMethodCallHandler { call, result ->
                if (call.method != "secure") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (call.arguments == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(null)
            }
    }
}
