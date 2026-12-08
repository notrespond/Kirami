import 'dart:io';

import 'package:bilipure/core/storage/app_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('retries Windows access-denied / sharing violations', () async {
    var calls = 0;
    final result = await AppStorage.retryFileSystem(() async {
      calls++;
      if (calls <= 2) {
        throw FileSystemException('denied', '', OSError('denied', 5));
      }
      return 'ok';
    });
    expect(result, 'ok');
    expect(calls, 3);
  });

  test('does not retry unrelated file errors', () async {
    var calls = 0;
    await expectLater(
      AppStorage.retryFileSystem(() async {
        calls++;
        throw FileSystemException('missing', '', OSError('missing', 2));
      }),
      throwsA(isA<FileSystemException>()),
    );
    expect(calls, 1);
  });

  test('writes atomically and replaces the previous file', () async {
    final directory = await Directory.systemTemp.createTemp(
      'bilipure-storage-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/value.json');
    await AppStorage.writeFileAtomically(file, '{"value":1}');
    expect(await file.readAsString(), '{"value":1}');
    await AppStorage.writeFileAtomically(file, '{"value":2}');
    expect(await file.readAsString(), '{"value":2}');
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });
}
