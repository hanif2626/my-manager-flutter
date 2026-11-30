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

  test('dobMillis — dd/mm/yyyy ও yyyy-mm-dd', () {
    const a = ApplicantProfile({'dob': '05/03/1999'});
    expect(a.dobMillis(), DateTime(1999, 3, 5).millisecondsSinceEpoch);
    const b = ApplicantProfile({'dob': '1999-03-05'});
    expect(b.dobMillis(), DateTime(1999, 3, 5).millisecondsSinceEpoch);
    const c = ApplicantProfile({'dob': 'ভুল'});
    expect(c.dobMillis(), isNull);
  });
}
