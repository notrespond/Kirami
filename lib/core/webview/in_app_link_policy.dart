import 'dart:io';

import 'package:flutter/foundation.dart';

/// Host whitelist for Kirami's built-in WebView2 browser.
bool isBuiltInWebHost(String host) {
  final lower = host.trim().toLowerCase();
  return lower == 'bilibili.com' ||
      lower.endsWith('.bilibili.com') ||
      lower == 'b23.tv' ||
      lower.endsWith('.b23.tv') ||
      lower == 'biligame.com' ||
      lower.endsWith('.biligame.com') ||
      lower == 'hdslb.com' ||
      lower.endsWith('.hdslb.com');
}

bool shouldSyncBiliCookiesForHost(String host) {
  final lower = host.trim().toLowerCase();
  return lower == 'bilibili.com' ||
      lower.endsWith('.bilibili.com') ||
      lower == 'b23.tv' ||
      lower.endsWith('.b23.tv');
}

/// Upgrades known Bilibili/partner `http` URLs to `https`.
Uri normalizeBuiltInWebUri(Uri uri) {
  if (uri.scheme.toLowerCase() == 'http' && isBuiltInWebHost(uri.host)) {
    return uri.replace(scheme: 'https');
  }
  return uri;
}

bool isSupportedBuiltInWebUri(Uri? uri) {
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return false;
  return isBuiltInWebHost(uri.host);
}

Future<void> launchExternalBrowserUri(Uri uri) async {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    await Process.start(
      'cmd',
      ['/c', 'start', '', uri.toString()],
      runInShell: true,
    );
  }
}
