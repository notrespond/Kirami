import 'dart:io';

import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

import '../network/cookie_service.dart';
import '../storage/app_storage.dart';

class VipWebviewService {
  static const channel = MethodChannel('bilipure/webview_cookies');
  static Future<String>? _environment;

  static Future<String> initialize({Directory? supportDirectory}) =>
      _environment ??= _initialize(supportDirectory).catchError((Object error) {
        _environment = null;
        throw error;
      });

  static Future<String> _initialize(Directory? supportDirectory) async {
    final directory = supportDirectory == null
        ? await AppStorage.resolveDirectory('vip_webview')
        : Directory('${supportDirectory.path}/vip_webview');
    await directory.create(recursive: true);
    final version = await WebviewController.getWebViewVersion();
    if (version == null) {
      throw PlatformException(
        code: 'runtime_missing',
        message: '请先安装 Microsoft Edge WebView2 Runtime',
      );
    }
    await WebviewController.initializeEnvironment(userDataPath: directory.path);
    return directory.path;
  }

  static Future<void> sync(CookieService service) async {
    final directory = await initialize();
    final cookies = await service.jar.loadForRequest(
      Uri.https('account.bilibili.com'),
    );
    await channel.invokeMethod<void>('replaceCookies', {
      'profile': directory,
      'cookies': cookies
          .map(
            (cookie) => {
              'name': cookie.name,
              'value': cookie.value,
              'domain': cookie.domain ?? '.bilibili.com',
              'path': cookie.path ?? '/',
              'secure': cookie.secure,
              'httpOnly': cookie.httpOnly,
              if (cookie.expires != null)
                'expires': cookie.expires!.millisecondsSinceEpoch / 1000,
            },
          )
          .toList(),
    });
  }

  static Future<void> clearSession() async {
    // Logout must not create a WebView profile just to clear it.
    if (_environment == null) return;
    final directory = await initialize();
    await channel.invokeMethod<void>('replaceCookies', {
      'profile': directory,
      'cookies': <Map<String, Object?>>[],
    });
  }

  static Future<void> clearIfInitialized() async {
    if (_environment == null) return;
    await clearSession();
  }
}
