import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_installer.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_asr_test_helpers.dart';

void main() {
  test('distribution manifest URLs keep HTTPS primary and GitHub fallback', () {
    expect(AsrDistribution.manifestPrimaryUrl,
        'https://kirami.otakusdremingworld.xyz/asr/asr-manifest.json');
    expect(AsrDistribution.manifestIpFallbackUrl, isEmpty);
    expect(AsrDistribution.manifestFallbackUrl,
        'https://raw.githubusercontent.com/notrespond/kirami-releases/main/asr/asr-manifest.json');
    expect(AsrDistribution.manifestUrls, [
      AsrDistribution.manifestPrimaryUrl,
      AsrDistribution.manifestFallbackUrl,
    ]);
    expect(
      AsrArchiveSpec.isAllowedArtifactUri(
        Uri.parse('http://127.0.0.1/kirami/asr/runtime/x.zip'),
      ),
      isTrue,
    );
    expect(
      AsrArchiveSpec.isAllowedArtifactUri(
        Uri.parse('https://kirami.otakusdremingworld.xyz/asr/runtime/x.zip'),
      ),
      isTrue,
    );
    expect(
      AsrArchiveSpec.isAllowedArtifactUri(
        Uri.parse('http://example.com/asr/runtime/x.zip'),
      ),
      isFalse,
    );
  });

  test('manifest parser accepts valid HTTPS and loopback URLs', () {
    final json = manifestJson(
      runtimeUrl: 'http://127.0.0.1/kirami/plugins/asr/runtime.zip',
      runtimeUrls: [
        'http://127.0.0.1/kirami/plugins/asr/runtime.zip',
        'https://github.com/notrespond/kirami-releases/releases/download/x/runtime.zip',
      ],
      modelUrl: 'https://example.com/zh_en.zip',
    );
    final manifest = AsrManifest.tryParse(jsonDecode(json));
    expect(manifest, isNotNull);
    expect(manifest!.runtime.id, AsrDistribution.runtimeId);
    expect(manifest.models[AsrDistribution.modelPack]!.id, AsrDistribution.modelId);
    expect(manifest.totalArchiveBytes, 20);
  });

  test('manifest parser rejects unsafe variants', () {
    const zeroHash =
        '0000000000000000000000000000000000000000000000000000000000000000';
    final base = manifestJson(
      runtimeUrl: 'https://example.com/runtime.zip',
      modelUrl: 'https://example.com/zh_en.zip',
    );
    Map<String, dynamic> decode() => jsonDecode(base) as Map<String, dynamic>;

    final httpOther = decode();
    (httpOther['runtime'] as Map)['archive'] = {
      'urls': ['http://evil.example.com/runtime.zip'],
      'size': 10,
      'sha256': zeroHash,
    };
    expect(AsrManifest.tryParse(httpOther), isNull);

    final badHash = decode();
    ((badHash['models'] as Map)['zh_en'] as Map)['archive'] = {
      'urls': ['https://example.com/m.zip'],
      'size': 10,
      'sha256': 'xyz',
    };
    expect(AsrManifest.tryParse(badHash), isNull);

    final badPlugin = decode()..['plugin'] = 'other';
    expect(AsrManifest.tryParse(badPlugin), isNull);

    final traversalId = decode();
    (traversalId['runtime'] as Map)['id'] = '../evil';
    expect(AsrManifest.tryParse(traversalId), isNull);

    final reservedId = decode();
    (reservedId['runtime'] as Map)['id'] = 'CON';
    expect(AsrManifest.tryParse(reservedId), isNull);

    final badEntry = decode();
    (badEntry['runtime'] as Map)['entry'] = '..\\evil.exe';
    expect(AsrManifest.tryParse(badEntry), isNull);
  });

  test('safe zip extraction writes flat files and rejects traversal', () async {
    final dir = await Directory.systemTemp.createTemp('asr-zip-test-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final zip = createZipBytes({
      'kirami-asr.exe': utf8.encode('exe'),
      'LICENSES/ASR_NOTICE.md': utf8.encode('notice'),
    });
    final zipPath = '${dir.path}/ok.zip';
    await File(zipPath).writeAsBytes(zip);
    final target = '${dir.path}/out';
    await extractAsrZipSafely(zipPath, target);
    expect(await File('$target/kirami-asr.exe').readAsString(), 'exe');
    expect(await File('$target/LICENSES/ASR_NOTICE.md').readAsString(), 'notice');

    final escape = createZipBytes({
      '../escape.txt': utf8.encode('bad'),
      'ok.txt': utf8.encode('ok'),
    });
    final escapePath = '${dir.path}/escape.zip';
    await File(escapePath).writeAsBytes(escape);
    await expectLater(
      extractAsrZipSafely(escapePath, '${dir.path}/out2'),
      throwsA(isA<FormatException>()),
    );
    expect(await File('${dir.path}/escape.txt').exists(), isFalse);

    final absolute = createZipBytes({'C:/evil.txt': utf8.encode('bad')});
    final absolutePath = '${dir.path}/absolute.zip';
    await File(absolutePath).writeAsBytes(absolute);
    await expectLater(
      extractAsrZipSafely(absolutePath, '${dir.path}/out3'),
      throwsA(isA<FormatException>()),
    );
  });

  test('sha256 and directory helpers compute real values', () async {
    final dir = await Directory.systemTemp.createTemp('asr-hash-test-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final bytes = Uint8List.fromList(utf8.encode('hello asr'));
    final file = File('${dir.path}/a.bin');
    await file.writeAsBytes(bytes);
    expect(await computeFileSha256(file.path), sha256.convert(bytes).toString());
    expect(await computeDirectoryBytes(dir.path), bytes.length);
    await deleteDirectoryIsolated(dir.path);
    expect(await dir.exists(), isFalse);
  });
}
