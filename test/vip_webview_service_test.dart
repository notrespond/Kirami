import 'dart:io';

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/webview/vip_webview_service.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pluginChannel = MethodChannel('io.jns.webview.win');
  late Directory tempDir;
  late List<String> cookieCalls;
  bool throwMissing = false;
  bool throwPlatform = false;
  bool releaseIdleResult = true;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bilipure-vip-wv-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, (call) async {
          if (call.method == 'getWebViewVersion') return '130.0.0.0';
          if (call.method == 'initializeEnvironment') return null;
          return null;
        });
    await VipWebviewService.initialize(supportDirectory: tempDir);
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pluginChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VipWebviewService.channel, null);
    await tempDir.delete(recursive: true);
  });

  setUp(() {
    cookieCalls = <String>[];
    throwMissing = false;
    throwPlatform = false;
    releaseIdleResult = true;
    VipWebviewService.idleReleaseDelayOverrideForTesting =
        const Duration(milliseconds: 50);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(VipWebviewService.channel, (call) async {
          cookieCalls.add(call.method);
          if (call.method == 'releaseIdle') {
            if (throwMissing) {
              throw MissingPluginException('not implemented');
            }
            if (throwPlatform) {
              throw PlatformException(code: 'busy', message: 'busy');
            }
            return releaseIdleResult;
          }
          return null;
        });
  });

  tearDown(() async {
    VipWebviewService.idleReleaseDelayOverrideForTesting = null;
    throwMissing = false;
    throwPlatform = false;
    await VipWebviewService.releaseIdle();
  });

  test('releaseIdle returns false safely on MissingPluginException and PlatformException', () async {
    throwMissing = true;
    expect(await VipWebviewService.releaseIdle(), isFalse);

    throwMissing = false;
    throwPlatform = true;
    expect(await VipWebviewService.releaseIdle(), isFalse);

    throwPlatform = false;
    releaseIdleResult = false;
    expect(await VipWebviewService.releaseIdle(), isFalse);

    releaseIdleResult = true;
    expect(await VipWebviewService.releaseIdle(), isTrue);
  });

  test('sync and clearSession debounce idle releaseIdle calls', () async {
    final jar = CookieJar();
    await jar.saveFromResponse(
      Uri.https('account.bilibili.com'),
      [Cookie('SESSDATA', 'abc')..domain = '.bilibili.com'..path = '/'],
    );
    final service = CookieService(jar);

    await VipWebviewService.sync(service);
    expect(cookieCalls, ['replaceCookies']);

    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(cookieCalls, ['replaceCookies']);

    // Resets the debounce timer so releaseIdle fires once after clearSession.
    await VipWebviewService.clearSession();
    expect(cookieCalls, ['replaceCookies', 'replaceCookies']);

    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(cookieCalls, ['replaceCookies', 'replaceCookies']);

    await Future<void>.delayed(const Duration(milliseconds: 55));
    expect(cookieCalls, ['replaceCookies', 'replaceCookies', 'releaseIdle']);
  });
}
