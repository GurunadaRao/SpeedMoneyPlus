package com.example.customer

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// local_auth (biometric prompt) requires a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    private var hints: IdentityHints? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // No screenshots, screen recording, casting or recent-apps preview on any screen (KYC, loan and PII data).
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        hints = IdentityHints(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    @Deprecated("Needed for the Play services pickers' IntentSender results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        hints?.onActivityResult(requestCode, resultCode, data)
    }
}
