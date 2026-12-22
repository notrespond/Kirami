import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/anime_source.dart';
import '../models/anime_source_probe.dart';
import 'anime_http_client.dart';

/// Measures one anime source from this machine and classifies every failure
/// into an explicit [AnimeSourceProbeState].
///
/// Kept independent from Riverpod so the controller can probe sources in
/// parallel while tests can inject deterministic latency completions.
class AnimeSourceLatencyProbe {
  const AnimeSourceLatencyProbe();

  Future<AnimeSourceProbeState> probe(
    AnimeHttpClient client,
    AnimeSource source,
  ) async {
    final url = source.isMaccms ? source.apiUrl : source.baseUrl;
    if (url.isEmpty) {
      return const AnimeSourceProbeState.failed(
        probeError: 'network',
        probeDetail: '未配置源地址',
      );
    }

    ({String code, String detail}) classify(Object error) {
      if (error is AnimeHttpException) {
        if (error.statusCode != null) {
          return (code: 'http_${error.statusCode}', detail: error.message);
        }
        return switch (error.kind) {
          AnimeHttpErrorKind.timeout => (
            code: 'timeout',
            detail: '请求超时（10s）',
          ),
          AnimeHttpErrorKind.tls => (code: 'tls', detail: error.message),
          AnimeHttpErrorKind.network => (
            code: 'network',
            detail: error.message,
          ),
          AnimeHttpErrorKind.httpStatus => (
            code: 'http',
            detail: error.message,
          ),
          AnimeHttpErrorKind.cancelled => (
            code: 'cancelled',
            detail: error.message,
          ),
          AnimeHttpErrorKind.other => (
            code: error.message.contains('超时') ? 'timeout' : 'network',
            detail: error.message,
          ),
        };
      }
      if (error is TimeoutException) {
        return (code: 'timeout', detail: '请求超时');
      }
      return (code: 'network', detail: '$error');
    }

    Future<({int? latencyMs, String probeError, String probeDetail})> request(
      Duration timeout, {
      bool allowFastRetry = false,
    }) async {
      final stopwatch = Stopwatch()..start();
      try {
        await client.get(
          url,
          headers: source.headers,
          timeout: timeout,
          verifySsl: source.verifySsl,
        );
        stopwatch.stop();
        // 0 ms would be indistinguishable from 未测速 in the saved cache.
        final elapsed = stopwatch.elapsedMilliseconds;
        return (
          latencyMs: elapsed <= 0 ? 1 : elapsed,
          probeError: '',
          probeDetail: '',
        );
      } on AnimeHttpException catch (error) {
        stopwatch.stop();
        if (allowFastRetry &&
            error.retryable &&
            stopwatch.elapsedMilliseconds < 4000) {
          rethrow;
        }
        final classified = classify(error);
        debugPrint(
          '[anime-latency] ${source.id} ($url) '
          'error=${classified.code} detail=${classified.detail} '
          'elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        return (
          latencyMs: null,
          probeError: classified.code,
          probeDetail: classified.detail,
        );
      } catch (error) {
        stopwatch.stop();
        final classified = classify(error);
        debugPrint(
          '[anime-latency] ${source.id} ($url) '
          'error=${classified.code} detail=${classified.detail} '
          'elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        return (
          latencyMs: null,
          probeError: classified.code,
          probeDetail: classified.detail,
        );
      }
    }

    ({int? latencyMs, String probeError, String probeDetail}) first;
    try {
      first = await request(const Duration(seconds: 10), allowFastRetry: true);
    } on AnimeHttpException catch (error) {
      // Retry once on fast transient failures (e.g. cold socket reset).
      await Future<void>.delayed(const Duration(milliseconds: 200));
      try {
        first = await request(const Duration(seconds: 10));
      } catch (retryError) {
        final classified = classify(retryError);
        return AnimeSourceProbeState.failed(
          probeError: classified.code,
          probeDetail: classified.detail,
        );
      }
      if (first.latencyMs == null && first.probeError.isEmpty) {
        final classified = classify(error);
        return AnimeSourceProbeState.failed(
          probeError: classified.code,
          probeDetail: classified.detail,
        );
      }
    }
    final firstMs = first.latencyMs;
    if (firstMs == null) {
      return AnimeSourceProbeState.failed(
        probeError: first.probeError,
        probeDetail: first.probeDetail,
      );
    }

    // The first request pays cold DNS/TCP/TLS setup; re-measure once on the
    // warmed keep-alive connection so the first test matches subsequent runs.
    try {
      final warm = await request(const Duration(seconds: 6));
      final warmMs = warm.latencyMs;
      if (warmMs == null) {
        return AnimeSourceProbeState.reachable(firstMs);
      }
      return AnimeSourceProbeState.reachable(
        warmMs < firstMs ? warmMs : firstMs,
      );
    } catch (_) {
      return AnimeSourceProbeState.reachable(firstMs);
    }
  }
}
