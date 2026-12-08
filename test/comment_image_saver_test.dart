import 'dart:typed_data';

import 'package:bilipure/core/content/comment_image_saver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inferImageExtension detects magic headers and falls back to URL', () {
    expect(
      inferImageExtension(
        'https://i0.hdslb.com/a.bin',
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0, 0, 0, 0, 0]),
      ),
      'png',
    );
    expect(
      inferImageExtension(
        'https://i0.hdslb.com/a',
        Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0]),
      ),
      'jpg',
    );
    expect(
      inferImageExtension(
        'https://i0.hdslb.com/a',
        Uint8List.fromList([
          0x52,
          0x49,
          0x46,
          0x46,
          0,
          0,
          0,
          0,
          0x57,
          0x45,
          0x42,
          0x50,
        ]),
      ),
      'webp',
    );
    expect(inferImageExtension('https://i0.hdslb.com/photo.gif'), 'gif');
  });

  test('saveCommentImage normalizes URL, writes bytes and handles cancel', () async {
    late String loadedUrl;
    String? writtenPath;
    Uint8List? writtenBytes;
    final sample = Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
    ]);

    final saved = await saveCommentImage(
      '//i0.hdslb.com/bfs/new_dyn/pic.jpg',
      loadBytes: (url) async {
        loadedUrl = url;
        return sample;
      },
      pickSavePath: (suggestedName, ext) async {
        expect(suggestedName, 'pic.png');
        expect(ext, 'png');
        return r'C:\tmp\saved_pic';
      },
      writeFile: (path, bytes) async {
        writtenPath = path;
        writtenBytes = bytes;
      },
    );

    expect(loadedUrl, 'https://i0.hdslb.com/bfs/new_dyn/pic.jpg');
    expect(saved, r'C:\tmp\saved_pic.png');
    expect(writtenPath, r'C:\tmp\saved_pic.png');
    expect(writtenBytes, sample);

    var wroteCancelled = false;
    final cancelled = await saveCommentImage(
      'https://i0.hdslb.com/bfs/new_dyn/pic.jpg',
      loadBytes: (_) async => sample,
      pickSavePath: (_, _) async => null,
      writeFile: (_, _) async => wroteCancelled = true,
    );
    expect(cancelled, isNull);
    expect(wroteCancelled, isFalse);
  });
}
