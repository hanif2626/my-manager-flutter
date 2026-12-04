import 'dart:convert';

/// চাকরির আবেদন ফর্ম অটোফিলের জন্য আবেদনকারীর তথ্য।
/// ভল্টে 'profile' ধরনের এন্ট্রির secret-এ JSON আকারে থাকে (ভল্টের মতোই
/// এনক্রিপ্টেড স্টোরেজে) — আলাদা কোনো প্লেইন কপি রাখা হয় না।
class ApplicantProfile {
  final Map<String, String> values;
  const ApplicantProfile(this.values);

  String get(String key) => values[key]?.trim() ?? '';
  bool has(String key) => get(key).isNotEmpty;

  static const hasKeys = ['nidHas', 'birthRegHas', 'passportHas'];
  static const _gradKeys = [
    'gradExam', 'gradUniversity', 'gradSubject', 'gradYear',
    'gradResultType', 'gradResult', 'gradDuration',
  ];
  static const _mastersKeys = [
    'mastersExam', 'mastersUniversity', 'mastersSubject', 'mastersYear',
    'mastersResultType', 'mastersResult', 'mastersDuration',
  ];

  /// অটোফিলে পাঠানোর মান। Yes/No ঘরের জন্য নম্বর থাকলে Yes; Birth/Passport
  /// ফাঁকা কিন্তু NID থাকলে No ধরা হয়, যাতে ওয়েব ফর্মে Select পড়ে না থাকে।
  String valueForAutofill(String key) {
    switch (key) {
      case 'nidHas':
        return has('nid') ? 'Yes' : get('nidHas');
      case 'birthRegHas':
        if (has('birthReg')) return 'Yes';
        final v = get('birthRegHas');
        return v.isNotEmpty ? v : (has('nid') ? 'No' : '');
      case 'passportHas':
        if (has('passportNo')) return 'Yes';
        final v = get('passportHas');
        return v.isNotEmpty ? v : (has('nid') ? 'No' : '');
      case 'gradApplicable':
        return _gradKeys.any(has) ? 'Yes' : '';
      case 'mastersApplicable':
        return _mastersKeys.any(has) ? 'Yes' : '';
      case 'sscGroup':
      case 'hscGroup':
        return canonicalGroup(get(key));
      default:
        return get(key);
    }
  }

  /// Teletalk-এর Group ড্রপডাউনে মাত্র পাঁচটি অপশন থাকে। প্রোফাইলের গ্রুপ
  /// সেই পাঁচটির বাইরে হলে (Agriculture, Home Economics ইত্যাদি) সাইটে
  /// "Other" বসবে; বানান/কেসের ছোট পার্থক্য canonical রূপে আসবে।
  static String canonicalGroup(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return '';
    const site = [
      'Business Studies', 'General', 'Humanities', 'Science', 'Other',
    ];
    final n = normalizeOption(v);
    for (final s in site) {
      if (normalizeOption(s) == n) return s;
    }
    const synonyms = {
      'business': 'Business Studies',
      'commerce': 'Business Studies',
      'arts': 'Humanities',
      'agriculture': 'Other',
      'home economics': 'Other',
      'islamic studies': 'Other',
      'music': 'Other',
      'arts and crafts': 'Other',
    };
    return synonyms[n] ?? v;
  }

  /// অপশন মেলানোর জন্য স্বাভাবিক রূপ: ছোট হাতের, ডট ও apostrophe-এর
  /// ভিন্ন রূপ (` ' ’) বাদ, বাকি যতিচিহ্ন ফাঁকা জায়গা, অতিরিক্ত ফাঁকা সংকুচিত।
  /// যেমন "S.S.C" ও "SSC" এক হয়, "Cox`s Bazar" ও "Cox's Bazar" এক হয়।
  static String normalizeOption(String s) {
    final noDots = s.toLowerCase().replaceAll(RegExp(r"[.`'’‘]"), '');
    return noDots
        .replaceAll(RegExp(r'[^a-z0-9\u0980-\u09FF]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  List<String> get filledKeys {
    final out = fields.map((f) => f.key).where(has).toList();
    for (final k in [...hasKeys, 'gradApplicable', 'mastersApplicable']) {
      if (valueForAutofill(k).isNotEmpty && !out.contains(k)) out.add(k);
    }
    return out;
  }

  /// Teletalk ফর্মে লাগবে এমন ঘর প্রোফাইলে ফাঁকা থাকলে শুধু ঘরের নামের
  /// তালিকা (মান নয়) — Apply-এর আগে সতর্ক করতে।
  List<String> missingTeletalkLabels() {
    final out = <String>[];
    void need(String key) {
      if (!has(key)) out.add(labelOf(key));
    }

    for (final k in [
      'nameEn', 'nameBn', 'fatherEn', 'fatherBn', 'motherEn', 'motherBn',
      'dob', 'gender', 'religion', 'mobile', 'email', 'maritalStatus',
    ]) {
      need(k);
    }
    if (valueForAutofill('nidHas') == 'Yes') need('nid');
    if (!has('nid') && valueForAutofill('nidHas').isEmpty) {
      out.add(labelOf('nid'));
    }
    if (valueForAutofill('birthRegHas') == 'Yes') need('birthReg');
    if (valueForAutofill('passportHas') == 'Yes') need('passportNo');
    if (get('maritalStatus').toLowerCase() == 'married') need('spouseName');
    for (final k in [
      'presentVillage', 'presentDistrict', 'presentUpazila',
      'presentPostOffice', 'presentPostCode',
      'permanentVillage', 'permanentDistrict', 'permanentUpazila',
      'permanentPostOffice', 'permanentPostCode',
    ]) {
      need(k);
    }
    for (final level in ['ssc', 'hsc']) {
      need('${level}Exam');
      need('${level}Roll');
      need('${level}Group');
      need('${level}Board');
      need('${level}ResultType');
      if (get('${level}ResultType').toUpperCase().contains('GPA')) {
        need('${level}Gpa');
      }
      need('${level}Year');
    }
    if (_gradKeys.any(has)) {
      for (final k in _gradKeys) {
        need(k);
      }
    }
    if (_mastersKeys.any(has)) {
      for (final k in _mastersKeys) {
        need(k);
      }
    }
    return out;
  }

  String encode() => jsonEncode({
        for (final f in fields)
          if (has(f.key)) f.key: get(f.key),
        for (final k in hasKeys)
          if (has(k)) k: get(k),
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

  /// জন্মতারিখের ISO রূপ (yyyy-MM-dd)। Chrome-এর date ঘর TEXT হিসেবে আসে
  /// এবং শুধু এই রূপটাই নেয়; dd/mm/yyyy পাঠালে নীরবে বাদ পড়ে।
  String? dobIso() {
    final v = get('dob');
    if (v.isEmpty) return null;
    final slash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(v);
    final dash = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(v);
    int? y, m, d;
    if (slash != null) {
      d = int.parse(slash.group(1)!);
      m = int.parse(slash.group(2)!);
      y = int.parse(slash.group(3)!);
    } else if (dash != null) {
      y = int.parse(dash.group(1)!);
      m = int.parse(dash.group(2)!);
      d = int.parse(dash.group(3)!);
    }
    if (y == null || m == null || d == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return '$y-${two(m)}-${two(d)}';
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
    ProfileField('spouseName', 'স্বামী/স্ত্রীর নাম (বিবাহিত হলে)', ''),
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
    ProfileField('sscResultType', 'SSC ফলাফলের ধরন', 'GPA(out of 5) / 1st Division'),
    ProfileField('sscGpa', 'SSC GPA/ফলাফলের মান', ''),
    ProfileField('hscExam', 'HSC পরীক্ষার নাম', 'H.S.C / Alim / Diploma-in-Engineering'),
    ProfileField('hscGroup', 'HSC গ্রুপ/বিষয়', 'Science / Humanities / Business Studies'),
    ProfileField('hscRoll', 'HSC রোল', ''),
    ProfileField('hscReg', 'HSC রেজিস্ট্রেশন', ''),
    ProfileField('hscBoard', 'HSC বোর্ড', ''),
    ProfileField('hscYear', 'HSC পাসের সাল', ''),
    ProfileField('hscResultType', 'HSC ফলাফলের ধরন', 'GPA(out of 5) / 1st Division'),
    ProfileField('hscGpa', 'HSC GPA/ফলাফলের মান', ''),
    ProfileField('gradExam', 'স্নাতক পরীক্ষার নাম', 'Honors / B.Sc Engineering / M.B.B.S.'),
    ProfileField('gradUniversity', 'স্নাতক বিশ্ববিদ্যালয়/প্রতিষ্ঠান', 'যেমন: National University'),
    ProfileField('gradSubject', 'স্নাতক বিষয়', ''),
    ProfileField('gradYear', 'স্নাতক পাসের সাল', ''),
    ProfileField('gradResultType', 'স্নাতক ফলাফলের ধরন', 'CGPA(out of 4) / 1st Class'),
    ProfileField('gradResult', 'স্নাতক ফলাফল (CGPA/বিভাগ)', ''),
    ProfileField('gradDuration', 'স্নাতক কোর্সের মেয়াদ', '03 Years / 04 Years / 05 Years'),
    ProfileField('mastersExam', 'মাস্টার্স পরীক্ষার নাম (থাকলে)', 'M.A / M.Sc / M.B.A'),
    ProfileField('mastersUniversity', 'মাস্টার্স বিশ্ববিদ্যালয়/প্রতিষ্ঠান', ''),
    ProfileField('mastersSubject', 'মাস্টার্স বিষয়', ''),
    ProfileField('mastersYear', 'মাস্টার্স পাসের সাল', ''),
    ProfileField('mastersResultType', 'মাস্টার্স ফলাফলের ধরন', 'CGPA(out of 4) / 1st Class'),
    ProfileField('mastersResult', 'মাস্টার্স ফলাফল (CGPA/বিভাগ)', ''),
    ProfileField('mastersDuration', 'মাস্টার্স কোর্সের মেয়াদ', '01 Year / 02 Years'),
  ];


  // ── Teletalk ফর্মের ড্রপডাউন অপশন (tax18 পেজ থেকে যাচাই করা) ──
  static const districts = [
    'Bagerhat','Bandarban','Barguna','Barishal','Bhola','Bogura','Brahmanbaria','Chandpur',
    'Chapai Nawabganj','Chattogram','Chuadanga',"Cox's Bazar",'Cumilla','Dhaka','Dinajpur',
    'Faridpur','Feni','Gaibandha','Gazipur','Gopalganj','Habiganj','Jamalpur','Jashore',
    'Jhalakathi','Jhenaidah','Joypurhat','Khagrachhari','Khulna','Kishoreganj','Kurigram',
    'Kushtia','Lakshmipur','Lalmonirhat','Madaripur','Magura','Manikganj','Meherpur',
    'Moulvibazar','Munshiganj','Mymensingh','Naogaon','Narail','Narayanganj','Narsingdi',
    'Natore','Netrokona','Nilphamari','Noakhali','Pabna','Panchagarh','Patuakhali',
    'Pirojpur','Rajbari','Rajshahi','Rangamati','Rangpur','Satkhira','Shariatpur',
    'Sherpur','Sirajganj','Sunamganj','Sylhet','Tangail','Thakurgaon',
  ];
  static const boards = [
    'Barishal','Chattogram','Cumilla','Dhaka','Dinajpur','Jashore','Madrasah','Mymensingh',
    'Rajshahi','Sylhet','Open University','Edexcel International','Cambridge International - IGCE',
    'Pharmacy Council of Bangladesh','The State Medical Faculty of Bangladesh',
    'Bangladesh Technical Education Board (BTEB)','Other',
  ];
  static List<String> get years =>
      [for (var y = 2026; y >= 2004; y--) '$y'];
  // Teletalk-এর Group অপশন মাত্র পাঁচটি; বাকিগুলো প্রোফাইলে রাখা যায়,
  // অটোফিলে সেগুলো "Other" হয়ে বসে (canonicalGroup দেখো)।
  static const groups = [
    'Science','Humanities','Business Studies','General','Other',
    'Agriculture','Home Economics','Islamic Studies','Music','Arts and Crafts',
  ];
  static const universities = [
    'National University','Bangladesh Open University','University of Dhaka','Dhaka University',
    'University of Rajshahi','Rajshahi University','University of Chittagong','Chittagong University',
    'Jahangirnagar University','Jagannath University','Khulna University','University of Barisal',
    'Barisal University','Comilla University','University of Comilla','Begum Rokeya University, Rangpur',
    'Rangpur University','Jessore University of Science & Technology','Jatiya Kabi Kazi Nazrul Islam University',
    'Islamic University','Islamic University, Bangladesh','Islamic University, Kushtia',
    'Shahjalal University of Science & Technology','Hajee Mohammad Danesh Science & Technology University',
    'Pabna University of Science and Technology','Mawlana Bhashani Science and Technology University',
    'Noakhali Science & Technology University','Patuakhali Science And Technology University',
    'Bangladesh Agricultural University,Mymensingh','Sher-e-Bangla Agricultural University',
    'Sylhet Agricultural University','Khulna Agricultural University','Gazipur Agricultural University',
    'Bangladesh University of Engineering & Technology','Chittagong University of Engineering & Technology',
    'Khulna University of Engineering and Technology','Rajshahi University of Engineering & Technology',
    'Dhaka University of Engineering & Technology','Hajee Mohammad Danesh Science & Technology University',
    'Bangladesh University of Professionals','Bangladesh University of Textiles','Bangladesh Maritime University',
    'Aviation and Aerospace University, Bangladesh (AAUB)','Bangabandhu Sheikh Mujibur Rahman Maritime University',
    'Dhaka Medical College','Sir Salimullah Medical College','Shaheed Suhrawardy Medical College',
    'Mymensingh Medical College','Rajshahi Medical College','Khulna Medical College','Sylhet MAG Osmani Medical College',
    'Chittagong Medical College','Sher-E-Bangla Medical College','Rangpur Medical College',
    'North South University','BRAC University','East West University','Independent University, Bangladesh',
    'American International University Bangladesh','Daffodil International University','United International University',
    'Ahsanullah University of Science and Technology','International Islamic University, Chittagong',
    'University of Asia Pacific','The University of Asia Pacific','Southeast University','Green University of Bangladesh',
    'University of Liberal Arts Bangladesh','Stamford University, Bangladesh','ASA University Bangladesh',
    'City University','Dhaka International University','Eastern University','Gono Bishwabidyalay, Savar, Dhaka',
    'Manarat International University','Northern University Bangladesh','Primeasia University','Sonargaon University',
    'Uttara University','Varendra University','World University of Bangladesh','Other',
  ];

  /// কোন ফিল্ডে ড্রপডাউন আসবে (Teletalk ফর্মের অপশন হুবহু)।
  static Map<String, List<String>> get options => {
        'gender': ['Male', 'Female', 'Third Gender'],
        'religion': ['Islam', 'Hinduism', 'Buddhism', 'Christianity', 'Other'],
        'nationality': ['Bangladeshi'],
        'maritalStatus': ['Single', 'Married', 'Other'],
        'quota': [
          'Not Applicable', 'Child of Freedom Fighter', 'Child of Martyred Freedom Fighter',
          'Child of War Heroine (Birangana)', 'Physically Challenged', 'Ethnic Minority', 'Third Gender',
        ],
        'departmentalStatus': [
          'Not Applicable', 'Govt. Employee', 'Semi Govt. Employee', 'Autonomous', 'Departmental Candidate',
        ],
        'district': districts,
        'presentDistrict': districts,
        'permanentDistrict': districts,
        'sscExam': ['S.S.C', 'Dakhil', 'S.S.C Vocational', 'O Level/Cambridge', 'S.S.C Equivalent', 'Dakhil Vocational'],
        'hscExam': ['H.S.C', 'Alim', 'Business Management', 'Diploma-in-Engineering', 'A Level/Sr. Cambridge', 'H.S.C Equivalent', 'Diploma in Medical Technology', 'H.S.C Vocational', 'H.S.C (BM)', 'Diploma in Pharmacy'],
        'sscGroup': groups,
        'hscGroup': groups,
        'sscBoard': boards,
        'hscBoard': ['DIBS (Dhaka)', ...boards],
        'sscResultType': ['GPA(out of 5)', 'GPA(out of 4)', '1st Division', '2nd Division', '3rd Division'],
        'hscResultType': ['GPA(out of 5)', 'GPA(out of 4)', '1st Division', '2nd Division', '3rd Division', 'Passed'],
        'gradResultType': ['CGPA(out of 4)', 'CGPA(out of 5)', '1st Class', '2nd Class', 'Passed'],
        'mastersResultType': ['CGPA(out of 4)', 'CGPA(out of 5)', '1st Class', '2nd Class', '3rd Class'],
        'sscYear': years,
        'hscYear': years,
        'gradYear': years,
        'mastersYear': years,
        'gradExam': ['B.Sc Engineering', 'B.Sc in Agricultural Science', 'M.B.B.S./B.D.S', 'Honors', 'Pass Course', 'Fazil', 'B.B.A', 'Graduation Equivalent'],
        'mastersExam': ['M.A', 'M.S.S', 'M.Sc', 'M.Com', 'M.B.A', 'L.L.M', 'Kamil', 'Masters Equivalent'],
        'gradUniversity': universities,
        'mastersUniversity': universities,
        'gradDuration': ['03 Years', '04 Years', '05 Years'],
        'mastersDuration': ['01 Year', '1.5 Years', '02 Years', '2.5 Years', '03 Years', '3+ Years'],
      };

  static String labelOf(String key) {
    switch (key) {
      case 'nidHas':
        return 'National ID (Yes/No)';
      case 'birthRegHas':
        return 'Birth Registration (Yes/No)';
      case 'passportHas':
        return 'Passport ID (Yes/No)';
      case 'gradApplicable':
        return 'Graduation — If Applicable';
      case 'mastersApplicable':
        return 'Masters — If Applicable';
      default:
        return fields.where((f) => f.key == key).firstOrNull?.label ?? key;
    }
  }
}

class ProfileField {
  final String key;
  final String label;
  final String hint;
  const ProfileField(this.key, this.label, this.hint);
}
