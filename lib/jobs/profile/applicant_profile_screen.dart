import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/applicant_profile.dart';
import '../../models/vault_entry.dart';
import '../../services/auth_service.dart';
import '../../services/vault_service.dart';
import '../../widgets/app_theme.dart';

/// আবেদন প্রোফাইল — Teletalk আবেদন ফর্মের হুবহু সাজে সাজানো, যাতে
/// ওয়েব ফর্মের ঘরের সাথে প্রোফাইলের ঘর একে একে মেলে। তথ্য এনক্রিপ্টেড
/// স্টোরেজেই থাকে (VaultService); খোলার আগে ফিঙ্গারপ্রিন্ট/PIN যাচাই লাগে।
class ApplicantProfileScreen extends StatefulWidget {
  final String? entryId;
  final bool skipAuth;
  const ApplicantProfileScreen({super.key, this.entryId, this.skipAuth = false});
  @override State<ApplicantProfileScreen> createState() => _ApplicantProfileScreenState();
}

class _ApplicantProfileScreenState extends State<ApplicantProfileScreen> {
  final Map<String, TextEditingController> _ctrls = {
    for (final f in ApplicantProfile.fields) f.key: TextEditingController(),
  };
  final _confirmMobile = TextEditingController();
  final _profileName = TextEditingController();
  final Map<String, bool?> _hasNumber = {'nid': null, 'birthReg': null, 'passportNo': null};
  bool _sameAsPresent = false;
  bool _mastersApplicable = false;
  bool _isDefault = false;
  bool _isFirstProfile = false;
  VaultEntry? _existing;
  bool _loading = true;
  bool _authed = false;
  bool _saving = false;

  static const _presentKeys = [
    'presentCareOf', 'presentVillage', 'presentDistrict',
    'presentUpazila', 'presentPostOffice', 'presentPostCode',
  ];
  static const _permanentKeys = [
    'permanentCareOf', 'permanentVillage', 'permanentDistrict',
    'permanentUpazila', 'permanentPostOffice', 'permanentPostCode',
  ];
  static const _mastersKeys = [
    'mastersExam', 'mastersSubject', 'mastersUniversity',
    'mastersResultType', 'mastersResult', 'mastersYear', 'mastersDuration',
  ];

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) { c.dispose(); }
    _confirmMobile.dispose();
    _profileName.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    if (!widget.skipAuth) {
      final ok = await AuthService.authenticate(reason: 'আবেদন প্রোফাইল খুলতে যাচাই করো');
      if (!ok) {
        if (mounted) Navigator.pop(context);
        return;
      }
    }
    final all = await VaultService.getAll();
    final profiles = all.where((e) => e.type == 'profile').toList();
    _isFirstProfile = profiles.isEmpty;
    _existing = widget.entryId == null
        ? null
        : profiles.where((e) => e.id == widget.entryId).firstOrNull;
    final prefs = await SharedPreferences.getInstance();
    final defaultId = prefs.getString('af_default_profile_id');
    _isDefault = _isFirstProfile ||
        (_existing != null && (defaultId == _existing!.id ||
            (defaultId == null && profiles.firstOrNull?.id == _existing!.id)));
    if (_existing != null) {
      final prof = ApplicantProfile.decode(_existing!.secret);
      _profileName.text = _existing!.title;
      for (final f in ApplicantProfile.fields) {
        _ctrls[f.key]?.text = prof.get(f.key);
      }
      _confirmMobile.text = prof.get('mobile');
      for (final k in _hasNumber.keys) {
        final hasKey = '${k}Has';
        final explicit = prof.get(hasKey);
        _hasNumber[k] = explicit == 'Yes'
            ? true
            : explicit == 'No'
                ? false
                : prof.has(k)
                    ? true
                    : (k != 'nid' && prof.has('nid') ? false : null);
      }
      _sameAsPresent = _presentKeys.every((k) => prof.get(k).isNotEmpty) &&
          List.generate(_presentKeys.length,
              (i) => prof.get(_presentKeys[i]) == prof.get(_permanentKeys[i])).every((e) => e);
      _mastersApplicable = _mastersKeys.any(prof.has);
    }
    if (mounted) setState(() { _authed = true; _loading = false; });
  }

  String _t(String key) => _ctrls[key]?.text.trim() ?? '';

  Future<void> _save() async {
    final mobile = _t('mobile');
    final confirm = _confirmMobile.text.trim();
    if (mobile.isNotEmpty && confirm.isNotEmpty && mobile != confirm) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Mobile Number আর Confirm Mobile Number মিলছে না')));
      return;
    }
    final map = <String, String>{
      for (final f in ApplicantProfile.fields) f.key: _t(f.key),
    };
    if (mobile.isEmpty && confirm.isNotEmpty) map['mobile'] = confirm;
    for (final k in _hasNumber.keys) {
      final has = _hasNumber[k];
      map['${k}Has'] = has == true ? 'Yes' : has == false ? 'No' : '';
      if (has == false) map[k] = '';
    }
    if (_sameAsPresent) {
      for (var i = 0; i < _presentKeys.length; i++) {
        map[_permanentKeys[i]] = map[_presentKeys[i]] ?? '';
      }
    }
    if (!_mastersApplicable) {
      for (final k in _mastersKeys) { map[k] = ''; }
    }
    // অন্য (Teletalk ছাড়া) ফর্মের জন্য এক-লাইনের ঠিকানা/জেলা বানিয়ে রাখা।
    String joinAddr(List<String> keys) =>
        keys.map((k) => map[k] ?? '').where((v) => v.isNotEmpty).join(', ');
    final presentLine = joinAddr(
        ['presentVillage', 'presentPostOffice', 'presentUpazila', 'presentDistrict']);
    if (presentLine.isNotEmpty) map['presentAddress'] = presentLine;
    final permanentLine = joinAddr(
        ['permanentVillage', 'permanentPostOffice', 'permanentUpazila', 'permanentDistrict']);
    if (permanentLine.isNotEmpty) map['permanentAddress'] = permanentLine;
    if ((map['presentDistrict'] ?? '').isNotEmpty) {
      map['district'] = map['presentDistrict']!;
    } else if ((map['permanentDistrict'] ?? '').isNotEmpty) {
      map['district'] = map['permanentDistrict']!;
    }
    final userFilled = map.entries
        .where((e) => e.value.isNotEmpty &&
            e.key != 'presentAddress' && e.key != 'permanentAddress' && e.key != 'district')
        .isNotEmpty;
    if (!userFilled) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('কমপক্ষে একটা তথ্য দাও')));
      return;
    }
    if ((map['nationality'] ?? '').isEmpty) map['nationality'] = 'Bangladeshi';
    final prof = ApplicantProfile(map);
    setState(() => _saving = true);
    final n = DateTime.now().millisecondsSinceEpoch;
    final title = _profileName.text.trim().isNotEmpty
        ? _profileName.text.trim()
        : (_t('nameEn').isNotEmpty ? _t('nameEn') : 'আবেদন প্রোফাইল');
    final entry = VaultEntry(
      id: _existing?.id ?? 'v_$n',
      type: 'profile',
      title: title,
      secret: prof.encode(),
      createdAt: _existing?.createdAt ?? n,
      updatedAt: n,
    );
    try {
      if (_existing != null) {
        await VaultService.update(entry);
      } else {
        await VaultService.insert(entry);
      }
      final prefs = await SharedPreferences.getInstance();
      if (_isDefault || _isFirstProfile) {
        await prefs.setString('af_default_profile_id', entry.id);
      } else if (prefs.getString('af_default_profile_id') == entry.id) {
        await prefs.remove('af_default_profile_id');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('সেভ হয়নি — আবার চেষ্টা করো')));
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('আবেদন প্রোফাইল সেভ হয়েছে')));
      Navigator.pop(context);
    }
  }

  Future<void> _delete() async {
    final e = _existing;
    if (e == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('প্রোফাইল মুছবে?'),
        content: const Text('আবেদন প্রোফাইলের সব তথ্য মুছে যাবে।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('মুছো')),
        ],
      ),
    );
    if (yes != true) return;
    await VaultService.delete(e.id);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('af_default_profile_id') == e.id) {
      final rest = (await VaultService.getAll()).where((x) => x.type == 'profile').toList();
      if (rest.isEmpty) {
        await prefs.remove('af_default_profile_id');
      } else {
        await prefs.setString('af_default_profile_id', rest.first.id);
      }
    }
    if (mounted) Navigator.pop(context);
  }

  InputDecoration _deco(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: AppTheme.textMuted),
        filled: true, fillColor: AppTheme.bg2,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: AppTheme.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppTheme.accent, width: 2)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      );

  TextInputType _keyboardFor(String key) {
    if (key == 'mobile' || key == 'nid' || key == 'birthReg' || key == 'passportNo' ||
        key.endsWith('Roll') || key.endsWith('Reg') || key.endsWith('PostCode')) {
      return TextInputType.number;
    }
    if (key == 'email') return TextInputType.emailAddress;
    if (key.endsWith('Gpa') || key == 'gradResult' || key == 'mastersResult') {
      return const TextInputType.numberWithOptions(decimal: true);
    }
    return TextInputType.text;
  }

  Widget _textField(String key, String hint) {
    if (key == 'dob') {
      return TextField(
        controller: _ctrls[key],
        keyboardType: TextInputType.datetime,
        style: TextStyle(color: AppTheme.textPrimary),
        decoration: _deco(hint).copyWith(
          suffixIcon: IconButton(
            icon: Icon(Icons.calendar_month_outlined, color: AppTheme.textMuted),
            onPressed: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime(now.year - 25, 1, 1),
                firstDate: DateTime(1950),
                lastDate: now,
              );
              if (picked != null) {
                final dd = picked.day.toString().padLeft(2, '0');
                final mm = picked.month.toString().padLeft(2, '0');
                setState(() => _ctrls[key]!.text = '$dd/$mm/${picked.year}');
              }
            },
          ),
        ),
      );
    }
    return TextField(
      controller: _ctrls[key],
      keyboardType: _keyboardFor(key),
      maxLines: key.contains('Village') ? 2 : 1,
      style: TextStyle(color: AppTheme.textPrimary),
      decoration: _deco(hint),
    );
  }

  /// ওয়েবসাইটে ড্রপডাউন থাকলে এখানেও ড্রপডাউন — মান হুবহু মিলবে।
  /// লম্বা তালিকা (জেলা/বিশ্ববিদ্যালয়) সার্চসহ পিকার খোলে।
  Widget _dropdown(String key, List<String> opts) {
    if (opts.length <= 12) {
      final cur = _ctrls[key]!.text;
      return DropdownButtonFormField<String>(
        value: opts.contains(cur) ? cur : null,
        isExpanded: true,
        dropdownColor: AppTheme.bg2,
        style: TextStyle(color: AppTheme.textPrimary),
        decoration: _deco('Select'),
        items: [
          for (final o in opts) DropdownMenuItem(value: o, child: Text(o)),
        ],
        onChanged: (v) => setState(() => _ctrls[key]!.text = v ?? ''),
      );
    }
    return InkWell(
      onTap: () => _pickOption(key, opts),
      child: InputDecorator(
        decoration: _deco('Select'),
        child: Row(children: [
          Expanded(child: Text(
            _ctrls[key]!.text.isEmpty ? 'Select' : _ctrls[key]!.text,
            style: TextStyle(
                color: _ctrls[key]!.text.isEmpty ? AppTheme.textMuted : AppTheme.textPrimary),
          )),
          Icon(Icons.arrow_drop_down, color: AppTheme.textMuted),
        ]),
      ),
    );
  }

  Widget _field(String key, String label, String hint) {
    final opts = ApplicantProfile.options[key];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(
            color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        opts != null ? _dropdown(key, opts) : _textField(key, hint),
      ]),
    );
  }

  /// Teletalk-এর National ID / Birth Registration / Passport ID-এর মতো:
  /// আগে Yes/No, Yes হলে নম্বরের ঘর।
  Widget _yesNoNumber(String key, String label, String numberLabel) {
    final has = _hasNumber[key];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(
            color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: has == null ? null : (has ? 'Yes' : 'No'),
          isExpanded: true,
          dropdownColor: AppTheme.bg2,
          style: TextStyle(color: AppTheme.textPrimary),
          decoration: _deco('Select'),
          items: const [
            DropdownMenuItem(value: 'Yes', child: Text('Yes')),
            DropdownMenuItem(value: 'No', child: Text('No')),
          ],
          onChanged: (v) => setState(() {
            _hasNumber[key] = v == 'Yes';
            if (v == 'No') _ctrls[key]!.text = '';
          }),
        ),
        if (has == true) ...[
          const SizedBox(height: 8),
          Text(numberLabel, style: TextStyle(
              color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _textField(key, numberLabel),
        ],
      ]),
    );
  }

  Widget _resultPair(String typeKey, String valueKey, String valueLabel) {
    return Column(children: [
      _field(typeKey, 'Result', 'Select'),
      _field(valueKey, valueLabel, valueLabel),
    ]);
  }

  Widget _section(String title) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 18, bottom: 12),
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFD9EAD3),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(title, textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF1B3A1B), fontSize: 14, fontWeight: FontWeight.w800)),
    );
  }

  Future<void> _pickOption(String key, List<String> opts) async {
    final label = ApplicantProfile.labelOf(key);
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) {
        var query = '';
        return StatefulBuilder(builder: (ctx, setD) {
          final list = opts
              .where((o) => o.toLowerCase().contains(query.toLowerCase()))
              .toList();
          return AlertDialog(
            title: Text(label),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'খুঁজো…',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => setD(() => query = v),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(list[i]),
                      onTap: () => Navigator.pop(ctx, list[i]),
                    ),
                  ),
                ),
                if (query.trim().isNotEmpty)
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, query.trim()),
                    child: Text('"$query" নিজে লিখে ব্যবহার করো'),
                  ),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('বাতিল')),
            ],
          );
        });
      },
    );
    if (picked != null && mounted) {
      setState(() => _ctrls[key]!.text = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: const Text('আবেদন প্রোফাইল'),
        actions: [
          if (_existing != null)
            IconButton(
              icon: Icon(Icons.delete_outline, color: AppTheme.danger),
              tooltip: 'প্রোফাইল মুছো',
              onPressed: _saving ? null : _delete,
            ),
          TextButton.icon(
            onPressed: (_loading || _saving) ? null : _save,
            icon: _saving
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent))
                : Icon(Icons.check, size: 18, color: AppTheme.accent),
            label: Text('সেভ', style: TextStyle(
                color: AppTheme.accent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : !_authed
              ? const SizedBox.shrink()
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Teletalk আবেদন ফর্মের সাজেই সাজানো — ওয়েব ফর্মে অটোফিল এই তথ্য দিয়ে হবে। '
                        'তথ্য এনক্রিপ্ট করে রাখা হয়।',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
                    const SizedBox(height: 12),
                    Text('প্রোফাইলের নাম', style: TextStyle(
                        color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _profileName,
                      style: TextStyle(color: AppTheme.textPrimary),
                      decoration: _deco('যেমন: আমার প্রোফাইল'),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('অটোফিলে ডিফল্ট প্রোফাইল',
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 13.5)),
                      subtitle: Text('বন্ধ থাকলে অটোফিলের সময় প্রোফাইল বেছে নিতে পারবে',
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                      value: _isDefault,
                      onChanged: (v) => setState(() => _isDefault = v ?? false),
                    ),
                    _section('Basic Information'),
                    _field('nameEn', "Applicant's Name", "Applicant's Name"),
                    _field('nameBn', 'আবেদনকারীর নাম (বাংলায়)', 'আবেদনকারীর নাম (বাংলায়)'),
                    _field('fatherEn', "Father's Name", "Father's Name"),
                    _field('fatherBn', 'পিতার নাম (বাংলায়)', 'পিতার নাম (বাংলায়)'),
                    _field('motherEn', "Mother's Name", "Mother's Name"),
                    _field('motherBn', 'মাতার নাম (বাংলায়)', 'মাতার নাম (বাংলায়)'),
                    _field('dob', 'Date of Birth', 'dd/mm/yyyy'),
                    _field('nationality', 'Nationality', 'Select'),
                    _field('religion', 'Religion', 'Select'),
                    _field('gender', 'Gender', 'Select'),
                    _yesNoNumber('nid', 'National ID', 'National ID Number'),
                    _yesNoNumber('birthReg', 'Birth Registration', 'Birth Registration Number'),
                    _yesNoNumber('passportNo', 'Passport ID', 'Passport Number'),
                    _field('maritalStatus', 'Marital Status', 'Select'),
                    _field('spouseName', 'Spouse Name', 'Spouse Name'),
                    _field('mobile', 'Mobile Number', 'Mobile Number'),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Confirm Mobile Number', style: TextStyle(
                            color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _confirmMobile,
                          keyboardType: TextInputType.number,
                          style: TextStyle(color: AppTheme.textPrimary),
                          decoration: _deco('Confirm Mobile Number'),
                        ),
                      ]),
                    ),
                    _field('email', 'Email', 'Email'),
                    _field('quota', 'Quota', 'Select'),
                    _field('departmentalStatus', 'Departmental Status', 'Select'),

                    _section('Present Address'),
                    _field('presentCareOf', 'Care Of', 'Care Of'),
                    _field('presentVillage', 'Village/Road/House/Flat', 'Village/Road/House/Flat'),
                    _field('presentDistrict', 'District', 'Select'),
                    _field('presentUpazila', 'Upazila/P.S.', 'Upazila/P.S.'),
                    _field('presentPostOffice', 'Post Office', 'Post Office'),
                    _field('presentPostCode', 'Post Code', 'Post Code'),

                    _section('Permanent Address'),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('Same as Present Address',
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 13.5)),
                      value: _sameAsPresent,
                      onChanged: (v) => setState(() {
                        _sameAsPresent = v ?? false;
                        if (_sameAsPresent) {
                          for (var i = 0; i < _presentKeys.length; i++) {
                            _ctrls[_permanentKeys[i]]!.text = _ctrls[_presentKeys[i]]!.text;
                          }
                        }
                      }),
                    ),
                    if (!_sameAsPresent) ...[
                      _field('permanentCareOf', 'Care Of', 'Care Of'),
                      _field('permanentVillage', 'Village/Road/House/Flat', 'Village/Road/House/Flat'),
                      _field('permanentDistrict', 'District', 'Select'),
                      _field('permanentUpazila', 'Upazila/P.S.', 'Upazila/P.S.'),
                      _field('permanentPostOffice', 'Post Office', 'Post Office'),
                      _field('permanentPostCode', 'Post Code', 'Post Code'),
                    ],

                    _section('SSC/Equivalent Level'),
                    _field('sscExam', 'Examination', 'Select'),
                    _field('sscBoard', 'Board', 'Select'),
                    _field('sscRoll', 'Roll No', 'Roll No'),
                    _resultPair('sscResultType', 'sscGpa', 'GPA/Result'),
                    _field('sscGroup', 'Group/Subject', 'Select'),
                    _field('sscYear', 'Passing Year', 'Select'),
                    _field('sscReg', 'Registration No (if applicable)', 'Registration No'),

                    _section('HSC/Equivalent Level'),
                    _field('hscExam', 'Examination', 'Select'),
                    _field('hscBoard', 'Board', 'Select'),
                    _field('hscRoll', 'Roll No', 'Roll No'),
                    _resultPair('hscResultType', 'hscGpa', 'GPA/Result'),
                    _field('hscGroup', 'Group/Subject', 'Select'),
                    _field('hscYear', 'Passing Year', 'Select'),
                    _field('hscReg', 'Registration No (if applicable)', 'Registration No'),

                    _section('Graduation/Equivalent Level'),
                    _field('gradExam', 'Examination', 'Select'),
                    _field('gradSubject', 'Subject/Degree', 'Subject/Degree'),
                    _field('gradUniversity', 'University/Inst.', 'Select'),
                    _resultPair('gradResultType', 'gradResult', 'CGPA/Result'),
                    _field('gradYear', 'Passing Year', 'Select'),
                    _field('gradDuration', 'Course Duration', 'Select'),

                    _section('Masters/Equivalent Level'),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('If Applicable',
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 13.5)),
                      value: _mastersApplicable,
                      onChanged: (v) => setState(() => _mastersApplicable = v ?? false),
                    ),
                    if (_mastersApplicable) ...[
                      _field('mastersExam', 'Examination', 'Select'),
                      _field('mastersSubject', 'Subject/Degree', 'Subject/Degree'),
                      _field('mastersUniversity', 'University/Inst.', 'Select'),
                      _resultPair('mastersResultType', 'mastersResult', 'CGPA/Result'),
                      _field('mastersYear', 'Passing Year', 'Select'),
                      _field('mastersDuration', 'Course Duration', 'Select'),
                    ],
                  ]),
                ),
    );
  }
}
