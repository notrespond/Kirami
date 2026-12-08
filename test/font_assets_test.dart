import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bundled HarmonyOS Sans SC fonts are valid static TTFs', () {
    const names = [
      'HarmonyOS_Sans_SC_Regular.ttf',
      'HarmonyOS_Sans_SC_Medium.ttf',
      'HarmonyOS_Sans_SC_SemiBold.ttf',
    ];
    for (final name in names) {
      final file = File('assets/fonts/$name');
      expect(file.existsSync(), isTrue, reason: name);
      final length = file.lengthSync();
      expect(
        length,
        inInclusiveRange(5 * 1024 * 1024, 12 * 1024 * 1024),
        reason: '$name size $length',
      );
      final raf = file.openSync();
      final magic = raf.readSync(4);
      raf.closeSync();
      expect(magic, [0x00, 0x01, 0x00, 0x00], reason: '$name magic');
    }
  });
}
