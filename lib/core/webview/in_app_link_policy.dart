import 'dart:ffi';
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

bool _isSafeExternalHttpUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  if (uri.host.trim().isEmpty) return false;
  final text = uri.toString();
  return !text.contains('\r') && !text.contains('\n') && !text.contains('\u0000');
}

@visibleForTesting
bool isSafeExternalHttpUri(Uri uri) => _isSafeExternalHttpUri(uri);

typedef _ShellExecuteWNative = IntPtr Function(
  IntPtr hwnd,
  Pointer<Uint16> lpOperation,
  Pointer<Uint16> lpFile,
  Pointer<Uint16> lpParameters,
  Pointer<Uint16> lpDirectory,
  Int32 nShowCmd,
);
typedef _ShellExecuteWDart = int Function(
  int hwnd,
  Pointer<Uint16> lpOperation,
  Pointer<Uint16> lpFile,
  Pointer<Uint16> lpParameters,
  Pointer<Uint16> lpDirectory,
  int nShowCmd,
);
typedef _GetProcessHeapNative = IntPtr Function();
typedef _GetProcessHeapDart = int Function();
typedef _HeapAllocNative = Pointer<Void> Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  IntPtr dwBytes,
);
typedef _HeapAllocDart = Pointer<Void> Function(
  int hHeap,
  int dwFlags,
  int dwBytes,
);
typedef _HeapFreeNative = Int32 Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  Pointer<Void> lpMem,
);
typedef _HeapFreeDart = int Function(
  int hHeap,
  int dwFlags,
  Pointer<Void> lpMem,
);

void _shellExecuteOpenUrl(String url) {
  final shell32 = DynamicLibrary.open('shell32.dll');
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final shellExecute = shell32
      .lookupFunction<_ShellExecuteWNative, _ShellExecuteWDart>(
        'ShellExecuteW',
      );
  final getProcessHeap = kernel32
      .lookupFunction<_GetProcessHeapNative, _GetProcessHeapDart>(
        'GetProcessHeap',
      );
  final heapAlloc = kernel32.lookupFunction<_HeapAllocNative, _HeapAllocDart>(
    'HeapAlloc',
  );
  final heapFree = kernel32.lookupFunction<_HeapFreeNative, _HeapFreeDart>(
    'HeapFree',
  );
  final heap = getProcessHeap();
  if (heap == 0) {
    throw const OSError('GetProcessHeap failed');
  }

  Pointer<Uint16> allocUtf16(String value) {
    final units = value.codeUnits;
    final ptr = heapAlloc(heap, 0, (units.length + 1) * 2).cast<Uint16>();
    if (ptr == nullptr) {
      throw const OSError('HeapAlloc failed');
    }
    final list = ptr.asTypedList(units.length + 1);
    list.setRange(0, units.length, units);
    list[units.length] = 0;
    return ptr;
  }

  final verb = allocUtf16('open');
  final target = allocUtf16(url);
  try {
    // SW_SHOWNORMAL = 1; values <= 32 indicate ShellExecuteW failure.
    final result = shellExecute(0, verb, target, nullptr, nullptr, 1);
    if (result <= 32) {
      throw OSError('ShellExecuteW failed with code $result');
    }
  } finally {
    heapFree(heap, 0, verb.cast<Void>());
    heapFree(heap, 0, target.cast<Void>());
  }
}

/// Opens an `http`/`https` URL in the default browser without invoking a shell,
/// preventing `cmd.exe` truncation on `&` and command injection.
Future<void> launchExternalBrowserUri(Uri uri) async {
  if (!_isSafeExternalHttpUri(uri)) return;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    _shellExecuteOpenUrl(uri.toString());
  }
}

@visibleForTesting
bool isSafeExternalHttpUrl(String rawUrl) {
  if (rawUrl.contains('\r') ||
      rawUrl.contains('\n') ||
      rawUrl.contains('\u0000')) {
    return false;
  }
  final uri = Uri.tryParse(rawUrl.trim());
  return uri != null && _isSafeExternalHttpUri(uri);
}

/// Parses and opens an external `http`/`https` URL string without a shell.
Future<void> launchExternalBrowserUrl(String rawUrl) async {
  if (!isSafeExternalHttpUrl(rawUrl)) return;
  await launchExternalBrowserUri(Uri.parse(rawUrl.trim()));
}
