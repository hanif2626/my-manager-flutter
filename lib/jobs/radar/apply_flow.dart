import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../reminder/models/reminder.dart' show bn;
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/applicant_profile.dart';
import '../../services/settings_service.dart';
import '../../services/vault_service.dart';
import '../../widgets/app_theme.dart';
import '../services/app_launcher.dart';
import 'engine/bn_util.dart' show fmtDateBn;
import 'radar_models.dart';
import 'radar_pdf_viewer.dart';

/// "আবেদন করো" — খোলার আগে সাইটের ঠিকানা (অফিসিয়াল কি না) ও শেষ তারিখ দেখায়, মেয়াদ-শেষে আটকায়।
/// আবেদন করা হয়েছে কি না কার্ডের Applied / Not Applied টগলেই মনে থাকে — কোনো পপআপ নয়।
class ApplyFlow {
  static const _kPending = 'radar_pending_apply';

  /// আবেদনের ঠিকানা: স্পষ্ট ঠিকানা থাকলে সেটা, নইলে "আবেদন পদ্ধতি"র লেখা থেকে প্রথম লিংক।
  static String bestUrl(RadarItem it) {
    if (it.applyUrl.trim().startsWith('http')) return it.applyUrl.trim();
    final m = RegExp(r'https?://[^\s,;)<>"]+').firstMatch(it.method);
    return m?.group(0) ?? '';
  }

  static String host(String url) => Uri.tryParse(url)?.host ?? '';

  /// ডিফল্ট আবেদন প্রোফাইলে Teletalk-এর জন্য বাকি ঘরের নাম (মান নয়)।
  /// প্রোফাইলই না থাকলে null।
  static Future<List<String>?> _missingProfileLabels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final all = await VaultService.getAll();
      final entries = all.where((e) => e.type == 'profile').toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (entries.isEmpty) return null;
      final defaultId = prefs.getString('af_default_profile_id');
      final entry = entries.where((e) => e.id == defaultId).firstOrNull ?? entries.first;
      return ApplicantProfile.decode(entry.secret).missingTeletalkLabels();
    } catch (_) {
      return null;
    }
  }

  /// সাইটের ধরন চিনিয়ে দেয় — ভুয়া/অচেনা সাইটে তথ্য দিয়ে ফেলা ঠেকাতে।
  static ({String label, Color color, bool official}) siteInfo(String url) {
    final h = host(url).toLowerCase();
    if (h == 'teletalk.com.bd' || h.endsWith('.teletalk.com.bd')) {
      return (label: '✅ Teletalk-এর অফিসিয়াল ঠিকানা', color: AppTheme.green, official: true);
    }
    if (h.endsWith('.gov.bd')) {
      return (label: '🏛️ সরকারি (gov.bd) ঠিকানা', color: AppTheme.green, official: true);
    }
    return (label: '⚠️ অচেনা সাইট — ঠিকানা বিজ্ঞপ্তির সাথে মিলিয়ে নাও', color: AppTheme.yellow, official: false);
  }

  // ── সরাসরি আবেদন-ফর্মের লিংক ──
  //
  // Teletalk-এর প্রতিটা প্রতিষ্ঠানের সাইট প্রথমে একটা "মাঝের পাতা" দেখায় (বিজ্ঞপ্তি ডাউনলোড + "Application Form
  // (Click here to Apply Online)" লিংক); আসল আবেদন শুরু হয় তার পরের পাতায়। সেই পাতার লিংক খুঁজে সরাসরি সেখানে নিয়ে যাই।
  // নিরাপত্তা: পাওয়া লিংক Teletalk/gov.bd বা একই সাইটের না হলে নিই না; আর না পেলে মাঝের পাতাই খুলি।

  static final Map<String, ({String? apply, String? ad})> _directCache = {};

  static Future<({String? apply, String? ad})> resolveDirect(String landing, {RadarItem? item}) async {
    final cacheKey = '$landing|${item?.url ?? ''}';
    final hit = _directCache[cacheKey];
    if (hit != null) return hit;
    final r = await _resolve(landing, item: item);
    if (r.apply != null || r.ad != null) _directCache[cacheKey] = r;
    return r;
  }

  static bool _trusted(Uri link, Uri base) {
    final h = link.host.toLowerCase();
    if (h == base.host.toLowerCase()) return true;
    return h == 'teletalk.com.bd' || h.endsWith('.teletalk.com.bd') || h.endsWith('.gov.bd');
  }

  static Future<({String? apply, String? ad})> _resolve(String landing, {RadarItem? item}) async {
    final u = Uri.tryParse(landing);
    if (u == null || u.host.isEmpty) return (apply: null, ad: null);
    // http সাইট আগে https-এ চেষ্টা (অ্যান্ড্রয়েড সাধারণ http অনুরোধ আটকায়), না হলে যেমন আছে
    final tries = <Uri>[if (u.scheme == 'http') u.replace(scheme: 'https'), u];
    for (final t in tries) {
      try {
        final res = await http.get(t, headers: {
          'user-agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
          'accept': 'text/html,*/*',
          'accept-language': 'en,bn;q=0.8',
        }).timeout(const Duration(seconds: 7));
        if (res.statusCode != 200) continue;
        final html = utf8.decode(res.bodyBytes, allowMalformed: true);
        final parsed = _parseLinks(html, t, item: item);
        final chain = await _teletalkChain(t, item);
        return (apply: chain ?? parsed.apply, ad: parsed.ad);
      } catch (_) {}
    }
    return (apply: null, ad: null);
  }

  // ── Teletalk ধাপ-শৃঙ্খল: index → circulars → posts → premium ──
  // আসল ফর্মের (application.php) লিংকে session-এর টোকেন থাকে, সরাসরি খুললে
  // "Session Expired" আসে। তাই সবচেয়ে গভীর স্থায়ী ধাপ premium পেজ পর্যন্ত
  // যাই — সেখানে "No → Next" চাপলেই ফর্ম। বিজ্ঞপ্তি নং ও পদের নাম মিলিয়ে বাছি।

  static String _cookieHeader(Map<String, String> headers, String existing) {
    final raw = headers['set-cookie'] ?? '';
    final pairs = <String, String>{};
    for (final part in existing.split(';')) {
      final p = part.trim();
      final i = p.indexOf('=');
      if (i > 0) pairs[p.substring(0, i)] = p.substring(i + 1);
    }
    for (final m in RegExp(r'([A-Za-z0-9_\-]+)=([^;,]+)').allMatches(raw)) {
      final name = m.group(1)!;
      if (name.toLowerCase() == 'expires' || name.toLowerCase() == 'path') continue;
      pairs[name] = m.group(2)!;
    }
    return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static Future<({String? html, String cookies})> _getHtmlSession(Uri u, String cookies) async {
    final tries = <Uri>[if (u.scheme == 'http') u.replace(scheme: 'https'), u];
    for (final t in tries) {
      try {
        final res = await http.get(t, headers: {
          'user-agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
          'accept': 'text/html,*/*',
          'accept-language': 'en,bn;q=0.8',
          if (cookies.isNotEmpty) 'cookie': cookies,
        }).timeout(const Duration(seconds: 7));
        if (res.statusCode == 200) {
          return (
            html: utf8.decode(res.bodyBytes, allowMalformed: true),
            cookies: _cookieHeader(res.headers, cookies),
          );
        }
      } catch (_) {}
    }
    return (html: null, cookies: cookies);
  }

  /// radio ইনপুটগুলো: (value, পাশের লেখা)।
  static List<({String value, String label})> _radios(String html) {
    final re = RegExp(r'<input\b[^>]*>', caseSensitive: false);
    final out = <({String value, String label})>[];
    for (final m in re.allMatches(html)) {
      final tag = m.group(0)!;
      if (!tag.toLowerCase().contains('radio')) continue;
      final vm = RegExp(r'value\s*=\s*"([^"]*)"', caseSensitive: false).firstMatch(tag);
      final value = vm?.group(1) ?? '';
      if (value.isEmpty) continue;
      final end = (m.end + 300).clamp(0, html.length);
      final label = html.substring(m.end, end)
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim()
          .toLowerCase();
      out.add((value: value, label: label));
    }
    return out;
  }

  static String? _pickRadio(List<({String value, String label})> radios, List<String> wanted) {
    if (radios.isEmpty) return null;
    if (radios.length == 1) return radios.first.value;
    for (final w in wanted) {
      final wl = w.toLowerCase().trim();
      if (wl.length < 4) continue;
      for (final r in radios) {
        if (r.label.contains(wl)) return r.value;
      }
    }
    var bestScore = 0;
    String? best;
    for (final r in radios) {
      var score = 0;
      for (final w in wanted) {
        for (final word in w.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))) {
          if (word.length >= 4 && r.label.contains(word)) score++;
        }
      }
      if (score > bestScore) { bestScore = score; best = r.value; }
    }
    return bestScore > 0 ? best : null;
  }

  static Future<String?> _teletalkChain(Uri base, RadarItem? item) async {
    if (!base.host.toLowerCase().endsWith('teletalk.com.bd')) return null;
    try {
      // ধাপ ১: circulars পেজ (session cookie ধরে রাখতে হয়, নইলে posts পেজ ফাঁকা আসে)
      final circularsUri = base.resolve('circulars.php');
      final circ = await _getHtmlSession(circularsUri, '');
      final circHtml = circ.html;
      if (circHtml == null) return null;
      final circId = _pickRadio(_radios(circHtml), [
        if (item != null && item.adNo.isNotEmpty) item.adNo,
        if (item != null) item.org,
        if (item != null) item.title,
      ]);
      if (circId == null) return circularsUri.toString();
      final postsUri = base.resolve('posts.php?circular_id=${Uri.encodeQueryComponent(circId)}&submitCircular=');
      // ধাপ ২: পদের পেজ — একই session cookie দিয়ে
      final posts = await _getHtmlSession(postsUri, circ.cookies);
      final postsHtml = posts.html;
      if (postsHtml == null) return circularsUri.toString();
      final postCode = _pickRadio(_radios(postsHtml), [
        if (item != null) ...item.posts.map((p) => p.title),
        if (item != null) item.title,
      ]);
      // পদ বাছা না গেলে ফাঁকা posts পেজ নয় — circulars পেজে ফেরত, সেখান থেকে হাতে বাছা যাবে
      if (postCode == null) return circularsUri.toString();
      // ধাপ ৩: premium পেজ — এখান থেকে এক চাপেই ফর্ম
      return base.resolve('premium.php?post_code=${Uri.encodeQueryComponent(postCode)}&submitPost=').toString();
    } catch (_) {
      return null;
    }
  }

  static ({String? apply, String? ad}) _parseLinks(String html, Uri base, {RadarItem? item}) {
    final anchors = RegExp(r'''<a\b[^>]*?href\s*=\s*["']([^"']*)["'][^>]*>(.*?)</a>''', caseSensitive: false, dotAll: true);
    final applyRe = RegExp(r'application\s*form|apply\s*online|apply\s*now', caseSensitive: false);
    final adRe = RegExp(r'advertisement|download\s*circular', caseSensitive: false);
    String? ad;
    // আবেদন ফর্মের প্রার্থী লিংক: application.php ধাঁচের ঠিকানা বা "Apply" লেখা লিংক।
    // একাধিক পদ থাকলে প্রতিটির আলাদা লিংক থাকে — সার্কুলারের পদের নামের সাথে
    // মিলিয়ে সঠিকটাই বাছি; মিল না পেলে মাঝের পাতাই খুলি (ভুল পদে যাওয়া নয়)।
    final candidates = <({String url, String context})>[];
    for (final m in anchors.allMatches(html)) {
      final href = (m.group(1) ?? '').trim();
      if (href.isEmpty || href.startsWith('#') || href.toLowerCase().startsWith('javascript:')) continue;
      final text = (m.group(2) ?? '').replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      Uri? link;
      try {
        link = base.resolve(href);
      } catch (_) {}
      if (link == null || !(link.scheme == 'http' || link.scheme == 'https') || !_trusted(link, base)) continue;
      if (ad == null && adRe.hasMatch(text)) ad = link.toString();
      final isApply = link.path.toLowerCase().contains('application.php') ||
          link.path.toLowerCase().contains('apply') ||
          applyRe.hasMatch(text);
      if (!isApply) continue;
      // লিংকের আগের অংশ (একই সারির পদের নাম সাধারণত সেখানেই থাকে)
      final start = m.start > 600 ? m.start - 600 : 0;
      final before = html.substring(start, m.start)
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ');
      candidates.add((url: link.toString(), context: '$before $text'.toLowerCase()));
    }
    String? apply;
    if (candidates.length == 1) {
      apply = candidates.first.url;
    } else if (candidates.length > 1) {
      final wanted = <String>{
        if (item != null) ...item.posts.map((p) => p.title.toLowerCase()),
        if (item != null) item.title.toLowerCase(),
      }.where((t) => t.trim().length >= 4).toList();
      var bestScore = 0;
      for (final c in candidates) {
        var score = 0;
        for (final w in wanted) {
          if (c.context.contains(w)) score += 3;
          // পদের নামের আলাদা আলাদা শব্দ মিললেও পয়েন্ট
          for (final word in w.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))) {
            if (word.length >= 4 && c.context.contains(word)) score++;
          }
        }
        if (score > bestScore) { bestScore = score; apply = c.url; }
      }
      if (bestScore == 0) apply = null; // কোন পদ বোঝা যায়নি — মাঝের পাতা
    }
    return (apply: apply, ad: ad);
  }

  /// আবেদনের আগের নিশ্চিতকরণ-শিট; "ফর্ম খোলো" চাপলে ফর্ম খোলে আর ফিরে এলে জিজ্ঞেস করার জন্য মনে রাখে।
  static Future<void> open(BuildContext context, RadarItem it) async {
    final url = bestUrl(it);
    final dl = it.daysLeft;
    final expired = dl != null && dl < 0;
    final direct = url.isEmpty ? Future.value((apply: null as String?, ad: null as String?)) : resolveDirect(url, item: it);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.bg2,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('আবেদন করার আগে দেখে নাও',
                style: TextStyle(color: AppTheme.textPrimary, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(it.org.isNotEmpty ? it.org : it.title,
                style: TextStyle(color: AppTheme.textPrimary, fontSize: 15, fontWeight: FontWeight.w700, height: 1.3)),
            const SizedBox(height: 10),
            // শেষ তারিখ
            _line(
              expired ? '⛔' : (dl != null && dl <= 3 ? '🔥' : '📅'),
              it.deadline == null
                  ? 'শেষ তারিখ জানা নেই — বিজ্ঞপ্তি দেখো'
                  : 'শেষ তারিখ ${fmtDateBn(it.deadline!)}'
                      '${expired ? ' — মেয়াদ শেষ, আবেদন করা যাবে না' : (dl == 0 ? ' — আজই শেষ দিন!' : ' — আর ${bn(dl!)} দিন')}',
              expired ? AppTheme.red : (dl != null && dl <= 3 ? AppTheme.red : AppTheme.textSecondary),
            ),
            if (it.notStartedYet)
              _line('⏰', 'আবেদন শুরু ${fmtDateBn(it.published!)} — এখনো শুরু হয়নি, ফর্ম খুললেও জমা নিতে না-ও পারে', AppTheme.yellow),
            if (it.fee.isNotEmpty) _line('💰', 'ফি: ${it.fee}', AppTheme.textSecondary),
            const SizedBox(height: 10),
            FutureBuilder<({String? apply, String? ad})>(
              future: direct,
              builder: (ctx, snap) {
                final resolving = url.isNotEmpty && snap.connectionState != ConnectionState.done;
                final found = snap.data?.apply;
                final target = found ?? url;
                final info = siteInfo(target);
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.bg.withOpacity(0.6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: info.color.withOpacity(0.5)),
                    ),
                    child: url.isEmpty
                        ? Text('⚠️ এই সার্কুলারে আবেদনের লিংক পাওয়া যায়নি। "বিজ্ঞপ্তি PDF" দেখে আবেদনের ঠিকানা মিলিয়ে নাও।',
                            style: TextStyle(color: AppTheme.yellow, fontSize: 13, height: 1.4))
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(found != null ? 'আবেদন ফর্ম (সরাসরি)' : 'আবেদনের সাইট',
                                style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5)),
                            const SizedBox(height: 2),
                            SelectableText(host(target), style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text(info.label, style: TextStyle(color: info.color, fontSize: 12.5, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            if (resolving)
                              Row(children: [
                                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text('সরাসরি আবেদন ফর্মের লিংক খোঁজা হচ্ছে…',
                                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                                ),
                              ])
                            else if (found != null)
                              Text(found.contains('premium.php')
                                      ? '✅ সরাসরি ফর্মের আগের ধাপে যাবে — সেখানে No বেছে Next চাপলেই আবেদন ফর্ম।'
                                      : '✅ মাঝের পাতা বাদ দিয়ে সরাসরি আবেদন ফর্মে যাবে।',
                                  style: TextStyle(color: AppTheme.green, fontSize: 12, height: 1.4))
                            else
                              Text('সরাসরি ফর্মের লিংক পাওয়া যায়নি — সাইট খুলে "Application Form (Click here to Apply Online)" লিংকে চাপো।',
                                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.4)),
                            const SizedBox(height: 4),
                            Text('শুধু এই ঠিকানাতেই তথ্য দাও। বিজ্ঞপ্তির ঠিকানার সাথে না মিললে খুলো না।',
                                style: TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.4)),
                          ]),
                  ),
                  if (host(target).toLowerCase().endsWith('teletalk.com.bd')) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.bg.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.accent.withOpacity(0.5)),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('অটোফিল যেভাবে হবে',
                            style: TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text('নামের ঘরে ট্যাপ করে অটোফিল করলেই ফর্মের ঘরগুলো ভরবে। Upazila আর Group-এর অপশন তখন লোড হবে, ওই দুটো নিজে বেছে নিতে হবে — Chrome অটোফিলের অপশন নতুন করে পাঠায় না।',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.45)),
                        const SizedBox(height: 6),
                        FutureBuilder<List<String>?>(
                          future: _missingProfileLabels(),
                          builder: (ctx, psnap) {
                            if (psnap.connectionState != ConnectionState.done) {
                              return Text('প্রোফাইল যাচাই হচ্ছে…',
                                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12));
                            }
                            final missing = psnap.data;
                            if (missing == null) {
                              return Text('⚠️ আগে আবেদন প্রোফাইল তৈরি করো — প্রোফাইল ছাড়া অটোফিল হবে না।',
                                  style: TextStyle(color: AppTheme.yellow, fontSize: 12.5, height: 1.45));
                            }
                            if (missing.isEmpty) {
                              return Text('✅ প্রোফাইলে দরকারি ঘরগুলো আছে।',
                                  style: TextStyle(color: AppTheme.green, fontSize: 12.5, height: 1.45));
                            }
                            return Text('⚠️ প্রোফাইলে বাকি: ${missing.join(', ')}',
                                style: TextStyle(color: AppTheme.yellow, fontSize: 12.5, height: 1.45));
                          },
                        ),
                      ]),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text('হাতের কাছে রাখো: ছবি ও স্বাক্ষর (মাপ অনুযায়ী) · জাতীয় পরিচয়পত্র/জন্মনিবন্ধন · সব শিক্ষাগত সনদ ও নম্বরপত্র · ফি দেওয়ার মোবাইল ব্যাংকিং',
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.45)),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: (expired || url.isEmpty || resolving)
                          ? null
                          : () async {
                              await _setPending(it);
                              final ok = await AppLauncher.openUrl(target);
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (!ok && context.mounted) {
                                await clearPending();
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('লিংক খোলা যায়নি')));
                              }
                            },
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(expired ? 'মেয়াদ শেষ' : (found != null ? 'আবেদন ফর্ম খোলো' : 'আবেদনের সাইট খোলো')),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                      onPressed: () {
                        final ad = snap.data?.ad;
                        Navigator.pop(ctx);
                        openRadarPdf(context,
                            title: it.org.isNotEmpty ? it.org : it.title, adFile: it.adFile, pageUrl: it.url, directUrl: ad);
                      },
                      icon: Icon(Icons.picture_as_pdf_rounded, color: AppTheme.red),
                      label: const Text('আগে বিজ্ঞপ্তি PDF দেখো'),
                    ),
                  ),
                ]);
              },
            ),
          ]),
        ),
      ),
    );
  }

  static Widget _line(String emoji, String text, Color c) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$emoji ', style: const TextStyle(fontSize: 14)),
          Expanded(child: Text(text, style: TextStyle(color: c, fontSize: 13, height: 1.35, fontWeight: FontWeight.w600))),
        ]),
      );

  // ── ফর্ম খুলে ফিরে এলে জিজ্ঞেস ──

  static Future<void> _setPending(RadarItem it) =>
      SettingsService.setString(_kPending, jsonEncode({'item': it.toMap(), 'at': DateTime.now().millisecondsSinceEpoch}));

  static Future<void> clearPending() => SettingsService.setString(_kPending, '');

  static RadarItem? pending() {
    final s = SettingsService.getString(_kPending);
    if (s.isEmpty) return null;
    try {
      final m = Map<String, dynamic>.from(jsonDecode(s) as Map);
      final at = (m['at'] as num?)?.toInt() ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - at > 24 * 3600 * 1000) return null; // ২৪ ঘণ্টা পর আর জিজ্ঞেস নয়
      return RadarItem.fromMap(Map<String, dynamic>.from(m['item'] as Map));
    } catch (_) {
      return null;
    }
  }

  /// পুরনো পপআপ পুরোপুরি বাদ: ফর্ম খুলে ফিরে এলে আর কিছু জিজ্ঞেস করা হয় না।
  /// Applied / Not Applied অবস্থা কার্ডের টগলেই বদলানো হয়।
  static Future<void> askIfPending(BuildContext context, VoidCallback onChanged) async {
    await clearPending();
  }
}
