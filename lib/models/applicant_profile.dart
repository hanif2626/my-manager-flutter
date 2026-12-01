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
    ProfileField('religion', 'ধর্ম', 'Islam / Hindu / Christian / Buddhist'),
    ProfileField('nationality', 'জাতীয়তা', 'Bangladeshi'),
    ProfileField('birthReg', 'জন্মনিবন্ধন নম্বর (NID না থাকলে)', ''),
    ProfileField('quota', 'কোটা (থাকলে)', 'Not Applicable / Child of Freedom Fighter / Physically Challenged / Ethnic Minority'),
    ProfileField('maritalStatus', 'বৈবাহিক অবস্থা', 'Single / Married / Other'),
    ProfileField('departmentalStatus', 'বিভাগীয় অবস্থা', 'Not Applicable / Govt. Employee / Departmental Candidate'),
    ProfileField('passportNo', 'পাসপোর্ট নম্বর (থাকলে)', ''),
    ProfileField('presentCareOf', 'বর্তমান ঠিকানা — প্রযত্নে (Care of)', ''),
    ProfileField('presentVillage', 'বর্তমান ঠিকানা — গ্রাম/রোড/বাসা', ''),
    ProfileField('presentPostOffice', 'বর্তমান ঠিকানা — ডাকঘর', ''),
    ProfileField('presentPostCode', 'বর্তমান ঠিকানা — পোস্ট কোড', ''),
    ProfileField('presentUpazila', 'বর্তমান ঠিকানা — উপজেলা/থানা', ''),
    ProfileField('presentDistrict', 'বর্তমান ঠিকানা — জেলা', ''),
    ProfileField('permanentCareOf', 'স্থায়ী ঠিকানা — প্রযত্নে (Care of)', ''),
    ProfileField('permanentVillage', 'স্থায়ী ঠিকানা — গ্রাম/রোড/বাসা', ''),
    ProfileField('permanentPostOffice', 'স্থায়ী ঠিকানা — ডাকঘর', ''),
    ProfileField('permanentPostCode', 'স্থায়ী ঠিকানা — পোস্ট কোড', ''),
    ProfileField('permanentUpazila', 'স্থায়ী ঠিকানা — উপজেলা/থানা', ''),
    ProfileField('permanentDistrict', 'স্থায়ী ঠিকানা — জেলা', ''),
    ProfileField('sscExam', 'SSC পরীক্ষার নাম', 'S.S.C / Dakhil / S.S.C Vocational'),
    ProfileField('sscGroup', 'SSC গ্রুপ/বিষয়', 'Science / Humanities / Business Studies'),
    ProfileField('sscRoll', 'SSC রোল', ''),
    ProfileField('sscReg', 'SSC রেজিস্ট্রেশন', ''),
    ProfileField('sscBoard', 'SSC বোর্ড', 'যেমন: Rajshahi'),
    ProfileField('sscYear', 'SSC পাসের সাল', ''),
    ProfileField('sscGpa', 'SSC GPA', ''),
    ProfileField('hscExam', 'HSC পরীক্ষার নাম', 'H.S.C / Alim / Diploma-in-Engineering'),
    ProfileField('hscGroup', 'HSC গ্রুপ/বিষয়', 'Science / Humanities / Business Studies'),
    ProfileField('hscRoll', 'HSC রোল', ''),
    ProfileField('hscReg', 'HSC রেজিস্ট্রেশন', ''),
    ProfileField('hscBoard', 'HSC বোর্ড', ''),
    ProfileField('hscYear', 'HSC পাসের সাল', ''),
    ProfileField('hscGpa', 'HSC GPA', ''),
    ProfileField('gradExam', 'স্নাতক পরীক্ষার নাম', 'Honors / B.Sc Engineering / M.B.B.S.'),
    ProfileField('gradUniversity', 'স্নাতক বিশ্ববিদ্যালয়/প্রতিষ্ঠান', 'যেমন: National University'),
    ProfileField('gradSubject', 'স্নাতক বিষয়', ''),
    ProfileField('gradYear', 'স্নাতক পাসের সাল', ''),
    ProfileField('gradResult', 'স্নাতক ফলাফল (CGPA/বিভাগ)', ''),
    ProfileField('gradDuration', 'স্নাতক কোর্সের মেয়াদ', '03 Years / 04 Years / 05 Years'),
    ProfileField('mastersExam', 'মাস্টার্স পরীক্ষার নাম (থাকলে)', 'M.A / M.Sc / M.B.A'),
    ProfileField('mastersUniversity', 'মাস্টার্স বিশ্ববিদ্যালয়/প্রতিষ্ঠান', ''),
    ProfileField('mastersSubject', 'মাস্টার্স বিষয়', ''),
    ProfileField('mastersYear', 'মাস্টার্স পাসের সাল', ''),
    ProfileField('mastersResult', 'মাস্টার্স ফলাফল (CGPA/বিভাগ)', ''),
    ProfileField('mastersDuration', 'মাস্টার্স কোর্সের মেয়াদ', '01 Year / 02 Years'),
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
