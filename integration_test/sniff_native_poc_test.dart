// TEMPORARY STAGE-1 DIAGNOSTIC PROBE — not part of the default test suite.
//
// Verifies the local webview_windows native extension against a local fixture:
//   - setVirtualSize gives a non-zero 1280x720 DOM viewport
//   - webResourceResponse captures a cross-origin iframe media request with
//     Content-Type and real request headers
//   - getCookies includes a JS-set cookie
//   - setMuted applies through ICoreWebView2_8
//
// Run:
//   flutter test integration_test/sniff_native_poc_test.dart -d windows
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilipure/core/webview/vip_webview_service.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/webview_sniff_resolver.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_windows/webview_windows.dart';

const _mediaPath = '/media/test.m3u8';

Future<HttpServer> _startFixture() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final path = request.uri.path;
    if (path == _mediaPath || path == '/media/plain') {
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/vnd.apple.mpegurl',
      );
      request.response.headers.set('Access-Control-Allow-Origin', '*');
      request.response.write('#EXTM3U\n#EXT-X-VERSION:3\n');
      await request.response.close();
      return;
    }
    if (path == '/media/test.mp4') {
      request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
      request.response.headers.set('Access-Control-Allow-Origin', '*');
      request.response.add(List<int>.filled(1024 * 1024, 0));
      await request.response.close();
      return;
    }
    if (path == '/frame.html') {
      final port = request.connectionInfo?.localPort ?? 0;
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        'text/html; charset=utf-8',
      );
      request.response.write('''
<!doctype html>
<html><body>
<script>
  fetch('http://127.0.0.1:$port/media/test.m3u8').catch(function () {});
  var v = document.createElement('video');
  v.src = 'http://127.0.0.1:$port/media/test.mp4';
  document.body.appendChild(v);
</script>
</body></html>
''');
      await request.response.close();
      return;
    }
    final port = request.connectionInfo?.localPort ?? 0;
    request.response.headers.set(
      HttpHeaders.contentTypeHeader,
      'text/html; charset=utf-8',
    );
    if (path == '/engine.html') {
      request.response.headers.add(
        'Set-Cookie',
        'poc_http=1; Path=/; HttpOnly',
      );
      request.response.write('''
<!doctype html>
<html><body>
<script>
  document.cookie = 'poc=1; path=/';
  fetch('/media/plain').catch(function () {});
</script>
</body></html>
''');
      await request.response.close();
      return;
    }
    request.response.headers.add('Set-Cookie', 'poc_http=1; Path=/; HttpOnly');
    request.response.write('''
<!doctype html>
<html><body>
<script>
  document.cookie = 'poc=1; path=/';
  fetch('/media/test.m3u8').catch(function () {});
</script>
<iframe src="http://127.0.0.1:$port/frame.html"></iframe>
</body></html>
''');
    await request.response.close();
  });
  return server;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native sniff monitor and hidden viewport', (tester) async {
    final server = await _startFixture();
    final port = server.port;
    final pageUrl = 'http://127.0.0.1:$port/page.html';
    WebviewController? controller;
    StreamSubscription<WebResourceResponse>? monitor;

    addTearDown(() async {
      await monitor?.cancel();
      try {
        await controller?.loadUrl('about:blank');
        await controller?.dispose();
      } catch (_) {}
      await server.close(force: true);
    });

    await tester.runAsync(() async {
      await VipWebviewService.initialize();
      final c = WebviewController();
      controller = c;
      await c.initialize();
      final sized = await c.setVirtualSize(1280, 720);
      expect(sized, isTrue, reason: 'setVirtualSize should succeed');
      final muted = await c.setMuted(true);
      expect(muted, isTrue, reason: 'ICoreWebView2_8 mute should succeed');

      final responses = <WebResourceResponse>[];
      monitor = c.webResourceResponse.listen(responses.add);
      final monitorEnabled = await c.setNetworkMonitorEnabled(true);
      expect(monitorEnabled, isTrue, reason: 'network monitor should enable');

      await c.loadUrl(pageUrl);

      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(deadline) &&
          !responses.any((r) => r.url.contains('/media/test.m3u8'))) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      final viewport = await c.executeScript(
        'window.innerWidth + "x" + window.innerHeight',
      );
      // ignore: avoid_print
      print('[sniff-poc] viewport=$viewport');
      final size = viewport is String ? viewport.split('x') : const <String>[];
      expect(size.length, 2);
      expect(int.tryParse(size[0]) ?? 0, greaterThan(0));
      expect(int.tryParse(size[1]) ?? 0, greaterThan(0));

      final cookies = await c.getCookies(pageUrl);
      // ignore: avoid_print
      print('[sniff-poc] cookies=$cookies');
      expect(cookies, contains('poc=1'));
      expect(cookies, contains('poc_http=1'));

      final hls = responses.where((r) => r.url.contains('/media/test.m3u8'));
      expect(hls, isNotEmpty, reason: 'HLS response should be captured');
      final captured = hls.first;
      // ignore: avoid_print
      print(
        '[sniff-poc] hls url=${captured.url} '
        'status=${captured.statusCode} type=${captured.contentType} '
        'headers=${jsonEncode(captured.requestHeaders)}',
      );
      expect(captured.contentType.toLowerCase(), contains('mpegurl'));
      expect(
        captured.requestHeaders.keys.map((key) => key.toLowerCase()),
        contains('user-agent'),
      );
      expect(
        responses.any((r) => r.url.contains('/media/test.mp4')),
        isTrue,
        reason: 'cross-origin iframe MP4 should be captured',
      );

      await c.loadUrl('about:blank');
      await monitor?.cancel();
      monitor = null;
      final disabled = await c.setNetworkMonitorEnabled(false);
      expect(disabled, isTrue);
    });
  });

  testWidgets('SnifferEngine resolves a fixture with real headers', (
    tester,
  ) async {
    final server = await _startFixture();
    final port = server.port;
    final pageUrl = 'http://127.0.0.1:$port/engine.html';
    addTearDown(() async {
      WebViewSniffResolver.disposeSharedEngine();
      await server.close(force: true);
    });

    await tester.runAsync(() async {
      final resolver = WebViewSniffResolver(AnimeHttpClient());
      final stream = await resolver.resolve(
        pageUrl,
        AnimeSource(
          id: 'poc',
          name: 'PoC',
          type: AnimeSourceType.htmlCss,
          apiUrl: '',
        ),
      );
      expect(stream.kind, AnimeStreamKind.hls);
      expect(stream.url, contains('/media/plain'));
      expect(stream.headers['Cookie'], contains('poc=1'));
      expect(stream.headers['Cookie'], contains('poc_http=1'));
      expect(stream.headers['Referer'], pageUrl);
      expect(stream.headers['User-Agent'], isNotEmpty);
      // ignore: avoid_print
      print(
        '[sniff-poc] engine stream=${stream.url} headers=${stream.headers}',
      );
    });
  });
}
