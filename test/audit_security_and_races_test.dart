import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/live/live_danmaku_client.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/storage/app_storage.dart';
import 'package:bilipure/core/webview/in_app_link_policy.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _frame({
  required int headerLength,
  required int version,
  required int operation,
  required List<int> body,
}) {
  final total = headerLength + body.length;
  final bytes = Uint8List(total);
  final data = ByteData.sublistView(bytes);
  data.setUint32(0, total);
  data.setUint16(4, headerLength);
  data.setUint16(6, version);
  data.setUint32(8, operation);
  data.setUint32(12, 1);
  if (body.isNotEmpty) {
    bytes.setRange(headerLength, total, body);
  }
  return bytes;
}

void main() {
  test('isSafeExternalHttpUrl rejects non-http, empty host and CRLF URLs', () {
    expect(isSafeExternalHttpUrl('file:///C:/Windows/win.ini'), isFalse);
    expect(isSafeExternalHttpUrl('javascript:alert(1)'), isFalse);
    expect(isSafeExternalHttpUrl('https://example.com/?a=1\r\nb=2'), isFalse);
    expect(isSafeExternalHttpUrl('https:///no-host'), isFalse);
    expect(isSafeExternalHttpUrl('https://example.com/?a=1&b=2'), isTrue);
  });

  test('LiveDanmakuClient rejects headerLength > length and zlib bomb frames', () {
    final errors = <String>[];
    final client = LiveDanmakuClient(
      roomId: 1,
      info: const LiveDanmakuInfo(token: '', hosts: []),
      buvid: '',
      onMessage: (_) {},
      onState: (_) {},
      onError: errors.add,
    );

    // Crafted headerLength (32) > total length (16) used to throw RangeError.
    final badHeader = Uint8List(16);
    final bd = ByteData.sublistView(badHeader);
    bd.setUint32(0, 16);
    bd.setUint16(4, 32);
    bd.setUint16(6, 0);
    bd.setUint32(8, 5);
    bd.setUint32(12, 1);
    expect(() => client.parseFramesForTest(badHeader), returnsNormally);

    // Highly compressible > 4 MiB payload must trip bounded inflate cap.
    final zeros = Uint8List(5 * 1024 * 1024);
    final compressed = zlib.encode(zeros);
    final bomb = _frame(
      headerLength: 16,
      version: 2,
      operation: 5,
      body: compressed,
    );
    client.parseFramesForTest(bomb);
    expect(errors, isNotEmpty);

    // Deeply nested zlib frames must stop at max depth.
    var nested = _frame(
      headerLength: 16,
      version: 0,
      operation: 5,
      body: utf8.encode('{"cmd":"NOOP"}'),
    );
    for (var i = 0; i < 5; i++) {
      nested = _frame(
        headerLength: 16,
        version: 2,
        operation: 5,
        body: zlib.encode(nested),
      );
    }
    errors.clear();
    client.parseFramesForTest(nested);
    expect(errors.any((e) => e.contains('嵌套')), isTrue);
  });

  test('AnimeSource rejects invalid header keys and CRLF values', () {
    Map<String, Object?> baseJson(Map<String, String> headers) => {
      'id': 's1',
      'name': 'Test',
      'type': 'html_css',
      'baseUrl': 'https://example.com',
      'search': {
        'url': '/search?wd={keyword}',
        'method': 'GET',
        'list': '.item',
        'title': 'a@text',
        'detailUrl': 'a@href',
      },
      'detail': {
        'roadTabs': '.tabs li@text',
        'episodeLists': '.lists ul',
        'episodeItem': 'li a',
        'episodeTitle': '@text',
        'episodeUrl': '@href',
      },
      'headers': headers,
    };

    expect(
      () => AnimeSource.fromJson(baseJson({'Bad Key: X': 'value'})),
      throwsFormatException,
    );
    expect(
      () => AnimeSource.fromJson(baseJson({'X-Evil\r\nInjected': 'value'})),
      throwsFormatException,
    );
    expect(
      () => AnimeSource.fromJson(baseJson({'X-CRLF-Val': 'ok\r\nX-Two: 2'})),
      throwsFormatException,
    );

    final valid = AnimeSource.fromJson(
      baseJson({'Referer': 'https://example.com/'}),
    );
    expect(valid.headers, {'Referer': 'https://example.com/'});
  });

  test('CookieService.replaceSession clears stale ac_time_value when empty', () async {
    final jar = CookieJar();
    final cookies = CookieService(jar);
    await cookies.replaceSession(
      [
        Cookie('SESSDATA', 'acctA')..domain = '.bilibili.com'..path = '/',
        Cookie('bili_jct', 'csrfA')..domain = '.bilibili.com'..path = '/',
        Cookie('DedeUserID', '1001')..domain = '.bilibili.com'..path = '/',
      ],
      refreshToken: 'refreshA',
    );
    expect(await cookies.readRefreshToken(), 'refreshA');

    await cookies.replaceSession(
      [
        Cookie('SESSDATA', 'acctB')..domain = '.bilibili.com'..path = '/',
        Cookie('bili_jct', 'csrfB')..domain = '.bilibili.com'..path = '/',
        Cookie('DedeUserID', '1002')..domain = '.bilibili.com'..path = '/',
      ],
      refreshToken: '',
    );
    expect(await cookies.read('SESSDATA'), 'acctB');
    expect(await cookies.readRefreshToken(), isNull);
  });

  test('AppStorage atomic writes overwrite existing targets cleanly', () async {
    final dir = await Directory.systemTemp.createTemp('kirami_atomic_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/state.json');
    await AppStorage.writeFileAtomically(file, '{"v":1}');
    await Future.wait([
      for (var i = 2; i <= 6; i++)
        AppStorage.writeFileAtomically(file, '{"v":$i}'),
    ]);
    expect(await file.readAsString(), matches(RegExp(r'^\{"v":[2-6]\}$')));

    final bin = File('${dir.path}/blob.bin');
    await AppStorage.writeBytesAtomically(bin, [1, 2, 3]);
    await AppStorage.writeBytesAtomically(bin, [4, 5, 6, 7]);
    expect(await bin.readAsBytes(), [4, 5, 6, 7]);
    final leftovers = dir
        .listSync()
        .where((e) => e.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });
}
