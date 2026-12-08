import 'package:bilipure/utils/bvid.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('converts known BV and AV examples in both directions', () {
    const examples = {
      'BV17x411w7KC': 170001,
      'BV1L9Uoa9EUx': 111298867365120,
      'BV1wRsV6gEeF': 117614726617753,
      'BV1xx411c7mD': 2,
    };
    examples.forEach((bvid, aid) {
      expect(bvidToAid(bvid), aid, reason: bvid);
      expect(aidToBvid(aid), bvid, reason: '$aid');
      expect(resolveBvidAid(bvid), aid, reason: bvid);
    });
  });

  test('rejects malformed or non-round-tripping ids', () {
    expect(bvidToAid(''), 0);
    expect(bvidToAid('BV1'), 0);
    expect(bvidToAid('BV1000000000'), 0);
    expect(resolveBvidAid('BV1000000000'), 0);
    expect(resolveBvidAid('BV1'), 0);
  });
}
