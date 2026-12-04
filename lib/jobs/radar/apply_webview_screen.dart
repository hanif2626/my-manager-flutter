import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../models/applicant_profile.dart';
import '../../models/vault_entry.dart';
import '../../services/vault_service.dart';
import '../../widgets/app_theme.dart';

/// Teletalk আবেদন ফর্ম My Manager-এর ভেতরেই খোলে এবং এক চাপে প্রোফাইল দিয়ে পূরণ করে।
/// Chrome autofill একবারে dependent dropdown (Upazila/Group) নিশ্চিত করতে পারে না,
/// কারণ ওই অপশনগুলো parent ঘর বাছার পর ওয়েবসাইট তৈরি করে। এখানে JS ধাপে ধাপে
/// কয়েকবার চেষ্টা করে — ব্যবহারকারীকে দ্বিতীয়বার অটোফিল চালাতে হয় না।
class ApplyWebViewScreen extends StatefulWidget {
  final String title;
  final String url;
  const ApplyWebViewScreen({super.key, required this.title, required this.url});
  @override State<ApplyWebViewScreen> createState() => _ApplyWebViewScreenState();
}

class _ApplyWebViewScreenState extends State<ApplyWebViewScreen> {
  late final WebViewController _wv;
  bool _loading = true;
  bool _filling = false;
  bool _premiumHandled = false;
  String _status = 'ফর্ম খুললে “প্রোফাইল দিয়ে পূরণ” চাপো';

  @override
  void initState() {
    super.initState();
    _wv = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) {
          if (url.toLowerCase().contains('premium')) _premiumHandled = false;
          if (mounted) setState(() => _loading = true);
        },
        onPageFinished: (url) async {
          if (mounted) setState(() => _loading = false);
          if (url.toLowerCase().contains('premium') && !_premiumHandled) {
            _premiumHandled = true;
            if (mounted) setState(() => _status = 'Premium নয় ধরে পরের ধাপে যাওয়া হচ্ছে…');
            try {
              await _wv.runJavaScript(_premiumNoJs);
            } catch (_) {}
          }
        },
      ))
      ..loadRequest(Uri.parse(widget.url));
  }

  Future<VaultEntry?> _chooseProfile(List<VaultEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final defaultId = prefs.getString('af_default_profile_id');
    final selected = entries.where((e) => e.id == defaultId).firstOrNull ?? entries.first;
    if (entries.length == 1 || !mounted) return selected;
    return showModalBottomSheet<VaultEntry>(
      context: context,
      backgroundColor: AppTheme.bg2,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('কোন প্রোফাইল দিয়ে পূরণ হবে?',
                style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            for (final e in entries)
              ListTile(
                leading: Icon(e.id == selected.id ? Icons.star : Icons.badge_outlined,
                    color: e.id == selected.id ? AppTheme.accent : AppTheme.textMuted),
                title: Text(e.title, style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w700)),
                subtitle: Text(e.id == selected.id ? 'ডিফল্ট প্রোফাইল' : 'এই প্রোফাইল দিয়ে পূরণ',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                onTap: () => Navigator.pop(ctx, e),
              ),
          ]),
        ),
      ),
    );
  }

  Map<String, String> _valuesFor(ApplicantProfile prof) {
    final out = <String, String>{};
    for (final f in ApplicantProfile.fields) {
      final v = prof.valueForAutofill(f.key);
      if (v.isNotEmpty) out[f.key] = v;
    }
    for (final k in [...ApplicantProfile.hasKeys, 'gradApplicable', 'mastersApplicable']) {
      final v = prof.valueForAutofill(k);
      if (v.isNotEmpty) out[k] = v;
    }
    final ms = prof.dobMillis();
    if (ms != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      out['dobIso'] =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }
    return out;
  }

  static const _premiumNoJs = r'''
(function(){
  function txt(el){return ((el&&el.textContent)||'').replace(/\s+/g,' ').trim().toLowerCase();}
  function fire(el){['input','change','click'].forEach(function(t){try{el.dispatchEvent(new Event(t,{bubbles:true}));}catch(e){}});}
  var chosen=false;
  document.querySelectorAll('input[type="radio"],input[type="checkbox"]').forEach(function(el){
    var label=''; try{ if(el.id){var l=document.querySelector('label[for="'+CSS.escape(el.id)+'"]'); if(l) label=txt(l);} }catch(e){}
    var near=txt(el.closest('label')||el.parentElement||el);
    var v=((el.value||'')+' '+label+' '+near).toLowerCase();
    if(/\bno\b/.test(v) || v.trim()==='0'){ el.checked=true; fire(el); chosen=true; }
  });
  document.querySelectorAll('select').forEach(function(sel){
    for(var i=0;i<sel.options.length;i++){
      var o=sel.options[i]; var v=(o.textContent+' '+o.value).toLowerCase();
      if(/\bno\b/.test(v)){ sel.selectedIndex=i; fire(sel); chosen=true; break; }
    }
  });
  setTimeout(function(){
    var cands=[].slice.call(document.querySelectorAll('button,input[type="submit"],input[type="button"],a'));
    var btn=cands.find(function(el){
      var v=(txt(el)+' '+((el.value||'')+'')).toLowerCase();
      return v.includes('next')||v.includes('proceed')||v.includes('continue')||v.includes('submit');
    });
    if(btn) btn.click();
  }, chosen ? 250 : 0);
})();
''';

  Future<void> _fill() async {
    if (_filling) return;
    // আবেদন প্রোফাইল পূরণে ফিঙ্গারপ্রিন্ট লাগবে না (ব্যবহারকারীর নির্দেশ)।
    final all = await VaultService.getAll();
    final entries = all.where((e) => e.type == 'profile').toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (entries.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('আগে আবেদন প্রোফাইল তৈরি করো')));
      }
      return;
    }
    final entry = await _chooseProfile(entries);
    if (entry == null) return;
    final prof = ApplicantProfile.decode(entry.secret);
    final values = _valuesFor(prof);
    setState(() {
      _filling = true;
      _status = 'একবারে সব ঘর পূরণ করা হচ্ছে…';
    });
    try {
      final js = _fillJs(jsonEncode(values));
      final r = await _wv.runJavaScriptReturningResult(js);
      var s = r.toString();
      if (s.startsWith('"')) {
        try {
          s = jsonDecode(s) as String;
        } catch (_) {}
      }
      final m = jsonDecode(s) as Map;
      final filled = m['filled'];
      final missing = (m['missing'] as List?)?.map((e) => e.toString()).toList() ?? const [];
      if (mounted) {
        setState(() {
          _status = missing.isEmpty
              ? 'পূরণ হয়েছে ($filledটি ঘর)। ক্যাপচা ও ঘোষণা হাতে দাও।'
              : 'পূরণ হয়েছে ($filledটি ঘর)। বাকি: ${missing.take(6).join(', ')}';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'পূরণ করা যায়নি — ফর্ম পুরোপুরি খুললে আবার চাপো');
    } finally {
      if (mounted) setState(() => _filling = false);
    }
  }

  String _fillJs(String valuesJson) => '''
(async function(){
const V=$valuesJson;
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
function txt(el){return ((el&&el.textContent)||'').replace(/\\s+/g,' ').trim();}
function low(s){return (s||'').toLowerCase();}
function fire(el){['input','change','keyup'].forEach(t=>{try{el.dispatchEvent(new Event(t,{bubbles:true}));}catch(e){}});}
function labelFor(el){
  let parts=[];
  try{if(el.id){const l=document.querySelector('label[for="'+CSS.escape(el.id)+'"]'); if(l) parts.push(txt(l));}}catch(e){}
  const tr=el.closest('tr'); if(tr){const tds=[...tr.querySelectorAll('td,th')]; const idx=tds.findIndex(td=>td.contains(el)); if(idx>0) parts.push(txt(tds[idx-1])); parts.push(txt(tr).slice(0,160));}
  const lab=el.closest('label'); if(lab) parts.push(txt(lab));
  parts.push(el.name||'', el.id||'', el.placeholder||'', el.getAttribute('aria-label')||'', el.title||'');
  let p=el.previousElementSibling; if(p) parts.push(txt(p));
  return parts.join(' ');
}
function contextFor(el){
  const heads=[...document.querySelectorAll('td,div,legend,h1,h2,h3,h4,span')].filter(h=>{
    const t=low(txt(h)); return t.length<80 && (t.includes('present address')||t.includes('permanent address')||t.includes('ssc')||t.includes('hsc')||t.includes('graduation')||t.includes('masters')||t.includes('job experience')||t.includes('other qualification'));
  });
  let ctx=''; for(const h of heads){ if(h.compareDocumentPosition(el)&Node.DOCUMENT_POSITION_FOLLOWING) ctx=low(txt(h)); }
  return ctx;
}
function keyFor(el){
  const h=low(labelFor(el)+' '+contextFor(el));
  const type=low(el.getAttribute('type')||'');
  const tag=low(el.tagName);
  const isList=tag==='select';
  const edu=h.includes('masters')?'masters':h.includes('hsc')?'hsc':h.includes('ssc')?'ssc':(h.includes('graduation')||h.includes('degree'))?'grad':null;
  if(type==='checkbox' && h.includes('if applicable')) return edu==='masters'?'mastersApplicable':'gradApplicable';
  if(edu){
    if(h.includes('roll')) return (edu==='ssc'||edu==='hsc')?edu+'Roll':null;
    if(h.includes('reg')) return (edu==='ssc'||edu==='hsc')?edu+'Reg':null;
    if(h.includes('board')) return (edu==='ssc'||edu==='hsc')?edu+'Board':null;
    if(h.includes('university')||h.includes('inst')) return (edu==='grad'||edu==='masters')?edu+'University':null;
    if(h.includes('duration')) return (edu==='grad'||edu==='masters')?edu+'Duration':null;
    if(h.includes('group')) return (edu==='ssc'||edu==='hsc')?edu+'Group':null;
    if(h.includes('subject')||h.includes('degree')) return edu==='grad'?'gradSubject':edu==='masters'?'mastersSubject':edu+'Group';
    if(h.includes('gpa')||h.includes('cgpa')||h.includes('result')||h.includes('division')) return edu==='grad'?(isList?'gradResultType':'gradResult'):edu==='masters'?(isList?'mastersResultType':'mastersResult'):(isList?edu+'ResultType':edu+'Gpa');
    if(h.includes('exam')) return edu+'Exam';
    if(h.includes('year')||h.includes('passing')) return edu+'Year';
    return null;
  }
  const permanent=h.includes('permanent');
  if(h.includes('father')) return h.includes('bangla')?'fatherBn':'fatherEn';
  if(h.includes('mother')) return h.includes('bangla')?'motherBn':'motherEn';
  if(h.includes('birth reg')||h.includes('birthreg')) return isList?'birthRegHas':'birthReg';
  if(h.includes('national id')||h.includes('nid')) return isList?'nidHas':'nid';
  if(h.includes('passport')) return isList?'passportHas':'passportNo';
  if(h.includes('date of birth')||h.includes('dob')) return 'dob';
  if(h.includes('mobile')||h.includes('phone')) return 'mobile';
  if(h.includes('email')) return 'email';
  if(h.includes('care of')) return permanent?'permanentCareOf':'presentCareOf';
  if(h.includes('post office')) return permanent?'permanentPostOffice':'presentPostOffice';
  if(h.includes('post code')) return permanent?'permanentPostCode':'presentPostCode';
  if(h.includes('upazila')||h.includes('thana')) return permanent?'permanentUpazila':'presentUpazila';
  if(h.includes('village')||h.includes('road')||h.includes('house')) return permanent?'permanentVillage':'presentVillage';
  if(h.includes('district')) return permanent?'permanentDistrict':'presentDistrict';
  if(h.includes('gender')||h.includes('sex')) return 'gender';
  if(h.includes('religion')) return 'religion';
  if(h.includes('nationality')) return 'nationality';
  if(h.includes('quota')) return 'quota';
  if(h.includes('marital')) return 'maritalStatus';
  if(h.includes('spouse')) return 'spouseName';
  if(h.includes('departmental')) return 'departmentalStatus';
  if(h.includes('proficiency')) return 'otherQual1';
  if(h.includes('typing speed')) return 'otherQual2';
  if(h.includes('applicant')||h.includes('candidate')||h.includes('name')) return h.includes('bangla')?'nameBn':'nameEn';
  return null;
}
function setSelect(el,v){
  const opts=[...el.options]; if(!opts.length) return false;
  let idx=opts.findIndex(o=>low(o.textContent.trim())===low(v)||low(o.value)===low(v));
  if(idx<0) idx=opts.findIndex(o=>low(o.textContent).includes(low(v))||low(v).includes(low(o.textContent.trim())));
  if(idx<0) return false;
  if(el.selectedIndex!==idx){el.selectedIndex=idx; fire(el);} return true;
}
function setOne(el){
  const key=keyFor(el); if(!key) return false;
  let v=V[key]; if(key==='otherQual1'||key==='otherQual2') v='Yes';
  if(!v) return false;
  const type=low(el.getAttribute('type')||'');
  if(type==='checkbox'){ if(v==='Yes'&&!el.checked){el.checked=true; fire(el);} return !!el.checked; }
  if(low(el.tagName)==='select') return setSelect(el,v);
  if(key==='dob'&&type==='date') v=V.dobIso||v;
  if(el.value!==v){el.value=v; fire(el);} return el.value===v;
}
let filled=0; const done=new Set();
for(let pass=0;pass<10;pass++){
  let changed=0;
  const controls=[...document.querySelectorAll('input,select,textarea')].filter(el=>!['submit','button','file','hidden','password'].includes(low(el.getAttribute('type')||'')));
  for(const el of controls){ const before=el.value||''; if(setOne(el)){ const id=el.name||el.id||labelFor(el); if(!done.has(id)){done.add(id); filled++;} if((el.value||'')!==before) changed++; } }
  await sleep(500);
  if(pass>2&&changed===0) break;
}
const missing=[];
for(const el of [...document.querySelectorAll('input,select,textarea')]){
  const key=keyFor(el); if(!key||!V[key]) continue;
  const type=low(el.getAttribute('type')||''); if(['submit','button','file','hidden','password'].includes(type)) continue;
  const val=type==='checkbox'?(el.checked?'Yes':''):((el.value||'').trim());
  if(!val||low(val)==='select') missing.push(labelFor(el).slice(0,40)||key);
}
return JSON.stringify({filled:filled,missing:[...new Set(missing)].slice(0,12)});
})()
''';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'পেজ রিফ্রেশ',
            onPressed: () => _wv.reload(),
          ),
        ],
      ),
      body: Column(children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: WebViewWidget(controller: _wv)),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_status, style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: _filling ? null : _fill,
                  icon: _filling
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.auto_fix_high_rounded),
                  label: const Text('প্রোফাইল দিয়ে পূরণ'),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
