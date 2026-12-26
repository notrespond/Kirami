import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

import '../network/cookie_service.dart';
import '../storage/app_storage.dart';

class VipWebviewService {
  static const channel = MethodChannel('bilipure/webview_cookies');
  static const Duration idleReleaseDelay = Duration(seconds: 5);
  static Future<String>? _environment;
  static Timer? _idleReleaseTimer;

  @visibleForTesting
  static Duration? idleReleaseDelayOverrideForTesting;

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

  static void _cancelIdleRelease() {
    _idleReleaseTimer?.cancel();
    _idleReleaseTimer = null;
  }

  static void _scheduleIdleRelease() {
    _cancelIdleRelease();
    final delay = idleReleaseDelayOverrideForTesting ?? idleReleaseDelay;
    _idleReleaseTimer = Timer(delay, () {
      _idleReleaseTimer = null;
      unawaited(releaseIdle());
    });
  }

  /// Closes the hidden native WebView2 cookie controller when idle so its
  /// `msedgewebview2.exe` process tree does not remain resident after cookie
  /// sync finishes. Cookies remain persisted on disk inside `vip_webview`.
  static Future<bool> releaseIdle() async {
    _cancelIdleRelease();
    try {
      return await channel.invokeMethod<bool>('releaseIdle') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> sync(CookieService service) async {
    _cancelIdleRelease();
    try {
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
    } finally {
      _scheduleIdleRelease();
    }
  }

  static Future<void> clearSession() async {
    // Logout must not create a WebView profile when none exists on disk, but
    // must still clear cookies persisted by a previous launch.
    if (_environment == null) {
      try {
        final root = await AppStorage.resolveRoot();
        final dir = Directory('${root.path}/vip_webview');
        if (!await dir.exists()) return;
      } catch (_) {
        return;
      }
    }
    _cancelIdleRelease();
    try {
      final directory = await initialize();
      await channel.invokeMethod<void>('replaceCookies', {
        'profile': directory,
        'cookies': <Map<String, Object?>>[],
      });
    } finally {
      _scheduleIdleRelease();
    }
  }

  static Future<void> clearIfInitialized() => clearSession();
}
