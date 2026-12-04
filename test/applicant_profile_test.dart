import 'package:flutter_test/flutter_test.dart';
import 'package:my_manager/models/applicant_profile.dart';

void main() {
  test('encode/decode roundtrip — শুধু ভরা ফিল্ড থাকে', () {
    const p = ApplicantProfile({
      'nameEn': 'Hanif Sarder',
      'mobile': ' 01700000000 ',
      'nid': '',
    });
    final back = ApplicantProfile.decode(p.encode());
    expect(back.get('nameEn'), 'Hanif Sarder');
    expect(back.get('mobile'), '01700000000');
    expect(back.has('nid'), isFalse);
    expect(back.filledKeys, containsAll(['nameEn', 'mobile']));
    expect(back.filledKeys, isNot(contains('nid')));
  });

  test('ভাঙা JSON হলে ফাঁকা প্রোফাইল', () {
    expect(ApplicantProfile.decode('not json').filledKeys, isEmpty);
    expect(ApplicantProfile.decode(null).filledKeys, isEmpty);
    expect(ApplicantProfile.decode('').filledKeys, isEmpty);
  });

  test('derived autofill values — Yes/No ও If Applicable', () {
    const p = ApplicantProfile({
      'nid': '1234567890',
      'gradExam': 'Honors',
    });
    expect(p.valueForAutofill('nidHas'), 'Yes');
    expect(p.valueForAutofill('birthRegHas'), 'No');
    expect(p.valueForAutofill('passportHas'), 'No');
    expect(p.valueForAutofill('gradApplicable'), 'Yes');
    expect(p.valueForAutofill('mastersApplicable'), '');
    expect(p.filledKeys, containsAll(['nid', 'nidHas', 'gradApplicable']));
    expect(p.filledKeys, isNot(contains('mastersApplicable')));
  });

  test('missingTeletalkLabels — শর্তভিত্তিক ঘর', () {
    const p = ApplicantProfile({
      'nidHas': 'Yes',
      'maritalStatus': 'Married',
      'sscResultType': 'GPA(out of 5)',
      'gradExam': 'Honors',
    });
    final missing = p.missingTeletalkLabels();
    expect(missing, contains(ApplicantProfile.labelOf('nid')));
    expect(missing, contains(ApplicantProfile.labelOf('spouseName')));
    expect(missing, contains(ApplicantProfile.labelOf('sscGpa')));
    expect(missing, contains(ApplicantProfile.labelOf('presentUpazila')));
    expect(missing, contains(ApplicantProfile.labelOf('gradUniversity')));
    // মাস্টার্সের কোনো তথ্য না থাকলে মাস্টার্সের ঘর চাইবে না
    expect(missing, isNot(contains(ApplicantProfile.labelOf('mastersExam'))));
    // Division হলে GPA মান চাইবে না
    const q = ApplicantProfile({'sscResultType': '1st Division'});
    expect(q.missingTeletalkLabels(),
        isNot(contains(ApplicantProfile.labelOf('sscGpa'))));
  });

  test('dobMillis — dd/mm/yyyy ও yyyy-mm-dd', () {
    const a = ApplicantProfile({'dob': '05/03/1999'});
    expect(a.dobMillis(), DateTime(1999, 3, 5).millisecondsSinceEpoch);
    const b = ApplicantProfile({'dob': '1999-03-05'});
    expect(b.dobMillis(), DateTime(1999, 3, 5).millisecondsSinceEpoch);
    const c = ApplicantProfile({'dob': 'ভুল'});
    expect(c.dobMillis(), isNull);
  });
}
