import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/cookie_service.dart';
import '../core/network/dio_client.dart';
import '../core/window/desktop_window.dart';

final desktopWindowProvider = Provider<DesktopWindow>(
  (ref) => const DesktopWindow.disabled(),
);

final biliClientProvider = FutureProvider<BiliDioClient>((ref) async {
  final cookies = await CookieService.create();
  final client = BiliDioClient(cookies: cookies);
  if (!ref.mounted) {
    client.close();
    throw StateError('Network initialization was cancelled');
  }
  ref.onDispose(client.close);
  return client;
});

bool _isTransientNetworkError(Object error) {
  if (error is DioException) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.badCertificate ||
      DioExceptionType.connectionError ||
      DioExceptionType.unknown => true,
      _ => false,
    };
  }
  return error is SocketException ||
      error is HandshakeException ||
      error is TlsException;
}

final networkProvider = FutureProvider<BiliDioClient>((ref) async {
  final client = await ref.watch(biliClientProvider.future);
  // A single TLS/connection hiccup at launch used to poison this provider
  // until the whole app restarted, because ProviderScope disables automatic
  // retries. Retry only clearly transient transport failures here.
  const delays = [Duration(milliseconds: 400), Duration(milliseconds: 900)];
  for (var attempt = 0; ; attempt++) {
    try {
      await client.initialize();
      return client;
    } catch (error) {
      if (attempt >= delays.length || !_isTransientNetworkError(error)) {
        debugPrint('[network] initialize failed: $error');
        rethrow;
      }
      debugPrint(
        '[network] initialize transient failure '
        '(attempt ${attempt + 1}): $error',
      );
      await Future<void>.delayed(delays[attempt]);
      if (!ref.mounted) rethrow;
    }
  }
});
