package com.example.customer

import android.accounts.AccountManager
import android.app.Activity
import android.content.Intent
import com.google.android.gms.auth.api.identity.GetPhoneNumberHintIntentRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.AccountPicker
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Google Play services pickers behind the `speedmoney/identity_hints` channel:
 *  - `phoneHint`: the Google Identity Services Phone Number Hint sheet (the device's SIM numbers, E.164).
 *  - `emailHint`: the Google account chooser (the device's Google accounts).
 * Both answer null when the user dismisses the sheet or the device can't show it; the app then lets them type.
 */
class IdentityHints(private val activity: Activity, messenger: BinaryMessenger) {
    private var pending: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "speedmoney/identity_hints").setMethodCallHandler { call, result ->
            if (pending != null) return@setMethodCallHandler result.success(null) // one sheet at a time
            when (call.method) {
                "phoneHint" -> phone(result)
                "emailHint" -> email(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun phone(result: MethodChannel.Result) {
        Identity.getSignInClient(activity)
            .getPhoneNumberHintIntent(GetPhoneNumberHintIntentRequest.builder().build())
            .addOnSuccessListener { intent ->
                pending = result
                runCatching { activity.startIntentSenderForResult(intent.intentSender, REQ_PHONE, null, 0, 0, 0) }
                    .onFailure { finish(null) }
            }
            .addOnFailureListener { result.success(null) } // no SIM number / no Play services
    }

    private fun email(result: MethodChannel.Result) {
        val options = AccountPicker.AccountChooserOptions.Builder()
            .setAllowableAccountsTypes(listOf("com.google"))
            .build()
        pending = result
        runCatching { activity.startActivityForResult(AccountPicker.newChooseAccountIntent(options), REQ_EMAIL) }
            .onFailure { finish(null) }
    }

    /** Call from the activity's onActivityResult; ignores request codes that aren't ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_PHONE && requestCode != REQ_EMAIL) return
        val ok = resultCode == Activity.RESULT_OK && data != null
        finish(
            when {
                !ok -> null
                requestCode == REQ_PHONE -> runCatching { Identity.getSignInClient(activity).getPhoneNumberFromIntent(data) }.getOrNull()
                else -> data!!.getStringExtra(AccountManager.KEY_ACCOUNT_NAME)
            }
        )
    }

    private fun finish(value: String?) {
        pending?.success(value)
        pending = null
    }

    private companion object {
        const val REQ_PHONE = 0x5A01
        const val REQ_EMAIL = 0x5A02
    }
}
