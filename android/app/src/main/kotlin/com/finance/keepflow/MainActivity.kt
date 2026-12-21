package com.finance.keepflow

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.ContactsContract
import android.telephony.TelephonyManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private var contactResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Tells the app which country the phone is in. None of this needs a permission.
        MethodChannel(messenger, "com.finance.cash_flow/region")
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

        // Opens the phone's own contact list to pick one person.
        // The phone hands back only the row that was tapped, so the app
        // needs no permission to read contacts and never sees the others.
        MethodChannel(messenger, "com.finance.cash_flow/contacts")
            .setMethodCallHandler { call, result ->
                if (call.method != "pick") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val list = if (call.argument<String>("kind") == "email") {
                    ContactsContract.CommonDataKinds.Email.CONTENT_URI
                } else {
                    ContactsContract.CommonDataKinds.Phone.CONTENT_URI
                }
                contactResult?.success(null)
                contactResult = result
                try {
                    startActivityForResult(Intent(Intent.ACTION_PICK, list), PICK_CONTACT)
                } catch (e: ActivityNotFoundException) {
                    contactResult = null
                    result.success(null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_CONTACT) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = contactResult ?: return
        contactResult = null
        val row = data?.data
        if (resultCode != RESULT_OK || row == null) {
            result.success(null)
            return
        }
        var picked: Map<String, String?>? = null
        try {
            // DATA1 is the number in a phone row and the address in an email row.
            val columns = arrayOf(ContactsContract.Contacts.DISPLAY_NAME, ContactsContract.Data.DATA1)
            contentResolver.query(row, columns, null, null, null)?.use { c ->
                if (c.moveToFirst()) picked = mapOf("name" to c.getString(0), "value" to c.getString(1))
            }
        } catch (e: Exception) {
            // Nothing picked: the form stays as it was.
        }
        result.success(picked)
    }

    private companion object {
        const val PICK_CONTACT = 4701
    }
}
