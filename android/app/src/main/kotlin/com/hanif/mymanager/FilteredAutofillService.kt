package com.hanif.mymanager

import android.app.PendingIntent
import android.app.assist.AssistStructure
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.FillResponse
import android.view.autofill.AutofillId
import android.widget.RemoteViews
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.SaveCallback
import android.service.autofill.SaveRequest
import android.text.InputType
import android.util.Log
import org.json.JSONArray
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * flutter_autofill_service-এর আসল সার্ভিসের সামনে বসা "ছাঁকনি"।
 *
 * সমস্যা: প্লাগইনের সার্ভিস যেকোনো অ্যাপের যেকোনো টেক্সটবক্সে "My Manager" চিপ দেখায়।
 * এই সার্ভিস আগে দেখে নেয়:
 *   ১. স্ক্রিনে পাসওয়ার্ড ফিল্ড আছে (= লগইন ফর্ম)? থাকলে প্রহরী কিছু আটকায় না — নতুন
 *      লগইন "সেভ করো" প্রস্তাবও এই পথেই আসে।
 *   ২. না থাকলে (সাধারণ টেক্সটবক্স): ফোকাস করা ঘরটা ইউজারনেম/ইমেইল ধরনের এবং এই অ্যাপ/সাইটের
 *      জন্য ভল্টে লগইন সেভ করা আছে — তবেই প্লাগইনকে ডাকে। নইলে কোনো চিপই দেখায় না।
 * ভল্টের পাসওয়ার্ড এখানে আসে না: Dart শুধু সাইট/টাইটেলের তালিকা (af_index) রেখে যায়।
 *
 * নিরাপত্তা: কোনো ধাপে সমস্যা হলে ক্র্যাশ করে না — চুপচাপ "কোনো সাজেশন নেই" বলে।
 * সেটিংসের "শুধু সেভ করা সাইটে" বন্ধ থাকলে (af_only_saved=false) কিছুই আটকায় না।
 */
class FilteredAutofillService : AutofillService() {
    private var delegate: AutofillService? = null

    override fun onCreate() {
        super.onCreate()
        try {
            val knownPlugin = "com.keevault.flutter_autofill_service.FlutterAutofillService"
            val probe = Intent(SERVICE_INTERFACE).setPackage(packageName)
            val target = knownPlugin.takeIf {
                runCatching { Class.forName(it, false, classLoader) }.isSuccess
            } ?: packageManager.queryIntentServices(probe, 0)
                .map { it.serviceInfo.name }
                .firstOrNull { it != FilteredAutofillService::class.java.name }
            if (target == null) {
                Log.w(TAG, "plugin autofill service not found")
                return
            }
            val d = Class.forName(target).getDeclaredConstructor().newInstance() as AutofillService
            ContextWrapper::class.java.getDeclaredMethod("attachBaseContext", Context::class.java)
                .apply { isAccessible = true }
                .invoke(d, this)
            d.onCreate()
            delegate = d
        } catch (e: Throwable) {
            Log.e(TAG, "delegate setup failed", e)
            delegate = null
        }
    }

    override fun onConnected() {
        try { delegate?.onConnected() } catch (e: Throwable) { Log.e(TAG, "onConnected", e) }
    }

    override fun onDisconnected() {
        try { delegate?.onDisconnected() } catch (e: Throwable) { Log.e(TAG, "onDisconnected", e) }
    }

    override fun onDestroy() {
        try { delegate?.onDestroy() } catch (e: Throwable) { Log.e(TAG, "onDestroy", e) }
        super.onDestroy()
    }

    override fun onFillRequest(request: FillRequest, signal: CancellationSignal, callback: FillCallback) {
        // চাকরির আবেদন ফর্ম (পাসওয়ার্ড ঘর নেই, প্রোফাইলের ঘর আছে) হলে
        // লগইন-প্লাগইনের বদলে আবেদন প্রোফাইলের Dataset দাও।
        try {
            val profileResponse = profileFillResponse(request)
            if (profileResponse != null) { callback.onSuccess(profileResponse); return }
        } catch (e: Throwable) { Log.e(TAG, "profile fill failed", e) }
        val d = delegate
        if (d == null) { callback.onSuccess(null); return }
        val allow = try { shouldHandle(request) } catch (e: Throwable) { Log.e(TAG, "filter failed", e); true }
        if (!allow) { callback.onSuccess(null); return }
        try {
            d.onFillRequest(request, signal, callback)
        } catch (e: Throwable) {
            Log.e(TAG, "delegate fill failed", e)
            callback.onSuccess(null)
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        val d = delegate
        if (d == null) { callback.onSuccess(); return }
        try {
            d.onSaveRequest(request, callback)
        } catch (e: Throwable) {
            Log.e(TAG, "delegate save failed", e)
            callback.onSuccess()
        }
    }

    // ───────────── ছাঁকনির যুক্তি ─────────────

    private class Scan {
        var hasPassword = false
        var focusedLoginLike = false
        var domains = mutableSetOf<String>()
    }


    // ───────────── চাকরির আবেদন ফর্ম (আবেদন প্রোফাইল) ─────────────

    private class ProfileField(val id: AutofillId, val key: String, val isDate: Boolean, val options: List<String>, val type: Int, val nodeIndex: Int, val tag: String)

    private fun saveDiag(text: String) {
        try {
            val time = SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())
            getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
                .edit().putString("flutter.af_last_fill", "সময় $time — $text").apply()
        } catch (e: Throwable) { Log.e(TAG, "diag save failed", e) }
    }

    private fun profileFillResponse(request: FillRequest): FillResponse? {
        val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        if (!prefs.getBoolean("flutter.af_job_profile", true)) {
            Log.i(TAG, "profile: toggle off")
            return null
        }
        val keysJson = prefs.getString("flutter.af_profile_keys", null)
        if (keysJson == null) {
            Log.i(TAG, "profile: no published profile keys")
            return null
        }
        val available = mutableSetOf<String>()
        val arr = JSONArray(keysJson)
        for (i in 0 until arr.length()) arr.optString(i).takeIf { it.isNotBlank() }?.let { available.add(it) }
        if (available.isEmpty()) {
            Log.i(TAG, "profile: profile keys empty")
            return null
        }

        val structure = request.fillContexts.last().structure
        val scan = Scan()
        val fields = mutableListOf<ProfileField>()
        val state = ProfileScanState()
        for (i in 0 until structure.windowNodeCount) {
            walkProfile(structure.getWindowNodeAt(i).rootViewNode, scan, fields, available, state)
        }
        val distinct = fields.map { it.key }.distinct()
        val isTeletalk = scan.domains.any { it.contains("teletalk.com.bd") }
        Log.i(TAG, "profile: domains=${scan.domains} fields=${fields.size} distinct=${distinct.size} keys=$distinct hasPassword=${scan.hasPassword} teletalk=$isTeletalk")
        if (scan.hasPassword) return null // লগইন ফর্ম — পুরনো পথ
        if (distinct.size < 2 && !(isTeletalk && distinct.isNotEmpty())) return null

        val ids = ArrayList(fields.map { it.id })
        val keys = ArrayList(fields.map { it.key })
        val dates = BooleanArray(fields.size) { fields[it].isDate }
        val types = IntArray(fields.size) { fields[it].type }
        val options = ArrayList(fields.map { it.options.joinToString("\u0001") })
        val tags = ArrayList(fields.map { it.tag })
        val nodeIndices = IntArray(fields.size) { fields[it].nodeIndex }
        Log.i(TAG, "profile: fieldTypes=${fields.map { "${it.key}:${it.type}:${it.tag}:${it.options.size}" }}")
        saveDiag("সাজেশন তৈরি (ঘর ${fields.size}, আলাদা ${distinct.size})")
        val intent = Intent(this, AutofillActivity::class.java).apply {
            putParcelableArrayListExtra(EXTRA_PROFILE_IDS, ids)
            putStringArrayListExtra(EXTRA_PROFILE_KEYS, keys)
            putExtra(EXTRA_PROFILE_DATES, dates)
            putExtra(EXTRA_PROFILE_TYPES, types)
            putStringArrayListExtra(EXTRA_PROFILE_OPTIONS, options)
            putStringArrayListExtra(EXTRA_PROFILE_TAGS, tags)
            putExtra(EXTRA_PROFILE_NODE_INDEX, nodeIndices)
        }
        // FLAG_MUTABLE আবশ্যক: সিস্টেম authentication-এর fill-in extras
        // (auth id/assist structure) এই PendingIntent-এ যোগ করে; immutable
        // হলে সেই extras পড়ে না, ফলে প্রিভিউ খুললেও ফলাফল autofill
        // ফ্রেমওয়ার্কে পৌঁছায় না — একটা ঘরও পূরণ হয় না। প্রতি রিকোয়েস্টে
        // আলাদা requestCode, যাতে পরের রিকোয়েস্ট আগের extras বদলে না দেয়।
        val pending = PendingIntent.getActivity(
            this, (System.nanoTime() and 0x7fffffff).toInt(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
            setTextViewText(android.R.id.text1, "আবেদন প্রোফাইল দিয়ে পূরণ")
        }
        val dataset = Dataset.Builder(presentation).apply {
            for (f in fields) setValue(f.id, null)
            setAuthentication(pending.intentSender)
            if (Build.VERSION.SDK_INT >= 30) {
                try {
                    val inlineSpecs = request.inlineSuggestionsRequest?.inlinePresentationSpecs
                    val spec = inlineSpecs?.firstOrNull()
                    if (spec != null) {
                        val ui = androidx.autofill.inline.v1.InlineSuggestionUi.newContentBuilder(pending)
                            .setTitle("আবেদন প্রোফাইল দিয়ে পূরণ")
                            .build()
                        setInlinePresentation(
                            android.service.autofill.InlinePresentation(ui.slice, spec, false))
                    }
                } catch (e: Throwable) { Log.e(TAG, "inline presentation failed", e) }
            }
        }.build()
        return FillResponse.Builder().addDataset(dataset).build()
    }

    private class ProfileScanState {
        var lastLabel: String = ""
        // সাম্প্রতিক কয়েকটি লেবেল — "If Applicable" লেখা দুই লেবেলে
        // ভাগ থাকলে বা checkbox-এর পাশের লেবেলে থাকলে চেনার জন্য।
        val recentLabels = mutableListOf<String>()
        var sectionPermanent: Boolean = false
        var eduContext: String? = null
        var nodeCounter: Int = 0
        var applicableCount: Int = 0
    }

    private fun updateProfileContext(text: String, state: ProfileScanState) {
        val t = text.lowercase()
        when {
            t.contains("permanent address") || t.contains("স্থায়ী ঠিকানা") || t.contains("স্থায়ী ঠিকানা") ->
                state.sectionPermanent = true
            t.contains("present address") || t.contains("বর্তমান ঠিকানা") ->
                state.sectionPermanent = false
        }
        when {
            t.contains("masters") || t.contains("মাস্টার্স") -> state.eduContext = "masters"
            t.contains("graduation") || t.contains("স্নাতক") -> state.eduContext = "grad"
            t.contains("hsc") || t.contains("higher secondary") -> state.eduContext = "hsc"
            t.contains("ssc") || t.contains("secondary") -> state.eduContext = "ssc"
            t.contains("job experience") || t.contains("other qualification") ||
                t.contains("verification") -> state.eduContext = null
        }
        // Other Qualifications-এর প্রশ্নের মতো লম্বা লেবেলও রাখা হয়; নইলে
        // পরের select ঘরটা আগের ছোট লেবেল দিয়ে ভুল চেনা হয়।
        val normalized = text.replace(Regex("\\s+"), " ").trim()
        if (normalized.length in 2..240) {
            state.lastLabel = normalized
            state.recentLabels.add(normalized)
            while (state.recentLabels.size > 4) state.recentLabels.removeAt(0)
        }
    }

    private fun walkProfile(node: AssistStructure.ViewNode, scan: Scan,
                            out: MutableList<ProfileField>, available: Set<String>,
                            state: ProfileScanState) {
        if (classify(node) == Kind.PASSWORD) scan.hasPassword = true
        node.webDomain?.takeIf { it.isNotBlank() }?.let { scan.domains.add(it) }
        val nodeText = node.text?.toString()?.trim().orEmpty()
        val descText = node.contentDescription?.toString()?.trim().orEmpty()
        val baseTag = node.htmlInfo?.tag?.lowercase().orEmpty()
        val typeAttr = node.htmlInfo?.attributes?.firstOrNull { it.first?.lowercase() == "type" }?.second?.lowercase().orEmpty()
        val tag = if (typeAttr.isNotBlank()) "$baseTag:$typeAttr" else baseTag
        val labelText = nodeText.ifBlank { descText }
        // Chrome অনেক text node-এও AutofillId দেয় (type NONE থাকে)। শুধু
        // id-null দেখলে "[National ID Number]"/"[Spouse Name]"-এর মতো
        // bracket লেবেল context-এ ওঠে না, তাই type NONE-ই লেবেলের শর্ত।
        val isLabelNode = labelText.isNotBlank() &&
            node.autofillType == android.view.View.AUTOFILL_TYPE_NONE &&
            tag !in setOf("input", "select", "textarea", "button", "option")
        if (isLabelNode) updateProfileContext(labelText, state)
        val id = node.autofillId
        if (id != null && node.autofillType != android.view.View.AUTOFILL_TYPE_NONE) {
            val nodeIndex = state.nodeCounter++
            var key = profileKey(node, state)
            if (key == "presentDistrict" && key !in available && "district" in available) key = "district"
            if (key == "permanentDistrict" && key !in available && "district" in available) key = "district"
            // Disabled/অদৃশ্য dynamic ঘরও রাখা হয়: NID নম্বর/Spouse/GPA
            // স্কোরের মতো ঘর parent (Yes/Married/GPA) বাছার আগে লুকানো
            // থাকে, কিন্তু snapshot-এ থাকে। focusable/visible দেখে বাদ
            // দেওয়া হয় না — parent মান একই dataset-এ গেলে ঘর খুলে
            // মানটা ধরে রাখে।
            if (key != null && (key in available || key.startsWith("otherQual")) && out.none { it.id == id }) {
                val opts = node.autofillOptions?.map { it.toString() } ?: emptyList()
                out.add(ProfileField(id, key, isDateField(node), opts, node.autofillType, nodeIndex, tag))
            }
        }
        for (i in 0 until node.childCount) walkProfile(node.getChildAt(i), scan, out, available, state)
    }

    private fun isDateField(n: AssistStructure.ViewNode): Boolean {
        val cls = n.inputType and InputType.TYPE_MASK_CLASS
        if (cls == InputType.TYPE_CLASS_DATETIME) return true
        n.htmlInfo?.attributes?.forEach { p ->
            if ((p.first?.lowercase() == "type") && (p.second?.lowercase() == "date")) return true
        }
        return false
    }

    /** ঘরের hint/id/html নাম দেখে প্রোফাইলের কোন তথ্য বসবে তা বোঝে। */
    private fun profileKey(n: AssistStructure.ViewNode, state: ProfileScanState): String? {
        val sb = StringBuilder()
        n.autofillHints?.forEach { sb.append(it).append(' ') }
        n.htmlInfo?.attributes?.forEach { p ->
            // Attribute-এর নাম (name=, id=) নয়, মানটাই দরকার — নইলে সব ঘরেই
            // "name" শব্দটা মিলে গিয়ে ভুল চেনা হয়।
            sb.append(p.second ?: "").append(' ')
        }
        sb.append(n.idEntry ?: "").append(' ')
        sb.append(n.hint ?: "").append(' ')
        sb.append(n.contentDescription ?: "").append(' ')
        // Checkbox-এর নিজের text-এই অনেক সময় "If Applicable" থাকে।
        if (n.autofillType == android.view.View.AUTOFILL_TYPE_TOGGLE) {
            sb.append(n.text ?: "").append(' ')
        }
        sb.append(state.lastLabel).append(' ')
        val h = sb.toString().lowercase()
        if (h.isBlank()) return null

        fun has(vararg words: String) = words.any { h.contains(it) }
        val isListField = n.autofillType == android.view.View.AUTOFILL_TYPE_LIST ||
            n.htmlInfo?.tag?.lowercase() == "select" ||
            !(n.autofillOptions.isNullOrEmpty())

        if (has("username", "user_name", "password")) return null // লগইন ঘর — প্রোফাইলের নয়
        if (n.autofillType == android.view.View.AUTOFILL_TYPE_TOGGLE) {
            // "If Applicable" লেখা checkbox-এর নিজের text-এ, পাশের লেবেলে,
            // বা দুই লেবেলে ভাগ হয়ে থাকতে পারে — সাম্প্রতিক লেবেল মিলিয়ে
            // দেখা হয়। শিক্ষা context-এ (HSC/Graduation-এর পর) থাকা toggle
            // লেখা না মিললেও If Applicable ধরা হয়, তবে দুটো (Graduation ও
            // Masters) বসে গেলে পরের toggle (Job Experience) আর ধরা হয় না।
            val recentText = state.recentLabels.joinToString(" ").lowercase()
            val applicableText = "$h $recentText"
            fun aHas(vararg words: String) = words.any { applicableText.contains(it) }
            val looksApplicable = state.applicableCount < 2 && (
                aHas("if applicable", "applicable") ||
                    ((state.eduContext == "hsc" || state.eduContext == "grad") &&
                        !aHas("same as", "declaration", "agree", "job experience"))
                )
            if (looksApplicable) {
                // Teletalk-এ checkbox-টা section header-এর আগেই থাকে: Graduation
                // checkbox আসে HSC context-এ, Masters checkbox আসে Graduation
                // context-এ। Header আগে থাকলে লেবেলের শব্দই ঠিক করে দেয়।
                val key = when {
                    aHas("masters", "master") -> "mastersApplicable"
                    aHas("graduation", "bachelor", "honours", "honors") -> "gradApplicable"
                    state.eduContext == "grad" -> "mastersApplicable"
                    state.eduContext == "hsc" -> "gradApplicable"
                    state.applicableCount == 0 -> "gradApplicable"
                    state.applicableCount == 1 -> "mastersApplicable"
                    else -> null
                }
                if (key != null) state.applicableCount++
                return key
            }
        }

        // শিক্ষা (SSC/HSC/স্নাতক/মাস্টার্স) — নামের আগেই, নইলে ভুল মিল হবে
        val edu = when {
            has("masters", "master") -> "masters"
            has("hsc", "higher secondary") -> "hsc"
            has("ssc", "secondary") -> "ssc"
            has("graduation", "honours", "honors", "bachelor") -> "grad"
            state.eduContext != null -> state.eduContext
            has("degree") -> "grad"
            else -> null
        }
        if (edu != null) {
            return when {
                has("roll") -> if (edu == "ssc" || edu == "hsc") edu + "Roll" else null
                has("reg") -> if (edu == "ssc" || edu == "hsc") edu + "Reg" else null
                has("board") -> if (edu == "ssc" || edu == "hsc") edu + "Board" else null
                has("university", "inst") -> if (edu == "grad" || edu == "masters") edu + "University" else null
                has("duration") -> if (edu == "grad" || edu == "masters") edu + "Duration" else null
                has("group") -> if (edu == "ssc" || edu == "hsc") edu + "Group" else null
                has("subject", "degree") -> when (edu) {
                    "grad" -> "gradSubject"; "masters" -> "mastersSubject"
                    else -> edu + "Group"
                }
                has("gpa", "cgpa", "result", "division") -> {
                    // ড্রপডাউন হলে ফলাফলের ধরন, পাশের টেক্সট ঘর হলে GPA/CGPA মান।
                    // select চেনা tag/options দিয়েও হয়, শুধু LIST type দিয়ে নয়।
                    when (edu) {
                        "grad" -> if (isListField) "gradResultType" else "gradResult"
                        "masters" -> if (isListField) "mastersResultType" else "mastersResult"
                        else -> if (isListField) edu + "ResultType" else edu + "Gpa"
                    }
                }
                has("exam") -> edu + "Exam"
                has("year", "passing") -> edu + "Year"
                else -> null
            }
        }
        val permanent = has("permanent", "স্থায়ী", "স্থায়ী") ||
            (state.sectionPermanent && !has("present", "current", "mailing"))
        return when {
            has("father", "পিতা") -> if (has("bangla", "বাংলা")) "fatherBn" else "fatherEn"
            has("mother", "মাতা") -> if (has("bangla", "বাংলা")) "motherBn" else "motherEn"
            has("birth reg", "birthreg", "জন্মনিবন্ধন") -> if (isListField) "birthRegHas" else "birthReg"
            has("nid", "national id", "nationalid", "জাতীয় পরিচয়") -> if (isListField) "nidHas" else "nid"
            has("date of birth", "dob", "birth", "জন্ম") -> "dob"
            has("mobile", "phone", "contact no", "মোবাইল") -> "mobile"
            // Other Qualifications-এর computer-skills প্রশ্নে "email" শব্দও থাকে;
            // email ঘরের আগে না দেখলে ওই select-টা email হয়ে বাদ পড়ে।
            has("typing speed") -> "otherQual1"
            has("computer", "word processing", "fax", "proficiency",
                "skills and experience", "operating") -> "otherQual2"
            has("email", "e-mail", "ইমেইল") -> "email"
            has("care of", "careof", "প্রযত্নে") -> if (permanent) "permanentCareOf" else "presentCareOf"
            has("post office", "postoffice", "ডাকঘর") -> if (permanent) "permanentPostOffice" else "presentPostOffice"
            has("post code", "postcode", "postal code", "পোস্ট কোড") -> if (permanent) "permanentPostCode" else "presentPostCode"
            has("upazila", "thana", "উপজেলা", "থানা") -> if (permanent) "permanentUpazila" else "presentUpazila"
            has("village", "road", "house", "গ্রাম") -> if (permanent) "permanentVillage" else "presentVillage"
            has("district", "জেলা") -> if (permanent) "permanentDistrict" else "presentDistrict"
            permanent -> "permanentAddress"
            has("present address", "current address", "mailing address", "address", "ঠিকানা") -> "presentAddress"
            has("gender", "sex", "লিঙ্গ") -> "gender"
            has("religion", "ধর্ম") -> "religion"
            has("nationality", "জাতীয়তা") -> "nationality"
            has("quota", "কোটা") -> "quota"
            // Spouse ঘরের bracket লেবেলের সাথে Marital Status লেবেলও context-এ
            // থাকে; spouse আগে না দেখলে টেক্সট ঘরটা maritalStatus হয়ে যায়।
            // Spouse শুধু টেক্সট ঘর, Marital শুধু ড্রপডাউন — ধরন মিলিয়ে দেখা হয়
            // যাতে লুকানো Spouse ঘর আর Marital select গুলিয়ে না যায়।
            has("spouse", "husband", "wife", "স্বামী", "স্ত্রী") && !isListField -> "spouseName"
            has("marital", "বৈবাহিক") && isListField -> "maritalStatus"
            has("departmental", "বিভাগীয়") -> "departmentalStatus"
            has("passport", "পাসপোর্ট") -> if (isListField) "passportHas" else "passportNo"
            has("applicant", "candidate", "full name", "name", "নাম") -> if (has("bangla", "বাংলা")) "nameBn" else "nameEn"
            else -> {
                // লুকানো dynamic ঘরের bracket লেবেল আর ঘরের মাঝে অন্য লেবেল
                // এলে শেষ লেবেলে মেলে না; সাম্প্রতিক লেবেলগুলোতে খোঁজা হয়।
                val recentText = state.recentLabels.joinToString(" ").lowercase()
                when {
                    !isListField && (recentText.contains("spouse") ||
                        recentText.contains("husband") || recentText.contains("wife")) -> "spouseName"
                    !isListField && recentText.contains("national id number") -> "nid"
                    !isListField && recentText.contains("birth registration") -> "birthReg"
                    !isListField && recentText.contains("passport") -> "passportNo"
                    else -> null
                }
            }
        }
    }

    private fun shouldHandle(request: FillRequest): Boolean {
        val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        // Dart-এ ডিফল্ট true; বন্ধ করলে আগের মতো সবখানে।
        if (!(prefs.getBoolean("flutter.af_only_saved", true))) return true

        val structure = request.fillContexts.last().structure
        val scan = Scan()
        for (i in 0 until structure.windowNodeCount) {
            walk(structure.getWindowNodeAt(i).rootViewNode, scan)
        }
        if (scan.hasPassword) return true      // লগইন ফর্ম: সেভ-প্রস্তাবও এখান দিয়েই
        if (!scan.focusedLoginLike) return false // সাধারণ টেক্সটবক্স: চিপ নয়
        val pkg = structure.activityComponent?.packageName ?: ""
        return hasSavedMatch(prefs.getString("flutter.af_index", null), pkg, scan.domains)
    }

    private fun walk(node: AssistStructure.ViewNode, scan: Scan) {
        node.webDomain?.takeIf { it.isNotBlank() }?.let { scan.domains.add(it) }
        val kind = classify(node)
        if (kind == Kind.PASSWORD) scan.hasPassword = true
        if (node.isFocused && (kind == Kind.PASSWORD || kind == Kind.USERNAME)) scan.focusedLoginLike = true
        for (i in 0 until node.childCount) walk(node.getChildAt(i), scan)
    }

    private enum class Kind { PASSWORD, USERNAME, OTHER }

    private fun classify(n: AssistStructure.ViewNode): Kind {
        val hints = n.autofillHints?.map { it.lowercase() } ?: emptyList()
        if (hints.any { it.contains("password") }) return Kind.PASSWORD
        if (hints.any { it.contains("username") || it.contains("email") || it == "loginid" }) return Kind.USERNAME

        val it0 = n.inputType
        if ((it0 and InputType.TYPE_MASK_CLASS) == InputType.TYPE_CLASS_TEXT) {
            when (it0 and InputType.TYPE_MASK_VARIATION) {
                InputType.TYPE_TEXT_VARIATION_PASSWORD,
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
                InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD -> return Kind.PASSWORD
                InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS,
                InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS -> return Kind.USERNAME
            }
        } else if ((it0 and InputType.TYPE_MASK_CLASS) == InputType.TYPE_CLASS_NUMBER &&
            (it0 and InputType.TYPE_MASK_VARIATION) == InputType.TYPE_NUMBER_VARIATION_PASSWORD) {
            return Kind.PASSWORD
        }

        n.htmlInfo?.attributes?.forEach { p ->
            val k = p.first?.lowercase() ?: return@forEach
            val v = p.second?.lowercase() ?: return@forEach
            if (k == "type" && v == "password") return Kind.PASSWORD
            if (k == "type" && v == "email") return Kind.USERNAME
            if (k == "autocomplete" && v.contains("password")) return Kind.PASSWORD
            if (k == "autocomplete" && (v.contains("username") || v.contains("email"))) return Kind.USERNAME
        }

        val name = ((n.idEntry ?: "") + " " + (n.hint ?: "")).lowercase()
        if (name.contains("password") || name.contains("passwd") || name.contains("pwd")) return Kind.PASSWORD
        if (name.contains("username") || name.contains("user_name") || name.contains("login") || name.contains("email")) return Kind.USERNAME
        return Kind.OTHER
    }

    // ───────────── ভল্টের তালিকার সাথে মেলানো (Dart-এর _prepare-এর মতো) ─────────────

    private fun registrable(host: String): String {
        val parts = host.lowercase().split('.')
        if (parts.size <= 2) return parts.joinToString(".")
        val twoLevel = setOf("co", "com", "org", "net", "gov", "edu", "ac")
        return if (twoLevel.contains(parts[parts.size - 2]) && parts.last().length == 2)
            parts.takeLast(3).joinToString(".") else parts.takeLast(2).joinToString(".")
    }

    private fun hostOf(url: String): String {
        var u = url.lowercase().trim()
        u = u.replace(Regex("^[a-z][a-z0-9+.-]*://"), "")
        return u.split('/').first().split('?').first().split(':').first()
    }

    private fun hasSavedMatch(indexJson: String?, pkg: String, webDomains: Set<String>): Boolean {
        if (indexJson.isNullOrBlank()) return false
        val arr = JSONArray(indexJson)
        val wantedDomains = webDomains.map { registrable(it) }.toSet()
        val wantedLabels = wantedDomains.map { it.substringBefore('.') }.toSet()
        val skip = setOf("com", "org", "net", "android", "app", "apps", "mobile", "www",
            "google", "the", "lite", "main", "client", "release", "io", "co")
        val tokens = if (wantedDomains.isEmpty())
            pkg.lowercase().split('.').filter { it.length >= 4 && it !in skip }.toSet() else emptySet()

        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val url = o.optString("u").lowercase()
            val title = o.optString("t").lowercase()
            if (wantedDomains.isNotEmpty()) {
                if (url.isNotEmpty() && registrable(hostOf(url)) in wantedDomains) return true
                if (wantedLabels.any { it.length >= 4 && title.contains(it) }) return true
            } else {
                val p = pkg.lowercase()
                if (p.isNotEmpty() && (url.contains(p) || title.contains(p))) return true
                if (tokens.any { url.contains(it) || title.contains(it) }) return true
            }
        }
        return false
    }

    companion object {
        private const val TAG = "FilteredAutofill"
        const val EXTRA_PROFILE_IDS = "mm_profile_ids"
        const val EXTRA_PROFILE_KEYS = "mm_profile_keys"
        const val EXTRA_PROFILE_DATES = "mm_profile_dates"
        const val EXTRA_PROFILE_TYPES = "mm_profile_types"
        const val EXTRA_PROFILE_OPTIONS = "mm_profile_options"
        const val EXTRA_PROFILE_TAGS = "mm_profile_tags"
        const val EXTRA_PROFILE_NODE_INDEX = "mm_profile_node_index"
    }
}
