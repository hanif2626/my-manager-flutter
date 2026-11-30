package com.hanif.mymanager

import android.app.Activity
import android.content.Intent
import android.service.autofill.Dataset
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * অন্য অ্যাপের (Chrome, Facebook...) লগইন ফর্মের উপর দিয়ে খুলবে এমন আলাদা
 * Activity। উইন্ডো স্বচ্ছ (AutofillTheme + transparent background mode),
 * তাই Flutter-এর কার্ডটা নিচ থেকে উঠে আসা শিটের মতো দেখায়।
 *
 * FlutterFragmentActivity লাগে কারণ picker-এ local_auth-এর
 * ফিঙ্গারপ্রিন্ট/PIN প্রম্পট আছে।
 *
 * চাকরির ফর্মের ক্ষেত্রে FilteredAutofillService এই Activity-কে
 * authentication হিসেবে ডাকে: Dart যাচাই করে প্রোফাইলের মান পাঠালে
 * এখান থেকে Dataset বানিয়ে EXTRA_AUTHENTICATION_RESULT-এ ফেরত যায়।
 */
class AutofillActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        WindowFlags.register(flutterEngine, this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getProfileRequest" -> {
                        val keys = intent.getStringArrayListExtra(
                            FilteredAutofillService.EXTRA_PROFILE_KEYS)
                        if (keys.isNullOrEmpty()) result.success(null)
                        else result.success(mapOf("keys" to keys))
                    }
                    "completeProfileFill" -> {
                        val values = call.argument<Map<String, String>>("values") ?: emptyMap()
                        val dobMillis = call.argument<Number>("dobMillis")?.toLong()
                        completeProfileFill(values, dobMillis)
                        result.success(true)
                    }
                    "cancelProfileFill" -> {
                        setResult(Activity.RESULT_CANCELED)
                        finish()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun completeProfileFill(values: Map<String, String>, dobMillis: Long?) {
        val ids: ArrayList<AutofillId> = intent.getParcelableArrayListExtra(
            FilteredAutofillService.EXTRA_PROFILE_IDS) ?: arrayListOf()
        val keys = intent.getStringArrayListExtra(
            FilteredAutofillService.EXTRA_PROFILE_KEYS) ?: arrayListOf()
        val dates = intent.getBooleanArrayExtra(
            FilteredAutofillService.EXTRA_PROFILE_DATES) ?: BooleanArray(0)
        if (ids.isEmpty() || ids.size != keys.size) {
            setResult(Activity.RESULT_CANCELED)
            finish()
            return
        }
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
            setTextViewText(android.R.id.text1, "আবেদন প্রোফাইল")
        }
        val dataset = Dataset.Builder(presentation).apply {
            for (i in ids.indices) {
                val key = keys[i]
                val v = values[key]?.takeIf { it.isNotBlank() } ?: continue
                val isDate = i < dates.size && dates[i]
                if (isDate && key == "dob" && dobMillis != null) {
                    setValue(ids[i], AutofillValue.forDate(dobMillis))
                } else {
                    setValue(ids[i], AutofillValue.forText(v))
                }
            }
        }.build()
        val reply = Intent().putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, dataset)
        setResult(Activity.RESULT_OK, reply)
        finish()
    }

    override fun getDartEntrypointFunctionName(): String = "autofillEntryPoint"

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    companion object {
        private const val CHANNEL = "com.hanif.mymanager/profile_fill"
    }
}
