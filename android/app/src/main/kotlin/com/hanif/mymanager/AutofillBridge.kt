package com.hanif.mymanager

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.autofill.AutofillManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Settings স্ক্রিনের জন্য অটোফিলের আসল অবস্থা:
 *  - Android-এ বাছাই করা সার্ভিসটা আমাদের FilteredAutofillService কিনা
 *  - Chrome তৃতীয়-পক্ষ অটোফিল মোডে আছে কিনা ("Autofill using another service")
 * Chrome 137+ থেকে compatibility mode নেই, তাই Chrome-এর এই টগল বন্ধ থাকলে
 * Chrome নিজের Google সাজেশন দেখায়, আমাদের সার্ভিস ডাকই পায় না।
 */
object AutofillBridge {
    private const val CHANNEL = "com.hanif.mymanager/autofill_status"

    fun register(engine: FlutterEngine, activity: Activity) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(status(activity))
                    "openChromeSettings" -> result.success(openChromeSettings(activity))
                    "openAndroidSettings" -> result.success(openAndroidSettings(activity))
                    else -> result.notImplemented()
                }
            }
    }

    private fun status(ctx: Context): Map<String, Any?> {
        val am = ctx.getSystemService(AutofillManager::class.java)
        val component: ComponentName? = try {
            am?.autofillServiceComponentName
        } catch (_: Throwable) { null }
        val ours = ComponentName(ctx, FilteredAutofillService::class.java)
        return mapOf(
            "isOurs" to (component == ours),
            "component" to component?.flattenToShortString(),
            "chromeThirdParty" to chromeThirdPartyState(ctx),
        )
    }

    /** 1 = Chrome তৃতীয়-পক্ষ মোড চালু, 0 = বন্ধ, null = জানা যায়নি। */
    private fun chromeThirdPartyState(ctx: Context): Int? {
        val packages = listOf(
            "com.android.chrome", "com.chrome.beta", "com.chrome.dev", "com.chrome.canary"
        )
        for (pkg in packages) {
            try {
                val uri = Uri.Builder()
                    .scheme("content")
                    .authority("$pkg.AutofillThirdPartyModeContentProvider")
                    .path("autofill_third_party_mode")
                    .build()
                ctx.contentResolver.query(
                    uri, arrayOf("autofill_third_party_state"), null, null, null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex("autofill_third_party_state")
                        if (idx != -1) return cursor.getInt(idx)
                    }
                }
            } catch (_: Throwable) {
                // এই চ্যানেল নেই/পুরনো — পরেরটা দেখো
            }
        }
        return null
    }

    private fun openChromeSettings(activity: Activity): Boolean {
        val specific = Intent(Intent.ACTION_APPLICATION_PREFERENCES).apply {
            addCategory(Intent.CATEGORY_DEFAULT)
            addCategory(Intent.CATEGORY_APP_BROWSER)
            addCategory(Intent.CATEGORY_PREFERENCE)
            setPackage("com.android.chrome")
        }
        return try {
            activity.startActivity(specific)
            true
        } catch (_: Throwable) {
            try {
                val chooser = Intent.createChooser(
                    Intent(Intent.ACTION_APPLICATION_PREFERENCES).apply {
                        addCategory(Intent.CATEGORY_DEFAULT)
                        addCategory(Intent.CATEGORY_APP_BROWSER)
                        addCategory(Intent.CATEGORY_PREFERENCE)
                    },
                    "Chrome বাছুন"
                )
                activity.startActivity(chooser)
                true
            } catch (_: Throwable) { false }
        }
    }

    private fun openAndroidSettings(activity: Activity): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE).apply {
                data = Uri.parse("package:${activity.packageName}")
            }
            activity.startActivity(intent)
            true
        } catch (_: Throwable) { false }
    }
}
