import 'package:bilipure/core/network/wbi_signer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const keys = WbiKeys(
    '7cd084941338484aae1ad9425b84077c',
    '4932caff0ff746eab6f01bf08b70ac45',
  );

  test('extracts the mixin key with the official mapping', () {
    expect(keys.mixinKey, 'ea1db124af3c7062474693fa704f4ff8');
  });

  test('sorts, filters, encodes and hashes WBI parameters', () {
    final signed = WbiSigner.signWithKeys(
      {'z': 'a b', 'foo': "!*'()", 'empty': null, 'page': 1},
      keys,
      timestamp: 1700000000,
    );
    expect(signed['wts'], '1700000000');
    expect(signed['foo'], '');
    expect(signed['z'], 'a b');
    expect(signed['w_rid'], 'fc4a9bed85e0df3f9fb5dbbe718af4d3');
  });

  test('rejects malformed image keys', () {
    expect(
      () => WbiKeys.fromNavigation(const {'wbi_img': {}}),
      throwsFormatException,
    );
  });

  test(
    'preserves unicode and JSON pagination while removing stale signatures',
    () {
      final input = <String, Object?>{
        'keyword': '动画 / A&B',
        'pagination_str': '{"offset":"next"}',
        'wts': 1,
        'w_rid': 'stale',
      };
      final signed = WbiSigner.signWithKeys(input, keys, timestamp: 1700000000);
      expect(signed['keyword'], '动画 / A&B');
      expect(signed['pagination_str'], '{"offset":"next"}');
      expect(signed['wts'], '1700000000');
      expect(signed['w_rid'], isNot('stale'));
      expect(input['wts'], 1);
      expect(
        WbiSigner.canonicalQuery({'keyword': '动画 / A&B'}),
        'keyword=%E5%8A%A8%E7%94%BB%20%2F%20A%26B',
      );
    },
  );

  test(
    'coalesces refreshes, expires cache and recovers from loading errors',
    () async {
      var calls = 0;
      var now = DateTime(2026, 11, 8);
      var fail = false;
      final signer = WbiSigner(
        loadKeys: () async {
          calls++;
          await Future<void>.delayed(Duration.zero);
          if (fail) throw const FormatException('key endpoint unavailable');
          return keys;
        },
        now: () => now,
      );
      await Future.wait([signer.getKeys(), signer.getKeys(), signer.getKeys()]);
      expect(calls, 1);
      await signer.getKeys();
      expect(calls, 1);
      now = now.add(const Duration(hours: 7));
      fail = true;
      await expectLater(signer.getKeys(), throwsFormatException);
      fail = false;
      await signer.getKeys();
      expect(calls, 3);
    },
  );
}
