package com.hanif.mymanager

import android.app.Activity
import android.app.assist.AssistStructure
import android.content.Intent
import android.os.Build
import android.service.autofill.Dataset
import android.util.Log
import android.view.View
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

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
                        Log.i(TAG, "profile request keys=${keys?.size ?: 0}")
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

    @Suppress("DEPRECATION")
    private fun profileIds(): ArrayList<AutofillId> {
        return if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableArrayListExtra(
                FilteredAutofillService.EXTRA_PROFILE_IDS, AutofillId::class.java)
                ?: arrayListOf()
        } else {
            intent.getParcelableArrayListExtra(
                FilteredAutofillService.EXTRA_PROFILE_IDS) ?: arrayListOf()
        }
    }

    /** সিস্টেমের দেওয়া AssistStructure থেকে ঘরগুলোর AutofillId আবার বের করা।
     *  Parcel হয়ে আসা ID Chrome-এর বর্তমান structure-এর সাথে না মিললে
     *  ফিল নীরবে ব্যর্থ হয়; তাই structure-এর ID-ই অগ্রাধিকার পায়। */
    private fun assistIds(): List<AutofillId> {
        val structure = try {
            if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(
                    AutofillManager.EXTRA_ASSIST_STRUCTURE, AssistStructure::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(AutofillManager.EXTRA_ASSIST_STRUCTURE)
            }
        } catch (e: Throwable) { Log.e(TAG, "assist structure read failed", e); null }
        if (structure == null) return emptyList()
        val out = mutableListOf<AutofillId>()
        fun walk(node: AssistStructure.ViewNode) {
            val id = node.autofillId
            if (id != null && node.autofillType != View.AUTOFILL_TYPE_NONE) out.add(id)
            for (i in 0 until node.childCount) walk(node.getChildAt(i))
        }
        for (i in 0 until structure.windowNodeCount) {
            walk(structure.getWindowNodeAt(i).rootViewNode)
        }
        return out
    }

    /** অপশন মেলানোর স্বাভাবিক রূপ: ছোট হাতের, ডট ও apostrophe-এর ভিন্ন
     *  রূপ (` ' ’) বাদ, বাকি যতিচিহ্ন ফাঁকা, অতিরিক্ত ফাঁকা সংকুচিত।
     *  "S.S.C" ও "SSC", "Cox`s Bazar" ও "Cox's Bazar" এক হয়ে যায়। */
    private fun normalizeOption(s: String): String {
        val noDots = s.lowercase().replace(Regex("[.`'’‘]"), "")
        return noDots.replace(Regex("[^a-z0-9\u0980-\u09FF]+"), " ")
            .trim().replace(Regex("\\s+"), " ")
    }

    private fun saveDiag(text: String) {
        try {
            val time = SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())
            getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
                .edit().putString("flutter.af_last_fill", "সময় $time — $text").apply()
        } catch (e: Throwable) { Log.e(TAG, "diag save failed", e) }
    }

    private fun completeProfileFill(values: Map<String, String>, dobMillis: Long?) {
        val parcelIds = profileIds()
        val nodeIndices = intent.getIntArrayExtra(
            FilteredAutofillService.EXTRA_PROFILE_NODE_INDEX) ?: IntArray(0)
        val fromAssist = assistIds()
        val assistMapped: List<AutofillId> = if (nodeIndices.isNotEmpty() && fromAssist.isNotEmpty() &&
            nodeIndices.all { it in fromAssist.indices }) {
            nodeIndices.map { fromAssist[it] }
        } else emptyList()
        val keys = intent.getStringArrayListExtra(
            FilteredAutofillService.EXTRA_PROFILE_KEYS) ?: arrayListOf()
        // Parcel ID-ই মূল: এগুলোই authenticated dataset-এ ছিল। Assist থেকে
        // index ধরে বানানো ID traversal বদলালে ভুল ঘরে যেতে পারে, তাই সেটা
        // শুধু parcel না মিললে fallback এবং মিল যাচাইয়ের জন্য।
        val ids: List<AutofillId> = if (parcelIds.size == keys.size && parcelIds.isNotEmpty()) {
            parcelIds
        } else assistMapped
        val idSource = if (ids === parcelIds) "parcel" else "assist"
        val assistMatch = if (parcelIds.size == assistMapped.size) {
            parcelIds.zip(assistMapped).count { (a, b) -> a == b }
        } else 0
        val dates = intent.getBooleanArrayExtra(
            FilteredAutofillService.EXTRA_PROFILE_DATES) ?: BooleanArray(0)
        val types = intent.getIntArrayExtra(
            FilteredAutofillService.EXTRA_PROFILE_TYPES) ?: IntArray(0)
        val options = intent.getStringArrayListExtra(
            FilteredAutofillService.EXTRA_PROFILE_OPTIONS) ?: arrayListOf()
        val tags = intent.getStringArrayListExtra(
            FilteredAutofillService.EXTRA_PROFILE_TAGS) ?: arrayListOf()
        Log.i(TAG, "complete: ids=${ids.size} keys=${keys.size} values=${values.size} types=${types.size} source=$idSource assist=${fromAssist.size} parcel=${parcelIds.size} assistMatch=$assistMatch")
        if (ids.isEmpty() || ids.size != keys.size) {
            Log.i(TAG, "complete: cancel ids/keys mismatch")
            saveDiag("ব্যর্থ: ঘরের ID মেলেনি (ids=${ids.size}, keys=${keys.size}, assist=${fromAssist.size}, parcel=${parcelIds.size}, assistMatch=$assistMatch)")
            setResult(Activity.RESULT_CANCELED)
            finish()
            return
        }
        var filled = 0
        var textFilled = 0
        var listFilled = 0
        var dateFilled = 0
        var skipped = 0
        var skipNoValue = 0
        var skipNoOptions = 0
        var skipNoMatch = 0
        var skipDate = 0
        var skipOther = 0
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
            setTextViewText(android.R.id.text1, "আবেদন প্রোফাইল")
        }
        val dataset = Dataset.Builder(presentation).apply {
            for (i in ids.indices) {
                val key = keys[i]
                val v = values[key]?.takeIf { it.isNotBlank() }
                    ?: if (key.startsWith("otherQual")) "Yes" else null
                if (v == null) { setValue(ids[i], null); skipped++; skipNoValue++; continue }
                val isDate = i < dates.size && dates[i]
                val type = if (i < types.size) types[i] else View.AUTOFILL_TYPE_TEXT
                val tag = if (i < tags.size) tags[i].lowercase() else ""
                val opts = if (i < options.size && options[i].isNotEmpty())
                    options[i].split("\u0001") else emptyList()
                val isListField = type == View.AUTOFILL_TYPE_LIST || opts.isNotEmpty() || tag == "select"
                when {
                    type == View.AUTOFILL_TYPE_DATE -> {
                        if (key == "dob" && dobMillis != null) {
                            setValue(ids[i], AutofillValue.forDate(dobMillis)); filled++; dateFilled++
                        } else {
                            setValue(ids[i], null); skipped++; skipDate++; Log.i(TAG, "complete: skip date key=$key")
                        }
                    }
                    isListField -> {
                        // ড্রপডাউনে শুধু list মানই যায়; অপশন না পেলে বা মিল না হলে
                        // text বসালে Chrome পুরো dataset ফেলতে পারে, তাই ঘরটা বাদ।
                        if (opts.isEmpty()) {
                            setValue(ids[i], null); skipped++; skipNoOptions++; Log.i(TAG, "complete: skip list without options key=$key tag=$tag type=$type")
                            continue
                        }
                        val yesNo = opts.any { it.equals("Yes", true) } && opts.any { it.equals("No", true) }
                        val idx = when {
                            yesNo && key.endsWith("Has") ->
                                opts.indexOfFirst { it.equals(v, ignoreCase = true) }.takeIf { it >= 0 }
                            yesNo && (key == "nid" || key == "birthReg" || key == "passportNo") ->
                                opts.indexOfFirst { it.equals("Yes", true) }.takeIf { it >= 0 }
                            key.endsWith("Gpa") ->
                                opts.indexOfFirst { it.contains("GPA(out of 5)", true) }.takeIf { it >= 0 }
                                    ?: opts.indexOfFirst { it.contains("GPA", true) }.takeIf { it >= 0 }
                            key.endsWith("Result") && v.toDoubleOrNull() != null ->
                                opts.indexOfFirst { it.contains("CGPA(out of 4)", true) }.takeIf { it >= 0 }
                                    ?: opts.indexOfFirst { it.contains("CGPA", true) }.takeIf { it >= 0 }
                            else -> opts.indexOfFirst { it.equals(v, ignoreCase = true) }
                                .takeIf { it >= 0 }
                                ?: opts.indexOfFirst {
                                    normalizeOption(it) == normalizeOption(v)
                                }.takeIf { it >= 0 }
                                ?: opts.indexOfFirst {
                                    it.contains(v, ignoreCase = true) || v.contains(it, ignoreCase = true)
                                }.takeIf { it >= 0 }
                        }
                        if (idx != null && idx in opts.indices) {
                            setValue(ids[i], AutofillValue.forList(idx)); filled++; listFilled++
                        } else {
                            setValue(ids[i], null); skipped++; skipNoMatch++; Log.i(TAG, "complete: skip list no match key=$key")
                        }
                    }
                    type == View.AUTOFILL_TYPE_TOGGLE -> {
                        if ((key == "gradApplicable" || key == "mastersApplicable") &&
                            v.equals("Yes", ignoreCase = true)) {
                            setValue(ids[i], AutofillValue.forToggle(true)); filled++
                        } else {
                            setValue(ids[i], null); skipped++; skipOther++; Log.i(TAG, "complete: skip toggle key=$key")
                        }
                    }
                    type == View.AUTOFILL_TYPE_TEXT -> {
                        // Chrome-এর date ঘর TEXT হিসেবে আসে এবং শুধু
                        // yyyy-MM-dd নেয়। dobMillis থাকলে সবসময় সেই রূপই
                        // পাঠাও — dd/mm/yyyy গেলে নীরবে বাদ পড়ে। isDate
                        // flag/html type থাকুক বা না থাকুক, ISO রূপই নিরাপদ।
                        val textValue = if (key == "dob" && dobMillis != null) {
                            Log.i(TAG, "complete: dob as yyyy-MM-dd text isDate=$isDate tag=$tag")
                            SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(dobMillis))
                        } else v
                        setValue(ids[i], AutofillValue.forText(textValue)); filled++; textFilled++
                    }
                    else -> {
                        setValue(ids[i], null); skipped++; skipOther++; Log.i(TAG, "complete: skip unknown type key=$key type=$type tag=$tag")
                    }
                }
            }
        }.build()
        Log.i(TAG, "complete: filled=$filled text=$textFilled list=$listFilled date=$dateFilled skipped=$skipped")
        saveDiag("শেষ চেষ্টা: ${filled}টি ঘরে মান পাঠানো হয়েছে (text $textFilled, list $listFilled, date $dateFilled, বাদ $skipped [অপশন নেই $skipNoOptions, মিল নেই $skipNoMatch, তারিখ $skipDate, মান নেই $skipNoValue, অন্য $skipOther], মোট ঘর ${ids.size}, মান ${values.size}, ID $idSource, assistMatch $assistMatch)")
        if (filled == 0) {
            setResult(Activity.RESULT_CANCELED)
            finish()
            return
        }
        val reply = Intent().putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, dataset)
        setResult(Activity.RESULT_OK, reply)
        finish()
    }

    override fun getDartEntrypointFunctionName(): String = "autofillEntryPoint"

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    companion object {
        private const val CHANNEL = "com.hanif.mymanager/profile_fill"
        private const val TAG = "FilteredAutofill"
    }
}
