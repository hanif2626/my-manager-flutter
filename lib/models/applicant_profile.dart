import 'dart:convert';

/// চাকরির আবেদন ফর্ম অটোফিলের জন্য আবেদনকারীর তথ্য।
/// ভল্টে 'profile' ধরনের এন্ট্রির secret-এ JSON আকারে থাকে (ভল্টের মতোই
/// এনক্রিপ্টেড স্টোরেজে) — আলাদা কোনো প্লেইন কপি রাখা হয় না।
class ApplicantProfile {
  final Map<String, String> values;
  const ApplicantProfile(this.values);

  String get(String key) => values[key]?.trim() ?? '';
  bool has(String key) => get(key).isNotEmpty;
  List<String> get filledKeys =>
      fields.map((f) => f.key).where(has).toList();

  String encode() => jsonEncode({
        for (final f in fields)
          if (has(f.key)) f.key: get(f.key),
      });

  static ApplicantProfile decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const ApplicantProfile({});
    try {
      final m = jsonDecode(raw);
      if (m is Map) {
        return ApplicantProfile({
          for (final e in m.entries) e.key.toString(): e.value?.toString() ?? '',
        });
      }
    } catch (_) {}
    return const ApplicantProfile({});
  }

  /// জন্মতারিখ থেকে epoch millis (date ফিল্ডের জন্য)। ফরম্যাট: dd/mm/yyyy
  /// বা yyyy-mm-dd। না মিললে null।
  int? dobMillis() {
    final v = get('dob');
    if (v.isEmpty) return null;
    DateTime? d;
    final slash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(v);
    final dash = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(v);
    if (slash != null) {
      d = DateTime(int.parse(slash.group(3)!), int.parse(slash.group(2)!),
          int.parse(slash.group(1)!));
    } else if (dash != null) {
      d = DateTime(int.parse(dash.group(1)!), int.parse(dash.group(2)!),
          int.parse(dash.group(3)!));
    }
    return d?.millisecondsSinceEpoch;
  }

  static const fields = <ProfileField>[
    ProfileField('nameEn', 'নাম (ইংরেজি)', 'যেমন: Hanif Sarder'),
    ProfileField('nameBn', 'নাম (বাংলা)', 'যেমন: হানিফ সরদার'),
    ProfileField('fatherEn', 'পিতার নাম (ইংরেজি)', ''),
    ProfileField('fatherBn', 'পিতার নাম (বাংলা)', ''),
    ProfileField('motherEn', 'মাতার নাম (ইংরেজি)', ''),
    ProfileField('motherBn', 'মাতার নাম (বাংলা)', ''),
    ProfileField('dob', 'জন্মতারিখ', 'dd/mm/yyyy — যেমন: 01/01/2000'),
    ProfileField('nid', 'জাতীয় পরিচয়পত্র (NID) নম্বর', ''),
    ProfileField('mobile', 'মোবাইল নম্বর', '01XXXXXXXXX'),
    ProfileField('email', 'ইমেইল', ''),
    ProfileField('presentAddress', 'বর্তমান ঠিকানা', 'বাসা/গ্রাম, ডাকঘর, উপজেলা, জেলা'),
    ProfileField('permanentAddress', 'স্থায়ী ঠিকানা', 'গ্রাম, ডাকঘর, উপজেলা, জেলা'),
    ProfileField('district', 'জেলা', 'যেমন: Joypurhat'),
    ProfileField('gender', 'লিঙ্গ', 'Male / Female'),
    ProfileField('nationality', 'জাতীয়তা', 'Bangladeshi'),
    ProfileField('sscRoll', 'SSC রোল', ''),
    ProfileField('sscReg', 'SSC রেজিস্ট্রেশন', ''),
    ProfileField('sscBoard', 'SSC বোর্ড', 'যেমন: Rajshahi'),
    ProfileField('sscYear', 'SSC পাসের সাল', ''),
    ProfileField('sscGpa', 'SSC GPA', ''),
    ProfileField('hscRoll', 'HSC রোল', ''),
    ProfileField('hscReg', 'HSC রেজিস্ট্রেশন', ''),
    ProfileField('hscBoard', 'HSC বোর্ড', ''),
    ProfileField('hscYear', 'HSC পাসের সাল', ''),
    ProfileField('hscGpa', 'HSC GPA', ''),
    ProfileField('gradSubject', 'স্নাতক বিষয়', ''),
    ProfileField('gradYear', 'স্নাতক পাসের সাল', ''),
    ProfileField('gradResult', 'স্নাতক ফলাফল (CGPA/বিভাগ)', ''),
  ];

  static String labelOf(String key) =>
      fields.where((f) => f.key == key).firstOrNull?.label ?? key;
}

class ProfileField {
  final String key;
  final String label;
  final String hint;
  const ProfileField(this.key, this.label, this.hint);
}
